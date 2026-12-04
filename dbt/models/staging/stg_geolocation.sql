-- One point per zip code prefix: the source has many points (and exact duplicates) per prefix.
-- Materialized as a table because it aggregates ~1M rows and is joined by two dimensions.
{{ config(materialized='table') }}

select
    geolocation_zip_code_prefix         as zip_code_prefix,
    round(avg(geolocation_lat)::numeric, 6) as lat,
    round(avg(geolocation_lng)::numeric, 6) as lng,
    count(*)                            as points_cnt
from {{ source('olist', 'geolocation') }}
group by geolocation_zip_code_prefix
