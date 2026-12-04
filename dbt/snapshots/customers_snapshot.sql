{#
  SCD Type 2 for customers.
  strategy='check': on every `dbt snapshot` dbt compares check_cols with the current version.
  If the city / state / zip changed, the old row gets dbt_valid_to = now and a new row is inserted
  with dbt_valid_from = now, dbt_valid_to = null (the current version).
  The source is raw data, not a staging model: snapshot what came from the system, as is.
#}
{% snapshot customers_snapshot %}

{{
    config(
        target_schema='snapshots',
        unique_key='customer_id',
        strategy='check',
        check_cols=['customer_zip_code_prefix', 'customer_city', 'customer_state'],
    )
}}

select
    customer_id,
    customer_unique_id,
    customer_zip_code_prefix,
    customer_city,
    customer_state
from {{ source('olist', 'customers') }}

{% endsnapshot %}
