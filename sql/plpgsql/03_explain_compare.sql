/*
  Plan comparison with EXPLAIN (ANALYZE, BUFFERS) for the same report.
  Run:  docker compose exec postgres psql -U dwh -d olist -f /sql/plpgsql/03_explain_compare.sql
  Results and conclusions: docs/explain-analyze.md

  Task: for each seller in 2017, revenue, rank in its state and share of the state's revenue.
*/
\timing on
\pset pager off

-- A. "Legacy" style: correlated subqueries. For every seller row the subqueries recompute the state totals.
\echo '=== A. Correlated subqueries ==='
explain (analyze, buffers, costs off, summary on)
with seller_rev as (
    select oi.seller_id, s.seller_state, sum(oi.price) as revenue
    from raw.order_items oi
    join raw.orders  o on o.order_id  = oi.order_id
    join raw.sellers s on s.seller_id = oi.seller_id
    where o.order_purchase_timestamp >= '2017-01-01' and o.order_purchase_timestamp < '2018-01-01'
    group by oi.seller_id, s.seller_state
)
select r.seller_id, r.seller_state, r.revenue,
       (select count(*) + 1 from seller_rev r2
         where r2.seller_state = r.seller_state and r2.revenue > r.revenue)        as rank_in_state,
       r.revenue / (select sum(r3.revenue) from seller_rev r3
                     where r3.seller_state = r.seller_state)                        as share_in_state
from seller_rev r;

-- B. Window functions: one pass over the aggregated rows, one sort per partition.
\echo '=== B. Window functions ==='
explain (analyze, buffers, costs off, summary on)
with seller_rev as (
    select oi.seller_id, s.seller_state, sum(oi.price) as revenue
    from raw.order_items oi
    join raw.orders  o on o.order_id  = oi.order_id
    join raw.sellers s on s.seller_id = oi.seller_id
    where o.order_purchase_timestamp >= '2017-01-01' and o.order_purchase_timestamp < '2018-01-01'
    group by oi.seller_id, s.seller_state
)
select seller_id, seller_state, revenue,
       rank() over (partition by seller_state order by revenue desc)   as rank_in_state,
       revenue / sum(revenue) over (partition by seller_state)          as share_in_state
from seller_rev;

-- A2. Same as A with JIT off. In A the planner overestimates the CTE (55K rows expected, ~1.8K real),
--     the total cost goes far above jit_above_cost, and JIT compilation itself takes ~200+ ms.
\echo '=== A2. Correlated subqueries, JIT off ==='
set jit = off;
explain (analyze, buffers, costs off, summary on)
with seller_rev as (
    select oi.seller_id, s.seller_state, sum(oi.price) as revenue
    from raw.order_items oi
    join raw.orders  o on o.order_id  = oi.order_id
    join raw.sellers s on s.seller_id = oi.seller_id
    where o.order_purchase_timestamp >= '2017-01-01' and o.order_purchase_timestamp < '2018-01-01'
    group by oi.seller_id, s.seller_state
)
select r.seller_id, r.seller_state, r.revenue,
       (select count(*) + 1 from seller_rev r2
         where r2.seller_state = r.seller_state and r2.revenue > r.revenue)        as rank_in_state,
       r.revenue / (select sum(r3.revenue) from seller_rev r3
                     where r3.seller_state = r.seller_state)                        as share_in_state
from seller_rev r;
reset jit;

-- C. One month (what the procedure reads): without and with an index on the purchase date.
\echo '=== C1. One month, no index on order_purchase_timestamp ==='
drop index if exists raw.ix_orders_purchase_ts;
explain (analyze, buffers, costs off, summary on)
select count(*), sum(oi.price)
from raw.order_items oi
join raw.orders o on o.order_id = oi.order_id
where o.order_purchase_timestamp >= '2018-01-01' and o.order_purchase_timestamp < '2018-02-01';

\echo '=== C2. One month, with index ==='
create index ix_orders_purchase_ts on raw.orders (order_purchase_timestamp);
analyze raw.orders;
explain (analyze, buffers, costs off, summary on)
select count(*), sum(oi.price)
from raw.order_items oi
join raw.orders o on o.order_id = oi.order_id
where o.order_purchase_timestamp >= '2018-01-01' and o.order_purchase_timestamp < '2018-02-01';
