-- Runs once, when the postgres volume is created (docker-entrypoint-initdb.d)
create schema if not exists raw;        -- data as loaded from CSV (Python loader)
create schema if not exists reporting;  -- PL/pgSQL procedure demo (sql/plpgsql)
-- staging, marts and snapshots schemas are created by dbt
