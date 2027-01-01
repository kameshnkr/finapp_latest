import { pool } from "../db/pool.js";
import * as accountRepo from "../repositories/accountRepository.js";
import * as budgetRepo from "../repositories/budgetRepository.js";
import * as categoryRepo from "../repositories/categoryRepository.js";
import * as allocationRepo from "../repositories/allocationRepository.js";
import * as periodRepo from "../repositories/budgetPeriodRepository.js";
import { recommendedCategories } from "./defaultBudgets.js";
import {
  applyScheduleChange,
  ensurePeriods,
  loadActivePeriods,
  lockBudget,
} from "./budgetPeriodService.js";
import { startOfDayIso, todayForUser, type CalendarDate } from "../utils/calendarDate.js";
import { assertEnabled, assertNameFree, HttpError } from "../utils/errors.js";
import { assertNameFits, formatBudgetName } from "../utils/names.js";
import { atLeastZero, subtractMoney, sumMoney } from "../utils/money.js";
import type { ResetType, ResetSchedule } from "../types/domain.js";

/** The budgets in use. See disableService.listDisabledBudgets for the others. */
export async function listBudgetsWithCategories(
  userId: bigint,
  today: CalendarDate = todayForUser()
) {
  const budgets = (await budgetRepo.listBudgets(pool, userId)).filter((b) => !b.disabled_at);
  if (budgets.length === 0) return [];

  // Starts any scheduled period that has come due before reading
  const periods = await loadActivePeriods(userId, budgets, today);

  const budgetIds = budgets.map((b) => b.id);

  // Batch-fetch everything needed in parallel (4 queries regardless of budget count)
  const [allCats, spentByPeriod, fundsByBudget, allocationCountByBudget] =
    await Promise.all([
      categoryRepo.listCategoriesForBudgets(pool, budgetIds),
      periodRepo.sumSpentByCategory(pool, [...periods.values()].map((p) => p.id)),
      allocationRepo.sumAllocationsForBudgets(pool, budgetIds),
      allocationRepo.countAllocationsForBudgets(pool, budgetIds),
    ]);

  // Group categories by budget_id
  const catsByBudget = new Map<string, typeof allCats>();
  for (const cat of allCats) {
    const key = cat.budget_id.toString();
    if (!catsByBudget.has(key)) catsByBudget.set(key, []);
    catsByBudget.get(key)!.push(cat);
  }

  return budgets.map((b) => {
    const key = b.id.toString();
    const cats = catsByBudget.get(key) ?? [];
    const period = periods.get(key)!;
    const spent = spentByPeriod.get(period.id.toString()) ?? new Map<string, string>();
    // Spent never shows below zero, even when more was refunded than spent
    const spentOf = (c: (typeof cats)[number]) =>
      atLeastZero(spent.get(c.id.toString()) ?? "0.00");
    const visible = cats.filter((c) => !c.archived_at);
    return {
      id: key,
      name: b.name,
      resetType: b.reset_type,
      resetSchedule: b.reset_schedule ?? null,
      periodStart: period.start_date ? startOfDayIso(period.start_date) : null,
      periodEnd: period.end_date ? startOfDayIso(period.end_date) : null,
      // Everything below is derived at read time
      estimated: sumMoney(visible.map((c) => c.estimated)),
      spent: atLeastZero(sumMoney(spent.values())),
      fundsAvailable: fundsByBudget.get(key) ?? "0",
      allocationCount: allocationCountByBudget.get(key) ?? 0,
      categoryOrder: b.category_order,
      version: b.version,
      createdAt: b.created_at.toISOString(),
      updatedAt: b.updated_at.toISOString(),
      categories: visible.map((c) => ({
        id: c.id.toString(),
        name: c.name,
        estimated: c.estimated,
        spent: spentOf(c),
        remaining: subtractMoney(c.estimated, spentOf(c)),
        categoryType: c.category_type,
        version: c.version,
        createdAt: c.created_at.toISOString(),
        updatedAt: c.updated_at.toISOString(),
      })),
      // Deleted categories: hidden, but still named on old transactions and
      // still part of `spent` for the period they were used in
      archivedCategories: cats
        .filter((c) => c.archived_at)
        .map((c) => ({
          id: c.id.toString(),
          name: c.name,
          categoryType: c.category_type,
          spent: spentOf(c),
        })),
      recommendedCategories: recommendedCategories(b.template, visible.map((c) => c.name)),
    };
  });
}

