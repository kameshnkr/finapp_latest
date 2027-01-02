import type { Pool } from "pg";

export type OtpLimits = {
  validMinutes: number;
  resendSeconds: number;
  maxPerHour: number;
};

/**
 * Replaces the email's OTP, unless one was sent too recently or too many were
 * sent this hour. One statement, so parallel requests can't pass the limits.
 */
export async function saveOtp(
  pool: Pool,
  email: string,
  otpHash: string,
  limits: OtpLimits
): Promise<boolean> {
  const r = await pool.query(
    `INSERT INTO login_otps AS o (email, otp_hash, expires_at)
     VALUES ($1, $2, now() + make_interval(mins => $3))
     ON CONFLICT (email) DO UPDATE SET
       otp_hash = EXCLUDED.otp_hash,
       attempts = 0,
       sent_at = now(),
       expires_at = EXCLUDED.expires_at,
       hour_started_at = CASE WHEN o.hour_started_at <= now() - interval '1 hour'
                              THEN now() ELSE o.hour_started_at END,
       sent_in_hour = CASE WHEN o.hour_started_at <= now() - interval '1 hour'
                           THEN 1 ELSE o.sent_in_hour + 1 END
     WHERE o.sent_at <= now() - make_interval(secs => $4)
       AND (o.hour_started_at <= now() - interval '1 hour' OR o.sent_in_hour < $5)`,
    [email, otpHash, limits.validMinutes, limits.resendSeconds, limits.maxPerHour]
  );
  return r.rowCount === 1;
}

/** Seconds until another OTP can be sent; 0 when only the hourly limit blocks it. */
export async function secondsUntilResend(
  pool: Pool,
  email: string,
  resendSeconds: number
): Promise<number> {
  const r = await pool.query<{ seconds: number }>(
    `SELECT GREATEST(0, CEIL($2 - EXTRACT(EPOCH FROM now() - sent_at)))::int AS seconds
     FROM login_otps WHERE email = $1`,
    [email, resendSeconds]
  );
  return r.rows[0]?.seconds ?? 0;
}

/** The email never left: the OTP is dropped and doesn't count towards the limits. */
export async function undoSend(pool: Pool, email: string, otpHash: string): Promise<void> {
  await pool.query(
    `UPDATE login_otps
     SET expires_at = now(), sent_at = to_timestamp(0), sent_in_hour = sent_in_hour - 1
     WHERE email = $1 AND otp_hash = $2`,
    [email, otpHash]
  );
}

/** Counts a try and returns the OTP to compare with; null when there is none to try. */
export async function useAttempt(
  pool: Pool,
  email: string,
  maxAttempts: number
): Promise<{ otp_hash: string; attempts: number } | null> {
  const r = await pool.query<{ otp_hash: string; attempts: number }>(
    `UPDATE login_otps SET attempts = attempts + 1
     WHERE email = $1 AND expires_at > now() AND attempts < $2
     RETURNING otp_hash, attempts`,
    [email, maxAttempts]
  );
  return r.rows[0] ?? null;
}

/** False when the OTP was used or replaced in the meantime. */
export async function consumeOtp(pool: Pool, email: string, otpHash: string): Promise<boolean> {
  const r = await pool.query(
    `UPDATE login_otps SET expires_at = now()
     WHERE email = $1 AND otp_hash = $2 AND expires_at > now()`,
    [email, otpHash]
  );
  return r.rowCount === 1;
}
