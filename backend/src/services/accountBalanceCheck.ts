import { pool } from "../db/pool.js";
import * as txRepo from "../repositories/transactionRepository.js";
import type { StatementDraftItem } from "../repositories/transactionRepository.js";

export type AccountBalanceCheck = {
  dbBalance: number;
  /** Net of the statement drafts that are already there. */
  existingNet: Awaited<ReturnType<typeof txRepo.getNetStatementDrafts>>;
  newItemsNet: number;
  /** The balance once those drafts and the new items are settled. */
  projected: number;
  /** Positive: the statement has more than the app will have. */
  diff: number;
  /** What a reconciliation entry has to add; null when it matches within ₹1. */
  delta: number | null;
  dummyType: "CREDIT" | "DEBIT" | null;
};

/**
 * Compares the statement's closing balance with what the account will have.
 * Manual drafts are left out: the statement may contain the same transactions.
 */
export async function checkAccountBalance(
  userId: bigint,
  accountId: bigint,
  closingBalance: number,
  newItems: Pick<StatementDraftItem, "amount" | "direction">[]
): Promise<AccountBalanceCheck> {
  const accRow = await pool.query<{ total_balance: string }>(
    `SELECT total_balance::text FROM accounts WHERE id = $1 AND user_id = $2`,
    [accountId, userId]
  );
  const dbBalance = parseFloat(accRow.rows[0]?.total_balance ?? "0");
  const existingNet = await txRepo.getNetStatementDrafts(pool, userId, accountId);
  const newItemsNet = newItems.reduce((sum, item) => {
    const amt = parseFloat(item.amount);
    return sum + (item.direction === "credit" ? amt : -amt);
  }, 0);

  const projected = dbBalance + existingNet.net + newItemsNet;
  const diff = closingBalance - projected;
  const mismatch = Math.abs(diff) > 1;
  return {
    dbBalance,
    existingNet,
    newItemsNet,
    projected: parseFloat(projected.toFixed(2)),
    diff,
    delta: mismatch ? parseFloat(Math.abs(diff).toFixed(2)) : null,
    dummyType: mismatch ? (diff > 0 ? "CREDIT" : "DEBIT") : null,
  };
}
