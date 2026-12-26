import type { Pool, PoolClient } from "pg";
import { nextId } from "../utils/id.js";
import type { CalendarDate } from "../utils/calendarDate.js";

type Db = Pool | PoolClient;

export type BudgetPeriodRow = {
  id: bigint;
  budget_id: bigint;
  /** null = since the beginning */
  start_date: CalendarDate | null;
  /** Exclusive: first day of the next period. null = open-ended. */
  end_date: CalendarDate | null;
  /** null = the active period */
  closed_at: Date | null;
  closing_funds: string | null;
};

const PERIOD_COLS = `id, budget_id, start_date, end_date, closed_at, closing_funds::text`;

/** True when a date falls inside period `p`. Written so the date index can be used. */
const inPeriod = (dateExpr: string) => `
  ${dateExpr} >= COALESCE(p.start_date, '-infinity'::date)
  AND ${dateExpr} < COALESCE(p.end_date, 'infinity'::date)`;

// ---------------------------------------------------------------------------
// Reading periods
// ---------------------------------------------------------------------------

/** Active period of each budget, keyed by budget id. */
export async function getActivePeriods(
  db: Db,
  budgetIds: bigint[]
): Promise<Map<string, BudgetPeriodRow>> {
  if (budgetIds.length === 0) return new Map();
  const r = await db.query<BudgetPeriodRow>(
    `SELECT ${PERIOD_COLS} FROM budget_periods
     WHERE budget_id = ANY($1::bigint[]) AND closed_at IS NULL`,
    [budgetIds]
  );
  return new Map(r.rows.map((p) => [p.budget_id.toString(), p]));
}

export async function getFirstPeriod(
  db: Db,
  budgetId: bigint
): Promise<BudgetPeriodRow | null> {
  const r = await db.query<BudgetPeriodRow>(
    `SELECT ${PERIOD_COLS} FROM budget_periods
     WHERE budget_id = $1 ORDER BY start_date ASC NULLS FIRST LIMIT 1`,
    [budgetId]
  );
  return r.rows[0] ?? null;
}

/** Finished periods, newest first. */
export async function listClosedPeriods(
  db: Db,
  budgetId: bigint
): Promise<BudgetPeriodRow[]> {
  const r = await db.query<BudgetPeriodRow>(
    `SELECT ${PERIOD_COLS} FROM budget_periods
     WHERE budget_id = $1 AND closed_at IS NOT NULL
     ORDER BY end_date DESC`,
    [budgetId]
  );
  return r.rows;
}

export type PeriodCategoryRow = {
  period_id: bigint;
  category_id: bigint;
  estimated: string;
};

export async function listPeriodCategories(
  db: Db,
  periodIds: bigint[]
): Promise<PeriodCategoryRow[]> {
  if (periodIds.length === 0) return [];
  const r = await db.query<PeriodCategoryRow>(
    `SELECT period_id, category_id, estimated::text
     FROM budget_period_categories WHERE period_id = ANY($1::bigint[])`,
    [periodIds]
  );
  return r.rows;
}

// ---------------------------------------------------------------------------
// Spent
// ---------------------------------------------------------------------------

/**
 * The ONLY place spent is worked out: settled expenses minus refunds, by
 * transaction date. Transfers and balance adjustments are never spending.
 * Expenses without a category are left out, as they always have been.
 *
 * Returns periodId -> categoryId -> spent. If a budget ever grows too large to
 * total live, a saved cutoff total can be added here without touching callers.
 */
export async function sumSpentByCategory(
  db: Db,
  periodIds: bigint[]
): Promise<Map<string, Map<string, string>>> {
  const result = new Map<string, Map<string, string>>();
  if (periodIds.length === 0) return result;
  const r = await db.query<{ period_id: bigint; category_id: bigint; spent: string }>(
    `SELECT p.id AS period_id, t.category_id,
            SUM(CASE WHEN t.transaction_type = 'expense' THEN t.amount ELSE -t.amount END)::text AS spent
     FROM budget_periods p
     JOIN transactions t
       ON t.budget_id = p.budget_id
      AND t.status = 'settled'
      AND t.transaction_type IN ('expense', 'expense_refund')
      AND t.category_id IS NOT NULL
      AND ${inPeriod("t.transaction_date")}
     WHERE p.id = ANY($1::bigint[])
     GROUP BY p.id, t.category_id`,
    [periodIds]
  );
  for (const row of r.rows) {
    const key = row.period_id.toString();
    if (!result.has(key)) result.set(key, new Map());
    result.get(key)!.set(row.category_id.toString(), row.spent);
  }
  return result;
}

