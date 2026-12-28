import type { AccountType } from "../types/domain.js";
import { HttpError } from "../utils/errors.js";

/**
 * Bank accounts get their transactions from statements only. A manual entry
 * can't be matched with the same transaction in a later statement, so it would
 * be counted twice.
 */
export function assertTakesManualEntries(account: { account_type: AccountType }): void {
  if (account.account_type !== "cash") {
    throw new HttpError(400, "Bank accounts are updated from statements. Upload a statement instead.");
  }
}

export function assertTakesStatements(account: { account_type: AccountType }): void {
  if (account.account_type !== "bank") {
    throw new HttpError(400, "Cash accounts don't have statements. Add the transaction manually.");
  }
}
