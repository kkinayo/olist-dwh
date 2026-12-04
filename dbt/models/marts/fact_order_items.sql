-- Grain: one row per order item. Links orders to products and sellers (dim_product, dim_seller).
select
    i.order_item_key,
    i.order_id,
    i.order_item_id,
    o.customer_id,
    i.product_id,
    i.seller_id,
    to_char(o.purchased_at, 'YYYYMMDD')::int    as purchase_date_key,
    o.order_status,
    i.price,
    i.freight_value,
    i.price + i.freight_value                   as item_total
from {{ ref('stg_order_items') }} i
join {{ ref('stg_orders') }} o
    on o.order_id = i.order_id
