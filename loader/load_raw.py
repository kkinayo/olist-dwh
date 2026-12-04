"""Load Olist CSV files into the `raw` schema of PostgreSQL.

What it does for every table:
  1. reads the CSV with pandas (explicit types for zip codes and dates);
  2. light cleaning: trims text, turns empty strings into NULL, drops exact duplicate rows;
  3. replaces the data atomically: CREATE (first run) or TRUNCATE (next runs) + COPY in ONE transaction,
     so a reader never sees a half-loaded table. Not DROP: dbt staging views depend on raw tables;
  4. checks: rows in the table == rows in the cleaned DataFrame, and duplicates by the business key;
  5. adds a primary key when the key is clean, and writes one row per table into raw.load_audit.

Exit code 1 if any check fails, so Airflow / CI mark the step as failed.

Data source: data/raw (full Kaggle dataset) if the CSV files are there, otherwise data/sample
(small committed sample, used by CI).
"""

from __future__ import annotations

import io
import logging
import os
import sys
import time
import uuid
from pathlib import Path

import pandas as pd
from sqlalchemy import create_engine, text

log = logging.getLogger("load_raw")

PROJECT_DIR = Path(__file__).resolve().parents[1]
FULL_DIR = PROJECT_DIR / "data" / "raw"
SAMPLE_DIR = PROJECT_DIR / "data" / "sample"

# table name -> file, business key, columns that must stay text, timestamp columns
TABLES: dict[str, dict] = {
    "customers": {
        "file": "olist_customers_dataset.csv",
        "key": ["customer_id"],
        "text": ["customer_zip_code_prefix"],
        "dates": [],
    },
    "sellers": {
        "file": "olist_sellers_dataset.csv",
        "key": ["seller_id"],
        "text": ["seller_zip_code_prefix"],
        "dates": [],
    },
    "products": {
        "file": "olist_products_dataset.csv",
        "key": ["product_id"],
        "text": [],
        "dates": [],
    },
    "product_category_translation": {
        "file": "product_category_name_translation.csv",
        "key": ["product_category_name"],
        "text": [],
        "dates": [],
    },
    "orders": {
        "file": "olist_orders_dataset.csv",
        "key": ["order_id"],
        "text": [],
        "dates": [
            "order_purchase_timestamp",
            "order_approved_at",
            "order_delivered_carrier_date",
            "order_delivered_customer_date",
            "order_estimated_delivery_date",
        ],
    },
    "order_items": {
        "file": "olist_order_items_dataset.csv",
        "key": ["order_id", "order_item_id"],
        "text": [],
        "dates": ["shipping_limit_date"],
    },
    "order_payments": {
        "file": "olist_order_payments_dataset.csv",
        "key": ["order_id", "payment_sequential"],
        "text": [],
        "dates": [],
    },
    "order_reviews": {
        "file": "olist_order_reviews_dataset.csv",
        "key": ["review_id", "order_id"],
        "text": ["review_comment_title", "review_comment_message"],
        "dates": ["review_creation_date", "review_answer_timestamp"],
    },
    "geolocation": {
        "file": "olist_geolocation_dataset.csv",
        "key": None,  # no natural key: many points per zip prefix
        "text": ["geolocation_zip_code_prefix"],
        "dates": [],
    },
}

AUDIT_DDL = """
create table if not exists raw.load_audit (
    run_id           uuid        not null,
    table_name       text        not null,
    source_file      text        not null,
    csv_rows         integer     not null,
    exact_duplicates integer     not null,
    loaded_rows      integer     not null,
    key_duplicates   integer,
    status           text        not null,
    message          text,
    duration_sec     numeric(8, 2),
    loaded_at        timestamptz not null default now(),
    primary key (run_id, table_name)
)
"""


def pick_data_dir() -> Path:
    override = os.getenv("DATA_DIR")
    if override:
        return Path(override)
    if all((FULL_DIR / cfg["file"]).exists() for cfg in TABLES.values()):
        return FULL_DIR
    log.warning("Full dataset not found in %s, using the sample from %s", FULL_DIR, SAMPLE_DIR)
    return SAMPLE_DIR


def make_engine():
    url = "postgresql+psycopg2://{u}:{p}@{h}:{port}/{db}".format(
        u=os.getenv("PGUSER", "dwh"),
        p=os.getenv("PGPASSWORD", "dwh"),
        h=os.getenv("PGHOST", "localhost"),
        port=os.getenv("PGPORT", "5433"),
        db=os.getenv("PGDATABASE", "olist"),
    )
    return create_engine(url)


def read_and_clean(path: Path, cfg: dict) -> tuple[pd.DataFrame, int, int]:
    """Return (clean DataFrame, rows in the CSV, exact duplicates removed)."""
    df = pd.read_csv(
        path,
        dtype={c: "string" for c in cfg["text"]},
        parse_dates=cfg["dates"],
        encoding="utf-8-sig",  # the translation file starts with a BOM
    )
    csv_rows = len(df)

    # trim text and turn empty strings into NULL
    for col in df.select_dtypes(include=["object", "string"]).columns:
        df[col] = df[col].astype("string").str.strip().replace("", pd.NA)

    # nullable integer types: product_weight_g etc. have gaps and would become float otherwise
    df = df.convert_dtypes(convert_string=False, convert_boolean=False)

    before = len(df)
    df = df.drop_duplicates()
    exact_dups = before - len(df)
    return df, csv_rows, exact_dups


