BEGIN;

DO $preconditions$
BEGIN
  IF pg_catalog.to_regclass('public.drivers') IS NULL
     OR pg_catalog.to_regclass('public.driver_earnings') IS NULL
     OR pg_catalog.to_regclass('public.driver_payments') IS NULL
     OR pg_catalog.to_regclass('public.driver_payment_allocations') IS NULL
     OR pg_catalog.to_regclass('public.voucher_driver_earnings') IS NULL
     OR pg_catalog.to_regclass('public.driver_vehicle_assignments') IS NULL
     OR pg_catalog.to_regclass('public.loadings') IS NULL
     OR pg_catalog.to_regclass('public.bookings') IS NULL
     OR pg_catalog.to_regclass('public.vehicles') IS NULL
     OR pg_catalog.to_regclass('public.manual_voucher_details') IS NULL
     OR pg_catalog.to_regclass('public.expenses') IS NULL
     OR pg_catalog.to_regclass('public.profiles') IS NULL
     OR pg_catalog.to_regclass('public.addas') IS NULL THEN
    RAISE EXCEPTION 'DRIVER_MONTHLY_SALARY_REQUIRED_RELATION_MISSING';
  END IF;
  IF pg_catalog.to_regprocedure('public.current_user_role()') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_adda_id()') IS NULL
     OR pg_catalog.to_regprocedure('public.is_super_admin()') IS NULL
     OR pg_catalog.to_regprocedure('public.rebuild_driver_accounting(uuid)') IS NULL
     OR pg_catalog.to_regprocedure('public.save_driver_payment(bigint,uuid,date,numeric,numeric,text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'DRIVER_MONTHLY_SALARY_REQUIRED_FUNCTION_MISSING';
  END IF;
  IF EXISTS (
    SELECT 1 FROM (VALUES
      ('loadings','id','int8'),('loadings','booking_id','uuid'),('loadings','driver_id','uuid'),
      ('loadings','vehicle_id','uuid'),('loadings','loading_date','date'),
      ('bookings','id','uuid'),('bookings','adda_id','uuid'),
      ('vehicles','id','uuid'),('vehicles','adda_id','uuid'),
      ('manual_voucher_details','voucher_id','int8'),('manual_voucher_details','adda_id','uuid'),
      ('manual_voucher_details','driver_id','uuid'),('manual_voucher_details','vehicle_id','uuid'),
      ('manual_voucher_details','voucher_date','date'),('manual_voucher_details','departure_date','date'),
      ('manual_voucher_details','arrival_date','date'),('manual_voucher_details','status','text'),
      ('driver_vehicle_assignments','adda_id','uuid'),('driver_vehicle_assignments','driver_id','uuid'),
      ('driver_vehicle_assignments','vehicle_id','uuid'),('driver_vehicle_assignments','start_date','date'),
      ('driver_vehicle_assignments','end_date','date'),
      ('expenses','id','int8'),('expenses','voucher_source','text'),('expenses','archived_at','timestamptz'),
      ('profiles','id','uuid'),('profiles','is_active','bool'),('drivers','id','uuid'),('drivers','adda_id','uuid'),
      ('driver_earnings','paid_amount','numeric'),('driver_earnings','payment_status','text'),
      ('driver_earnings','updated_at','timestamptz')
    ) AS expected(table_name,column_name,expected_type)
    LEFT JOIN information_schema.columns actual
      ON actual.table_schema='public' AND actual.table_name=expected.table_name
     AND actual.column_name=expected.column_name AND actual.udt_name=expected.expected_type
    WHERE actual.column_name IS NULL
  ) THEN RAISE EXCEPTION 'DRIVER_MONTHLY_SALARY_SOURCE_CONTRACT_MISMATCH'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_index i
    WHERE i.indrelid='public.drivers'::pg_catalog.regclass AND i.indisunique AND i.indisvalid AND i.indisready
      AND (SELECT pg_catalog.array_agg(a.attname ORDER BY key_row.ordinality)
        FROM pg_catalog.unnest(i.indkey::smallint[]) WITH ORDINALITY AS key_row(attnum,ordinality)
        JOIN pg_catalog.pg_attribute a ON a.attrelid=i.indrelid AND a.attnum=key_row.attnum
        WHERE key_row.ordinality<=i.indnkeyatts) = ARRAY['id','adda_id']::name[]
  ) THEN RAISE EXCEPTION 'DRIVER_MONTHLY_SALARY_DRIVER_TENANT_KEY_MISSING'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_index i
    WHERE i.indrelid='public.vehicles'::pg_catalog.regclass AND i.indisunique AND i.indisvalid AND i.indisready
      AND (SELECT pg_catalog.array_agg(a.attname ORDER BY key_row.ordinality)
        FROM pg_catalog.unnest(i.indkey::smallint[]) WITH ORDINALITY AS key_row(attnum,ordinality)
        JOIN pg_catalog.pg_attribute a ON a.attrelid=i.indrelid AND a.attnum=key_row.attnum
        WHERE key_row.ordinality<=i.indnkeyatts) = ARRAY['id','adda_id']::name[]
  ) THEN RAISE EXCEPTION 'DRIVER_MONTHLY_SALARY_VEHICLE_TENANT_KEY_MISSING'; END IF;
  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute a
    WHERE a.attrelid='public.drivers'::pg_catalog.regclass AND a.attname='monthly_salary'
      AND a.attnum>0 AND NOT a.attisdropped
  ) OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute a
    WHERE a.attrelid='public.driver_earnings'::pg_catalog.regclass
      AND a.attname IN ('salary_run_id','salary_allocation_weight')
      AND a.attnum>0 AND NOT a.attisdropped
  ) OR pg_catalog.to_regclass('public.driver_salary_runs') IS NOT NULL
     OR pg_catalog.to_regclass('public.driver_salary_run_vehicles') IS NOT NULL
     OR pg_catalog.to_regclass('public.driver_salary_leave_periods') IS NOT NULL
     OR pg_catalog.to_regclass('public.driver_salary_day_audits') IS NOT NULL
     OR pg_catalog.to_regclass('public.driver_payment_request_keys') IS NOT NULL THEN
    RAISE EXCEPTION 'DRIVER_MONTHLY_SALARY_CONFLICTING_PARTIAL_DEPLOYMENT';
  END IF;
END
$preconditions$;

ALTER TABLE public.drivers ADD COLUMN monthly_salary numeric(14,2);
ALTER TABLE public.drivers ADD CONSTRAINT drivers_monthly_salary_check
  CHECK (monthly_salary IS NULL OR (monthly_salary::text NOT IN ('NaN','Infinity','-Infinity') AND monthly_salary>=0));
COMMENT ON COLUMN public.drivers.monthly_salary IS 'Saved monthly Driver salary rate; prorated using the fixed 30-day payroll basis.';

CREATE FUNCTION public.ut_protect_driver_monthly_salary()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $function$
DECLARE actor_id uuid:=auth.uid(); actor_role text:=public.current_user_role();
BEGIN
  IF TG_OP='UPDATE' AND NEW.monthly_salary IS NOT DISTINCT FROM OLD.monthly_salary THEN RETURN NEW; END IF;
  IF TG_OP='INSERT' AND NEW.monthly_salary IS NULL THEN RETURN NEW; END IF;
  IF actor_id IS NOT NULL THEN
    IF actor_role NOT IN ('super_admin','adda_admin')
       OR NOT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=actor_id AND p.is_active=true)
       OR (NOT public.is_super_admin() AND NEW.adda_id IS DISTINCT FROM public.current_user_adda_id()) THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_MONTHLY_SALARY_RATE_ADMIN_ONLY';
    END IF;
  END IF;
  IF NEW.monthly_salary IS NOT NULL
     AND (NEW.monthly_salary::text IN ('NaN','Infinity','-Infinity') OR NEW.monthly_salary<0) THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='DRIVER_MONTHLY_SALARY_RATE_INVALID';
  END IF;
  RETURN NEW;
END
$function$;
CREATE TRIGGER drivers_monthly_salary_admin_guard
BEFORE INSERT OR UPDATE OF monthly_salary ON public.drivers
FOR EACH ROW EXECUTE FUNCTION public.ut_protect_driver_monthly_salary();

