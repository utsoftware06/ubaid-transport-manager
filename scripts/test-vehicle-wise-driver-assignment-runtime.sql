\set ON_ERROR_STOP on
\set test_token '__VEHICLE_DRIVER_RUNTIME_TOKEN__'
\echo Vehicle driver runtime fixture token: :test_token

DO $runtime_target_guard$
BEGIN
  IF current_database() IS DISTINCT FROM 'postgres'
     OR current_setting('server_version_num')::integer < 170000
     OR pg_catalog.to_regclass('public.loading_driver_selections') IS NULL
     OR pg_catalog.to_regclass('public.manual_voucher_driver_selections') IS NULL
     OR pg_catalog.to_regprocedure('public.sync_loading_driver_selections(bigint,uuid,uuid[])') IS NULL
     OR pg_catalog.to_regprocedure('public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[])') IS NULL THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_TARGET_OR_MIGRATION_INVALID';
  END IF;
END
$runtime_target_guard$;

CREATE TEMP TABLE driver_assignment_runtime_ids (
  test_token text NOT NULL,
  adda_a uuid NOT NULL,
  adda_b uuid NOT NULL,
  user_a uuid NOT NULL,
  user_b uuid NOT NULL,
  user_inactive uuid NOT NULL,
  vehicle_a uuid NOT NULL,
  vehicle_switch uuid NOT NULL,
  vehicle_empty uuid NOT NULL,
  vehicle_b uuid NOT NULL,
  driver_a uuid NOT NULL,
  driver_b uuid NOT NULL,
  driver_switch uuid NOT NULL,
  driver_b_adda uuid NOT NULL,
  booking_a uuid NOT NULL,
  booking_legacy uuid NOT NULL,
  booking_empty uuid NOT NULL,
  booking_b uuid NOT NULL,
  loading_a bigint NOT NULL,
  loading_legacy bigint NOT NULL,
  loading_empty bigint NOT NULL,
  loading_b bigint NOT NULL,
  loading_bookingless bigint NOT NULL,
  loading_bookingless_voucher bigint NOT NULL,
  loading_bookingless_extra bigint NOT NULL,
  loading_bookingless_ambiguous bigint NOT NULL,
  voucher_bookingless bigint NOT NULL,
  voucher_bookingless_ambiguous bigint NOT NULL,
  manual_a bigint NOT NULL,
  manual_chakkar bigint NOT NULL,
  manual_switch bigint NOT NULL,
  manual_empty bigint NOT NULL,
  manual_legacy bigint NOT NULL,
  manual_b bigint NOT NULL,
  manual_a_detail uuid NOT NULL,
  manual_chakkar_detail uuid NOT NULL,
  manual_switch_detail uuid NOT NULL,
  manual_empty_detail uuid NOT NULL,
  manual_legacy_detail uuid NOT NULL,
  manual_b_detail uuid NOT NULL
) ON COMMIT DROP;

INSERT INTO pg_temp.driver_assignment_runtime_ids
SELECT
  :'test_token',
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),
  900000000000000101::bigint,900000000000000102::bigint,
  900000000000000103::bigint,900000000000000104::bigint,
  900000000000000105::bigint,900000000000000106::bigint,
  900000000000000107::bigint,900000000000000108::bigint,
  900000000000000207::bigint,900000000000000208::bigint,
  900000000000000201::bigint,900000000000000202::bigint,
  900000000000000203::bigint,900000000000000204::bigint,
  900000000000000205::bigint,900000000000000206::bigint,
  gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),gen_random_uuid();

SELECT * FROM pg_temp.driver_assignment_runtime_ids \gset
GRANT SELECT ON TABLE pg_temp.driver_assignment_runtime_ids TO authenticated;

DO $runtime_setup$
DECLARE
  ids record;
  primary_driver uuid;
