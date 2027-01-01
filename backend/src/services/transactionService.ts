import type { PoolClient } from "pg";
import { pool } from "../db/pool.js";
import * as txRepo from "../repositories/transactionRepository.js";
import type { TransactionRow } from "../repositories/transactionRepository.js";
import * as accountRepo from "../repositories/accountRepository.js";
import * as periodRepo from "../repositories/budgetPeriodRepository.js";
import type { Direction, TransactionType } from "../types/domain.js";
import { assertTakesManualEntries } from "./accountTypeRules.js";
import { ensurePeriodFor, ensurePeriods, lockBudget } from "./budgetPeriodService.js";
import { applySettlement, revertSettlement } from "./settlementService.js";
import { addDays, todayForUser, type CalendarDate } from "../utils/calendarDate.js";
import { assertEnabled, HttpError } from "../utils/errors.js";
import { subtractMoney } from "../utils/money.js";

export async function createDraft(
  userId: bigint,
  accountId: bigint,
  direction: Direction,
  amount: string,
  note: string | null,
  transactionDate?: CalendarDate
): Promise<TransactionRow> {
  const today = todayForUser();
  const date = transactionDate ?? today;
  if (date > today) throw new HttpError(400, "Transaction date can't be in the future");

  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    const acc = await accountRepo.lockAccountForUser(client, userId, accountId);
    if (!acc) throw new HttpError(404, "Account not found");
    assertEnabled(acc);
    assertTakesManualEntries(acc);
    const row = await txRepo.insertDraft(
      client,
      userId,
      accountId,
      direction,
      amount,
      note,
      date
    );
    await client.query("COMMIT");
    return row;
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}

/** Drafts don't count towards any balance or budget, so nothing else changes. */
export async function deleteDraftUpload(userId: bigint, uploadId: bigint): Promise<number> {
  const deleted = await txRepo.deleteDraftUpload(pool, userId, uploadId);
  if (deleted === 0) throw new HttpError(404, "This upload has no drafts left");
  return deleted;
}

/**
 * Manual drafts only. Statement drafts go by whole upload: with some of them
 * missing, the balance would no longer match the bank's.
 */
export async function deleteManualDrafts(userId: bigint, ids: bigint[]): Promise<void> {
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    const rows = await txRepo.lockTransactionsForUser(client, userId, ids);
    if (rows.length !== new Set(ids).size || rows.some((t) => t.status !== "draft")) {
      throw new HttpError(409, "Some of these drafts are already settled or deleted");
    }
    if (rows.some((t) => t.source === "statement")) {
      throw new HttpError(400, "Statement drafts can only be deleted by upload");
    }
    await txRepo.deleteTransactions(client, ids);
    await client.query("COMMIT");
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}

/** How many settled transactions landed in one period of their budget. */
export type SettledPeriod = {
  startDate: CalendarDate | null;
  /** Last day, inclusive. null for an open-ended period. */
  endDate: CalendarDate | null;
  /** null when the transactions fall outside every period of the budget */
  isActive: boolean | null;
  count: number;
};

/**
 * Locks a budget and gets its periods ready for transactions on these dates.
 * Must run before any money moves, so a period that is due to end is closed
 * with the funds it really had.
 */
async function preparePeriods(
  client: PoolClient,
  userId: bigint,
  budgetId: bigint,
  dates: CalendarDate[],
  today: CalendarDate
): Promise<void> {
  const budget = await lockBudget(client, userId, budgetId);
  await ensurePeriods(client, budget, today);
  const earliest = [...dates].sort()[0];
  if (earliest) await ensurePeriodFor(client, budget, earliest);
}