CREATE TABLE public.driver_salary_runs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), adda_id uuid NOT NULL, driver_id uuid NOT NULL,
  salary_month date NOT NULL, period_start date NOT NULL, period_end date NOT NULL,
  monthly_salary_rate numeric(14,2) NOT NULL CHECK(monthly_salary_rate::text NOT IN ('NaN','Infinity','-Infinity') AND monthly_salary_rate>=0),
  duty_days integer NOT NULL CHECK(duty_days>=0), paid_leave_days integer NOT NULL CHECK(paid_leave_days>=0),
  paid_personal_leave_days integer NOT NULL DEFAULT 0 CHECK(paid_personal_leave_days>=0),
  paid_adda_leave_days integer NOT NULL DEFAULT 0 CHECK(paid_adda_leave_days>=0),
  unpaid_leave_days integer NOT NULL DEFAULT 0 CHECK(unpaid_leave_days>=0),
  auto_payable_days integer NOT NULL CHECK(auto_payable_days>=0), payable_days integer NOT NULL CHECK(payable_days>=0),
  basic_salary numeric(14,2) NOT NULL CHECK(basic_salary::text NOT IN ('NaN','Infinity','-Infinity') AND basic_salary>=0),
  trip_pay numeric(14,2) NOT NULL DEFAULT 0 CHECK(trip_pay::text NOT IN ('NaN','Infinity','-Infinity') AND trip_pay>=0),
  bonus_allowance numeric(14,2) NOT NULL DEFAULT 0 CHECK(bonus_allowance::text NOT IN ('NaN','Infinity','-Infinity') AND bonus_allowance>=0),
  other_earnings numeric(14,2) NOT NULL DEFAULT 0 CHECK(other_earnings::text NOT IN ('NaN','Infinity','-Infinity') AND other_earnings>=0),
  deduction_fine numeric(14,2) NOT NULL DEFAULT 0 CHECK(deduction_fine::text NOT IN ('NaN','Infinity','-Infinity') AND deduction_fine>=0),
  advance_adjusted numeric(14,2) NOT NULL DEFAULT 0 CHECK(advance_adjusted::text NOT IN ('NaN','Infinity','-Infinity') AND advance_adjusted>=0),
  earned_before_deductions numeric(14,2) NOT NULL CHECK(earned_before_deductions::text NOT IN ('NaN','Infinity','-Infinity') AND earned_before_deductions>=0),
  gross_expense numeric(14,2) NOT NULL CHECK(gross_expense::text NOT IN ('NaN','Infinity','-Infinity') AND gross_expense>=0),
  net_payable numeric(14,2) NOT NULL CHECK(net_payable::text NOT IN ('NaN','Infinity','-Infinity')),
  request_hash text NOT NULL, remarks text, created_by uuid NOT NULL, created_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid NOT NULL, updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT driver_salary_runs_month_key UNIQUE(driver_id,salary_month),
  CONSTRAINT driver_salary_runs_id_driver_adda_key UNIQUE(id,driver_id,adda_id),
  CONSTRAINT driver_salary_runs_driver_adda_fkey FOREIGN KEY(driver_id,adda_id) REFERENCES public.drivers(id,adda_id) ON DELETE RESTRICT,
  CONSTRAINT driver_salary_runs_adda_fkey FOREIGN KEY(adda_id) REFERENCES public.addas(id) ON DELETE RESTRICT,
  CONSTRAINT driver_salary_runs_created_by_fkey FOREIGN KEY(created_by) REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT driver_salary_runs_updated_by_fkey FOREIGN KEY(updated_by) REFERENCES public.profiles(id) ON DELETE RESTRICT,
  CONSTRAINT driver_salary_runs_period_check CHECK(
    pg_catalog.isfinite(salary_month) AND pg_catalog.isfinite(period_start) AND pg_catalog.isfinite(period_end)
    AND salary_month=pg_catalog.date_trunc('month',salary_month)::date
    AND period_start=salary_month AND period_end=(salary_month+INTERVAL '1 month - 1 day')::date
  ),
  CONSTRAINT driver_salary_runs_formula_check CHECK(
    earned_before_deductions=basic_salary+trip_pay+bonus_allowance+other_earnings
    AND gross_expense=earned_before_deductions-deduction_fine
    AND net_payable=gross_expense-advance_adjusted
  ),
  CONSTRAINT driver_salary_runs_leave_days_check CHECK(
    paid_leave_days=paid_personal_leave_days+paid_adda_leave_days
  )
);
CREATE INDEX driver_salary_runs_adda_month_idx ON public.driver_salary_runs(adda_id,salary_month DESC,driver_id);

CREATE TABLE public.driver_salary_run_vehicles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), adda_id uuid NOT NULL, driver_id uuid NOT NULL,
  salary_run_id uuid NOT NULL, vehicle_id uuid NOT NULL,
  duty_day_weight numeric(14,6) NOT NULL CHECK(duty_day_weight::text NOT IN ('NaN','Infinity','-Infinity') AND duty_day_weight>=0),
  paid_leave_day_weight numeric(14,6) NOT NULL DEFAULT 0
    CHECK(paid_leave_day_weight::text NOT IN ('NaN','Infinity','-Infinity') AND paid_leave_day_weight>=0),
  CONSTRAINT driver_salary_run_vehicles_run_vehicle_key UNIQUE(salary_run_id,vehicle_id),
  CONSTRAINT driver_salary_run_vehicles_run_fkey FOREIGN KEY(salary_run_id,driver_id,adda_id)
    REFERENCES public.driver_salary_runs(id,driver_id,adda_id) ON DELETE RESTRICT,
  CONSTRAINT driver_salary_run_vehicles_vehicle_fkey FOREIGN KEY(vehicle_id,adda_id)
    REFERENCES public.vehicles(id,adda_id) ON DELETE RESTRICT,
  CONSTRAINT driver_salary_run_vehicles_positive_weight_check CHECK(duty_day_weight+paid_leave_day_weight>0)
);
ALTER TABLE public.driver_earnings ALTER COLUMN driver_vehicle_assignment_id DROP NOT NULL;
ALTER TABLE public.driver_earnings ADD COLUMN salary_run_id uuid;
ALTER TABLE public.driver_earnings ADD COLUMN salary_allocation_weight numeric(14,6);
ALTER TABLE public.driver_earnings ADD CONSTRAINT driver_earnings_salary_run_pair_check
  CHECK ((salary_run_id IS NULL AND salary_allocation_weight IS NULL)
      OR (salary_run_id IS NOT NULL AND salary_allocation_weight::text NOT IN ('NaN','Infinity','-Infinity') AND salary_allocation_weight>0));
ALTER TABLE public.driver_earnings ADD CONSTRAINT driver_earnings_monthly_salary_run_type_check
  CHECK (salary_run_id IS NULL OR earning_type='monthly_salary');
ALTER TABLE public.driver_earnings ADD CONSTRAINT driver_earnings_salary_run_fkey
  FOREIGN KEY(salary_run_id,driver_id,adda_id) REFERENCES public.driver_salary_runs(id,driver_id,adda_id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX driver_earnings_salary_run_vehicle_uidx
  ON public.driver_earnings(salary_run_id,vehicle_id) WHERE salary_run_id IS NOT NULL;

CREATE TABLE public.driver_salary_day_audits (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), adda_id uuid NOT NULL, driver_id uuid NOT NULL, salary_run_id uuid NOT NULL,
  previous_days integer NOT NULL CHECK(previous_days>=0), updated_days integer NOT NULL CHECK(updated_days>=0),
  reason text NOT NULL CHECK(pg_catalog.length(pg_catalog.btrim(reason))>0), actor_id uuid NOT NULL REFERENCES public.profiles(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT driver_salary_day_audits_run_fkey FOREIGN KEY(salary_run_id,driver_id,adda_id)
    REFERENCES public.driver_salary_runs(id,driver_id,adda_id) ON DELETE RESTRICT
);
CREATE INDEX driver_salary_day_audits_run_idx ON public.driver_salary_day_audits(salary_run_id,created_at,id);

CREATE TABLE public.driver_salary_leave_periods (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), adda_id uuid NOT NULL, driver_id uuid NOT NULL, vehicle_id uuid,
  leave_type text NOT NULL CHECK(leave_type IN ('personal','adda')),
  start_date date NOT NULL, end_date date NOT NULL,
  approval_status text NOT NULL CHECK(approval_status IN ('pending','approved','rejected')),
  reason text NOT NULL CHECK(pg_catalog.length(pg_catalog.btrim(reason))>0), remarks text,
  created_by uuid NOT NULL REFERENCES public.profiles(id), created_at timestamptz NOT NULL DEFAULT now(),
  reviewed_by uuid REFERENCES public.profiles(id), reviewed_at timestamptz,
  vehicle_assigned_by uuid REFERENCES public.profiles(id), vehicle_assigned_at timestamptz,
  CONSTRAINT driver_salary_leave_periods_driver_adda_fkey FOREIGN KEY(driver_id,adda_id) REFERENCES public.drivers(id,adda_id) ON DELETE RESTRICT,
  CONSTRAINT driver_salary_leave_periods_adda_fkey FOREIGN KEY(adda_id) REFERENCES public.addas(id) ON DELETE RESTRICT,
  CONSTRAINT driver_salary_leave_periods_vehicle_adda_fkey FOREIGN KEY(vehicle_id,adda_id)
    REFERENCES public.vehicles(id,adda_id) ON DELETE RESTRICT,
  CONSTRAINT driver_salary_leave_periods_vehicle_audit_check CHECK(
    (vehicle_assigned_by IS NULL AND vehicle_assigned_at IS NULL)
    OR (vehicle_assigned_by IS NOT NULL AND vehicle_assigned_at IS NOT NULL AND vehicle_id IS NOT NULL)
  ),
  CONSTRAINT driver_salary_leave_periods_review_check CHECK(
    (approval_status='pending' AND reviewed_by IS NULL AND reviewed_at IS NULL)
    OR (approval_status IN ('approved','rejected') AND reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL)
  ),
  CONSTRAINT driver_salary_leave_periods_dates_check CHECK(
    pg_catalog.isfinite(start_date) AND pg_catalog.isfinite(end_date) AND start_date<=end_date
  )
);
CREATE INDEX driver_salary_leave_periods_driver_dates_idx
  ON public.driver_salary_leave_periods(adda_id,driver_id,start_date,end_date,approval_status);
