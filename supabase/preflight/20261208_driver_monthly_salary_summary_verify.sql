-- Read-only summary verifier for 202612080001_driver_monthly_salary_payroll.sql.
-- Catalog/source-contract checks only; not a runtime authorization or payroll test.
WITH expected_tables(table_name) AS (
  VALUES ('driver_salary_runs'),('driver_salary_run_vehicles'),('driver_salary_day_audits'),
         ('driver_salary_leave_periods'),('driver_payment_request_keys')
), expected_rpcs(signature) AS (
  VALUES
    ('public.get_driver_monthly_salary_preview(uuid,uuid,date)'),
    ('public.generate_driver_monthly_salary(uuid,uuid,date,numeric,numeric,numeric,numeric,numeric,text)'),
    ('public.update_driver_salary_payable_days(uuid,uuid,integer,text)'),
    ('public.save_driver_salary_leave_period(uuid,uuid,text,date,date,text,text,text,uuid)'),
    ('public.review_driver_salary_leave(uuid,uuid,text,uuid)'),
    ('public.assign_driver_salary_leave_vehicle(uuid,uuid,uuid)'),
    ('public.save_driver_payment_idempotent(uuid,bigint,uuid,date,numeric,numeric,text,text,text)')
), expected_record_triggers(table_name,trigger_name,function_signature) AS (
  VALUES
    ('drivers','drivers_monthly_salary_admin_guard','public.ut_protect_driver_monthly_salary()'),
    ('driver_salary_runs','driver_salary_runs_protect','public.ut_protect_driver_salary_records()'),
    ('driver_salary_run_vehicles','driver_salary_run_vehicles_protect','public.ut_protect_driver_salary_records()'),
    ('driver_salary_day_audits','driver_salary_day_audits_protect','public.ut_protect_driver_salary_records()'),
    ('driver_salary_leave_periods','driver_salary_leave_periods_protect','public.ut_protect_driver_salary_records()'),
    ('driver_payment_request_keys','driver_payment_request_keys_protect','public.ut_protect_driver_salary_records()')
), checks AS (
  SELECT 'TABLES_RLS_AND_COLUMNS'::text AS check_name,
    NOT EXISTS(SELECT 1 FROM expected_tables e LEFT JOIN pg_catalog.pg_class c
      ON c.oid=pg_catalog.to_regclass('public.'||e.table_name) AND c.relkind IN ('r','p') AND c.relrowsecurity
      WHERE c.oid IS NULL)
    AND EXISTS(SELECT 1 FROM information_schema.columns c WHERE c.table_schema='public'
      AND c.table_name='drivers' AND c.column_name='monthly_salary' AND c.udt_name='numeric')
    AND EXISTS(SELECT 1 FROM information_schema.columns c WHERE c.table_schema='public'
      AND c.table_name='driver_earnings' AND c.column_name='salary_run_id' AND c.udt_name='uuid')
    AND EXISTS(SELECT 1 FROM information_schema.columns c WHERE c.table_schema='public'
      AND c.table_name='driver_salary_runs' AND c.column_name='paid_personal_leave_days' AND c.udt_name='int4')
    AND EXISTS(SELECT 1 FROM information_schema.columns c WHERE c.table_schema='public'
      AND c.table_name='driver_salary_runs' AND c.column_name='paid_adda_leave_days' AND c.udt_name='int4')
    AND EXISTS(SELECT 1 FROM information_schema.columns c WHERE c.table_schema='public'
      AND c.table_name='driver_salary_run_vehicles' AND c.column_name='paid_leave_day_weight' AND c.udt_name='numeric')
    AND EXISTS(SELECT 1 FROM information_schema.columns c WHERE c.table_schema='public'
      AND c.table_name='driver_salary_leave_periods' AND c.column_name='vehicle_id' AND c.udt_name='uuid') AS passed,
    'Protected payroll tables expose paid-leave categories and tenant-bound Vehicle allocation fields.'::text AS detail
  UNION ALL
  SELECT 'TENANT_SELECT_POLICIES',
    (SELECT pg_catalog.count(*)=4 FROM pg_catalog.pg_policies p WHERE p.schemaname='public'
      AND p.tablename IN ('driver_salary_runs','driver_salary_run_vehicles','driver_salary_day_audits','driver_salary_leave_periods')
      AND p.cmd='SELECT' AND p.roles=ARRAY['authenticated']::name[]
      AND COALESCE(p.qual,'') LIKE '%is_super_admin%' AND COALESCE(p.qual,'') LIKE '%current_user_adda_id%')
    AND NOT EXISTS(SELECT 1 FROM pg_catalog.pg_policies p WHERE p.schemaname='public'
      AND p.tablename='driver_payment_request_keys'),
    'Salary reads are limited to authenticated tenant/Super Admin policies; idempotency keys have no client policy.'
  UNION ALL
  SELECT 'LEAVE_DAYS_CONSTRAINT',
    EXISTS(SELECT 1 FROM pg_catalog.pg_constraint c
      WHERE c.conrelid=pg_catalog.to_regclass('public.driver_salary_runs')
        AND c.conname='driver_salary_runs_leave_days_check' AND c.convalidated
        AND pg_catalog.regexp_replace(pg_catalog.lower(pg_catalog.pg_get_expr(c.conbin,c.conrelid)),
          '[[:space:]()]','','g')='paid_leave_days=paid_personal_leave_days+paid_adda_leave_days'),
    'The salary run enforces paid_leave_days = paid_personal_leave_days + paid_adda_leave_days.'
  UNION ALL
  SELECT 'SALARY_TRIGGER_CONTRACT',
    (SELECT pg_catalog.count(*)=6 FROM pg_catalog.pg_trigger t
      JOIN pg_catalog.pg_class r ON r.oid=t.tgrelid
      JOIN expected_record_triggers e ON e.table_name=r.relname AND e.trigger_name=t.tgname
        AND t.tgfoid=pg_catalog.to_regprocedure(e.function_signature)
      WHERE r.relnamespace='public'::pg_catalog.regnamespace AND NOT t.tgisinternal AND t.tgenabled IN ('O','A'))
    AND NOT EXISTS(SELECT 1 FROM expected_record_triggers e
      WHERE NOT EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t JOIN pg_catalog.pg_class r ON r.oid=t.tgrelid
        WHERE r.relnamespace='public'::pg_catalog.regnamespace AND r.relname=e.table_name AND t.tgname=e.trigger_name
          AND t.tgfoid=pg_catalog.to_regprocedure(e.function_signature) AND NOT t.tgisinternal AND t.tgenabled IN ('O','A')))
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t
      WHERE t.tgrelid=pg_catalog.to_regclass('public.driver_earnings') AND t.tgname='driver_earnings_monthly_salary_guard'
        AND t.tgfoid=pg_catalog.to_regprocedure('public.ut_protect_driver_salary_earning_rows()')
        AND NOT t.tgisinternal AND t.tgenabled IN ('O','A')),
    'Exactly six salary rate/record triggers and the separate monthly earning guard are enabled on their intended tables.'
  UNION ALL
  SELECT 'TABLE_ACL',
    NOT EXISTS(SELECT 1 FROM expected_tables e WHERE pg_catalog.to_regclass('public.'||e.table_name) IS NULL
      OR pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.'||e.table_name),'INSERT')
      OR pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.'||e.table_name),'UPDATE')
      OR pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.'||e.table_name),'DELETE')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'SELECT')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'INSERT')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'UPDATE')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'DELETE')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'TRUNCATE')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'REFERENCES')
      OR pg_catalog.has_table_privilege('anon',pg_catalog.to_regclass('public.'||e.table_name),'TRIGGER'))
    AND NOT pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.driver_payment_request_keys'),'SELECT')
    AND pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.driver_salary_runs'),'SELECT')
    AND pg_catalog.has_table_privilege('authenticated',pg_catalog.to_regclass('public.driver_salary_leave_periods'),'SELECT'),
    'Authenticated can read salary details but has no direct payroll writes; anon and authenticated cannot read request keys.'
  UNION ALL
  SELECT 'EXISTING_ACCOUNTING_GUARDS',
    EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t WHERE t.tgrelid=pg_catalog.to_regclass('public.driver_earnings')
      AND t.tgname='driver_earnings_protect' AND NOT t.tgisinternal AND t.tgenabled<>'D')
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t WHERE t.tgrelid=pg_catalog.to_regclass('public.driver_payments')
      AND t.tgname='driver_payments_protect' AND NOT t.tgisinternal AND t.tgenabled<>'D')
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_trigger t WHERE t.tgrelid=pg_catalog.to_regclass('public.cashbook_entries')
      AND t.tgname='cashbook_entries_protect_driver_payment' AND NOT t.tgisinternal AND t.tgenabled<>'D'),
    'Existing Driver earning/payment protections and Cashbook payment guard remain enabled.'
  UNION ALL
  SELECT 'PROTECTED_RPC_ACL',
    (SELECT pg_catalog.count(*)=7 FROM (
      SELECT e.signature,p.oid,
        COALESCE(pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE'),false) AS auth_execute,
        COALESCE(pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE'),false) AS anon_execute,
        COALESCE(pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE'),false) AS service_role_execute,
        COALESCE((SELECT pg_catalog.bool_or(a.grantee=0 AND a.privilege_type='EXECUTE')
          FROM pg_catalog.aclexplode(COALESCE(p.proacl,pg_catalog.acldefault('f',p.proowner))) a),false) AS public_execute,
        p.prosecdef AND COALESCE(p.proconfig @> ARRAY['search_path=""']::text[],false) AS safe_definer
      FROM expected_rpcs e LEFT JOIN pg_catalog.pg_proc p ON p.oid=pg_catalog.to_regprocedure(e.signature)
    ) r WHERE r.oid IS NOT NULL AND r.auth_execute AND NOT r.anon_execute AND NOT r.service_role_execute AND NOT r.public_execute AND r.safe_definer),
    'All seven user-facing RPCs require authenticated user execution; PUBLIC, anon and service_role are denied.'
  UNION ALL
  SELECT 'ACTIVE_ROLE_TENANT_AND_LEGACY_CONTRACTS',
    pg_catalog.to_regprocedure('public.save_driver_payment(bigint,uuid,date,numeric,numeric,text,text,text)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.delete_driver_payment(bigint)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.rebuild_driver_accounting(uuid)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.sync_voucher_driver_earnings(bigint,uuid[])') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.save_driver_earning(uuid,uuid,date,date,date,date,text,numeric,numeric,numeric,numeric,numeric,numeric,text)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.save_driver_salary_leave_period(uuid,uuid,text,date,date,text,text,text,uuid)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.review_driver_salary_leave(uuid,uuid,text,uuid)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.assign_driver_salary_leave_vehicle(uuid,uuid,uuid)') IS NOT NULL
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.ut_driver_monthly_salary_snapshot(uuid,uuid,date)')
      AND pg_catalog.strpos(pg_catalog.lower(p.prosrc),'p.is_active=true')>0
      AND pg_catalog.strpos(pg_catalog.lower(p.prosrc),'public.current_user_adda_id()')>0)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.generate_driver_monthly_salary(uuid,uuid,date,numeric,numeric,numeric,numeric,numeric,text)')
      AND pg_catalog.strpos(pg_catalog.lower(p.prosrc),'driver_monthly_salary_adda_forbidden')>0
      AND pg_catalog.strpos(pg_catalog.lower(p.prosrc),'public.current_user_adda_id()')>0),
    'Legacy Driver payment, earning, Voucher and accounting RPC signatures remain; payroll routines contain active/tenant guards.'
  UNION ALL
  SELECT 'SOURCE_AND_CALCULATION_MARKERS',
    EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.ut_driver_monthly_salary_snapshot(uuid,uuid,date)')
      AND pg_catalog.strpos(p.prosrc,'l.loading_date')>0 AND pg_catalog.strpos(p.prosrc,'m.status=''finalized''')>0
       AND pg_catalog.strpos(p.prosrc,'approved_leave_choice')>0
        AND pg_catalog.strpos(p.prosrc,'assignment.vehicle_count=1')>0
        AND pg_catalog.strpos(p.prosrc,'COALESCE(leave.saved_vehicle_id')>0
       AND pg_catalog.strpos(p.prosrc,'leave.saved_vehicle_id')>0
       AND pg_catalog.strpos(p.prosrc,'unresolved_paid_leave_dates')>0
       AND pg_catalog.strpos(p.prosrc,'paid_leave_day_weight')>0
      AND pg_catalog.strpos(p.prosrc,'count(*) OVER(PARTITION BY duty_date)')>0)
    AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.generate_driver_monthly_salary(uuid,uuid,date,numeric,numeric,numeric,numeric,numeric,text)')
       AND pg_catalog.strpos(p.prosrc,'monthly_rate*payable_days/30')>0
       AND pg_catalog.strpos(p.prosrc,'DRIVER_MONTHLY_SALARY_LEAVE_VEHICLE_UNRESOLVED')>0
       AND pg_catalog.strpos(p.prosrc,'DRIVER_MONTHLY_SALARY_NO_VEHICLE_ALLOCATION')>0
      AND pg_catalog.strpos(p.prosrc,'public.rebuild_driver_accounting(p_driver_id)')>0)
     AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.assign_driver_salary_leave_vehicle(uuid,uuid,uuid)')
       AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'p.is_active=true')>0
       AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'p_adda_idisdistinctfrompublic.current_user_adda_id()')>0
       AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]+','','g'),'v.id=p_vehicle_idandv.adda_id=p_adda_id')>0)
     AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc p WHERE p.oid=pg_catalog.to_regprocedure('public.ut_protect_driver_salary_earning_rows()')
      AND pg_catalog.strpos(p.prosrc,'ut.driver_accounting_sync')>0
      AND pg_catalog.strpos(p.prosrc,'NEW.salary_allocation_weight IS NOT DISTINCT FROM OLD.salary_allocation_weight')>0),
     'Stored routines preserve explicit leave mapping, source-specific salary allocations, fixed-30 and accounting rebuild behavior.'
), overall AS (
  SELECT pg_catalog.bool_and(passed) AS passed FROM checks
)
SELECT check_name,CASE WHEN COALESCE(passed,false) THEN 'PASS' ELSE 'FAIL' END AS status,detail
FROM checks
UNION ALL
SELECT 'OVERALL',CASE WHEN COALESCE(passed,false) THEN 'PASS' ELSE 'FAIL' END,
  'Catalog verification only; runtime authorization, concurrency and financial posting still require isolated staging tests.'
FROM overall
ORDER BY check_name;
