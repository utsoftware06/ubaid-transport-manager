-- Forward-only correction: monthly payroll is based on Driver-to-Vehicle assignment history.
-- Full months are capped at 30 payable calendar days; Loading/Voucher activity is not required.
BEGIN;
CREATE OR REPLACE FUNCTION public.ut_driver_monthly_salary_snapshot(p_adda_id uuid,p_driver_id uuid,p_salary_month date)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE actor_id uuid:=auth.uid(); role_name text:=public.current_user_role(); driver_row record;
  month_start date; month_end date; duty_days integer; paid_leave_days integer; personal_leave_days integer;
  adda_leave_days integer; unpaid_leave_days integer;
  duty_dates jsonb; paid_dates jsonb; vehicle_weights jsonb; unresolved_leave_dates jsonb;
  existing_run_id uuid; existing_payable_days integer;
  existing_basic_salary numeric; existing_net_payable numeric;
BEGIN
  IF actor_id IS NULL OR role_name NOT IN ('super_admin','adda_admin','operator')
     OR NOT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=actor_id AND p.is_active=true) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_MONTHLY_SALARY_NOT_AUTHORIZED';
  END IF;
  IF p_adda_id IS NULL OR p_driver_id IS NULL OR p_salary_month IS NULL
     OR NOT pg_catalog.isfinite(p_salary_month) OR p_salary_month<>pg_catalog.date_trunc('month',p_salary_month)::date THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='DRIVER_MONTHLY_SALARY_MONTH_REQUIRED';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.addas a WHERE a.id=p_adda_id) THEN
    RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='DRIVER_MONTHLY_SALARY_ADDA_NOT_FOUND';
  END IF;
  IF NOT public.is_super_admin() AND (role_name<>'adda_admin' AND role_name<>'operator' OR p_adda_id IS DISTINCT FROM public.current_user_adda_id()) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_MONTHLY_SALARY_ADDA_FORBIDDEN';
  END IF;
  SELECT d.id,d.adda_id,d.monthly_salary INTO driver_row FROM public.drivers d
  WHERE d.id=p_driver_id AND d.adda_id=p_adda_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='DRIVER_MONTHLY_SALARY_DRIVER_NOT_FOUND'; END IF;
  month_start:=p_salary_month; month_end:=(p_salary_month+INTERVAL '1 month - 1 day')::date;

  WITH assignment_vehicle_days AS (
    SELECT generated.day::date AS assigned_date,a.vehicle_id
    FROM public.driver_vehicle_assignments a
    CROSS JOIN LATERAL pg_catalog.generate_series(
      GREATEST(a.start_date,month_start)::timestamp without time zone,
      LEAST(COALESCE(a.end_date,month_end),month_end,(month_start+29))::timestamp without time zone,
      INTERVAL '1 day'
    ) generated(day)
    JOIN public.vehicles v ON v.id=a.vehicle_id AND v.adda_id=p_adda_id
    WHERE a.driver_id=p_driver_id AND a.adda_id=p_adda_id
      AND a.start_date<=LEAST(month_end,month_start+29) AND COALESCE(a.end_date,month_end)>=month_start
  ), leave_day_rows AS (
    SELECT l.id AS leave_id,l.leave_type,l.approval_status,l.vehicle_id AS saved_vehicle_id,
      l.reviewed_at,l.created_at,generated.day::date AS leave_date
    FROM public.driver_salary_leave_periods l
    CROSS JOIN LATERAL pg_catalog.generate_series(
      GREATEST(l.start_date,month_start)::timestamp without time zone,
      LEAST(l.end_date,month_end,(month_start+29))::timestamp without time zone,INTERVAL '1 day'
    ) generated(day)
    WHERE l.driver_id=p_driver_id AND l.adda_id=p_adda_id
      AND l.start_date<=LEAST(month_end,month_start+29) AND l.end_date>=month_start
  ), approved_leave_choice AS (
    SELECT DISTINCT ON(leave_date) leave_id,leave_type,saved_vehicle_id,leave_date
    FROM leave_day_rows WHERE approval_status='approved'
    ORDER BY leave_date,reviewed_at DESC NULLS LAST,created_at DESC,leave_id DESC
  ), approved_leave_resolved AS (
    SELECT leave.leave_id,leave.leave_type,leave.leave_date,
      COALESCE(leave.saved_vehicle_id,
        CASE WHEN assignment.vehicle_count=1 THEN assignment.vehicle_id ELSE NULL END) AS resolved_vehicle_id
    FROM approved_leave_choice leave
    LEFT JOIN LATERAL (
      SELECT (pg_catalog.array_agg(DISTINCT assignment_row.vehicle_id ORDER BY assignment_row.vehicle_id))[1] AS vehicle_id,
        pg_catalog.count(DISTINCT assignment_row.vehicle_id)::integer AS vehicle_count
      FROM public.driver_vehicle_assignments assignment_row
      WHERE assignment_row.adda_id=p_adda_id AND assignment_row.driver_id=p_driver_id
        AND assignment_row.start_date<=leave.leave_date
        AND (assignment_row.end_date IS NULL OR assignment_row.end_date>=leave.leave_date)
    ) assignment ON true
  ), unpaid_leave_rows AS (
    SELECT DISTINCT leave.leave_date
    FROM leave_day_rows leave
    WHERE leave.approval_status IN('pending','rejected')
      AND EXISTS(SELECT 1 FROM assignment_vehicle_days assigned WHERE assigned.assigned_date=leave.leave_date)
      AND NOT EXISTS(SELECT 1 FROM approved_leave_resolved paid WHERE paid.leave_date=leave.leave_date)
  ), salary_day_vehicle_raw AS (
    -- Normal assigned days are payable even without Loading or Voucher activity.
    SELECT assigned.assigned_date AS salary_date,assigned.vehicle_id,'duty'::text AS day_type
    FROM assignment_vehicle_days assigned
    WHERE NOT EXISTS(SELECT 1 FROM leave_day_rows leave WHERE leave.leave_date=assigned.assigned_date)
    UNION ALL
    -- Approved leave remains paid; explicit leave vehicle takes precedence.
    SELECT leave.leave_date,leave.resolved_vehicle_id,'leave'::text
    FROM approved_leave_resolved leave
    WHERE leave.resolved_vehicle_id IS NOT NULL
  ), salary_dates_ranked AS (
    SELECT salary_date,pg_catalog.row_number() OVER(ORDER BY salary_date) AS salary_day_number
    FROM (SELECT DISTINCT salary_date FROM salary_day_vehicle_raw) dates
  ), salary_day_vehicle AS (
    SELECT DISTINCT raw.salary_date,raw.vehicle_id,raw.day_type
    FROM salary_day_vehicle_raw raw
    JOIN salary_dates_ranked ranked ON ranked.salary_date=raw.salary_date
    WHERE ranked.salary_day_number<=CASE WHEN (month_end-month_start+1)>30 THEN 30 ELSE 31 END
  ), day_totals AS (
    SELECT
      (SELECT pg_catalog.count(DISTINCT assigned_date)::integer FROM assignment_vehicle_days) AS assigned_calendar_days,
      (SELECT pg_catalog.count(DISTINCT salary_date)::integer FROM salary_day_vehicle WHERE day_type='duty') AS regular_salary_dates,
      (SELECT pg_catalog.count(DISTINCT salary_date)::integer FROM salary_day_vehicle WHERE day_type='leave') AS paid_leave_dates,
      (SELECT pg_catalog.count(*)::integer FROM unpaid_leave_rows) AS unpaid_dates
  ), target_days AS (
    SELECT CASE
      WHEN assigned_calendar_days=LEAST((month_end-month_start+1),30)
        THEN GREATEST(30-unpaid_dates,0)
      ELSE LEAST(regular_salary_dates+paid_leave_dates,30)
    END AS payable_days,
    regular_salary_dates,paid_leave_dates
    FROM day_totals
  ), per_day AS (
    SELECT salary_date,vehicle_id,day_type,
      pg_catalog.count(*) OVER(PARTITION BY salary_date) AS vehicle_count
    FROM (SELECT DISTINCT salary_date,vehicle_id,day_type FROM salary_day_vehicle) unique_days
  ), duty_weights AS (
    SELECT per_day.vehicle_id,
      pg_catalog.sum(1::numeric/per_day.vehicle_count) *
        CASE WHEN target.regular_salary_dates=0 THEN 0
          ELSE GREATEST(target.payable_days-target.paid_leave_dates,0)::numeric/target.regular_salary_dates END AS duty_day_weight
    FROM per_day CROSS JOIN target_days target
    WHERE per_day.day_type='duty' GROUP BY per_day.vehicle_id,target.payable_days,target.paid_leave_dates,target.regular_salary_dates
  ), paid_leave_weights AS (
    SELECT per_day.vehicle_id,
      pg_catalog.sum(1::numeric/per_day.vehicle_count) *
        CASE WHEN target.paid_leave_dates=0 THEN 0
          ELSE LEAST(target.payable_days,target.paid_leave_dates)::numeric/target.paid_leave_dates END AS paid_leave_day_weight
    FROM per_day CROSS JOIN target_days target
    WHERE per_day.day_type='leave' GROUP BY per_day.vehicle_id,target.payable_days,target.paid_leave_dates
  ), vehicle_weights AS (
    SELECT COALESCE(duty.vehicle_id,leave.vehicle_id) AS vehicle_id,
      COALESCE(duty.duty_day_weight,0) AS duty_day_weight,
      COALESCE(leave.paid_leave_day_weight,0) AS paid_leave_day_weight
    FROM duty_weights duty FULL OUTER JOIN paid_leave_weights leave ON leave.vehicle_id=duty.vehicle_id
  ), selected_duty_dates AS (
    SELECT DISTINCT salary_date FROM salary_day_vehicle WHERE day_type='duty'
  ), selected_paid_leave_dates AS (
    SELECT DISTINCT salary_date FROM salary_day_vehicle WHERE day_type='leave'
  ), selected_paid_leave_rows AS (
    SELECT DISTINCT ON(leave.leave_date) leave.leave_id,leave.leave_type,leave.leave_date,leave.resolved_vehicle_id
    FROM approved_leave_resolved leave
    JOIN selected_paid_leave_dates selected ON selected.salary_date=leave.leave_date
    ORDER BY leave.leave_date,leave.leave_id
  )
  SELECT
    GREATEST((SELECT payable_days FROM target_days)-(SELECT pg_catalog.count(*)::integer FROM selected_paid_leave_rows),0),
    (SELECT pg_catalog.count(*)::integer FROM selected_paid_leave_rows),
    (SELECT pg_catalog.count(*)::integer FROM selected_paid_leave_rows WHERE leave_type='personal'),
    (SELECT pg_catalog.count(*)::integer FROM selected_paid_leave_rows WHERE leave_type='adda'),
    (SELECT pg_catalog.count(*)::integer FROM unpaid_leave_rows),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.to_char(salary_date,'YYYY-MM-DD') ORDER BY salary_date) FROM selected_duty_dates),'[]'::jsonb),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.to_char(leave_date,'YYYY-MM-DD') ORDER BY leave_date) FROM selected_paid_leave_rows),'[]'::jsonb),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('vehicle_id',vehicle_id,
      'duty_day_weight',duty_day_weight,'paid_leave_day_weight',paid_leave_day_weight,
      'weight',duty_day_weight+paid_leave_day_weight) ORDER BY vehicle_id)
      FROM vehicle_weights WHERE duty_day_weight+paid_leave_day_weight>0),'[]'::jsonb),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('leave_id',leave_id,
      'leave_date',pg_catalog.to_char(leave_date,'YYYY-MM-DD'),'leave_type',leave_type) ORDER BY leave_date,leave_id)
      FROM approved_leave_resolved leave WHERE resolved_vehicle_id IS NULL),'[]'::jsonb)
  INTO duty_days,paid_leave_days,personal_leave_days,adda_leave_days,unpaid_leave_days,duty_dates,paid_dates,vehicle_weights,unresolved_leave_dates;
  SELECT r.id,r.payable_days,r.basic_salary,r.net_payable INTO existing_run_id,existing_payable_days,existing_basic_salary,existing_net_payable
  FROM public.driver_salary_runs r WHERE r.driver_id=p_driver_id AND r.salary_month=p_salary_month;
  RETURN pg_catalog.jsonb_build_object(
    'adda_id',p_adda_id,'driver_id',p_driver_id,'salary_month',month_start,'period_start',month_start,'period_end',month_end,
    'monthly_rate',driver_row.monthly_salary,'duty_days',duty_days,'paid_leave_days',paid_leave_days,
    'paid_personal_leave_days',personal_leave_days,'paid_adda_leave_days',adda_leave_days,
    'unpaid_leave_days',unpaid_leave_days,'auto_payable_days',duty_days+paid_leave_days,
    'prorated_basic',CASE WHEN driver_row.monthly_salary IS NULL THEN NULL ELSE pg_catalog.round(driver_row.monthly_salary*(duty_days+paid_leave_days)/30,2) END,
    'duty_dates',duty_dates,'paid_leave_dates',paid_dates,'vehicle_allocations',vehicle_weights,
    'unresolved_paid_leave_dates',unresolved_leave_dates,
    'existing_run_id',existing_run_id,'existing_payable_days',existing_payable_days,
    'existing_basic_salary',existing_basic_salary,'existing_net_payable',existing_net_payable
  );
END
$function$;
REVOKE ALL ON FUNCTION public.ut_driver_monthly_salary_snapshot(uuid,uuid,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.ut_driver_monthly_salary_snapshot(uuid,uuid,date) TO authenticated;
COMMIT;
