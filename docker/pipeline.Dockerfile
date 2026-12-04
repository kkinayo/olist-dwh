# One image for the Python loader and dbt: same versions locally, in compose and in CI
FROM python:3.11-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt

# the project itself is mounted as a volume (see docker-compose.yml)