CREATE INDEX driver_salary_leave_periods_vehicle_idx
  ON public.driver_salary_leave_periods(adda_id,vehicle_id,driver_id,start_date,end_date)
  WHERE vehicle_id IS NOT NULL;

CREATE TABLE public.driver_payment_request_keys (
  adda_id uuid NOT NULL, request_id uuid NOT NULL, driver_id uuid NOT NULL, payment_id bigint NOT NULL,
  request_hash text NOT NULL, actor_id uuid NOT NULL REFERENCES public.profiles(id), created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(adda_id,request_id),
  CONSTRAINT driver_payment_request_keys_driver_adda_fkey FOREIGN KEY(driver_id,adda_id) REFERENCES public.drivers(id,adda_id) ON DELETE RESTRICT
);

CREATE FUNCTION public.ut_protect_driver_salary_records()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $function$
BEGIN
  IF COALESCE(pg_catalog.current_setting('ut.driver_salary_sync',true),'')<>'on' THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_SALARY_RECORDS_REQUIRE_PROTECTED_RPC';
  END IF;
  RETURN CASE WHEN TG_OP='DELETE' THEN OLD ELSE NEW END;
END
$function$;
CREATE TRIGGER driver_salary_runs_protect BEFORE INSERT OR UPDATE OR DELETE ON public.driver_salary_runs
FOR EACH ROW EXECUTE FUNCTION public.ut_protect_driver_salary_records();
CREATE TRIGGER driver_salary_run_vehicles_protect BEFORE INSERT OR UPDATE OR DELETE ON public.driver_salary_run_vehicles
FOR EACH ROW EXECUTE FUNCTION public.ut_protect_driver_salary_records();
CREATE TRIGGER driver_salary_day_audits_protect BEFORE INSERT OR UPDATE OR DELETE ON public.driver_salary_day_audits
FOR EACH ROW EXECUTE FUNCTION public.ut_protect_driver_salary_records();
CREATE TRIGGER driver_salary_leave_periods_protect BEFORE INSERT OR UPDATE OR DELETE ON public.driver_salary_leave_periods
FOR EACH ROW EXECUTE FUNCTION public.ut_protect_driver_salary_records();
CREATE TRIGGER driver_payment_request_keys_protect BEFORE INSERT OR UPDATE OR DELETE ON public.driver_payment_request_keys
FOR EACH ROW EXECUTE FUNCTION public.ut_protect_driver_salary_records();

CREATE FUNCTION public.ut_protect_driver_salary_earning_rows()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $function$
BEGIN
  IF TG_OP='INSERT' THEN
    IF (NEW.earning_type='monthly_salary' OR NEW.salary_run_id IS NOT NULL)
       AND (NEW.salary_run_id IS NULL OR COALESCE(pg_catalog.current_setting('ut.driver_salary_sync',true),'')<>'on') THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MONTHLY_DRIVER_SALARY_REQUIRES_PROTECTED_RUN';
    END IF;
    RETURN NEW;
  END IF;
  IF TG_OP='DELETE' AND OLD.salary_run_id IS NOT NULL
     AND COALESCE(pg_catalog.current_setting('ut.driver_salary_sync',true),'')<>'on' THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MONTHLY_DRIVER_SALARY_RUN_ROW_LOCKED';
  END IF;
  IF TG_OP='UPDATE' AND NEW.salary_run_id IS NOT NULL
     AND COALESCE(pg_catalog.current_setting('ut.driver_salary_sync',true),'')<>'on' THEN
    IF OLD.salary_run_id IS NOT NULL
       AND COALESCE(pg_catalog.current_setting('ut.driver_accounting_sync',true),'')='on'
       AND NEW.id IS NOT DISTINCT FROM OLD.id
       AND NEW.adda_id IS NOT DISTINCT FROM OLD.adda_id
       AND NEW.driver_id IS NOT DISTINCT FROM OLD.driver_id
       AND NEW.vehicle_id IS NOT DISTINCT FROM OLD.vehicle_id
       AND NEW.driver_vehicle_assignment_id IS NOT DISTINCT FROM OLD.driver_vehicle_assignment_id
       AND NEW.salary_date IS NOT DISTINCT FROM OLD.salary_date
       AND NEW.salary_month IS NOT DISTINCT FROM OLD.salary_month
       AND NEW.period_start IS NOT DISTINCT FROM OLD.period_start
       AND NEW.period_end IS NOT DISTINCT FROM OLD.period_end
       AND NEW.earning_type IS NOT DISTINCT FROM OLD.earning_type
       AND NEW.basic_salary IS NOT DISTINCT FROM OLD.basic_salary
       AND NEW.trip_pay IS NOT DISTINCT FROM OLD.trip_pay
       AND NEW.bonus_allowance IS NOT DISTINCT FROM OLD.bonus_allowance
       AND NEW.other_earnings IS NOT DISTINCT FROM OLD.other_earnings
       AND NEW.deduction_fine IS NOT DISTINCT FROM OLD.deduction_fine
       AND NEW.earned_before_deductions IS NOT DISTINCT FROM OLD.earned_before_deductions
       AND NEW.gross_expense IS NOT DISTINCT FROM OLD.gross_expense
       AND NEW.advance_adjusted IS NOT DISTINCT FROM OLD.advance_adjusted
       AND NEW.net_payable IS NOT DISTINCT FROM OLD.net_payable
       AND NEW.remarks IS NOT DISTINCT FROM OLD.remarks
       AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at
       AND NEW.salary_run_id IS NOT DISTINCT FROM OLD.salary_run_id
       AND NEW.salary_allocation_weight IS NOT DISTINCT FROM OLD.salary_allocation_weight THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MONTHLY_DRIVER_SALARY_REQUIRES_PROTECTED_RUN';
  END IF;
  RETURN NEW;
END
$function$;
CREATE TRIGGER driver_earnings_monthly_salary_guard
BEFORE INSERT OR UPDATE OR DELETE ON public.driver_earnings
FOR EACH ROW EXECUTE FUNCTION public.ut_protect_driver_salary_earning_rows();
-- The legacy save_driver_earning RPC remains for non-monthly earnings. Its caller
-- is the non-monthly branch in DriverSalaryAccount; this trigger rejects legacy
-- monthly_salary inserts, which must use generate_driver_monthly_salary.