BEGIN
  SELECT * INTO STRICT ids FROM pg_temp.driver_assignment_runtime_ids;
  IF EXISTS (SELECT 1 FROM public.expenses WHERE id BETWEEN 900000000000000101 AND 900000000000000208)
     OR EXISTS (SELECT 1 FROM public.loadings WHERE id BETWEEN 900000000000000101 AND 900000000000000108) THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_SYNTHETIC_ID_COLLISION';
  END IF;

  INSERT INTO public.addas(id,name)
  VALUES
    (ids.adda_a,'UT-VD-RUNTIME-'||ids.test_token||'-A'),
    (ids.adda_b,'UT-VD-RUNTIME-'||ids.test_token||'-B');

  INSERT INTO auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
  VALUES
    (ids.user_a,'authenticated','authenticated','ut-vd-runtime-a-'||ids.test_token||'@example.invalid',pg_catalog.now(),'{}'::jsonb,'{}'::jsonb,pg_catalog.now(),pg_catalog.now()),
    (ids.user_b,'authenticated','authenticated','ut-vd-runtime-b-'||ids.test_token||'@example.invalid',pg_catalog.now(),'{}'::jsonb,'{}'::jsonb,pg_catalog.now(),pg_catalog.now()),
    (ids.user_inactive,'authenticated','authenticated','ut-vd-runtime-inactive-'||ids.test_token||'@example.invalid',pg_catalog.now(),'{}'::jsonb,'{}'::jsonb,pg_catalog.now(),pg_catalog.now());

  INSERT INTO public.profiles(id,adda_id,full_name,role,is_active)
  VALUES
    (ids.user_a,ids.adda_a,'UT Runtime Operator A-'||ids.test_token,'operator',true),
    (ids.user_b,ids.adda_b,'UT Runtime Operator B-'||ids.test_token,'operator',true),
    (ids.user_inactive,ids.adda_a,'UT Runtime Inactive Operator-'||ids.test_token,'operator',false);

  INSERT INTO public.vehicles(id,adda_id,vehicle_no)
  VALUES
    (ids.vehicle_a,ids.adda_a,'UT-VD-A-'||ids.test_token),
    (ids.vehicle_switch,ids.adda_a,'UT-VD-SWITCH-'||ids.test_token),
    (ids.vehicle_empty,ids.adda_a,'UT-VD-EMPTY-'||ids.test_token),
    (ids.vehicle_b,ids.adda_b,'UT-VD-B-'||ids.test_token);

  INSERT INTO public.drivers(id,adda_id,name)
  VALUES
    (ids.driver_a,ids.adda_a,'UT Runtime Driver A-'||ids.test_token),
    (ids.driver_b,ids.adda_a,'UT Runtime Driver B-'||ids.test_token),
    (ids.driver_switch,ids.adda_a,'UT Runtime Driver Switch-'||ids.test_token),
    (ids.driver_b_adda,ids.adda_b,'UT Runtime Driver Other Adda-'||ids.test_token);

  INSERT INTO public.driver_vehicle_assignments(id,adda_id,driver_id,vehicle_id,start_date)
  VALUES
    (gen_random_uuid(),ids.adda_a,ids.driver_a,ids.vehicle_a,current_date),
    (gen_random_uuid(),ids.adda_a,ids.driver_b,ids.vehicle_a,current_date),
    (gen_random_uuid(),ids.adda_a,ids.driver_switch,ids.vehicle_switch,current_date),
    (gen_random_uuid(),ids.adda_b,ids.driver_b_adda,ids.vehicle_b,current_date);

  INSERT INTO public.bookings(id,adda_id,booking_no,booking_date,vehicle_id,trip_type)
  VALUES
    (ids.booking_a,ids.adda_a,'UT-VD-BOOKING-A-'||ids.test_token,current_date,ids.vehicle_a,'outbound'),
    (ids.booking_legacy,ids.adda_a,'UT-VD-BOOKING-LEGACY-'||ids.test_token,current_date,ids.vehicle_a,'outbound'),
    (ids.booking_empty,ids.adda_a,'UT-VD-BOOKING-EMPTY-'||ids.test_token,current_date,ids.vehicle_empty,'outbound'),
    (ids.booking_b,ids.adda_b,'UT-VD-BOOKING-B-'||ids.test_token,current_date,ids.vehicle_b,'outbound');

  PERFORM pg_catalog.set_config('request.jwt.claim.sub',ids.user_a::text,true);
  PERFORM pg_catalog.set_config('request.jwt.claim.role','authenticated',true);
  PERFORM pg_catalog.set_config('request.jwt.claims',pg_catalog.jsonb_build_object('sub',ids.user_a,'role','authenticated')::text,true);

  primary_driver:=LEAST(ids.driver_a,ids.driver_b);
  INSERT INTO public.loadings(id,loading_no,loading_date,vehicle_id,driver_id,route,advance_amount,remaining_amount,payment_status,booking_id)
    OVERRIDING SYSTEM VALUE
  VALUES
    (ids.loading_a,'UT-VD-LOADING-A-'||ids.test_token,current_date,ids.vehicle_a,primary_driver,'runtime',0,0,'Unpaid',ids.booking_a),
    (ids.loading_legacy,'UT-VD-LOADING-LEGACY-'||ids.test_token,current_date,ids.vehicle_a,primary_driver,'runtime legacy',0,0,'Unpaid',ids.booking_legacy),
    (ids.loading_empty,'UT-VD-LOADING-EMPTY-'||ids.test_token,current_date,ids.vehicle_empty,ids.driver_a,'runtime empty assignment',0,0,'Unpaid',ids.booking_empty);

  -- Create legacy bookingless fixture rows without invoking the unrelated
  -- Loading-margin trigger, whose existing business contract requires a
  -- Booking. Constraint enforcement remains active, and trigger execution is
  -- restored before Voucher/RPC behavior is exercised; the outer transaction
  -- always rolls these synthetic rows back.
  SET LOCAL session_replication_role = replica;
  INSERT INTO public.loadings(id,loading_no,loading_date,vehicle_id,driver_id,route,advance_amount,remaining_amount,payment_status)
  OVERRIDING SYSTEM VALUE
  VALUES
    (ids.loading_bookingless,'UT-VD-LOADING-BOOKINGLESS-'||ids.test_token,current_date,ids.vehicle_a,primary_driver,'bookingless runtime',0,0,'Unpaid'),
    (ids.loading_bookingless_voucher,'UT-VD-LOADING-BOOKINGLESS-VOUCHER-'||ids.test_token,current_date,ids.vehicle_a,primary_driver,'bookingless Voucher runtime',0,0,'Unpaid'),
    (ids.loading_bookingless_extra,'UT-VD-LOADING-BOOKINGLESS-EXTRA-'||ids.test_token,current_date,ids.vehicle_a,primary_driver,'bookingless extra runtime',0,0,'Unpaid'),
    (ids.loading_bookingless_ambiguous,'UT-VD-LOADING-BOOKINGLESS-AMBIGUOUS-'||ids.test_token,current_date,ids.vehicle_a,primary_driver,'bookingless ambiguous runtime',0,0,'Unpaid');
  SET LOCAL session_replication_role = origin;

  -- This is a historical Voucher row whose canonical resolver could not be
  -- used to create it today. Suppress only its insertion triggers to model
  -- that pre-existing state; restore triggers before testing the new helper.
  SET LOCAL session_replication_role = replica;
  INSERT INTO public.expenses(id,expense_no,expense_date,loading_id,description)
  OVERRIDING SYSTEM VALUE
  VALUES
    (ids.voucher_bookingless,'UT-VD-BOOKINGLESS-VOUCHER-'||ids.test_token,current_date,
     ids.loading_bookingless_voucher,'bookingless legacy Voucher runtime'),
    (ids.voucher_bookingless_ambiguous,'UT-VD-BOOKINGLESS-AMBIGUOUS-'||ids.test_token,current_date,
     ids.loading_bookingless_ambiguous,'bookingless ambiguous legacy Voucher runtime');
  INSERT INTO public.voucher_loadings(voucher_id,loading_id)
  VALUES
    (ids.voucher_bookingless,ids.loading_bookingless_voucher),
    (ids.voucher_bookingless_ambiguous,ids.loading_bookingless_ambiguous),
    (ids.voucher_bookingless_ambiguous,ids.loading_bookingless_extra);
  SET LOCAL session_replication_role = origin;

  PERFORM pg_catalog.set_config('ut.manual_voucher_sync','on',true);
  PERFORM pg_catalog.set_config('ut.manual_voucher_adda_id',ids.adda_a::text,true);
  PERFORM pg_catalog.set_config('ut.manual_voucher_vehicle_id',ids.vehicle_a::text,true);
  INSERT INTO public.expenses(id,expense_no,expense_date,voucher_source,description)
    OVERRIDING SYSTEM VALUE
  VALUES
    (ids.manual_a,'UT-VD-MANUAL-A-'||ids.test_token,current_date,'manual','runtime manual voucher'),
    (ids.manual_chakkar,'UT-VD-MANUAL-CHAKKAR-'||ids.test_token,current_date,'manual','runtime chakkar freight voucher'),
    (ids.manual_legacy,'UT-VD-MANUAL-LEGACY-'||ids.test_token,current_date,'manual','runtime legacy primary voucher');

  INSERT INTO public.manual_voucher_details(id,voucher_id,adda_id,vehicle_id,driver_id,voucher_date,chakkar_days,status,created_by,departure_date,arrival_date)
  VALUES
    (ids.manual_a_detail,ids.manual_a,ids.adda_a,ids.vehicle_a,primary_driver,current_date,1,'draft',ids.user_a,NULL,NULL),
    (ids.manual_chakkar_detail,ids.manual_chakkar,ids.adda_a,ids.vehicle_a,primary_driver,current_date,2,'draft',ids.user_a,current_date-1,current_date),
    (ids.manual_legacy_detail,ids.manual_legacy,ids.adda_a,ids.vehicle_a,primary_driver,current_date,1,'draft',ids.user_a,NULL,NULL);

  INSERT INTO public.manual_voucher_freight_items(manual_voucher_id,adda_id,freight_type,amount,description,sequence_no)
  VALUES (ids.manual_chakkar_detail,ids.adda_a,'outbound',1000,'synthetic Chakkar runtime freight',1);

  PERFORM pg_catalog.set_config('ut.manual_voucher_vehicle_id',ids.vehicle_a::text,true);
  INSERT INTO public.expenses(id,expense_no,expense_date,voucher_source,description)
    OVERRIDING SYSTEM VALUE
  VALUES (ids.manual_switch,'UT-VD-MANUAL-SWITCH-'||ids.test_token,current_date,'manual','runtime vehicle switch voucher');
  INSERT INTO public.manual_voucher_details(id,voucher_id,adda_id,vehicle_id,driver_id,voucher_date,chakkar_days,status,created_by)
  VALUES (ids.manual_switch_detail,ids.manual_switch,ids.adda_a,ids.vehicle_a,LEAST(ids.driver_a,ids.driver_b),current_date,1,'draft',ids.user_a);

  PERFORM pg_catalog.set_config('ut.manual_voucher_vehicle_id',ids.vehicle_empty::text,true);
  INSERT INTO public.expenses(id,expense_no,expense_date,voucher_source,description)
    OVERRIDING SYSTEM VALUE
  VALUES (ids.manual_empty,'UT-VD-MANUAL-EMPTY-'||ids.test_token,current_date,'manual','runtime empty assignment voucher');
  INSERT INTO public.manual_voucher_details(id,voucher_id,adda_id,vehicle_id,driver_id,voucher_date,chakkar_days,status,created_by)
  VALUES (ids.manual_empty_detail,ids.manual_empty,ids.adda_a,ids.vehicle_empty,NULL,current_date,1,'draft',ids.user_a);

  PERFORM pg_catalog.set_config('request.jwt.claim.sub',ids.user_b::text,true);
  PERFORM pg_catalog.set_config('request.jwt.claims',pg_catalog.jsonb_build_object('sub',ids.user_b,'role','authenticated')::text,true);
  PERFORM pg_catalog.set_config('ut.manual_voucher_adda_id',ids.adda_b::text,true);
  PERFORM pg_catalog.set_config('ut.manual_voucher_vehicle_id',ids.vehicle_b::text,true);
  INSERT INTO public.loadings(id,loading_no,loading_date,vehicle_id,driver_id,route,advance_amount,remaining_amount,payment_status,booking_id)
    OVERRIDING SYSTEM VALUE
  VALUES (ids.loading_b,'UT-VD-LOADING-B-'||ids.test_token,current_date,ids.vehicle_b,ids.driver_b_adda,'runtime B',0,0,'Unpaid',ids.booking_b);
  INSERT INTO public.expenses(id,expense_no,expense_date,voucher_source,description)
    OVERRIDING SYSTEM VALUE
  VALUES (ids.manual_b,'UT-VD-MANUAL-B-'||ids.test_token,current_date,'manual','runtime Adda B voucher');
  INSERT INTO public.manual_voucher_details(id,voucher_id,adda_id,vehicle_id,driver_id,voucher_date,chakkar_days,status,created_by)
  VALUES (ids.manual_b_detail,ids.manual_b,ids.adda_b,ids.vehicle_b,ids.driver_b_adda,current_date,1,'draft',ids.user_b);