export async function updateBudgetMeta(
  userId: bigint,
  budgetId: bigint,
  body: {
    name: string;
    resetType: ResetType;
    resetSchedule: ResetSchedule | null;
    version: number;
  },
  today: CalendarDate = todayForUser()
) {
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    const budget = await lockBudget(client, userId, budgetId);
    // Only a new name is formatted: older ones stay until they are changed
    const renamed = body.name !== budget.name;
    const name = renamed ? formatBudgetName(body.name) : budget.name;
    if (renamed) {
      assertNameFits(name);
      assertNameFree(await budgetRepo.findBudgetByName(client, userId, name, budgetId));
    }
    await applyScheduleChange(client, budget, body, today);
    const row = await budgetRepo.updateBudgetMeta(
      client,
      userId,
      budgetId,
      name,
      body.resetType,
      body.resetType === "scheduled" ? body.resetSchedule : null,
      body.version
    );
    if (!row) throw new HttpError(404, "Budget not found or version conflict");
    await client.query("COMMIT");
    return row;
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}

export async function upsertCategory(
  userId: bigint,
  budgetId: bigint,
  body: {
    id?: bigint;
    name: string;
    estimated: string;
    version?: number;
    categoryType: string;
  },
  today: CalendarDate = todayForUser()
) {
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    // Close any period that has ended first, so it keeps the old estimates
    await ensurePeriods(client, await lockBudget(client, userId, budgetId), today);

    const currentName = body.id ? await categoryRepo.getCategoryName(client, budgetId, body.id) : null;
    if (body.name !== currentName) assertNameFits(body.name);

    if (body.id) {
      const row = await categoryRepo.updateCategoryNameAndEstimated(
        client,
        budgetId,
        body.id,
        body.name,
        body.estimated,
        body.version ?? 0,
        body.categoryType
      );
      if (!row) throw new HttpError(404, "Category not found or version conflict");
    } else {
      await categoryRepo.insertCategory(client, budgetId, body.name, body.estimated, body.categoryType);
    }

    await client.query("COMMIT");
    return { ok: true };
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}

export async function deleteCategory(
  userId: bigint,
  budgetId: bigint,
  categoryId: bigint,
  today: CalendarDate = todayForUser()
) {
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    await ensurePeriods(client, await lockBudget(client, userId, budgetId), today);
    const ok = await categoryRepo.archiveCategory(client, budgetId, categoryId);
    if (!ok) throw new HttpError(404, "Category not found");
    // The budget is locked, so two deletes at once can't get past this either
    if ((await categoryRepo.countCategories(client, budgetId)) === 0) {
      throw new HttpError(400, "A budget needs at least one category");
    }
    await client.query("COMMIT");
    return { ok: true };
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}

/**
 * Budget-to-budget reallocation.
 *
 * Moves `amount` of funds from fromBudget → toBudget by updating the underlying
 * account_budget_allocations proportionally across all accounts that have
 * allocations to fromBudget (largest allocation first).
 *
 * This keeps funds_available (derived from allocations) consistent without
 * needing a stored field.
 */
export async function reallocateBetweenBudgets(
  userId: bigint,
  fromBudgetId: bigint,
  toBudgetId: bigint,
  amount: string
) {
  const amt = parseFloat(amount);
  if (amt <= 0) throw new HttpError(400, "Amount must be positive");
  if (fromBudgetId === toBudgetId) throw new HttpError(400, "Budgets must differ");

  const client = await pool.connect();
  try {
    await client.query("BEGIN");

    // Held, so neither budget can be disabled meanwhile
    await accountRepo.lockAccounts(client, userId);
    const fromB = await budgetRepo.getBudgetForUser(client, userId, fromBudgetId);
    const toB = await budgetRepo.getBudgetForUser(client, userId, toBudgetId);
    if (!fromB || !toB) throw new HttpError(404, "Budget not found");
    assertEnabled(fromB);
    assertEnabled(toB);

    // Fetch all account allocations for the source budget
    const fromAllocs = await allocationRepo.listAllocationsForBudget(client, fromBudgetId);
    const totalFrom = fromAllocs.reduce((s, a) => s + parseFloat(a.amount), 0);

    if (amt > totalFrom + 0.005) {
      throw new HttpError(
        400,
        `Insufficient funds: ${totalFrom.toFixed(2)} available in source budget`
      );
    }

    // Distribute reduction across accounts (greedy: largest allocation first)
    let remaining = amt;
    const sorted = [...fromAllocs].sort(
      (a, b) => parseFloat(b.amount) - parseFloat(a.amount)
    );

    for (const alloc of sorted) {
      if (remaining < 0.005) break;
      const current = parseFloat(alloc.amount);
      if (current <= 0) continue;
      const deduct = parseFloat(Math.min(current, remaining).toFixed(2));
      await allocationRepo.upsertAllocation(
        client, alloc.account_id, fromBudgetId, (current - deduct).toFixed(2)
      );
      await allocationRepo.adjustAllocation(
        client, alloc.account_id, toBudgetId, deduct.toFixed(2)
      );
      remaining = parseFloat((remaining - deduct).toFixed(2));
    }

    await client.query("COMMIT");
    return { ok: true };
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}
