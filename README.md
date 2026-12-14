# Olist mini-DWH

[![ci](https://github.com/kkinayo/olist-dwh/actions/workflows/ci.yml/badge.svg)](https://github.com/kkinayo/olist-dwh/actions/workflows/ci.yml)

A small but complete data warehouse on the public [Olist Brazilian E-Commerce dataset](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce)
(~100K orders, 2016–2018): CSV → PostgreSQL `raw` → dbt staging → star schema → Power BI,
orchestrated by Airflow and tested in GitHub Actions on every pull request.

## Architecture

```mermaid
flowchart LR
    CSV[(Olist CSV<br/>9 files)] -->|Python + pandas<br/>COPY, checks| RAW[(raw<br/>PostgreSQL 16)]
    RAW -->|dbt views| STG[staging<br/>types, names]
    RAW -->|dbt snapshot<br/>SCD2| SNAP[(snapshots)]
    STG --> MARTS
    SNAP --> MARTS[(marts<br/>star schema)]
    MARTS --> PBI[Power BI<br/>DAX measures]
    AF[Airflow DAG @daily] -.->|load_raw → dbt snapshot → dbt run → dbt test| RAW
    GHA[GitHub Actions] -.->|dbt build on every PR<br/>Postgres service container| MARTS
```

| Layer | Where | What happens |
|---|---|---|
| raw | [`loader/load_raw.py`](loader/load_raw.py) | pandas reads CSV, trims text, drops exact duplicates; `TRUNCATE + COPY` in one transaction; row-count and business-key checks; results in `raw.load_audit` |
| staging | [`dbt/models/staging`](dbt/models/staging) | one view per source table: types, names, `numeric(12,2)` for money |
| snapshots | [`dbt/snapshots`](dbt/snapshots/customers_snapshot.sql) | SCD Type 2 of customer address (`check` strategy) |
| marts | [`dbt/models/marts`](dbt/models/marts) | `fact_orders` (incremental), `fact_order_items`, `fact_payments`, `dim_customer`, `dim_customer_history`, `dim_product`, `dim_seller`, `dim_date` |
| reporting | [`sql/plpgsql`](sql/plpgsql) | a T-SQL reporting procedure rewritten in PL/pgSQL + `EXPLAIN ANALYZE` comparison |
| BI | [`powerbi`](powerbi) | Power BI Desktop (Import), star model, DAX measures, 2 report pages |

### Star schema

```mermaid
erDiagram
    fact_orders }o--|| dim_customer : customer_id
    fact_orders }o--|| dim_date : purchase_date_key
    fact_order_items }o--|| dim_product : product_id
    fact_order_items }o--|| dim_seller : seller_id
    fact_order_items }o--|| dim_customer : customer_id
    fact_order_items }o--|| dim_date : purchase_date_key
    fact_payments }o--|| dim_customer : customer_id
    fact_payments }o--|| dim_date : purchase_date_key
    dim_customer ||--o{ dim_customer_history : "SCD2 versions"
```

Grains: `fact_orders` = order, `fact_order_items` = order item, `fact_payments` = payment of an order.

## Run it

Requirements: Docker Desktop. Put the Kaggle CSV files into `data/raw/`
(without them the loader falls back to the 2,000-order sample in `data/sample/`).

```bash
docker compose up --build
```

| Service | What | URL |
|---|---|---|
| postgres | PostgreSQL 16, db `olist`, user/password `dwh`/`dwh` | `localhost:5433` |
| loader | loads CSV into `raw`, exits | |
| dbt | `dbt build` (snapshot + models + 67 tests), exits | |
| dbt-docs | documentation and lineage graph | http://localhost:8081 |
| airflow | daily DAG `olist_daily`, login `admin`/`admin` | http://localhost:8080 |

Useful commands:

```bash
docker compose run --rm --no-deps dbt dbt build --project-dir dbt          # rebuild marts
docker compose run --rm --no-deps dbt dbt run --project-dir dbt --full-refresh -s fact_orders
docker compose exec postgres psql -U dwh -d olist -f /sql/plpgsql/02_sp_build_seller_monthly.sql
docker compose exec postgres psql -U dwh -d olist -c "call reporting.sp_build_seller_monthly_range('2017-01-01', '2018-08-01');"
docker compose exec postgres psql -U dwh -d olist -f /sql/plpgsql/03_explain_compare.sql
docker compose exec postgres psql -U dwh -d olist -f /sql/demo/simulate_customer_moves.sql  # SCD2 demo
```

`--no-deps` matters: without it `docker compose run dbt` first re-runs the loader, which reloads `raw` from CSV.

## Tests and data quality

- Loader: CSV rows vs loaded rows, duplicates by business key, primary keys added only when the key is clean.
- dbt: `unique` / `not_null` on every key, `relationships` from every fact to its dimensions, `accepted_values`
  for statuses and payment types, a custom generic test [`non_negative`](dbt/macros/test_non_negative.sql),
  a singular test [payments = items + freight](dbt/tests/assert_payments_match_order_total.sql), source freshness.
- CI ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)): fresh Postgres service container, load the sample, `dbt build`, `dbt source freshness`.

