-- One-shot migration by design: apply exactly once through the Supabase migration
-- ledger. A direct replay after success is rejected by the preflight below.
BEGIN;

DO $preflight$
DECLARE
  snapshot_oid oid := pg_catalog.to_regprocedure('public.ut_driver_monthly_salary_snapshot(uuid,uuid,date)');
  preview_oid oid := pg_catalog.to_regprocedure('public.get_driver_monthly_salary_preview(uuid,uuid,date)');
  generate_oid oid := pg_catalog.to_regprocedure('public.generate_driver_monthly_salary(uuid,uuid,date,numeric,numeric,numeric,numeric,numeric,text)');
  snapshot_source text;
BEGIN
  IF snapshot_oid IS NULL OR preview_oid IS NULL OR generate_oid IS NULL
     OR pg_catalog.to_regclass('public.profiles') IS NULL
     OR pg_catalog.to_regclass('public.addas') IS NULL
     OR pg_catalog.to_regclass('public.drivers') IS NULL
     OR pg_catalog.to_regclass('public.loadings') IS NULL
     OR pg_catalog.to_regclass('public.vehicles') IS NULL
     OR pg_catalog.to_regclass('public.bookings') IS NULL
     OR pg_catalog.to_regclass('public.manual_voucher_details') IS NULL
     OR pg_catalog.to_regclass('public.expenses') IS NULL
     OR pg_catalog.to_regclass('public.driver_salary_leave_periods') IS NULL
     OR pg_catalog.to_regclass('public.driver_vehicle_assignments') IS NULL
     OR pg_catalog.to_regclass('public.driver_salary_runs') IS NULL THEN
    RAISE EXCEPTION 'DRIVER_MONTHLY_ACTIVITY_DUTY_DATES_REQUIRED_SCHEMA_MISSING';
  END IF;

  IF pg_catalog.to_regprocedure('auth.uid()') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_role()') IS NULL
     OR pg_catalog.to_regprocedure('public.is_super_admin()') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_adda_id()') IS NULL THEN
    RAISE EXCEPTION 'DRIVER_MONTHLY_ACTIVITY_DUTY_DATES_REQUIRED_AUTH_HELPER_MISSING';
  END IF;

  SELECT procedure_row.prosrc INTO snapshot_source
  FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=snapshot_oid;
  IF snapshot_source ILIKE '%loading_row.loading_date BETWEEN month_start AND salary_window_end%'
     AND snapshot_source NOT ILIKE '%assignment_vehicle_days%' THEN
    RAISE EXCEPTION 'DRIVER_MONTHLY_ACTIVITY_DUTY_DATES_ALREADY_APPLIED_USE_MIGRATION_LEDGER';
  END IF;
  IF snapshot_source NOT ILIKE '%assignment_vehicle_days%'
     OR snapshot_source NOT ILIKE '%saved_vehicle_id%'
     OR snapshot_source NOT ILIKE '%auth.uid()%'
     OR snapshot_source NOT ILIKE '%is_active=true%'
     OR snapshot_source NOT ILIKE '%current_user_role()%'
     OR snapshot_source NOT ILIKE '%current_user_adda_id()%'
     OR snapshot_source NOT ILIKE '%adda_id=p_adda_id%' THEN
    RAISE EXCEPTION 'DRIVER_MONTHLY_ACTIVITY_DUTY_DATES_UNEXPECTED_SNAPSHOT_SOURCE';
  END IF;

  IF NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.oid=snapshot_oid
         AND procedure_row.proowner='postgres'::pg_catalog.regrole
         AND procedure_row.prosecdef
         AND procedure_row.proconfig @> ARRAY['search_path=""']::text[]
         AND pg_catalog.has_function_privilege('authenticated',snapshot_oid,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('anon',snapshot_oid,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('service_role',snapshot_oid,'EXECUTE')
         AND NOT EXISTS (
           SELECT 1 FROM pg_catalog.aclexplode(
             COALESCE(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))
           ) acl_row WHERE acl_row.grantee=0 AND acl_row.privilege_type='EXECUTE'
         )
     ) OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.oid=preview_oid AND procedure_row.proowner='postgres'::pg_catalog.regrole
         AND procedure_row.prosecdef AND procedure_row.proconfig @> ARRAY['search_path=""']::text[]
         AND pg_catalog.has_function_privilege('authenticated',preview_oid,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('anon',preview_oid,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('service_role',preview_oid,'EXECUTE')
         AND NOT EXISTS (
           SELECT 1 FROM pg_catalog.aclexplode(
             COALESCE(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))
           ) acl_row WHERE acl_row.grantee=0 AND acl_row.privilege_type='EXECUTE'
         )
     ) OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.oid=generate_oid AND procedure_row.proowner='postgres'::pg_catalog.regrole
         AND procedure_row.prosecdef AND procedure_row.proconfig @> ARRAY['search_path=""']::text[]
         AND pg_catalog.has_function_privilege('authenticated',generate_oid,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('anon',generate_oid,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('service_role',generate_oid,'EXECUTE')
         AND NOT EXISTS (
           SELECT 1 FROM pg_catalog.aclexplode(
             COALESCE(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))
           ) acl_row WHERE acl_row.grantee=0 AND acl_row.privilege_type='EXECUTE'
         )
     ) THEN
    RAISE EXCEPTION 'DRIVER_MONTHLY_ACTIVITY_DUTY_DATES_RPC_SECURITY_CONTRACT_MISMATCH';
  END IF;

  -- Keep this source contract aligned with the historical payroll migration's
  -- dependency list, plus every column referenced by the replacement snapshot.
  IF EXISTS (
    SELECT 1
    FROM (VALUES
      ('profiles','id','uuid'),('profiles','is_active','bool'),
      ('addas','id','uuid'),
      ('drivers','id','uuid'),('drivers','adda_id','uuid'),('drivers','monthly_salary','numeric'),
      ('loadings','driver_id','uuid'),('loadings','loading_date','date'),
      ('loadings','vehicle_id','uuid'),('loadings','booking_id','uuid'),
      ('vehicles','id','uuid'),('vehicles','adda_id','uuid'),
      ('bookings','id','uuid'),('bookings','adda_id','uuid'),
      ('manual_voucher_details','voucher_id','int8'),('manual_voucher_details','adda_id','uuid'),
      ('manual_voucher_details','driver_id','uuid'),('manual_voucher_details','vehicle_id','uuid'),
      ('manual_voucher_details','voucher_date','date'),('manual_voucher_details','departure_date','date'),
      ('manual_voucher_details','arrival_date','date'),('manual_voucher_details','status','text'),
      ('expenses','id','int8'),('expenses','voucher_source','text'),('expenses','archived_at','timestamptz'),
      ('driver_salary_leave_periods','id','uuid'),('driver_salary_leave_periods','leave_type','text'),
      ('driver_salary_leave_periods','approval_status','text'),('driver_salary_leave_periods','vehicle_id','uuid'),
      ('driver_salary_leave_periods','reviewed_at','timestamptz'),('driver_salary_leave_periods','created_at','timestamptz'),
      ('driver_salary_leave_periods','start_date','date'),('driver_salary_leave_periods','end_date','date'),
      ('driver_salary_leave_periods','driver_id','uuid'),('driver_salary_leave_periods','adda_id','uuid'),
      ('driver_vehicle_assignments','adda_id','uuid'),('driver_vehicle_assignments','driver_id','uuid'),
      ('driver_vehicle_assignments','vehicle_id','uuid'),('driver_vehicle_assignments','start_date','date'),
      ('driver_vehicle_assignments','end_date','date'),
      ('driver_salary_runs','id','uuid'),('driver_salary_runs','driver_id','uuid'),
      ('driver_salary_runs','salary_month','date'),('driver_salary_runs','payable_days','int4'),
      ('driver_salary_runs','basic_salary','numeric'),('driver_salary_runs','net_payable','numeric')
    ) AS expected(table_name,column_name,expected_type)
    LEFT JOIN information_schema.columns actual
      ON actual.table_schema='public' AND actual.table_name=expected.table_name
     AND actual.column_name=expected.column_name AND actual.udt_name=expected.expected_type
    WHERE actual.column_name IS NULL
  ) THEN
    RAISE EXCEPTION 'DRIVER_MONTHLY_ACTIVITY_DUTY_DATES_SOURCE_COLUMNS_MISSING';
  END IF;

  IF NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.oid=preview_oid
         AND procedure_row.prosrc ILIKE '%ut_driver_monthly_salary_snapshot%'
     ) OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.oid=generate_oid
         AND procedure_row.prosrc ILIKE '%ut_driver_monthly_salary_snapshot%'
     ) THEN
    RAISE EXCEPTION 'DRIVER_MONTHLY_ACTIVITY_DUTY_DATES_SNAPSHOT_CALL_CHAIN_MISMATCH';
  END IF;
