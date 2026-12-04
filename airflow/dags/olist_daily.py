"""Daily Olist pipeline: load raw CSV -> dbt snapshot (SCD2) -> dbt run -> dbt test.

The loader and dbt live in their own virtualenv inside the Airflow image (PIPELINE_BIN),
so Airflow's own dependencies never conflict with dbt or pandas.
"""

import logging
import os
from datetime import datetime, timedelta

from airflow import DAG
from airflow.operators.bash import BashOperator

BIN = os.getenv("PIPELINE_BIN", "/home/airflow/pipeline-venv/bin")
PROJECT = os.getenv("PROJECT_DIR", "/opt/project")
DBT = f"{BIN}/dbt"
DBT_ARGS = f"--project-dir {PROJECT}/dbt"

log = logging.getLogger(__name__)


def alert_on_failure(context):
    """Failure alert. Here it goes to the task log; in production this would be Slack / Telegram / e-mail."""
    ti = context["task_instance"]
    log.error(
        "ALERT: task %s failed in DAG %s, run %s, try %s. Log: %s",
        ti.task_id, ti.dag_id, context["run_id"], ti.try_number, ti.log_url,
    )


default_args = {
    "owner": "data-eng",
    "retries": 2,
    "retry_delay": timedelta(minutes=5),
    "on_failure_callback": alert_on_failure,
}

with DAG(
    dag_id="olist_daily",
    description="Load Olist CSV into raw, build the star schema with dbt, run tests",
    schedule="@daily",
    start_date=datetime(2026, 11, 1),
    catchup=False,        # do not backfill every day since start_date
    max_active_runs=1,    # never two loads at the same time
    default_args=default_args,
    tags=["olist", "dbt"],
) as dag:
    load_raw = BashOperator(
        task_id="load_raw",
        bash_command=f"{BIN}/python {PROJECT}/loader/load_raw.py",
    )

    dbt_snapshot = BashOperator(
        task_id="dbt_snapshot",
        bash_command=f"{DBT} snapshot {DBT_ARGS}",
    )

    dbt_run = BashOperator(
        task_id="dbt_run",
        bash_command=f"{DBT} run {DBT_ARGS}",
    )

    dbt_test = BashOperator(
        task_id="dbt_test",
        bash_command=f"{DBT} test {DBT_ARGS}",
        retries=0,  # a failed data test will not fix itself on retry
    )

    load_raw >> dbt_snapshot >> dbt_run >> dbt_test
