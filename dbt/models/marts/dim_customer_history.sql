-- SCD Type 2: every version of a customer's address with its validity interval.
select
    dbt_scd_id                      as customer_version_key,
    customer_id,
    customer_unique_id,
    customer_zip_code_prefix        as zip_code_prefix,
    initcap(customer_city)          as city,
    upper(customer_state)           as state,
    dbt_valid_from                  as valid_from,
    dbt_valid_to                    as valid_to,
    dbt_valid_to is null            as is_current
from {{ ref('customers_snapshot') }}
