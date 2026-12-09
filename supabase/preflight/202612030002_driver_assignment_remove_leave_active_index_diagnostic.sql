-- Read-only diagnostic for the active-leave unique index contract.
-- Catalog metadata only; no business rows are read or changed.
WITH expected_index(index_name) AS (
  VALUES ('driver_leave_history_one_active_uidx')
),
target_table AS (
  SELECT c.oid
  FROM pg_catalog.pg_class AS c
  JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relname = 'driver_leave_history'
)
SELECT
  'public.driver_leave_history' AS expected_table,
  e.index_name,
  (SELECT pg_catalog.count(*) FROM target_table) AS target_table_count,
  ix.oid IS NOT NULL AS named_index_found,
  ix.relkind AS named_relation_kind,
  (i.indexrelid IS NOT NULL AND i.indrelid = (SELECT oid FROM target_table)) AS attached_to_expected_table,
  CASE WHEN ix.oid IS NULL THEN NULL ELSE pg_catalog.pg_get_indexdef(ix.oid) END AS index_definition,
  CASE WHEN i.indexrelid IS NULL OR i.indpred IS NULL THEN NULL
       ELSE pg_catalog.pg_get_expr(i.indpred, i.indrelid)
  END AS predicate_expression,
  i.indisunique AS is_unique,
  i.indisvalid AS is_valid,
  i.indisready AS is_ready,
  i.indislive AS is_live,
  i.indisprimary AS is_primary,
  i.indnkeyatts AS key_attribute_count,
  i.indnatts AS total_attribute_count,
  i.indkey::text AS index_key_vector,
  CASE WHEN i.indexrelid IS NULL THEN NULL
       ELSE ARRAY(
         SELECT a.attname::text
         FROM pg_catalog.unnest(i.indkey) WITH ORDINALITY AS key_column(attnum, ord)
         JOIN pg_catalog.pg_attribute AS a
           ON a.attrelid = i.indrelid AND a.attnum = key_column.attnum
         WHERE key_column.ord <= i.indnkeyatts
         ORDER BY key_column.ord
       )
  END AS key_columns,
  CASE WHEN i.indexrelid IS NULL THEN NULL
       ELSE ARRAY(
         SELECT key_column.attnum::smallint
         FROM pg_catalog.unnest(i.indkey) WITH ORDINALITY AS key_column(attnum, ord)
         WHERE key_column.ord <= i.indnkeyatts
         ORDER BY key_column.ord
       )
  END AS key_attribute_numbers
FROM expected_index AS e
LEFT JOIN pg_catalog.pg_namespace AS n ON n.nspname = 'public'
LEFT JOIN pg_catalog.pg_class AS ix ON ix.relnamespace = n.oid AND ix.relname = e.index_name
LEFT JOIN pg_catalog.pg_index AS i ON i.indexrelid = ix.oid
ORDER BY e.index_name;
