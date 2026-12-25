import type { Pool, PoolClient } from "pg";

type Db = Pool | PoolClient;

export async function findEncryptedPassword(
  db: Db,
  userId: bigint,
  accountId: bigint
): Promise<string | null> {
  const r = await db.query<{ password_encrypted: string }>(
    `SELECT password_encrypted FROM statement_passwords
     WHERE account_id = $1 AND user_id = $2`,
    [accountId, userId]
  );
  return r.rows[0]?.password_encrypted ?? null;
}

/** Caller must have verified that the account belongs to the user. */
export async function upsertEncryptedPassword(
  db: Db,
  userId: bigint,
  accountId: bigint,
  passwordEncrypted: string
): Promise<void> {
  await db.query(
    `INSERT INTO statement_passwords (account_id, user_id, password_encrypted)
     VALUES ($1, $2, $3)
     ON CONFLICT (account_id)
     DO UPDATE SET password_encrypted = EXCLUDED.password_encrypted, updated_at = now()`,
    [accountId, userId, passwordEncrypted]
  );
}
