# Power BI dashboard

File: `olist_dashboard.pbix` (Power BI Desktop, Import mode). Screenshots: `../docs/img/`.

## 1. Connect

Get data → **PostgreSQL database** → Server `localhost:5433`, Database `olist` → Import.
User `dwh`, password `dwh` (Database tab of the credentials dialog).

The Docker Postgres has no TLS. If Power BI says the server does not support SSL / the certificate is invalid:
File → Options and settings → Data source settings → `localhost:5433;olist` → Edit permissions → untick **Encrypt connections**.

Tables (schema `marts`): `fact_orders`, `fact_order_items`, `fact_payments`, `dim_customer`, `dim_product`, `dim_seller`, `dim_date`.

## 2. Model (Model view)

Star schema, all relationships many-to-one, single direction (dimension filters fact):

| From (many) | To (one) |
|---|---|
| fact_orders[purchase_date_key] | dim_date[date_key] |
| fact_orders[customer_id] | dim_customer[customer_id] |
| fact_order_items[purchase_date_key] | dim_date[date_key] |
| fact_order_items[customer_id] | dim_customer[customer_id] |
| fact_order_items[product_id] | dim_product[product_id] |
| fact_order_items[seller_id] | dim_seller[seller_id] |
| fact_payments[purchase_date_key] | dim_date[date_key] |
| fact_payments[customer_id] | dim_customer[customer_id] |

No fact-to-fact relationship: it would create two paths from dim_date and an ambiguous model.
`dim_date` → Table tools → **Mark as date table** → column `date_day` (needed for time intelligence).
Sort `dim_date[month_name]` by `dim_date[month]`.

## 3. Measures

Create an empty table `_Measures` (Enter data → OK) and add the measures from [`measures.dax`](measures.dax).
"Revenue" = items + freight of orders that were not canceled / unavailable.

## 4. Pages

Both pages share a `dim_date[year]` slicer (synced).

**Page 1 "Sales overview"** ([screenshot](../docs/img/powerbi-sales.png))
- Cards: AOV, Repeat Customer Rate, Revenue, Late Delivery %, Customers, Orders
- Line chart: Revenue by `dim_date[year_month]` (axis sorted by `year_month`, not by value)
- Bar chart: Item Revenue by `dim_product[category_name]`, top 10 (Filters → Top N by Item Revenue)
- Column chart: Revenue by `dim_customer[state]`
- Donut: Payment Value by `fact_payments[payment_type]`

**Page 2 "Delivery & satisfaction"** ([screenshot](../docs/img/powerbi-delivery.png))
- Cards: Orders, Late Delivery %, Avg Delivery Days, Avg Review Score
- Column chart: Avg Review Score by `fact_orders[is_late]` (blank = not delivered yet, filtered out): **4.29 on time vs 2.27 late**
- Column chart: Late Delivery % by `dim_customer[state]`
- Line chart: Avg Delivery Days by `dim_date[year_month]`

The donut total (16.01M) is higher than Revenue (15.74M) on purpose: Payment Value counts every payment,
including canceled orders and installment interest; Revenue is items + freight of valid orders only.

Report locale: File → Options → Current file → Regional settings → English (United States).

## 5. Cross-check with SQL (all years, no filters)

| Measure | Expected |
|---|---|
| Revenue | 15,735,527.03 |
| Orders | 98,207 |
| AOV | 160.23 |
| Customers (unique people) | 94,990 |
| Repeat Customer Rate | 3.04% |
| Late Delivery % | 6.77% |
| Avg Delivery Days | 12.56 |
| Avg Review Score | 4.12 |

The values were cross-checked with SQL queries against `marts` while building the report.
