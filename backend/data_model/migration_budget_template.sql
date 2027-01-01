-- Which default budget a budget was created from ('monthly'), so it keeps its
-- recommended categories after being renamed (see
-- backend/src/services/defaultBudgets.ts). NULL for all others.
-- Additive only: existing budgets still named "Monthly Budget" get it as well.
--
-- Run this BEFORE deploying the backend that reads it. The previous backend
-- keeps working with the column in place.

ALTER TABLE budgets ADD COLUMN template TEXT;

UPDATE budgets SET template = 'monthly' WHERE name = 'Monthly Budget';
