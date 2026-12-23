-- Rollback-only PostgreSQL runtime test. Intended to run only with:
-- docker exec -i supabase_db_ubaid-transport-manager psql -U postgres -d postgres -f -
-- The connection guard requires the local Unix socket and PostgreSQL 17.
\set ON_ERROR_STOP on

BEGIN;

DO $local_guard$
BEGIN
  IF current_database()<>'postgres'
     OR current_setting('server_version_num')::integer/10000<>17
     OR inet_server_addr() IS NOT NULL THEN
    RAISE EXCEPTION 'OVERALL_SALARY_RUNTIME_TEST_LOCAL_POSTGRES_17_SOCKET_REQUIRED';
  END IF;
  IF to_regprocedure('public.sync_overall_voucher_driver_earnings(bigint,uuid[])') IS NULL
     OR to_regprocedure('public.sync_voucher_driver_earnings(bigint,uuid[])') IS NULL THEN
    RAISE EXCEPTION 'OVERALL_SALARY_RUNTIME_TEST_MIGRATION_NOT_INSTALLED';
  END IF;
  IF EXISTS (SELECT 1 FROM public.addas WHERE name='UT-CODEX-OVERALL-SALARY-ROLLBACK-20261213-A')
     OR EXISTS (SELECT 1 FROM auth.users WHERE email='ut-codex-overall-salary-rollback-20261213-a@example.invalid')
     OR EXISTS (SELECT 1 FROM public.expenses WHERE expense_no LIKE 'UT-OVS-ROLLBACK-20261213-%') THEN
    RAISE EXCEPTION 'OVERALL_SALARY_RUNTIME_TEST_MARKER_CONFLICT';
  END IF;
END
$local_guard$;

CREATE TEMP TABLE overall_salary_test_ids (
  user_a uuid, user_b uuid, adda_a uuid, adda_b uuid,
  vehicle_a uuid, vehicle_a_other uuid, vehicle_b uuid,
  driver_a uuid, driver_a_other uuid, driver_b uuid,
  group_a1 uuid, group_a2 uuid, outbound_a1 uuid, return_a1 uuid,
  outbound_a2 uuid, return_a2 uuid,
  run_nov uuid, run_dec uuid, run_other_vehicle uuid, run_other_adda uuid,
  earning_nov uuid, earning_dec uuid, earning_other_vehicle uuid, earning_other_adda uuid,
  voucher_a1 bigint, voucher_a2 bigint, payment_nov bigint, payment_dec bigint
) ON COMMIT PRESERVE ROWS;
INSERT INTO pg_temp.overall_salary_test_ids (
  user_a,user_b,adda_a,adda_b,vehicle_a,vehicle_a_other,vehicle_b,
  driver_a,driver_a_other,driver_b,group_a1,group_a2,outbound_a1,return_a1,
  outbound_a2,return_a2,run_nov,run_dec,run_other_vehicle,run_other_adda,
  earning_nov,earning_dec,earning_other_vehicle,earning_other_adda
)
SELECT gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid();
GRANT SELECT,UPDATE ON pg_temp.overall_salary_test_ids TO authenticated;

