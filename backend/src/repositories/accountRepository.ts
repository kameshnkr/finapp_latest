import type { Pool, PoolClient } from "pg";
import type { AccountType } from "../types/domain.js";
import { nextId } from "../utils/id.js";

export type AccountRow = {
  id: bigint;
  user_id: bigint;
  name: string;
  total_balance: string;
  account_type: AccountType;
  description: string | null;
  version: number;
  created_at: Date;
  updated_at: Date;
};

type Db = Pool | PoolClient;

export async function countAccountsForUser(
  pool: Db,
  userId: bigint
): Promise<number> {
  const r = await pool.query<{ c: string }>(
    `SELECT COUNT(*)::text AS c FROM accounts WHERE user_id = $1`,
    [userId]
  );
  return Number(r.rows[0]?.c ?? 0);
}

export async function listAccounts(
  pool: Db,
  userId: bigint
): Promise<AccountRow[]> {
  const r = await pool.query<AccountRow>(
    `SELECT id, user_id, name, total_balance::text, account_type, description, version, created_at, updated_at
     FROM accounts WHERE user_id = $1 ORDER BY created_at ASC, id ASC`,
    [userId]
  );
  return r.rows;
}

/**
 * Date (YYYY-MM-DD) of each account's latest statement transaction, settled or
 * not. Manual entries don't count: they say nothing about what was uploaded.
 * Dates past tomorrow (today can be tomorrow in UTC) are misread ones.
 */
export async function lastStatementDates(
  pool: Db,
  userId: bigint
): Promise<Map<string, string>> {
  const r = await pool.query<{ account_id: string; last_date: string }>(
    `SELECT account_id::text, MAX(transaction_date)::text AS last_date
     FROM transactions
     WHERE user_id = $1 AND source = 'statement' AND transaction_date <= CURRENT_DATE + 1
     GROUP BY account_id`,
    [userId]
  );
  return new Map(r.rows.map((row) => [row.account_id, row.last_date]));
}

export async function getAccountForUser(
  pool: Db,
  userId: bigint,
  accountId: bigint
): Promise<AccountRow | null> {
  const r = await pool.query<AccountRow>(
    `SELECT id, user_id, name, total_balance::text, account_type, description, version, created_at, updated_at
     FROM accounts WHERE id = $1 AND user_id = $2`,
    [accountId, userId]
  );
  return r.rows[0] ?? null;
}

export async function insertAccount(
  client: Pool | PoolClient,
  userId: bigint,
  name: string,
  totalBalance: string,
  accountType: AccountType = "bank"
): Promise<AccountRow> {
  const id = nextId();
  // clock_timestamp() keeps the order of those created in one transaction
  const r = await client.query<AccountRow>(
    `INSERT INTO accounts (id, user_id, name, total_balance, account_type, created_at)
     VALUES ($1, $2, $3, $4, $5, clock_timestamp())
     RETURNING id, user_id, name, total_balance::text, account_type, description, version, created_at, updated_at`,
    [id, userId, name, totalBalance, accountType]
  );
  return r.rows[0]!;
}

/** Whether another account than [exceptId] has this name, ignoring case. */
export async function accountNameExists(
  db: Db,
  userId: bigint,
  name: string,
  exceptId: bigint | null = null
): Promise<boolean> {
  const r = await db.query(
    `SELECT 1 FROM accounts
     WHERE user_id = $1 AND lower(name) = lower($2) AND id IS DISTINCT FROM $3::bigint LIMIT 1`,
    [userId, name, exceptId]
  );
  return (r.rowCount ?? 0) > 0;
}

/** accountType null keeps the current one. */
export async function updateAccountDetails(
  client: Pool | PoolClient,
  userId: bigint,
  accountId: bigint,
  name: string,
  accountType: AccountType | null,
  version: number
): Promise<AccountRow | null> {
  const r = await client.query<AccountRow>(
    `UPDATE accounts SET name = $1, account_type = COALESCE($5, account_type),
       version = version + 1, updated_at = now()
     WHERE id = $2 AND user_id = $3 AND version = $4
     RETURNING id, user_id, name, total_balance::text, account_type, description, version, created_at, updated_at`,
    [name, accountId, userId, version, accountType]
  );
  return r.rows[0] ?? null;
}

export async function adjustAccountBalance(
  client: Pool | PoolClient,
  userId: bigint,
  accountId: bigint,
  delta: string
): Promise<AccountRow | null> {
  const r = await client.query<AccountRow>(
    `UPDATE accounts SET total_balance = total_balance + $1::numeric, version = version + 1, updated_at = now()
     WHERE id = $2 AND user_id = $3
     RETURNING id, user_id, name, total_balance::text, account_type, description, version, created_at, updated_at`,
    [delta, accountId, userId]
  );
  return r.rows[0] ?? null;
}
