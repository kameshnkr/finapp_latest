export type Direction = "credit" | "debit";

export type JobStatus =
  | "UPLOADING"
  | "PROCESSING"
  | "VALIDATING"
  | "SAVING"
  | "COMPLETED"
  | "FAILED"
  | "AWAITING_CONFIRMATION"
  | "REJECTED";
/** Where an account gets its transactions: statements or manual entries. */
export type AccountType = "bank" | "cash";

export type TxStatus = "draft" | "settled";
export type TxSource = "manual" | "gmail" | "statement";
export type TransactionType = "expense" | "expense_refund" | "transfer" | "balance_adjustment";

export type ResetType = "scheduled" | "manual";

/** Default budget with recommended categories. */
export type BudgetTemplate = "monthly";

export type ResetSchedule = {
  type: "every_month_on_date";
  /** Day of month (1–28). null when is_last_day_of_month is true. */
  date: number | null;
  /** When true, reset happens on the actual last day of each month (handles Feb, 30-day months, etc.). */
  is_last_day_of_month: boolean;
};