END
$preflight$;

CREATE TEMP TABLE pg_temp.driver_monthly_activity_snapshot
ON COMMIT DROP AS
SELECT procedure_row.oid AS function_oid,procedure_row.proowner,procedure_row.proacl,
  procedure_row.proconfig,procedure_row.prosecdef,
  CASE WHEN procedure_row.oid='public.get_driver_monthly_salary_preview(uuid,uuid,date)'::pg_catalog.regprocedure
    THEN pg_catalog.md5(procedure_row.prosrc) END AS preview_source_hash,
  CASE WHEN procedure_row.oid='public.generate_driver_monthly_salary(uuid,uuid,date,numeric,numeric,numeric,numeric,numeric,text)'::pg_catalog.regprocedure
    THEN pg_catalog.md5(procedure_row.prosrc) END AS generate_source_hash
FROM pg_catalog.pg_proc procedure_row
WHERE procedure_row.oid IN (
  'public.ut_driver_monthly_salary_snapshot(uuid,uuid,date)'::pg_catalog.regprocedure,
  'public.get_driver_monthly_salary_preview(uuid,uuid,date)'::pg_catalog.regprocedure,
  'public.generate_driver_monthly_salary(uuid,uuid,date,numeric,numeric,numeric,numeric,numeric,text)'::pg_catalog.regprocedure
);