export async function settleDrafts(
  userId: bigint,
  transactionIds: bigint[],
  transactionType: TransactionType,
  budgetId: bigint | null,
  categoryId: bigint | null,
  today: CalendarDate = todayForUser()
): Promise<SettledPeriod[]> {
  if (transactionIds.length === 0) throw new HttpError(400, "No transactions");

  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    const rows = await txRepo.lockTransactionsForUser(
      client,
      userId,
      transactionIds
    );
    if (rows.length !== transactionIds.length) {
      throw new HttpError(404, "One or more transactions not found");
    }
    for (const t of rows) {
      if (t.status !== "draft") {
        throw new HttpError(400, "Transaction is not a draft");
      }
    }

    const dates = rows.flatMap((t) => (t.transaction_date ? [t.transaction_date] : []));
    if (budgetId !== null) await preparePeriods(client, userId, budgetId, dates, today);

    for (const t of rows) {
      await applySettlement(client, userId, t, transactionType, budgetId, categoryId);
    }

    await txRepo.settleTransactions(
      client,
      transactionIds,
      budgetId,
      categoryId,
      transactionType
    );
    const periods =
      budgetId !== null && transactionType !== "transfer"
        ? await periodRepo.countDatesByPeriod(client, budgetId, dates)
        : [];
    await client.query("COMMIT");
    return periods.map((p) => ({
      startDate: p.start_date,
      endDate: p.end_date ? addDays(p.end_date, -1) : null,
      isActive: p.is_active,
      count: p.count,
    }));
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}

export async function updateSettledTransaction(
  userId: bigint,
  transactionId: bigint,
  body: {
    accountId: bigint;
    budgetId: bigint | null;
    categoryId: bigint | null;
    direction: Direction;
    amount: string;
    transactionType: TransactionType;
    note: string | null;
    version: number;
  },
  today: CalendarDate = todayForUser()
): Promise<TransactionRow> {
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    const current = await txRepo.getTransactionForUser(
      client,
      userId,
      transactionId
    );
    if (!current || current.status !== "settled") {
      throw new HttpError(404, "Settled transaction not found");
    }
    if (current.version !== body.version) {
      throw new HttpError(409, "Version conflict");
    }
    // What the bank reported stays as it is; only how it is labelled can change.
    if (
      current.source === "statement" &&
      (current.account_id.toString() !== body.accountId.toString() ||
        current.direction !== body.direction ||
        subtractMoney(current.amount, body.amount) !== "0.00")
    ) {
      throw new HttpError(
        400, "The account, direction and amount of a statement transaction can't be changed"
      );
    }

    const acc = await accountRepo.getAccountForUser(
      client,
      userId,
      body.accountId
    );
    if (!acc) throw new HttpError(404, "Account not found");
    // Moving it there would be a manual entry too. One that is already there,
    // from before the account was a bank account, can still be edited.
    if (current.account_id.toString() !== body.accountId.toString()) {
      assertTakesManualEntries(acc);
    }

    // Both budgets, in a fixed order so two edits can't wait on each other
    const budgetIds = [current.budget_id, body.budgetId]
      .flatMap((id) => (id === null ? [] : [id.toString()]))
      .filter((id, i, all) => all.indexOf(id) === i)
      .sort();
    const dates = current.transaction_date ? [current.transaction_date] : [];
    for (const id of budgetIds) {
      await preparePeriods(client, userId, BigInt(id), dates, today);
    }

    await revertSettlement(client, userId, current);

    const updated = await txRepo.updateSettledTransaction(client, userId, transactionId, {
      accountId: body.accountId,
      budgetId: body.budgetId,
      categoryId: body.categoryId,
      direction: body.direction,
      amount: body.amount,
      transactionType: body.transactionType,
      note: body.note,
      version: body.version,
    });
    if (!updated) throw new HttpError(409, "Update failed");

    await applySettlement(
      client,
      userId,
      updated,
      body.transactionType,
      body.budgetId,
      body.categoryId,
      current.category_id
    );

    await client.query("COMMIT");
    return updated;
  } catch (e) {
    await client.query("ROLLBACK");
    throw e;
  } finally {
    client.release();
  }
}
