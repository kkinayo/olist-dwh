{#
  Business rule: what the customer paid = item prices + freight.
  Returns orders where the difference is larger than the tolerance (rounding).

  Real data (full dataset): 249 of ~98.7K orders with items and payments (0.25%) differ by more than 1 BRL.
  232 are overpaid, and 229 of those are credit card payments in installments: the extra is installment
  interest, a known business case, not a loading bug. So: warn while the count is small, fail the build
  if it jumps (that would mean a broken join or a duplicated load).
#}
{{ config(severity='error', warn_if='>0', error_if='>1000') }}

select
    order_id,
    order_status,
    order_total,
    paid_amount,
    paid_amount - order_total as diff
from {{ ref('fact_orders') }}
where items_cnt > 0
  and payments_cnt > 0
  and abs(paid_amount - order_total) > {{ var('payment_tolerance_brl') }}
