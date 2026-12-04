/*
  SCD2 demo: three customers "move" to another city. Then `dbt snapshot` closes their old version
  (dbt_valid_to = now) and opens a new one.

  Run:
    docker compose exec postgres psql -U dwh -d olist -f /sql/demo/simulate_customer_moves.sql
    docker compose run --rm dbt dbt snapshot --project-dir dbt
    docker compose run --rm dbt dbt run --project-dir dbt --select dim_customer dim_customer_history

  The next daily load restores the original CSV values, so the snapshot will record a move back:
  that is also correct SCD2 behaviour (history only grows).
*/
update raw.customers c
set    customer_city = v.new_city,
       customer_state = v.new_state,
       customer_zip_code_prefix = v.new_zip
from (values
        ('06b8999e2fba1a1fbc88172c00ba8bc7', 'rio de janeiro', 'RJ', '20040'),
        ('18955e83d337fd6b2def6b18a428ac77', 'curitiba',       'PR', '80010'),
        ('4e7b3e00288586ebd08712fdd0374a03', 'belo horizonte', 'MG', '30110')
     ) as v(customer_id, new_city, new_state, new_zip)
where  c.customer_id = v.customer_id
returning c.customer_id, c.customer_city, c.customer_state;