END
$runtime_setup$;

DO $runtime_private_context_check$
DECLARE
  ids record;
BEGIN
  SELECT * INTO STRICT ids FROM pg_temp.driver_assignment_runtime_ids;
  IF public.ut_resolve_loading_driver_selection_adda(ids.loading_bookingless) IS DISTINCT FROM ids.adda_a
     OR public.ut_resolve_loading_driver_selection_adda(ids.loading_bookingless_voucher) IS DISTINCT FROM ids.adda_a
     OR public.ut_resolve_loading_driver_selection_adda(ids.loading_bookingless_ambiguous) IS NOT NULL THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_BOOKINGLESS_PRIVATE_CONTEXT_RESOLUTION_FAILED';
  END IF;
  RAISE NOTICE 'PASS trusted resolver accepts bookingless same-Adda Loading and unique legacy Voucher context';
END
$runtime_private_context_check$;

SET LOCAL ROLE authenticated;

DO $runtime_rpc_tests$
DECLARE
  ids record;
  assigned_a uuid[];
  current_ids uuid[];
  selected_count integer;
  primary_id uuid;
BEGIN
  SELECT * INTO STRICT ids FROM pg_temp.driver_assignment_runtime_ids;
  PERFORM pg_catalog.set_config('request.jwt.claim.sub',ids.user_a::text,true);
  PERFORM pg_catalog.set_config('request.jwt.claim.role','authenticated',true);
  PERFORM pg_catalog.set_config('request.jwt.claims',pg_catalog.jsonb_build_object('sub',ids.user_a,'role','authenticated')::text,true);
  IF auth.uid() IS DISTINCT FROM ids.user_a OR public.current_user_adda_id() IS DISTINCT FROM ids.adda_a THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_AUTH_FIXTURE_INVALID';
  END IF;
  IF NOT pg_catalog.has_function_privilege('authenticated','public.sync_loading_driver_selections(bigint,uuid,uuid[])','EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated','public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[])','EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role','public.sync_loading_driver_selections(bigint,uuid,uuid[])','EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role','public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[])','EXECUTE')
     OR pg_catalog.has_function_privilege('anon','public.sync_loading_driver_selections(bigint,uuid,uuid[])','EXECUTE')
     OR pg_catalog.has_function_privilege('anon','public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[])','EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated','public.ut_resolve_loading_driver_selection_adda(bigint)','EXECUTE')
     OR pg_catalog.has_function_privilege('anon','public.ut_resolve_loading_driver_selection_adda(bigint)','EXECUTE')
     OR pg_catalog.has_function_privilege('service_role','public.ut_resolve_loading_driver_selection_adda(bigint)','EXECUTE')
     OR pg_catalog.has_table_privilege('authenticated','public.loading_driver_selections','INSERT,UPDATE,DELETE')
     OR pg_catalog.has_table_privilege('authenticated','public.manual_voucher_driver_selections','INSERT,UPDATE,DELETE') THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_RPC_OR_TABLE_ACL_INVALID';
  END IF;
  RAISE NOTICE 'PASS authenticated RPC grant and protected direct table writes';

  SELECT pg_catalog.array_agg(assignment.driver_id ORDER BY assignment.driver_id)
  INTO assigned_a
  FROM public.driver_vehicle_assignments AS assignment
  WHERE assignment.adda_id=ids.adda_a AND assignment.vehicle_id=ids.vehicle_a AND assignment.end_date IS NULL;
  IF assigned_a IS DISTINCT FROM ARRAY[LEAST(ids.driver_a,ids.driver_b),GREATEST(ids.driver_a,ids.driver_b)]::uuid[] THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_TWO_CURRENT_ASSIGNMENTS_NOT_FOUND';
  END IF;
  SELECT pg_catalog.array_agg(assignment.driver_id ORDER BY assignment.driver_id)
  INTO current_ids
  FROM public.driver_vehicle_assignments AS assignment
  WHERE assignment.adda_id=ids.adda_a AND assignment.vehicle_id=ids.vehicle_empty AND assignment.end_date IS NULL;
  IF current_ids IS NOT NULL THEN RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_EMPTY_ASSIGNMENT_NOT_EMPTY'; END IF;
  RAISE NOTICE 'PASS assigned-driver lookup returns two, and unassigned vehicle returns none';

  PERFORM public.sync_loading_driver_selections(ids.loading_a,ids.adda_a,assigned_a);
  SELECT loading.driver_id INTO primary_id FROM public.loadings AS loading WHERE loading.id=ids.loading_a;
  SELECT pg_catalog.array_agg(selection_row.driver_id ORDER BY selection_row.position),pg_catalog.count(*)::integer
  INTO current_ids,selected_count
  FROM public.loading_driver_selections AS selection_row WHERE selection_row.loading_id=ids.loading_a;
  IF current_ids IS DISTINCT FROM assigned_a OR selected_count<>2 OR primary_id IS DISTINCT FROM assigned_a[1] THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_LOADING_MULTI_DRIVER_SAVE_FAILED';
  END IF;
  RAISE NOTICE 'PASS Loading/Bilty saves both drivers and retains the first as legacy primary';

  PERFORM public.sync_loading_driver_selections(ids.loading_a,ids.adda_a,ARRAY[assigned_a[2]]::uuid[]);
  SELECT loading.driver_id INTO primary_id FROM public.loadings AS loading WHERE loading.id=ids.loading_a;
  SELECT pg_catalog.array_agg(selection_row.driver_id ORDER BY selection_row.position),pg_catalog.count(*)::integer
  INTO current_ids,selected_count
  FROM public.loading_driver_selections AS selection_row WHERE selection_row.loading_id=ids.loading_a;
  IF current_ids IS DISTINCT FROM ARRAY[assigned_a[2]]::uuid[] OR selected_count<>1 OR primary_id IS DISTINCT FROM assigned_a[2] THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_LOADING_REPLACE_FAILED';
  END IF;
  BEGIN
    PERFORM public.sync_loading_driver_selections(ids.loading_a,ids.adda_a,ARRAY[assigned_a[2],assigned_a[2]]::uuid[]);
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_DUPLICATE_LOADING_DRIVER_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    IF SQLERRM IS DISTINCT FROM 'LOADING_DRIVER_SELECTION_LIST_INVALID' THEN RAISE; END IF;
  END;
  SELECT pg_catalog.array_agg(selection_row.driver_id ORDER BY selection_row.position)
  INTO current_ids FROM public.loading_driver_selections AS selection_row WHERE selection_row.loading_id=ids.loading_a;
  IF current_ids IS DISTINCT FROM ARRAY[assigned_a[2]]::uuid[] THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_LOADING_DUPLICATE_REJECTION_CHANGED_SELECTION';
  END IF;
  RAISE NOTICE 'PASS Loading selection replacement removes one driver; duplicate is rejected without mutation';

  BEGIN
    PERFORM public.sync_loading_driver_selections(ids.loading_a,ids.adda_b,assigned_a);
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_WRONG_ADDA_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM IS DISTINCT FROM 'tenant_mismatch' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.sync_loading_driver_selections(ids.loading_a,ids.adda_a,ARRAY[ids.driver_b_adda]::uuid[]);
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_CROSS_ADDA_DRIVER_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    IF SQLERRM IS DISTINCT FROM 'LOADING_DRIVER_SELECTION_DRIVER_ADDA_MISMATCH' THEN RAISE; END IF;
  END;
  RAISE NOTICE 'PASS wrong Adda and other-Adda driver are rejected';

  SELECT loading.driver_id INTO primary_id FROM public.loadings AS loading WHERE loading.id=ids.loading_legacy;
  SELECT COALESCE(pg_catalog.array_agg(selection_row.driver_id ORDER BY selection_row.position),ARRAY[primary_id]::uuid[])
  INTO current_ids
  FROM public.loading_driver_selections AS selection_row WHERE selection_row.loading_id=ids.loading_legacy;
  IF primary_id IS NULL OR current_ids IS DISTINCT FROM ARRAY[primary_id]::uuid[] THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_LEGACY_LOADING_PRIMARY_FALLBACK_FAILED';
  END IF;
  RAISE NOTICE 'PASS legacy single-driver Loading remains available as fallback';

  SELECT loading.driver_id INTO primary_id FROM public.loadings AS loading WHERE loading.id=ids.loading_bookingless;
  PERFORM public.sync_loading_driver_selections(ids.loading_bookingless,ids.adda_a,assigned_a);
  IF (SELECT loading.driver_id FROM public.loadings AS loading WHERE loading.id=ids.loading_bookingless) IS DISTINCT FROM primary_id
     OR (SELECT pg_catalog.count(*) FROM public.loading_driver_selections AS selection_row WHERE selection_row.loading_id=ids.loading_bookingless)<>2 THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_BOOKINGLESS_WITHOUT_VOUCHER_SELECTION_FAILED';
  END IF;
  RAISE NOTICE 'PASS bookingless Loading without a Voucher derives its same-Adda vehicle/driver context without changing primary driver';

  SELECT loading.driver_id INTO primary_id FROM public.loadings AS loading WHERE loading.id=ids.loading_bookingless_voucher;
  PERFORM public.sync_loading_driver_selections(ids.loading_bookingless_voucher,ids.adda_a,assigned_a);
  IF (SELECT loading.driver_id FROM public.loadings AS loading WHERE loading.id=ids.loading_bookingless_voucher) IS DISTINCT FROM primary_id
     OR (SELECT pg_catalog.count(*) FROM public.loading_driver_selections AS selection_row WHERE selection_row.loading_id=ids.loading_bookingless_voucher)<>2 THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_BOOKINGLESS_UNIQUE_VOUCHER_SELECTION_FAILED';
  END IF;
  RAISE NOTICE 'PASS bookingless Voucher with one unique Loading linked by both primary id and voucher_loadings is accepted';
  SELECT loading.driver_id INTO primary_id FROM public.loadings AS loading WHERE loading.id=ids.loading_bookingless_ambiguous;
  BEGIN
    PERFORM public.sync_loading_driver_selections(ids.loading_bookingless_ambiguous,ids.adda_a,assigned_a);
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_BOOKINGLESS_MULTI_LOADING_VOUCHER_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    IF SQLERRM IS DISTINCT FROM 'LOADING_DRIVER_SELECTION_SOURCE_NOT_AUTHORIZED' THEN RAISE; END IF;
  END;
  IF (SELECT loading.driver_id FROM public.loadings AS loading WHERE loading.id=ids.loading_bookingless_ambiguous) IS DISTINCT FROM primary_id
     OR EXISTS (SELECT 1 FROM public.loading_driver_selections AS selection_row WHERE selection_row.loading_id=ids.loading_bookingless_ambiguous) THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_BOOKINGLESS_REJECTION_MUTATED_SELECTIONS';
  END IF;
  RAISE NOTICE 'PASS bookingless Voucher fallback rejects multiple linked Loadings without mutating the historical primary driver';

  BEGIN
    PERFORM public.sync_loading_driver_selections(ids.loading_empty,ids.adda_a,ARRAY[]::uuid[]);
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_EMPTY_LOADING_SELECTION_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    IF SQLERRM IS DISTINCT FROM 'LOADING_DRIVER_SELECTION_LIST_INVALID' THEN RAISE; END IF;
  END;
  PERFORM public.sync_loading_driver_selections(ids.loading_empty,ids.adda_a,ARRAY[ids.driver_a]::uuid[]);
  SELECT loading.driver_id INTO primary_id FROM public.loadings AS loading WHERE loading.id=ids.loading_empty;
  IF primary_id IS DISTINCT FROM ids.driver_a OR NOT EXISTS(
    SELECT 1 FROM public.loading_driver_selections AS selection_row
    WHERE selection_row.loading_id=ids.loading_empty AND selection_row.driver_id=ids.driver_a
  ) THEN RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_EMPTY_ASSIGNMENT_MANUAL_PICK_FAILED'; END IF;
  RAISE NOTICE 'PASS empty assignment keeps Loading list empty but permits a same-Adda manual pick';

  PERFORM public.sync_manual_voucher_driver_selections(ids.manual_a,ids.adda_a,assigned_a);
  SELECT detail.driver_id INTO primary_id FROM public.manual_voucher_details AS detail WHERE detail.voucher_id=ids.manual_a;
  SELECT pg_catalog.array_agg(selection_row.driver_id ORDER BY selection_row.position),pg_catalog.count(*)::integer
  INTO current_ids,selected_count
  FROM public.manual_voucher_driver_selections AS selection_row WHERE selection_row.voucher_id=ids.manual_a;
  IF current_ids IS DISTINCT FROM assigned_a OR selected_count<>2 OR primary_id IS DISTINCT FROM assigned_a[1] THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_MANUAL_MULTI_DRIVER_SAVE_FAILED';
  END IF;
  PERFORM public.sync_manual_voucher_driver_selections(ids.manual_a,ids.adda_a,ARRAY[assigned_a[1]]::uuid[]);
  SELECT detail.driver_id INTO primary_id FROM public.manual_voucher_details AS detail WHERE detail.voucher_id=ids.manual_a;
  SELECT pg_catalog.array_agg(selection_row.driver_id ORDER BY selection_row.position),pg_catalog.count(*)::integer
  INTO current_ids,selected_count
  FROM public.manual_voucher_driver_selections AS selection_row WHERE selection_row.voucher_id=ids.manual_a;
  IF current_ids IS DISTINCT FROM ARRAY[assigned_a[1]]::uuid[] OR selected_count<>1 OR primary_id IS DISTINCT FROM assigned_a[1] THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_MANUAL_REMOVE_ONE_FAILED';
  END IF;
  BEGIN
    PERFORM public.sync_manual_voucher_driver_selections(ids.manual_a,ids.adda_a,ARRAY[assigned_a[1],assigned_a[1]]::uuid[]);
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_DUPLICATE_MANUAL_DRIVER_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    IF SQLERRM IS DISTINCT FROM 'MANUAL_VOUCHER_DRIVER_SELECTION_LIST_INVALID' THEN RAISE; END IF;
  END;
  SELECT pg_catalog.array_agg(selection_row.driver_id ORDER BY selection_row.position)
  INTO current_ids FROM public.manual_voucher_driver_selections AS selection_row WHERE selection_row.voucher_id=ids.manual_a;
  IF current_ids IS DISTINCT FROM ARRAY[assigned_a[1]]::uuid[] THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_MANUAL_DUPLICATE_REJECTION_CHANGED_SELECTION';
  END IF;
  RAISE NOTICE 'PASS Manual Voucher saves both drivers, reopens both, then removes one while preserving primary compatibility';

  PERFORM public.sync_manual_voucher_driver_selections(ids.manual_switch,ids.adda_a,assigned_a);
  SELECT pg_catalog.array_agg(selection_row.driver_id ORDER BY selection_row.position),pg_catalog.count(*)::integer
  INTO current_ids,selected_count
  FROM public.manual_voucher_driver_selections AS selection_row WHERE selection_row.voucher_id=ids.manual_switch;
  IF current_ids IS DISTINCT FROM assigned_a OR selected_count<>2 THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_INITIAL_SWITCH_SELECTION_FAILED';
  END IF;

  PERFORM public.sync_manual_voucher_driver_selections(ids.manual_chakkar,ids.adda_a,assigned_a);
  SELECT pg_catalog.array_agg(selection_row.driver_id ORDER BY selection_row.position),pg_catalog.count(*)::integer
  INTO current_ids,selected_count
  FROM public.manual_voucher_driver_selections AS selection_row WHERE selection_row.voucher_id=ids.manual_chakkar;
  IF current_ids IS DISTINCT FROM assigned_a OR selected_count<>2
     OR NOT EXISTS (SELECT 1 FROM public.manual_voucher_details AS detail WHERE detail.voucher_id=ids.manual_chakkar
       AND detail.departure_date=current_date-1 AND detail.arrival_date=current_date AND detail.chakkar_days=2)
     OR NOT EXISTS (SELECT 1 FROM public.manual_voucher_freight_items AS freight
       JOIN public.manual_voucher_details AS detail ON detail.id=freight.manual_voucher_id
       WHERE detail.voucher_id=ids.manual_chakkar AND freight.amount=1000) THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_MANUAL_CHakkAR_FREIGHT_SELECTION_FAILED';
  END IF;
  RAISE NOTICE 'PASS Manual Chakkar Freight draft retains its dates/freight and two saved drivers';

  PERFORM public.sync_manual_voucher_driver_selections(ids.manual_empty,ids.adda_a,ARRAY[]::uuid[]);
  SELECT detail.driver_id INTO primary_id FROM public.manual_voucher_details AS detail WHERE detail.voucher_id=ids.manual_empty;
  IF primary_id IS NOT NULL OR EXISTS (SELECT 1 FROM public.manual_voucher_driver_selections AS selection_row WHERE selection_row.voucher_id=ids.manual_empty) THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_EMPTY_MANUAL_SELECTION_FAILED';
  END IF;
  SELECT detail.driver_id INTO primary_id FROM public.manual_voucher_details AS detail WHERE detail.voucher_id=ids.manual_legacy;
  SELECT COALESCE(pg_catalog.array_agg(selection_row.driver_id ORDER BY selection_row.position),ARRAY[primary_id]::uuid[])
  INTO current_ids
  FROM public.manual_voucher_driver_selections AS selection_row WHERE selection_row.voucher_id=ids.manual_legacy;
  IF primary_id IS NULL OR current_ids IS DISTINCT FROM ARRAY[primary_id]::uuid[] THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_LEGACY_MANUAL_PRIMARY_FALLBACK_FAILED';
  END IF;
  RAISE NOTICE 'PASS Manual empty selection and legacy single-driver fallback';

  PERFORM pg_catalog.set_config('request.jwt.claim.sub',ids.user_b::text,true);
  PERFORM pg_catalog.set_config('request.jwt.claims',pg_catalog.jsonb_build_object('sub',ids.user_b,'role','authenticated')::text,true);
  PERFORM public.sync_loading_driver_selections(ids.loading_b,ids.adda_b,ARRAY[ids.driver_b_adda]::uuid[]);
  PERFORM public.sync_manual_voucher_driver_selections(ids.manual_b,ids.adda_b,ARRAY[ids.driver_b_adda]::uuid[]);
  PERFORM pg_catalog.set_config('request.jwt.claim.sub',ids.user_a::text,true);
  PERFORM pg_catalog.set_config('request.jwt.claims',pg_catalog.jsonb_build_object('sub',ids.user_a,'role','authenticated')::text,true);
  IF (SELECT pg_catalog.count(*) FROM public.loading_driver_selections AS selection_row WHERE selection_row.adda_id=ids.adda_b)<>0
     OR (SELECT pg_catalog.count(*) FROM public.manual_voucher_driver_selections AS selection_row WHERE selection_row.adda_id=ids.adda_b)<>0
     OR (SELECT pg_catalog.count(*) FROM public.driver_vehicle_assignments AS assignment WHERE assignment.adda_id=ids.adda_b)<>0 THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_TENANT_RLS_LEAK';
  END IF;
  BEGIN
    PERFORM public.sync_manual_voucher_driver_selections(ids.manual_b,ids.adda_a,ARRAY[ids.driver_b_adda]::uuid[]);
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_CROSS_ADDA_SOURCE_ACCEPTED';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    IF SQLERRM IS DISTINCT FROM 'MANUAL_VOUCHER_DRIVER_SELECTION_SOURCE_NOT_AUTHORIZED' THEN RAISE; END IF;
  END;
  RAISE NOTICE 'PASS authenticated RLS hides the other Adda and cross-Adda source mutation is rejected';

  PERFORM pg_catalog.set_config('request.jwt.claim.sub',ids.user_inactive::text,true);
  PERFORM pg_catalog.set_config('request.jwt.claims',pg_catalog.jsonb_build_object('sub',ids.user_inactive,'role','authenticated')::text,true);
  BEGIN
    PERFORM public.sync_manual_voucher_driver_selections(ids.manual_a,ids.adda_a,assigned_a);
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_INACTIVE_PROFILE_ACCEPTED';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM IS DISTINCT FROM 'active_authenticated_profile_required' THEN RAISE; END IF;
  END;
  RAISE NOTICE 'PASS inactive authenticated profile is rejected';
