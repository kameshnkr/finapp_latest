-- Budget periods: one row per period of a budget, so transactions can be counted
-- in the period their transaction_date falls in, whenever they are settled.
--
-- Spent is never stored. It is always the total of settled expenses minus
-- refunds dated inside the period (see budgetPeriodRepository.ts).
--
-- Additive only, so the previous backend keeps working until the new one is
-- deployed. Run this BEFORE deploying the backend that reads it. The columns
-- and table it replaces are dropped later by migration_budget_periods_cleanup.sql.

BEGIN;

CREATE TABLE budget_periods (
    id              BIGINT PRIMARY KEY,
    budget_id       BIGINT NOT NULL REFERENCES budgets(id) ON DELETE CASCADE,

    -- NULL = since the beginning. Only a budget's first period can be NULL.
    start_date      DATE,
    -- EXCLUSIVE: the first day of the next period. NULL = open-ended (manual budgets).
    end_date        DATE,

    -- NULL = the active period.
    closed_at       TIMESTAMPTZ,
    -- Funds left when the period ended. NULL while active, and for past periods
    -- added later for an old transaction, where the figure was never known.
    closing_funds   NUMERIC(14,2),

    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),

    CHECK (start_date < end_date),
    CHECK (closed_at IS NULL OR end_date IS NOT NULL)
);

CREATE UNIQUE INDEX idx_budget_periods_budget_start
    ON budget_periods (budget_id, start_date) NULLS NOT DISTINCT;

CREATE UNIQUE INDEX idx_budget_periods_active
    ON budget_periods (budget_id)
    WHERE closed_at IS NULL;

-- Category estimates as they were when the period ended. The active period uses
-- the live estimates on budget_categories.
CREATE TABLE budget_period_categories (
    period_id       BIGINT NOT NULL REFERENCES budget_periods(id) ON DELETE CASCADE,
    category_id     BIGINT NOT NULL REFERENCES budget_categories(id) ON DELETE CASCADE,
    estimated       NUMERIC(14,2) NOT NULL,
    PRIMARY KEY (period_id, category_id)
);

CREATE INDEX idx_budget_period_categories_category
    ON budget_period_categories (category_id);

-- Deleted categories are hidden instead of removed, so their spending still counts.
ALTER TABLE budget_categories
    ADD COLUMN archived_at TIMESTAMPTZ;

-- The new backend no longer writes this column.
ALTER TABLE budget_categories
    ALTER COLUMN remaining SET DEFAULT 0;

-- Budget first: the spent total reads one budget's date range straight from the index.
CREATE INDEX idx_tx_settled_budget_date
    ON transactions (budget_id, transaction_date DESC, id DESC)
    INCLUDE (category_id, transaction_type, amount)
    WHERE status = 'settled';

-- First period of every existing budget (its id reuses the budget's id):
--   scheduled                  -> its current period
--   manual, never reset        -> since the beginning, so totals stay the same
--   manual, reset at least once -> the 1st of the current month (India time)
INSERT INTO budget_periods (id, budget_id, start_date, end_date)
SELECT
    b.id,
    b.id,
    CASE
        WHEN b.reset_type = 'scheduled' AND b.period_start IS NOT NULL
            THEN (b.period_start AT TIME ZONE 'Asia/Kolkata')::date
        WHEN b.reset_type = 'manual'
             AND NOT EXISTS (SELECT 1 FROM budget_snapshots s WHERE s.budget_id = b.id)
            THEN NULL
        ELSE date_trunc('month', now() AT TIME ZONE 'Asia/Kolkata')::date
    END,
    CASE
        WHEN b.reset_type = 'scheduled'
            THEN (b.period_end AT TIME ZONE 'Asia/Kolkata')::date
    END
FROM budgets b;

COMMIT;
