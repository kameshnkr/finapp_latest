import type { PoolClient } from "pg";
import { pool } from "../db/pool.js";
import * as accountRepo from "../repositories/accountRepository.js";
import * as allocationRepo from "../repositories/allocationRepository.js";
import * as budgetRepo from "../repositories/budgetRepository.js";
import * as categoryRepo from "../repositories/categoryRepository.js";
import * as jobRepo from "../repositories/statementJobRepository.js";
import * as txRepo from "../repositories/transactionRepository.js";
import { ensurePeriods, lockBudget } from "./budgetPeriodService.js";
import { todayForUser, type CalendarDate } from "../utils/calendarDate.js";
import { HttpError } from "../utils/errors.js";

/**
 * Disabling hides a budget or account without deleting anything.
 *
 * The one rule behind all of this: nothing disabled holds budget money. What a
 * budget has in an account is moved within that account first, never to another
 * one. An account keeps its own balance, all of it unallocated.
 *
 * Its transactions aren't touched. They can't be edited meanwhile, which is
 * checked when someone tries (see settlementService.moveMoney and lockBudget).
 *
 * Locks are taken like everywhere else: budgets first, then accounts.
 */

/** Ids from the database are strings, whatever their type says. */
const sameId = (a: bigint | null, b: bigint | null): boolean => String(a) === String(b);

const toPaise = (amount: string): number => Math.round(Number(amount) * 100);

async function inTransaction<T>(run: (client: PoolClient) => Promise<T>): Promise<T> {
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    const result = await run(client);
    await client.query("COMMIT");
    return result;
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}

/** Where the money a budget has in one account goes, or comes from if negative. */
export type BudgetMove = {
  accountId: bigint;
  /** What the user saw it has there. */
  amount: string;
  /** null = the account's unallocated money. */
  budgetId: bigint | null;
};

export async function disableBudget(
  userId: bigint,
  budgetId: bigint,
  moves: BudgetMove[],
  today: CalendarDate = todayForUser()
): Promise<void> {
  await inTransaction(async (client) => {
    const ids = new Set([budgetId, ...moves.flatMap((m) => m.budgetId ?? [])].map(String));
    for (const id of [...ids].sort()) {
      // Before any money moves, so a period that is due ends with what it had
      await ensurePeriods(client, await lockBudget(client, userId, BigInt(id)), today);
    }
    const accounts = await accountRepo.lockAccounts(client, userId);

    const inUse = (await budgetRepo.listBudgets(client, userId)).filter((b) => !b.disabled_at);
    if (inUse.length <= 1) throw new HttpError(400, "You need at least one budget");
    const nameOf = new Map(inUse.map((b) => [String(b.id), b.name]));

    const rows = await allocationRepo.listAllocationsForAccounts(client, accounts.map((a) => a.id));
    const held = rows.filter((r) => sameId(r.budget_id, budgetId) && toPaise(r.amount) !== 0);
    const changed = () => new HttpError(409, "The amounts have changed. Check them and try again.");
    if (held.length !== moves.length) throw changed();

    for (const { account_id, amount } of held) {
      const move = moves.find((m) => sameId(m.accountId, account_id));
      if (!move || toPaise(move.amount) !== toPaise(amount)) throw changed();
      if (sameId(move.budgetId, budgetId)) throw new HttpError(400, "Choose another budget");

      const account = accounts.find((a) => sameId(a.id, account_id))!;
      const inAccount = rows.filter((r) => sameId(r.account_id, account_id));
      const available =
        move.budgetId === null
          ? toPaise(account.total_balance) - inAccount.reduce((sum, r) => sum + toPaise(r.amount), 0)
          : toPaise(inAccount.find((r) => sameId(r.budget_id, move.budgetId))?.amount ?? "0");
      // With a negative balance no budget in it may have enough, and then the
      // unallocated money shows what is missing. Otherwise some budget does.
      const mayGoNegative = move.budgetId === null && toPaise(account.total_balance) < 0;
      if (available + toPaise(amount) < 0 && toPaise(amount) < 0 && !mayGoNegative) {
        const from = move.budgetId === null ? "Unallocated" : nameOf.get(String(move.budgetId));
        throw new HttpError(400, `${from} doesn't have enough in ${account.name}`);
      }

      await allocationRepo.upsertAllocation(client, account_id, budgetId, "0");
      if (move.budgetId !== null) {
        await allocationRepo.adjustAllocation(client, account_id, move.budgetId, amount);
      }
    }

    await accountRepo.bumpAccountVersions(client, held.map((r) => r.account_id));
    await budgetRepo.setBudgetDisabled(client, budgetId, true);
  });
}