CREATE FUNCTION public.ut_driver_monthly_salary_snapshot(p_adda_id uuid,p_driver_id uuid,p_salary_month date)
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

  IF EXISTS(
    SELECT 1 FROM public.loadings l
    LEFT JOIN public.vehicles v ON v.id=l.vehicle_id
    LEFT JOIN public.bookings b ON b.id=l.booking_id
    WHERE l.driver_id=p_driver_id AND l.loading_date BETWEEN month_start AND month_end
      AND (v.id IS NULL OR v.adda_id IS DISTINCT FROM p_adda_id
        OR (l.booking_id IS NOT NULL AND b.adda_id IS DISTINCT FROM p_adda_id))
  ) OR EXISTS(
    SELECT 1 FROM public.manual_voucher_details m
    LEFT JOIN public.expenses e ON e.id=m.voucher_id
    LEFT JOIN public.vehicles v ON v.id=m.vehicle_id
    WHERE m.driver_id=p_driver_id AND m.status='finalized'
      AND ((m.departure_date IS NULL AND m.arrival_date IS NULL AND m.voucher_date BETWEEN month_start AND month_end)
        OR (m.departure_date IS NOT NULL AND m.departure_date<=month_end AND COALESCE(m.arrival_date,m.departure_date)>=month_start)
        OR (m.arrival_date IS NOT NULL AND COALESCE(m.departure_date,m.arrival_date)<=month_end AND m.arrival_date>=month_start))
      AND e.archived_at IS NULL
      AND (m.adda_id IS DISTINCT FROM p_adda_id OR v.adda_id IS DISTINCT FROM p_adda_id
        OR e.id IS NULL OR e.voucher_source IS DISTINCT FROM 'manual'
        OR ((m.departure_date IS NULL) IS DISTINCT FROM (m.arrival_date IS NULL)))
  ) THEN RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_MONTHLY_SALARY_SOURCE_TENANT_INTEGRITY_FAILED'; END IF;

  WITH duty_source AS (
    SELECT l.loading_date AS duty_date,l.vehicle_id
    FROM public.loadings l JOIN public.vehicles v ON v.id=l.vehicle_id
    LEFT JOIN public.bookings b ON b.id=l.booking_id
    WHERE l.driver_id=p_driver_id AND l.loading_date BETWEEN month_start AND month_end
      AND v.adda_id=p_adda_id AND (l.booking_id IS NULL OR b.adda_id=p_adda_id)
    UNION ALL
    SELECT generated.day::date,m.vehicle_id
    FROM public.manual_voucher_details m JOIN public.expenses e ON e.id=m.voucher_id
    CROSS JOIN LATERAL pg_catalog.generate_series(
      CASE WHEN m.departure_date IS NULL AND m.arrival_date IS NULL THEN m.voucher_date ELSE m.departure_date END::timestamp without time zone,
      CASE WHEN m.departure_date IS NULL AND m.arrival_date IS NULL THEN m.voucher_date ELSE m.arrival_date END::timestamp without time zone,
      INTERVAL '1 day'
    ) generated(day)
    WHERE m.driver_id=p_driver_id AND m.adda_id=p_adda_id AND m.status='finalized'
      AND e.voucher_source='manual' AND e.archived_at IS NULL
      AND generated.day::date BETWEEN month_start AND month_end
  ), vehicle_days AS (
    SELECT DISTINCT duty_date,vehicle_id FROM duty_source WHERE duty_date IS NOT NULL
  ), per_day AS (
    SELECT duty_date,vehicle_id,pg_catalog.count(*) OVER(PARTITION BY duty_date) AS vehicle_count FROM vehicle_days
  ), duty_weights AS (
    SELECT vehicle_id,pg_catalog.sum(1::numeric/vehicle_count) AS duty_day_weight FROM per_day GROUP BY vehicle_id
  ), day_set AS (
    SELECT DISTINCT duty_date FROM vehicle_days
  ), leave_day_rows AS (
    SELECT l.id AS leave_id,l.leave_type,l.approval_status,l.vehicle_id AS saved_vehicle_id,
      l.reviewed_at,l.created_at,generated.day::date AS leave_date
    FROM public.driver_salary_leave_periods l
    CROSS JOIN LATERAL pg_catalog.generate_series(
      GREATEST(l.start_date,month_start)::timestamp without time zone,
      LEAST(l.end_date,month_end)::timestamp without time zone,INTERVAL '1 day'
    ) generated(day)
    WHERE l.driver_id=p_driver_id AND l.adda_id=p_adda_id
      AND l.start_date<=month_end AND l.end_date>=month_start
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
  ), paid_leave_rows AS (
    SELECT leave.leave_id,leave.leave_type,leave.leave_date,leave.resolved_vehicle_id
    FROM approved_leave_resolved leave
    WHERE NOT EXISTS(SELECT 1 FROM day_set duty WHERE duty.duty_date=leave.leave_date)
  ), unpaid_leave_rows AS (
    SELECT DISTINCT leave.leave_date
    FROM leave_day_rows leave
    WHERE leave.approval_status IN('pending','rejected')
      AND NOT EXISTS(SELECT 1 FROM day_set duty WHERE duty.duty_date=leave.leave_date)
      AND NOT EXISTS(SELECT 1 FROM approved_leave_resolved paid WHERE paid.leave_date=leave.leave_date)
  ), paid_leave_weights AS (
    SELECT resolved_vehicle_id AS vehicle_id,pg_catalog.count(*)::numeric AS paid_leave_day_weight
    FROM paid_leave_rows WHERE resolved_vehicle_id IS NOT NULL GROUP BY resolved_vehicle_id
  ), vehicle_weights AS (
    SELECT COALESCE(duty.vehicle_id,leave.vehicle_id) AS vehicle_id,
      COALESCE(duty.duty_day_weight,0) AS duty_day_weight,
      COALESCE(leave.paid_leave_day_weight,0) AS paid_leave_day_weight
    FROM duty_weights duty FULL OUTER JOIN paid_leave_weights leave ON leave.vehicle_id=duty.vehicle_id
  )
  SELECT
    (SELECT pg_catalog.count(*)::integer FROM day_set),
    (SELECT pg_catalog.count(*)::integer FROM paid_leave_rows),
    (SELECT pg_catalog.count(*)::integer FROM paid_leave_rows WHERE leave_type='personal'),
    (SELECT pg_catalog.count(*)::integer FROM paid_leave_rows WHERE leave_type='adda'),
    (SELECT pg_catalog.count(*)::integer FROM unpaid_leave_rows),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.to_char(duty_date,'YYYY-MM-DD') ORDER BY duty_date) FROM day_set),'[]'::jsonb),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.to_char(leave_date,'YYYY-MM-DD') ORDER BY leave_date) FROM paid_leave_rows),'[]'::jsonb),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('vehicle_id',vehicle_id,
      'duty_day_weight',duty_day_weight,'paid_leave_day_weight',paid_leave_day_weight,
      'weight',duty_day_weight+paid_leave_day_weight) ORDER BY vehicle_id)
      FROM vehicle_weights WHERE duty_day_weight+paid_leave_day_weight>0),'[]'::jsonb),
    COALESCE((SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('leave_id',leave_id,
      'leave_date',pg_catalog.to_char(leave_date,'YYYY-MM-DD'),'leave_type',leave_type) ORDER BY leave_date,leave_id)
      FROM paid_leave_rows WHERE resolved_vehicle_id IS NULL),'[]'::jsonb)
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

CREATE FUNCTION public.get_driver_monthly_salary_preview(p_adda_id uuid,p_driver_id uuid,p_salary_month date)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
BEGIN
  RETURN public.ut_driver_monthly_salary_snapshot(p_adda_id,p_driver_id,p_salary_month);
END
$function$;

