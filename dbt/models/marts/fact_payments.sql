-- Grain: one row per payment of an order (an order can be paid by card + voucher, etc.).
select
    p.payment_key,
    p.order_id,
    p.payment_sequential,
    o.customer_id,
    to_char(o.purchased_at, 'YYYYMMDD')::int    as purchase_date_key,
    p.payment_type,
    p.installments,
    p.payment_value
from {{ ref('stg_payments') }} p
join {{ ref('stg_orders') }} o
    on o.order_id = p.order_id
