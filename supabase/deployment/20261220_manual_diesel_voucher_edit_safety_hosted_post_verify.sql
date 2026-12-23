-- Read-only postcondition checks for 202612200001_manual_diesel_voucher_edit_safety.sql.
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
fk_summary AS (
  SELECT
    pg_catalog.count(*) FILTER(WHERE constraint_row.conrelid='public.diesel_entries'::pg_catalog.regclass AND constraint_row.conname='diesel_entries_expense_item_fkey'
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)='FOREIGN KEY (expense_item_id) REFERENCES expense_items(id) ON DELETE CASCADE') AS diesel_item_cascade,
    pg_catalog.count(*) FILTER(WHERE constraint_row.conrelid='public.manual_voucher_diesel_initial_payments'::pg_catalog.regclass AND constraint_row.conname='manual_voucher_diesel_initial_payments_diesel_entry_id_fkey'
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)='FOREIGN KEY (diesel_entry_id) REFERENCES diesel_entries(id) ON DELETE RESTRICT') AS initial_payment_restrict,
    pg_catalog.count(*) FILTER(WHERE constraint_row.conrelid='public.petrol_pump_payment_allocations'::pg_catalog.regclass AND constraint_row.conname='petrol_pump_payment_allocations_diesel_entry_id_fkey'
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)='FOREIGN KEY (diesel_entry_id) REFERENCES diesel_entries(id) ON DELETE RESTRICT') AS allocation_restrict,
    pg_catalog.count(*) FILTER(WHERE constraint_row.conrelid='public.petrol_pump_payment_diesel_targets'::pg_catalog.regclass AND constraint_row.conname='petrol_pump_payment_diesel_targets_diesel_entry_id_fkey'
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)='FOREIGN KEY (diesel_entry_id) REFERENCES diesel_entries(id) ON DELETE RESTRICT') AS target_restrict
  FROM pg_catalog.pg_constraint constraint_row WHERE constraint_row.contype='f'
),
checks AS (
  SELECT 1 AS check_no,'exact function signatures exist' AS check_name,
    required.guard_oid IS NOT NULL AND required.item_writer_oid IS NOT NULL AS passed,
    'trigger guard and protected Manual expense writer signatures present' AS expected,
    format('guard=%s; item_writer=%s',required.guard_oid IS NOT NULL,required.item_writer_oid IS NOT NULL) AS actual
  FROM required
  UNION ALL
  SELECT 2,'normal NULL-source DELETE returns to existing lifecycle guards',
    EXISTS(SELECT 1 FROM function_meta WHERE oid=required.guard_oid
      AND prosrc LIKE '%v_manual:=coalesce(OLD.voucher_source=''manual'',false)%'
      AND prosrc LIKE '%IF v_manual IS DISTINCT FROM true THEN RETURN OLD; END IF;%'),
    'NULL source is not classified as Manual; other DELETE protections remain active',
    coalesce((SELECT 'null-safe delete branch='|| (prosrc LIKE '%IF v_manual IS DISTINCT FROM true THEN RETURN OLD; END IF;%')::text FROM function_meta WHERE oid=required.guard_oid),'missing')
  FROM required
  UNION ALL
  SELECT 3,'normal NULL-source UPDATE returns while Manual source stays immutable',
    EXISTS(SELECT 1 FROM function_meta WHERE oid=required.guard_oid
      AND prosrc LIKE '%v_manual:=coalesce(NEW.voucher_source=''manual'',false)%'
      AND prosrc LIKE '%OLD.voucher_source=''manual'',false%'
      AND prosrc LIKE '%IF v_manual IS DISTINCT FROM true THEN RETURN NEW; END IF;%'
      AND prosrc LIKE '%MANUAL_VOUCHER_SOURCE_IS_IMMUTABLE%'
      AND prosrc LIKE '%MANUAL_VOUCHER_DRAFT_RPC_REQUIRED%'),
    'NULL-safe Manual classification; Manual source and draft RPC guards retained',
    coalesce((SELECT 'null-safe update branch='|| (prosrc LIKE '%IF v_manual IS DISTINCT FROM true THEN RETURN NEW; END IF;%')::text FROM function_meta WHERE oid=required.guard_oid),'missing')
  FROM required
  UNION ALL
  SELECT 4,'Manual expense-item replacement retains every Diesel-linked Fuel item',
    EXISTS(SELECT 1 FROM function_meta WHERE oid=required.item_writer_oid
      AND prosrc LIKE '%DELETE FROM public.expense_items item%'
      AND prosrc LIKE '%item.expense_class=''regular_trip''%'
      AND prosrc LIKE '%NOT EXISTS(%'
      AND prosrc LIKE '%FROM public.diesel_entries diesel%'
      AND prosrc LIKE '%diesel.expense_item_id=item.id%'),
    'only unlinked regular-trip items are replaceable; Diesel-referenced items survive',
    coalesce((SELECT 'Diesel-aware exclusion='|| (prosrc LIKE '%diesel.expense_item_id=item.id%')::text FROM function_meta WHERE oid=required.item_writer_oid),'missing')
  FROM required
  UNION ALL
  SELECT 5,'Manual tenant, role, finalization, and source assertions remain',
    EXISTS(SELECT 1 FROM function_meta WHERE oid=required.item_writer_oid
      AND prosrc LIKE '%profile.is_active=true%'
      AND prosrc LIKE '%MANUAL_VOUCHER_ADDA_MISMATCH%'
      AND prosrc LIKE '%MANUAL_VOUCHER_VEHICLE_OR_DRIVER_CONTEXT_INVALID%'
      AND prosrc LIKE '%FINALIZED_MANUAL_VOUCHER_IS_IMMUTABLE%'
      AND prosrc LIKE '%ut_manual_voucher_source_items_assert%'),
    'existing authorization, tenant, vehicle/driver, finalization, and assertion checks retained',
    coalesce((SELECT 'definer='||prosecdef::text||'; checks present='||((prosrc LIKE '%MANUAL_VOUCHER_ADDA_MISMATCH%') AND (prosrc LIKE '%FINALIZED_MANUAL_VOUCHER_IS_IMMUTABLE%'))::text FROM function_meta WHERE oid=required.item_writer_oid),'missing')
  FROM required
  UNION ALL
  SELECT 6,'function security metadata is unchanged',
    (SELECT pg_catalog.count(*)=2 AND pg_catalog.bool_and(owner_name='postgres' AND prosecdef AND provolatile='v' AND proconfig=ARRAY['search_path=""']::text[]) FROM function_meta),
    'both SECURITY DEFINER, owner postgres, VOLATILE, fixed empty search_path',
    coalesce((SELECT pg_catalog.string_agg(owner_name||'; definer='||prosecdef::text||'; volatile='||provolatile::text||'; path='||proconfig::text,' | ' ORDER BY oid::regprocedure::text) FROM function_meta),'missing')
  FROM required
  UNION ALL
  SELECT 7,'guard direct ACL is preserved',
    coalesce((SELECT acl_entries=2 AND grantee_names=ARRAY['postgres','service_role']::text[] AND execute_without_grant_option
      AND NOT pg_catalog.has_function_privilege('anon',required.guard_oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('authenticated',required.guard_oid,'EXECUTE') FROM acl_summary WHERE oid=required.guard_oid),false),
    'direct EXECUTE for postgres and service_role only; no PUBLIC, anon, authenticated, or grant option',
    coalesce((SELECT acl_entries||' entries; direct grantees='||grantee_names::text||'; execute/no-grant-option='||execute_without_grant_option::text FROM acl_summary WHERE oid=required.guard_oid),'missing ACL')
  FROM required
  UNION ALL
  SELECT 8,'item-writer direct ACL is preserved',
    coalesce((SELECT acl_entries=3 AND grantee_names=ARRAY['authenticated','postgres','service_role']::text[] AND execute_without_grant_option
      AND pg_catalog.has_function_privilege('authenticated',required.item_writer_oid,'EXECUTE')
      AND pg_catalog.has_function_privilege('service_role',required.item_writer_oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',required.item_writer_oid,'EXECUTE') FROM acl_summary WHERE oid=required.item_writer_oid),false),
    'direct EXECUTE for authenticated, postgres, and service_role only; no PUBLIC, anon, or grant option',
    coalesce((SELECT acl_entries||' entries; direct grantees='||grantee_names::text||'; execute/no-grant-option='||execute_without_grant_option::text FROM acl_summary WHERE oid=required.item_writer_oid),'missing ACL')
  FROM required
  UNION ALL
  SELECT 9,'guard triggers remain enabled with original events',
    trigger_summary.found_triggers=4 AND coalesce(trigger_summary.enabled_event_contract,false),
    'four enabled guard triggers with original BEFORE ROW event masks',
    format('found=%s; contract=%s',trigger_summary.found_triggers,coalesce(trigger_summary.enabled_event_contract,false))
  FROM trigger_summary
  UNION ALL
  SELECT 10,'Diesel and payment-history foreign keys are unchanged',
    fk_summary.diesel_item_cascade=1 AND fk_summary.initial_payment_restrict=1 AND fk_summary.allocation_restrict=1 AND fk_summary.target_restrict=1,
    'Diesel-item cascade preserved; initial, allocation, and exact-target history remain RESTRICT',
    format('cascade=%s; initial=%s; allocation=%s; target=%s',fk_summary.diesel_item_cascade,fk_summary.initial_payment_restrict,fk_summary.allocation_restrict,fk_summary.target_restrict)
  FROM fk_summary
  UNION ALL
  SELECT 11,'RLS remains enabled',
    coalesce((SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid='public.expense_items'::pg_catalog.regclass),false)
      AND coalesce((SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid='public.diesel_entries'::pg_catalog.regclass),false),
    'RLS remains enabled on expense_items and diesel_entries',
    format('expense_items=%s; diesel_entries=%s',coalesce((SELECT relrowsecurity::text FROM pg_catalog.pg_class WHERE oid='public.expense_items'::pg_catalog.regclass),'missing'),coalesce((SELECT relrowsecurity::text FROM pg_catalog.pg_class WHERE oid='public.diesel_entries'::pg_catalog.regclass),'missing'))
  UNION ALL
  SELECT 12,'Manual atomic writer dependencies remain installed',
    pg_catalog.to_regprocedure('public.save_manual_voucher_draft_with_diesel(uuid,uuid,bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date,jsonb)') IS NOT NULL
      AND pg_catalog.to_regprocedure('public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)') IS NOT NULL,
    'atomic Manual Diesel writer and source-integrity assertion present',
    format('atomic_rpc=%s; source_assert=%s',pg_catalog.to_regprocedure('public.save_manual_voucher_draft_with_diesel(uuid,uuid,bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date,jsonb)') IS NOT NULL,pg_catalog.to_regprocedure('public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)') IS NOT NULL)
  UNION ALL
  SELECT 13,'hosted legacy-paid migration postconditions remain installed',
    EXISTS(SELECT 1 FROM pg_catalog.pg_attribute attribute_row
      WHERE attribute_row.attrelid=pg_catalog.to_regclass('public.diesel_entries')
        AND attribute_row.attname='legacy_paid_amount' AND attribute_row.atttypid='numeric'::pg_catalog.regtype
        AND attribute_row.attnotnull AND attribute_row.attnum>0 AND NOT attribute_row.attisdropped)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_constraint constraint_row
      WHERE constraint_row.conrelid=pg_catalog.to_regclass('public.diesel_entries')
        AND constraint_row.conname='diesel_entries_legacy_paid_source_check'
        AND constraint_row.contype='c' AND constraint_row.convalidated)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row
      WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.ut_capture_loading_diesel_legacy_paid()')
        AND procedure_row.prosecdef AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
        AND procedure_row.proconfig=ARRAY['search_path=""']::text[]
        AND NOT pg_catalog.has_function_privilege('anon',procedure_row.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('authenticated',procedure_row.oid,'EXECUTE'))
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_trigger trigger_row
      WHERE trigger_row.tgrelid=pg_catalog.to_regclass('public.diesel_entries')
        AND trigger_row.tgname='diesel_entries_capture_loading_legacy_paid'
        AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled IN('O','A') AND trigger_row.tgtype=7
        AND trigger_row.tgfoid=pg_catalog.to_regprocedure('public.ut_capture_loading_diesel_legacy_paid()'))
    AND pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_statement(uuid,uuid)') IS NOT NULL,
    'legacy amount column/constraint, protected Loading capture trigger, and statement RPC remain present',
    format('column=%s; constraint=%s; capture_trigger=%s; statement_rpc=%s',
      EXISTS(SELECT 1 FROM pg_catalog.pg_attribute attribute_row WHERE attribute_row.attrelid=pg_catalog.to_regclass('public.diesel_entries')
        AND attribute_row.attname='legacy_paid_amount' AND attribute_row.atttypid='numeric'::pg_catalog.regtype
        AND attribute_row.attnotnull AND attribute_row.attnum>0 AND NOT attribute_row.attisdropped),
      EXISTS(SELECT 1 FROM pg_catalog.pg_constraint constraint_row WHERE constraint_row.conrelid=pg_catalog.to_regclass('public.diesel_entries')
        AND constraint_row.conname='diesel_entries_legacy_paid_source_check' AND constraint_row.convalidated),
      EXISTS(SELECT 1 FROM pg_catalog.pg_trigger trigger_row WHERE trigger_row.tgrelid=pg_catalog.to_regclass('public.diesel_entries')
        AND trigger_row.tgname='diesel_entries_capture_loading_legacy_paid' AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled IN('O','A')),
      pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_statement(uuid,uuid)') IS NOT NULL)
  UNION ALL
  SELECT 14,'hosted installment migration RLS, indexes, RPC security, and accounting paths remain installed',
    EXISTS(SELECT 1 FROM pg_catalog.pg_class class_row
      WHERE class_row.oid=pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets')
        AND class_row.relrowsecurity AND class_row.relforcerowsecurity
        AND pg_catalog.pg_get_userbyid(class_row.relowner)='postgres')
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
        AND index_row.indisunique AND index_row.indisvalid AND index_row.indisready)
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
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row
      WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)')
        AND procedure_row.prosecdef AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
        AND 'search_path=pg_catalog'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]))
        AND pg_catalog.strpos(procedure_row.prosrc,'petrol_pump_payment_diesel_targets')>0
        AND pg_catalog.strpos(procedure_row.prosrc,'cashbook_entries')>0),
    'forced Adda RLS, unique payment target, protected RPCs, and FIFO/Cashbook rebuild remain intact',
    format('target_table=%s; select_policy=%s; unique_payment_index=%s; read_rpc=%s; write_rpc=%s; rebuild=%s',
      pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets') IS NOT NULL,
      EXISTS(SELECT 1 FROM pg_catalog.pg_policy policy_row WHERE policy_row.polrelid=pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets')
        AND policy_row.polname='petrol_pump_payment_diesel_targets_select_own_adda' AND policy_row.polcmd='r'),
      EXISTS(SELECT 1 FROM pg_catalog.pg_index index_row JOIN pg_catalog.pg_class index_class ON index_class.oid=index_row.indexrelid
        WHERE index_row.indrelid=pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets')
          AND index_class.relname='petrol_pump_payment_diesel_targets_payment_id_key' AND index_row.indisunique AND index_row.indisvalid AND index_row.indisready),
      pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid)') IS NOT NULL,
      pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)') IS NOT NULL,
      EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)')
        AND pg_catalog.strpos(procedure_row.prosrc,'petrol_pump_payment_diesel_targets')>0))
)
SELECT check_no,check_name,CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status,expected,actual
FROM checks ORDER BY check_no;
