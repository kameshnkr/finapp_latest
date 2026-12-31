# Last statement date per account

**Status:** not needed yet (checked 31 Dec 2026: 358 transactions, query takes 0.12 ms)

## Use case

The Upload Statement screen shows "Last recorded transaction" and "Recommended
upload" under each account. For this, the latest statement transaction date of
each account is read every time the accounts load.

Query: `lastStatementDates` in `backend/src/repositories/accountRepository.ts`

```sql
SELECT account_id, MAX(transaction_date)
FROM transactions
WHERE user_id = $1 AND source = 'statement' AND transaction_date <= CURRENT_DATE + 1
GROUP BY account_id;
```

## Today

It can use `idx_tx_user_status (user_id, status)`, so it reads all transactions
of that one user, not of everyone.

## When to add the index

When loading the accounts gets slow for users with a very large history (likely
tens of thousands of transactions each). To check, run the query with
`EXPLAIN (ANALYZE, BUFFERS)` for the user with the most transactions.

## Suggested index

```sql
-- CONCURRENTLY doesn't block writes, but can't run inside a transaction.
CREATE INDEX CONCURRENTLY idx_tx_statement_last_date
    ON transactions (user_id, account_id, transaction_date DESC)
    WHERE source = 'statement';
```

No app or backend change is needed with it.