CREATE FUNCTION public.ut_write_driver_salary_allocations(p_salary_run_id uuid,p_insert_rows boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
  DECLARE run_row public.driver_salary_runs%ROWTYPE; vehicle_row record; earning_row record; item_count integer; item_no integer;
  total_weight numeric; total_duty_weight numeric; total_paid_leave_weight numeric; source_day_count integer;
  last_duty_vehicle_id uuid; last_paid_leave_vehicle_id uuid;
  duty_basic_total numeric; paid_leave_basic_total numeric;
  allocated_duty_basic numeric:=0; allocated_paid_leave_basic numeric:=0;
  allocated_trip numeric:=0; allocated_bonus numeric:=0; allocated_other numeric:=0;
  allocated_fine numeric:=0; allocated_advance numeric:=0;
  row_duty_basic numeric; row_paid_leave_basic numeric; row_basic numeric;
  row_trip numeric; row_bonus numeric; row_other numeric; row_fine numeric; row_advance numeric;
  row_earned numeric; row_gross numeric; row_net numeric; remaining_fine numeric; extra_fine numeric; target_earning uuid;
BEGIN
  SELECT r.* INTO run_row FROM public.driver_salary_runs r WHERE r.id=p_salary_run_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='DRIVER_SALARY_RUN_NOT_FOUND'; END IF;
  SELECT pg_catalog.count(*)::integer,pg_catalog.sum(v.duty_day_weight),pg_catalog.sum(v.paid_leave_day_weight),
    pg_catalog.sum(v.duty_day_weight+v.paid_leave_day_weight),
    (pg_catalog.array_agg(v.vehicle_id ORDER BY v.vehicle_id DESC) FILTER(WHERE v.duty_day_weight>0))[1],
    (pg_catalog.array_agg(v.vehicle_id ORDER BY v.vehicle_id DESC) FILTER(WHERE v.paid_leave_day_weight>0))[1]
    INTO item_count,total_duty_weight,total_paid_leave_weight,total_weight,last_duty_vehicle_id,last_paid_leave_vehicle_id
  FROM public.driver_salary_run_vehicles v WHERE v.salary_run_id=p_salary_run_id;
  IF item_count=0 OR total_weight<=0 THEN RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_NO_VEHICLE_ALLOCATION_TO_POST'; END IF;
  -- Stored per-vehicle weights use scale 6; allow only sub-cent numeric precision drift.
  IF pg_catalog.abs(COALESCE(total_duty_weight,0)-run_row.duty_days)>0.005
     OR pg_catalog.abs(COALESCE(total_paid_leave_weight,0)-run_row.paid_leave_days)>0.005 THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_DAY_WEIGHT_CONTRACT_MISMATCH';
  END IF;
  IF COALESCE(total_duty_weight,0)<=0
     AND run_row.trip_pay+run_row.bonus_allowance+run_row.other_earnings>0 THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_DUTY_COMPONENTS_REQUIRE_DUTY';
  END IF;
  source_day_count:=run_row.duty_days+run_row.paid_leave_days;
  IF source_day_count<=0 THEN RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_SOURCE_DAYS_REQUIRED'; END IF;
  duty_basic_total:=CASE WHEN run_row.duty_days=0 THEN 0
    ELSE pg_catalog.round(run_row.basic_salary*run_row.duty_days/source_day_count,2) END;
  paid_leave_basic_total:=run_row.basic_salary-duty_basic_total;
  PERFORM pg_catalog.set_config('ut.driver_salary_sync','on',true);
  item_no:=0;
  FOR vehicle_row IN SELECT v.*,v.duty_day_weight+v.paid_leave_day_weight AS allocation_weight
    FROM public.driver_salary_run_vehicles v
    WHERE v.salary_run_id=p_salary_run_id ORDER BY v.vehicle_id LOOP
    item_no:=item_no+1;
    row_duty_basic:=0; row_paid_leave_basic:=0;
    IF vehicle_row.duty_day_weight>0 THEN
      IF vehicle_row.vehicle_id=last_duty_vehicle_id THEN
        row_duty_basic:=duty_basic_total-allocated_duty_basic;
      ELSE
        row_duty_basic:=LEAST(pg_catalog.round(duty_basic_total*vehicle_row.duty_day_weight/total_duty_weight,2),
          GREATEST(duty_basic_total-allocated_duty_basic,0));
      END IF;
    END IF;
    IF vehicle_row.paid_leave_day_weight>0 THEN
      IF vehicle_row.vehicle_id=last_paid_leave_vehicle_id THEN
        row_paid_leave_basic:=paid_leave_basic_total-allocated_paid_leave_basic;
      ELSE
        row_paid_leave_basic:=LEAST(pg_catalog.round(paid_leave_basic_total*vehicle_row.paid_leave_day_weight/total_paid_leave_weight,2),
          GREATEST(paid_leave_basic_total-allocated_paid_leave_basic,0));
      END IF;
    END IF;
    row_basic:=row_duty_basic+row_paid_leave_basic;
    IF vehicle_row.duty_day_weight<=0 THEN
      row_trip:=0; row_bonus:=0; row_other:=0;
    ELSE
      IF vehicle_row.vehicle_id=last_duty_vehicle_id THEN
        row_trip:=run_row.trip_pay-allocated_trip; row_bonus:=run_row.bonus_allowance-allocated_bonus;
        row_other:=run_row.other_earnings-allocated_other;
      ELSE
        row_trip:=LEAST(pg_catalog.round(run_row.trip_pay*vehicle_row.duty_day_weight/total_duty_weight,2),GREATEST(run_row.trip_pay-allocated_trip,0));
        row_bonus:=LEAST(pg_catalog.round(run_row.bonus_allowance*vehicle_row.duty_day_weight/total_duty_weight,2),GREATEST(run_row.bonus_allowance-allocated_bonus,0));
        row_other:=LEAST(pg_catalog.round(run_row.other_earnings*vehicle_row.duty_day_weight/total_duty_weight,2),GREATEST(run_row.other_earnings-allocated_other,0));
      END IF;
    END IF;
    IF vehicle_row.vehicle_id=last_duty_vehicle_id THEN allocated_duty_basic:=duty_basic_total;
    ELSE allocated_duty_basic:=allocated_duty_basic+row_duty_basic; END IF;
    IF vehicle_row.vehicle_id=last_paid_leave_vehicle_id THEN allocated_paid_leave_basic:=paid_leave_basic_total;
    ELSE allocated_paid_leave_basic:=allocated_paid_leave_basic+row_paid_leave_basic; END IF;
    allocated_trip:=allocated_trip+row_trip; allocated_bonus:=allocated_bonus+row_bonus;
    allocated_other:=allocated_other+row_other;
    row_advance:=CASE WHEN item_no=item_count THEN run_row.advance_adjusted-allocated_advance
      ELSE LEAST(pg_catalog.round(run_row.advance_adjusted*vehicle_row.allocation_weight/total_weight,2),
        GREATEST(run_row.advance_adjusted-allocated_advance,0)) END;
    allocated_advance:=allocated_advance+row_advance;
    row_earned:=row_basic+row_trip+row_bonus+row_other;
    remaining_fine:=GREATEST(run_row.deduction_fine-allocated_fine,0);
    row_fine:=CASE WHEN run_row.earned_before_deductions<=0 THEN 0 ELSE
      LEAST(pg_catalog.round(run_row.deduction_fine*row_earned/run_row.earned_before_deductions,2),remaining_fine,row_earned) END;
    allocated_fine:=allocated_fine+row_fine;
    row_gross:=row_earned-row_fine; row_net:=row_gross-row_advance;
    IF p_insert_rows THEN
      INSERT INTO public.driver_earnings(
        adda_id,driver_id,vehicle_id,driver_vehicle_assignment_id,salary_date,salary_month,period_start,period_end,earning_type,
        basic_salary,trip_pay,bonus_allowance,other_earnings,deduction_fine,earned_before_deductions,gross_expense,
        advance_adjusted,net_payable,remaining_amount,payment_status,remarks,salary_run_id,salary_allocation_weight
      ) VALUES(
        run_row.adda_id,run_row.driver_id,vehicle_row.vehicle_id,NULL,run_row.period_end,run_row.salary_month,
        run_row.period_start,run_row.period_end,'monthly_salary',row_basic,row_trip,row_bonus,row_other,row_fine,row_earned,row_gross,
        row_advance,row_net,GREATEST(row_net,0),CASE WHEN row_net<0 THEN 'recoverable' WHEN row_net=0 THEN 'paid' ELSE 'unpaid' END,
        run_row.remarks,run_row.id,vehicle_row.allocation_weight
      ) RETURNING id INTO target_earning;
    ELSE
      UPDATE public.driver_earnings e SET
        basic_salary=row_basic,trip_pay=row_trip,bonus_allowance=row_bonus,other_earnings=row_other,deduction_fine=row_fine,
        earned_before_deductions=row_earned,gross_expense=row_gross,advance_adjusted=row_advance,net_payable=row_net,
        remaining_amount=GREATEST(row_net,0),payment_status=CASE WHEN row_net<0 THEN 'recoverable' WHEN row_net=0 THEN 'paid' ELSE 'unpaid' END,
        updated_at=pg_catalog.now()
      WHERE e.salary_run_id=run_row.id AND e.vehicle_id=vehicle_row.vehicle_id RETURNING e.id INTO target_earning;
      IF target_earning IS NULL THEN RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_RUN_ALLOCATION_MISSING'; END IF;
    END IF;
  END LOOP;
  remaining_fine:=GREATEST(run_row.deduction_fine-allocated_fine,0);
  IF remaining_fine>0 THEN
    FOR earning_row IN SELECT e.id,e.earned_before_deductions,e.deduction_fine,e.gross_expense,e.net_payable,e.advance_adjusted
      FROM public.driver_earnings e WHERE e.salary_run_id=run_row.id
      ORDER BY e.salary_allocation_weight DESC,e.vehicle_id FOR UPDATE LOOP
      extra_fine:=LEAST(remaining_fine,GREATEST(earning_row.gross_expense,0));
      IF extra_fine>0 THEN
        UPDATE public.driver_earnings e SET deduction_fine=earning_row.deduction_fine+extra_fine,
          gross_expense=earning_row.gross_expense-extra_fine,net_payable=earning_row.net_payable-extra_fine,
          remaining_amount=GREATEST(earning_row.net_payable-extra_fine,0),
          payment_status=CASE WHEN earning_row.net_payable-extra_fine<0 THEN 'recoverable'
            WHEN earning_row.net_payable-extra_fine=0 THEN 'paid' ELSE 'unpaid' END,updated_at=pg_catalog.now()
        WHERE e.id=earning_row.id;
        remaining_fine:=remaining_fine-extra_fine;
      END IF;
      EXIT WHEN remaining_fine<=0;
    END LOOP;
  END IF;
  IF remaining_fine>0 THEN RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_DEDUCTION_ALLOCATION_FAILED'; END IF;
END
$function$;

CREATE FUNCTION public.generate_driver_monthly_salary(
  p_adda_id uuid,p_driver_id uuid,p_salary_month date,p_trip_pay numeric,p_bonus_allowance numeric,
  p_other_earnings numeric,p_deduction_fine numeric,p_advance_adjusted numeric,p_remarks text
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE actor_id uuid:=auth.uid(); role_name text:=public.current_user_role(); snapshot jsonb; run_id uuid;
  request_hash text; existing_request_hash text; monthly_rate numeric; payable_days integer; duty_days integer;
  paid_leave_days integer; personal_leave_days integer; adda_leave_days integer; unpaid_leave_days integer;
  basic_amount numeric; earned_amount numeric; gross_amount numeric; net_amount numeric;
  allocation jsonb; allocation_row jsonb; unresolved_leave_dates jsonb;
BEGIN
  IF actor_id IS NULL OR role_name NOT IN('super_admin','adda_admin','operator')
     OR NOT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=actor_id AND p.is_active=true) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_MONTHLY_SALARY_NOT_AUTHORIZED';
  END IF;
  IF EXISTS(SELECT 1 FROM unnest(ARRAY[COALESCE(p_trip_pay,0),COALESCE(p_bonus_allowance,0),COALESCE(p_other_earnings,0),COALESCE(p_deduction_fine,0),COALESCE(p_advance_adjusted,0)]) amount(value)
    WHERE value<0 OR value::text IN('NaN','Infinity','-Infinity')) THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='DRIVER_MONTHLY_SALARY_COMPONENT_INVALID';
  END IF;
  IF p_adda_id IS NULL OR p_driver_id IS NULL OR p_salary_month IS NULL
     OR NOT pg_catalog.isfinite(p_salary_month) OR p_salary_month<>pg_catalog.date_trunc('month',p_salary_month)::date THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='DRIVER_MONTHLY_SALARY_MONTH_REQUIRED';
  END IF;
  IF NOT public.is_super_admin() AND (role_name NOT IN('adda_admin','operator')
      OR p_adda_id IS DISTINCT FROM public.current_user_adda_id()) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_MONTHLY_SALARY_ADDA_FORBIDDEN';
  END IF;
  request_hash:=pg_catalog.md5(pg_catalog.jsonb_build_object(
    'adda_id',p_adda_id,'driver_id',p_driver_id,'salary_month',p_salary_month,'trip_pay',COALESCE(p_trip_pay,0),
    'bonus_allowance',COALESCE(p_bonus_allowance,0),'other_earnings',COALESCE(p_other_earnings,0),
    'deduction_fine',COALESCE(p_deduction_fine,0),'advance_adjusted',COALESCE(p_advance_adjusted,0),
    'remarks',NULLIF(pg_catalog.btrim(COALESCE(p_remarks,'')),'')
  )::text);
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_driver_id::text||':'||p_salary_month::text,81207001));
  PERFORM 1 FROM public.drivers d WHERE d.id=p_driver_id AND d.adda_id=p_adda_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='DRIVER_MONTHLY_SALARY_DRIVER_NOT_FOUND'; END IF;
  SELECT r.id,r.request_hash INTO run_id,existing_request_hash FROM public.driver_salary_runs r
  WHERE r.driver_id=p_driver_id AND r.salary_month=p_salary_month;
  IF run_id IS NOT NULL THEN
    IF existing_request_hash IS DISTINCT FROM request_hash THEN
      RAISE EXCEPTION USING ERRCODE='23505',MESSAGE='DRIVER_MONTHLY_SALARY_PERIOD_ALREADY_GENERATED_DIFFERENT_REQUEST';
    END IF;
    RETURN run_id;
  END IF;
  IF EXISTS(SELECT 1 FROM public.driver_earnings e WHERE e.driver_id=p_driver_id AND e.salary_month=p_salary_month
      AND e.earning_type='monthly_salary' AND e.salary_run_id IS NULL) THEN
    RAISE EXCEPTION USING ERRCODE='23505',MESSAGE='DRIVER_MONTHLY_SALARY_LEGACY_PERIOD_EXISTS';
  END IF;
  snapshot:=public.ut_driver_monthly_salary_snapshot(p_adda_id,p_driver_id,p_salary_month);
  monthly_rate:=NULLIF(snapshot->>'monthly_rate','')::numeric;
  IF monthly_rate IS NULL THEN RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_MONTHLY_SALARY_RATE_NOT_CONFIGURED'; END IF;
  payable_days:=(snapshot->>'auto_payable_days')::integer; duty_days:=(snapshot->>'duty_days')::integer;
  paid_leave_days:=(snapshot->>'paid_leave_days')::integer;
  personal_leave_days:=(snapshot->>'paid_personal_leave_days')::integer;
  adda_leave_days:=(snapshot->>'paid_adda_leave_days')::integer;
  unpaid_leave_days:=(snapshot->>'unpaid_leave_days')::integer;
  allocation:=snapshot->'vehicle_allocations';
  unresolved_leave_dates:=snapshot->'unresolved_paid_leave_dates';
  IF pg_catalog.jsonb_array_length(unresolved_leave_dates)>0 THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_MONTHLY_SALARY_LEAVE_VEHICLE_UNRESOLVED';
  END IF;
  IF pg_catalog.jsonb_array_length(allocation)=0 THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_MONTHLY_SALARY_NO_VEHICLE_ALLOCATION';
  END IF;
  basic_amount:=pg_catalog.round(monthly_rate*payable_days/30,2);
  earned_amount:=basic_amount+COALESCE(p_trip_pay,0)+COALESCE(p_bonus_allowance,0)+COALESCE(p_other_earnings,0);
  IF COALESCE(p_deduction_fine,0)>earned_amount THEN RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_MONTHLY_SALARY_DEDUCTION_EXCEEDS_EARNINGS'; END IF;
  gross_amount:=earned_amount-COALESCE(p_deduction_fine,0); net_amount:=gross_amount-COALESCE(p_advance_adjusted,0);
  PERFORM pg_catalog.set_config('ut.driver_salary_sync','on',true);
  INSERT INTO public.driver_salary_runs(
    adda_id,driver_id,salary_month,period_start,period_end,monthly_salary_rate,duty_days,paid_leave_days,
    paid_personal_leave_days,paid_adda_leave_days,unpaid_leave_days,auto_payable_days,payable_days,
    basic_salary,trip_pay,bonus_allowance,other_earnings,deduction_fine,advance_adjusted,earned_before_deductions,gross_expense,net_payable,
    request_hash,remarks,created_by,updated_by
  ) VALUES(
    p_adda_id,p_driver_id,p_salary_month,p_salary_month,(p_salary_month+INTERVAL '1 month - 1 day')::date,monthly_rate,duty_days,paid_leave_days,
    personal_leave_days,adda_leave_days,unpaid_leave_days,payable_days,payable_days,basic_amount,COALESCE(p_trip_pay,0),COALESCE(p_bonus_allowance,0),COALESCE(p_other_earnings,0),
    COALESCE(p_deduction_fine,0),COALESCE(p_advance_adjusted,0),earned_amount,gross_amount,net_amount,request_hash,
    NULLIF(pg_catalog.btrim(COALESCE(p_remarks,'')),''),actor_id,actor_id
  ) RETURNING id INTO run_id;
  FOR allocation_row IN SELECT value FROM pg_catalog.jsonb_array_elements(allocation) LOOP
    INSERT INTO public.driver_salary_run_vehicles(adda_id,driver_id,salary_run_id,vehicle_id,duty_day_weight,paid_leave_day_weight)
    VALUES(p_adda_id,p_driver_id,run_id,(allocation_row->>'vehicle_id')::uuid,
      (allocation_row->>'duty_day_weight')::numeric,(allocation_row->>'paid_leave_day_weight')::numeric);
  END LOOP;
  PERFORM public.ut_write_driver_salary_allocations(run_id,true);
  PERFORM public.rebuild_driver_accounting(p_driver_id);
  RETURN run_id;
