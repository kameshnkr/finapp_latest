-- Saved passwords for password-protected bank statement PDFs, one per account.
-- Additive only: no existing table is altered.
--
-- Kept out of `accounts` on purpose, so the secret never travels with account
-- reads and saving it never bumps accounts.version.
-- password_encrypted is AES-256-GCM (see backend/src/utils/secretBox.ts); the
-- key lives in STATEMENT_PASSWORD_KEY, never in the database.

CREATE TABLE statement_passwords (
    account_id          BIGINT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
    user_id             BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    password_encrypted  TEXT NOT NULL,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);
