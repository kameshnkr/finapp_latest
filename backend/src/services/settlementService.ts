import type { PoolClient } from "pg";
import * as accountRepo from "../repositories/accountRepository.js";
import * as allocationRepo from "../repositories/allocationRepository.js";
import * as periodRepo from "../repositories/budgetPeriodRepository.js";
import type { TransactionRow } from "../repositories/transactionRepository.js";
import type { TransactionType } from "../types/domain.js";
import { assertEnabled, HttpError } from "../utils/errors.js";

/**
 * Settling moves real money only: the account balance and the budget's funds.
 * Spent is not touched here. It is totalled from settled transactions by their
 * date (see budgetPeriodRepository.sumSpentByCategory).
 */

function num(s: string): number {
  return parseFloat(s);
}

async function assertBudgetOwned(
  client: PoolClient,
  userId: bigint,
  budgetId: bigint
): Promise<void> {
  const r = await client.query(
    `SELECT 1 FROM budgets WHERE id = $1 AND user_id = $2`,
    [budgetId, userId]
  );
  if (r.rowCount === 0) throw new HttpError(404, "Budget not found");
}

/** A deleted category is only allowed when the transaction is already in it. */
async function assertCategoryInBudget(
  client: PoolClient,
  budgetId: bigint,
  categoryId: bigint,
  currentCategoryId: bigint | null
): Promise<void> {
  const r = await client.query(
    `SELECT 1 FROM budget_categories
     WHERE id = $1 AND budget_id = $2 AND (archived_at IS NULL OR id = $3)`,
    [categoryId, budgetId, currentCategoryId]
  );
  if (r.rowCount === 0) throw new HttpError(404, "Category not found");
}

/** Changes the account balance and, when there is a budget, that budget's funds. */
async function moveMoney(
  client: PoolClient,
  userId: bigint,
  tx: TransactionRow,
  budgetId: bigint | null,
  delta: string
): Promise<void> {
  const acc = await accountRepo.adjustAccountBalance(client, userId, tx.account_id, delta);
  if (!acc) throw new HttpError(404, "Account not found");
  // Settling, editing and undoing all come through here
  assertEnabled(acc);
  // Without a budget the change flows into the unallocated pool implicitly.
  if (budgetId === null) return;
  await allocationRepo.adjustAllocation(client, tx.account_id, budgetId, delta);
  if (tx.transaction_date) {
    await periodRepo.adjustClosingFunds(client, budgetId, tx.transaction_date, delta);
  }
}

/** Signed effect of a transaction on its account balance. */
function balanceDelta(tx: TransactionRow, type: TransactionType): number {
  const amt = num(tx.amount);
  if (type === "expense") return -amt;
  if (type === "expense_refund") return amt;
  return tx.direction === "debit" ? -amt : amt;
}

export async function applySettlement(
  client: PoolClient,
  userId: bigint,
  tx: TransactionRow,
  transactionType: TransactionType,
  budgetId: bigint | null,
  categoryId: bigint | null,
  currentCategoryId: bigint | null = null
): Promise<void> {
  // Checked with or without a budget: the type decides which way the balance moves
  if (transactionType === "expense" && tx.direction !== "debit") {
    throw new HttpError(400, "Expense is only for money going out");
  }
  if (transactionType === "expense_refund" && tx.direction !== "credit") {
    throw new HttpError(400, "Refund is only for money coming in");
  }

  if (transactionType === "transfer") {
    if (categoryId !== null) throw new HttpError(400, "Transfer must not include a category");
    if (budgetId !== null) await assertBudgetOwned(client, userId, budgetId);
  } else if (budgetId !== null) {
    if (!categoryId) throw new HttpError(400, "Category required when budget is specified");
    await assertBudgetOwned(client, userId, budgetId);
    await assertCategoryInBudget(client, budgetId, categoryId, currentCategoryId);
  }

  await moveMoney(client, userId, tx, budgetId, balanceDelta(tx, transactionType).toFixed(2));
}

export async function revertSettlement(
  client: PoolClient,
  userId: bigint,
  tx: TransactionRow
): Promise<void> {
  if (tx.status !== "settled" || !tx.transaction_type) return;

  // Balance-adjustment transactions are system records created during account
  // balance adjustments.  They are not user-editable and should not be reversed
  // through the normal settlement revert path.
  if (tx.transaction_type === "balance_adjustment") return;

  // Reversed in full even without a category: older versions of the app cleared
  // the category of a transaction when that category was deleted.
  await moveMoney(
    client, userId, tx, tx.budget_id, (-balanceDelta(tx, tx.transaction_type)).toFixed(2)
  );
}