CREATE OR REPLACE FUNCTION public.ut_driver_monthly_salary_snapshot(
  p_adda_id uuid,p_driver_id uuid,p_salary_month date
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  actor_id uuid:=auth.uid();
  role_name text:=public.current_user_role();
  driver_row record;
  month_start date;
  month_end date;
  salary_window_end date;
  duty_days integer;
  paid_leave_days integer;
  personal_leave_days integer;
  adda_leave_days integer;
  unpaid_leave_days integer;
  duty_dates jsonb;
  paid_dates jsonb;
  vehicle_weights jsonb;
  unresolved_leave_dates jsonb;
  existing_run_id uuid;
  existing_payable_days integer;
  existing_basic_salary numeric;
  existing_net_payable numeric;
BEGIN
  IF actor_id IS NULL OR role_name NOT IN ('super_admin','adda_admin','operator')
     OR NOT EXISTS (SELECT 1 FROM public.profiles profile_row
       WHERE profile_row.id=actor_id AND profile_row.is_active=true) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_MONTHLY_SALARY_NOT_AUTHORIZED';
  END IF;
  IF p_adda_id IS NULL OR p_driver_id IS NULL OR p_salary_month IS NULL
     OR NOT pg_catalog.isfinite(p_salary_month)
     OR p_salary_month<>pg_catalog.date_trunc('month',p_salary_month)::date THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='DRIVER_MONTHLY_SALARY_MONTH_REQUIRED';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.addas adda_row WHERE adda_row.id=p_adda_id) THEN
    RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='DRIVER_MONTHLY_SALARY_ADDA_NOT_FOUND';
  END IF;
  IF NOT public.is_super_admin()
     AND (role_name NOT IN ('adda_admin','operator')
       OR p_adda_id IS DISTINCT FROM public.current_user_adda_id()) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_MONTHLY_SALARY_ADDA_FORBIDDEN';
  END IF;

  SELECT driver.id,driver.adda_id,driver.monthly_salary
  INTO driver_row FROM public.drivers driver
  WHERE driver.id=p_driver_id AND driver.adda_id=p_adda_id FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='DRIVER_MONTHLY_SALARY_DRIVER_NOT_FOUND';
  END IF;
  month_start:=p_salary_month;
  month_end:=(p_salary_month+INTERVAL '1 month - 1 day')::date;
  salary_window_end:=LEAST(month_end,(month_start+29));

  -- Validate every candidate source in the calendar month before using only
  -- the fixed 30-date salary window. Invalid tenant/source links fail closed.
  IF EXISTS (
    SELECT 1 FROM public.loadings loading_row
    LEFT JOIN public.vehicles vehicle_row ON vehicle_row.id=loading_row.vehicle_id
    LEFT JOIN public.bookings booking_row ON booking_row.id=loading_row.booking_id
    WHERE loading_row.driver_id=p_driver_id
      AND loading_row.loading_date BETWEEN month_start AND month_end
      AND (vehicle_row.id IS NULL OR vehicle_row.adda_id IS DISTINCT FROM p_adda_id
        OR (loading_row.booking_id IS NOT NULL
          AND booking_row.adda_id IS DISTINCT FROM p_adda_id))
  ) OR EXISTS (
    SELECT 1 FROM public.manual_voucher_details detail_row
    LEFT JOIN public.expenses expense_row ON expense_row.id=detail_row.voucher_id
    LEFT JOIN public.vehicles vehicle_row ON vehicle_row.id=detail_row.vehicle_id
    WHERE detail_row.driver_id=p_driver_id AND detail_row.status='finalized'
      AND ((detail_row.departure_date IS NULL AND detail_row.arrival_date IS NULL
          AND detail_row.voucher_date BETWEEN month_start AND month_end)
        OR (detail_row.departure_date IS NOT NULL AND detail_row.departure_date<=month_end
          AND COALESCE(detail_row.arrival_date,detail_row.departure_date)>=month_start)
        OR (detail_row.arrival_date IS NOT NULL
          AND COALESCE(detail_row.departure_date,detail_row.arrival_date)<=month_end
          AND detail_row.arrival_date>=month_start))
      AND expense_row.archived_at IS NULL
      AND (detail_row.adda_id IS DISTINCT FROM p_adda_id
        OR vehicle_row.adda_id IS DISTINCT FROM p_adda_id
        OR expense_row.id IS NULL OR expense_row.voucher_source IS DISTINCT FROM 'manual'
        OR ((detail_row.departure_date IS NULL)
          IS DISTINCT FROM (detail_row.arrival_date IS NULL)))
  ) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_MONTHLY_SALARY_SOURCE_TENANT_INTEGRITY_FAILED';
  END IF;

  WITH duty_source AS (
    SELECT loading_row.loading_date AS duty_date,loading_row.vehicle_id
    FROM public.loadings loading_row
    JOIN public.vehicles vehicle_row ON vehicle_row.id=loading_row.vehicle_id
    LEFT JOIN public.bookings booking_row ON booking_row.id=loading_row.booking_id
    WHERE loading_row.driver_id=p_driver_id
      AND loading_row.loading_date BETWEEN month_start AND salary_window_end
      AND vehicle_row.adda_id=p_adda_id
      AND (loading_row.booking_id IS NULL OR booking_row.adda_id=p_adda_id)
    UNION ALL
    SELECT generated_day.day::date AS duty_date,detail_row.vehicle_id
    FROM public.manual_voucher_details detail_row
    JOIN public.expenses expense_row ON expense_row.id=detail_row.voucher_id
    CROSS JOIN LATERAL pg_catalog.generate_series(
      GREATEST(CASE WHEN detail_row.departure_date IS NULL AND detail_row.arrival_date IS NULL
        THEN detail_row.voucher_date ELSE detail_row.departure_date END,month_start)::timestamp without time zone,
      LEAST(CASE WHEN detail_row.departure_date IS NULL AND detail_row.arrival_date IS NULL
        THEN detail_row.voucher_date ELSE detail_row.arrival_date END,salary_window_end)::timestamp without time zone,
      INTERVAL '1 day'
    ) generated_day(day)
    WHERE detail_row.driver_id=p_driver_id AND detail_row.adda_id=p_adda_id
      AND detail_row.status='finalized' AND expense_row.voucher_source='manual'
      AND expense_row.archived_at IS NULL
      AND generated_day.day::date BETWEEN month_start AND salary_window_end
  ), vehicle_days AS (
    SELECT DISTINCT duty_date,vehicle_id FROM duty_source WHERE duty_date IS NOT NULL
  ), per_day AS (
    SELECT duty_date,vehicle_id,
      pg_catalog.count(*) OVER(PARTITION BY duty_date) AS vehicle_count
    FROM vehicle_days
  ), duty_weights AS (
    SELECT vehicle_id,pg_catalog.sum(1::numeric/vehicle_count) AS duty_day_weight
    FROM per_day GROUP BY vehicle_id
  ), day_set AS (
    SELECT DISTINCT duty_date FROM vehicle_days
  ), leave_day_rows AS (
    SELECT leave_row.id AS leave_id,leave_row.leave_type,leave_row.approval_status,
      leave_row.vehicle_id AS saved_vehicle_id,leave_row.reviewed_at,leave_row.created_at,
      generated_day.day::date AS leave_date
    FROM public.driver_salary_leave_periods leave_row
    CROSS JOIN LATERAL pg_catalog.generate_series(
      GREATEST(leave_row.start_date,month_start)::timestamp without time zone,
      LEAST(leave_row.end_date,salary_window_end)::timestamp without time zone,
      INTERVAL '1 day'
    ) generated_day(day)
    WHERE leave_row.driver_id=p_driver_id AND leave_row.adda_id=p_adda_id
      AND leave_row.start_date<=salary_window_end AND leave_row.end_date>=month_start
  ), approved_leave_choice AS (
    SELECT DISTINCT ON (leave_date) leave_id,leave_type,saved_vehicle_id,leave_date
    FROM leave_day_rows WHERE approval_status='approved'
    ORDER BY leave_date,reviewed_at DESC NULLS LAST,created_at DESC,leave_id DESC
  ), approved_leave_resolved AS (
    SELECT leave_row.leave_id,leave_row.leave_type,leave_row.leave_date,
      COALESCE(leave_row.saved_vehicle_id,
        CASE WHEN assignment_row.vehicle_count=1 THEN assignment_row.vehicle_id ELSE NULL END
      ) AS resolved_vehicle_id
    FROM approved_leave_choice leave_row
    LEFT JOIN LATERAL (
      SELECT (pg_catalog.array_agg(DISTINCT assignment.vehicle_id
        ORDER BY assignment.vehicle_id))[1] AS vehicle_id,
        pg_catalog.count(DISTINCT assignment.vehicle_id)::integer AS vehicle_count
      FROM public.driver_vehicle_assignments assignment
      WHERE assignment.adda_id=p_adda_id AND assignment.driver_id=p_driver_id
        AND assignment.start_date<=leave_row.leave_date
        AND (assignment.end_date IS NULL OR assignment.end_date>=leave_row.leave_date)
    ) assignment_row ON true
  ), paid_leave_rows AS (
    SELECT leave_row.leave_id,leave_row.leave_type,leave_row.leave_date,
      leave_row.resolved_vehicle_id
    FROM approved_leave_resolved leave_row
    WHERE NOT EXISTS (SELECT 1 FROM day_set duty_row
      WHERE duty_row.duty_date=leave_row.leave_date)
  ), unpaid_leave_rows AS (
    SELECT DISTINCT leave_row.leave_date
    FROM leave_day_rows leave_row
    WHERE leave_row.approval_status IN ('pending','rejected')
      AND NOT EXISTS (SELECT 1 FROM day_set duty_row
        WHERE duty_row.duty_date=leave_row.leave_date)
      AND NOT EXISTS (SELECT 1 FROM approved_leave_resolved paid_row
        WHERE paid_row.leave_date=leave_row.leave_date)
  ), paid_leave_weights AS (
    SELECT resolved_vehicle_id AS vehicle_id,
      pg_catalog.count(*)::numeric AS paid_leave_day_weight
    FROM paid_leave_rows WHERE resolved_vehicle_id IS NOT NULL
    GROUP BY resolved_vehicle_id
  ), vehicle_weights AS (
    SELECT COALESCE(duty.vehicle_id,leave_row.vehicle_id) AS vehicle_id,
      COALESCE(duty.duty_day_weight,0) AS duty_day_weight,
      COALESCE(leave_row.paid_leave_day_weight,0) AS paid_leave_day_weight
    FROM duty_weights duty FULL OUTER JOIN paid_leave_weights leave_row
      ON leave_row.vehicle_id=duty.vehicle_id
  )
  SELECT
    (SELECT pg_catalog.count(*)::integer FROM day_set),
    (SELECT pg_catalog.count(*)::integer FROM paid_leave_rows),
    (SELECT pg_catalog.count(*)::integer FROM paid_leave_rows WHERE leave_type='personal'),
    (SELECT pg_catalog.count(*)::integer FROM paid_leave_rows WHERE leave_type='adda'),
    (SELECT pg_catalog.count(*)::integer FROM unpaid_leave_rows),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.to_char(duty_date,'YYYY-MM-DD')
      ORDER BY duty_date) FROM day_set),'[]'::jsonb),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.to_char(leave_date,'YYYY-MM-DD')
      ORDER BY leave_date) FROM paid_leave_rows),'[]'::jsonb),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'vehicle_id',vehicle_id,'duty_day_weight',duty_day_weight,
      'paid_leave_day_weight',paid_leave_day_weight,
      'weight',duty_day_weight+paid_leave_day_weight) ORDER BY vehicle_id)
      FROM vehicle_weights WHERE duty_day_weight+paid_leave_day_weight>0),'[]'::jsonb),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'leave_id',leave_id,'leave_date',pg_catalog.to_char(leave_date,'YYYY-MM-DD'),
      'leave_type',leave_type) ORDER BY leave_date,leave_id)
      FROM paid_leave_rows WHERE resolved_vehicle_id IS NULL),'[]'::jsonb)
  INTO duty_days,paid_leave_days,personal_leave_days,adda_leave_days,unpaid_leave_days,
    duty_dates,paid_dates,vehicle_weights,unresolved_leave_dates;

  SELECT run_row.id,run_row.payable_days,run_row.basic_salary,run_row.net_payable
  INTO existing_run_id,existing_payable_days,existing_basic_salary,existing_net_payable
  FROM public.driver_salary_runs run_row
  WHERE run_row.driver_id=p_driver_id AND run_row.salary_month=p_salary_month;

  RETURN pg_catalog.jsonb_build_object(
    'adda_id',p_adda_id,'driver_id',p_driver_id,'salary_month',month_start,
    'period_start',month_start,'period_end',month_end,'monthly_rate',driver_row.monthly_salary,
    'duty_days',duty_days,'paid_leave_days',paid_leave_days,
    'paid_personal_leave_days',personal_leave_days,'paid_adda_leave_days',adda_leave_days,
    'unpaid_leave_days',unpaid_leave_days,'auto_payable_days',duty_days+paid_leave_days,
    'prorated_basic',CASE WHEN driver_row.monthly_salary IS NULL THEN NULL
      ELSE pg_catalog.round(driver_row.monthly_salary*(duty_days+paid_leave_days)/30,2) END,
    'duty_dates',duty_dates,'paid_leave_dates',paid_dates,
    'vehicle_allocations',vehicle_weights,
    'unresolved_paid_leave_dates',unresolved_leave_dates,
    'existing_run_id',existing_run_id,'existing_payable_days',existing_payable_days,
    'existing_basic_salary',existing_basic_salary,'existing_net_payable',existing_net_payable
  );
