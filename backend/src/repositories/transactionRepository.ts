import type { Pool, PoolClient } from "pg";
import { USER_TIMEZONE } from "../config/constants.js";
import { nextId } from "../utils/id.js";
import type { Direction, TransactionType, TxStatus } from "../types/domain.js";

export type TransactionRow = {
  id: bigint;
  user_id: bigint;
  account_id: bigint;
  budget_id: bigint | null;
  category_id: bigint | null;
  direction: Direction;
  amount: string;
  status: TxStatus;
  source: string;
  transaction_type: TransactionType | null;
  description: string | null;
  description_readable: string | null;
  note: string | null;
  settled_at: Date | null;
  transaction_date: string | null; // YYYY-MM-DD string (pg DATE parsed as string, not Date)
  fingerprint: string | null;
  statement_seq: number | null;
  version: number;
  created_at: Date;
  updated_at: Date;
};

export async function insertDraft(
  client: Pool | PoolClient,
  userId: bigint,
  accountId: bigint,
  direction: Direction,
  amount: string,
  note: string | null,
  transactionDate: string // YYYY-MM-DD
): Promise<TransactionRow> {
  const id = nextId();
  const r = await client.query<TransactionRow>(
    `INSERT INTO transactions (
       id, user_id, account_id, direction, amount, status, source, note, transaction_date
     ) VALUES ($1, $2, $3, $4, $5::numeric, 'draft', 'manual', $6, $7::date)
     RETURNING id, user_id, account_id, budget_id, category_id, direction, amount::text, status, source,
       transaction_type, description, description_readable, note, settled_at, transaction_date, fingerprint, statement_seq, version, created_at, updated_at`,
    [id, userId, accountId, direction, amount, note, transactionDate]
  );
  return r.rows[0]!;
}

type Db = Pool | PoolClient;

export type PagedResult = {
  rows: TransactionRow[];
  hasMore: boolean;
};

export type PageParams = {
  userId: bigint;
  status: TxStatus;
  from: Date;
  to: Date;
  limit: number;
  /** Position of the last row already loaded; the page starts after it. */
  cursor?: PageCursor;
  /** Any of these accounts; empty or undefined = every account. */
  accountIds?: bigint[];
  /** null = unallocated only, undefined = every budget. */
  budgetId?: bigint | null;
  /** Any of these categories; empty or undefined = every category. */
  categoryIds?: bigint[];
};

/** Must hold every column the list is sorted by, or rows get skipped or repeated. */
export type PageCursor = {
  date: string; // YYYY-MM-DD
  statementSeq: number | null;
  id: bigint;
};

const SELECT_COLS = `id, user_id, account_id, budget_id, category_id, direction, amount::text, status, source,
  transaction_type, description, description_readable, note, settled_at, transaction_date, fingerprint, statement_seq, version, created_at, updated_at`;

export async function listTransactionsPaged(
  pool: Db,
  params: PageParams
): Promise<PagedResult> {
  const { userId, status, from, to, limit, cursor, accountIds, budgetId, categoryIds } = params;
  const statusLiteral = status === "draft" ? "'draft'" : "'settled'";

  const values: unknown[] = [userId, from, to];
  const bind = (value: unknown) => `$${values.push(value)}`;
  const extra: string[] = [];
  if (accountIds?.length) {
    extra.push(`AND account_id = ANY(${bind(accountIds)}::bigint[])`);
  }
  if (budgetId === null) {
    extra.push("AND budget_id IS NULL");
  } else if (budgetId !== undefined) {
    extra.push(`AND budget_id = ${bind(budgetId)}`);
  }
  if (categoryIds?.length) {
    extra.push(`AND category_id = ANY(${bind(categoryIds)}::bigint[])`);
  }
  if (cursor) {
    // -1 sorts manual transactions (no statement position) last within a day.
    extra.push(
      `AND (transaction_date, COALESCE(statement_seq, -1), id)
         < (${bind(cursor.date)}::date, ${bind(cursor.statementSeq ?? -1)}::int, ${bind(cursor.id)}::bigint)`
    );
  }

  // from/to arrive as full ISO timestamptz strings from the frontend; compare
  // them as calendar days in the user's timezone, like transaction_date itself.
  const r = await pool.query<TransactionRow>(
    `SELECT ${SELECT_COLS}
     FROM transactions
     WHERE user_id = $1
       AND status = ${statusLiteral}
       AND transaction_date >= ($2::timestamptz AT TIME ZONE '${USER_TIMEZONE}')::date
       AND transaction_date <= ($3::timestamptz AT TIME ZONE '${USER_TIMEZONE}')::date
       ${extra.join("\n       ")}
     ORDER BY transaction_date DESC, COALESCE(statement_seq, -1) DESC, id DESC
     LIMIT ${bind(limit + 1)}`,
    values
  );

  const rows = r.rows;
  const hasMore = rows.length > limit;
  return { rows: rows.slice(0, limit), hasMore };
}