END
$function$;

CREATE FUNCTION public.update_driver_salary_payable_days(p_adda_id uuid,p_salary_run_id uuid,p_payable_days integer,p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE actor_id uuid:=auth.uid(); role_name text:=public.current_user_role(); run_row public.driver_salary_runs%ROWTYPE;
  run_driver_id uuid; new_basic numeric;
BEGIN
  IF actor_id IS NULL OR role_name NOT IN('super_admin','adda_admin')
     OR NOT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=actor_id AND p.is_active=true) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_MONTHLY_SALARY_DAY_EDIT_ADMIN_ONLY';
  END IF;
  IF p_adda_id IS NULL OR p_salary_run_id IS NULL OR p_payable_days IS NULL OR p_payable_days<0
     OR NULLIF(pg_catalog.btrim(COALESCE(p_reason,'')),'') IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='DRIVER_MONTHLY_SALARY_DAY_EDIT_INPUT_REQUIRED';
  END IF;
  IF NOT public.is_super_admin() AND p_adda_id IS DISTINCT FROM public.current_user_adda_id() THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_MONTHLY_SALARY_ADDA_FORBIDDEN';
  END IF;
  SELECT r.driver_id INTO run_driver_id FROM public.driver_salary_runs r
  WHERE r.id=p_salary_run_id AND r.adda_id=p_adda_id;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='DRIVER_SALARY_RUN_NOT_FOUND'; END IF;
  PERFORM 1 FROM public.drivers d WHERE d.id=run_driver_id AND d.adda_id=p_adda_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='DRIVER_MONTHLY_SALARY_DRIVER_NOT_FOUND'; END IF;
  SELECT r.* INTO run_row FROM public.driver_salary_runs r WHERE r.id=p_salary_run_id AND r.adda_id=p_adda_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='DRIVER_SALARY_RUN_NOT_FOUND'; END IF;
  IF EXISTS(SELECT 1 FROM public.driver_earnings e JOIN public.voucher_driver_earnings link ON link.driver_earning_id=e.id WHERE e.salary_run_id=p_salary_run_id) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_MONTHLY_SALARY_VOUCHER_LINKED_DAY_EDIT_LOCKED';
  END IF;
  new_basic:=pg_catalog.round(run_row.monthly_salary_rate*p_payable_days/30,2);
  IF run_row.deduction_fine>new_basic+run_row.trip_pay+run_row.bonus_allowance+run_row.other_earnings THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_MONTHLY_SALARY_DEDUCTION_EXCEEDS_EARNINGS';
  END IF;
  PERFORM pg_catalog.set_config('ut.driver_salary_sync','on',true);
  INSERT INTO public.driver_salary_day_audits(adda_id,driver_id,salary_run_id,previous_days,updated_days,reason,actor_id)
  VALUES(run_row.adda_id,run_row.driver_id,run_row.id,run_row.payable_days,p_payable_days,pg_catalog.btrim(p_reason),actor_id);
  UPDATE public.driver_salary_runs AS existing_run SET payable_days=p_payable_days,basic_salary=new_basic,
    earned_before_deductions=new_basic+existing_run.trip_pay+existing_run.bonus_allowance+existing_run.other_earnings,
    gross_expense=new_basic+existing_run.trip_pay+existing_run.bonus_allowance+existing_run.other_earnings-existing_run.deduction_fine,
    net_payable=new_basic+existing_run.trip_pay+existing_run.bonus_allowance+existing_run.other_earnings
      -existing_run.deduction_fine-existing_run.advance_adjusted,
    updated_by=actor_id,updated_at=pg_catalog.now() WHERE existing_run.id=run_row.id;
  PERFORM public.ut_write_driver_salary_allocations(run_row.id,false);
  PERFORM public.rebuild_driver_accounting(run_row.driver_id);
