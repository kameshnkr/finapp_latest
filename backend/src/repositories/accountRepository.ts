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
     FROM accounts WHERE user_id = $1 ORDER BY created_at ASC`,
    [userId]
  );
  return r.rows;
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
  const r = await client.query<AccountRow>(
    `INSERT INTO accounts (id, user_id, name, total_balance, account_type)
     VALUES ($1, $2, $3, $4, $5)
     RETURNING id, user_id, name, total_balance::text, account_type, description, version, created_at, updated_at`,
    [id, userId, name, totalBalance, accountType]
  );
  return r.rows[0]!;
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