export type DraftSummary = {
  count: number;
  /** How many of them came from a statement. */
  uploadedCount: number;
  oldestDate: string | null; // YYYY-MM-DD
  latestDate: string | null; // YYYY-MM-DD
};

/** Every draft that can show up in the drafts list, whatever its date. */
export async function getDraftSummary(db: Db, userId: bigint): Promise<DraftSummary> {
  const r = await db.query<DraftSummary>(
    `SELECT COUNT(*)::int AS count,
            (COUNT(*) FILTER (WHERE source = 'statement'))::int AS "uploadedCount",
            MIN(transaction_date) AS "oldestDate",
            MAX(transaction_date) AS "latestDate"
     FROM transactions
     WHERE user_id = $1 AND status = 'draft' AND transaction_date IS NOT NULL`,
    [userId]
  );
  return r.rows[0]!;
}

/** The drafts left of one statement upload. */
export type DraftUpload = {
  /** Id of one of its drafts, which stands for the whole upload. */
  id: string;
  accountId: string;
  count: number;
  fromDate: string; // YYYY-MM-DD
  toDate: string; // YYYY-MM-DD
  uploadedAt: Date;
};

/**
 * Statement uploads that still have drafts, newest first. Everything an upload
 * adds is saved in one DB transaction, so its rows share the same created_at.
 */
export async function listDraftUploads(db: Db, userId: bigint): Promise<DraftUpload[]> {
  const r = await db.query<DraftUpload>(
    `SELECT MIN(id)::text AS id,
            account_id::text AS "accountId",
            COUNT(*)::int AS count,
            MIN(transaction_date) AS "fromDate",
            MAX(transaction_date) AS "toDate",
            created_at AS "uploadedAt"
     FROM transactions
     WHERE user_id = $1 AND status = 'draft' AND source = 'statement'
       AND transaction_date IS NOT NULL
     GROUP BY account_id, created_at
     ORDER BY created_at DESC`,
    [userId]
  );
  return r.rows;
}

/**
 * Deletes the drafts of the upload that [txId] belongs to. Settled ones stay.
 * Returns how many were deleted.
 */
export async function deleteDraftUpload(db: Db, userId: bigint, txId: bigint): Promise<number> {
  const r = await db.query(
    `DELETE FROM transactions t
     USING transactions u
     WHERE u.id = $2 AND u.user_id = $1 AND u.source = 'statement'
       AND t.user_id = $1
       AND t.account_id = u.account_id
       AND t.created_at = u.created_at
       AND t.source = 'statement'
       AND t.status = 'draft'`,
    [userId, txId]
  );
  return r.rowCount ?? 0;
}

/** Only those that can be seen: a draft without a date isn't listed anywhere. */
export async function countDraftsInAccount(db: Db, accountId: bigint): Promise<number> {
  const r = await db.query<{ count: number }>(
    `SELECT COUNT(*)::int AS count FROM transactions
     WHERE account_id = $1 AND status = 'draft' AND transaction_date IS NOT NULL`,
    [accountId]
  );
  return r.rows[0]!.count;
}

export async function deleteTransactions(db: Db, ids: bigint[]): Promise<void> {
  await db.query(`DELETE FROM transactions WHERE id = ANY($1::bigint[])`, [ids]);
}

export async function listTransactions(
  pool: Db,
  userId: bigint,
  status: TxStatus
): Promise<TransactionRow[]> {
  const order =
    status === "draft"
      ? `ORDER BY created_at ASC`
      : `ORDER BY settled_at DESC NULLS LAST, updated_at DESC`;
  const r = await pool.query<TransactionRow>(
    `SELECT ${SELECT_COLS}
     FROM transactions WHERE user_id = $1 AND status = $2 ${order}`,
    [userId, status]
  );
  return r.rows;
}