DO $fixtures$
DECLARE x record;
BEGIN
  SELECT * INTO STRICT x FROM pg_temp.overall_salary_test_ids;

  INSERT INTO auth.users(id,email,created_at,updated_at)
  VALUES (x.user_a,'ut-codex-overall-salary-rollback-20261213-a@example.invalid',now(),now()),
         (x.user_b,'ut-codex-overall-salary-rollback-20261213-b@example.invalid',now(),now());
  INSERT INTO public.addas(id,name)
  VALUES (x.adda_a,'UT-CODEX-OVERALL-SALARY-ROLLBACK-20261213-A'),
         (x.adda_b,'UT-CODEX-OVERALL-SALARY-ROLLBACK-20261213-B');
  INSERT INTO public.profiles(id,adda_id,full_name,role,is_active)
  VALUES (x.user_a,x.adda_a,'UT Overall Salary Admin A','adda_admin',true),
         (x.user_b,x.adda_b,'UT Overall Salary Admin B','adda_admin',true);
  INSERT INTO public.vehicles(id,adda_id,vehicle_no)
  VALUES (x.vehicle_a,x.adda_a,'UT-OVS-ROLLBACK-VEHICLE-A'),
         (x.vehicle_a_other,x.adda_a,'UT-OVS-ROLLBACK-VEHICLE-A2'),
         (x.vehicle_b,x.adda_b,'UT-OVS-ROLLBACK-VEHICLE-B');
  INSERT INTO public.drivers(id,adda_id,name)
  VALUES (x.driver_a,x.adda_a,'UT-OVS-ROLLBACK-DRIVER-A'),
         (x.driver_a_other,x.adda_a,'UT-OVS-ROLLBACK-DRIVER-A2'),
         (x.driver_b,x.adda_b,'UT-OVS-ROLLBACK-DRIVER-B');

  INSERT INTO public.bookings(id,adda_id,bilty_group_id,trip_type,vehicle_id,booking_no,booking_date,departure_date,arrival_date)
  VALUES (x.outbound_a1,x.adda_a,x.group_a1,'outbound',x.vehicle_a,'UT-OVS-ROLLBACK-20261213-O1','2026-12-12','2026-12-12','2026-12-13'),
         (x.outbound_a2,x.adda_a,x.group_a2,'outbound',x.vehicle_a,'UT-OVS-ROLLBACK-20261213-O2','2026-12-12','2026-12-12','2026-12-13');
  INSERT INTO public.bilty_movement_groups(id,adda_id,outbound_bilty_id,status,completed_at)
  VALUES (x.group_a1,x.adda_a,x.outbound_a1,'open',NULL),
         (x.group_a2,x.adda_a,x.outbound_a2,'open',NULL);
  INSERT INTO public.bookings(id,adda_id,bilty_group_id,trip_type,vehicle_id,booking_no,booking_date,departure_date,arrival_date)
  VALUES (x.return_a1,x.adda_a,x.group_a1,'return',x.vehicle_a,'UT-OVS-ROLLBACK-20261213-R1','2026-12-13','2026-12-12','2026-12-13'),
         (x.return_a2,x.adda_a,x.group_a2,'return',x.vehicle_a,'UT-OVS-ROLLBACK-20261213-R2','2026-12-13','2026-12-12','2026-12-13');
  UPDATE public.bilty_movement_groups SET status='completed',completed_at=now()
  WHERE id IN(x.group_a1,x.group_a2);

  PERFORM set_config('request.jwt.claim.sub',x.user_a::text,true);
  PERFORM set_config('ut.driver_salary_sync','on',true);
  PERFORM set_config('ut.driver_accounting_sync','on',true);
  INSERT INTO public.driver_salary_runs(
    id,adda_id,driver_id,salary_month,period_start,period_end,monthly_salary_rate,
    duty_days,paid_leave_days,auto_payable_days,payable_days,basic_salary,
    trip_pay,bonus_allowance,other_earnings,deduction_fine,advance_adjusted,
    earned_before_deductions,gross_expense,net_payable,request_hash,created_by,updated_by
  ) VALUES
    (x.run_nov,x.adda_a,x.driver_a,'2026-11-01','2026-11-01','2026-11-30',35000,30,0,30,30,35000,0,0,0,0,0,35000,35000,35000,'UT-OVS-RUN-NOV-2026',x.user_a,x.user_a),
    (x.run_dec,x.adda_a,x.driver_a,'2026-12-01','2026-12-01','2026-12-31',35000,30,0,30,30,35000,0,0,0,0,0,35000,35000,35000,'UT-OVS-RUN-DEC-2026',x.user_a,x.user_a),
    (x.run_other_vehicle,x.adda_a,x.driver_a_other,'2026-11-01','2026-11-01','2026-11-30',35000,30,0,30,30,35000,0,0,0,0,0,35000,35000,35000,'UT-OVS-RUN-OTHER-VEHICLE',x.user_a,x.user_a);
  INSERT INTO public.driver_salary_run_vehicles(adda_id,driver_id,salary_run_id,vehicle_id,duty_day_weight)
  VALUES (x.adda_a,x.driver_a,x.run_nov,x.vehicle_a,30),
         (x.adda_a,x.driver_a,x.run_dec,x.vehicle_a,30),
         (x.adda_a,x.driver_a_other,x.run_other_vehicle,x.vehicle_a_other,30);
  INSERT INTO public.driver_earnings(
    id,adda_id,driver_id,vehicle_id,salary_date,salary_month,period_start,period_end,
    earning_type,basic_salary,trip_pay,bonus_allowance,other_earnings,deduction_fine,
    earned_before_deductions,gross_expense,advance_adjusted,net_payable,paid_amount,
    remaining_amount,payment_status,salary_run_id,salary_allocation_weight,remarks
  ) VALUES
    (x.earning_nov,x.adda_a,x.driver_a,x.vehicle_a,'2026-11-30','2026-11-01','2026-11-01','2026-11-30','monthly_salary',35000,0,0,0,0,35000,35000,0,35000,0,35000,'unpaid',x.run_nov,30,'runtime rollback fixture'),
    (x.earning_dec,x.adda_a,x.driver_a,x.vehicle_a,'2026-12-13','2026-12-01','2026-12-01','2026-12-31','monthly_salary',35000,0,0,0,0,35000,35000,0,35000,0,35000,'unpaid',x.run_dec,30,'runtime rollback fixture'),
    (x.earning_other_vehicle,x.adda_a,x.driver_a_other,x.vehicle_a_other,'2026-11-30','2026-11-01','2026-11-01','2026-11-30','monthly_salary',35000,0,0,0,0,35000,35000,0,35000,0,35000,'unpaid',x.run_other_vehicle,30,'runtime rollback fixture');

  PERFORM set_config('request.jwt.claim.sub',x.user_b::text,true);
  INSERT INTO public.driver_salary_runs(
    id,adda_id,driver_id,salary_month,period_start,period_end,monthly_salary_rate,
    duty_days,paid_leave_days,auto_payable_days,payable_days,basic_salary,
    trip_pay,bonus_allowance,other_earnings,deduction_fine,advance_adjusted,
    earned_before_deductions,gross_expense,net_payable,request_hash,created_by,updated_by
  ) VALUES (x.run_other_adda,x.adda_b,x.driver_b,'2026-11-01','2026-11-01','2026-11-30',35000,30,0,30,30,35000,0,0,0,0,0,35000,35000,35000,'UT-OVS-RUN-OTHER-ADDA',x.user_b,x.user_b);
  INSERT INTO public.driver_salary_run_vehicles(adda_id,driver_id,salary_run_id,vehicle_id,duty_day_weight)
  VALUES (x.adda_b,x.driver_b,x.run_other_adda,x.vehicle_b,30);
  INSERT INTO public.driver_earnings(
    id,adda_id,driver_id,vehicle_id,salary_date,salary_month,period_start,period_end,
    earning_type,basic_salary,trip_pay,bonus_allowance,other_earnings,deduction_fine,
    earned_before_deductions,gross_expense,advance_adjusted,net_payable,paid_amount,
    remaining_amount,payment_status,salary_run_id,salary_allocation_weight,remarks
  ) VALUES (x.earning_other_adda,x.adda_b,x.driver_b,x.vehicle_b,'2026-11-30','2026-11-01','2026-11-01','2026-11-30','monthly_salary',35000,0,0,0,0,35000,35000,0,35000,0,35000,'unpaid',x.run_other_adda,30,'runtime rollback fixture');
