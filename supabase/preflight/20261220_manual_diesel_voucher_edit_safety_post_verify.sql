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
  SELECT 7,'guard ACL is preserved',
    coalesce((SELECT acl_entries=4 AND distinct_grantees=4 AND exact_grantees FROM acl_summary WHERE oid=required.guard_oid),false),
    'EXECUTE for postgres, anon, authenticated, service_role only; no grant option',
    coalesce((SELECT acl_entries||' entries; '||distinct_grantees||' grantees' FROM acl_summary WHERE oid=required.guard_oid),'missing ACL')
  FROM required
  UNION ALL
  SELECT 8,'item-writer ACL is preserved',
    coalesce((SELECT acl_entries=4 AND distinct_grantees=4 AND exact_grantees FROM acl_summary WHERE oid=required.item_writer_oid),false),
    'EXECUTE for postgres, anon, authenticated, service_role only; no grant option',
    coalesce((SELECT acl_entries||' entries; '||distinct_grantees||' grantees' FROM acl_summary WHERE oid=required.item_writer_oid),'missing ACL')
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
)
SELECT check_no,check_name,CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status,expected,actual
FROM checks ORDER BY check_no;
