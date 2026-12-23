-- Read-only contract check for 202612200001_manual_diesel_voucher_edit_safety.sql.
-- Run before the migration; this file performs no DDL or DML.
-- Hosted deployment gate: all checks 1-13 must PASS; check 14 must report
-- BASELINE_READY. ALREADY_APPLIED or BLOCKED means stop and do not run the SQL.
-- Before deployment, save pg_get_functiondef plus owner/proacl/proconfig for
-- both target functions. The migration is transactional: an error before its
-- COMMIT rolls back both replacements. If a later rollback is required after
-- COMMIT, restore only those saved function definitions and verify metadata;
-- never delete Diesel, payment, allocation, or Cashbook history.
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
         pg_catalog.array_agg(coalesce(role_row.rolname::text,'PUBLIC') ORDER BY coalesce(role_row.rolname::text,'PUBLIC') COLLATE "C") AS grantee_names,
         pg_catalog.bool_and(acl_row.privilege_type='EXECUTE' AND NOT acl_row.is_grantable) AS execute_without_grant_option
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
    coalesce((SELECT acl_entries=2 AND grantee_names = ARRAY['postgres','service_role']::text[] AND execute_without_grant_option
      AND NOT pg_catalog.has_function_privilege('anon',required.guard_oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('authenticated',required.guard_oid,'EXECUTE') FROM acl_summary WHERE oid=required.guard_oid),false),
    'direct EXECUTE for postgres and service_role only; no PUBLIC, anon, authenticated, or grant option',
    coalesce((SELECT acl_entries||' entries; direct grantees='||grantee_names::text||'; execute/no-grant-option='||execute_without_grant_option::text FROM acl_summary WHERE oid=required.guard_oid),'missing ACL')
  FROM required
  UNION ALL
  SELECT 7,'item-writer direct ACL is preserved',
    coalesce((SELECT acl_entries=3 AND grantee_names = ARRAY['authenticated','postgres','service_role']::text[] AND execute_without_grant_option
      AND pg_catalog.has_function_privilege('authenticated',required.item_writer_oid,'EXECUTE')
      AND pg_catalog.has_function_privilege('service_role',required.item_writer_oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',required.item_writer_oid,'EXECUTE') FROM acl_summary WHERE oid=required.item_writer_oid),false),
    'direct EXECUTE for authenticated, postgres, and service_role only; no PUBLIC, anon, or grant option',
    coalesce((SELECT acl_entries||' entries; direct grantees='||grantee_names::text||'; execute/no-grant-option='||execute_without_grant_option::text FROM acl_summary WHERE oid=required.item_writer_oid),'missing ACL')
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
  UNION ALL
  SELECT 12,'hosted legacy-paid migration postconditions are present',
    EXISTS(SELECT 1 FROM pg_catalog.pg_attribute attribute_row
      WHERE attribute_row.attrelid=pg_catalog.to_regclass('public.diesel_entries')
        AND attribute_row.attname='legacy_paid_amount'
        AND attribute_row.atttypid='numeric'::pg_catalog.regtype
        AND attribute_row.attnotnull AND attribute_row.attnum>0 AND NOT attribute_row.attisdropped)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_constraint constraint_row
      WHERE constraint_row.conrelid=pg_catalog.to_regclass('public.diesel_entries')
        AND constraint_row.conname='diesel_entries_legacy_paid_source_check'
        AND constraint_row.contype='c' AND constraint_row.convalidated)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row
      WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.ut_capture_loading_diesel_legacy_paid()')
        AND procedure_row.prosecdef
        AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
        AND procedure_row.proconfig=ARRAY['search_path=""']::text[]
        AND NOT pg_catalog.has_function_privilege('anon',procedure_row.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('authenticated',procedure_row.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',procedure_row.oid,'EXECUTE'))
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_trigger trigger_row
      WHERE trigger_row.tgrelid=pg_catalog.to_regclass('public.diesel_entries')
        AND trigger_row.tgname='diesel_entries_capture_loading_legacy_paid'
        AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled IN('O','A')
        AND trigger_row.tgtype=7
        AND trigger_row.tgfoid=pg_catalog.to_regprocedure('public.ut_capture_loading_diesel_legacy_paid()'))
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row
      WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_statement(uuid,uuid)')
        AND procedure_row.prosecdef AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
        AND 'search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]))
        AND pg_catalog.has_function_privilege('authenticated',procedure_row.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('anon',procedure_row.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',procedure_row.oid,'EXECUTE')),
    'legacy_paid_amount, validated source check, protected capture trigger, and statement RPC installed',
    format('column=%s; constraint=%s; capture_function=%s; capture_trigger=%s; statement_rpc=%s',
      EXISTS(SELECT 1 FROM pg_catalog.pg_attribute attribute_row
        WHERE attribute_row.attrelid=pg_catalog.to_regclass('public.diesel_entries') AND attribute_row.attname='legacy_paid_amount'
          AND attribute_row.atttypid='numeric'::pg_catalog.regtype AND attribute_row.attnotnull
          AND attribute_row.attnum>0 AND NOT attribute_row.attisdropped),
      EXISTS(SELECT 1 FROM pg_catalog.pg_constraint constraint_row
        WHERE constraint_row.conrelid=pg_catalog.to_regclass('public.diesel_entries') AND constraint_row.conname='diesel_entries_legacy_paid_source_check'
          AND constraint_row.contype='c' AND constraint_row.convalidated),
      pg_catalog.to_regprocedure('public.ut_capture_loading_diesel_legacy_paid()') IS NOT NULL,
      EXISTS(SELECT 1 FROM pg_catalog.pg_trigger trigger_row
        WHERE trigger_row.tgrelid=pg_catalog.to_regclass('public.diesel_entries') AND trigger_row.tgname='diesel_entries_capture_loading_legacy_paid'
          AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled IN('O','A') AND trigger_row.tgtype=7),
      pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_statement(uuid,uuid)') IS NOT NULL)
  UNION ALL
  SELECT 13,'hosted installment migration postconditions are present',
    EXISTS(SELECT 1 FROM pg_catalog.pg_class class_row
      WHERE class_row.oid=pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets')
        AND class_row.relrowsecurity AND class_row.relforcerowsecurity
        AND pg_catalog.pg_get_userbyid(class_row.relowner)='postgres')
    AND NOT EXISTS(SELECT 1 FROM (VALUES
        ('request_id'),('payment_id'),('petrol_pump_id'),('adda_id'),('voucher_id'),('vehicle_id'),('diesel_entry_id'),
        ('manual_voucher_id'),('diesel_request_id'),('loading_id'),('legacy_adda_id'),('entry_date'),('diesel_total_amount'),
        ('amount'),('payment_date'),('payment_method'),('reference_no'),('remarks'),('created_by'),('created_at')
      ) required_column(column_name)
      WHERE NOT EXISTS(SELECT 1 FROM pg_catalog.pg_attribute attribute_row
        WHERE attribute_row.attrelid=pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets')
          AND attribute_row.attname=required_column.column_name AND attribute_row.attnum>0 AND NOT attribute_row.attisdropped))
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_policy policy_row
      WHERE policy_row.polrelid=pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets')
        AND policy_row.polname='petrol_pump_payment_diesel_targets_select_own_adda'
        AND policy_row.polcmd='r'
        AND policy_row.polroles=ARRAY[(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='authenticated')]::oid[]
        AND pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid) ILIKE '%current_user_adda_id%'
        AND pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid) ILIKE '%is_active%'
        AND pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid) ILIKE '%super_admin%')
    AND NOT EXISTS(SELECT 1 FROM pg_catalog.pg_policy policy_row
      WHERE policy_row.polrelid=pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets') AND policy_row.polcmd<>'r')
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_index index_row JOIN pg_catalog.pg_class index_class ON index_class.oid=index_row.indexrelid
      WHERE index_row.indrelid=pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets')
        AND index_class.relname='petrol_pump_payment_diesel_targets_payment_id_key'
        AND index_row.indisunique AND index_row.indisvalid AND index_row.indisready AND index_row.indpred IS NULL)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_index index_row JOIN pg_catalog.pg_class index_class ON index_class.oid=index_row.indexrelid
      WHERE index_row.indrelid=pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets')
        AND index_class.relname='petrol_pump_payment_diesel_targets_scope_idx'
        AND NOT index_row.indisunique AND index_row.indisvalid AND index_row.indisready AND index_row.indpred IS NULL)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_index index_row JOIN pg_catalog.pg_class index_class ON index_class.oid=index_row.indexrelid
      WHERE index_row.indrelid=pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets')
        AND index_class.relname='petrol_pump_payment_diesel_targets_entry_idx'
        AND NOT index_row.indisunique AND index_row.indisvalid AND index_row.indisready AND index_row.indpred IS NULL)
    AND pg_catalog.has_column_privilege('authenticated','public.petrol_pump_payment_diesel_targets','payment_id','SELECT')
    AND pg_catalog.has_column_privilege('authenticated','public.petrol_pump_payment_diesel_targets','diesel_entry_id','SELECT')
    AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_diesel_targets','INSERT')
    AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_diesel_targets','UPDATE')
    AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_diesel_targets','DELETE')
    AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_diesel_targets','SELECT')
    AND NOT pg_catalog.has_table_privilege('service_role','public.petrol_pump_payment_diesel_targets','SELECT')
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row
      WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid)')
        AND procedure_row.prosecdef AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
        AND 'search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]))
        AND pg_catalog.has_function_privilege('authenticated',procedure_row.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('anon',procedure_row.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',procedure_row.oid,'EXECUTE'))
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row
      WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)')
        AND procedure_row.prosecdef AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
        AND 'search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]))
        AND pg_catalog.has_function_privilege('authenticated',procedure_row.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('anon',procedure_row.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',procedure_row.oid,'EXECUTE'))
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row
      WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.ut_guard_targeted_diesel_payment_immutable()')
        AND procedure_row.prosecdef AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
        AND 'search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]))
        AND NOT pg_catalog.has_function_privilege('anon',procedure_row.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('authenticated',procedure_row.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',procedure_row.oid,'EXECUTE'))
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_trigger trigger_row
      WHERE trigger_row.tgrelid=pg_catalog.to_regclass('public.petrol_pump_payments')
        AND trigger_row.tgname='petrol_pump_targeted_diesel_payment_immutable'
        AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled<>'D' AND trigger_row.tgtype=27
        AND trigger_row.tgfoid=pg_catalog.to_regprocedure('public.ut_guard_targeted_diesel_payment_immutable()'))
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row
      WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)')
        AND procedure_row.prosecdef AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
        AND 'search_path=pg_catalog'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]))
        AND pg_catalog.strpos(procedure_row.prosrc,'petrol_pump_payment_diesel_targets')>0
        AND pg_catalog.strpos(procedure_row.prosrc,'cashbook_entries')>0),
    'target table, forced Adda-scoped RLS, exact-target RPCs/guard, and FIFO/Cashbook rebuild installed',
    format('table=%s; read_rpc=%s; write_rpc=%s; guard_trigger=%s; rebuild_target=%s',
      pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets') IS NOT NULL,
      pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid)') IS NOT NULL,
      pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)') IS NOT NULL,
      EXISTS(SELECT 1 FROM pg_catalog.pg_trigger trigger_row WHERE trigger_row.tgrelid=pg_catalog.to_regclass('public.petrol_pump_payments')
        AND trigger_row.tgname='petrol_pump_targeted_diesel_payment_immutable' AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled<>'D'),
      EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)')
        AND pg_catalog.strpos(procedure_row.prosrc,'petrol_pump_payment_diesel_targets')>0))
  UNION ALL
  SELECT 14,'target functions are at the original migration precondition',
    EXISTS(SELECT 1 FROM function_meta WHERE oid=required.guard_oid
      AND prosrc LIKE '%v_manual:=OLD.voucher_source=%'
      AND prosrc LIKE '%v_manual:=NEW.voucher_source=%'
      AND prosrc NOT LIKE '%v_manual:=coalesce(OLD.voucher_source=''manual'',false)%')
    AND EXISTS(SELECT 1 FROM function_meta WHERE oid=required.item_writer_oid
      AND prosrc LIKE '%DELETE FROM public.expense_items item%'
      AND prosrc NOT LIKE '%diesel.expense_item_id=item.id%'),
    'both function bodies match the reviewed pre-repair state; if already repaired, do not execute deployment SQL',
    CASE
      WHEN EXISTS(SELECT 1 FROM function_meta WHERE oid=required.guard_oid AND prosrc LIKE '%v_manual:=coalesce(OLD.voucher_source=''manual'',false)%')
       AND EXISTS(SELECT 1 FROM function_meta WHERE oid=required.item_writer_oid AND prosrc LIKE '%diesel.expense_item_id=item.id%')
        THEN 'ALREADY_APPLIED: both repair anchors are installed'
      WHEN EXISTS(SELECT 1 FROM function_meta WHERE oid=required.guard_oid AND prosrc LIKE '%v_manual:=OLD.voucher_source=%')
       AND EXISTS(SELECT 1 FROM function_meta WHERE oid=required.item_writer_oid AND prosrc LIKE '%DELETE FROM public.expense_items item%'
         AND prosrc NOT LIKE '%diesel.expense_item_id=item.id%')
        THEN 'BASELINE_READY: reviewed pre-repair functions are present'
      ELSE 'BLOCKED: partial deployment or unrecognized function drift'
    END
  FROM required
)
SELECT check_no,check_name,CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status,expected,actual
FROM checks ORDER BY check_no;
