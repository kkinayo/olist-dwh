select
    order_id,
    order_item_id::int                  as order_item_id,
    order_id || '-' || order_item_id    as order_item_key,
    product_id,
    seller_id,
    shipping_limit_date                 as shipping_limit_at,
    price::numeric(12, 2)               as price,
    freight_value::numeric(12, 2)       as freight_value
from {{ source('olist', 'order_items') }}