END
$runtime_rpc_tests$;

RESET ROLE;
SELECT pg_catalog.set_config('ut.manual_voucher_sync','on',true);
SELECT pg_catalog.set_config('ut.manual_voucher_adda_id',:'adda_a',true);
SELECT pg_catalog.set_config('ut.manual_voucher_vehicle_id',:'vehicle_switch',true);
UPDATE public.manual_voucher_details AS detail
SET vehicle_id=:'vehicle_switch'::uuid
WHERE detail.voucher_id=:'manual_switch'::bigint AND detail.status='draft';
SET LOCAL ROLE authenticated;
DO $runtime_vehicle_switch$
DECLARE
  ids record;
  assigned_switch uuid[];
  selected_ids uuid[];
  primary_id uuid;
BEGIN
  SELECT * INTO STRICT ids FROM pg_temp.driver_assignment_runtime_ids;
  PERFORM pg_catalog.set_config('request.jwt.claim.sub',ids.user_a::text,true);
  PERFORM pg_catalog.set_config('request.jwt.claim.role','authenticated',true);
  PERFORM pg_catalog.set_config('request.jwt.claims',pg_catalog.jsonb_build_object('sub',ids.user_a,'role','authenticated')::text,true);
  SELECT pg_catalog.array_agg(assignment.driver_id ORDER BY assignment.driver_id)
  INTO assigned_switch
  FROM public.driver_vehicle_assignments AS assignment
  WHERE assignment.adda_id=ids.adda_a AND assignment.vehicle_id=ids.vehicle_switch AND assignment.end_date IS NULL;
  IF assigned_switch IS DISTINCT FROM ARRAY[ids.driver_switch]::uuid[] THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_SWITCHED_VEHICLE_ASSIGNMENTS_NOT_FOUND';
  END IF;
  PERFORM public.sync_manual_voucher_driver_selections(ids.manual_switch,ids.adda_a,assigned_switch);
  SELECT pg_catalog.array_agg(selection_row.driver_id ORDER BY selection_row.position)
  INTO selected_ids FROM public.manual_voucher_driver_selections AS selection_row WHERE selection_row.voucher_id=ids.manual_switch;
  SELECT detail.driver_id INTO primary_id FROM public.manual_voucher_details AS detail WHERE detail.voucher_id=ids.manual_switch;
  IF selected_ids IS DISTINCT FROM assigned_switch OR primary_id IS DISTINCT FROM ids.driver_switch
     OR EXISTS (SELECT 1 FROM public.manual_voucher_driver_selections AS selection_row
       WHERE selection_row.voucher_id=ids.manual_switch AND selection_row.driver_id IN (ids.driver_a,ids.driver_b)) THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_RUNTIME_SWITCH_DID_NOT_REPLACE_OLD_SELECTIONS';
  END IF;
  RAISE NOTICE 'PASS switching vehicle replaces old selections with the new vehicle assignment';
END
$runtime_vehicle_switch$;

RESET ROLE;