/** It comes back empty. A scheduled one also gets the periods it missed. */
export async function enableBudget(
  userId: bigint,
  budgetId: bigint,
  today: CalendarDate = todayForUser()
): Promise<void> {
  await inTransaction(async (client) => {
    const budget = await budgetRepo.lockBudgetForUser(client, userId, budgetId);
    if (!budget) throw new HttpError(404, "Budget not found");
    if (!budget.disabled_at) return;
    await budgetRepo.setBudgetDisabled(client, budgetId, false);
    await ensurePeriods(client, budget, today);
  });
}

/** What has to be dealt with before an account can be disabled. */
export async function getAccountBlockers(userId: bigint, accountId: bigint) {
  const account = await accountRepo.getAccountForUser(pool, userId, accountId);
  if (!account) throw new HttpError(404, "Account not found");
  const [draftCount, uploads] = await Promise.all([
    txRepo.countDraftsInAccount(pool, accountId),
    jobRepo.listUnfinishedJobs(pool, accountId),
  ]);
  return {
    draftCount,
    uploads: uploads.map((j) => ({
      jobId: j.id,
      needsReview: j.status === "AWAITING_CONFIRMATION",
      uploadedAt: j.created_at.toISOString(),
    })),
  };
}

export async function disableAccount(
  userId: bigint,
  accountId: bigint,
  version: number,
  today: CalendarDate = todayForUser()
): Promise<void> {
  await inTransaction(async (client) => {
    const held = (await allocationRepo.listAllocationsForAccounts(client, [accountId]))
      .filter((r) => toPaise(r.amount) !== 0);
    for (const id of held.map((r) => r.budget_id.toString()).sort()) {
      const budget = await budgetRepo.lockBudgetForUser(client, userId, BigInt(id));
      if (budget) await ensurePeriods(client, budget, today);
    }

    const accounts = await accountRepo.lockAccounts(client, userId);
    const account = accounts.find((a) => sameId(a.id, accountId));
    if (!account) throw new HttpError(404, "Account not found");
    if (account.disabled_at) return;
    if (account.version !== version) {
      throw new HttpError(409, "This account has changed. Check the amounts and try again.");
    }
    if (accounts.filter((a) => !a.disabled_at).length <= 1) {
      throw new HttpError(400, "You need at least one account");
    }
    if ((await txRepo.countDraftsInAccount(client, accountId)) > 0) {
      throw new HttpError(400, `${account.name} has drafts. Settle or delete them first.`);
    }
    if ((await jobRepo.listUnfinishedJobs(client, accountId)).length > 0) {
      throw new HttpError(400, `${account.name} has a statement in progress. Finish or cancel it first.`);
    }
    // Hiding it would make the total look higher than it is
    if (toPaise(account.total_balance) < 0) {
      throw new HttpError(400, `${account.name} balance is negative. Correct it first.`);
    }

    await allocationRepo.clearAllocations(client, accountId);
    await accountRepo.setAccountDisabled(client, accountId, true);
  });
}

/** It comes back with its balance, all of it unallocated. */
export async function enableAccount(userId: bigint, accountId: bigint): Promise<void> {
  await inTransaction(async (client) => {
    const account = await accountRepo.lockAccountForUser(client, userId, accountId);
    if (!account) throw new HttpError(404, "Account not found");
    if (account.disabled_at) await accountRepo.setAccountDisabled(client, accountId, false);
  });
}

/** With their categories, as old transactions still show both names. */
export async function listDisabledBudgets(userId: bigint) {
  const budgets = (await budgetRepo.listBudgets(pool, userId)).filter((b) => b.disabled_at);
  const categories = await categoryRepo.listCategoriesForBudgets(pool, budgets.map((b) => b.id));
  return budgets.map((b) => ({
    id: b.id.toString(),
    name: b.name,
    disabledAt: b.disabled_at!.toISOString(),
    categories: categories
      .filter((c) => sameId(c.budget_id, b.id))
      .map((c) => ({ id: c.id.toString(), name: c.name })),
  }));
}

export async function listDisabledAccounts(userId: bigint) {
  const accounts = (await accountRepo.listAccounts(pool, userId)).filter((a) => a.disabled_at);
  return accounts.map((a) => ({
    id: a.id.toString(),
    name: a.name,
    accountType: a.account_type,
    totalBalance: a.total_balance,
    disabledAt: a.disabled_at!.toISOString(),
  }));
}
