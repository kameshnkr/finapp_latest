import type { PoolClient } from "pg";
import { pool } from "../db/pool.js";
import * as budgetRepo from "../repositories/budgetRepository.js";
import * as categoryRepo from "../repositories/categoryRepository.js";
import * as periodRepo from "../repositories/budgetPeriodRepository.js";
import type { BudgetRow } from "../repositories/budgetRepository.js";
import type { BudgetPeriodRow } from "../repositories/budgetPeriodRepository.js";
import type { ResetSchedule, ResetType } from "../types/domain.js";
import {
  addDays,
  latestResetDate,
  nextResetDate,
  todayForUser,
  type CalendarDate,
} from "../utils/calendarDate.js";
import { assertEnabled, HttpError } from "../utils/errors.js";
import { atLeastZero, subtractMoney, sumMoney } from "../utils/money.js";

/**
 * A budget's periods sit back to back, with exactly one active period at the
 * end. A reset only ends one period and starts the next; nothing is zeroed.
 *
 * Every function that changes periods needs the budget row locked first
 * (lockBudget), so concurrent requests can't create the same period twice.
 */

type SchedulePart = Pick<BudgetRow, "reset_type" | "reset_schedule">;

/** The schedule in force, or null for manual budgets. */
function scheduleOf(b: SchedulePart): ResetSchedule | null {
  return b.reset_type === "scheduled" ? b.reset_schedule : null;
}

/** For a change, so a disabled budget is refused. */
export async function lockBudget(
  client: PoolClient,
  userId: bigint,
  budgetId: bigint
): Promise<BudgetRow> {
  const budget = await budgetRepo.lockBudgetForUser(client, userId, budgetId);
  if (!budget) throw new HttpError(404, "Budget not found");
  assertEnabled(budget);
  return budget;
}

function needsUpdate(
  budget: BudgetRow,
  active: BudgetPeriodRow | undefined,
  today: CalendarDate
): boolean {
  if (!active) return true;
  if (!scheduleOf(budget)) return false;
  return active.end_date === null || active.end_date <= today;
}

/**
 * Brings a budget's periods up to today and returns the active one: creates the
 * first period if there is none, and every scheduled period missed since.
 */
export async function ensurePeriods(
  client: PoolClient,
  budget: BudgetRow,
  today: CalendarDate = todayForUser()
): Promise<BudgetPeriodRow> {
  const schedule = scheduleOf(budget);
  let active = (await periodRepo.getActivePeriods(client, [budget.id])).get(budget.id.toString());

  if (!active) {
    const start = schedule ? latestResetDate(schedule, today) : null;
    const end = schedule ? nextResetDate(schedule, start!) : null;
    active = await periodRepo.insertActivePeriod(client, budget.id, start, end);
  }
  if (!schedule) return active;

  if (active.end_date === null) {
    const end = nextResetDate(schedule, active.start_date ?? today);
    active = await periodRepo.updatePeriodDates(client, active.id, active.start_date, end);
  }
  while (active.end_date! <= today) {
    const boundary = active.end_date!;
    await periodRepo.closePeriod(client, active, boundary);
    active = await periodRepo.insertActivePeriod(
      client, budget.id, boundary, nextResetDate(schedule, boundary)
    );
  }
  return active;
}

/**
 * Active period of every given budget, bringing outdated ones up to date first.
 * Usually a single read; each outdated budget gets its own transaction.
 */
export async function loadActivePeriods(
  userId: bigint,
  budgets: BudgetRow[],
  today: CalendarDate = todayForUser()
): Promise<Map<string, BudgetPeriodRow>> {
  const active = await periodRepo.getActivePeriods(pool, budgets.map((b) => b.id));
  // A disabled one catches up when it is enabled again
  const outdated = budgets.filter(
    (b) => !b.disabled_at && needsUpdate(b, active.get(b.id.toString()), today)
  );

  await Promise.all(
    outdated.map(async (b) => {
      const client = await pool.connect();
      try {
        await client.query("BEGIN");
        // Also if it was disabled just now: this is only for reading
        const locked = await budgetRepo.lockBudgetForUser(client, userId, b.id);
        if (!locked) throw new HttpError(404, "Budget not found");
        active.set(b.id.toString(), await ensurePeriods(client, locked, today));
        await client.query("COMMIT");
      } catch (e) {
        await client.query("ROLLBACK");
        throw e;
      } finally {
        client.release();
      }
    })
  );
  return active;
}

/**
 * Makes sure a scheduled budget has a period for an old transaction, adding the
 * months before its first period if needed. Manual budgets have no schedule to
 * build earlier periods from, so nothing is added for them.
 */
export async function ensurePeriodFor(
  client: PoolClient,
  budget: BudgetRow,
  date: CalendarDate
): Promise<void> {
  const schedule = scheduleOf(budget);
  if (!schedule) return;
  const first = await periodRepo.getFirstPeriod(client, budget.id);
  let firstStart = first?.start_date ?? null;
  while (firstStart !== null && date < firstStart) {
    const start = latestResetDate(schedule, addDays(firstStart, -1));
    await periodRepo.insertEarlierPeriod(client, budget.id, start, firstStart);
    firstStart = start;
  }
}

