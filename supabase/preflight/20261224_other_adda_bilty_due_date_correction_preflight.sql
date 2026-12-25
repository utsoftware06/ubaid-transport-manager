-- Read-only preflight for 202612240001_other_adda_bilty_due_date_correction.sql.
-- Run before applying the migration. Every row reports one independent check.
WITH source_objects AS (
  SELECT
    pg_catalog.to_regclass('public.bookings') AS bookings,
    pg_catalog.to_regclass('public.other_addas') AS other_addas,
    pg_catalog.to_regclass('public.other_adda_transactions') AS transactions,
    pg_catalog.to_regclass('public.other_adda_bilty_obligation_links') AS links,
    pg_catalog.to_regprocedure('public.ut_other_adda_authorize(uuid,boolean)') AS authorize_fn,
    pg_catalog.to_regprocedure('public.get_other_adda_due_reminders(uuid,date)') AS reminders_fn
), tenant_index_inventory AS (
  SELECT table_row.relname AS table_name, index_row.relname AS index_name,
    idx.indnkeyatts, idx.indnatts, idx.indisunique, idx.indisvalid, idx.indisready,
    (idx.indpred IS NULL) AS non_partial,
    coalesce((SELECT pg_catalog.string_agg(
      pg_catalog.pg_get_indexdef(index_row.oid, position_row.column_no, true), ', ' ORDER BY position_row.column_no)
      FROM pg_catalog.generate_series(1, idx.indnkeyatts::integer) AS position_row(column_no)), '(none)') AS key_columns,
    coalesce((SELECT pg_catalog.string_agg(
      pg_catalog.pg_get_indexdef(index_row.oid, position_row.column_no, true), ', ' ORDER BY position_row.column_no)
      FROM pg_catalog.generate_series(idx.indnkeyatts::integer + 1, idx.indnatts::integer) AS position_row(column_no)), '(none)') AS included_columns,
    pg_catalog.pg_get_indexdef(index_row.oid) AS index_definition
  FROM pg_catalog.pg_index idx
  JOIN pg_catalog.pg_class index_row ON index_row.oid=idx.indexrelid
  JOIN pg_catalog.pg_class table_row ON table_row.oid=idx.indrelid
  JOIN pg_catalog.pg_namespace table_schema ON table_schema.oid=table_row.relnamespace
  WHERE table_schema.nspname='public'
    AND table_row.relname IN ('bookings','other_addas','other_adda_transactions','other_adda_bilty_obligation_links')
), tenant_index_evidence AS (
  SELECT coalesce(pg_catalog.string_agg(
    pg_catalog.format('%s.%s: keys=(%s), included=(%s), indnkeyatts=%s, indnatts=%s, unique=%s, valid=%s, ready=%s, non_partial=%s; definition=%s',
      table_name, index_name, key_columns, included_columns, indnkeyatts, indnatts,
      indisunique, indisvalid, indisready, non_partial, index_definition),
    '; ' ORDER BY table_name, index_name),
    'No indexes found on the four expected public relations.') AS evidence
  FROM tenant_index_inventory
), checks(check_name, passed, evidence) AS (
  SELECT 'required source relations and authorization functions exist',
    bookings IS NOT NULL AND other_addas IS NOT NULL AND transactions IS NOT NULL
      AND links IS NOT NULL AND authorize_fn IS NOT NULL AND reminders_fn IS NOT NULL,
    'bookings='||coalesce(bookings::text,'missing')||'; other_addas='||coalesce(other_addas::text,'missing')
      ||'; transactions='||coalesce(transactions::text,'missing')||'; obligation_links='||coalesce(links::text,'missing')
      ||'; authorize='||(authorize_fn IS NOT NULL)::text||'; reminders='||(reminders_fn IS NOT NULL)::text
  FROM source_objects
  UNION ALL
  SELECT 'required source columns have expected types', NOT EXISTS (
    SELECT 1 FROM (VALUES
      ('bookings','id','uuid'),('bookings','adda_id','uuid'),('bookings','freight','numeric'),
      ('bookings','freight_receivable_from','text'),('bookings','freight_receivable_other_adda_id','uuid'),
      ('other_addas','id','uuid'),('other_addas','adda_id','uuid'),
      ('other_adda_bilty_obligation_links','adda_id','uuid'),('other_adda_bilty_obligation_links','other_adda_id','uuid'),
      ('other_adda_bilty_obligation_links','booking_id','uuid'),('other_adda_bilty_obligation_links','obligation_transaction_id','uuid'),
      ('other_adda_transactions','id','uuid'),('other_adda_transactions','adda_id','uuid'),
      ('other_adda_transactions','other_adda_id','uuid'),('other_adda_transactions','transaction_date','date'),
      ('other_adda_transactions','due_date','date'),('other_adda_transactions','side','text'),
      ('other_adda_transactions','amount','numeric'),('other_adda_transactions','event_type','text'),
      ('other_adda_transactions','origin','text'),('other_adda_transactions','reverses_transaction_id','uuid'),
      ('profiles','id','uuid'),('profiles','is_active','bool')
    ) AS expected(table_name,column_name,udt_name)
    LEFT JOIN information_schema.columns actual
      ON actual.table_schema='public' AND actual.table_name=expected.table_name
     AND actual.column_name=expected.column_name
    WHERE actual.column_name IS NULL OR actual.udt_name IS DISTINCT FROM expected.udt_name
  ),
    'booking, obligation-link, Other Adda, transaction, and active-profile identity columns match the expected types.'
  UNION ALL
  SELECT 'tenant-safe composite unique keys exist',
    EXISTS (
      SELECT 1 FROM pg_catalog.pg_index idx
      WHERE idx.indrelid=pg_catalog.to_regclass('public.bookings')
        AND idx.indisunique AND idx.indisvalid AND idx.indisready AND idx.indpred IS NULL
        AND idx.indnkeyatts=2
        AND idx.indkey[0]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='adda_id' AND attnum>0 AND NOT attisdropped)
        AND idx.indkey[1]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='id' AND attnum>0 AND NOT attisdropped)
    ) AND EXISTS (
      SELECT 1 FROM pg_catalog.pg_index idx
      WHERE idx.indrelid=pg_catalog.to_regclass('public.other_addas')
        AND idx.indisunique AND idx.indisvalid AND idx.indisready AND idx.indpred IS NULL
        AND idx.indnkeyatts=2
        AND idx.indkey[0]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='adda_id' AND attnum>0 AND NOT attisdropped)
        AND idx.indkey[1]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='id' AND attnum>0 AND NOT attisdropped)
    ) AND EXISTS (
      SELECT 1 FROM pg_catalog.pg_index idx
      WHERE idx.indrelid=pg_catalog.to_regclass('public.other_adda_transactions')
        AND idx.indisunique AND idx.indisvalid AND idx.indisready AND idx.indpred IS NULL
        AND idx.indnkeyatts=3
        AND idx.indkey[0]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='adda_id' AND attnum>0 AND NOT attisdropped)
        AND idx.indkey[1]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='other_adda_id' AND attnum>0 AND NOT attisdropped)
        AND idx.indkey[2]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='id' AND attnum>0 AND NOT attisdropped)
    ) AND EXISTS (
      SELECT 1 FROM pg_catalog.pg_index idx
      WHERE idx.indrelid=pg_catalog.to_regclass('public.other_adda_bilty_obligation_links')
        AND idx.indisunique AND idx.indisvalid AND idx.indisready AND idx.indpred IS NULL
        AND idx.indnkeyatts=2
        AND idx.indkey[0]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='adda_id' AND attnum>0 AND NOT attisdropped)
        AND idx.indkey[1]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='booking_id' AND attnum>0 AND NOT attisdropped)
    ),
    'Required ordered identity keys: bookings(adda_id,id), other_addas(adda_id,id), transactions(adda_id,other_adda_id,id), links(adda_id,booking_id). Observed indexes: '||tenant_index_evidence.evidence
  FROM tenant_index_evidence
  UNION ALL
  SELECT 'existing due reminder RPC has its security contract', EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc routine
    WHERE routine.oid=pg_catalog.to_regprocedure('public.get_other_adda_due_reminders(uuid,date)')
      AND routine.proowner='postgres'::pg_catalog.regrole AND routine.prosecdef AND routine.provolatile='s'
      AND routine.proconfig @> ARRAY['search_path=""']::text[]
      AND pg_catalog.has_function_privilege('authenticated',routine.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',routine.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',routine.oid,'EXECUTE')
      AND NOT EXISTS (SELECT 1 FROM pg_catalog.aclexplode(coalesce(routine.proacl,
        pg_catalog.acldefault('f',routine.proowner))) acl
        WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE')
  ), 'Expected postgres owner, SECURITY DEFINER, STABLE, empty search_path, authenticated-only EXECUTE, service_role/anon/PUBLIC denied.'
  UNION ALL
  SELECT 'correction table is not already installed', pg_catalog.to_regclass('public.other_adda_bilty_due_date_corrections') IS NULL,
    'The forward migration creates this append-only audit ledger.'
  UNION ALL
  SELECT 'correction RPC is not already installed', pg_catalog.to_regprocedure('public.correct_other_adda_bilty_due_date(uuid,date,text,uuid)') IS NULL,
    'The forward migration creates this protected RPC.'
  UNION ALL
  SELECT 'append-only correction guard names are unused',
    pg_catalog.to_regprocedure('public.ut_guard_other_adda_bilty_due_date_correction()') IS NULL
      AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_class relation JOIN pg_catalog.pg_namespace schema_row ON schema_row.oid=relation.relnamespace
        WHERE schema_row.nspname='public' AND relation.relname='other_adda_bilty_due_date_corrections'),
    'No correction relation or private guard collision is present.'
)
SELECT check_name,CASE WHEN passed THEN 'PASS' ELSE 'BLOCKED' END AS status,evidence
FROM checks ORDER BY check_name;
