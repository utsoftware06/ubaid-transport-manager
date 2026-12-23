-- READ ONLY: preflight for 202612090002_petrol_pump_tenant_ownership.sql.
-- Run before the migration. Unresolved pump records are reported, not assigned.
WITH
required_columns(table_name,column_name,expected_type) AS (
  VALUES
    ('petrol_pumps','id','uuid'::pg_catalog.regtype),
    ('petrol_pumps','pump_name',NULL::pg_catalog.regtype),
    ('petrol_pumps','owner_name',NULL::pg_catalog.regtype),
    ('petrol_pumps','phone',NULL::pg_catalog.regtype),
    ('petrol_pumps','address',NULL::pg_catalog.regtype),
    ('petrol_pumps','opening_balance',NULL::pg_catalog.regtype),
    ('petrol_pumps','created_at',NULL::pg_catalog.regtype),
    ('addas','id','uuid'::pg_catalog.regtype),
    ('profiles','id','uuid'::pg_catalog.regtype),
    ('profiles','role','text'::pg_catalog.regtype),
    ('profiles','adda_id','uuid'::pg_catalog.regtype),
    ('profiles','is_active','boolean'::pg_catalog.regtype),
    ('diesel_entries','id','bigint'::pg_catalog.regtype),
    ('diesel_entries','petrol_pump_id','uuid'::pg_catalog.regtype),
    ('diesel_entries','loading_id','bigint'::pg_catalog.regtype),
    ('diesel_entries','manual_voucher_id','uuid'::pg_catalog.regtype),
    ('diesel_entries','expense_id','bigint'::pg_catalog.regtype),
    ('diesel_entries','vehicle_id','uuid'::pg_catalog.regtype),
    ('diesel_entries','legacy_adda_id','uuid'::pg_catalog.regtype),
    ('loadings','id','bigint'::pg_catalog.regtype),
    ('loadings','booking_id','uuid'::pg_catalog.regtype),
    ('loadings','vehicle_id','uuid'::pg_catalog.regtype),
    ('bookings','id','uuid'::pg_catalog.regtype),
    ('bookings','adda_id','uuid'::pg_catalog.regtype),
    ('vehicles','id','uuid'::pg_catalog.regtype),
    ('vehicles','adda_id','uuid'::pg_catalog.regtype),
    ('manual_voucher_details','id','uuid'::pg_catalog.regtype),
    ('manual_voucher_details','voucher_id','bigint'::pg_catalog.regtype),
    ('manual_voucher_details','vehicle_id','uuid'::pg_catalog.regtype),
    ('manual_voucher_details','adda_id','uuid'::pg_catalog.regtype),
    ('voucher_loadings','voucher_id','bigint'::pg_catalog.regtype),
    ('voucher_loadings','loading_id','bigint'::pg_catalog.regtype),
    ('cashbook_entries','loading_id','bigint'::pg_catalog.regtype),
    ('cashbook_entries','vehicle_id','uuid'::pg_catalog.regtype),
    ('cashbook_entries','adda_id','uuid'::pg_catalog.regtype),
    ('cashbook_entries','reference_type','text'::pg_catalog.regtype),
    ('cashbook_entries','reference_id','text'::pg_catalog.regtype)
),
column_state AS (
  SELECT required.table_name,required.column_name,required.expected_type,
         relation_row.oid AS relation_oid,column_row.attnum,column_row.atttypid
  FROM required_columns required
  LEFT JOIN pg_catalog.pg_class relation_row
    ON relation_row.relnamespace='public'::pg_catalog.regnamespace
   AND relation_row.relname=required.table_name
  LEFT JOIN pg_catalog.pg_attribute column_row
    ON column_row.attrelid=relation_row.oid
   AND column_row.attname=required.column_name
   AND column_row.attnum>0 AND NOT column_row.attisdropped
),
checks AS (
  SELECT 'schema'::text AS report_section,'required_relations'::text AS object_name,
         CASE WHEN bool_and(pg_catalog.to_regclass('public.'||relation_name) IS NOT NULL)
           THEN 'PASS' ELSE 'FAIL' END AS status,
         'petrol_pumps, addas, profiles, diesel_entries, loadings, bookings, vehicles, manual_voucher_details, voucher_loadings and cashbook_entries'::text AS details
  FROM (VALUES
    ('petrol_pumps'),('addas'),('profiles'),('diesel_entries'),('loadings'),
    ('bookings'),('vehicles'),('manual_voucher_details'),('voucher_loadings'),('cashbook_entries')
  ) required(relation_name)
  UNION ALL
  SELECT 'schema','required_columns_and_types',
         CASE WHEN bool_and(relation_oid IS NOT NULL AND attnum IS NOT NULL
               AND (expected_type IS NULL OR atttypid=expected_type)) THEN 'PASS' ELSE 'FAIL' END,
         pg_catalog.count(*) FILTER (WHERE relation_oid IS NULL OR attnum IS NULL
               OR (expected_type IS NOT NULL AND atttypid IS DISTINCT FROM expected_type))::text
           || ' missing or incompatible columns across the exact source relationships'::text
  FROM column_state
  UNION ALL
  SELECT 'baseline','shared_pump_policy',
         CASE WHEN count(*)=1 AND bool_and(
           policyname='petrol_pumps_authenticated_shared_master_all'
           AND cmd='ALL' AND permissive='PERMISSIVE'
           AND roles=ARRAY['authenticated']::name[]
           AND pg_catalog.regexp_replace(pg_catalog.lower(COALESCE(qual,'')),'[[:space:]()]','','g')='true'
           AND pg_catalog.regexp_replace(pg_catalog.lower(COALESCE(with_check,'')),'[[:space:]()]','','g')='true'
         ) THEN 'PASS' ELSE 'FAIL' END,
         'Expected single Phase 4 authenticated shared policy; migration replaces it with four tenant policies.'
  FROM pg_catalog.pg_policies
  WHERE schemaname='public' AND tablename='petrol_pumps'
  UNION ALL
  SELECT 'baseline','pump_rls_state',
         CASE WHEN relation_row.relrowsecurity AND NOT relation_row.relforcerowsecurity THEN 'PASS' ELSE 'FAIL' END,
         'Phase 4 RLS must already be enabled and not forced.'
  FROM pg_catalog.pg_class relation_row
  WHERE relation_row.oid=pg_catalog.to_regclass('public.petrol_pumps')
  UNION ALL
  SELECT 'baseline','diesel_rls_state',
         CASE WHEN relation_row.relrowsecurity THEN 'PASS' ELSE 'FAIL' END,
         'Diesel source RLS must be enabled before adding the restrictive pump visibility policy.'
  FROM pg_catalog.pg_class relation_row
  WHERE relation_row.oid=pg_catalog.to_regclass('public.diesel_entries')
  UNION ALL
  SELECT 'baseline','payment_security_contracts',
         CASE WHEN pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)') IS NOT NULL
               AND pg_catalog.to_regprocedure('public.ut_can_access_petrol_pump_payment_allocation(bigint,bigint)') IS NOT NULL
               AND pg_catalog.to_regprocedure('public.ut_phase6b_can_read_petrol_pump_payment(uuid)') IS NOT NULL
               AND (SELECT count(*) FROM pg_catalog.pg_policy WHERE polrelid='public.petrol_pump_payments'::regclass)=1
               AND EXISTS (SELECT 1 FROM pg_catalog.pg_policy WHERE polrelid='public.petrol_pump_payments'::regclass AND polname='petrol_pump_payments_tenant_select' AND polcmd='r' AND polpermissive AND polroles=ARRAY[(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='authenticated')]::oid[] AND pg_catalog.pg_get_expr(polqual,polrelid) ILIKE '%ut_phase6b_can_read_petrol_pump_payment%')
               AND (SELECT count(*) FROM pg_catalog.pg_policy WHERE polrelid='public.petrol_pump_payment_allocations'::regclass)=1
               AND EXISTS (SELECT 1 FROM pg_catalog.pg_policy WHERE polrelid='public.petrol_pump_payment_allocations'::regclass AND polname='petrol_pump_payment_allocations_tenant_access_all' AND polcmd='*' AND polpermissive AND polroles=ARRAY[(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='authenticated')]::oid[] AND pg_catalog.pg_get_expr(polqual,polrelid) ILIKE '%ut_can_access_petrol_pump_payment_allocation%' AND pg_catalog.pg_get_expr(polwithcheck,polrelid) ILIKE '%ut_can_access_petrol_pump_payment_allocation%')
               AND (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid='public.petrol_pump_payments'::regclass)
               AND (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid='public.petrol_pump_payment_allocations'::regclass)
               AND pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payments','SELECT')
               AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payments','INSERT')
               AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payments','UPDATE')
               AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payments','DELETE')
               AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_allocations','SELECT')
               AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_allocations','INSERT')
               AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_allocations','UPDATE')
               AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_allocations','DELETE')
               AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payments','SELECT')
               AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payments','INSERT')
               AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payments','UPDATE')
               AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payments','DELETE')
               AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_allocations','SELECT')
               AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_allocations','INSERT')
               AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_allocations','UPDATE')
               AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_allocations','DELETE')
           THEN 'PASS' ELSE 'FAIL' END,
         'Existing payment and allocation tenant helpers/policies must match the deployed protected accounting contract.'
  UNION ALL
  SELECT 'collision','new_objects',
         CASE WHEN NOT EXISTS (
           SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='petrol_pumps' AND column_name='adda_id'
         ) AND NOT EXISTS (
           SELECT 1 FROM pg_catalog.pg_constraint WHERE conrelid='public.petrol_pumps'::regclass AND conname='petrol_pumps_adda_id_fkey'
         ) AND NOT EXISTS (
           SELECT 1 FROM pg_catalog.pg_class WHERE relnamespace='public'::regnamespace AND relname='petrol_pumps_adda_pump_name_idx'
         ) AND NOT EXISTS (
           SELECT 1 FROM pg_catalog.pg_proc routine JOIN pg_catalog.pg_namespace ns ON ns.oid=routine.pronamespace
           WHERE ns.nspname='public' AND routine.proname IN ('ut_can_access_petrol_pump','ut_can_manage_petrol_pump_adda','ut_guard_petrol_pump_ownership','ut_guard_diesel_petrol_pump_owner')
         ) AND NOT EXISTS (
           SELECT 1 FROM pg_catalog.pg_trigger WHERE NOT tgisinternal AND (tgname='petrol_pumps_ownership_guard' OR tgname IN ('diesel_entries_petrol_pump_owner_insert','diesel_entries_petrol_pump_owner_update'))
         ) AND NOT EXISTS (
           SELECT 1 FROM pg_catalog.pg_policy WHERE polname='diesel_entries_petrol_pump_owner_select'
         ) THEN 'PASS' ELSE 'FAIL' END,
         'No target column, constraint, index, helper name, trigger name or policy name collision.'
  UNION ALL
  SELECT 'baseline','required_database_roles',
         CASE WHEN pg_catalog.to_regprocedure('auth.uid()') IS NOT NULL
               AND pg_catalog.to_regprocedure('auth.role()') IS NOT NULL
               AND EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated')
               AND EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='anon')
               AND EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='service_role')
           THEN 'PASS' ELSE 'FAIL' END,
         'authenticated, anon and service_role are required.'
)
SELECT report_section,object_name,status,details
FROM checks
ORDER BY report_section,object_name;

-- Ownership preview only; rows with no provable source remain unresolved and
-- are intentionally not assigned by the migration.
SELECT pump.id AS petrol_pump_id,
       pump.pump_name,
       count(diesel.id)::bigint AS linked_diesel_rows,
       public.ut_diesel_pump_source_adda(pump.id) AS provable_adda_id,
       CASE WHEN public.ut_diesel_pump_source_adda(pump.id) IS NULL
         THEN 'MANUAL_OWNERSHIP_REVIEW_REQUIRED'
         ELSE 'SAFE_RELATIONSHIP_BACKFILL_CANDIDATE' END AS ownership_result
FROM public.petrol_pumps pump
LEFT JOIN public.diesel_entries diesel ON diesel.petrol_pump_id=pump.id
GROUP BY pump.id,pump.pump_name
ORDER BY pump.pump_name,pump.id;