END
$function$;

CREATE FUNCTION public.save_driver_salary_leave_period(
  p_adda_id uuid,p_driver_id uuid,p_leave_type text,p_start_date date,p_end_date date,
  p_approval_status text,p_reason text,p_remarks text,p_vehicle_id uuid
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE actor_id uuid:=auth.uid(); role_name text:=public.current_user_role(); leave_id uuid;
BEGIN
  IF actor_id IS NULL OR role_name NOT IN('super_admin','adda_admin')
     OR NOT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=actor_id AND p.is_active=true) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_SALARY_LEAVE_ADMIN_ONLY';
  END IF;
  IF p_adda_id IS NULL OR p_driver_id IS NULL OR p_leave_type NOT IN('personal','adda')
     OR p_approval_status NOT IN('pending','approved','rejected') OR p_start_date IS NULL OR p_end_date IS NULL
     OR p_end_date<p_start_date OR NULLIF(pg_catalog.btrim(COALESCE(p_reason,'')),'') IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='DRIVER_SALARY_LEAVE_INPUT_INVALID';
  END IF;
  IF NOT public.is_super_admin() AND p_adda_id IS DISTINCT FROM public.current_user_adda_id() THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_MONTHLY_SALARY_ADDA_FORBIDDEN';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.drivers d WHERE d.id=p_driver_id AND d.adda_id=p_adda_id FOR SHARE) THEN
    RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='DRIVER_MONTHLY_SALARY_DRIVER_NOT_FOUND';
  END IF;
  IF p_vehicle_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.vehicles v WHERE v.id=p_vehicle_id AND v.adda_id=p_adda_id) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_SALARY_LEAVE_VEHICLE_ADDA_FORBIDDEN';
  END IF;
  IF p_approval_status='approved' AND p_vehicle_id IS NULL AND EXISTS(
    SELECT 1 FROM pg_catalog.generate_series(p_start_date::timestamp without time zone,p_end_date::timestamp without time zone,INTERVAL '1 day') leave_day(day)
    WHERE (SELECT pg_catalog.count(DISTINCT assignment_row.vehicle_id)
      FROM public.driver_vehicle_assignments assignment_row
      WHERE assignment_row.adda_id=p_adda_id AND assignment_row.driver_id=p_driver_id
        AND assignment_row.start_date<=leave_day.day::date
        AND (assignment_row.end_date IS NULL OR assignment_row.end_date>=leave_day.day::date))<>1
  ) THEN RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_LEAVE_VEHICLE_SELECTION_REQUIRED'; END IF;
  IF EXISTS(SELECT 1 FROM public.driver_salary_runs r
      WHERE r.driver_id=p_driver_id AND r.period_start<=p_end_date AND r.period_end>=p_start_date) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_LEAVE_PERIOD_OVERLAPS_GENERATED_PAYROLL';
  END IF;
  PERFORM pg_catalog.set_config('ut.driver_salary_sync','on',true);
  INSERT INTO public.driver_salary_leave_periods(
    adda_id,driver_id,vehicle_id,leave_type,start_date,end_date,approval_status,reason,remarks,created_by,
    reviewed_by,reviewed_at,vehicle_assigned_by,vehicle_assigned_at
  ) VALUES(
    p_adda_id,p_driver_id,p_vehicle_id,p_leave_type,p_start_date,p_end_date,p_approval_status,pg_catalog.btrim(p_reason),
    NULLIF(pg_catalog.btrim(COALESCE(p_remarks,'')),''),actor_id,
    CASE WHEN p_approval_status='pending' THEN NULL ELSE actor_id END,
    CASE WHEN p_approval_status='pending' THEN NULL ELSE pg_catalog.now() END,
    CASE WHEN p_vehicle_id IS NULL THEN NULL ELSE actor_id END,
    CASE WHEN p_vehicle_id IS NULL THEN NULL ELSE pg_catalog.now() END
  ) RETURNING id INTO leave_id;
  RETURN leave_id;
END
$function$;

CREATE FUNCTION public.review_driver_salary_leave(p_adda_id uuid,p_leave_id uuid,p_decision text,p_vehicle_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE actor_id uuid:=auth.uid(); role_name text:=public.current_user_role(); leave_row public.driver_salary_leave_periods%ROWTYPE;
  selected_vehicle_id uuid;
BEGIN
  IF actor_id IS NULL OR role_name NOT IN('super_admin','adda_admin')
     OR NOT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=actor_id AND p.is_active=true) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_SALARY_LEAVE_ADMIN_ONLY';
  END IF;
  IF p_adda_id IS NULL OR p_leave_id IS NULL OR p_decision NOT IN('approved','rejected') THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='DRIVER_SALARY_LEAVE_DECISION_INVALID';
  END IF;
  IF NOT public.is_super_admin() AND p_adda_id IS DISTINCT FROM public.current_user_adda_id() THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_MONTHLY_SALARY_ADDA_FORBIDDEN';
  END IF;
  SELECT l.* INTO leave_row FROM public.driver_salary_leave_periods l
  WHERE l.id=p_leave_id AND l.adda_id=p_adda_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='DRIVER_SALARY_LEAVE_NOT_FOUND'; END IF;
  PERFORM 1 FROM public.drivers d WHERE d.id=leave_row.driver_id AND d.adda_id=p_adda_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='DRIVER_MONTHLY_SALARY_DRIVER_NOT_FOUND'; END IF;
  IF EXISTS(SELECT 1 FROM public.driver_salary_leave_periods leave_row
      JOIN public.driver_salary_runs run_row ON run_row.driver_id=leave_row.driver_id
        AND run_row.period_start<=leave_row.end_date AND run_row.period_end>=leave_row.start_date
      WHERE leave_row.id=p_leave_id AND leave_row.adda_id=p_adda_id) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_LEAVE_PERIOD_OVERLAPS_GENERATED_PAYROLL';
  END IF;
  selected_vehicle_id:=CASE WHEN p_decision='approved' THEN COALESCE(p_vehicle_id,leave_row.vehicle_id) ELSE leave_row.vehicle_id END;
  IF selected_vehicle_id IS NOT NULL AND NOT EXISTS(
    SELECT 1 FROM public.vehicles v WHERE v.id=selected_vehicle_id AND v.adda_id=p_adda_id
  ) THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_SALARY_LEAVE_VEHICLE_ADDA_FORBIDDEN'; END IF;
  IF p_decision='approved' AND selected_vehicle_id IS NULL AND EXISTS(
    SELECT 1 FROM pg_catalog.generate_series(leave_row.start_date::timestamp without time zone,
      leave_row.end_date::timestamp without time zone,INTERVAL '1 day') leave_day(day)
    WHERE (SELECT pg_catalog.count(DISTINCT assignment_row.vehicle_id)
      FROM public.driver_vehicle_assignments assignment_row
      WHERE assignment_row.adda_id=p_adda_id AND assignment_row.driver_id=leave_row.driver_id
        AND assignment_row.start_date<=leave_day.day::date
        AND (assignment_row.end_date IS NULL OR assignment_row.end_date>=leave_day.day::date))<>1
  ) THEN RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_LEAVE_VEHICLE_SELECTION_REQUIRED'; END IF;
  PERFORM pg_catalog.set_config('ut.driver_salary_sync','on',true);
  UPDATE public.driver_salary_leave_periods SET approval_status=p_decision,vehicle_id=selected_vehicle_id,
    vehicle_assigned_by=CASE WHEN p_decision='approved' AND p_vehicle_id IS NOT NULL THEN actor_id ELSE vehicle_assigned_by END,
    vehicle_assigned_at=CASE WHEN p_decision='approved' AND p_vehicle_id IS NOT NULL THEN pg_catalog.now() ELSE vehicle_assigned_at END,
    reviewed_by=actor_id,reviewed_at=pg_catalog.now()
  WHERE id=p_leave_id AND adda_id=p_adda_id AND approval_status='pending';
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_LEAVE_NOT_PENDING'; END IF;
END
$function$;

