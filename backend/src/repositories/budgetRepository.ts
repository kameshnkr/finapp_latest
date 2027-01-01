import type { Pool, PoolClient } from "pg";
import { nextId } from "../utils/id.js";
import type { BudgetTemplate, ResetType, ResetSchedule } from "../types/domain.js";

type Db = Pool | PoolClient;

export type BudgetRow = {
  id: bigint;
  user_id: bigint;
  name: string;
  reset_type: ResetType;
  reset_schedule: ResetSchedule | null;
  category_order: unknown;
  template: BudgetTemplate | null;
  /** null while in use. */
  disabled_at: Date | null;
  version: number;
  created_at: Date;
  updated_at: Date;
};

const BUDGET_COLS = `
  id, user_id, name,
  reset_type, reset_schedule,
  category_order, template, disabled_at, version, created_at, updated_at`;

export async function countBudgetsForUser(db: Db, userId: bigint): Promise<number> {
  const r = await db.query<{ c: string }>(
    `SELECT COUNT(*)::text AS c FROM budgets WHERE user_id = $1`,
    [userId]
  );
  return Number(r.rows[0]?.c ?? 0);
}

/** Disabled ones too. */
export async function listBudgets(db: Db, userId: bigint): Promise<BudgetRow[]> {
  const r = await db.query<BudgetRow>(
    `SELECT ${BUDGET_COLS} FROM budgets WHERE user_id = $1 ORDER BY created_at ASC, id ASC`,
    [userId]
  );
  return r.rows;
}

/** The budget other than [exceptId] with this name, ignoring case. Disabled ones too. */
export async function findBudgetByName(
  db: Db,
  userId: bigint,
  name: string,
  exceptId: bigint | null = null
): Promise<Pick<BudgetRow, "name" | "disabled_at"> | null> {
  const r = await db.query<Pick<BudgetRow, "name" | "disabled_at">>(
    `SELECT name, disabled_at FROM budgets
     WHERE user_id = $1 AND lower(name) = lower($2) AND id IS DISTINCT FROM $3::bigint LIMIT 1`,
    [userId, name, exceptId]
  );
  return r.rows[0] ?? null;
}

export async function getBudgetForUser(
  db: Db,
  userId: bigint,
  budgetId: bigint
): Promise<BudgetRow | null> {
  const r = await db.query<BudgetRow>(
    `SELECT ${BUDGET_COLS} FROM budgets WHERE id = $1 AND user_id = $2`,
    [budgetId, userId]
  );
  return r.rows[0] ?? null;
}

/** Same as getBudgetForUser, but holds the row until the transaction ends. */
export async function lockBudgetForUser(
  client: PoolClient,
  userId: bigint,
  budgetId: bigint
): Promise<BudgetRow | null> {
  const r = await client.query<BudgetRow>(
    `SELECT ${BUDGET_COLS} FROM budgets WHERE id = $1 AND user_id = $2 FOR UPDATE`,
    [budgetId, userId]
  );
  return r.rows[0] ?? null;
}

export async function insertBudget(
  db: Db,
  userId: bigint,
  name: string,
  resetType: ResetType,
  resetSchedule: ResetSchedule | null,
  template: BudgetTemplate | null = null
): Promise<BudgetRow> {
  const id = nextId();
  // Not now(): that is the same for everything created in one transaction, and
  // budgets are listed in the order they were created
  const r = await db.query<BudgetRow>(
    `INSERT INTO budgets (
       id, user_id, name,
       reset_type, reset_schedule, category_order, template, created_at
     ) VALUES ($1, $2, $3, $4, $5::jsonb, '[]'::jsonb, $6, clock_timestamp())
     RETURNING ${BUDGET_COLS}`,
    [
      id, userId, name,
      resetType, resetSchedule ? JSON.stringify(resetSchedule) : null,
      template,
    ]
  );
  return r.rows[0]!;
}

export async function updateBudgetMeta(
  db: Db,
  userId: bigint,
  budgetId: bigint,
  name: string,
  resetType: ResetType,
  resetSchedule: ResetSchedule | null,
  version: number
): Promise<BudgetRow | null> {
  const r = await db.query<BudgetRow>(
    `UPDATE budgets
     SET name           = $1,
         reset_type     = $2,
         reset_schedule = $3::jsonb,
         version        = version + 1,
         updated_at     = now()
     WHERE id = $4 AND user_id = $5 AND version = $6
     RETURNING ${BUDGET_COLS}`,
    [
      name, resetType, resetSchedule ? JSON.stringify(resetSchedule) : null,
      budgetId, userId, version,
    ]
  );
  return r.rows[0] ?? null;
}

export async function setBudgetDisabled(
  db: Db,
  budgetId: bigint,
  disabled: boolean
): Promise<void> {
  await db.query(
    `UPDATE budgets
     SET disabled_at = CASE WHEN $2 THEN now() END, version = version + 1, updated_at = now()
     WHERE id = $1`,
    [budgetId, disabled]
  );
}

export async function updateCategoryOrder(
  db: Db,
  userId: bigint,
  budgetId: bigint,
  order: bigint[]
): Promise<void> {
  await db.query(
    `UPDATE budgets
     SET category_order = $1::jsonb,
         version        = version + 1,
         updated_at     = now()
     WHERE id = $2 AND user_id = $3`,
    [JSON.stringify(order.map(String)), budgetId, userId]
  );
}
