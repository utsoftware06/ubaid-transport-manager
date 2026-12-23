-- Rollback-only PostgreSQL runtime test for Manual / Without Bilty Driver Salary.
-- Run only through the existing local Docker database Unix socket on PostgreSQL 17.
\set ON_ERROR_STOP on

BEGIN;

DO $local_guard$
BEGIN
  IF current_database()<>'postgres'
     OR current_setting('server_version_num')::integer/10000<>17
     OR inet_server_addr() IS NOT NULL THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_TEST_LOCAL_POSTGRES_17_SOCKET_REQUIRED';
  END IF;
  IF to_regprocedure('public.save_manual_voucher_phase2_with_dates(bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date)') IS NULL
     OR to_regprocedure('public.sync_manual_voucher_source_entries(bigint,bigint[],uuid[],uuid[])') IS NULL
     OR to_regprocedure('public.sync_voucher_driver_earnings(bigint,uuid[])') IS NULL
     OR to_regprocedure('public.finalize_manual_voucher(bigint)') IS NULL
     OR to_regprocedure('public.delete_manual_voucher_draft(bigint)') IS NULL
     OR to_regprocedure('public.save_driver_payment(bigint,uuid,date,numeric,numeric,text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_TEST_REQUIRED_RPC_MISSING';
  END IF;
  IF EXISTS (SELECT 1 FROM public.addas WHERE name LIKE 'UT-CODEX-MVS-ROLLBACK-20261214-%')
     OR EXISTS (SELECT 1 FROM auth.users WHERE email LIKE 'ut-codex-mvs-rollback-20261214-%@example.invalid')
     OR EXISTS (SELECT 1 FROM public.expenses WHERE expense_no LIKE 'UT-MVS-ROLLBACK-20261214-%')
     OR EXISTS (SELECT 1 FROM public.driver_salary_runs WHERE request_hash LIKE 'UT-MVS-RUN-ROLLBACK-20261214-%') THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_TEST_MARKER_CONFLICT';
  END IF;
END
$local_guard$;

CREATE TEMP TABLE manual_salary_test_ids (
  user_a uuid,user_b uuid,adda_a uuid,adda_b uuid,
  vehicle_a uuid,vehicle_a2 uuid,vehicle_b uuid,
  driver_a uuid,driver_a2 uuid,driver_b uuid,
  run_nov uuid,run_dec uuid,run_jan uuid,run_vehicle uuid,run_adda uuid,
  earning_nov uuid,earning_dec uuid,earning_jan uuid,earning_vehicle uuid,earning_adda uuid,
  voucher_main bigint,voucher_empty bigint,voucher_delete bigint,voucher_vehicle bigint,voucher_adda bigint,
  payment_nov bigint,payment_dec bigint,payment_jan bigint,settlement_id uuid
) ON COMMIT PRESERVE ROWS;

INSERT INTO pg_temp.manual_salary_test_ids (
  user_a,user_b,adda_a,adda_b,vehicle_a,vehicle_a2,vehicle_b,driver_a,driver_a2,driver_b,
  run_nov,run_dec,run_jan,run_vehicle,run_adda,earning_nov,earning_dec,earning_jan,earning_vehicle,earning_adda
)
SELECT gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  gen_random_uuid(),gen_random_uuid();

GRANT SELECT,UPDATE ON pg_temp.manual_salary_test_ids TO authenticated;

DO $fixtures$
DECLARE x record;
BEGIN
  SELECT * INTO STRICT x FROM pg_temp.manual_salary_test_ids;
  INSERT INTO auth.users(id,email,created_at,updated_at)
  VALUES (x.user_a,'ut-codex-mvs-rollback-20261214-a@example.invalid',now(),now()),
         (x.user_b,'ut-codex-mvs-rollback-20261214-b@example.invalid',now(),now());
  INSERT INTO public.addas(id,name)
  VALUES (x.adda_a,'UT-CODEX-MVS-ROLLBACK-20261214-A'),
         (x.adda_b,'UT-CODEX-MVS-ROLLBACK-20261214-B');
  INSERT INTO public.profiles(id,adda_id,full_name,role,is_active)
  VALUES (x.user_a,x.adda_a,'UT Manual Salary Admin A','adda_admin',true),
         (x.user_b,x.adda_b,'UT Manual Salary Admin B','adda_admin',true);
  INSERT INTO public.vehicles(id,adda_id,vehicle_no)
  VALUES (x.vehicle_a,x.adda_a,'UT-MVS-ROLLBACK-VEHICLE-A'),
         (x.vehicle_a2,x.adda_a,'UT-MVS-ROLLBACK-VEHICLE-A2'),
         (x.vehicle_b,x.adda_b,'UT-MVS-ROLLBACK-VEHICLE-B');
  INSERT INTO public.drivers(id,adda_id,name)
  VALUES (x.driver_a,x.adda_a,'UT-MVS-ROLLBACK-DRIVER-A'),
         (x.driver_a2,x.adda_a,'UT-MVS-ROLLBACK-DRIVER-A2'),
         (x.driver_b,x.adda_b,'UT-MVS-ROLLBACK-DRIVER-B');

  PERFORM set_config('request.jwt.claim.sub',x.user_a::text,true);
  PERFORM set_config('ut.driver_salary_sync','on',true);
  PERFORM set_config('ut.driver_accounting_sync','on',true);
  INSERT INTO public.driver_salary_runs(
    id,adda_id,driver_id,salary_month,period_start,period_end,monthly_salary_rate,
    duty_days,paid_leave_days,auto_payable_days,payable_days,basic_salary,
    trip_pay,bonus_allowance,other_earnings,deduction_fine,advance_adjusted,
    earned_before_deductions,gross_expense,net_payable,request_hash,created_by,updated_by
  ) VALUES
    (x.run_nov,x.adda_a,x.driver_a,'2026-11-01','2026-11-01','2026-11-30',35000,30,0,30,30,35000,0,0,0,0,0,35000,35000,35000,'UT-MVS-RUN-ROLLBACK-20261214-NOV',x.user_a,x.user_a),
    (x.run_dec,x.adda_a,x.driver_a,'2026-12-01','2026-12-01','2026-12-31',35000,30,0,30,30,35000,0,0,0,0,0,35000,35000,35000,'UT-MVS-RUN-ROLLBACK-20261214-DEC',x.user_a,x.user_a),
    (x.run_jan,x.adda_a,x.driver_a,'2027-01-01','2027-01-01','2027-01-31',500,1,0,1,1,500,0,0,0,0,0,500,500,500,'UT-MVS-RUN-ROLLBACK-20261214-JAN',x.user_a,x.user_a),
    (x.run_vehicle,x.adda_a,x.driver_a2,'2026-10-01','2026-10-01','2026-10-31',1000,1,0,1,1,1000,0,0,0,0,0,1000,1000,1000,'UT-MVS-RUN-ROLLBACK-20261214-VEHICLE',x.user_a,x.user_a);
  INSERT INTO public.driver_salary_run_vehicles(adda_id,driver_id,salary_run_id,vehicle_id,duty_day_weight)
  VALUES (x.adda_a,x.driver_a,x.run_nov,x.vehicle_a,30),
         (x.adda_a,x.driver_a,x.run_dec,x.vehicle_a,30),
         (x.adda_a,x.driver_a,x.run_jan,x.vehicle_a,1),
         (x.adda_a,x.driver_a2,x.run_vehicle,x.vehicle_a2,1);

  INSERT INTO public.driver_earnings(
    id,adda_id,driver_id,vehicle_id,salary_date,salary_month,period_start,period_end,
    earning_type,basic_salary,trip_pay,bonus_allowance,other_earnings,deduction_fine,
    earned_before_deductions,gross_expense,advance_adjusted,net_payable,paid_amount,
    remaining_amount,payment_status,salary_run_id,salary_allocation_weight,remarks
  ) VALUES
    (x.earning_nov,x.adda_a,x.driver_a,x.vehicle_a,'2026-11-30','2026-11-01','2026-11-01','2026-11-30','monthly_salary',35000,0,0,0,0,35000,35000,0,35000,0,35000,'unpaid',x.run_nov,30,'Manual Voucher runtime rollback fixture'),
    (x.earning_dec,x.adda_a,x.driver_a,x.vehicle_a,'2026-12-31','2026-12-01','2026-12-01','2026-12-31','monthly_salary',35000,0,0,0,0,35000,35000,0,35000,0,35000,'unpaid',x.run_dec,30,'Manual Voucher runtime rollback fixture'),
    (x.earning_jan,x.adda_a,x.driver_a,x.vehicle_a,'2027-01-31','2027-01-01','2027-01-01','2027-01-31','monthly_salary',500,0,0,0,0,500,500,0,500,0,500,'unpaid',x.run_jan,1,'Manual Voucher runtime rollback fixture'),
    (x.earning_vehicle,x.adda_a,x.driver_a2,x.vehicle_a2,'2026-10-31','2026-10-01','2026-10-01','2026-10-31','monthly_salary',1000,0,0,0,0,1000,1000,0,1000,0,1000,'unpaid',x.run_vehicle,1,'Manual Voucher runtime rollback fixture');

  PERFORM set_config('request.jwt.claim.sub',x.user_b::text,true);
  INSERT INTO public.driver_salary_runs(
    id,adda_id,driver_id,salary_month,period_start,period_end,monthly_salary_rate,
    duty_days,paid_leave_days,auto_payable_days,payable_days,basic_salary,
    trip_pay,bonus_allowance,other_earnings,deduction_fine,advance_adjusted,
    earned_before_deductions,gross_expense,net_payable,request_hash,created_by,updated_by
  ) VALUES (x.run_adda,x.adda_b,x.driver_b,'2026-10-01','2026-10-01','2026-10-31',1200,1,0,1,1,1200,0,0,0,0,0,1200,1200,1200,'UT-MVS-RUN-ROLLBACK-20261214-ADDA',x.user_b,x.user_b);
  INSERT INTO public.driver_salary_run_vehicles(adda_id,driver_id,salary_run_id,vehicle_id,duty_day_weight)
  VALUES (x.adda_b,x.driver_b,x.run_adda,x.vehicle_b,1);
  INSERT INTO public.driver_earnings(
    id,adda_id,driver_id,vehicle_id,salary_date,salary_month,period_start,period_end,
    earning_type,basic_salary,trip_pay,bonus_allowance,other_earnings,deduction_fine,
    earned_before_deductions,gross_expense,advance_adjusted,net_payable,paid_amount,
    remaining_amount,payment_status,salary_run_id,salary_allocation_weight,remarks
  ) VALUES (x.earning_adda,x.adda_b,x.driver_b,x.vehicle_b,'2026-10-31','2026-10-01','2026-10-01','2026-10-31','monthly_salary',1200,0,0,0,0,1200,1200,0,1200,0,1200,'unpaid',x.run_adda,1,'Manual Voucher runtime rollback fixture');
END
$fixtures$;

DO $runtime$
DECLARE
  x record;
  before_payment_count integer;
  before_allocation_count integer;
  before_payment_cashbook_count integer;
  payment_total numeric;
  allocation_total numeric;
  payment_cashbook_total numeric;
  salary_item_count integer;
  salary_item_total numeric;
  link_count integer;
  settlement_id uuid;
  raised boolean;
BEGIN
  SELECT * INTO STRICT x FROM pg_temp.manual_salary_test_ids;
  PERFORM set_config('request.jwt.claim.sub',x.user_a::text,true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  x.payment_nov:=public.save_driver_payment(NULL,x.driver_a,'2026-12-13',0,35000,'Cash','UT-MVS-20261214-PAY-NOV','Manual Voucher salary runtime rollback');
  x.payment_dec:=public.save_driver_payment(NULL,x.driver_a,'2026-12-13',0,35000,'Cash','UT-MVS-20261214-PAY-DEC','Manual Voucher salary runtime rollback');
  x.payment_jan:=public.save_driver_payment(NULL,x.driver_a,'2026-12-13',0,500,'Cash','UT-MVS-20261214-PAY-JAN','Manual Voucher salary runtime rollback');
  EXECUTE 'RESET ROLE';
  UPDATE pg_temp.manual_salary_test_ids SET payment_nov=x.payment_nov,payment_dec=x.payment_dec,payment_jan=x.payment_jan;

  IF (SELECT count(*) FROM public.driver_earnings WHERE id IN(x.earning_nov,x.earning_dec)
      AND gross_expense=35000 AND paid_amount=35000 AND remaining_amount=0 AND payment_status='paid')<>2 THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_FULL_PAYMENT_FIXTURE_INVALID';
  END IF;
  SELECT count(*)::integer,coalesce(sum(amount),0) INTO before_payment_count,payment_total
  FROM public.driver_payments WHERE id IN(x.payment_nov,x.payment_dec,x.payment_jan);
  SELECT count(*)::integer,coalesce(sum(allocation.amount),0) INTO before_allocation_count,allocation_total
  FROM public.driver_payment_allocations allocation WHERE allocation.payment_id IN(x.payment_nov,x.payment_dec,x.payment_jan);
  SELECT count(*)::integer,coalesce(sum(amount),0) INTO before_payment_cashbook_count,payment_cashbook_total
  FROM public.cashbook_entries WHERE reference_type='driver_payment'
    AND reference_id IN(x.payment_nov::text,x.payment_dec::text,x.payment_jan::text);
  IF before_payment_count<>3 OR payment_total<>70500 OR before_allocation_count<>3 OR allocation_total<>70500
     OR before_payment_cashbook_count<>3 OR payment_cashbook_total<>70500 THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_PAYMENT_CASHBOOK_FIXTURE_INVALID';
  END IF;

  EXECUTE 'SET LOCAL ROLE authenticated';
  x.voucher_main:=public.save_manual_voucher_phase2_with_dates(
    NULL,'UT-MVS-ROLLBACK-20261214-MAIN','2026-12-13',x.vehicle_a,x.driver_a,1,'runtime rollback main',
    '[{"freight_type":"outbound","amount":200000,"description":"synthetic","sequence_no":1}]'::jsonb,
    '[{"expense_class":"regular_trip","expense_type":"Other","amount":12000,"remarks":"synthetic regular expense"}]'::jsonb,
    '2026-12-13','2026-12-13');
  PERFORM public.sync_manual_voucher_source_entries(x.voucher_main,ARRAY[]::bigint[],ARRAY[]::uuid[],ARRAY[]::uuid[]);
  PERFORM public.sync_voucher_driver_earnings(x.voucher_main,ARRAY[]::uuid[]);
  x.voucher_empty:=public.save_manual_voucher_phase2_with_dates(
    NULL,'UT-MVS-ROLLBACK-20261214-EMPTY','2026-12-13',x.vehicle_a,x.driver_a,1,'runtime rollback empty',
    '[{"freight_type":"outbound","amount":10000,"description":"synthetic","sequence_no":1}]'::jsonb,
    '[]'::jsonb,'2026-12-13','2026-12-13');
  PERFORM public.sync_manual_voucher_source_entries(x.voucher_empty,ARRAY[]::bigint[],ARRAY[]::uuid[],ARRAY[]::uuid[]);
  PERFORM public.sync_voucher_driver_earnings(x.voucher_empty,ARRAY[]::uuid[]);
  x.voucher_vehicle:=public.save_manual_voucher_phase2_with_dates(
    NULL,'UT-MVS-ROLLBACK-20261214-VEHICLE','2026-12-13',x.vehicle_a2,x.driver_a2,1,'runtime rollback wrong vehicle',
    '[{"freight_type":"outbound","amount":10000,"description":"synthetic","sequence_no":1}]'::jsonb,
    '[]'::jsonb,'2026-12-13','2026-12-13');
  PERFORM public.sync_manual_voucher_source_entries(x.voucher_vehicle,ARRAY[]::bigint[],ARRAY[]::uuid[],ARRAY[]::uuid[]);
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claim.sub',x.user_b::text,true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  x.voucher_adda:=public.save_manual_voucher_phase2_with_dates(
    NULL,'UT-MVS-ROLLBACK-20261214-ADDA','2026-12-13',x.vehicle_b,x.driver_b,1,'runtime rollback other Adda',
    '[{"freight_type":"outbound","amount":10000,"description":"synthetic","sequence_no":1}]'::jsonb,
    '[]'::jsonb,'2026-12-13','2026-12-13');
  PERFORM public.sync_manual_voucher_source_entries(x.voucher_adda,ARRAY[]::bigint[],ARRAY[]::uuid[],ARRAY[]::uuid[]);
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claim.sub',x.user_a::text,true);
  UPDATE pg_temp.manual_salary_test_ids
  SET voucher_main=x.voucher_main,voucher_empty=x.voucher_empty,voucher_vehicle=x.voucher_vehicle,voucher_adda=x.voucher_adda;

  -- Existing and linked earnings come only from authoritative persisted gross values.
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM public.sync_voucher_driver_earnings(x.voucher_main,ARRAY[x.earning_nov,x.earning_dec]::uuid[]);
  PERFORM public.sync_voucher_driver_earnings(x.voucher_main,ARRAY[x.earning_nov,x.earning_dec]::uuid[]);
  EXECUTE 'RESET ROLE';
  SELECT count(*)::integer,coalesce(sum(amount),0) INTO salary_item_count,salary_item_total
  FROM public.expense_items WHERE expense_id=x.voucher_main AND expense_type='Driver Salary' AND expense_class='vehicle_periodic';
  SELECT count(*)::integer INTO link_count FROM public.voucher_driver_earnings
  WHERE voucher_id=x.voucher_main AND driver_earning_id IN(x.earning_nov,x.earning_dec);
  IF salary_item_count<>1 OR salary_item_total<>70000 OR link_count<>2
     OR (SELECT count(*) FROM public.expense_items WHERE expense_id=x.voucher_main AND expense_type='Driver Salary')<>1 THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_ATTACH_OR_IDEMPOTENCY_FAILED';
  END IF;

  -- Phase-two edit preserves the separately synchronized salary row and links until explicit replacement.
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM public.save_manual_voucher_phase2_with_dates(
    x.voucher_main,'UT-MVS-ROLLBACK-20261214-MAIN-EDIT','2026-12-13',x.vehicle_a,x.driver_a,1,'runtime rollback edited',
    '[{"freight_type":"outbound","amount":200000,"description":"synthetic edit","sequence_no":1}]'::jsonb,
    '[{"expense_class":"regular_trip","expense_type":"Other","amount":15000,"remarks":"edited regular expense"}]'::jsonb,
    '2026-12-13','2026-12-13');
  PERFORM public.sync_manual_voucher_source_entries(x.voucher_main,ARRAY[]::bigint[],ARRAY[]::uuid[],ARRAY[]::uuid[]);
  PERFORM public.sync_voucher_driver_earnings(x.voucher_main,ARRAY[x.earning_dec]::uuid[]);
  EXECUTE 'RESET ROLE';
  IF (SELECT count(*) FROM public.expense_items WHERE expense_id=x.voucher_main AND expense_type='Driver Salary' AND expense_class='vehicle_periodic' AND amount=35000)<>1
     OR (SELECT count(*) FROM public.voucher_driver_earnings WHERE voucher_id=x.voucher_main)<>1
     OR NOT EXISTS(SELECT 1 FROM public.voucher_driver_earnings WHERE voucher_id=x.voucher_main AND driver_earning_id=x.earning_dec)
     OR (SELECT count(*) FROM public.expense_items WHERE expense_id=x.voucher_main AND expense_class='regular_trip' AND expense_type='Other' AND amount=15000)<>1 THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_EDIT_REPLACE_FAILED';
  END IF;

  -- Empty selection removes only the draft Voucher's salary row/link; a no-salary draft remains editable.
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM public.sync_voucher_driver_earnings(x.voucher_main,ARRAY[]::uuid[]);
  PERFORM public.sync_voucher_driver_earnings(x.voucher_main,ARRAY[]::uuid[]);
  PERFORM public.save_manual_voucher_phase2_with_dates(
    x.voucher_empty,'UT-MVS-ROLLBACK-20261214-EMPTY-EDIT','2026-12-13',x.vehicle_a,x.driver_a,1,'runtime rollback empty edit',
    '[{"freight_type":"outbound","amount":11000,"description":"synthetic edit","sequence_no":1}]'::jsonb,
    '[]'::jsonb,'2026-12-13','2026-12-13');
  PERFORM public.sync_manual_voucher_source_entries(x.voucher_empty,ARRAY[]::bigint[],ARRAY[]::uuid[],ARRAY[]::uuid[]);
  PERFORM public.sync_voucher_driver_earnings(x.voucher_empty,ARRAY[]::uuid[]);
  EXECUTE 'RESET ROLE';
  IF EXISTS(SELECT 1 FROM public.expense_items WHERE expense_id=x.voucher_main AND expense_type='Driver Salary')
     OR EXISTS(SELECT 1 FROM public.voucher_driver_earnings WHERE voucher_id=x.voucher_main)
     OR (SELECT count(*) FROM public.expense_items WHERE expense_id=x.voucher_main AND expense_type='Other' AND amount=15000)<>1
     OR EXISTS(SELECT 1 FROM public.expense_items WHERE expense_id=x.voucher_empty AND expense_type='Driver Salary')
     OR EXISTS(SELECT 1 FROM public.voucher_driver_earnings WHERE voucher_id=x.voucher_empty) THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_EMPTY_SELECTION_OR_NO_SALARY_EDIT_FAILED';
  END IF;

  -- Cross-Adda, wrong-vehicle, duplicate selection, missing ID, and already-attached selections fail closed.
  raised:=false;
  BEGIN
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.sync_voucher_driver_earnings(x.voucher_main,ARRAY[x.earning_vehicle]::uuid[]);
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_WRONG_VEHICLE_WAS_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '23514' THEN raised:=true;
  END;
  IF NOT raised THEN RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_WRONG_VEHICLE_NOT_REJECTED'; END IF;
  raised:=false;
  BEGIN
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.sync_voucher_driver_earnings(x.voucher_main,ARRAY[x.earning_adda]::uuid[]);
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_CROSS_ADDA_WAS_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '23514' THEN raised:=true;
  END;
  IF NOT raised THEN RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_CROSS_ADDA_NOT_REJECTED'; END IF;
  raised:=false;
  BEGIN
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.sync_voucher_driver_earnings(x.voucher_main,ARRAY[x.earning_dec,x.earning_dec]::uuid[]);
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_DUPLICATE_IDS_WERE_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '23514' THEN raised:=true;
  END;
  IF NOT raised THEN RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_DUPLICATE_IDS_NOT_REJECTED'; END IF;
  raised:=false;
  BEGIN
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.sync_voucher_driver_earnings(x.voucher_main,ARRAY[gen_random_uuid()]::uuid[]);
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_MISSING_EARNING_WAS_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '23514' THEN raised:=true;
  END;
  IF NOT raised THEN RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_MISSING_EARNING_NOT_REJECTED'; END IF;
  -- Put a persisted earning on a different Manual Voucher, then try to attach it again.
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM public.sync_voucher_driver_earnings(x.voucher_main,ARRAY[x.earning_nov]::uuid[]);
  EXECUTE 'RESET ROLE';
  raised:=false;
  BEGIN
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.sync_voucher_driver_earnings(x.voucher_empty,ARRAY[x.earning_nov]::uuid[]);
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_ALREADY_ATTACHED_EARNING_WAS_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '23514' THEN raised:=true;
  END;
  IF NOT raised THEN RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_ALREADY_ATTACHED_EARNING_NOT_REJECTED'; END IF;

  -- Restore the final two-earning selection, finalize once, and verify exact-once accounting snapshots.
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM public.sync_voucher_driver_earnings(x.voucher_main,ARRAY[x.earning_nov,x.earning_dec]::uuid[]);
  settlement_id:=public.finalize_manual_voucher(x.voucher_main);
  IF public.finalize_manual_voucher(x.voucher_main) IS DISTINCT FROM settlement_id THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_FINALIZATION_NOT_IDEMPOTENT';
  END IF;
  EXECUTE 'RESET ROLE';
  RAISE NOTICE 'Manual settlement fixture check: regular=%, periodic=%, total=%, net=%, snapshot_rows=%, salary_rows=%, owner_projection_rows=%',
    (SELECT regular_expense_total FROM public.manual_vehicle_chakkar_settlements WHERE id=settlement_id),
    (SELECT periodic_expense_total FROM public.manual_vehicle_chakkar_settlements WHERE id=settlement_id),
    (SELECT total_expense_amount FROM public.manual_vehicle_chakkar_settlements WHERE id=settlement_id),
    (SELECT net_vehicle_amount FROM public.manual_vehicle_chakkar_settlements WHERE id=settlement_id),
    jsonb_array_length((SELECT expense_snapshot FROM public.manual_vehicle_chakkar_settlements WHERE id=settlement_id)),
    (SELECT count(*) FROM jsonb_array_elements((SELECT expense_snapshot FROM public.manual_vehicle_chakkar_settlements WHERE id=settlement_id)) expense
      WHERE expense->>'expense_type'='Driver Salary' AND expense->>'expense_class'='vehicle_periodic'
        AND (expense->>'amount')::numeric=70000),
    (SELECT count(*) FROM public.owner_gari_account_transactions WHERE source_manual_settlement_id=settlement_id AND transaction_type='manual_chakkar_net');
  -- Manual settlement contract intentionally keeps periodic_expense_total=0;
  -- all validated Manual Voucher expense items reduce the same vehicle net.
  IF (SELECT regular_expense_total FROM public.manual_vehicle_chakkar_settlements WHERE id=settlement_id)<>85000
     OR (SELECT periodic_expense_total FROM public.manual_vehicle_chakkar_settlements WHERE id=settlement_id)<>0
     OR (SELECT total_expense_amount FROM public.manual_vehicle_chakkar_settlements WHERE id=settlement_id)<>85000
     OR (SELECT net_vehicle_amount FROM public.manual_vehicle_chakkar_settlements WHERE id=settlement_id)<>115000
     OR jsonb_array_length((SELECT expense_snapshot FROM public.manual_vehicle_chakkar_settlements WHERE id=settlement_id))<>2
     OR (SELECT count(*) FROM jsonb_array_elements((SELECT expense_snapshot FROM public.manual_vehicle_chakkar_settlements WHERE id=settlement_id)) expense
          WHERE expense->>'expense_type'='Driver Salary' AND expense->>'expense_class'='vehicle_periodic'
            AND (expense->>'amount')::numeric=70000)<>1
     OR (SELECT count(*) FROM public.owner_gari_account_transactions WHERE source_manual_settlement_id=settlement_id AND transaction_type='manual_chakkar_net')<>1 THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_FINALIZATION_TOTAL_OR_PROJECTION_FAILED';
  END IF;
  raised:=false;
  BEGIN
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.sync_voucher_driver_earnings(x.voucher_main,ARRAY[x.earning_nov,x.earning_dec]::uuid[]);
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_FINALIZED_LINK_MUTATION_WAS_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '23514' THEN raised:=true;
  END;
  IF NOT raised THEN RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_FINALIZED_LINK_MUTATION_NOT_REJECTED'; END IF;

  -- A linked draft can be deleted without deleting salary, payment, allocation, or Cashbook history.
  EXECUTE 'SET LOCAL ROLE authenticated';
  x.voucher_delete:=public.save_manual_voucher_phase2_with_dates(
    NULL,'UT-MVS-ROLLBACK-20261214-DELETE','2026-12-13',x.vehicle_a,x.driver_a,1,'runtime rollback delete',
    '[{"freight_type":"outbound","amount":10000,"description":"synthetic","sequence_no":1}]'::jsonb,
    '[]'::jsonb,'2026-12-13','2026-12-13');
  PERFORM public.sync_manual_voucher_source_entries(x.voucher_delete,ARRAY[]::bigint[],ARRAY[]::uuid[],ARRAY[]::uuid[]);
  PERFORM public.sync_voucher_driver_earnings(x.voucher_delete,ARRAY[x.earning_jan]::uuid[]);
  PERFORM public.delete_manual_voucher_draft(x.voucher_delete);
  EXECUTE 'RESET ROLE';
  IF EXISTS(SELECT 1 FROM public.expenses WHERE id=x.voucher_delete)
     OR EXISTS(SELECT 1 FROM public.manual_voucher_details WHERE voucher_id=x.voucher_delete)
     OR EXISTS(SELECT 1 FROM public.expense_items WHERE expense_id=x.voucher_delete AND expense_type='Driver Salary')
     OR EXISTS(SELECT 1 FROM public.voucher_driver_earnings WHERE voucher_id=x.voucher_delete)
     OR NOT EXISTS(SELECT 1 FROM public.driver_earnings WHERE id=x.earning_jan AND gross_expense=500 AND paid_amount=500 AND remaining_amount=0)
     OR (SELECT count(*) FROM public.driver_payments WHERE id IN(x.payment_nov,x.payment_dec,x.payment_jan))<>before_payment_count
     OR (SELECT count(*) FROM public.driver_payment_allocations WHERE payment_id IN(x.payment_nov,x.payment_dec,x.payment_jan))<>before_allocation_count
     OR (SELECT count(*) FROM public.cashbook_entries WHERE reference_type='driver_payment'
           AND reference_id IN(x.payment_nov::text,x.payment_dec::text,x.payment_jan::text))<>before_payment_cashbook_count
     OR (SELECT coalesce(sum(amount),0) FROM public.driver_payments WHERE id IN(x.payment_nov,x.payment_dec,x.payment_jan))<>payment_total
     OR (SELECT coalesce(sum(amount),0) FROM public.driver_payment_allocations WHERE payment_id IN(x.payment_nov,x.payment_dec,x.payment_jan))<>allocation_total
     OR (SELECT coalesce(sum(amount),0) FROM public.cashbook_entries WHERE reference_type='driver_payment'
           AND reference_id IN(x.payment_nov::text,x.payment_dec::text,x.payment_jan::text))<>payment_cashbook_total THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_DRAFT_DELETE_DAMAGED_SALARY_PAYMENT_HISTORY';
  END IF;
  IF EXISTS(SELECT 1 FROM public.cashbook_entries WHERE reference_type='voucher'
      AND reference_id IN(x.voucher_main::text,x.voucher_empty::text,x.voucher_vehicle::text,x.voucher_adda::text)) THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_MANUAL_VOUCHER_CREATED_CASHBOOK_DUPLICATE';
  END IF;
  IF pg_catalog.has_table_privilege('authenticated','public.voucher_driver_earnings','INSERT')
     OR pg_catalog.has_table_privilege('authenticated','public.voucher_driver_earnings','UPDATE')
     OR pg_catalog.has_table_privilege('authenticated','public.voucher_driver_earnings','DELETE') THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_DIRECT_LINK_DML_GRANT_PRESENT';
  END IF;

  RAISE NOTICE 'PASS: Manual Voucher create/edit/no-salary, gross item/link attach/replace/remove, tenant/vehicle/duplicate/attachment guards, finalization, deletion history preservation, and no duplicate Voucher Cashbook entry';
END
$runtime$;

ROLLBACK;

DO $cleanup_check$
BEGIN
  IF EXISTS (SELECT 1 FROM public.addas WHERE name LIKE 'UT-CODEX-MVS-ROLLBACK-20261214-%')
     OR EXISTS (SELECT 1 FROM auth.users WHERE email LIKE 'ut-codex-mvs-rollback-20261214-%@example.invalid')
     OR EXISTS (SELECT 1 FROM public.expenses WHERE expense_no LIKE 'UT-MVS-ROLLBACK-20261214-%')
     OR EXISTS (SELECT 1 FROM public.driver_payments WHERE reference_no LIKE 'UT-MVS-20261214-PAY-%')
     OR EXISTS (SELECT 1 FROM public.driver_salary_runs WHERE request_hash LIKE 'UT-MVS-RUN-ROLLBACK-20261214-%') THEN
    RAISE EXCEPTION 'MANUAL_SALARY_RUNTIME_ROLLBACK_CLEANUP_FAILED';
  END IF;
  RAISE NOTICE 'PASS: rollback removed every synthetic Adda, user, Voucher, earning, payment, allocation, and Cashbook side effect';
END
$cleanup_check$;
