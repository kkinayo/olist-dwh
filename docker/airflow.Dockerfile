# Airflow with the pipeline (pandas + dbt) in a separate virtualenv.
# Airflow 2.10 pins SQLAlchemy 1.4 and its own pandas; a separate venv avoids dependency conflicts.
FROM apache/airflow:2.10.5-python3.11

COPY requirements.txt /tmp/requirements.txt
RUN python -m venv /home/airflow/pipeline-venv \
 && /home/airflow/pipeline-venv/bin/pip install --no-cache-dir -r /tmp/requirements.txt