export async function hasSettledBefore(
  db: Db,
  budgetId: bigint,
  date: CalendarDate
): Promise<boolean> {
  const r = await db.query(
    `SELECT 1 FROM transactions
     WHERE budget_id = $1 AND status = 'settled' AND transaction_date < $2::date
     LIMIT 1`,
    [budgetId, date]
  );
  return (r.rowCount ?? 0) > 0;
}

export type PeriodPlacement = {
  start_date: CalendarDate | null;
  end_date: CalendarDate | null;
  /** null when the dates fall outside every period of the budget */
  is_active: boolean | null;
  count: number;
};

/** How many of the given dates fall in each period of the budget, oldest first. */
export async function countDatesByPeriod(
  db: Db,
  budgetId: bigint,
  dates: CalendarDate[]
): Promise<PeriodPlacement[]> {
  const r = await db.query<PeriodPlacement>(
    `SELECT p.start_date, p.end_date,
            CASE WHEN p.id IS NOT NULL THEN p.closed_at IS NULL END AS is_active,
            COUNT(*)::int AS count
     FROM unnest($2::date[]) AS d(day)
     LEFT JOIN budget_periods p ON p.budget_id = $1 AND ${inPeriod("d.day")}
     GROUP BY p.id, p.start_date, p.end_date, p.closed_at
     ORDER BY p.end_date ASC NULLS LAST`,
    [budgetId, dates]
  );
  return r.rows;
}

// ---------------------------------------------------------------------------
// Changing periods (callers hold the budget row lock)
// ---------------------------------------------------------------------------

export async function insertActivePeriod(
  db: Db,
  budgetId: bigint,
  startDate: CalendarDate | null,
  endDate: CalendarDate | null
): Promise<BudgetPeriodRow> {
  const r = await db.query<BudgetPeriodRow>(
    `INSERT INTO budget_periods (id, budget_id, start_date, end_date)
     VALUES ($1, $2, $3::date, $4::date)
     RETURNING ${PERIOD_COLS}`,
    [nextId(), budgetId, startDate, endDate]
  );
  return r.rows[0]!;
}

export async function updatePeriodDates(
  db: Db,
  periodId: bigint,
  startDate: CalendarDate | null,
  endDate: CalendarDate | null
): Promise<BudgetPeriodRow> {
  const r = await db.query<BudgetPeriodRow>(
    `UPDATE budget_periods SET start_date = $2::date, end_date = $3::date
     WHERE id = $1 RETURNING ${PERIOD_COLS}`,
    [periodId, startDate, endDate]
  );
  return r.rows[0]!;
}

/** Saves the live category estimates against a period. */
async function saveEstimates(db: Db, periodId: bigint, budgetId: bigint): Promise<void> {
  await db.query(
    `INSERT INTO budget_period_categories (period_id, category_id, estimated)
     SELECT $1, id, estimated FROM budget_categories
     WHERE budget_id = $2 AND archived_at IS NULL`,
    [periodId, budgetId]
  );
}

/**
 * Ends a period: saves its estimates and closing funds.
 *
 * Transactions dated on or after the end may already be settled (the period can
 * be closed days late), so their effect is taken back out of today's funds.
 */
export async function closePeriod(
  db: Db,
  period: BudgetPeriodRow,
  endDate: CalendarDate
): Promise<void> {
  await saveEstimates(db, period.id, period.budget_id);
  await db.query(
    `UPDATE budget_periods
     SET end_date = $2::date,
         closed_at = now(),
         closing_funds =
           (SELECT COALESCE(SUM(amount), 0) FROM account_budget_allocations WHERE budget_id = $3)
           - (SELECT COALESCE(SUM(CASE WHEN direction = 'credit' THEN amount ELSE -amount END), 0)
              FROM transactions
              WHERE budget_id = $3 AND status = 'settled' AND transaction_date >= $2::date)
     WHERE id = $1`,
    [period.id, endDate, period.budget_id]
  );
}

/** Adds a finished period before the first one. Its closing funds were never known. */
export async function insertEarlierPeriod(
  db: Db,
  budgetId: bigint,
  startDate: CalendarDate,
  endDate: CalendarDate
): Promise<void> {
  const id = nextId();
  await db.query(
    `INSERT INTO budget_periods (id, budget_id, start_date, end_date, closed_at)
     VALUES ($1, $2, $3::date, $4::date, now())`,
    [id, budgetId, startDate, endDate]
  );
  await saveEstimates(db, id, budgetId);
}

/** A late transaction changes what was left at the end of every period after its date. */
export async function adjustClosingFunds(
  db: Db,
  budgetId: bigint,
  transactionDate: CalendarDate,
  delta: string
): Promise<void> {
  await db.query(
    `UPDATE budget_periods SET closing_funds = closing_funds + $3::numeric
     WHERE budget_id = $1 AND closed_at IS NOT NULL AND end_date > $2::date`,
    [budgetId, transactionDate, delta]
  );
}