def copy_dataframe(conn, df: pd.DataFrame, table: str) -> None:
    """Fast bulk insert through COPY (much faster than INSERT for 1M geolocation rows)."""
    buf = io.StringIO()
    df.to_csv(buf, index=False, header=False, na_rep="", date_format="%Y-%m-%d %H:%M:%S")
    buf.seek(0)
    cols = ", ".join(f'"{c}"' for c in df.columns)
    cursor = conn.connection.cursor()
    cursor.copy_expert(f"copy raw.{table} ({cols}) from stdin with (format csv, null '')", buf)


def load_table(engine, run_id: str, table: str, cfg: dict, data_dir: Path) -> bool:
    started = time.perf_counter()
    path = data_dir / cfg["file"]
    df, csv_rows, exact_dups = read_and_clean(path, cfg)

    key = cfg["key"]
    key_dups = int(df.duplicated(subset=key).sum()) if key else None

    df["_source_file"] = cfg["file"]
    df["_loaded_at"] = pd.Timestamp.now(tz="UTC").tz_localize(None)

    status, message = "OK", None
    with engine.begin() as conn:  # one transaction: (create | truncate) + copy + checks
        exists = conn.execute(text("select to_regclass(:t)"), {"t": f"raw.{table}"}).scalar() is not None
        if exists:
            # DROP is not possible here: dbt staging views depend on raw tables.
            # TRUNCATE is transactional too: readers wait for the commit instead of seeing an empty table.
            current_cols = conn.execute(
                text(
                    """select column_name from information_schema.columns
                       where table_schema = 'raw' and table_name = :t order by ordinal_position"""
                ),
                {"t": table},
            ).scalars().all()
            if list(current_cols) != list(df.columns):
                raise RuntimeError(
                    f"raw.{table}: source columns changed {list(df.columns)} vs table {list(current_cols)}; "
                    "review the change and migrate the table by hand"
                )
            conn.execute(text(f"truncate table raw.{table}"))
        else:
            df.head(0).to_sql(table, conn, schema="raw", index=False)  # pandas creates the DDL from dtypes

        # with a primary key in place, a duplicate key fails the COPY and the whole transaction rolls back
        copy_dataframe(conn, df, table)

        loaded = conn.execute(text(f"select count(*) from raw.{table}")).scalar_one()
        if loaded != len(df):
            raise RuntimeError(f"raw.{table}: loaded {loaded} rows, expected {len(df)}")

        if not exists and key and key_dups == 0:
            pk_cols = ", ".join(key)
            conn.execute(text(f"alter table raw.{table} add primary key ({pk_cols})"))
        elif key and key_dups:
            status = "WARN"
            message = f"{key_dups} duplicate business keys ({', '.join(key)}), primary key not created"

    duration = round(time.perf_counter() - started, 2)
    with engine.begin() as conn:
        conn.execute(
            text(
                """insert into raw.load_audit (run_id, table_name, source_file, csv_rows, exact_duplicates,
                       loaded_rows, key_duplicates, status, message, duration_sec)
                   values (:run_id, :t, :f, :csv, :dups, :loaded, :kd, :status, :msg, :dur)"""
            ),
            dict(run_id=run_id, t=table, f=str(path.relative_to(PROJECT_DIR)) if path.is_relative_to(PROJECT_DIR) else str(path),
                 csv=csv_rows, dups=exact_dups, loaded=loaded, kd=key_dups, status=status, msg=message, dur=duration),
        )

    log.info(
        "%-30s csv=%8d exact_dups=%7d loaded=%8d key_dups=%s %s %.1fs",
        f"raw.{table}", csv_rows, exact_dups, loaded, key_dups, status, duration,
    )
    return status != "FAIL"


def main() -> int:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    data_dir = pick_data_dir()
    log.info("Loading from %s", data_dir)

    engine = make_engine()
    with engine.begin() as conn:
        conn.execute(text("create schema if not exists raw"))
        conn.execute(text(AUDIT_DDL))

    run_id = str(uuid.uuid4())
    ok = True
    for table, cfg in TABLES.items():
        try:
            ok &= load_table(engine, run_id, table, cfg, data_dir)
        except Exception as exc:  # record the failure and keep loading the other tables
            log.exception("raw.%s failed", table)
            ok = False
            with engine.begin() as conn:
                conn.execute(
                    text(
                        """insert into raw.load_audit (run_id, table_name, source_file, csv_rows, exact_duplicates,
                               loaded_rows, status, message)
                           values (:run_id, :t, :f, 0, 0, 0, 'FAIL', :msg)"""
                    ),
                    dict(run_id=run_id, t=table, f=cfg["file"], msg=str(exc)[:500]),
                )

    log.info("Run %s finished: %s", run_id, "OK" if ok else "FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
