WITH expected_index AS (
  SELECT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_index AS index_row
    JOIN pg_catalog.pg_class AS index_class
      ON index_class.oid = index_row.indexrelid
    JOIN pg_catalog.pg_namespace AS index_schema
      ON index_schema.oid = index_class.relnamespace
    JOIN pg_catalog.pg_class AS table_class
      ON table_class.oid = index_row.indrelid
    JOIN pg_catalog.pg_namespace AS table_schema
      ON table_schema.oid = table_class.relnamespace
    WHERE index_schema.nspname = 'public'
      AND index_class.relname = 'oil_shops_one_adda_owned_per_adda_uidx'
      AND table_schema.nspname = 'public'
      AND table_class.relname = 'oil_shops'
      AND index_row.indisunique
      AND index_row.indisvalid
      AND index_row.indisready
      AND index_row.indnatts = 1
      AND pg_catalog.pg_get_indexdef(index_class.oid, 1, true) = 'adda_id'
      AND index_row.indpred IS NOT NULL
      AND pg_catalog.strpos(
        pg_catalog.lower(pg_catalog.pg_get_expr(index_row.indpred, index_row.indrelid)),
        'shop_type'
      ) > 0
      AND pg_catalog.strpos(
        pg_catalog.lower(pg_catalog.pg_get_expr(index_row.indpred, index_row.indrelid)),
        'adda_owned'
      ) > 0
  ) AS is_valid
), duplicate_addas AS (
  SELECT shop.adda_id
  FROM public.oil_shops AS shop
  WHERE shop.shop_type = 'adda_owned'
  GROUP BY shop.adda_id
  HAVING count(*) > 1
)
SELECT
  'OWNED_STORE_UNIQUE_INDEX'::text AS check_name,
  'Valid unique partial index on oil_shops(adda_id) for shop_type=adda_owned'::text AS expected,
  CASE WHEN expected_index.is_valid THEN 'present and valid' ELSE 'missing or invalid' END::text AS actual,
  CASE WHEN expected_index.is_valid THEN 'PASS' ELSE 'FAIL' END::text AS result
FROM expected_index
UNION ALL
SELECT
  'NO_DUPLICATE_OWNED_STORES'::text,
  '0 duplicate Adda groups'::text,
  count(*)::text || ' duplicate Adda groups'::text,
  CASE WHEN count(*) = 0 THEN 'PASS' ELSE 'FAIL' END::text
FROM duplicate_addas;