export async function getTransactionForUser(
  pool: Pool | PoolClient,
  userId: bigint,
  txId: bigint
): Promise<TransactionRow | null> {
  const r = await pool.query<TransactionRow>(
    `SELECT id, user_id, account_id, budget_id, category_id, direction, amount::text, status, source,
            transaction_type, description, description_readable, note, settled_at, transaction_date, fingerprint, statement_seq, version, created_at, updated_at
     FROM transactions WHERE id = $1 AND user_id = $2`,
    [txId, userId]
  );
  return r.rows[0] ?? null;
}

export async function lockTransactionsForUser(
  client: Pool | PoolClient,
  userId: bigint,
  ids: bigint[]
): Promise<TransactionRow[]> {
  if (ids.length === 0) return [];
  const r = await client.query<TransactionRow>(
    `SELECT id, user_id, account_id, budget_id, category_id, direction, amount::text, status, source,
            transaction_type, description, description_readable, note, settled_at, transaction_date, fingerprint, statement_seq, version, created_at, updated_at
     FROM transactions WHERE user_id = $1 AND id = ANY($2::bigint[]) FOR UPDATE`,
    [userId, ids]
  );
  return r.rows;
}

export async function settleTransactions(
  client: Pool | PoolClient,
  ids: bigint[],
  budgetId: bigint | null,
  categoryId: bigint | null,
  transactionType: TransactionType
): Promise<void> {
  if (ids.length === 0) return;
  await client.query(
    `UPDATE transactions SET
       status = 'settled',
       budget_id = $2,
       category_id = $3,
       transaction_type = $4,
       settled_at = now(),
       updated_at = now(),
       version = version + 1
     WHERE id = ANY($1::bigint[])`,
    [ids, budgetId, categoryId, transactionType]
  );
}

export async function updateSettledTransaction(
  client: Pool | PoolClient,
  userId: bigint,
  txId: bigint,
  patch: {
    accountId: bigint;
    budgetId: bigint | null;
    categoryId: bigint | null;
    direction: Direction;
    amount: string;
    transactionType: TransactionType;
    note: string | null;
    version: number;
  }
): Promise<TransactionRow | null> {
  const r = await client.query<TransactionRow>(
    `UPDATE transactions SET
       account_id = $1,
       budget_id = $2,
       category_id = $3,
       direction = $4,
       amount = $5::numeric,
       transaction_type = $6,
       note = $7,
       updated_at = now(),
       version = version + 1
     WHERE id = $8 AND user_id = $9 AND status = 'settled' AND version = $10
     RETURNING id, user_id, account_id, budget_id, category_id, direction, amount::text, status, source,
       transaction_type, description, description_readable, note, settled_at, transaction_date, fingerprint, statement_seq, version, created_at, updated_at`,
    [
      patch.accountId,
      patch.budgetId,
      patch.categoryId,
      patch.direction,
      patch.amount,
      patch.transactionType,
      patch.note,
      txId,
      userId,
      patch.version,
    ]
  );
  return r.rows[0] ?? null;
}

// ── Statement upload helpers ─────────────────────────────────────────────────

export type StatementDraftItem = {
  direction: Direction;
  amount: string;
  description: string;
  descriptionReadable: string | null;
  transactionDate: string; // YYYY-MM-DD
  statementSeq: number;    // position in statement (0-based), used for ordering
  balanceAfter: string | null; // running balance on the row, if the statement has one
  fingerprint: string;
};

export type LegacyFingerprintUpgrade = {
  id: string;
  fingerprint: string;
  balanceAfter: string | null;
};

/**
 * Batch-check which fingerprints already exist for a given user.
 * Returns the set of fingerprints that are already in the DB.
 */
export async function findExistingFingerprints(
  db: Pool | PoolClient,
  fingerprints: string[],
  userId: bigint
): Promise<Set<string>> {
  if (fingerprints.length === 0) return new Set();
  const r = await db.query<{ fingerprint: string }>(
    `SELECT fingerprint FROM transactions
     WHERE user_id = $1 AND fingerprint = ANY($2::text[])`,
    [userId, fingerprints]
  );
  return new Set(r.rows.map((row) => row.fingerprint));
}

export type StatementDraftNet = {
  netCredits: number;
  netDebits: number;
  /** netCredits - netDebits */
  net: number;
};

/**
 * Returns the net of all existing statement-sourced draft transactions for an account.
 * Only source='statement' rows are included to avoid double-counting manual drafts
 * that might correspond to transactions also present in a new upload.
 */