### Findings in the data

| Finding | Numbers | Decision |
|---|---|---|
| Exact duplicate rows in `geolocation` | 261,831 of 1,000,163 (26%) | dropped in the loader; staging averages lat/lng per zip prefix |
| Payments ≠ items + freight by more than 1 BRL | 249 of ~98.7K orders (0.25%); 232 overpaid, 229 of them card payments in installments | installment interest, not a bug: test warns above 0, fails above 1,000 |
| Orders without items | 775 (767 of them `canceled` / `unavailable`) | kept in `fact_orders` with zero amounts; excluded from revenue measures |
| One person, many `customer_id` | 99,441 customer_id → 96,096 `customer_unique_id` | customers and repeat rate are counted by `customer_unique_id` |

## PL/pgSQL and EXPLAIN ANALYZE

[`01_tsql_original.sql`](sql/plpgsql/01_tsql_original.sql) is a typical SQL Server reporting procedure (temp table, window functions,
delete + insert of one month in a transaction, reconciliation). [`02_sp_build_seller_monthly.sql`](sql/plpgsql/02_sp_build_seller_monthly.sql)
is the same logic in PL/pgSQL; the header lists every T-SQL → PostgreSQL difference.
Plan comparison: [`docs/explain-analyze.md`](docs/explain-analyze.md). Short version: window functions ~80 ms vs correlated
subqueries ~800 ms, and ~210 ms of the slow variant was JIT compilation triggered by a row misestimate.

## Screenshots

dbt lineage:

![dbt lineage](docs/img/dbt-lineage.png)

Airflow DAG run:

![Airflow DAG](docs/img/airflow-dag.png)

Power BI, page 1 "Sales overview" ([`olist_dashboard.pbix`](powerbi/olist_dashboard.pbix), build guide and DAX in [`powerbi/`](powerbi)):

![Power BI sales overview](docs/img/powerbi-sales.png)

Power BI, page 2 "Delivery & satisfaction": late orders get an average review of **2.27** vs **4.29** on time.

![Power BI delivery and satisfaction](docs/img/powerbi-delivery.png)

## Design decisions

- **Postgres on 5433**: a local PostgreSQL may already use 5432.
- **One Python image for loader and dbt**, and a separate virtualenv for them inside the Airflow image: Airflow 2.10 pins SQLAlchemy 1.4, the loader uses 2.0.
- **Snapshot from the source, not from staging**: SCD2 should record what the source system said.
- **`fact_orders` incremental** with `delete+insert` and a 30-day lookback (`vars.orders_lookback_days`): late status changes and deliveries are re-processed.
- **Custom schema names** (`staging`, `marts`, `snapshots`) via [`generate_schema_name`](dbt/macros/generate_schema_name.sql) instead of dbt's default `analytics_marts`.
- **No dbt packages**: fewer moving parts; composite keys are built as text (`order_id-item_id`).

## Not done / next steps

- dbt 1.9 is out of support: upgrade to a current dbt version.
- Airflow runs as `standalone` (SQLite, SequentialExecutor): fine for a demo, not for production.
- Alerts go to the task log only; a real setup would send them to Slack/Telegram.
- Point-in-time join of orders to the customer version valid at purchase time (the snapshot starts today, so history is only demonstrational).