function sameSchedule(a: ResetSchedule | null, b: ResetSchedule | null): boolean {
  if (!a || !b) return a === b;
  return a.date === b.date && a.is_last_day_of_month === b.is_last_day_of_month;
}

/**
 * Applies a reset schedule change to the active period. Finished periods are
 * never touched, and an unchanged schedule (e.g. a rename) does nothing.
 */
export async function applyScheduleChange(
  client: PoolClient,
  budget: BudgetRow,
  next: { resetType: ResetType; resetSchedule: ResetSchedule | null },
  today: CalendarDate = todayForUser()
): Promise<void> {
  // Months that ended under the old schedule are closed under it first.
  const active = await ensurePeriods(client, budget, today);

  const updated: BudgetRow = {
    ...budget,
    reset_type: next.resetType,
    reset_schedule: next.resetSchedule,
  };
  const before = scheduleOf(budget);
  const after = scheduleOf(updated);
  if (sameSchedule(before, after)) return;

  if (!after) {
    // Scheduled -> manual: the current period simply stays open.
    await periodRepo.updatePeriodDates(client, active.id, active.start_date, null);
    return;
  }
  if (before) {
    // Different reset day: the current period runs until the next one.
    await periodRepo.updatePeriodDates(
      client, active.id, active.start_date, nextResetDate(after, today)
    );
    return;
  }

  // Manual -> scheduled. A period with a start date carries on from it. One that
  // runs "since the beginning" is split, so the current period is a real month.
  if (active.start_date === null) {
    const start = latestResetDate(after, today);
    if (await periodRepo.hasSettledBefore(client, budget.id, start)) {
      await periodRepo.closePeriod(client, active, start);
      await periodRepo.insertActivePeriod(client, budget.id, start, nextResetDate(after, start));
    } else {
      await periodRepo.updatePeriodDates(client, active.id, start, nextResetDate(after, start));
    }
    return;
  }
  await ensurePeriods(client, updated, today);
}

/**
 * Manual reset: ends the active period and starts a new one on `startDate`
 * (today by default). Repeating it with the same date changes nothing.
 */
export async function startNewPeriod(
  userId: bigint,
  budgetId: bigint,
  startDate?: CalendarDate,
  today: CalendarDate = todayForUser()
): Promise<void> {
  const start = startDate ?? today;
  if (start > today) throw new HttpError(400, "A new period can't start in the future");

  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    const budget = await lockBudget(client, userId, budgetId);
    const active = await ensurePeriods(client, budget, today);

    if (active.start_date !== start) {
      if (active.start_date !== null && start < active.start_date) {
        throw new HttpError(
          400,
          `The new period must start after the current one, which began on ${active.start_date}`
        );
      }
      const end = active.end_date;
      await periodRepo.closePeriod(client, active, start);
      await periodRepo.insertActivePeriod(client, budgetId, start, end);
    }
    await client.query("COMMIT");
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}

/** Finished periods, newest first, each with its category breakdown. */
export async function listPreviousPeriods(
  userId: bigint,
  budgetId: bigint,
  today: CalendarDate = todayForUser()
) {
  const budget = await budgetRepo.getBudgetForUser(pool, userId, budgetId);
  if (!budget) throw new HttpError(404, "Budget not found");
  await loadActivePeriods(userId, [budget], today);

  const periods = await periodRepo.listClosedPeriods(pool, budgetId);
  const periodIds = periods.map((p) => p.id);
  const [saved, spentByPeriod, categories] = await Promise.all([
    periodRepo.listPeriodCategories(pool, periodIds),
    periodRepo.sumSpentByCategory(pool, periodIds),
    categoryRepo.listCategoriesForBudgets(pool, [budgetId]),
  ]);

  const estimates = new Map<string, Map<string, string>>();
  for (const row of saved) {
    const key = row.period_id.toString();
    if (!estimates.has(key)) estimates.set(key, new Map());
    estimates.get(key)!.set(row.category_id.toString(), row.estimated);
  }

  return periods.map((p) => {
    const estimated = estimates.get(p.id.toString()) ?? new Map<string, string>();
    const spent = spentByPeriod.get(p.id.toString()) ?? new Map<string, string>();
    return {
      id: p.id.toString(),
      startDate: p.start_date,
      /** Last day of the period, inclusive. */
      endDate: addDays(p.end_date!, -1),
      estimated: sumMoney(estimated.values()),
      // Never below zero, even when more was refunded than spent
      spent: atLeastZero(sumMoney(spent.values())),
      fundsAvailable: p.closing_funds,
      // Categories planned for the period, plus any that only had spending in it
      // (deleted during it, or created after it).
      categories: categories
        .filter((c) => estimated.has(c.id.toString()) || spent.has(c.id.toString()))
        .map((c) => {
          const est = estimated.get(c.id.toString()) ?? "0.00";
          const sp = atLeastZero(spent.get(c.id.toString()) ?? "0.00");
          return {
            id: c.id.toString(),
            name: c.name,
            categoryType: c.category_type,
            estimated: est,
            spent: sp,
            remaining: subtractMoney(est, sp),
          };
        }),
    };
  });
}
