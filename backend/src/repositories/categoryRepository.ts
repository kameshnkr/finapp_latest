import type { Pool, PoolClient } from "pg";
import { nextId } from "../utils/id.js";

export type CategoryRow = {
  id: bigint;
  budget_id: bigint;
  name: string;
  estimated: string;
  category_type: string;
  /** Set when deleted. Hidden everywhere, but its past spending still counts. */
  archived_at: Date | null;
  version: number;
  created_at: Date;
  updated_at: Date;
};

const CATEGORY_COLS = `id, budget_id, name, estimated::text, category_type, archived_at,
  version, created_at, updated_at`;

export async function insertCategory(
  client: Pool | PoolClient,
  budgetId: bigint,
  name: string,
  estimated: string,
  categoryType: string = "variable"
): Promise<CategoryRow> {
  const id = nextId();
  // clock_timestamp() keeps the order of those created in one transaction
  const r = await client.query<CategoryRow>(
    `INSERT INTO budget_categories (id, budget_id, name, estimated, category_type, created_at)
     VALUES ($1, $2, $3, $4::numeric, $5, clock_timestamp())
     RETURNING ${CATEGORY_COLS}`,
    [id, budgetId, name, estimated, categoryType]
  );
  return r.rows[0]!;
}

export async function countCategories(
  client: Pool | PoolClient,
  budgetId: bigint
): Promise<number> {
  const r = await client.query<{ c: string }>(
    `SELECT COUNT(*)::text AS c FROM budget_categories WHERE budget_id = $1 AND archived_at IS NULL`,
    [budgetId]
  );
  return Number(r.rows[0]!.c);
}

/** Several at once, listed in the given order. */
export async function insertCategories(
  client: Pool | PoolClient,
  budgetId: bigint,
  categories: { name: string; categoryType: string }[]
): Promise<void> {
  await client.query(
    `INSERT INTO budget_categories (id, budget_id, name, estimated, category_type, created_at)
     SELECT c.id, $1, c.name, 0, c.type, clock_timestamp() + c.n * interval '1 microsecond'
     FROM unnest($2::bigint[], $3::text[], $4::text[]) WITH ORDINALITY AS c(id, name, type, n)`,
    [
      budgetId,
      categories.map(() => nextId()),
      categories.map((c) => c.name),
      categories.map((c) => c.categoryType),
    ]
  );
}

export async function getCategoryName(
  db: Pool | PoolClient,
  budgetId: bigint,
  categoryId: bigint
): Promise<string | null> {
  const r = await db.query<{ name: string }>(
    `SELECT name FROM budget_categories WHERE id = $1 AND budget_id = $2`,
    [categoryId, budgetId]
  );
  return r.rows[0]?.name ?? null;
}

export async function updateCategoryNameAndEstimated(
  client: Pool | PoolClient,
  budgetId: bigint,
  categoryId: bigint,
  name: string,
  estimated: string,
  version: number,
  categoryType: string = "variable"
): Promise<CategoryRow | null> {
  const r = await client.query<CategoryRow>(
    `UPDATE budget_categories SET name = $1, estimated = $2::numeric, category_type = $6,
     version = version + 1, updated_at = now()
     WHERE id = $3 AND budget_id = $4 AND version = $5 AND archived_at IS NULL
     RETURNING ${CATEGORY_COLS}`,
    [name, estimated, categoryId, budgetId, version, categoryType]
  );
  return r.rows[0] ?? null;
}

/** Hides a category. Its row stays so transactions and past periods keep it. */
export async function archiveCategory(
  client: Pool | PoolClient,
  budgetId: bigint,
  categoryId: bigint
): Promise<boolean> {
  const r = await client.query(
    `UPDATE budget_categories
     SET archived_at = now(), version = version + 1, updated_at = now()
     WHERE id = $1 AND budget_id = $2 AND archived_at IS NULL`,
    [categoryId, budgetId]
  );
  return (r.rowCount ?? 0) > 0;
}

// ---------------------------------------------------------------------------
// Batch variants (avoid N+1 when listing multiple budgets)
// ---------------------------------------------------------------------------

/**
 * Fetch all categories, including archived ones, for multiple budgets in one query.
 * Returns rows ordered by budget_id, created_at for consistent grouping.
 */
export async function listCategoriesForBudgets(
  db: Pool | PoolClient,
  budgetIds: bigint[]
): Promise<CategoryRow[]> {
  if (budgetIds.length === 0) return [];
  const r = await db.query<CategoryRow>(
    `SELECT ${CATEGORY_COLS}
     FROM budget_categories
     WHERE budget_id = ANY($1::bigint[])
     ORDER BY budget_id, created_at ASC, id ASC`,
    [budgetIds]
  );
  return r.rows;
}
