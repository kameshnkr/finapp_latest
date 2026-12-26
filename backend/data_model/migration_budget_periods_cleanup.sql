-- Removes what budget_periods replaced: old snapshots and the stored totals.
--
-- DESTRUCTIVE. Run only once the backend using budget_periods has been live and
-- stable for a while: after this, the previous backend can no longer run.

BEGIN;

DROP TABLE budget_snapshots;

ALTER TABLE budgets
    DROP COLUMN spent,
    DROP COLUMN period_start,
    DROP COLUMN period_end;

ALTER TABLE budget_categories
    DROP COLUMN spent,
    DROP COLUMN remaining;

COMMIT;
