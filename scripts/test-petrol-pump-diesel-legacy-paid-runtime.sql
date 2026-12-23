-- Rollback-only PostgreSQL runtime regression for Loading and Manual Diesel
-- legacy-paid accounting plus exact-target installments. Run only via docker
-- exec against the verified local UT Software PostgreSQL 17 container.
\set ON_ERROR_STOP on

BEGIN;

DO $local_guard$
BEGIN
  IF current_database()<>'postgres'
     OR current_setting('server_version_num')::integer/10000<>17
     OR inet_server_addr() IS NOT NULL THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_LOCAL_POSTGRES_17_SOCKET_REQUIRED';
  END IF;
  IF to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)') IS NULL
     OR to_regprocedure('public.ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean)') IS NULL
     OR to_regprocedure('public.get_petrol_pump_vehicle_diesel_statement(uuid,uuid)') IS NULL
     OR to_regprocedure('public.save_manual_voucher_draft_with_diesel(uuid,uuid,bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date,jsonb)') IS NULL
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_attribute a
       WHERE a.attrelid='public.diesel_entries'::regclass AND a.attname='legacy_paid_amount'
         AND a.attnum>0 AND NOT a.attisdropped) THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_REQUIRED_OBJECT_MISSING';
  END IF;
  IF NOT pg_catalog.has_function_privilege('authenticated',
       'public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)'::regprocedure,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role',
       'public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)'::regprocedure,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',
       'public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)'::regprocedure,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated',
       'public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)'::regprocedure,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',
       'public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)'::regprocedure,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',
       'public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)'::regprocedure,'EXECUTE')
     OR EXISTS(
       SELECT 1 FROM pg_catalog.pg_proc procedure_row,
         LATERAL pg_catalog.aclexplode(coalesce(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) acl_row
       WHERE procedure_row.oid='public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)'::regprocedure
         AND acl_row.privilege_type='EXECUTE' AND acl_row.grantee=0
     ) THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_RUNTIME_GENERIC_ACL_CONTRACT_FAILED';
  END IF;
  RAISE NOTICE 'PASS: generic writer preserves authenticated/service_role EXECUTE and denies anon/PUBLIC; exact-target RPC remains authenticated-only';
  IF EXISTS (SELECT 1 FROM public.addas WHERE name LIKE 'UT-LPD-RUNTIME-ROLLBACK-%')
     OR EXISTS (SELECT 1 FROM auth.users WHERE email LIKE 'ut-lpd-runtime-rollback-%@example.invalid')
     OR EXISTS (SELECT 1 FROM public.expenses WHERE expense_no LIKE 'UT-LPD-RUNTIME-ROLLBACK-%')
     OR EXISTS (SELECT 1 FROM public.diesel_entries WHERE slip_no LIKE 'UT-LPD-RUNTIME-ROLLBACK-%')
     OR EXISTS (SELECT 1 FROM public.petrol_pump_payments WHERE reference_no LIKE 'UT-LPD-RUNTIME-ROLLBACK-%') THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_MARKER_CONFLICT';
  END IF;
END;
$local_guard$;

DO $runtime$
DECLARE
  actor_id uuid:=pg_catalog.gen_random_uuid();
  adda_id uuid:=pg_catalog.gen_random_uuid();
  driver_id uuid:=pg_catalog.gen_random_uuid();
  vehicle_id uuid:=pg_catalog.gen_random_uuid();
  locked_vehicle_id uuid:=pg_catalog.gen_random_uuid();
  loading_pump_id uuid:=pg_catalog.gen_random_uuid();
  manual_pump_id uuid:=pg_catalog.gen_random_uuid();
  booking_id uuid:=pg_catalog.gen_random_uuid();
  return_booking_id uuid:=pg_catalog.gen_random_uuid();
  movement_group_id uuid:=pg_catalog.gen_random_uuid();
  loading_id bigint;
  loading_voucher_id bigint;
  loading_item_target bigint;
  loading_item_older bigint;
  loading_item_full bigint;
  date_guard_item bigint;
  fifo_guard_item_earlier bigint;
  fifo_guard_item_target bigint;
  loading_entry_target bigint;
  loading_entry_older bigint;
  loading_entry_full bigint;
  date_guard_entry bigint;
  fifo_guard_entry_earlier bigint;
  fifo_guard_entry_target bigint;
  created_manual_voucher_id bigint;
  manual_entry_initial bigint;
  manual_entry_added bigint;
  manual_item_initial bigint;
  manual_initial_payment_id bigint;
  manual_request uuid:=pg_catalog.gen_random_uuid();
  manual_row_initial uuid:=pg_catalog.gen_random_uuid();
  manual_row_added uuid:=pg_catalog.gen_random_uuid();
  installment_request_one uuid:=pg_catalog.gen_random_uuid();
  installment_request_two uuid:=pg_catalog.gen_random_uuid();
  first_payment_id bigint;
  second_payment_id bigint;
  date_guard_first_payment_id bigint;
  date_guard_payment_id bigint;
  locked_manual_voucher_id bigint;
  locked_manual_entry_id bigint;
  locked_manual_payment_id bigint;
  locked_payment_allocations_before jsonb;
  locked_payment_allocations_after jsonb;
  locked_payment_cashbook_before integer;
  locked_payment_cashbook_after integer;
  locked_payment_date_before date;
  locked_payment_amount_before numeric(14,2);
  fifo_guard_payment_id bigint;
  fifo_guard_target_payment_id bigint;
  fifo_guard_allocations_before jsonb;
  fifo_guard_result jsonb;
  result_payload jsonb;
  retry_payload jsonb;
  manual_rows jsonb;
  paid_value numeric(14,2);
  legacy_value numeric(14,2);
  allocated_value numeric(14,2);
  remaining_value numeric(14,2);
  loading_voucher_source text;
  history_count integer;
  raised boolean;
  generic_backdate_blocked boolean;
  error_message text;
  expense_no_value text:='UT-LPD-RUNTIME-ROLLBACK-'||pg_catalog.gen_random_uuid()::text;
  manual_expense_no text:='UT-LPD-RUNTIME-ROLLBACK-MANUAL-'||pg_catalog.gen_random_uuid()::text;
  locked_manual_expense_no text:='UT-LPD-RUNTIME-ROLLBACK-LOCKED-'||pg_catalog.gen_random_uuid()::text;
  locked_manual_request uuid:=pg_catalog.gen_random_uuid();
  locked_manual_row uuid:=pg_catalog.gen_random_uuid();
  date_guard_request_one uuid:=pg_catalog.gen_random_uuid();
  date_guard_request_two uuid:=pg_catalog.gen_random_uuid();
  fifo_guard_request uuid:=pg_catalog.gen_random_uuid();
  fifo_guard_reference text:='UT-LPD-RUNTIME-ROLLBACK-FIFO-BASE-'||pg_catalog.gen_random_uuid()::text;
  fifo_guard_target_reference text:='UT-LPD-RUNTIME-ROLLBACK-FIFO-TARGET-'||pg_catalog.gen_random_uuid()::text;
  date_guard_retry jsonb;
BEGIN
  INSERT INTO auth.users(id,email,created_at,updated_at)
  VALUES(actor_id,'ut-lpd-runtime-rollback-'||actor_id::text||'@example.invalid',now(),now());
  INSERT INTO public.addas(id,name) VALUES(adda_id,'UT-LPD-RUNTIME-ROLLBACK-'||actor_id::text);
  INSERT INTO public.profiles(id,adda_id,full_name,role,is_active)
  VALUES(actor_id,adda_id,'UT Legacy Diesel Rollback Admin','adda_admin',true);
  INSERT INTO public.drivers(id,adda_id,name) VALUES(driver_id,adda_id,'UT Legacy Diesel Rollback Driver');
  INSERT INTO public.vehicles(id,adda_id,vehicle_no)
  VALUES(vehicle_id,adda_id,'UT-LPD-'||pg_catalog.left(actor_id::text,8)),
        (locked_vehicle_id,adda_id,'UT-LPD-LOCK-'||pg_catalog.left(actor_id::text,8));
  -- The pump ownership trigger requires the same active Adda Admin JWT
  -- context as the application. Set it before inserting synthetic pumps.
  PERFORM pg_catalog.set_config('request.jwt.claim.sub',actor_id::text,true);
  PERFORM pg_catalog.set_config('request.jwt.claim.role','authenticated',true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  INSERT INTO public.petrol_pumps(id,pump_name,adda_id)
  VALUES(loading_pump_id,'UT-LPD-Loading-'||pg_catalog.left(actor_id::text,8),adda_id),
        (manual_pump_id,'UT-LPD-Manual-'||pg_catalog.left(actor_id::text,8),adda_id);
  EXECUTE 'RESET ROLE';
  INSERT INTO public.bookings(id,adda_id,booking_no,booking_date,vehicle_id,bilty_group_id,trip_type,bilty_type)
  VALUES(booking_id,adda_id,'UT-LPD-'||pg_catalog.left(actor_id::text,8),DATE '2026-12-18',vehicle_id,
         movement_group_id,'outbound','self_vehicle');
  INSERT INTO public.bilty_movement_groups(id,adda_id,outbound_bilty_id,status)
  VALUES(movement_group_id,adda_id,booking_id,'open');
  INSERT INTO public.bookings(id,adda_id,booking_no,booking_date,vehicle_id,bilty_group_id,trip_type,bilty_type)
  VALUES(return_booking_id,adda_id,'UT-LPD-R-'||pg_catalog.left(actor_id::text,8),DATE '2026-12-19',vehicle_id,
         movement_group_id,'return','self_vehicle');
  UPDATE public.bilty_movement_groups
  SET status='completed',completed_at=now(),updated_at=now()
  WHERE id=movement_group_id;
  INSERT INTO public.loadings(loading_no,loading_date,vehicle_id,driver_id,booking_id,advance_amount,remaining_amount,payment_status)
  VALUES('UT-LPD-'||pg_catalog.left(actor_id::text,8),DATE '2026-12-18',vehicle_id,driver_id,booking_id,0,0,'unpaid')
  RETURNING id INTO loading_id;

  PERFORM pg_catalog.set_config('request.jwt.claim.sub',actor_id::text,true);
  PERFORM pg_catalog.set_config('request.jwt.claim.role','authenticated',true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  loading_voucher_id:=public.save_voucher_with_movement_group(
    NULL::text,expense_no_value,DATE '2026-12-18',DATE '2026-12-18',
    'Synthetic Loading Voucher Diesel rollback test',movement_group_id,ARRAY[loading_id::text]
  )::bigint;
  SELECT voucher.voucher_source INTO loading_voucher_source
  FROM public.expenses voucher WHERE voucher.id=loading_voucher_id;
  INSERT INTO public.expense_items(expense_id,expense_type,amount,payment_method,remarks,expense_class)
  VALUES(loading_voucher_id,'Fuel',1000,'Cash','legacy-paid target','regular_trip') RETURNING id INTO loading_item_target;
  INSERT INTO public.expense_items(expense_id,expense_type,amount,payment_method,remarks,expense_class)
  VALUES(loading_voucher_id,'Fuel',500,'Cash','older FIFO sibling','regular_trip') RETURNING id INTO loading_item_older;
  INSERT INTO public.expense_items(expense_id,expense_type,amount,payment_method,remarks,expense_class)
  VALUES(loading_voucher_id,'Fuel',300,'Cash','fully legacy-paid entry','regular_trip') RETURNING id INTO loading_item_full;
  INSERT INTO public.diesel_entries(
    expense_id,expense_item_id,entry_date,petrol_pump_id,vehicle_id,driver_id,loading_id,
    slip_no,liters,rate,total_amount,paid_amount,remaining_amount,payment_status,remarks
  ) VALUES(
    loading_voucher_id,loading_item_target,DATE '2026-12-20',loading_pump_id,vehicle_id,driver_id,loading_id,
    'UT-LPD-RUNTIME-ROLLBACK-TARGET',10,100,1000,200,800,'Partial','legacy baseline target'
  ) RETURNING id INTO loading_entry_target;
  INSERT INTO public.diesel_entries(
    expense_id,expense_item_id,entry_date,petrol_pump_id,vehicle_id,driver_id,loading_id,
    slip_no,liters,rate,total_amount,paid_amount,remaining_amount,payment_status,remarks
  ) VALUES(
    loading_voucher_id,loading_item_older,DATE '2026-12-19',loading_pump_id,vehicle_id,driver_id,loading_id,
    'UT-LPD-RUNTIME-ROLLBACK-OLDER',5,100,500,0,500,'Unpaid','older exact-target sibling'
  ) RETURNING id INTO loading_entry_older;
  INSERT INTO public.diesel_entries(
    expense_id,expense_item_id,entry_date,petrol_pump_id,vehicle_id,driver_id,loading_id,
    slip_no,liters,rate,total_amount,paid_amount,remaining_amount,payment_status,remarks
  ) VALUES(
    loading_voucher_id,loading_item_full,DATE '2026-12-21',loading_pump_id,vehicle_id,driver_id,loading_id,
    'UT-LPD-RUNTIME-ROLLBACK-FULL',3,100,300,300,0,'Paid','fully legacy-paid entry'
  ) RETURNING id INTO loading_entry_full;
  INSERT INTO public.expense_items(expense_id,expense_type,amount,payment_method,remarks,expense_class)
  VALUES(loading_voucher_id,'Fuel',181500,'Cash','backdated exact-target guard fixture','regular_trip')
  RETURNING id INTO date_guard_item;
  INSERT INTO public.diesel_entries(
    expense_id,expense_item_id,entry_date,petrol_pump_id,vehicle_id,driver_id,loading_id,
    slip_no,liters,rate,total_amount,paid_amount,remaining_amount,payment_status,remarks
  ) VALUES(
    loading_voucher_id,date_guard_item,DATE '2026-11-25',loading_pump_id,vehicle_id,driver_id,loading_id,
    'UT-LPD-RUNTIME-ROLLBACK-DATE-TARGET',1815,100,181500,0,181500,'Unpaid','date guard exact target'
  ) RETURNING id INTO date_guard_entry;
  raised:=false;
  BEGIN
    PERFORM public.save_voucher_with_movement_group(
      loading_voucher_id::text,expense_no_value,DATE '2026-12-19',DATE '2026-12-19',
      'Synthetic Loading Voucher header edit',movement_group_id,ARRAY[loading_id::text]
    );
  EXCEPTION WHEN SQLSTATE '42501' THEN
    GET STACKED DIAGNOSTICS error_message=MESSAGE_TEXT;
    raised:=true;
  END;
  IF raised THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_NORMAL_NULL_SOURCE_HEADER_EDIT_FAILED: %',error_message;
  END IF;
  SELECT voucher.voucher_source INTO loading_voucher_source
  FROM public.expenses voucher WHERE voucher.id=loading_voucher_id;
  IF loading_voucher_source IS NOT NULL
     OR (SELECT voucher.loading_id FROM public.expenses voucher WHERE voucher.id=loading_voucher_id)<>loading_id
     OR (SELECT voucher.movement_group_id FROM public.expenses voucher WHERE voucher.id=loading_voucher_id)<>movement_group_id
     OR (SELECT pg_catalog.count(*) FROM public.diesel_entries WHERE expense_id=loading_voucher_id)<>4 THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_NORMAL_NULL_SOURCE_EDIT_CHANGED_CONTEXT_OR_DIESEL';
  END IF;
  RAISE NOTICE 'PASS: normal NULL-source Voucher header edit succeeds; source, Loading and movement group remain valid and all four linked Diesel rows are retained';
  EXECUTE 'RESET ROLE';

  raised:=false;
  BEGIN
    UPDATE public.expenses SET voucher_source='manual' WHERE id=loading_voucher_id;
  EXCEPTION WHEN SQLSTATE '42501' THEN
    GET STACKED DIAGNOSTICS error_message=MESSAGE_TEXT;
    raised:=error_message IN('MANUAL_VOUCHER_DRAFT_RPC_REQUIRED','MANUAL_VOUCHER_SOURCE_IS_IMMUTABLE');
  END;
  IF NOT raised OR (SELECT voucher_source FROM public.expenses WHERE id=loading_voucher_id) IS NOT NULL THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_NORMAL_VOUCHER_SOURCE_MUTATION_WAS_NOT_BLOCKED';
  END IF;
  RAISE NOTICE 'PASS: normal Voucher cannot be converted to Manual by direct source mutation';

  IF (SELECT legacy_paid_amount FROM public.diesel_entries WHERE id=loading_entry_target)<>200
     OR (SELECT remaining_amount FROM public.diesel_entries WHERE id=loading_entry_target)<>800
     OR (SELECT legacy_paid_amount FROM public.diesel_entries WHERE id=loading_entry_full)<>300
     OR (SELECT remaining_amount FROM public.diesel_entries WHERE id=loading_entry_full)<>0
     OR (SELECT payment_status FROM public.diesel_entries WHERE id=loading_entry_full)<>'Paid'
     OR (SELECT count(*) FROM public.diesel_entries WHERE expense_id=loading_voucher_id)<>4 THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_LOADING_CAPTURE_OR_HEADER_EDIT_FAILED';
  END IF;
  RAISE NOTICE 'PASS: Loading Paid Amount captured as legacy baseline; full/partial balances and successful header edit retain all four Diesel rows';

  EXECUTE 'SET LOCAL ROLE authenticated';
  -- Establish an existing exact allocation before the later locked Manual
  -- Diesel payment. The backdated target payment must leave both this row and
  -- the later Manual Diesel allocation untouched.
  date_guard_retry:=public.create_petrol_pump_diesel_installment_payment(
    date_guard_request_one,loading_pump_id,adda_id,date_guard_entry,DATE '2026-12-04',100000,'Cash',
    'UT-LPD-RUNTIME-ROLLBACK-DATE-BASE','pre-existing target allocation'
  );
  date_guard_first_payment_id:=(date_guard_retry->>'payment_id')::bigint;
  manual_rows:=pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
    'request_id',locked_manual_row,'diesel_entry_id',NULL,'entry_date',DATE '2026-12-17',
    'petrol_pump_id',loading_pump_id,'liters',2625,'rate',100,'slip_no','UT-LPD-RUNTIME-ROLLBACK-LOCKED-MANUAL',
    'remarks','later locked Manual Diesel payment','payment_date',DATE '2026-12-17','paid_amount',262500,
    'payment_method','Cash','payment_reference','UT-LPD-RUNTIME-ROLLBACK-LOCKED-PAYMENT','payment_remarks','locked Manual Diesel'
  ));
  result_payload:=public.save_manual_voucher_draft_with_diesel(
    locked_manual_request,adda_id,NULL,locked_manual_expense_no,DATE '2026-12-17',locked_vehicle_id,driver_id,1,
    'Manual Diesel later-date lock runtime fixture',
    '[{"freight_type":"outbound","amount":262500,"description":"synthetic locked payment","sequence_no":1}]'::jsonb,
    '[]'::jsonb,DATE '2026-12-17',DATE '2026-12-17',manual_rows
  );
  -- RPCs run as authenticated; raw payment/allocation provenance reads below
  -- run as the trusted fixture role because authenticated intentionally has
  -- no direct SELECT privilege on these protected tables.
  EXECUTE 'RESET ROLE';
  locked_manual_voucher_id:=(result_payload->>'voucher_id')::bigint;
  SELECT (row_value->>'diesel_entry_id')::bigint INTO locked_manual_entry_id
  FROM pg_catalog.jsonb_array_elements(result_payload->'diesel_entries') AS result_row(row_value)
  WHERE row_value->>'request_id'=locked_manual_row::text;
  SELECT initial_link.payment_id INTO locked_manual_payment_id
  FROM public.manual_voucher_diesel_initial_payments initial_link
  WHERE initial_link.diesel_entry_id=locked_manual_entry_id;
  SELECT payment.payment_date,payment.amount INTO locked_payment_date_before,locked_payment_amount_before
  FROM public.petrol_pump_payments payment WHERE payment.id=locked_manual_payment_id;
  SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_array(allocation.diesel_entry_id,allocation.amount)
           ORDER BY allocation.diesel_entry_id),'[]'::jsonb)
  INTO locked_payment_allocations_before
  FROM public.petrol_pump_payment_allocations allocation
  WHERE allocation.payment_id=locked_manual_payment_id;
  SELECT pg_catalog.count(*)::integer INTO locked_payment_cashbook_before
  FROM public.cashbook_entries cashbook
  WHERE cashbook.reference_type='petrol_pump_payment' AND cashbook.reference_id=locked_manual_payment_id::text;
  IF locked_manual_voucher_id IS NULL OR locked_manual_entry_id IS NULL OR locked_manual_payment_id IS NULL
     OR locked_payment_date_before IS DISTINCT FROM DATE '2026-12-17'
     OR locked_payment_amount_before IS DISTINCT FROM 262500
     OR locked_payment_cashbook_before<>1
     OR (SELECT pg_catalog.count(*) FROM public.petrol_pump_payment_allocations allocation
         WHERE allocation.payment_id=locked_manual_payment_id
           AND allocation.diesel_entry_id=locked_manual_entry_id AND allocation.amount=262500)<>1 THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_LOCKED_MANUAL_FIXTURE_FAILED';
  END IF;

  generic_backdate_blocked:=false;
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN
    PERFORM public.save_petrol_pump_payment(
      NULL,loading_pump_id,DATE '2026-12-07',0,40000,'Cash',
      'UT-LPD-RUNTIME-ROLLBACK-GENERIC-BACKDATE','generic path must retain chronology guard'
    );
  EXCEPTION WHEN SQLSTATE '23514' THEN
    GET STACKED DIAGNOSTICS error_message=MESSAGE_TEXT;
    generic_backdate_blocked:=error_message='PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT';
  END;
  EXECUTE 'RESET ROLE';
  IF NOT generic_backdate_blocked
     OR EXISTS (SELECT 1 FROM public.petrol_pump_payments payment
                WHERE payment.reference_no='UT-LPD-RUNTIME-ROLLBACK-GENERIC-BACKDATE') THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_GENERIC_BACKDATE_WAS_NOT_BLOCKED';
  END IF;
  RAISE NOTICE 'PASS: generic pump payment dated 2026-12-07 is still rejected because the same pump has a locked Manual Diesel initial payment dated 2026-12-17';

  EXECUTE 'SET LOCAL ROLE authenticated';
  result_payload:=public.create_petrol_pump_diesel_installment_payment(
    date_guard_request_two,loading_pump_id,adda_id,date_guard_entry,DATE '2026-12-07',40000,'Cash',
    'UT-LPD-RUNTIME-ROLLBACK-DATE-EXACT','backdated exact Diesel target'
  );
  date_guard_payment_id:=(result_payload->>'payment_id')::bigint;
  date_guard_retry:=public.create_petrol_pump_diesel_installment_payment(
    date_guard_request_two,loading_pump_id,adda_id,date_guard_entry,DATE '2026-12-07',40000,'Cash',
    'UT-LPD-RUNTIME-ROLLBACK-DATE-EXACT','backdated exact Diesel target'
  );
  EXECUTE 'RESET ROLE';
  IF (date_guard_retry->>'payment_id')::bigint IS DISTINCT FROM date_guard_payment_id
     OR coalesce((date_guard_retry->>'replayed')::boolean,false) IS DISTINCT FROM true
     OR date_guard_payment_id IS NULL OR date_guard_payment_id=locked_manual_payment_id THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_RETRY_NOT_IDEMPOTENT';
  END IF;
  SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_array(allocation.diesel_entry_id,allocation.amount)
           ORDER BY allocation.diesel_entry_id),'[]'::jsonb)
  INTO locked_payment_allocations_after
  FROM public.petrol_pump_payment_allocations allocation
  WHERE allocation.payment_id=locked_manual_payment_id;
  SELECT pg_catalog.count(*)::integer INTO locked_payment_cashbook_after
  FROM public.cashbook_entries cashbook
  WHERE cashbook.reference_type='petrol_pump_payment' AND cashbook.reference_id=locked_manual_payment_id::text;
  IF locked_payment_allocations_after IS DISTINCT FROM locked_payment_allocations_before
     OR locked_payment_cashbook_after<>locked_payment_cashbook_before
     OR (SELECT payment.payment_date FROM public.petrol_pump_payments payment WHERE payment.id=locked_manual_payment_id)
          IS DISTINCT FROM locked_payment_date_before
     OR (SELECT payment.amount FROM public.petrol_pump_payments payment WHERE payment.id=locked_manual_payment_id)
          IS DISTINCT FROM locked_payment_amount_before
     OR (SELECT pg_catalog.count(*) FROM public.petrol_pump_payment_allocations allocation
         WHERE allocation.payment_id=date_guard_first_payment_id
           AND allocation.diesel_entry_id=date_guard_entry AND allocation.amount=100000)<>1
     OR (SELECT pg_catalog.count(*) FROM public.petrol_pump_payment_allocations allocation
         WHERE allocation.payment_id=date_guard_payment_id
           AND allocation.diesel_entry_id=date_guard_entry AND allocation.amount=40000)<>1
     OR (SELECT pg_catalog.count(*) FROM public.cashbook_entries cashbook
         WHERE cashbook.reference_type='petrol_pump_payment'
           AND cashbook.reference_id=date_guard_payment_id::text AND cashbook.amount=40000)<>1
     OR (SELECT diesel.paid_amount FROM public.diesel_entries diesel WHERE diesel.id=date_guard_entry)<>140000
     OR (SELECT diesel.remaining_amount FROM public.diesel_entries diesel WHERE diesel.id=date_guard_entry)<>41500
     OR (SELECT pg_catalog.count(*) FROM public.petrol_pump_payments payment
         WHERE payment.reference_no='UT-LPD-RUNTIME-ROLLBACK-DATE-EXACT')<>1 THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_ACCOUNTING_OR_LOCKED_HISTORY_CHANGED';
  END IF;
  RAISE NOTICE 'PASS: exact target Diesel entry accepts 2026-12-07 Rs. 40,000 installment; prior Rs. 100,000 allocation and 2026-12-17 Manual Diesel payment remain unchanged; outstanding is Rs. 41,500; retry creates no duplicate';

  EXECUTE 'SET LOCAL ROLE authenticated';
  raised:=false;
  BEGIN
    PERFORM public.create_petrol_pump_diesel_installment_payment(
      pg_catalog.gen_random_uuid(),loading_pump_id,adda_id,date_guard_entry,DATE '2026-12-08',41501,'Cash',
      'UT-LPD-RUNTIME-ROLLBACK-DATE-OVERPAY','must be rejected'
    );
  EXCEPTION WHEN SQLSTATE '22023' THEN
    GET STACKED DIAGNOSTICS error_message=MESSAGE_TEXT;
    raised:=error_message='PETROL_DIESEL_INSTALLMENT_EXCEEDS_OUTSTANDING';
  END;
  EXECUTE 'RESET ROLE';
  IF NOT raised OR EXISTS (SELECT 1 FROM public.petrol_pump_payments payment
    WHERE payment.reference_no='UT-LPD-RUNTIME-ROLLBACK-DATE-OVERPAY') THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_OVERPAYMENT_NOT_REJECTED';
  END IF;
  RAISE NOTICE 'PASS: backdated exact-target overpayment is rejected without creating a payment';

  -- A separate pump fixture proves a backdated exact-target operation leaves
  -- an older generic FIFO allocation unchanged. The private generic write can
  -- transiently rebuild as FIFO before the exact-target row is inserted; the
  -- second authoritative rebuild must restore the old allocation before the
  -- snapshot comparison. A valid final state must therefore succeed.
  EXECUTE 'RESET ROLE';
  INSERT INTO public.expense_items(expense_id,expense_type,amount,payment_method,remarks,expense_class)
  VALUES(loading_voucher_id,'Fuel',500,'Cash','FIFO mutation fixture earlier entry','regular_trip')
  RETURNING id INTO fifo_guard_item_earlier;
  INSERT INTO public.expense_items(expense_id,expense_type,amount,payment_method,remarks,expense_class)
  VALUES(loading_voucher_id,'Fuel',1000,'Cash','FIFO mutation fixture exact target','regular_trip')
  RETURNING id INTO fifo_guard_item_target;
  INSERT INTO public.diesel_entries(
    expense_id,expense_item_id,entry_date,petrol_pump_id,vehicle_id,driver_id,loading_id,
    slip_no,liters,rate,total_amount,paid_amount,remaining_amount,payment_status,remarks
  ) VALUES(
    loading_voucher_id,fifo_guard_item_earlier,DATE '2026-12-05',manual_pump_id,vehicle_id,driver_id,loading_id,
    'UT-LPD-RUNTIME-ROLLBACK-FIFO-EARLIER',5,100,500,0,500,'Unpaid','FIFO snapshot earlier row'
  ) RETURNING id INTO fifo_guard_entry_earlier;
  INSERT INTO public.diesel_entries(
    expense_id,expense_item_id,entry_date,petrol_pump_id,vehicle_id,driver_id,loading_id,
    slip_no,liters,rate,total_amount,paid_amount,remaining_amount,payment_status,remarks
  ) VALUES(
    loading_voucher_id,fifo_guard_item_target,DATE '2026-12-20',manual_pump_id,vehicle_id,driver_id,loading_id,
    'UT-LPD-RUNTIME-ROLLBACK-FIFO-TARGET',10,100,1000,0,1000,'Unpaid','FIFO snapshot target row'
  ) RETURNING id INTO fifo_guard_entry_target;
  PERFORM pg_catalog.set_config('request.jwt.claim.sub',actor_id::text,true);
  PERFORM pg_catalog.set_config('request.jwt.claim.role','authenticated',true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  fifo_guard_payment_id:=public.save_petrol_pump_payment(
    NULL,manual_pump_id,DATE '2026-12-15',0,300,'Cash',fifo_guard_reference,'FIFO snapshot pre-existing payment'
  );
  EXECUTE 'RESET ROLE';
  SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_array(allocation.diesel_entry_id,allocation.amount)
           ORDER BY allocation.diesel_entry_id),'[]'::jsonb)
  INTO fifo_guard_allocations_before
  FROM public.petrol_pump_payment_allocations allocation
  WHERE allocation.payment_id=fifo_guard_payment_id;
  IF fifo_guard_allocations_before IS DISTINCT FROM pg_catalog.jsonb_build_array(
       pg_catalog.jsonb_build_array(fifo_guard_entry_earlier,300::numeric)) THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_FIFO_BASELINE_FIXTURE_UNEXPECTED';
  END IF;
  EXECUTE 'SET LOCAL ROLE authenticated';
  fifo_guard_result:=public.create_petrol_pump_diesel_installment_payment(
    fifo_guard_request,manual_pump_id,adda_id,fifo_guard_entry_target,DATE '2026-12-07',400,'Cash',
    fifo_guard_target_reference,'exact-target payment preserves prior FIFO allocation'
  );
  fifo_guard_target_payment_id:=(fifo_guard_result->>'payment_id')::bigint;
  EXECUTE 'RESET ROLE';
  IF fifo_guard_target_payment_id IS NULL
     OR NOT EXISTS (SELECT 1 FROM public.petrol_pump_payments payment
                    WHERE payment.id=fifo_guard_target_payment_id AND payment.reference_no=fifo_guard_target_reference)
     OR NOT EXISTS (SELECT 1 FROM public.petrol_pump_payment_diesel_targets target
                    WHERE target.request_id=fifo_guard_request AND target.payment_id=fifo_guard_target_payment_id
                      AND target.diesel_entry_id=fifo_guard_entry_target AND target.amount=400)
     OR (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_array(allocation.diesel_entry_id,allocation.amount)
          ORDER BY allocation.diesel_entry_id),'[]'::jsonb)
         FROM public.petrol_pump_payment_allocations allocation WHERE allocation.payment_id=fifo_guard_payment_id)
          IS DISTINCT FROM fifo_guard_allocations_before
     OR (SELECT pg_catalog.count(*) FROM public.petrol_pump_payment_allocations allocation
         WHERE allocation.payment_id=fifo_guard_target_payment_id
           AND allocation.diesel_entry_id=fifo_guard_entry_target AND allocation.amount=400)<>1
     OR (SELECT pg_catalog.count(*) FROM public.cashbook_entries cashbook
         WHERE cashbook.reference_type='petrol_pump_payment'
           AND cashbook.reference_id=fifo_guard_target_payment_id::text AND cashbook.amount=400)<>1
     OR (SELECT diesel.remaining_amount FROM public.diesel_entries diesel WHERE diesel.id=fifo_guard_entry_target)<>600
     OR (SELECT pg_catalog.count(*) FROM public.cashbook_entries cashbook
         WHERE cashbook.reference_type='petrol_pump_payment' AND cashbook.reference_id=fifo_guard_payment_id::text)<>1 THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_FIFO_PRIOR_ALLOCATION_CHANGED';
  END IF;
  RAISE NOTICE 'PASS: backdated exact-target payment succeeds while preserving the pre-existing generic FIFO allocation and creating only its exact-target allocation and Cashbook row';

  EXECUTE 'SET LOCAL ROLE authenticated';
  result_payload:=public.create_petrol_pump_diesel_installment_payment(
    installment_request_one,loading_pump_id,adda_id,loading_entry_target,DATE '2026-12-22',300,'Cash',
    'UT-LPD-RUNTIME-ROLLBACK-INSTALLMENT-1','first exact-target installment'
  );
  first_payment_id:=(result_payload->>'payment_id')::bigint;
  retry_payload:=public.create_petrol_pump_diesel_installment_payment(
    installment_request_one,loading_pump_id,adda_id,loading_entry_target,DATE '2026-12-22',300,'Cash',
    'UT-LPD-RUNTIME-ROLLBACK-INSTALLMENT-1','first exact-target installment'
  );
  IF (retry_payload->>'payment_id')::bigint IS DISTINCT FROM first_payment_id
     OR coalesce((retry_payload->>'replayed')::boolean,false) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_INSTALLMENT_RETRY_NOT_IDEMPOTENT';
  END IF;
  result_payload:=public.create_petrol_pump_diesel_installment_payment(
    installment_request_two,loading_pump_id,adda_id,loading_entry_target,DATE '2026-12-23',200,'Bank',
    'UT-LPD-RUNTIME-ROLLBACK-INSTALLMENT-2','second exact-target installment'
  );
  second_payment_id:=(result_payload->>'payment_id')::bigint;
  raised:=false;
  BEGIN
    PERFORM public.create_petrol_pump_diesel_installment_payment(
      pg_catalog.gen_random_uuid(),loading_pump_id,adda_id,loading_entry_target,DATE '2026-12-24',301,'Cash',
      'UT-LPD-RUNTIME-ROLLBACK-OVERPAY','must be rejected'
    );
  EXCEPTION WHEN SQLSTATE '22023' THEN
    GET STACKED DIAGNOSTICS error_message=MESSAGE_TEXT;
    raised:=error_message='PETROL_DIESEL_INSTALLMENT_EXCEEDS_OUTSTANDING';
  END;
  IF NOT raised THEN RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_OVERPAYMENT_NOT_REJECTED'; END IF;
  EXECUTE 'RESET ROLE';

  SELECT statement_row.legacy_paid_amount,statement_row.allocated_paid_amount,
         statement_row.effective_paid_amount,statement_row.remaining_amount,
         pg_catalog.jsonb_array_length(statement_row.payment_history)
  INTO legacy_value,allocated_value,paid_value,remaining_value,history_count
  FROM public.get_petrol_pump_vehicle_diesel_statement(loading_pump_id,adda_id) statement_row
  WHERE statement_row.diesel_entry_id=loading_entry_target;
  IF legacy_value<>200 OR allocated_value<>500 OR paid_value<>700 OR remaining_value<>300 OR history_count<>2
     OR (SELECT paid_amount FROM public.get_petrol_pump_vehicle_diesel_outstanding(loading_pump_id,adda_id)
         WHERE diesel_entry_id=loading_entry_target)<>700
     OR (SELECT remaining_amount FROM public.get_petrol_pump_vehicle_diesel_outstanding(loading_pump_id,adda_id)
         WHERE diesel_entry_id=loading_entry_target)<>300 THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_INSTALLMENT_BALANCE_OR_HISTORY_FAILED';
  END IF;
  IF (SELECT count(*) FROM public.petrol_pump_payment_diesel_targets
       WHERE request_id IN(installment_request_one,installment_request_two)
         AND diesel_entry_id=loading_entry_target)<>2
     OR (SELECT count(*) FROM public.petrol_pump_payment_allocations
       WHERE payment_id=first_payment_id AND diesel_entry_id=loading_entry_target AND amount=300)<>1
     OR (SELECT count(*) FROM public.petrol_pump_payment_allocations
       WHERE payment_id=second_payment_id AND diesel_entry_id=loading_entry_target AND amount=200)<>1
     OR EXISTS (SELECT 1 FROM public.petrol_pump_payment_allocations
       WHERE payment_id IN(first_payment_id,second_payment_id) AND diesel_entry_id=loading_entry_older)
     OR (SELECT count(*) FROM public.cashbook_entries
       WHERE reference_type='petrol_pump_payment'
         AND reference_id IN(first_payment_id::text,second_payment_id::text))<>2
     OR (SELECT coalesce(pg_catalog.sum(amount),0) FROM public.cashbook_entries
       WHERE reference_type='petrol_pump_payment'
         AND reference_id IN(first_payment_id::text,second_payment_id::text))<>500 THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_EXACT_TARGET_OR_CASHBOOK_FAILED';
  END IF;
  RAISE NOTICE 'PASS: two exact-target installments, idempotent retry, overpayment rejection, payment history, no older-entry FIFO allocation, and one Cashbook row per payment';

  PERFORM public.rebuild_petrol_pump_accounting(loading_pump_id);
  IF (SELECT legacy_paid_amount FROM public.diesel_entries WHERE id=loading_entry_target)<>200
     OR (SELECT paid_amount FROM public.diesel_entries WHERE id=loading_entry_target)<>700
     OR (SELECT remaining_amount FROM public.diesel_entries WHERE id=loading_entry_target)<>300
     OR (SELECT legacy_paid_amount FROM public.diesel_entries WHERE id=loading_entry_full)<>300
     OR (SELECT paid_amount FROM public.diesel_entries WHERE id=loading_entry_full)<>300
     OR (SELECT remaining_amount FROM public.diesel_entries WHERE id=loading_entry_full)<>0 THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_REBUILD_LOST_BASELINE';
  END IF;
  RAISE NOTICE 'PASS: accounting rebuild preserved both partial and fully paid legacy baselines';

  PERFORM pg_catalog.set_config('request.jwt.claim.sub',actor_id::text,true);
  PERFORM pg_catalog.set_config('request.jwt.claim.role','authenticated',true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  manual_rows:=pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
    'request_id',manual_row_initial,'diesel_entry_id',NULL,'entry_date',DATE '2026-12-24',
    'petrol_pump_id',manual_pump_id,'liters',5,'rate',100,'slip_no','UT-LPD-RUNTIME-ROLLBACK-MANUAL-INITIAL',
    'remarks','manual initial payment provenance','payment_date',DATE '2026-12-24','paid_amount',100,
    'payment_method','Cash','payment_reference','UT-LPD-RUNTIME-ROLLBACK-MANUAL-PAYMENT','payment_remarks','initial payment'
  ));
  result_payload:=public.save_manual_voucher_draft_with_diesel(
    manual_request,adda_id,NULL,manual_expense_no,DATE '2026-12-24',vehicle_id,driver_id,1,
    'Manual Diesel rollback runtime',
    '[{"freight_type":"outbound","amount":1000,"description":"synthetic test","sequence_no":1}]'::jsonb,
    '[]'::jsonb,DATE '2026-12-24',DATE '2026-12-24',manual_rows
  );
  created_manual_voucher_id:=(result_payload->>'voucher_id')::bigint;
  SELECT (row_value->>'diesel_entry_id')::bigint INTO manual_entry_initial
  FROM pg_catalog.jsonb_array_elements(result_payload->'diesel_entries') AS result_row(row_value)
  WHERE row_value->>'request_id'=manual_row_initial::text;
  -- The returned IDs are local values; inspect protected financial rows only
  -- after returning to the trusted fixture role.
  EXECUTE 'RESET ROLE';
  SELECT diesel.expense_item_id INTO manual_item_initial
  FROM public.diesel_entries diesel WHERE diesel.id=manual_entry_initial;
  SELECT initial_link.payment_id INTO manual_initial_payment_id
  FROM public.manual_voucher_diesel_initial_payments initial_link
  WHERE initial_link.diesel_entry_id=manual_entry_initial;

  raised:=false;
  BEGIN
    UPDATE public.expenses SET voucher_source=NULL WHERE id=created_manual_voucher_id;
  EXCEPTION WHEN SQLSTATE '42501' THEN
    GET STACKED DIAGNOSTICS error_message=MESSAGE_TEXT;
    raised:=error_message='MANUAL_VOUCHER_SOURCE_IS_IMMUTABLE';
  END;
  IF NOT raised OR (SELECT voucher_source FROM public.expenses WHERE id=created_manual_voucher_id) IS DISTINCT FROM 'manual' THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_MANUAL_SOURCE_MUTATION_WAS_NOT_BLOCKED';
  END IF;
  RAISE NOTICE 'PASS: existing Manual Voucher source cannot be changed to NULL';
  EXECUTE 'SET LOCAL ROLE authenticated';

  manual_rows:=pg_catalog.jsonb_build_array(
    pg_catalog.jsonb_build_object(
      'request_id',manual_row_initial,'diesel_entry_id',manual_entry_initial,'entry_date',DATE '2026-12-24',
      'petrol_pump_id',manual_pump_id,'liters',5,'rate',100,'slip_no','UT-LPD-RUNTIME-ROLLBACK-MANUAL-INITIAL',
      'remarks','manual initial payment provenance','payment_date',DATE '2026-12-24','paid_amount',100,
      'payment_method','Cash','payment_reference','UT-LPD-RUNTIME-ROLLBACK-MANUAL-PAYMENT','payment_remarks','initial payment'
    ),
    pg_catalog.jsonb_build_object(
      'request_id',manual_row_added,'diesel_entry_id',NULL,'entry_date',DATE '2026-12-25',
      'petrol_pump_id',manual_pump_id,'liters',4,'rate',100,'slip_no','UT-LPD-RUNTIME-ROLLBACK-MANUAL-ADDED',
      'remarks','added to existing draft','payment_date',NULL,'paid_amount',0,
      'payment_method',NULL,'payment_reference',NULL,'payment_remarks',NULL
    )
  );
  result_payload:=public.save_manual_voucher_draft_with_diesel(
    pg_catalog.gen_random_uuid(),adda_id,created_manual_voucher_id,manual_expense_no,DATE '2026-12-24',vehicle_id,driver_id,1,
    'Manual Diesel rollback runtime edit',
    '[{"freight_type":"outbound","amount":1000,"description":"synthetic edit","sequence_no":1}]'::jsonb,
    '[]'::jsonb,DATE '2026-12-24',DATE '2026-12-24',manual_rows
  );
  SELECT (row_value->>'diesel_entry_id')::bigint INTO manual_entry_added
  FROM pg_catalog.jsonb_array_elements(result_payload->'diesel_entries') AS result_row(row_value)
  WHERE row_value->>'request_id'=manual_row_added::text;
  EXECUTE 'RESET ROLE';

  SELECT statement_row.legacy_paid_amount,statement_row.allocated_paid_amount,
         statement_row.effective_paid_amount,statement_row.remaining_amount
  INTO legacy_value,allocated_value,paid_value,remaining_value
  FROM public.get_petrol_pump_vehicle_diesel_statement(manual_pump_id,adda_id) statement_row
  WHERE statement_row.diesel_entry_id=manual_entry_initial;
  IF created_manual_voucher_id IS NULL OR manual_entry_initial IS NULL OR manual_entry_added IS NULL
     OR (SELECT legacy_paid_amount FROM public.diesel_entries WHERE id=manual_entry_initial)<>0
     OR legacy_value<>0 OR allocated_value<>100 OR paid_value<>100 OR remaining_value<>400
     OR (SELECT pg_catalog.count(*) FROM public.diesel_entries WHERE id=manual_entry_initial)<>1
     OR (SELECT expense_item_id FROM public.diesel_entries WHERE id=manual_entry_initial) IS DISTINCT FROM manual_item_initial
     OR (SELECT pg_catalog.count(*) FROM public.diesel_entries WHERE id=manual_entry_added)<>1
     OR (SELECT legacy_paid_amount FROM public.diesel_entries WHERE id=manual_entry_added)<>0
     OR manual_entry_added=manual_entry_initial
     OR (SELECT pg_catalog.count(*) FROM public.diesel_entries diesel
       JOIN public.manual_voucher_details detail ON detail.id=diesel.manual_voucher_id
       WHERE detail.voucher_id=created_manual_voucher_id)<>2
     OR (SELECT pg_catalog.count(*) FROM public.expense_items item
       WHERE item.expense_id=created_manual_voucher_id AND item.expense_type='Fuel')<>2
     OR (SELECT pg_catalog.count(DISTINCT diesel.expense_item_id) FROM public.diesel_entries diesel
       JOIN public.manual_voucher_details detail ON detail.id=diesel.manual_voucher_id
       WHERE detail.voucher_id=created_manual_voucher_id)<>2
     OR (SELECT count(*) FROM public.manual_voucher_diesel_initial_payments WHERE diesel_entry_id=manual_entry_initial AND paid_amount=100)<>1
     OR (SELECT pg_catalog.count(*) FROM public.manual_voucher_diesel_initial_payments initial_link
       WHERE initial_link.diesel_entry_id=manual_entry_initial AND initial_link.payment_id=manual_initial_payment_id)<>1
     OR (SELECT pg_catalog.count(*) FROM public.petrol_pump_payments payment
       WHERE payment.id=manual_initial_payment_id)<>1
     OR (SELECT count(*) FROM public.petrol_pump_payment_allocations allocation
       JOIN public.manual_voucher_diesel_initial_payments initial_link ON initial_link.payment_id=allocation.payment_id
       WHERE initial_link.diesel_entry_id=manual_entry_initial AND allocation.diesel_entry_id=manual_entry_initial
          AND allocation.amount=100)<>1
      OR (SELECT count(*) FROM public.cashbook_entries cashbook
        JOIN public.manual_voucher_diesel_initial_payments initial_link
          ON cashbook.reference_type='petrol_pump_payment'
         AND cashbook.reference_id=initial_link.payment_id::text
        WHERE initial_link.diesel_entry_id=manual_entry_initial)<>1
      OR (SELECT coalesce(pg_catalog.sum(cashbook.amount),0) FROM public.cashbook_entries cashbook
        JOIN public.manual_voucher_diesel_initial_payments initial_link
          ON cashbook.reference_type='petrol_pump_payment'
         AND cashbook.reference_id=initial_link.payment_id::text
        WHERE initial_link.diesel_entry_id=manual_entry_initial)<>100 THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_MANUAL_PROVENANCE_OR_DRAFT_ADD_FAILED';
  END IF;
  RAISE NOTICE 'PASS: Manual Voucher create and edit retain the original paid Diesel ID/item, add one Diesel/item, keep legacy baseline zero, and preserve initial payment, allocation and Cashbook history exactly once';
END;
$runtime$;

ROLLBACK;

DO $cleanup_check$
BEGIN
  IF EXISTS (SELECT 1 FROM public.addas WHERE name LIKE 'UT-LPD-RUNTIME-ROLLBACK-%')
     OR EXISTS (SELECT 1 FROM auth.users WHERE email LIKE 'ut-lpd-runtime-rollback-%@example.invalid')
     OR EXISTS (SELECT 1 FROM public.expenses WHERE expense_no LIKE 'UT-LPD-RUNTIME-ROLLBACK-%')
     OR EXISTS (SELECT 1 FROM public.diesel_entries WHERE slip_no LIKE 'UT-LPD-RUNTIME-ROLLBACK-%')
     OR EXISTS (SELECT 1 FROM public.petrol_pump_payments WHERE reference_no LIKE 'UT-LPD-RUNTIME-ROLLBACK-%') THEN
    RAISE EXCEPTION 'LEGACY_DIESEL_RUNTIME_ROLLBACK_CLEANUP_FAILED';
  END IF;
  RAISE NOTICE 'PASS: rollback removed every synthetic Adda, account, Voucher, Diesel entry, allocation, payment, and Cashbook side effect';
END;
$cleanup_check$;