END
$fixtures$;

DO $runtime$
DECLARE
  x record;
  voucher_a1 bigint;
  voucher_a2 bigint;
  payment_nov bigint;
  payment_dec bigint;
  payment_count_before bigint;
  payment_amount_before numeric;
  allocation_count_before bigint;
  allocation_amount_before numeric;
  payment_cashbook_count_before bigint;
  payment_cashbook_amount_before numeric;
  earning_paid_before numeric;
  earning_remaining_before numeric;
  salary_item_count integer;
  link_count integer;
  cashbook_voucher_amount numeric;
BEGIN
  SELECT * INTO STRICT x FROM pg_temp.overall_salary_test_ids;
  PERFORM set_config('request.jwt.claim.sub',x.user_a::text,true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  voucher_a1:=public.save_voucher_with_movement_group(NULL,'UT-OVS-ROLLBACK-20261213-V1','2026-12-13','2026-12-13','rollback test',x.group_a1,ARRAY[]::text[])::bigint;
  voucher_a2:=public.save_voucher_with_movement_group(NULL,'UT-OVS-ROLLBACK-20261213-V2','2026-12-13','2026-12-13','rollback test',x.group_a2,ARRAY[]::text[])::bigint;
  EXECUTE 'RESET ROLE';
  INSERT INTO public.expense_items(expense_id,expense_class,expense_type,amount,payment_method,remarks)
  VALUES(voucher_a1,'regular_trip','Fuel',12000,'Cash','runtime rollback unrelated expense');
  EXECUTE 'SET LOCAL ROLE authenticated';
  payment_nov:=public.save_driver_payment(NULL,x.driver_a,'2026-12-13',0,35000,'Cash','UT-OVS-ROLLBACK-PAY-NOV','runtime rollback payment');
  payment_dec:=public.save_driver_payment(NULL,x.driver_a,'2026-12-13',0,35000,'Cash','UT-OVS-ROLLBACK-PAY-DEC','runtime rollback payment');
  EXECUTE 'RESET ROLE';
  IF (SELECT count(*) FROM public.driver_earnings WHERE id IN(x.earning_nov,x.earning_dec)
      AND gross_expense=35000 AND paid_amount=35000 AND remaining_amount=0 AND payment_status='paid')<>2 THEN
    RAISE EXCEPTION 'OVERALL_RUNTIME_TWO_MONTHLY_EARNINGS_NOT_FULLY_PAID';
  END IF;
  SELECT count(*),coalesce(sum(amount),0) INTO payment_count_before,payment_amount_before
  FROM public.driver_payments WHERE id IN(payment_nov,payment_dec);
  SELECT count(*),coalesce(sum(allocation.amount),0) INTO allocation_count_before,allocation_amount_before
  FROM public.driver_payment_allocations allocation WHERE allocation.payment_id IN(payment_nov,payment_dec);
  SELECT count(*),coalesce(sum(cashbook.amount),0) INTO payment_cashbook_count_before,payment_cashbook_amount_before
  FROM public.cashbook_entries cashbook WHERE cashbook.reference_type='driver_payment'
    AND cashbook.reference_id IN(payment_nov::text,payment_dec::text);
  RAISE NOTICE 'Fixture totals: payments=%/%, allocations=%/%, payment_cashbook=%/%',
    payment_count_before,payment_amount_before,allocation_count_before,allocation_amount_before,
    payment_cashbook_count_before,payment_cashbook_amount_before;
  RAISE NOTICE 'Synthetic driver Cashbook rows by type: %',
    (SELECT coalesce(string_agg(reference_type||'='||row_count::text||'/'||coalesce(amount_total,0)::text,','),'none')
       FROM (SELECT reference_type,count(*) AS row_count,sum(amount) AS amount_total
             FROM public.cashbook_entries WHERE driver_id=x.driver_a GROUP BY reference_type) rows_by_type);
  RAISE NOTICE 'Synthetic payment fields: count=% total=% cash_now=% advance=%',
    (SELECT count(*) FROM public.driver_payments WHERE id IN(payment_nov,payment_dec)),
    (SELECT coalesce(sum(amount),0) FROM public.driver_payments WHERE id IN(payment_nov,payment_dec)),
    (SELECT coalesce(sum(payment_now),0) FROM public.driver_payments WHERE id IN(payment_nov,payment_dec)),
    (SELECT coalesce(sum(advance_used),0) FROM public.driver_payments WHERE id IN(payment_nov,payment_dec));
  IF payment_count_before<>2 OR payment_amount_before<>70000 OR allocation_amount_before<>70000
     OR payment_cashbook_count_before<>2 OR payment_cashbook_amount_before<>70000 THEN
    RAISE EXCEPTION 'OVERALL_RUNTIME_PAYMENT_ALLOCATION_OR_CASHBOOK_FIXTURE_INVALID';
  END IF;
  SELECT coalesce(sum(paid_amount),0),coalesce(sum(remaining_amount),0)
  INTO earning_paid_before,earning_remaining_before
  FROM public.driver_earnings WHERE id IN(x.earning_nov,x.earning_dec);

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM public.sync_overall_voucher_driver_earnings(voucher_a1,ARRAY[x.earning_nov,x.earning_dec]::uuid[]);
  EXECUTE 'RESET ROLE';
  SELECT count(*)::integer INTO salary_item_count FROM public.expense_items
  WHERE expense_id=voucher_a1 AND expense_type='Driver Salary' AND expense_class='vehicle_periodic' AND amount=70000;
  SELECT count(*)::integer INTO link_count FROM public.voucher_driver_earnings
  WHERE voucher_id=voucher_a1 AND driver_earning_id IN(x.earning_nov,x.earning_dec);
  SELECT coalesce(sum(amount),0) INTO cashbook_voucher_amount FROM public.cashbook_entries
  WHERE reference_type='voucher' AND reference_id=voucher_a1::text;
  IF salary_item_count<>1 OR link_count<>2 OR cashbook_voucher_amount<>12000 THEN
    RAISE EXCEPTION 'OVERALL_RUNTIME_ATTACH_TOTAL_LINK_OR_VOUCHER_CASHBOOK_MISMATCH';
  END IF;

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM public.sync_overall_voucher_driver_earnings(voucher_a1,ARRAY[x.earning_nov,x.earning_dec]::uuid[]);
  EXECUTE 'RESET ROLE';
  IF (SELECT count(*) FROM public.expense_items WHERE expense_id=voucher_a1 AND expense_type='Driver Salary')<>1
     OR (SELECT count(*) FROM public.voucher_driver_earnings WHERE voucher_id=voucher_a1)<>2 THEN
    RAISE EXCEPTION 'OVERALL_RUNTIME_REPEATED_SAVE_NOT_IDEMPOTENT';
  END IF;

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM public.sync_overall_voucher_driver_earnings(voucher_a1,ARRAY[x.earning_dec]::uuid[]);
  EXECUTE 'RESET ROLE';
  IF (SELECT amount FROM public.expense_items WHERE expense_id=voucher_a1 AND expense_type='Driver Salary')<>35000
     OR (SELECT count(*) FROM public.voucher_driver_earnings WHERE voucher_id=voucher_a1)<>1
     OR NOT EXISTS(SELECT 1 FROM public.voucher_driver_earnings WHERE voucher_id=voucher_a1 AND driver_earning_id=x.earning_dec) THEN
    RAISE EXCEPTION 'OVERALL_RUNTIME_REPLACE_SELECTION_MISMATCH';
  END IF;

  BEGIN
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.sync_overall_voucher_driver_earnings(voucher_a1,ARRAY[x.earning_other_vehicle]::uuid[]);
    RAISE EXCEPTION 'OVERALL_RUNTIME_WRONG_VEHICLE_WAS_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '23514' THEN NULL;
  END;
  BEGIN
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.sync_overall_voucher_driver_earnings(voucher_a1,ARRAY[x.earning_other_adda]::uuid[]);
    RAISE EXCEPTION 'OVERALL_RUNTIME_CROSS_ADDA_WAS_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '23514' THEN NULL;
  END;
  BEGIN
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.sync_overall_voucher_driver_earnings(voucher_a2,ARRAY[x.earning_dec]::uuid[]);
    RAISE EXCEPTION 'OVERALL_RUNTIME_ALREADY_ATTACHED_EARNING_WAS_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '23514' THEN NULL;
  END;

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM public.sync_overall_voucher_driver_earnings(voucher_a1,ARRAY[]::uuid[]);
  PERFORM public.sync_overall_voucher_driver_earnings(voucher_a1,ARRAY[]::uuid[]);
  EXECUTE 'RESET ROLE';
  IF EXISTS(SELECT 1 FROM public.expense_items WHERE expense_id=voucher_a1 AND expense_type='Driver Salary')
     OR EXISTS(SELECT 1 FROM public.voucher_driver_earnings WHERE voucher_id=voucher_a1)
     OR NOT EXISTS(SELECT 1 FROM public.expense_items WHERE expense_id=voucher_a1 AND expense_type='Fuel' AND amount=12000)
     OR (SELECT coalesce(sum(amount),0) FROM public.cashbook_entries WHERE reference_type='voucher' AND reference_id=voucher_a1::text)<>12000 THEN
    RAISE EXCEPTION 'OVERALL_RUNTIME_EMPTY_SELECTION_DID_NOT_CLEAR_ONLY_SALARY_REFERENCES';
  END IF;
  IF (SELECT count(*) FROM public.driver_payments WHERE id IN(payment_nov,payment_dec))<>payment_count_before
     OR (SELECT coalesce(sum(amount),0) FROM public.driver_payments WHERE id IN(payment_nov,payment_dec))<>payment_amount_before
     OR (SELECT count(*) FROM public.driver_payment_allocations WHERE payment_id IN(payment_nov,payment_dec))<>allocation_count_before
     OR (SELECT coalesce(sum(amount),0) FROM public.driver_payment_allocations WHERE payment_id IN(payment_nov,payment_dec))<>allocation_amount_before
     OR (SELECT count(*) FROM public.cashbook_entries WHERE reference_type='driver_payment' AND reference_id IN(payment_nov::text,payment_dec::text))<>payment_cashbook_count_before
     OR (SELECT coalesce(sum(amount),0) FROM public.cashbook_entries WHERE reference_type='driver_payment' AND reference_id IN(payment_nov::text,payment_dec::text))<>payment_cashbook_amount_before
     OR (SELECT coalesce(sum(paid_amount),0) FROM public.driver_earnings WHERE id IN(x.earning_nov,x.earning_dec))<>earning_paid_before
     OR (SELECT coalesce(sum(remaining_amount),0) FROM public.driver_earnings WHERE id IN(x.earning_nov,x.earning_dec))<>earning_remaining_before THEN
    RAISE EXCEPTION 'OVERALL_RUNTIME_SALARY_PAYMENTS_ALLOCATIONS_OR_CASHBOOK_CHANGED';
  END IF;

  PERFORM set_config('ut.owner_gari_foundation_sync','on',true);
  INSERT INTO public.vehicle_chakkar_settlements(
    adda_id,vehicle_id,movement_group_id,voucher_id,return_bilty_id,chakkar_date,accounting_month,
    vehicle_freight,regular_expense_amount,vehicle_periodic_expense_amount,total_expense_amount,
    net_vehicle_amount,finalized_at,finalized_by,accounting_version
  ) VALUES(x.adda_a,x.vehicle_a,x.group_a2,voucher_a2,x.return_a2,'2026-12-13','2026-12-01',0,0,0,0,0,now(),x.user_a,1);
  BEGIN
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM public.sync_overall_voucher_driver_earnings(voucher_a2,ARRAY[x.earning_nov]::uuid[]);
    RAISE EXCEPTION 'OVERALL_RUNTIME_FINALIZED_VOUCHER_MUTATION_WAS_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '23514' THEN NULL;
  END;

  RAISE NOTICE 'PASS: Overall salary attachment/replace/empty/idempotency, tenant/vehicle/attachment/finalization guards, payment allocations, driver Cashbook, and Voucher Cashbook';
END
$runtime$;

ROLLBACK;

DO $cleanup_check$
BEGIN
  IF EXISTS (SELECT 1 FROM public.addas WHERE name LIKE 'UT-CODEX-OVERALL-SALARY-ROLLBACK-20261213-%')
     OR EXISTS (SELECT 1 FROM auth.users WHERE email LIKE 'ut-codex-overall-salary-rollback-20261213-%@example.invalid')
     OR EXISTS (SELECT 1 FROM public.expenses WHERE expense_no LIKE 'UT-OVS-ROLLBACK-20261213-%')
     OR EXISTS (SELECT 1 FROM public.driver_payments WHERE reference_no LIKE 'UT-OVS-ROLLBACK-PAY-%')
     OR EXISTS (SELECT 1 FROM public.driver_salary_runs WHERE request_hash LIKE 'UT-OVS-RUN-%') THEN
    RAISE EXCEPTION 'OVERALL_SALARY_RUNTIME_ROLLBACK_CLEANUP_FAILED';
  END IF;
  RAISE NOTICE 'PASS: rollback removed all synthetic fixtures and payment/cashbook side effects';
END
$cleanup_check$;
