-- Calendar dimension, generated (no source table). date_key = YYYYMMDD integer, the usual DWH convention.
with days as (
    select d::date as date_day
    from generate_series(date '2016-01-01', date '2019-12-31', interval '1 day') as d
)

select
    to_char(date_day, 'YYYYMMDD')::int      as date_key,
    date_day,
    extract(year from date_day)::int        as year,
    extract(quarter from date_day)::int     as quarter,
    extract(month from date_day)::int       as month,
    to_char(date_day, 'YYYY-MM')            as year_month,
    to_char(date_day, 'FMMonth')            as month_name,
    extract(day from date_day)::int         as day_of_month,
    extract(isodow from date_day)::int      as day_of_week,      -- 1 = Monday
    to_char(date_day, 'FMDay')              as day_name,
    extract(isodow from date_day) in (6, 7) as is_weekend
from days
