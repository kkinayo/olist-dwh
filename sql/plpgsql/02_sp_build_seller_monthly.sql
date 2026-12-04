/*
  PostgreSQL / PL/pgSQL version of 01_tsql_original.sql.

  Run:  docker compose exec postgres psql -U dwh -d olist -f /sql/plpgsql/02_sp_build_seller_monthly.sql
  Then: call reporting.sp_build_seller_monthly(date '2018-01-01');
        call reporting.sp_build_seller_monthly_range(date '2017-01-01', date '2018-08-01');

  What changed compared to T-SQL:
    #temp table / SELECT INTO       -> CREATE TEMP TABLE ... ON COMMIT DROP AS SELECT
    @@ROWCOUNT                      -> GET DIAGNOSTICS v_rows = ROW_COUNT
    TRY/CATCH + ROLLBACK + THROW    -> RAISE EXCEPTION; an error inside a procedure rolls back
                                       the whole CALL automatically (no explicit BEGIN TRAN needed)
    PRINT                           -> RAISE NOTICE
    ISNULL                          -> COALESCE
    DATEFROMPARTS / DATEADD         -> date_trunc('month', ...) / + interval '1 month'
    COMMIT in a loop                -> allowed in a PROCEDURE (since PG 11), not in a FUNCTION
  Window functions (RANK, SUM OVER with a frame) are written the same way in both.
*/

create schema if not exists reporting;

create table if not exists reporting.seller_monthly_sales (
    month_start                 date          not null,
    seller_id                   text          not null,
    seller_state                text,
    orders_cnt                  integer       not null,
    items_cnt                   integer       not null,
    revenue                     numeric(14, 2) not null,
    freight                     numeric(14, 2) not null,
    rank_in_state               integer       not null,
    share_in_state              numeric(9, 6),
    cumulative_share_in_state   numeric(9, 6),
    loaded_at                   timestamptz   not null default now(),
    primary key (month_start, seller_id)
);


create or replace procedure reporting.sp_build_seller_monthly(p_month date)
language plpgsql
as $$
declare
    v_month_start date := date_trunc('month', p_month)::date;
    v_month_end   date := (date_trunc('month', p_month) + interval '1 month')::date;
    v_rows        integer;
    v_src_revenue numeric(14, 2);
    v_tgt_revenue numeric(14, 2);
begin
    -- the temp table lives until the end of the transaction
    drop table if exists tmp_seller_month;
    create temp table tmp_seller_month on commit drop as
    select  oi.seller_id,
            s.seller_state,
            count(distinct oi.order_id)              as orders_cnt,
            count(*)                                 as items_cnt,
            sum(oi.price)::numeric(14, 2)            as revenue,
            sum(oi.freight_value)::numeric(14, 2)    as freight
    from    raw.order_items oi
    join    raw.orders  o on o.order_id  = oi.order_id
    join    raw.sellers s on s.seller_id = oi.seller_id
    where   o.order_purchase_timestamp >= v_month_start
      and   o.order_purchase_timestamp <  v_month_end
      and   o.order_status not in ('canceled', 'unavailable')
    group by oi.seller_id, s.seller_state;

    get diagnostics v_rows = row_count;
    if v_rows = 0 then
        raise notice 'No data for %', v_month_start;
        return;
    end if;

    select sum(revenue) into v_src_revenue from tmp_seller_month;

    -- idempotent: re-running the same month replaces it
    delete from reporting.seller_monthly_sales where month_start = v_month_start;

    insert into reporting.seller_monthly_sales
          (month_start, seller_id, seller_state, orders_cnt, items_cnt, revenue, freight,
           rank_in_state, share_in_state, cumulative_share_in_state)
    select v_month_start, seller_id, seller_state, orders_cnt, items_cnt, revenue, freight,
           rank() over w_state_desc,
           revenue / nullif(sum(revenue) over w_state, 0),
           sum(revenue) over (w_state_desc rows unbounded preceding)
             / nullif(sum(revenue) over w_state, 0)
    from   tmp_seller_month
    window w_state      as (partition by seller_state),
           w_state_desc as (partition by seller_state order by revenue desc, seller_id);

    select sum(revenue) into v_tgt_revenue
    from   reporting.seller_monthly_sales
    where  month_start = v_month_start;

    if coalesce(v_tgt_revenue, 0) <> v_src_revenue then
        raise exception 'Reconciliation failed for %: source %, target %',
            v_month_start, v_src_revenue, v_tgt_revenue;
    end if;

    raise notice 'Month %: % sellers, revenue %', v_month_start, v_rows, v_tgt_revenue;
end;
$$;


-- Loads a range of months, committing after each month: a failure in month N keeps months 1..N-1.
create or replace procedure reporting.sp_build_seller_monthly_range(p_from date, p_to date)
language plpgsql
as $$
declare
    v_month date := date_trunc('month', p_from)::date;
begin
    while v_month <= p_to loop
        call reporting.sp_build_seller_monthly(v_month);
        commit;
        v_month := (v_month + interval '1 month')::date;
    end loop;
end;
$$;
