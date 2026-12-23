-- Read-only contract check for 202612200001_manual_diesel_voucher_edit_safety.sql.
-- Run before the migration; this file performs no DDL or DML.
WITH required AS (
  SELECT
    pg_catalog.to_regprocedure('public.ut_guard_manual_voucher_phase2a()') AS guard_oid,
    pg_catalog.to_regprocedure('public.save_manual_voucher_expense_items(bigint,jsonb)') AS item_writer_oid
),
function_meta AS (
  SELECT procedure_row.oid,procedure_row.prosrc,procedure_row.prosecdef,
         procedure_row.provolatile,procedure_row.proconfig,
         pg_catalog.pg_get_userbyid(procedure_row.proowner) AS owner_name,
         procedure_row.proacl
  FROM pg_catalog.pg_proc procedure_row
  CROSS JOIN required
  WHERE procedure_row.oid IN(required.guard_oid,required.item_writer_oid)
),
acl_summary AS (
  SELECT function_meta.oid,
         pg_catalog.count(*) AS acl_entries,
         pg_catalog.count(DISTINCT coalesce(role_row.rolname,'PUBLIC')) AS distinct_grantees,
         pg_catalog.bool_and(coalesce(role_row.rolname,'PUBLIC')=ANY(ARRAY['postgres','anon','authenticated','service_role']::text[])
           AND acl_row.privilege_type='EXECUTE' AND NOT acl_row.is_grantable) AS exact_grantees
  FROM function_meta
  CROSS JOIN LATERAL pg_catalog.aclexplode(function_meta.proacl) acl_row
  LEFT JOIN pg_catalog.pg_roles role_row ON role_row.oid=acl_row.grantee
  GROUP BY function_meta.oid
),
trigger_summary AS (
  SELECT pg_catalog.count(*) AS found_triggers,
         pg_catalog.bool_and(trigger_row.tgenabled='O' AND trigger_row.tgfoid=required.guard_oid
           AND ((trigger_row.tgrelid='public.expenses'::pg_catalog.regclass AND trigger_row.tgname='expenses_manual_voucher_phase2a_guard' AND trigger_row.tgtype=27)
             OR (trigger_row.tgrelid='public.manual_voucher_details'::pg_catalog.regclass AND trigger_row.tgname='manual_voucher_details_phase2a_guard' AND trigger_row.tgtype=31)
             OR (trigger_row.tgrelid='public.manual_voucher_freight_items'::pg_catalog.regclass AND trigger_row.tgname='manual_voucher_freight_items_phase2a_guard' AND trigger_row.tgtype=31)
             OR (trigger_row.tgrelid='public.manual_vehicle_chakkar_settlements'::pg_catalog.regclass AND trigger_row.tgname='manual_vehicle_chakkar_settlements_append_only' AND trigger_row.tgtype=31))) AS enabled_event_contract
  FROM required
  LEFT JOIN pg_catalog.pg_trigger trigger_row ON NOT trigger_row.tgisinternal
    AND trigger_row.tgfoid=required.guard_oid
),
foreign_key_summary AS (
  SELECT
    pg_catalog.count(*) FILTER(WHERE constraint_row.conrelid='public.diesel_entries'::pg_catalog.regclass
      AND constraint_row.conname='diesel_entries_expense_item_fkey'
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)='FOREIGN KEY (expense_item_id) REFERENCES expense_items(id) ON DELETE CASCADE') AS diesel_item_cascade,
    pg_catalog.count(*) FILTER(WHERE constraint_row.conrelid='public.manual_voucher_diesel_initial_payments'::pg_catalog.regclass
      AND constraint_row.conname='manual_voucher_diesel_initial_payments_diesel_entry_id_fkey'
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)='FOREIGN KEY (diesel_entry_id) REFERENCES diesel_entries(id) ON DELETE RESTRICT') AS initial_payment_restrict,
    pg_catalog.count(*) FILTER(WHERE constraint_row.conrelid='public.petrol_pump_payment_allocations'::pg_catalog.regclass
      AND constraint_row.conname='petrol_pump_payment_allocations_diesel_entry_id_fkey'
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)='FOREIGN KEY (diesel_entry_id) REFERENCES diesel_entries(id) ON DELETE RESTRICT') AS allocation_restrict,
    pg_catalog.count(*) FILTER(WHERE constraint_row.conrelid='public.petrol_pump_payment_diesel_targets'::pg_catalog.regclass
      AND constraint_row.conname='petrol_pump_payment_diesel_targets_diesel_entry_id_fkey'
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)='FOREIGN KEY (diesel_entry_id) REFERENCES diesel_entries(id) ON DELETE RESTRICT') AS target_restrict
  FROM pg_catalog.pg_constraint constraint_row
  WHERE constraint_row.contype='f'
),
checks AS (
  SELECT 1 AS check_no,'required functions and relations exist' AS check_name,
    required.guard_oid IS NOT NULL AND required.item_writer_oid IS NOT NULL
      AND pg_catalog.to_regclass('public.expenses') IS NOT NULL
      AND pg_catalog.to_regclass('public.expense_items') IS NOT NULL
      AND pg_catalog.to_regclass('public.diesel_entries') IS NOT NULL
      AND pg_catalog.to_regclass('public.manual_voucher_details') IS NOT NULL
      AND pg_catalog.to_regclass('public.manual_voucher_diesel_initial_payments') IS NOT NULL
      AND pg_catalog.to_regclass('public.petrol_pump_payment_allocations') IS NOT NULL
      AND pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets') IS NOT NULL AS passed,
    'guard, item writer, Diesel, payment, and Voucher dependencies present' AS expected,
    format('guard=%s; item_writer=%s',required.guard_oid IS NOT NULL,required.item_writer_oid IS NOT NULL) AS actual
  FROM required
  UNION ALL
  SELECT 2,'guard definition and Manual protections are recognized',
    EXISTS(SELECT 1 FROM function_meta WHERE oid=required.guard_oid
      AND (
        (prosrc LIKE '%v_manual:=OLD.voucher_source=%'
          AND prosrc LIKE '%v_manual:=NEW.voucher_source=%')
        OR (prosrc LIKE '%v_manual:=coalesce(OLD.voucher_source=''manual'',false)%'
          AND prosrc LIKE '%v_manual:=coalesce(NEW.voucher_source=''manual'',false)%'
          AND prosrc LIKE '%IF v_manual IS DISTINCT FROM true THEN RETURN OLD; END IF;%'
          AND prosrc LIKE '%IF v_manual IS DISTINCT FROM true THEN RETURN NEW; END IF;%')
      )
      AND prosrc LIKE '%MANUAL_VOUCHER_SOURCE_IS_IMMUTABLE%'
      AND prosrc LIKE '%FINALIZED_MANUAL_VOUCHER_IS_IMMUTABLE%'
      AND prosrc LIKE '%MANUAL_VOUCHER_SETTLEMENT_CONTEXT_MISMATCH%'),
    'known guard body with Manual source, finalization, and settlement checks',
    coalesce((SELECT owner_name||'; definer='||prosecdef::text||'; path='||coalesce(proconfig::text,'NULL') FROM function_meta WHERE oid=required.guard_oid),'missing')
  FROM required
  UNION ALL
  SELECT 3,'expense-item writer has the authoritative tenant and lifecycle checks',
    EXISTS(SELECT 1 FROM function_meta WHERE oid=required.item_writer_oid
      AND prosrc LIKE '%MANUAL_VOUCHER_ADDA_MISMATCH%'
      AND prosrc LIKE '%MANUAL_VOUCHER_VEHICLE_OR_DRIVER_CONTEXT_INVALID%'
      AND prosrc LIKE '%FINALIZED_MANUAL_VOUCHER_IS_IMMUTABLE%'
      AND prosrc LIKE '%ut_manual_voucher_source_items_assert%'
      AND prosrc LIKE '%DELETE FROM public.expense_items item%'
      AND prosrc LIKE '%item.expense_class=''regular_trip''%'),
    'current protected expense writer and expected replacement point',
    coalesce((SELECT owner_name||'; definer='||prosecdef::text||'; path='||coalesce(proconfig::text,'NULL') FROM function_meta WHERE oid=required.item_writer_oid),'missing')
  FROM required
  UNION ALL
  SELECT 4,'guard owner, SECURITY DEFINER, volatility, and fixed search_path',
    EXISTS(SELECT 1 FROM function_meta WHERE oid=required.guard_oid AND owner_name='postgres'
      AND prosecdef AND provolatile='v' AND proconfig=ARRAY['search_path=""']::text[]),
    'postgres; SECURITY DEFINER; VOLATILE; search_path=""',
    coalesce((SELECT owner_name||'; definer='||prosecdef::text||'; volatility='||provolatile::text||'; config='||proconfig::text FROM function_meta WHERE oid=required.guard_oid),'missing')
  FROM required
  UNION ALL
  SELECT 5,'item-writer owner, SECURITY DEFINER, volatility, and fixed search_path',
    EXISTS(SELECT 1 FROM function_meta WHERE oid=required.item_writer_oid AND owner_name='postgres'
      AND prosecdef AND provolatile='v' AND proconfig=ARRAY['search_path=""']::text[]),
    'postgres; SECURITY DEFINER; VOLATILE; search_path=""',
    coalesce((SELECT owner_name||'; definer='||prosecdef::text||'; volatility='||provolatile::text||'; config='||proconfig::text FROM function_meta WHERE oid=required.item_writer_oid),'missing')
  FROM required
  UNION ALL
  SELECT 6,'guard direct ACL is preserved',
    coalesce((SELECT acl_entries=4 AND distinct_grantees=4 AND exact_grantees FROM acl_summary WHERE oid=required.guard_oid),false),
    'EXECUTE for postgres, anon, authenticated, service_role only; no grant option',
    coalesce((SELECT acl_entries||' entries; '||distinct_grantees||' grantees; expected-role/executable='||exact_grantees::text FROM acl_summary WHERE oid=required.guard_oid),'missing ACL')
  FROM required
  UNION ALL
  SELECT 7,'item-writer direct ACL is preserved',
    coalesce((SELECT acl_entries=4 AND distinct_grantees=4 AND exact_grantees FROM acl_summary WHERE oid=required.item_writer_oid),false),
    'EXECUTE for postgres, anon, authenticated, service_role only; no grant option',
    coalesce((SELECT acl_entries||' entries; '||distinct_grantees||' grantees; expected-role/executable='||exact_grantees::text FROM acl_summary WHERE oid=required.item_writer_oid),'missing ACL')
  FROM required
  UNION ALL
  SELECT 8,'four existing guard triggers are enabled with unchanged events',
    trigger_summary.found_triggers=4 AND coalesce(trigger_summary.enabled_event_contract,false),
    'four enabled triggers; expenses DELETE/UPDATE; other three INSERT/UPDATE/DELETE; all BEFORE ROW',
    format('found=%s; enabled/event/function contract=%s',trigger_summary.found_triggers,coalesce(trigger_summary.enabled_event_contract,false))
  FROM trigger_summary
  UNION ALL
  SELECT 9,'Diesel and payment-history foreign keys are intact',
    foreign_key_summary.diesel_item_cascade=1 AND foreign_key_summary.initial_payment_restrict=1
      AND foreign_key_summary.allocation_restrict=1 AND foreign_key_summary.target_restrict=1,
    'Diesel item CASCADE; initial payment, allocation, and target Diesel FKs RESTRICT',
    format('cascade=%s; initial=%s; allocation=%s; target=%s',foreign_key_summary.diesel_item_cascade,foreign_key_summary.initial_payment_restrict,foreign_key_summary.allocation_restrict,foreign_key_summary.target_restrict)
  FROM foreign_key_summary
  UNION ALL
  SELECT 10,'RLS remains enabled on Diesel and expense items',
    coalesce((SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid='public.expense_items'::pg_catalog.regclass),false)
      AND coalesce((SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid='public.diesel_entries'::pg_catalog.regclass),false),
    'RLS enabled on public.expense_items and public.diesel_entries',
    format('expense_items=%s; diesel_entries=%s',coalesce((SELECT relrowsecurity::text FROM pg_catalog.pg_class WHERE oid='public.expense_items'::pg_catalog.regclass),'missing'),coalesce((SELECT relrowsecurity::text FROM pg_catalog.pg_class WHERE oid='public.diesel_entries'::pg_catalog.regclass),'missing'))
  UNION ALL
  SELECT 11,'atomic Manual Diesel RPC dependency is present',
    pg_catalog.to_regprocedure('public.save_manual_voucher_draft_with_diesel(uuid,uuid,bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date,jsonb)') IS NOT NULL
      AND pg_catalog.to_regprocedure('public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)') IS NOT NULL,
    'atomic Manual Diesel save and source-integrity assertion present',
    format('atomic_rpc=%s; source_assert=%s',pg_catalog.to_regprocedure('public.save_manual_voucher_draft_with_diesel(uuid,uuid,bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date,jsonb)') IS NOT NULL,pg_catalog.to_regprocedure('public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)') IS NOT NULL)
)
SELECT check_no,check_name,CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status,expected,actual
FROM checks ORDER BY check_no;