CREATE FUNCTION public.assign_driver_salary_leave_vehicle(p_adda_id uuid,p_leave_id uuid,p_vehicle_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE actor_id uuid:=auth.uid(); role_name text:=public.current_user_role(); leave_row public.driver_salary_leave_periods%ROWTYPE;
BEGIN
  IF actor_id IS NULL OR role_name NOT IN('super_admin','adda_admin')
     OR NOT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=actor_id AND p.is_active=true) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_SALARY_LEAVE_ADMIN_ONLY';
  END IF;
  IF p_adda_id IS NULL OR p_leave_id IS NULL OR p_vehicle_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='DRIVER_SALARY_LEAVE_VEHICLE_REQUIRED';
  END IF;
  IF NOT public.is_super_admin() AND p_adda_id IS DISTINCT FROM public.current_user_adda_id() THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_MONTHLY_SALARY_ADDA_FORBIDDEN';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.vehicles v WHERE v.id=p_vehicle_id AND v.adda_id=p_adda_id) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_SALARY_LEAVE_VEHICLE_ADDA_FORBIDDEN';
  END IF;
  SELECT l.* INTO leave_row FROM public.driver_salary_leave_periods l
  WHERE l.id=p_leave_id AND l.adda_id=p_adda_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='DRIVER_SALARY_LEAVE_NOT_FOUND'; END IF;
  IF leave_row.approval_status<>'approved' THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_LEAVE_VEHICLE_ONLY_FOR_APPROVED';
  END IF;
  IF leave_row.vehicle_id IS NOT NULL THEN
    IF leave_row.vehicle_id IS DISTINCT FROM p_vehicle_id THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_LEAVE_VEHICLE_ALREADY_ASSIGNED';
    END IF;
    RETURN;
  END IF;
  IF EXISTS(SELECT 1 FROM public.driver_salary_runs r
      WHERE r.driver_id=leave_row.driver_id AND r.period_start<=leave_row.end_date AND r.period_end>=leave_row.start_date) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_SALARY_LEAVE_PERIOD_OVERLAPS_GENERATED_PAYROLL';
  END IF;
  PERFORM pg_catalog.set_config('ut.driver_salary_sync','on',true);
  UPDATE public.driver_salary_leave_periods SET vehicle_id=p_vehicle_id,vehicle_assigned_by=actor_id,
    vehicle_assigned_at=pg_catalog.now() WHERE id=p_leave_id AND adda_id=p_adda_id AND vehicle_id IS NULL;
END
$function$;

CREATE FUNCTION public.save_driver_payment_idempotent(
  p_request_id uuid,p_payment_id bigint,p_driver_id uuid,p_payment_date date,p_advance_used numeric,p_payment_now numeric,
  p_payment_method text,p_reference_no text,p_remarks text
) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE actor_id uuid:=auth.uid(); role_name text:=public.current_user_role(); driver_row record;
  request_hash text; existing_request record; saved_payment_id bigint;
BEGIN
  IF actor_id IS NULL OR role_name NOT IN('super_admin','adda_admin','operator')
     OR NOT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=actor_id AND p.is_active=true) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='DRIVER_PAYMENT_NOT_AUTHORIZED';
  END IF;
  IF p_request_id IS NULL OR p_driver_id IS NULL THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='DRIVER_PAYMENT_REQUEST_ID_REQUIRED'; END IF;
  SELECT d.id,d.adda_id INTO driver_row FROM public.drivers d WHERE d.id=p_driver_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='Driver not found'; END IF;
  IF NOT public.is_super_admin() AND driver_row.adda_id IS DISTINCT FROM public.current_user_adda_id() THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Driver belongs to another Adda';
  END IF;
  request_hash:=pg_catalog.md5(pg_catalog.jsonb_build_object('payment_id',p_payment_id,'driver_id',p_driver_id,'payment_date',p_payment_date,
    'advance_used',COALESCE(p_advance_used,0),'payment_now',COALESCE(p_payment_now,0),'payment_method',p_payment_method,
    'reference_no',p_reference_no,'remarks',p_remarks)::text);
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(driver_row.adda_id::text||':'||p_request_id::text,81207002));
  SELECT r.request_hash,r.payment_id INTO existing_request FROM public.driver_payment_request_keys r
  WHERE r.adda_id=driver_row.adda_id AND r.request_id=p_request_id FOR UPDATE;
  IF FOUND THEN
    IF existing_request.request_hash IS DISTINCT FROM request_hash THEN
      RAISE EXCEPTION USING ERRCODE='23505',MESSAGE='DRIVER_PAYMENT_REQUEST_REUSED_WITH_DIFFERENT_PAYLOAD';
    END IF;
    IF NOT EXISTS(SELECT 1 FROM public.driver_payments p WHERE p.id=existing_request.payment_id
        AND p.driver_id=p_driver_id AND p.adda_id=driver_row.adda_id) THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DRIVER_PAYMENT_REQUEST_ALREADY_DELETED';
    END IF;
    RETURN existing_request.payment_id;
  END IF;
  saved_payment_id:=public.save_driver_payment(p_payment_id,p_driver_id,p_payment_date,p_advance_used,p_payment_now,p_payment_method,p_reference_no,p_remarks);
  PERFORM pg_catalog.set_config('ut.driver_salary_sync','on',true);
  INSERT INTO public.driver_payment_request_keys(adda_id,request_id,driver_id,payment_id,request_hash,actor_id)
  VALUES(driver_row.adda_id,p_request_id,p_driver_id,saved_payment_id,request_hash,actor_id);
  RETURN saved_payment_id;
END
$function$;

ALTER TABLE public.driver_salary_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.driver_salary_run_vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.driver_salary_day_audits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.driver_salary_leave_periods ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.driver_payment_request_keys ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.driver_salary_runs,public.driver_salary_run_vehicles,public.driver_salary_day_audits,
  public.driver_salary_leave_periods,public.driver_payment_request_keys FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.driver_salary_runs,public.driver_salary_run_vehicles,public.driver_salary_day_audits,public.driver_salary_leave_periods TO authenticated;
CREATE POLICY driver_salary_runs_tenant_select ON public.driver_salary_runs FOR SELECT TO authenticated
  USING(public.is_super_admin() OR adda_id=public.current_user_adda_id());
CREATE POLICY driver_salary_run_vehicles_tenant_select ON public.driver_salary_run_vehicles FOR SELECT TO authenticated
  USING(public.is_super_admin() OR adda_id=public.current_user_adda_id());
CREATE POLICY driver_salary_day_audits_tenant_select ON public.driver_salary_day_audits FOR SELECT TO authenticated
  USING(public.is_super_admin() OR adda_id=public.current_user_adda_id());
CREATE POLICY driver_salary_leave_periods_tenant_select ON public.driver_salary_leave_periods FOR SELECT TO authenticated
  USING(public.is_super_admin() OR adda_id=public.current_user_adda_id());

-- RPC contract: clients invoke these routines only with an authenticated user
-- session so auth.uid(), active-profile checks and tenant checks remain effective.
-- service_role has no direct invocation contract; background jobs must not call
-- user payroll RPCs without an authenticated actor context.
REVOKE ALL ON FUNCTION public.ut_protect_driver_monthly_salary() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.ut_protect_driver_salary_records() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.ut_protect_driver_salary_earning_rows() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.ut_driver_monthly_salary_snapshot(uuid,uuid,date) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.ut_write_driver_salary_allocations(uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.get_driver_monthly_salary_preview(uuid,uuid,date) FROM PUBLIC,anon,service_role;
REVOKE ALL ON FUNCTION public.generate_driver_monthly_salary(uuid,uuid,date,numeric,numeric,numeric,numeric,numeric,text) FROM PUBLIC,anon,service_role;
REVOKE ALL ON FUNCTION public.update_driver_salary_payable_days(uuid,uuid,integer,text) FROM PUBLIC,anon,service_role;
REVOKE ALL ON FUNCTION public.save_driver_salary_leave_period(uuid,uuid,text,date,date,text,text,text,uuid) FROM PUBLIC,anon,service_role;
REVOKE ALL ON FUNCTION public.review_driver_salary_leave(uuid,uuid,text,uuid) FROM PUBLIC,anon,service_role;
REVOKE ALL ON FUNCTION public.assign_driver_salary_leave_vehicle(uuid,uuid,uuid) FROM PUBLIC,anon,service_role;
REVOKE ALL ON FUNCTION public.save_driver_payment_idempotent(uuid,bigint,uuid,date,numeric,numeric,text,text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.get_driver_monthly_salary_preview(uuid,uuid,date),
  public.generate_driver_monthly_salary(uuid,uuid,date,numeric,numeric,numeric,numeric,numeric,text),
  public.update_driver_salary_payable_days(uuid,uuid,integer,text),
  public.save_driver_salary_leave_period(uuid,uuid,text,date,date,text,text,text,uuid),
  public.review_driver_salary_leave(uuid,uuid,text,uuid),
  public.assign_driver_salary_leave_vehicle(uuid,uuid,uuid),
  public.save_driver_payment_idempotent(uuid,bigint,uuid,date,numeric,numeric,text,text,text)
TO authenticated;

COMMIT;