export async function getNetStatementDrafts(
  db: Pool | PoolClient,
  userId: bigint,
  accountId: bigint
): Promise<StatementDraftNet> {
  const r = await db.query<{ net_credits: string; net_debits: string }>(
    `SELECT
       COALESCE(SUM(CASE WHEN direction = 'credit' THEN amount ELSE 0 END), 0)::text AS net_credits,
       COALESCE(SUM(CASE WHEN direction = 'debit'  THEN amount ELSE 0 END), 0)::text AS net_debits
     FROM transactions
     WHERE user_id = $1
       AND account_id = $2
       AND status = 'draft'
       AND source = 'statement'`,
    [userId, accountId]
  );
  const netCredits = parseFloat(r.rows[0]?.net_credits ?? "0");
  const netDebits  = parseFloat(r.rows[0]?.net_debits  ?? "0");
  return { netCredits, netDebits, net: netCredits - netDebits };
}

/**
 * Bulk-insert statement draft transactions.
 * Uses ON CONFLICT DO NOTHING on the partial fingerprint index as a safety net
 * against race conditions (pre-check via findExistingFingerprints is the primary guard).
 * Returns the number of rows actually inserted.
 */
export async function insertStatementDrafts(
  db: Pool | PoolClient,
  userId: bigint,
  accountId: bigint,
  items: StatementDraftItem[]
): Promise<number> {
  if (items.length === 0) return 0;

  const values: unknown[] = [];
  const rows: string[] = [];
  let p = 1;

  for (const item of items) {
    const id = nextId();
    rows.push(
      `($${p}, $${p + 1}, $${p + 2}, $${p + 3}, $${p + 4}::numeric, 'draft', 'statement', $${p + 5}, $${p + 6}, $${p + 7}::date, $${p + 8}, $${p + 9}::int, $${p + 10}::numeric)`
    );
    values.push(
      id,
      userId,
      accountId,
      item.direction,
      item.amount,
      item.description,
      item.descriptionReadable,
      item.transactionDate,
      item.fingerprint,
      item.statementSeq,
      item.balanceAfter
    );
    p += 11;
  }

  const result = await db.query(
    `INSERT INTO transactions
       (id, user_id, account_id, direction, amount, status, source, description, description_readable, transaction_date, fingerprint, statement_seq, balance_after)
     VALUES ${rows.join(", ")}
     ON CONFLICT (fingerprint) WHERE fingerprint IS NOT NULL DO NOTHING`,
    values
  );
  return result.rowCount ?? 0;
}

/** Statement rows in a date range that still carry an old-style fingerprint. */
export async function findLegacyStatementRows(
  db: Pool | PoolClient,
  params: {
    userId: bigint;
    accountId: bigint;
    from: string;
    to: string;
    currentPrefix: string;
    excludeDescriptions: string[];
  }
): Promise<{ id: string; transaction_date: string; amount: string; direction: Direction }[]> {
  const r = await db.query<{
    id: string;
    transaction_date: string;
    amount: string;
    direction: Direction;
  }>(
    `SELECT id::text, transaction_date, amount::text, direction
     FROM transactions
     WHERE user_id = $1
       AND account_id = $2
       AND source = 'statement'
       AND transaction_date BETWEEN $3::date AND $4::date
       AND fingerprint IS NOT NULL
       AND NOT starts_with(fingerprint, $5)
       AND NOT (COALESCE(description, '') = ANY($6::text[]))
     ORDER BY transaction_date, statement_seq NULLS LAST, id`,
    [
      params.userId,
      params.accountId,
      params.from,
      params.to,
      params.currentPrefix,
      params.excludeDescriptions,
    ]
  );
  return r.rows;
}

/** Only touches the fingerprint and balance; everything the user sees is kept. */
export async function upgradeLegacyFingerprints(
  db: Pool | PoolClient,
  userId: bigint,
  upgrades: LegacyFingerprintUpgrade[],
  currentPrefix: string
): Promise<void> {
  if (upgrades.length === 0) return;
  await db.query(
    `UPDATE transactions t
     SET fingerprint = u.fingerprint, balance_after = u.balance_after
     FROM unnest($2::bigint[], $3::text[], $4::numeric[]) AS u(id, fingerprint, balance_after)
     WHERE t.id = u.id
       AND t.user_id = $1
       AND NOT starts_with(t.fingerprint, $5)
       AND NOT EXISTS (SELECT 1 FROM transactions x WHERE x.fingerprint = u.fingerprint)`,
    [
      userId,
      upgrades.map((u) => u.id),
      upgrades.map((u) => u.fingerprint),
      upgrades.map((u) => u.balanceAfter),
      currentPrefix,
    ]
  );
}
