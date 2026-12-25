-- Running balance printed next to a transaction in the bank statement.
-- Additive only: existing rows keep NULL and nothing is rewritten.
--
-- Part of the statement dedup fingerprint (see
-- backend/src/services/statementDedupService.ts). NULL for manual transactions,
-- for statements without a balance column, and for rows imported before this
-- column existed until their statement is uploaded again.
--
-- Run this BEFORE deploying the backend that writes it.

ALTER TABLE transactions
  ADD COLUMN balance_after NUMERIC(14,2);
