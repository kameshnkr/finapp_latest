import type { AccountType } from "../types/domain.js";
import { HttpError } from "./errors.js";

// The app shows the result while typing: keep
// frontend_flutter/lib/utils/names.dart the same.

/** Written in capitals in account names, however they were typed. */
const BANKS = new Set([
  "AU", "BOB", "BOI", "CSB", "DBS", "DCB", "HDFC", "HSBC", "ICICI", "IDBI",
  "IDFC", "IOB", "KVB", "PNB", "RBL", "SBI", "TMB", "UCO",
]);

/** For accounts, budgets and categories, with the "Account" or "Budget" that is added. */
export const MAX_NAME_LENGTH = 20;

/** Only for new names: older ones stay until they are changed. */
export function assertNameFits(name: string): void {
  if (name.length <= MAX_NAME_LENGTH) return;
  throw new HttpError(400, `${name} is too long. Use up to ${MAX_NAME_LENGTH} characters.`);
}

const ACCOUNT = /^(account|acct|acc|a\/c)\.?$/i;

const wordsOf = (name: string): string[] => name.trim().split(/\s+/).filter(Boolean);

const capitalize = (word: string): string => word.charAt(0).toUpperCase() + word.slice(1);

/** Any capital in a word is there on purpose. */
const formatWord = (word: string): string => (word === word.toLowerCase() ? capitalize(word) : word);

/**
 * "my sbi a/c 2" -> "My SBI Account 2". Bank accounts get "Account" at the end
 * unless it is in the name already.
 */
export function formatAccountName(name: string, accountType: AccountType): string {
  const words = wordsOf(name).map((w) => {
    if (BANKS.has(w.toUpperCase())) return w.toUpperCase();
    return accountType === "bank" && ACCOUNT.test(w) ? "Account" : formatWord(w);
  });
  if (words.length > 0 && accountType === "bank" && !words.some((w) => /^accounts?$/i.test(w))) {
    words.push("Account");
  }
  return words.join(" ");
}

/** "goa trip" -> "Goa Trip Budget", unless "Budget" or "Fund" is in the name already. */
export function formatBudgetName(name: string): string {
  const isKind = (w: string) => /^(budget|fund)s?$/i.test(w);
  const words = wordsOf(name).map((w) => (isKind(w) ? capitalize(w.toLowerCase()) : formatWord(w)));
  if (words.length > 0 && !words.some(isKind)) words.push("Budget");
  return words.join(" ");
}
