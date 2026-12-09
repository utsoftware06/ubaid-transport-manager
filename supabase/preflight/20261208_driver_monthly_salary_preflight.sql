-- Read-only preflight for 202612080001_driver_monthly_salary_payroll.sql.
-- Catalog/source-contract checks only; no business rows or function bodies are returned.
WITH expected_source_columns(table_name,column_name,udt_name) AS (
  VALUES
    ('drivers','id','uuid'),('drivers','adda_id','uuid'),('drivers','opening_balance','numeric'),
    ('driver_earnings','id','uuid'),('driver_earnings','adda_id','uuid'),('driver_earnings','driver_id','uuid'),
    ('driver_earnings','vehicle_id','uuid'),('driver_earnings','driver_vehicle_assignment_id','uuid'),
    ('driver_earnings','salary_date','date'),('driver_earnings','salary_month','date'),('driver_earnings','period_start','date'),
    ('driver_earnings','period_end','date'),('driver_earnings','earning_type','text'),
    ('driver_earnings','basic_salary','numeric'),('driver_earnings','trip_pay','numeric'),
    ('driver_earnings','bonus_allowance','numeric'),('driver_earnings','other_earnings','numeric'),
    ('driver_earnings','deduction_fine','numeric'),('driver_earnings','earned_before_deductions','numeric'),
    ('driver_earnings','gross_expense','numeric'),('driver_earnings','advance_adjusted','numeric'),
    ('driver_earnings','net_payable','numeric'),('driver_earnings','remaining_amount','numeric'),
    ('driver_earnings','paid_amount','numeric'),('driver_earnings','payment_status','text'),
    ('driver_earnings','remarks','text'),('driver_earnings','created_at','timestamptz'),('driver_earnings','updated_at','timestamptz'),
    ('driver_payments','id','int8'),('driver_payments','adda_id','uuid'),('driver_payments','driver_id','uuid'),
    ('driver_payments','payment_date','date'),('driver_payments','amount','numeric'),('driver_payments','advance_used','numeric'),
    ('driver_payments','payment_now','numeric'),('driver_payments','payment_method','text'),('driver_payments','reference_no','text'),
    ('driver_payments','remarks','text'),('driver_payments','updated_at','timestamptz'),
    ('driver_payment_allocations','adda_id','uuid'),('driver_payment_allocations','payment_id','int8'),
    ('driver_payment_allocations','driver_earning_id','uuid'),('driver_payment_allocations','amount','numeric'),
    ('voucher_driver_earnings','voucher_id','int8'),('voucher_driver_earnings','driver_earning_id','uuid'),
    ('voucher_driver_earnings','adda_id','uuid'),
    ('driver_vehicle_assignments','adda_id','uuid'),('driver_vehicle_assignments','driver_id','uuid'),
    ('driver_vehicle_assignments','vehicle_id','uuid'),('driver_vehicle_assignments','start_date','date'),
    ('driver_vehicle_assignments','end_date','date'),
    ('loadings','id','int8'),('loadings','booking_id','uuid'),('loadings','driver_id','uuid'),
    ('loadings','vehicle_id','uuid'),('loadings','loading_date','date'),
    ('bookings','id','uuid'),('bookings','adda_id','uuid'),('vehicles','id','uuid'),('vehicles','adda_id','uuid'),
    ('manual_voucher_details','voucher_id','int8'),('manual_voucher_details','adda_id','uuid'),
    ('manual_voucher_details','driver_id','uuid'),('manual_voucher_details','vehicle_id','uuid'),
    ('manual_voucher_details','voucher_date','date'),('manual_voucher_details','departure_date','date'),
    ('manual_voucher_details','arrival_date','date'),('manual_voucher_details','status','text'),
    ('expenses','id','int8'),('expenses','voucher_source','text'),('expenses','archived_at','timestamptz'),
    ('profiles','id','uuid'),('profiles','adda_id','uuid'),('profiles','role','text'),('profiles','is_active','bool')
), required_helpers(signature) AS (
  VALUES
    ('public.current_user_role()'),('public.current_user_adda_id()'),('public.is_super_admin()'),
    ('public.rebuild_driver_accounting(uuid)'),
    ('public.save_driver_earning(uuid,uuid,date,date,date,date,text,numeric,numeric,numeric,numeric,numeric,numeric,text)'),
    ('public.save_driver_payment(bigint,uuid,date,numeric,numeric,text,text,text)'),
    ('public.sync_voucher_driver_earnings(bigint,uuid[])')
), target_relations(rel_name) AS (
  VALUES ('driver_salary_runs'),('driver_salary_run_vehicles'),('driver_salary_day_audits'),
         ('driver_salary_leave_periods'),('driver_payment_request_keys')
), target_function_names(proname) AS (
  VALUES
    ('ut_protect_driver_monthly_salary'),('ut_protect_driver_salary_records'),('ut_protect_driver_salary_earning_rows'),
    ('ut_driver_monthly_salary_snapshot'),('get_driver_monthly_salary_preview'),('ut_write_driver_salary_allocations'),
    ('generate_driver_monthly_salary'),('update_driver_salary_payable_days'),('save_driver_salary_leave_period'),
    ('review_driver_salary_leave'),('assign_driver_salary_leave_vehicle'),('save_driver_payment_idempotent')
), target_trigger_names(tgname) AS (
  VALUES ('drivers_monthly_salary_admin_guard'),('driver_salary_runs_protect'),('driver_salary_run_vehicles_protect'),
    ('driver_salary_day_audits_protect'),('driver_salary_leave_periods_protect'),
    ('driver_payment_request_keys_protect'),('driver_earnings_monthly_salary_guard')
), target_constraint_names(conname) AS (
  VALUES
    ('drivers_monthly_salary_check'),('driver_salary_runs_pkey'),('driver_salary_runs_month_key'),('driver_salary_runs_id_driver_adda_key'),
    ('driver_salary_runs_driver_adda_fkey'),('driver_salary_runs_period_check'),('driver_salary_runs_adda_fkey'),
    ('driver_salary_runs_created_by_fkey'),('driver_salary_runs_updated_by_fkey'),('driver_salary_runs_formula_check'),
    ('driver_salary_runs_leave_days_check'),('driver_salary_run_vehicles_pkey'),('driver_salary_run_vehicles_run_vehicle_key'),
    ('driver_salary_run_vehicles_run_fkey'),('driver_salary_run_vehicles_vehicle_fkey'),
    ('driver_salary_run_vehicles_positive_weight_check'),('driver_earnings_salary_run_pair_check'),
    ('driver_earnings_monthly_salary_run_type_check'),('driver_earnings_salary_run_fkey'),
    ('driver_salary_day_audits_pkey'),('driver_salary_day_audits_run_fkey'),('driver_salary_day_audits_actor_id_fkey'),
    ('driver_salary_leave_periods_pkey'),('driver_salary_leave_periods_dates_check'),('driver_salary_leave_periods_review_check'),
    ('driver_salary_leave_periods_vehicle_adda_fkey'),('driver_salary_leave_periods_vehicle_audit_check'),
    ('driver_salary_leave_periods_vehicle_assigned_by_fkey'),('driver_salary_leave_periods_driver_adda_fkey'),
    ('driver_salary_leave_periods_adda_fkey'),('driver_salary_leave_periods_created_by_fkey'),
    ('driver_salary_leave_periods_reviewed_by_fkey'),('driver_payment_request_keys_pkey'),
    ('driver_payment_request_keys_driver_adda_fkey')
), target_index_names(index_name) AS (
  VALUES ('driver_salary_runs_pkey'),('driver_salary_runs_adda_month_idx'),('driver_salary_run_vehicles_pkey'),
    ('driver_salary_day_audits_pkey'),('driver_salary_leave_periods_pkey'),('driver_payment_request_keys_pkey'),
    ('driver_salary_day_audits_run_idx'),('driver_salary_leave_periods_driver_dates_idx'),
    ('driver_salary_leave_periods_vehicle_idx'),('driver_earnings_salary_run_vehicle_uidx')
), checks AS (
  SELECT 'SOURCE_COLUMNS_AND_TYPES'::text AS check_name,
    NOT EXISTS(
      SELECT 1 FROM expected_source_columns e LEFT JOIN information_schema.columns c
        ON c.table_schema='public' AND c.table_name=e.table_name AND c.column_name=e.column_name AND c.udt_name=e.udt_name
      WHERE c.column_name IS NULL
    ) AS passed,
    'All existing Driver, payment, FIFO, Voucher, Loading, Manual Voucher, Vehicle, profile and expense source columns exist with expected types.'::text AS detail
  UNION ALL
  SELECT 'REQUIRED_RELATIONS_AND_HELPERS',
    NOT EXISTS(SELECT 1 FROM (VALUES
      ('public.drivers'),('public.driver_earnings'),('public.driver_payments'),('public.driver_payment_allocations'),
      ('public.voucher_driver_earnings'),('public.driver_vehicle_assignments'),('public.loadings'),('public.bookings'),
      ('public.vehicles'),('public.manual_voucher_details'),('public.expenses'),('public.profiles'),('public.addas')
    ) e(relation_name) WHERE pg_catalog.to_regclass(e.relation_name) IS NULL)
    AND NOT EXISTS(SELECT 1 FROM required_helpers e WHERE pg_catalog.to_regprocedure(e.signature) IS NULL),
    'Required existing relations and protected helper signatures are available.'
  UNION ALL
  SELECT 'SUPABASE_ROLES',
    (SELECT pg_catalog.count(*)=3 FROM pg_catalog.pg_roles WHERE rolname IN ('anon','authenticated','service_role')),
    'anon, authenticated and service_role must exist; payroll RPCs are intended for authenticated user sessions only, with no direct service_role call contract.'
  UNION ALL
  SELECT 'TENANT_COMPOSITE_KEYS',
    EXISTS(SELECT 1 FROM pg_catalog.pg_index i WHERE i.indrelid=pg_catalog.to_regclass('public.drivers')
      AND i.indisunique AND i.indisvalid AND i.indisready
      AND (SELECT pg_catalog.array_agg(a.attname ORDER BY k.ordinality)
        FROM pg_catalog.unnest(i.indkey::smallint[]) WITH ORDINALITY AS k(attnum,ordinality)
        JOIN pg_catalog.pg_attribute a ON a.attrelid=i.indrelid AND a.attnum=k.attnum
        WHERE k.ordinality<=i.indnkeyatts)=ARRAY['id','adda_id']::name[])
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_index i WHERE i.indrelid=pg_catalog.to_regclass('public.vehicles')
      AND i.indisunique AND i.indisvalid AND i.indisready
      AND (SELECT pg_catalog.array_agg(a.attname ORDER BY k.ordinality)
        FROM pg_catalog.unnest(i.indkey::smallint[]) WITH ORDINALITY AS k(attnum,ordinality)
        JOIN pg_catalog.pg_attribute a ON a.attrelid=i.indrelid AND a.attnum=k.attnum
        WHERE k.ordinality<=i.indnkeyatts)=ARRAY['id','adda_id']::name[]),
    'Driver and Vehicle composite tenant keys are required for the migration foreign keys.'
  UNION ALL
  SELECT 'EXISTING_ACCOUNTING_GUARDS',
    EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t WHERE t.tgrelid=pg_catalog.to_regclass('public.driver_earnings')
      AND t.tgname='driver_earnings_protect' AND NOT t.tgisinternal AND t.tgenabled<>'D')
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t WHERE t.tgrelid=pg_catalog.to_regclass('public.driver_payments')
      AND t.tgname='driver_payments_protect' AND NOT t.tgisinternal AND t.tgenabled<>'D')
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t WHERE t.tgrelid=pg_catalog.to_regclass('public.cashbook_entries')
      AND t.tgname='cashbook_entries_protect_driver_payment' AND NOT t.tgisinternal AND t.tgenabled<>'D'),
    'Existing earning/payment and Cashbook protection triggers are enabled.'
  UNION ALL
  SELECT 'NO_PARTIAL_COLUMNS_OR_TARGET_RELATIONS',
    NOT EXISTS(SELECT 1 FROM pg_catalog.pg_attribute a WHERE a.attrelid=pg_catalog.to_regclass('public.drivers')
      AND a.attname='monthly_salary' AND a.attnum>0 AND NOT a.attisdropped)
    AND NOT EXISTS(SELECT 1 FROM pg_catalog.pg_attribute a WHERE a.attrelid=pg_catalog.to_regclass('public.driver_earnings')
      AND a.attname IN ('salary_run_id','salary_allocation_weight') AND a.attnum>0 AND NOT a.attisdropped)
    AND NOT EXISTS(SELECT 1 FROM target_relations e WHERE pg_catalog.to_regclass('public.'||e.rel_name) IS NOT NULL),
    'New Driver salary columns and payroll relations must all be absent; any partial deployment fails closed.'
  UNION ALL
  SELECT 'NO_TARGET_FUNCTION_NAME_CONFLICTS',
    NOT EXISTS(SELECT 1 FROM target_function_names e JOIN pg_catalog.pg_proc p
      ON p.pronamespace='public'::pg_catalog.regnamespace AND p.proname=e.proname),
    'No target payroll function name or overload may already exist in public.'
  UNION ALL
  SELECT 'NO_TARGET_TRIGGER_NAME_CONFLICTS',
    NOT EXISTS(SELECT 1 FROM target_trigger_names e JOIN pg_catalog.pg_trigger t ON t.tgname=e.tgname
      JOIN pg_catalog.pg_class r ON r.oid=t.tgrelid WHERE r.relnamespace='public'::pg_catalog.regnamespace),
    'No target trigger name may already exist on any public relation.'
  UNION ALL
  SELECT 'NO_TARGET_CONSTRAINT_NAME_CONFLICTS',
    NOT EXISTS(SELECT 1 FROM target_constraint_names e JOIN pg_catalog.pg_constraint c ON c.conname=e.conname
      JOIN pg_catalog.pg_class r ON r.oid=c.conrelid WHERE r.relnamespace='public'::pg_catalog.regnamespace),
    'No target constraint name may already exist on any public relation.'
  UNION ALL
  SELECT 'NO_TARGET_INDEX_NAME_CONFLICTS',
    NOT EXISTS(SELECT 1 FROM target_index_names e JOIN pg_catalog.pg_class c
      ON c.relnamespace='public'::pg_catalog.regnamespace AND c.relname=e.index_name),
    'No target index/relation name may already exist in public.'
)
SELECT check_name,CASE WHEN COALESCE(passed,false) THEN 'PASS' ELSE 'FAIL' END AS status,detail
FROM checks ORDER BY check_name;
