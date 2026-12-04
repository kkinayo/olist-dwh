"""Build a small, referentially consistent sample of the Olist dataset for CI.

Takes N random orders (fixed seed) and keeps only the rows related to them:
customers, items, payments, reviews, the products and sellers in those items,
and a few geolocation points per zip prefix that occurs in the sample.

Usage: python scripts/make_sample.py [n_orders]
"""

import sys
from pathlib import Path

import pandas as pd

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "data" / "raw"
DST = ROOT / "data" / "sample"


def read(name: str, **kw) -> pd.DataFrame:
    return pd.read_csv(SRC / name, dtype=str, keep_default_na=False, encoding="utf-8-sig", **kw)


def write(df: pd.DataFrame, name: str) -> None:
    df.to_csv(DST / name, index=False)
    print(f"{name:45s} {len(df):7d} rows")


def main(n_orders: int) -> None:
    DST.mkdir(parents=True, exist_ok=True)

    orders = read("olist_orders_dataset.csv").sample(n=n_orders, random_state=42)
    order_ids = set(orders["order_id"])

    customers = read("olist_customers_dataset.csv")
    customers = customers[customers["customer_id"].isin(orders["customer_id"])]

    items = read("olist_order_items_dataset.csv")
    items = items[items["order_id"].isin(order_ids)]

    payments = read("olist_order_payments_dataset.csv")
    payments = payments[payments["order_id"].isin(order_ids)]

    reviews = read("olist_order_reviews_dataset.csv")
    reviews = reviews[reviews["order_id"].isin(order_ids)]

    products = read("olist_products_dataset.csv")
    products = products[products["product_id"].isin(items["product_id"])]

    sellers = read("olist_sellers_dataset.csv")
    sellers = sellers[sellers["seller_id"].isin(items["seller_id"])]

    zips = set(customers["customer_zip_code_prefix"]) | set(sellers["seller_zip_code_prefix"])
    geo = read("olist_geolocation_dataset.csv")
    geo = geo[geo["geolocation_zip_code_prefix"].isin(zips)].groupby("geolocation_zip_code_prefix").head(3)

    write(orders, "olist_orders_dataset.csv")
    write(customers, "olist_customers_dataset.csv")
    write(items, "olist_order_items_dataset.csv")
    write(payments, "olist_order_payments_dataset.csv")
    write(reviews, "olist_order_reviews_dataset.csv")
    write(products, "olist_products_dataset.csv")
    write(sellers, "olist_sellers_dataset.csv")
    write(geo, "olist_geolocation_dataset.csv")
    write(read("product_category_name_translation.csv"), "product_category_name_translation.csv")


if __name__ == "__main__":
    main(int(sys.argv[1]) if len(sys.argv) > 1 else 2000)
