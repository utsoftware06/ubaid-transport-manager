-- Read-only catalog/source-contract verifier for 202612080001_driver_monthly_salary_payroll.sql.
-- This is not a runtime authorization or financial-integration test.
WITH expected_tables(table_name) AS (
  VALUES ('driver_salary_runs'),('driver_salary_run_vehicles'),('driver_salary_day_audits'),
         ('driver_salary_leave_periods'),('driver_payment_request_keys')
), expected_columns(table_name,column_name,udt_name) AS (
  VALUES
    ('drivers','monthly_salary','numeric'),
    ('driver_earnings','salary_run_id','uuid'),('driver_earnings','salary_allocation_weight','numeric'),
    ('driver_salary_runs','id','uuid'),('driver_salary_runs','adda_id','uuid'),('driver_salary_runs','driver_id','uuid'),
    ('driver_salary_runs','salary_month','date'),('driver_salary_runs','period_start','date'),('driver_salary_runs','period_end','date'),
    ('driver_salary_runs','monthly_salary_rate','numeric'),
    ('driver_salary_runs','duty_days','int4'),('driver_salary_runs','paid_leave_days','int4'),
    ('driver_salary_runs','paid_personal_leave_days','int4'),('driver_salary_runs','paid_adda_leave_days','int4'),
    ('driver_salary_runs','unpaid_leave_days','int4'),
    ('driver_salary_runs','auto_payable_days','int4'),('driver_salary_runs','payable_days','int4'),
    ('driver_salary_runs','basic_salary','numeric'),('driver_salary_runs','trip_pay','numeric'),
    ('driver_salary_runs','bonus_allowance','numeric'),('driver_salary_runs','other_earnings','numeric'),
    ('driver_salary_runs','deduction_fine','numeric'),('driver_salary_runs','advance_adjusted','numeric'),
    ('driver_salary_runs','gross_expense','numeric'),('driver_salary_runs','net_payable','numeric'),
    ('driver_salary_runs','request_hash','text'),('driver_salary_runs','remarks','text'),('driver_salary_runs','created_by','uuid'),
    ('driver_salary_runs','created_at','timestamptz'),('driver_salary_runs','updated_by','uuid'),('driver_salary_runs','updated_at','timestamptz'),
    ('driver_salary_run_vehicles','id','uuid'),('driver_salary_run_vehicles','driver_id','uuid'),('driver_salary_run_vehicles','salary_run_id','uuid'),('driver_salary_run_vehicles','vehicle_id','uuid'),
    ('driver_salary_run_vehicles','duty_day_weight','numeric'),('driver_salary_run_vehicles','paid_leave_day_weight','numeric'),('driver_salary_run_vehicles','adda_id','uuid'),
    ('driver_salary_day_audits','id','uuid'),('driver_salary_day_audits','adda_id','uuid'),('driver_salary_day_audits','driver_id','uuid'),
    ('driver_salary_day_audits','salary_run_id','uuid'),('driver_salary_day_audits','previous_days','int4'),
    ('driver_salary_day_audits','updated_days','int4'),('driver_salary_day_audits','reason','text'),
    ('driver_salary_day_audits','actor_id','uuid'),('driver_salary_day_audits','created_at','timestamptz'),
    ('driver_salary_leave_periods','id','uuid'),('driver_salary_leave_periods','adda_id','uuid'),('driver_salary_leave_periods','driver_id','uuid'),
    ('driver_salary_leave_periods','vehicle_id','uuid'),('driver_salary_leave_periods','vehicle_assigned_by','uuid'),
    ('driver_salary_leave_periods','vehicle_assigned_at','timestamptz'),
    ('driver_salary_leave_periods','leave_type','text'),('driver_salary_leave_periods','start_date','date'),
    ('driver_salary_leave_periods','end_date','date'),('driver_salary_leave_periods','approval_status','text'),
    ('driver_salary_leave_periods','reason','text'),('driver_salary_leave_periods','remarks','text'),('driver_salary_leave_periods','created_by','uuid'),
    ('driver_salary_leave_periods','created_at','timestamptz'),
    ('driver_salary_leave_periods','reviewed_by','uuid'),('driver_salary_leave_periods','reviewed_at','timestamptz'),
    ('driver_payment_request_keys','driver_id','uuid'),
    ('driver_payment_request_keys','adda_id','uuid'),('driver_payment_request_keys','request_id','uuid'),
    ('driver_payment_request_keys','payment_id','int8'),('driver_payment_request_keys','request_hash','text'),
    ('driver_payment_request_keys','actor_id','uuid'),('driver_payment_request_keys','created_at','timestamptz')
), expected_constraints(table_name,constraint_name) AS (
  VALUES
    ('drivers','drivers_monthly_salary_check'),
    ('driver_salary_runs','driver_salary_runs_month_key'),('driver_salary_runs','driver_salary_runs_id_driver_adda_key'),
    ('driver_salary_runs','driver_salary_runs_driver_adda_fkey'),('driver_salary_runs','driver_salary_runs_period_check'),
    ('driver_salary_runs','driver_salary_runs_adda_fkey'),('driver_salary_runs','driver_salary_runs_created_by_fkey'),
    ('driver_salary_runs','driver_salary_runs_updated_by_fkey'),('driver_salary_runs','driver_salary_runs_formula_check'),
    ('driver_salary_runs','driver_salary_runs_leave_days_check'),
    ('driver_salary_run_vehicles','driver_salary_run_vehicles_run_vehicle_key'),
    ('driver_salary_run_vehicles','driver_salary_run_vehicles_run_fkey'),('driver_salary_run_vehicles','driver_salary_run_vehicles_vehicle_fkey'),
    ('driver_salary_run_vehicles','driver_salary_run_vehicles_positive_weight_check'),
    ('driver_salary_day_audits','driver_salary_day_audits_run_fkey'),('driver_salary_day_audits','driver_salary_day_audits_actor_id_fkey'),
    ('driver_earnings','driver_earnings_salary_run_pair_check'),('driver_earnings','driver_earnings_monthly_salary_run_type_check'),
    ('driver_earnings','driver_earnings_salary_run_fkey'),('driver_salary_leave_periods','driver_salary_leave_periods_dates_check'),
    ('driver_salary_leave_periods','driver_salary_leave_periods_review_check'),
    ('driver_salary_leave_periods','driver_salary_leave_periods_vehicle_adda_fkey'),
    ('driver_salary_leave_periods','driver_salary_leave_periods_vehicle_audit_check'),
    ('driver_salary_leave_periods','driver_salary_leave_periods_vehicle_assigned_by_fkey'),
    ('driver_salary_leave_periods','driver_salary_leave_periods_driver_adda_fkey'),
    ('driver_salary_leave_periods','driver_salary_leave_periods_adda_fkey'),
    ('driver_salary_leave_periods','driver_salary_leave_periods_created_by_fkey'),
    ('driver_salary_leave_periods','driver_salary_leave_periods_reviewed_by_fkey'),
    ('driver_payment_request_keys','driver_payment_request_keys_pkey'),
    ('driver_payment_request_keys','driver_payment_request_keys_driver_adda_fkey'),
    ('driver_payment_request_keys','driver_payment_request_keys_actor_id_fkey')
), exposed_rpc(signature) AS (
  VALUES
    ('public.get_driver_monthly_salary_preview(uuid,uuid,date)'),
    ('public.generate_driver_monthly_salary(uuid,uuid,date,numeric,numeric,numeric,numeric,numeric,text)'),
    ('public.update_driver_salary_payable_days(uuid,uuid,integer,text)'),
    ('public.save_driver_salary_leave_period(uuid,uuid,text,date,date,text,text,text,uuid)'),
    ('public.review_driver_salary_leave(uuid,uuid,text,uuid)'),
    ('public.assign_driver_salary_leave_vehicle(uuid,uuid,uuid)'),
    ('public.save_driver_payment_idempotent(uuid,bigint,uuid,date,numeric,numeric,text,text,text)')
), internal_function(signature) AS (
  VALUES
    ('public.ut_protect_driver_monthly_salary()'),('public.ut_protect_driver_salary_records()'),
    ('public.ut_protect_driver_salary_earning_rows()'),
    ('public.ut_driver_monthly_salary_snapshot(uuid,uuid,date)'),('public.ut_write_driver_salary_allocations(uuid,boolean)')
), tables_check AS (
  SELECT 'TABLES_AND_RLS'::text AS check_name,
    NOT EXISTS(SELECT 1 FROM expected_tables e LEFT JOIN pg_catalog.pg_class c
      ON c.oid=pg_catalog.to_regclass('public.'||e.table_name) AND c.relkind IN ('r','p') AND c.relrowsecurity
      WHERE c.oid IS NULL) AS passed,
    'All five salary tables exist with row-level security enabled.'::text AS detail
), columns_check AS (
  SELECT 'REQUIRED_COLUMNS'::text AS check_name,
    NOT EXISTS(SELECT 1 FROM expected_columns e LEFT JOIN information_schema.columns c
      ON c.table_schema='public' AND c.table_name=e.table_name AND c.column_name=e.column_name AND c.udt_name=e.udt_name
      WHERE c.column_name IS NULL) AS passed,
    'Required salary columns and types are present.'::text AS detail
), constraints_check AS (
  SELECT 'CONSTRAINTS'::text AS check_name,
    NOT EXISTS(SELECT 1 FROM expected_constraints e LEFT JOIN pg_catalog.pg_constraint c
      ON c.conrelid=pg_catalog.to_regclass('public.'||e.table_name) AND c.conname=e.constraint_name AND c.convalidated
      WHERE c.oid IS NULL)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_constraint c
      WHERE c.conrelid=pg_catalog.to_regclass('public.driver_salary_runs')
        AND c.conname='driver_salary_runs_leave_days_check' AND c.convalidated
        AND pg_catalog.regexp_replace(pg_catalog.lower(pg_catalog.pg_get_expr(c.conbin,c.conrelid)),
          '[[:space:]()]','','g')='paid_leave_days=paid_personal_leave_days+paid_adda_leave_days') AS passed,
    'Expected unique, tenant, formula, period, leave and idempotency constraints are validated.'::text AS detail
), indexes_check AS (
  SELECT 'INDEXES'::text AS check_name,
    NOT EXISTS(SELECT 1 FROM (VALUES
      ('public.driver_salary_runs_adda_month_idx'::text),('public.driver_salary_day_audits_run_idx'::text),
      ('public.driver_salary_leave_periods_driver_dates_idx'::text),('public.driver_salary_leave_periods_vehicle_idx'::text),
      ('public.driver_earnings_salary_run_vehicle_uidx'::text)
    ) e(index_name) LEFT JOIN pg_catalog.pg_class c ON c.oid=pg_catalog.to_regclass(e.index_name)
      LEFT JOIN pg_catalog.pg_index i ON i.indexrelid=c.oid
      WHERE i.indexrelid IS NULL OR NOT i.indisvalid OR NOT i.indisready
        ) AS passed,
    'Expected named indexes exist and are valid and ready.'::text AS detail
), earning_salary_index_check AS (
  SELECT 'EARNING_RUN_VEHICLE_UNIQUE_INDEX_CONTRACT'::text AS check_name,
    EXISTS(SELECT 1 FROM pg_catalog.pg_index i
      WHERE i.indexrelid=pg_catalog.to_regclass('public.driver_earnings_salary_run_vehicle_uidx')
        AND i.indrelid=pg_catalog.to_regclass('public.driver_earnings')
        AND i.indisunique AND i.indisvalid AND i.indisready AND NOT i.indisexclusion
        AND i.indnatts=2 AND i.indnkeyatts=2
        AND (SELECT pg_catalog.array_agg(a.attname ORDER BY k.ordinality)
          FROM pg_catalog.unnest(i.indkey::smallint[]) WITH ORDINALITY AS k(attnum,ordinality)
          JOIN pg_catalog.pg_attribute a ON a.attrelid=i.indrelid AND a.attnum=k.attnum
          WHERE k.ordinality<=i.indnkeyatts)=ARRAY['salary_run_id','vehicle_id']::name[]
        AND pg_catalog.regexp_replace(pg_catalog.lower(pg_catalog.pg_get_expr(i.indpred,i.indrelid)),
          '[[:space:]()]','','g')='salary_run_idisnotnull') AS passed,
    'Unique index targets driver_earnings(salary_run_id, vehicle_id) with exactly the salary_run_id IS NOT NULL predicate.'::text AS detail
), policy_check AS (
  SELECT 'TENANT_READ_POLICIES'::text AS check_name,
    (SELECT pg_catalog.count(*)=4 FROM pg_catalog.pg_policies p WHERE p.schemaname='public'
      AND p.tablename IN ('driver_salary_runs','driver_salary_run_vehicles','driver_salary_day_audits','driver_salary_leave_periods'))
    AND NOT EXISTS(SELECT 1 FROM (VALUES ('driver_salary_runs'),('driver_salary_run_vehicles'),
      ('driver_salary_day_audits'),('driver_salary_leave_periods')) expected(table_name)
      WHERE NOT EXISTS(SELECT 1 FROM pg_catalog.pg_policies p WHERE p.schemaname='public'
        AND p.tablename=expected.table_name AND p.cmd='SELECT' AND p.roles=ARRAY['authenticated']::name[]
        AND COALESCE(p.qual,'') LIKE '%is_super_admin%' AND COALESCE(p.qual,'') LIKE '%current_user_adda_id%'))
    AND NOT EXISTS(SELECT 1 FROM pg_catalog.pg_policies p WHERE p.schemaname='public'
      AND p.tablename='driver_payment_request_keys') AS passed,
    'Salary data exposes only tenant-scoped SELECT policies; idempotency keys have no client policy.'::text AS detail
), table_acl_check AS (
  SELECT 'TABLE_PRIVILEGES'::text AS check_name,
    NOT EXISTS(SELECT 1 FROM expected_tables e WHERE pg_catalog.to_regclass('public.'||e.table_name) IS NULL
      OR pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.'||e.table_name),'INSERT')
      OR pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.'||e.table_name),'UPDATE')
      OR pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.'||e.table_name),'DELETE')
      OR pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.'||e.table_name),'TRUNCATE')
      OR pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.'||e.table_name),'REFERENCES')
      OR pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.'||e.table_name),'TRIGGER')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'SELECT')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'INSERT')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'UPDATE')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'DELETE')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'TRUNCATE')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'REFERENCES')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'TRIGGER'))
    AND pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.driver_salary_runs'),'SELECT')
    AND pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.driver_salary_run_vehicles'),'SELECT')
    AND pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.driver_salary_day_audits'),'SELECT')
    AND pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.driver_salary_leave_periods'),'SELECT')
    AND NOT pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.driver_payment_request_keys'),'SELECT')
    AND NOT pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.driver_payment_request_keys'),'INSERT')
    AND NOT pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.driver_payment_request_keys'),'UPDATE')
    AND NOT pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.driver_payment_request_keys'),'DELETE') AS passed,
    'Authenticated may read approved salary tables but has no direct writes; anon cannot read.'::text AS detail
), rpc_rows AS (
  SELECT e.signature,pg_catalog.to_regprocedure(e.signature) AS routine_oid
  FROM exposed_rpc e
), rpc_acl AS (
  SELECT r.signature,r.routine_oid,
    COALESCE(pg_catalog.bool_or(a.grantee=0 AND a.privilege_type='EXECUTE'),false) AS public_execute,
    COALESCE(pg_catalog.has_function_privilege('anon',r.routine_oid,'EXECUTE'),false) AS anon_execute,
    COALESCE(pg_catalog.has_function_privilege('authenticated',r.routine_oid,'EXECUTE'),false) AS authenticated_execute,
    COALESCE(pg_catalog.has_function_privilege('service_role',r.routine_oid,'EXECUTE'),false) AS service_role_execute,
    COALESCE((SELECT p.prosecdef AND COALESCE(p.proconfig @> ARRAY['search_path=""']::text[],false)
      FROM pg_catalog.pg_proc p WHERE p.oid=r.routine_oid),false) AS safe_definer
  FROM rpc_rows r
  LEFT JOIN pg_catalog.aclexplode(COALESCE((SELECT p.proacl FROM pg_catalog.pg_proc p WHERE p.oid=r.routine_oid),
    (SELECT pg_catalog.acldefault('f',p.proowner) FROM pg_catalog.pg_proc p WHERE p.oid=r.routine_oid))) a ON true
  GROUP BY r.signature,r.routine_oid
), rpc_check AS (
  SELECT 'RPC_CONTRACTS_AND_ACL'::text AS check_name,
    (SELECT pg_catalog.count(*)=7 FROM rpc_acl WHERE routine_oid IS NOT NULL AND NOT public_execute
      AND NOT anon_execute AND authenticated_execute AND NOT service_role_execute AND safe_definer) AS passed,
    'User-facing RPCs require authenticated user execution; PUBLIC, anon and service_role are denied.'::text AS detail
), internal_check AS (
  SELECT 'INTERNAL_FUNCTION_ACL'::text AS check_name,
    (SELECT pg_catalog.count(*)=5 FROM internal_function e
      JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(e.signature)
      WHERE NOT pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
        AND NOT EXISTS(SELECT 1 FROM pg_catalog.aclexplode(COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) a
          WHERE a.grantee=0 AND a.privilege_type='EXECUTE')) AS passed,
    'Internal helpers cannot be called by authenticated, anon, service_role or PUBLIC.'::text AS detail
), trigger_check AS (
  SELECT 'TRIGGERS'::text AS check_name,
    (SELECT pg_catalog.count(*)=6 FROM pg_catalog.pg_trigger t
      WHERE NOT t.tgisinternal AND t.tgenabled IN ('O','A')
        AND ((t.tgrelid=pg_catalog.to_regclass('public.drivers') AND t.tgname='drivers_monthly_salary_admin_guard'
              AND t.tgfoid=pg_catalog.to_regprocedure('public.ut_protect_driver_monthly_salary()'))
          OR (t.tgrelid IN (pg_catalog.to_regclass('public.driver_salary_runs'),pg_catalog.to_regclass('public.driver_salary_run_vehicles'),
              pg_catalog.to_regclass('public.driver_salary_day_audits'),pg_catalog.to_regclass('public.driver_salary_leave_periods'),
              pg_catalog.to_regclass('public.driver_payment_request_keys'))
              AND t.tgname IN ('driver_salary_runs_protect','driver_salary_run_vehicles_protect','driver_salary_day_audits_protect',
                'driver_salary_leave_periods_protect','driver_payment_request_keys_protect')
              AND t.tgfoid=pg_catalog.to_regprocedure('public.ut_protect_driver_salary_records()')))
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t WHERE t.tgrelid=pg_catalog.to_regclass('public.driver_earnings')
      AND t.tgname='driver_earnings_monthly_salary_guard' AND NOT t.tgisinternal AND t.tgenabled IN ('O','A')
      AND t.tgfoid=pg_catalog.to_regprocedure('public.ut_protect_driver_salary_earning_rows()'))
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t WHERE t.tgrelid=pg_catalog.to_regclass('public.driver_payments')
      AND t.tgname='driver_payments_protect' AND NOT t.tgisinternal AND t.tgenabled<>'D')
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t WHERE t.tgrelid=pg_catalog.to_regclass('public.driver_earnings')
      AND t.tgname='driver_earnings_protect' AND NOT t.tgisinternal AND t.tgenabled<>'D')
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t WHERE t.tgrelid=pg_catalog.to_regclass('public.cashbook_entries')
      AND t.tgname='cashbook_entries_protect_driver_payment' AND NOT t.tgisinternal AND t.tgenabled<>'D') AS passed,
    'Six salary rate/record triggers plus the separate earning guard and existing Driver payment/Cashbook guards are enabled.'::text AS detail
), legacy_contract_check AS (
  SELECT 'LEGACY_ACCOUNTING_CONTRACTS'::text AS check_name,
    pg_catalog.to_regprocedure('public.save_driver_payment(bigint,uuid,date,numeric,numeric,text,text,text)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.delete_driver_payment(bigint)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.rebuild_driver_accounting(uuid)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.sync_voucher_driver_earnings(bigint,uuid[])') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.save_driver_earning(uuid,uuid,date,date,date,date,text,numeric,numeric,numeric,numeric,numeric,numeric,text)') IS NOT NULL AS passed,
    'Existing payment, accounting rebuild, earning and Voucher-link signatures remain present.'::text AS detail
), authorization_check AS (
  SELECT 'ACTIVE_ROLE_AND_TENANT_AUTHORIZATION'::text AS check_name,
    EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.ut_driver_monthly_salary_snapshot(uuid,uuid,date)')
      AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'p.is_active=true')>0
      AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'role_namenotin(''super_admin'',''adda_admin'',''operator'')')>0
      AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'p_adda_idisdistinctfrompublic.current_user_adda_id()')>0)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.generate_driver_monthly_salary(uuid,uuid,date,numeric,numeric,numeric,numeric,numeric,text)')
      AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'p.is_active=true')>0
      AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'p_adda_idisdistinctfrompublic.current_user_adda_id()')>0
      AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'driver_monthly_salary_adda_forbidden')>0
      AND pg_catalog.strpos(pg_catalog.lower(p.prosrc),'select r.id,r.request_hash')>0)
    AND NOT EXISTS(SELECT 1 FROM (VALUES
      ('public.update_driver_salary_payable_days(uuid,uuid,integer,text)'),
      ('public.save_driver_salary_leave_period(uuid,uuid,text,date,date,text,text,text,uuid)'),
      ('public.review_driver_salary_leave(uuid,uuid,text,uuid)'),
      ('public.assign_driver_salary_leave_vehicle(uuid,uuid,uuid)')
    ) expected(signature) LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(expected.signature)
      WHERE p.oid IS NULL OR pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'role_namenotin(''super_admin'',''adda_admin'')')=0
        OR pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'p.is_active=true')=0
        OR pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'p_adda_idisdistinctfrompublic.current_user_adda_id()')=0)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.save_driver_payment_idempotent(uuid,bigint,uuid,date,numeric,numeric,text,text,text)')
      AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'p.is_active=true')>0
      AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'driver_row.adda_idisdistinctfrompublic.current_user_adda_id()')>0)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.get_driver_monthly_salary_preview(uuid,uuid,date)')
      AND pg_catalog.strpos(pg_catalog.lower(p.prosrc),'public.ut_driver_monthly_salary_snapshot(')>0)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.assign_driver_salary_leave_vehicle(uuid,uuid,uuid)')
      AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'p.is_active=true')>0
      AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'p_adda_idisdistinctfrompublic.current_user_adda_id()')>0
      AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'v.id=p_vehicle_idandv.adda_id=p_adda_id')>0
      AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'vehicle_idisnull')>0) AS passed,
    'Protected routines enforce active-profile, role and explicit Adda checks; preview delegates to the guarded snapshot helper.'::text AS detail
), source_logic_check AS (
  SELECT 'DUTY_LEAVE_AND_FIXED_30_SOURCE_LOGIC'::text AS check_name,
    EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.ut_driver_monthly_salary_snapshot(uuid,uuid,date)')
      AND pg_catalog.position('l.loading_date' IN p.prosrc)>0
      AND pg_catalog.position('m.status=''finalized''' IN p.prosrc)>0
      AND pg_catalog.position('generate_series' IN p.prosrc)>0
      AND pg_catalog.position('approved_leave_choice' IN p.prosrc)>0
      AND pg_catalog.position('assignment.vehicle_count=1' IN p.prosrc)>0
      AND pg_catalog.position('COALESCE(leave.saved_vehicle_id' IN p.prosrc)>0
      AND pg_catalog.position('unresolved_paid_leave_dates' IN p.prosrc)>0
      AND pg_catalog.position('paid_leave_day_weight' IN p.prosrc)>0
      AND pg_catalog.position('count(*) OVER(PARTITION BY duty_date)' IN p.prosrc)>0)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.generate_driver_monthly_salary(uuid,uuid,date,numeric,numeric,numeric,numeric,numeric,text)')
      AND pg_catalog.position('monthly_rate*payable_days/30' IN p.prosrc)>0
      AND pg_catalog.position('DRIVER_MONTHLY_SALARY_LEAVE_VEHICLE_UNRESOLVED' IN p.prosrc)>0
      AND pg_catalog.position('DRIVER_MONTHLY_SALARY_NO_VEHICLE_ALLOCATION' IN p.prosrc)>0)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.save_driver_payment_idempotent(uuid,bigint,uuid,date,numeric,numeric,text,text,text)')
      AND pg_catalog.position('public.save_driver_payment(' IN p.prosrc)>0)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.ut_write_driver_salary_allocations(uuid,boolean)')
      AND pg_catalog.position('total_duty_weight' IN p.prosrc)>0
      AND pg_catalog.position('total_paid_leave_weight' IN p.prosrc)>0
      AND pg_catalog.position('duty_basic_total' IN p.prosrc)>0
      AND pg_catalog.position('paid_leave_basic_total' IN p.prosrc)>0
      AND pg_catalog.position('DRIVER_SALARY_DUTY_COMPONENTS_REQUIRE_DUTY' IN p.prosrc)>0)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.ut_protect_driver_salary_earning_rows()')
      AND pg_catalog.position('ut.driver_accounting_sync' IN p.prosrc)>0
      AND pg_catalog.position('NEW.salary_allocation_weight IS NOT DISTINCT FROM OLD.salary_allocation_weight' IN p.prosrc)>0) AS passed,
    'Source, fixed-30, payment-rebuild compatibility markers and salary-source-field guards are present.'::text AS detail
), checks AS (
  SELECT * FROM tables_check UNION ALL SELECT * FROM columns_check UNION ALL SELECT * FROM constraints_check
  UNION ALL SELECT * FROM indexes_check UNION ALL SELECT * FROM earning_salary_index_check
  UNION ALL SELECT * FROM policy_check UNION ALL SELECT * FROM table_acl_check
  UNION ALL SELECT * FROM rpc_check UNION ALL SELECT * FROM internal_check UNION ALL SELECT * FROM trigger_check
  UNION ALL SELECT * FROM legacy_contract_check UNION ALL SELECT * FROM authorization_check UNION ALL SELECT * FROM source_logic_check
)
SELECT check_name,CASE WHEN COALESCE(passed,false) THEN 'PASS' ELSE 'FAIL' END AS status,detail
FROM checks
ORDER BY check_name;
