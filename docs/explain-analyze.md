# EXPLAIN ANALYZE: T-SQL habits vs PostgreSQL

Script: [`sql/plpgsql/03_explain_compare.sql`](../sql/plpgsql/03_explain_compare.sql), full output: [`explain-output.txt`](explain-output.txt).
Data: full Olist dataset (112,650 order items, 99,441 orders), PostgreSQL 16 in Docker, warm cache.

Report: for every seller in 2017, revenue, rank inside its state, share of the state's revenue (1,784 sellers).

| Variant | Execution time | What the plan shows |
|---|---|---|
| A. Correlated subqueries (rank = `count(*) + 1` of richer sellers, share = revenue / state subtotal) | ~780–850 ms | `SubPlan 2` and `SubPlan 3` run **1,784 times each** (`loops=1784`), each one scans the whole CTE |
| A2. Same as A, `set jit = off` | ~560–600 ms | Same plan, without ~210 ms of JIT compilation |
| B. Window functions `rank() over (...)`, `sum() over (...)` | ~80–110 ms | One `Sort` + two `WindowAgg` over 1,784 rows, `loops=1` |
| C1. One month of orders, no index on the purchase date | ~27–36 ms | `Parallel Seq Scan` on orders |
| C2. Same, with `ix_orders_purchase_ts` | ~24–26 ms | `Bitmap Index Scan` on orders, but still `Seq Scan` on order_items |

## Conclusions

1. **Window functions are 5–7 times faster than correlated subqueries** on the same result: the subqueries make the
   work O(rows × rows inside the state), the window does one sort per partition. Same lesson as on SQL Server.
2. **JIT can make a query slower.** In variant A the planner expected 55,292 rows from the CTE while there were 1,784.
   The inflated cost (≈145M) passed `jit_above_cost`, PostgreSQL enabled JIT with inlining and optimization,
   and compilation alone took ~210 ms of a ~470 ms run. SQL Server has no JIT; in PostgreSQL it is worth checking the
   `JIT:` block of `EXPLAIN ANALYZE` on reporting queries and raising `jit_above_cost` or turning JIT off for
   short OLTP-like queries.
3. **An index on the filter column helps only that part of the plan.** One month is ~7% of orders, the index turns
   the orders scan into a bitmap scan, but the join still reads all 112K order items, so the total gain is small
   (~10–25%). The bigger win would be filtering items by month too (or a date column in the item table),
   which is exactly what the star schema does with `purchase_date_key` in `fact_order_items`.
4. Note: `raw` tables are reloaded by `TRUNCATE + COPY`, so manually created indexes survive the daily load.