END
$function$;

DO $postconditions$
DECLARE
  snapshot_oid oid := 'public.ut_driver_monthly_salary_snapshot(uuid,uuid,date)'::pg_catalog.regprocedure;
  snapshot_source text;
BEGIN
  SELECT procedure_row.prosrc INTO snapshot_source FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid=snapshot_oid;

  IF snapshot_source NOT ILIKE '%loading_row.loading_date BETWEEN month_start AND salary_window_end%'
     OR snapshot_source NOT ILIKE '%detail_row.status=''finalized''%'
     OR snapshot_source NOT ILIKE '%generated_day.day::date BETWEEN month_start AND salary_window_end%'
     OR snapshot_source NOT ILIKE '%SELECT DISTINCT duty_date,vehicle_id FROM duty_source%'
     OR snapshot_source NOT ILIKE '%COALESCE(leave_row.saved_vehicle_id%'
     OR snapshot_source ILIKE '%assignment_vehicle_days%'
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc current_row
         JOIN pg_temp.driver_monthly_activity_snapshot before_row
           ON before_row.function_oid=current_row.oid
         WHERE current_row.proowner IS NOT DISTINCT FROM before_row.proowner
           AND current_row.proacl IS NOT DISTINCT FROM before_row.proacl
           AND current_row.proconfig IS NOT DISTINCT FROM before_row.proconfig
           AND current_row.prosecdef IS NOT DISTINCT FROM before_row.prosecdef)<>3
     OR (SELECT before_row.preview_source_hash
         FROM pg_temp.driver_monthly_activity_snapshot before_row
         WHERE before_row.function_oid='public.get_driver_monthly_salary_preview(uuid,uuid,date)'::pg_catalog.regprocedure)
        IS DISTINCT FROM
        (SELECT pg_catalog.md5(current_row.prosrc) FROM pg_catalog.pg_proc current_row
         WHERE current_row.oid='public.get_driver_monthly_salary_preview(uuid,uuid,date)'::pg_catalog.regprocedure)
     OR (SELECT before_row.generate_source_hash
         FROM pg_temp.driver_monthly_activity_snapshot before_row
         WHERE before_row.function_oid='public.generate_driver_monthly_salary(uuid,uuid,date,numeric,numeric,numeric,numeric,numeric,text)'::pg_catalog.regprocedure)
        IS DISTINCT FROM
        (SELECT pg_catalog.md5(current_row.prosrc) FROM pg_catalog.pg_proc current_row
         WHERE current_row.oid='public.generate_driver_monthly_salary(uuid,uuid,date,numeric,numeric,numeric,numeric,numeric,text)'::pg_catalog.regprocedure) THEN
    RAISE EXCEPTION 'DRIVER_MONTHLY_ACTIVITY_DUTY_DATES_POSTCONDITION_FAILED';
  END IF;
END
$postconditions$;

COMMIT;
