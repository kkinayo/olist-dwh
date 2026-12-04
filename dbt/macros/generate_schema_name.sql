{#
  By default dbt names custom schemas "<target schema>_<custom>", e.g. analytics_marts.
  Here the custom name is used as is: staging, marts, snapshots. Simpler for BI and for reading the database.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
