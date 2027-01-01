-- When a budget or account was disabled, NULL while it is in use (see
-- backend/src/services/disableService.ts). Nothing is deleted: its transactions
-- stay, and it can be enabled again.
-- Additive only: every existing budget and account stays enabled.
--
-- Run this BEFORE deploying the backend that reads it. The previous backend
-- keeps working with the columns in place.

ALTER TABLE budgets ADD COLUMN disabled_at TIMESTAMPTZ;

ALTER TABLE accounts ADD COLUMN disabled_at TIMESTAMPTZ;
