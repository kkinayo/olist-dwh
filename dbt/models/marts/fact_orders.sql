{#
  Grain: one row per order.
  Incremental: the first run builds the whole table; later runs re-read only orders purchased in the
  last `orders_lookback_days` days before the latest order already in the table, and replace them
  (delete+insert by order_id). The lookback catches late status changes and deliveries.
  `dbt run --full-refresh` rebuilds everything.
#}
{{
    config(
        materialized='incremental',
        unique_key='order_id',
        incremental_strategy='delete+insert',
        on_schema_change='append_new_columns'
    )
}}

with orders as (
    select *
    from {{ ref('stg_orders') }}
    {% if is_incremental() %}
    where purchased_at >= (
        select max(purchased_at) - interval '{{ var("orders_lookback_days") }} days'
        from {{ this }}
    )
    {% endif %}
),

items as (
    select
        order_id,
        count(*)                    as items_cnt,
        count(distinct seller_id)   as sellers_cnt,
        sum(price)                  as items_amount,
        sum(freight_value)          as freight_amount
    from {{ ref('stg_order_items') }}
    group by order_id
),

payments as (
    select
        order_id,
        count(*)                    as payments_cnt,
        sum(payment_value)          as paid_amount
    from {{ ref('stg_payments') }}
    group by order_id
),

reviews as (
    select
        order_id,
        round(avg(review_score), 2) as review_score
    from {{ ref('stg_reviews') }}
    group by order_id
)

select
    o.order_id,
    o.customer_id,
    to_char(o.purchased_at, 'YYYYMMDD')::int                    as purchase_date_key,
    o.order_status,
    o.purchased_at,
    o.approved_at,
    o.delivered_to_carrier_at,
    o.delivered_to_customer_at,
    o.estimated_delivery_date,
    coalesce(i.items_cnt, 0)                                    as items_cnt,
    coalesce(i.sellers_cnt, 0)                                  as sellers_cnt,
    coalesce(i.items_amount, 0)                                 as items_amount,
    coalesce(i.freight_amount, 0)                               as freight_amount,
    coalesce(i.items_amount, 0) + coalesce(i.freight_amount, 0) as order_total,
    coalesce(p.paid_amount, 0)                                  as paid_amount,
    coalesce(p.payments_cnt, 0)                                 as payments_cnt,
    r.review_score,
    round(extract(epoch from o.delivered_to_customer_at - o.purchased_at) / 86400.0, 1)
                                                                as delivery_days,
    o.delivered_to_customer_at::date - o.estimated_delivery_date as delay_days,
    case
        when o.delivered_to_customer_at is null then null
        else o.delivered_to_customer_at::date > o.estimated_delivery_date
    end                                                         as is_late,
    current_timestamp                                           as dbt_loaded_at
from orders o
left join items i    on i.order_id = o.order_id
left join payments p on p.order_id = o.order_id
left join reviews r  on r.order_id = o.order_id
