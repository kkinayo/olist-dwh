{#
  Custom generic test: the column must not be negative.
  A test passes when the query returns zero rows, so we select the bad rows.
  Usage in yml:   - non_negative
#}
{% test non_negative(model, column_name) %}

select {{ column_name }}
from {{ model }}
where {{ column_name }} < 0

{% endtest %}
