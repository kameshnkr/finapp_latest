import type { Pool, PoolClient } from "pg";
import type { JobStatus } from "../types/domain.js";

export type StatementJobRow = {
  id: string;
  user_id: bigint;
  account_id: bigint;
  status: JobStatus;
  stage_message: string | null;
  result: Record<string, unknown> | null;
  error_message: string | null;
  created_at: Date;
  updated_at: Date;
};

type Db = Pool | PoolClient;

const PENDING = `status IN ('UPLOADING', 'PROCESSING', 'VALIDATING', 'SAVING', 'AWAITING_CONFIRMATION')`;

/**
 * Not finished, failed, cancelled or expired yet. A review can wait for 48 hours
 * after the upload. The other steps take minutes: without any progress for an
 * hour the server was restarted meanwhile, and it must not block new uploads.
 */
const UNFINISHED = `(${PENDING} AND CASE WHEN status = 'AWAITING_CONFIRMATION'
  THEN created_at > now() - interval '48 hours'
  ELSE updated_at > now() - interval '60 minutes' END)`;

/** A result the user hasn't seen is still worth showing. */
const JUST_ENDED = `(status IN ('COMPLETED', 'FAILED', 'REJECTED') AND created_at > now() - interval '60 minutes')`;

export async function createJob(
  db: Db,
  id: string,
  userId: bigint,
  accountId: bigint
): Promise<StatementJobRow> {
  const r = await db.query<StatementJobRow>(
    `INSERT INTO statement_jobs (id, user_id, account_id, status, stage_message)
     VALUES ($1, $2, $3, 'UPLOADING', 'Uploading file...')
     RETURNING *`,
    [id, userId, accountId]
  );
  return r.rows[0]!;
}

/**
 * This and the ones below only change an unfinished job, and return whether they
 * did: the user can cancel it at any moment.
 */
export async function updateJobStatus(
  db: Db,
  id: string,
  status: JobStatus,
  stageMessage: string
): Promise<boolean> {
  const r = await db.query(
    `UPDATE statement_jobs
     SET status = $2, stage_message = $3, updated_at = now()
     WHERE id = $1 AND ${UNFINISHED}`,
    [id, status, stageMessage]
  );
  return (r.rowCount ?? 0) > 0;
}

export async function completeJob(
  db: Db,
  id: string,
  result: Record<string, unknown>
): Promise<boolean> {
  const r = await db.query(
    `UPDATE statement_jobs
     SET status = 'COMPLETED', result = $2, stage_message = 'Done', updated_at = now()
     WHERE id = $1 AND ${UNFINISHED}`,
    [id, JSON.stringify(result)]
  );
  return (r.rowCount ?? 0) > 0;
}

export async function failJob(
  db: Db,
  id: string,
  errorMessage: string
): Promise<boolean> {
  const r = await db.query(
    `UPDATE statement_jobs
     SET status = 'FAILED', error_message = $2, stage_message = 'Processing failed', updated_at = now()
     WHERE id = $1 AND ${UNFINISHED}`,
    [id, errorMessage]
  );
  return (r.rowCount ?? 0) > 0;
}

export async function setAwaitingConfirmation(
  db: Db,
  id: string,
  payload: Record<string, unknown>
): Promise<boolean> {
  const r = await db.query(
    `UPDATE statement_jobs
     SET status = 'AWAITING_CONFIRMATION',
         result = $2,
         stage_message = 'Awaiting your confirmation',
         updated_at = now()
     WHERE id = $1 AND ${UNFINISHED}`,
    [id, JSON.stringify(payload)]
  );
  return (r.rowCount ?? 0) > 0;
}

export async function rejectJob(
  db: Db,
  id: string
): Promise<boolean> {
  const r = await db.query(
    `UPDATE statement_jobs
     SET status = 'REJECTED',
         result = NULL,
         stage_message = 'Import cancelled',
         updated_at = now()
     WHERE id = $1 AND ${UNFINISHED}`,
    [id]
  );
  return (r.rowCount ?? 0) > 0;
}

export async function getJob(
  db: Db,
  id: string,
  userId: bigint
): Promise<(StatementJobRow & { expired: boolean }) | null> {
  const r = await db.query<StatementJobRow & { expired: boolean }>(
    `SELECT *, (${PENDING} AND NOT ${UNFINISHED}) AS expired
     FROM statement_jobs WHERE id = $1 AND user_id = $2`,
    [id, userId]
  );
  return r.rows[0] ?? null;
}

/** The unfinished upload, or else the last one if it has just ended and wasn't cancelled. */
export async function getLatestJob(
  db: Db,
  userId: bigint
): Promise<Pick<StatementJobRow, "id" | "status"> | null> {
  const r = await db.query<Pick<StatementJobRow, "id" | "status">>(
    `SELECT id, status FROM statement_jobs
     WHERE user_id = $1 AND (${UNFINISHED} OR ${JUST_ENDED})
     ORDER BY ${UNFINISHED} DESC, created_at DESC LIMIT 1`,
    [userId]
  );
  const job = r.rows[0];
  return job && job.status !== "REJECTED" ? job : null;
}

export async function hasUnfinishedJob(db: Db, userId: bigint): Promise<boolean> {
  const r = await db.query(
    `SELECT 1 FROM statement_jobs WHERE user_id = $1 AND ${UNFINISHED} LIMIT 1`,
    [userId]
  );
  return r.rows.length > 0;
}

/** The uploads of an account that could still add drafts, newest first. */
export async function listUnfinishedJobs(
  db: Db,
  accountId: bigint
): Promise<Pick<StatementJobRow, "id" | "status" | "created_at">[]> {
  const r = await db.query<Pick<StatementJobRow, "id" | "status" | "created_at">>(
    `SELECT id, status, created_at FROM statement_jobs
     WHERE account_id = $1 AND ${UNFINISHED}
     ORDER BY created_at DESC`,
    [accountId]
  );
  return r.rows;
}
