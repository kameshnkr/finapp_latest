-- How an account gets its transactions: 'bank' from statement uploads, 'cash'
-- from manual entries (see backend/src/services/accountTypeRules.ts).
-- Additive only: every existing account becomes 'bank'.
--
-- Run this BEFORE deploying the backend that reads it. The previous backend
-- keeps working with the column in place.

ALTER TABLE accounts
  ADD COLUMN account_type TEXT NOT NULL DEFAULT 'bank'
  CHECK (account_type IN ('bank', 'cash'));
