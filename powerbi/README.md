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

**Page 1 "Sales overview"**
- Cards: Revenue, Orders, AOV, Customers, Repeat Customer Rate
- Line chart: Revenue by `dim_date[year_month]` (2017-01 .. 2018-08)
- Bar chart: Revenue (items) by `dim_product[category_name]`, top 10 (Filters → Top N)
- Map / filled map: Revenue by `dim_customer[state]`
- Slicer: `dim_date[year]`

**Page 2 "Delivery & satisfaction"**
- Cards: Late Delivery %, Avg Delivery Days, Avg Review Score
- Column chart: Late Delivery % by `dim_customer[state]`
- Scatter / table: Avg Delivery Days vs Avg Review Score by state (late orders get lower scores)
- Donut: Payment Value by `fact_payments[payment_type]`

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

SQL used: see the "BI cross-check" query in the root README.
