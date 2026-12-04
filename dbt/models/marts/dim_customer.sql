-- Current version of every customer (dbt_valid_to is null) from the SCD2 snapshot.
-- Full history is in dim_customer_history.
with current_version as (
    select *
    from {{ ref('customers_snapshot') }}
    where dbt_valid_to is null
)

select
    c.customer_id,
    c.customer_unique_id,
    c.customer_zip_code_prefix      as zip_code_prefix,
    initcap(c.customer_city)        as city,
    upper(c.customer_state)         as state,
    g.lat,
    g.lng,
    c.dbt_valid_from                as valid_from
from current_version c
left join {{ ref('stg_geolocation') }} g
    on g.zip_code_prefix = c.customer_zip_code_prefix
