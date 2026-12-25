-- Read-only post-verifier for 202612240001_other_adda_bilty_due_date_correction.sql.
-- This script inspects catalog/security metadata only; it does not read payment data.
WITH target AS (
  SELECT pg_catalog.to_regclass('public.other_adda_bilty_due_date_corrections') AS table_oid,
    pg_catalog.to_regprocedure('public.correct_other_adda_bilty_due_date(uuid,date,text,uuid)') AS corrector_oid,
    pg_catalog.to_regprocedure('public.get_other_adda_due_reminders(uuid,date)') AS reminders_oid,
    pg_catalog.to_regprocedure('public.ut_guard_other_adda_bilty_due_date_correction()') AS guard_oid,
    (SELECT oid FROM pg_catalog.pg_roles WHERE rolname='authenticated') AS authenticated_oid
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
), tenant_index_contract(check_name, table_name, passed) AS (
  SELECT 'bookings tenant-safe unique key is valid', 'bookings'::text, EXISTS (
    SELECT 1 FROM pg_catalog.pg_index idx
    WHERE idx.indrelid=pg_catalog.to_regclass('public.bookings')
      AND idx.indisunique AND idx.indisvalid AND idx.indisready AND idx.indpred IS NULL
      AND idx.indnkeyatts=2
      AND idx.indkey[0]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='adda_id' AND attnum>0 AND NOT attisdropped)
      AND idx.indkey[1]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='id' AND attnum>0 AND NOT attisdropped)
  )
  UNION ALL
  SELECT 'other_addas tenant-safe unique key is valid', 'other_addas', EXISTS (
    SELECT 1 FROM pg_catalog.pg_index idx
    WHERE idx.indrelid=pg_catalog.to_regclass('public.other_addas')
      AND idx.indisunique AND idx.indisvalid AND idx.indisready AND idx.indpred IS NULL
      AND idx.indnkeyatts=2
      AND idx.indkey[0]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='adda_id' AND attnum>0 AND NOT attisdropped)
      AND idx.indkey[1]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='id' AND attnum>0 AND NOT attisdropped)
  )
  UNION ALL
  SELECT 'Other Adda transactions tenant-safe unique key is valid', 'other_adda_transactions', EXISTS (
    SELECT 1 FROM pg_catalog.pg_index idx
    WHERE idx.indrelid=pg_catalog.to_regclass('public.other_adda_transactions')
      AND idx.indisunique AND idx.indisvalid AND idx.indisready AND idx.indpred IS NULL
      AND idx.indnkeyatts=3
      AND idx.indkey[0]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='adda_id' AND attnum>0 AND NOT attisdropped)
      AND idx.indkey[1]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='other_adda_id' AND attnum>0 AND NOT attisdropped)
      AND idx.indkey[2]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='id' AND attnum>0 AND NOT attisdropped)
  )
  UNION ALL
  SELECT 'Other Adda Bilty links tenant-safe unique key is valid', 'other_adda_bilty_obligation_links', EXISTS (
    SELECT 1 FROM pg_catalog.pg_index idx
    WHERE idx.indrelid=pg_catalog.to_regclass('public.other_adda_bilty_obligation_links')
      AND idx.indisunique AND idx.indisvalid AND idx.indisready AND idx.indpred IS NULL
      AND idx.indnkeyatts=2
      AND idx.indkey[0]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='adda_id' AND attnum>0 AND NOT attisdropped)
      AND idx.indkey[1]=(SELECT attnum FROM pg_catalog.pg_attribute WHERE attrelid=idx.indrelid AND attname='booking_id' AND attnum>0 AND NOT attisdropped)
  )
), checks(check_name, passed, evidence) AS (
  SELECT 'correction ledger exists with RLS forced',
    target.table_oid IS NOT NULL AND EXISTS (SELECT 1 FROM pg_catalog.pg_class relation
      WHERE relation.oid=target.table_oid AND relation.relrowsecurity AND relation.relforcerowsecurity),
    'table='||coalesce(target.table_oid::text,'missing')||'; RLS and FORCE RLS are required.'
  FROM target
  UNION ALL
  SELECT contract.check_name, contract.passed,
    'Expected ordered unique key on public.'||contract.table_name||'; observed indexes: '||coalesce((
      SELECT pg_catalog.string_agg(
        pg_catalog.format('%s: keys=(%s), included=(%s), indnkeyatts=%s, indnatts=%s, unique=%s, valid=%s, ready=%s, non_partial=%s; definition=%s',
          inventory.index_name, inventory.key_columns, inventory.included_columns, inventory.indnkeyatts, inventory.indnatts,
          inventory.indisunique, inventory.indisvalid, inventory.indisready, inventory.non_partial, inventory.index_definition),
        '; ' ORDER BY inventory.index_name)
      FROM tenant_index_inventory inventory
      WHERE inventory.table_name=contract.table_name
    ), 'No indexes found.')
  FROM tenant_index_contract contract
  UNION ALL
  SELECT 'tenant-scoped read policy applies only to authenticated', target.table_oid IS NOT NULL AND EXISTS (
    SELECT 1 FROM pg_catalog.pg_policy policy
    WHERE policy.polrelid=target.table_oid AND policy.polname='other_adda_bilty_due_date_corrections_tenant_read'
      AND policy.polcmd='r' AND policy.polpermissive
      AND policy.polroles=ARRAY[target.authenticated_oid]::oid[]
      AND pg_catalog.pg_get_expr(policy.polqual,policy.polrelid) ILIKE '%current_user_adda_id%'
      AND pg_catalog.pg_get_expr(policy.polqual,policy.polrelid) ILIKE '%is_super_admin%'
      AND pg_catalog.pg_get_expr(policy.polqual,policy.polrelid) ILIKE '%is_active%'
  ), 'Authenticated SELECT policy must retain role, active-profile, and tenant/super-admin predicates.'
  FROM target
  UNION ALL
  SELECT 'audit ledger grants SELECT only to authenticated', target.table_oid IS NOT NULL
    AND pg_catalog.has_table_privilege('authenticated',target.table_oid,'SELECT')
    AND NOT pg_catalog.has_table_privilege('authenticated',target.table_oid,'INSERT')
    AND NOT pg_catalog.has_table_privilege('authenticated',target.table_oid,'UPDATE')
    AND NOT pg_catalog.has_table_privilege('authenticated',target.table_oid,'DELETE')
    AND NOT pg_catalog.has_table_privilege('anon',target.table_oid,'SELECT')
    AND NOT pg_catalog.has_table_privilege('service_role',target.table_oid,'SELECT'),
    'No browser role has direct correction writes; authenticated can read only under RLS.'
  FROM target
  UNION ALL
  SELECT 'protected correction RPC signature and security contract', target.corrector_oid IS NOT NULL AND EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc routine WHERE routine.oid=target.corrector_oid
      AND routine.proowner='postgres'::pg_catalog.regrole AND routine.prosecdef AND routine.provolatile='v'
      AND routine.proconfig @> ARRAY['search_path=""']::text[]
      AND pg_catalog.has_function_privilege('authenticated',routine.oid,'EXECUTE')
      AND pg_catalog.has_function_privilege('service_role',routine.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',routine.oid,'EXECUTE')
      AND NOT EXISTS (SELECT 1 FROM pg_catalog.aclexplode(coalesce(routine.proacl,
        pg_catalog.acldefault('f',routine.proowner))) acl
        WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE')
  ), 'Expected (uuid,date,text,uuid) RETURNS uuid, postgres SECURITY DEFINER VOLATILE, empty search_path, authenticated/service_role only.'
  FROM target
  UNION ALL
  SELECT 'append-only audit triggers are enabled', target.table_oid IS NOT NULL
    AND (SELECT count(*)=2 FROM pg_catalog.pg_trigger trigger_row
      WHERE trigger_row.tgrelid=target.table_oid AND NOT trigger_row.tgisinternal
        AND trigger_row.tgenabled<>'D'
        AND trigger_row.tgname IN ('other_adda_bilty_due_date_corrections_no_update_delete','other_adda_bilty_due_date_corrections_no_truncate')),
    'UPDATE, DELETE and TRUNCATE attempts are blocked by enabled triggers.'
  FROM target
  UNION ALL
  SELECT 'private append-only guard is not directly executable', target.guard_oid IS NOT NULL AND EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc routine WHERE routine.oid=target.guard_oid
      AND routine.proowner='postgres'::pg_catalog.regrole AND routine.prosecdef
      AND routine.proconfig @> ARRAY['search_path=""']::text[]
      AND NOT pg_catalog.has_function_privilege('anon',routine.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('authenticated',routine.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',routine.oid,'EXECUTE')
      AND NOT EXISTS (SELECT 1 FROM pg_catalog.aclexplode(coalesce(routine.proacl,
        pg_catalog.acldefault('f',routine.proowner))) acl
        WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE')
  ), 'Only the table trigger may call the private guard.'
  FROM target
  UNION ALL
  SELECT 'profiles.is_active retains its PostgreSQL boolean type', EXISTS (
    SELECT 1 FROM information_schema.columns column_row
    WHERE column_row.table_schema='public' AND column_row.table_name='profiles'
      AND column_row.column_name='is_active'
      AND column_row.data_type='boolean' AND column_row.udt_name='bool'
  ), 'Expected public.profiles.is_active data_type=boolean and udt_name=bool.'
  UNION ALL
  SELECT 'due reminder RPC preserves security and projects corrected due dates', target.reminders_oid IS NOT NULL AND EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc routine
    WHERE routine.oid=target.reminders_oid AND routine.proowner='postgres'::pg_catalog.regrole
      AND routine.prosecdef AND routine.provolatile='s'
      AND routine.proconfig @> ARRAY['search_path=""']::text[]
      AND pg_catalog.has_function_privilege('authenticated',routine.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',routine.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',routine.oid,'EXECUTE')
      AND NOT EXISTS (SELECT 1 FROM pg_catalog.aclexplode(coalesce(routine.proacl,
        pg_catalog.acldefault('f',routine.proowner))) acl
        WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE')
      AND pg_catalog.pg_get_functiondef(routine.oid) ILIKE '%other_adda_bilty_due_date_corrections%'
      AND pg_catalog.pg_get_functiondef(routine.oid) ILIKE '%other_adda_payment_allocations%'
      AND pg_catalog.pg_get_functiondef(routine.oid) ILIKE '%net_allocated%'
  ), 'Existing reminder signature, owner, SECURITY DEFINER, STABLE, empty search_path, authenticated-only ACL and payment allocation calculation remain intact.'
  FROM target
  UNION ALL
  SELECT 'RPC enforces identity, locks, reason, reversal and idempotency checks', target.corrector_oid IS NOT NULL AND EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc routine WHERE routine.oid=target.corrector_oid
      AND routine.prosrc ILIKE '%ut_other_adda_authorize(v_booking.adda_id,true)%'
      AND routine.prosrc ILIKE '%FOR UPDATE%'
      AND routine.prosrc ILIKE '%v_obligation.amount IS DISTINCT FROM v_booking.freight%'
      AND routine.prosrc ILIKE '%reverses_transaction_id%'
      AND routine.prosrc ILIKE '%idempotency_mismatch%'
      AND routine.prosrc ILIKE '%previous_due_date%'
  ), 'Protected function validates tenant, persisted Bilty identity and immutable obligation history.'
  FROM target
)
SELECT check_name,CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status,evidence
FROM checks ORDER BY check_name;
