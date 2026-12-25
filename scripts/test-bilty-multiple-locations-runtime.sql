\set ON_ERROR_STOP on
\if :{?test_token}
\else
  \echo A 32-character GUID test_token must be supplied with psql -v test_token=...
  \quit 2
\endif

-- Rollback-only runtime test for migrations 202612230001 and 202612230002.
-- Run through the verified local Supabase PostgreSQL container as postgres.
-- Synthetic Adda/Auth/profile/location fixtures and all Bilty/item/location
-- writes are inside the same transaction; protected RPCs run as authenticated.
-- The outer transaction is always rolled back; this script never commits.

BEGIN;

SELECT pg_catalog.set_config('ut.bilty_mloc_runtime_token', :'test_token', true);

DO $bilty_mloc_target_and_fixture_preflight$
DECLARE
  v_token text := pg_catalog.current_setting('ut.bilty_mloc_runtime_token', true);
  v_rpc oid := pg_catalog.to_regprocedure(
    'public.save_bilty_with_ordered_locations(jsonb,uuid[],uuid[])'
  );
  v_v2 oid := pg_catalog.to_regprocedure(
    'public.save_bilty_with_items_v2(uuid,uuid,text,date,date,uuid,text,text,text,uuid,uuid,text,date,date,uuid,text,text,text,text,text,numeric,text,text,text,text,text,uuid,uuid,text,text,text,text,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,text,jsonb,text,uuid,text,uuid,date)'
  );
BEGIN
  IF current_database() IS DISTINCT FROM 'postgres'
     OR inet_server_addr() IS NOT NULL
     OR session_user IS DISTINCT FROM 'postgres'
     OR current_user IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_REQUIRES_LOCAL_POSTGRES_SOCKET_AND_RUNNER_ROLE';
  END IF;
  IF v_token IS NULL OR v_token !~ '^[0-9a-f]{32}$' THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_TOKEN_MUST_BE_A_32_CHARACTER_GUID';
  END IF;
  IF pg_catalog.to_regclass('public.bookings') IS NULL
     OR pg_catalog.to_regclass('public.bilty_items') IS NULL
     OR pg_catalog.to_regclass('public.bilty_location_stops') IS NULL
     OR pg_catalog.to_regclass('public.addas') IS NULL
     OR pg_catalog.to_regclass('public.profiles') IS NULL
     OR pg_catalog.to_regclass('public.pakistan_locations') IS NULL
     OR pg_catalog.to_regclass('auth.users') IS NULL
     OR pg_catalog.to_regclass('auth.identities') IS NULL
     OR v_rpc IS NULL OR v_v2 IS NULL THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_REQUIRED_SCHEMA_OR_RPC_MISSING';
  END IF;
  IF pg_catalog.to_regrole('authenticated') IS NULL
     OR pg_catalog.to_regrole('anon') IS NULL
     OR pg_catalog.to_regrole('service_role') IS NULL THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_REQUIRED_SUPABASE_ROLE_MISSING';
  END IF;
  IF NOT EXISTS (
       SELECT 1 FROM information_schema.columns AS column_row
       WHERE column_row.table_schema='auth' AND column_row.table_name='users'
         AND column_row.column_name IN (
           'id','aud','role','email','email_confirmed_at',
           'raw_app_meta_data','raw_user_meta_data','created_at','updated_at'
         )
       GROUP BY column_row.table_schema,column_row.table_name
       HAVING pg_catalog.count(DISTINCT column_row.column_name)=9
     ) OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns AS column_row
       WHERE column_row.table_schema='public' AND column_row.table_name='profiles'
         AND column_row.column_name IN ('id','adda_id','full_name','role','is_active')
       GROUP BY column_row.table_schema,column_row.table_name
       HAVING pg_catalog.count(DISTINCT column_row.column_name)=5
     ) OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns AS column_row
       WHERE column_row.table_schema='public' AND column_row.table_name='addas'
         AND column_row.column_name IN ('id','name')
       GROUP BY column_row.table_schema,column_row.table_name
       HAVING pg_catalog.count(DISTINCT column_row.column_name)=2
     ) OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns AS column_row
       WHERE column_row.table_schema='public' AND column_row.table_name='pakistan_locations'
         AND column_row.column_name IN ('id','parent_id','location_type','name','is_active')
       GROUP BY column_row.table_schema,column_row.table_name
       HAVING pg_catalog.count(DISTINCT column_row.column_name)=5
     ) THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_SYNTHETIC_FIXTURE_SCHEMA_UNVERIFIED';
  END IF;
  IF NOT EXISTS (
       SELECT 1
       FROM pg_catalog.pg_constraint AS constraint_row
       JOIN pg_catalog.pg_attribute AS child_id
         ON child_id.attrelid=constraint_row.conrelid
        AND child_id.attname='id' AND NOT child_id.attisdropped
       JOIN pg_catalog.pg_attribute AS parent_id
         ON parent_id.attrelid=constraint_row.confrelid
        AND parent_id.attname='id' AND NOT parent_id.attisdropped
       WHERE constraint_row.conrelid='public.profiles'::regclass
         AND constraint_row.confrelid='auth.users'::regclass
         AND constraint_row.contype='f'
         AND constraint_row.conkey=ARRAY[child_id.attnum]::smallint[]
         AND constraint_row.confkey=ARRAY[parent_id.attnum]::smallint[]
     ) OR NOT EXISTS (
       SELECT 1
       FROM pg_catalog.pg_constraint AS constraint_row
       JOIN pg_catalog.pg_attribute AS child_adda
         ON child_adda.attrelid=constraint_row.conrelid
        AND child_adda.attname='adda_id' AND NOT child_adda.attisdropped
       JOIN pg_catalog.pg_attribute AS parent_id
         ON parent_id.attrelid=constraint_row.confrelid
        AND parent_id.attname='id' AND NOT parent_id.attisdropped
       WHERE constraint_row.conrelid='public.profiles'::regclass
         AND constraint_row.confrelid='public.addas'::regclass
         AND constraint_row.contype='f'
         AND constraint_row.conkey=ARRAY[child_adda.attnum]::smallint[]
         AND constraint_row.confkey=ARRAY[parent_id.attnum]::smallint[]
     ) THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_PROFILE_FOREIGN_KEY_CONTRACT_UNVERIFIED';
  END IF;
  -- Fail closed before fixture writes if an unknown enabled INSERT trigger
  -- could create effects outside the transaction. The repository-known Adda
  -- audit and owned-oil-store triggers are transactional and explicitly allowed.
  IF EXISTS (
       SELECT 1
       FROM pg_catalog.pg_trigger AS trigger_row
       WHERE trigger_row.tgrelid='auth.users'::regclass
         AND NOT trigger_row.tgisinternal
         AND trigger_row.tgenabled IN ('O','A')
         AND (trigger_row.tgtype & 4)<>0
     ) OR EXISTS (
       SELECT 1
       FROM pg_catalog.pg_trigger AS trigger_row
       WHERE trigger_row.tgrelid='public.profiles'::regclass
         AND NOT trigger_row.tgisinternal
         AND trigger_row.tgenabled IN ('O','A')
         AND (trigger_row.tgtype & 4)<>0
     ) OR EXISTS (
       SELECT 1
       FROM pg_catalog.pg_trigger AS trigger_row
       WHERE trigger_row.tgrelid='public.pakistan_locations'::regclass
         AND NOT trigger_row.tgisinternal
         AND trigger_row.tgenabled IN ('O','A')
         AND (trigger_row.tgtype & 4)<>0
     ) OR EXISTS (
       SELECT 1
       FROM pg_catalog.pg_trigger AS trigger_row
       WHERE trigger_row.tgrelid='public.addas'::regclass
         AND NOT trigger_row.tgisinternal
         AND trigger_row.tgenabled IN ('O','A')
         AND (trigger_row.tgtype & 4)<>0
         AND trigger_row.tgname NOT IN (
           'addas_audit_log_trigger',
           'addas_create_default_owned_oil_store'
         )
     ) THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_UNREVIEWED_FIXTURE_INSERT_TRIGGER';
  END IF;
  IF EXISTS (
       SELECT 1
       FROM pg_catalog.pg_trigger AS trigger_row
       WHERE trigger_row.tgrelid='public.addas'::regclass
         AND NOT trigger_row.tgisinternal
         AND trigger_row.tgenabled IN ('O','A')
         AND trigger_row.tgname='addas_audit_log_trigger'
         AND trigger_row.tgfoid IS DISTINCT FROM
             pg_catalog.to_regprocedure('public.create_audit_log()')::oid
     ) OR EXISTS (
       SELECT 1
       FROM pg_catalog.pg_trigger AS trigger_row
       WHERE trigger_row.tgrelid='public.addas'::regclass
         AND NOT trigger_row.tgisinternal
         AND trigger_row.tgenabled IN ('O','A')
         AND trigger_row.tgname='addas_create_default_owned_oil_store'
         AND trigger_row.tgfoid IS DISTINCT FROM
             pg_catalog.to_regprocedure('public.ut_adda_create_default_owned_oil_store()')::oid
     ) THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_KNOWN_ADDA_TRIGGER_FUNCTION_MISMATCH';
  END IF;
  IF EXISTS (
       SELECT 1
       FROM pg_catalog.pg_trigger AS trigger_row
       WHERE trigger_row.tgrelid='public.addas'::regclass
         AND NOT trigger_row.tgisinternal
         AND trigger_row.tgenabled IN ('O','A')
         AND (trigger_row.tgtype & 4)<>0
         AND trigger_row.tgname='addas_create_default_owned_oil_store'
     ) AND (
       pg_catalog.to_regclass('public.oil_shops') IS NULL
       OR pg_catalog.to_regprocedure('public.ut_adda_create_default_owned_oil_store()') IS NULL
       OR pg_catalog.to_regprocedure('public.ut_provision_default_owned_oil_store(uuid)') IS NULL
       OR NOT EXISTS (
         SELECT 1 FROM pg_catalog.pg_index AS index_row
         WHERE index_row.indexrelid=pg_catalog.to_regclass(
           'public.oil_shops_one_adda_owned_per_adda_uidx'
         )
           AND index_row.indrelid=pg_catalog.to_regclass('public.oil_shops')
           AND index_row.indisunique AND index_row.indisvalid
           AND index_row.indpred IS NOT NULL
       )
     ) THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_OWNED_OIL_STORE_TRIGGER_DEPENDENCY_UNVERIFIED';
  END IF;
  IF NOT pg_catalog.has_function_privilege('authenticated',v_rpc,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',v_rpc,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',v_rpc,'EXECUTE')
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode((
         SELECT COALESCE(procedure_row.proacl,
                         pg_catalog.acldefault('f',procedure_row.proowner))
         FROM pg_catalog.pg_proc AS procedure_row
         WHERE procedure_row.oid=v_rpc
       )) AS acl_row
       WHERE acl_row.grantee=0 AND acl_row.privilege_type='EXECUTE'
     ) OR NOT EXISTS (
       SELECT 1
       FROM pg_catalog.pg_proc AS procedure_row
       WHERE procedure_row.oid=v_rpc
         AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
         AND NOT procedure_row.prosecdef
         AND procedure_row.provolatile='v'
         AND pg_catalog.array_length(procedure_row.proconfig,1)=1
         AND pg_catalog.replace(
               pg_catalog.regexp_replace(pg_catalog.lower(procedure_row.proconfig[1]),'[[:space:]]','','g'),
               '"',''
             )='search_path='
     ) THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_ATOMIC_RPC_ACL_CONTRACT_FAILED';
  END IF;
  IF EXISTS (
       SELECT 1 FROM public.addas AS adda
       WHERE adda.name='UT-BILTY-MLOC-'||v_token||'-ADDA'
     ) OR EXISTS (
       SELECT 1 FROM auth.users AS auth_user
       WHERE auth_user.email='ut-bilty-mloc-'||v_token||'@example.invalid'
     ) OR EXISTS (
       SELECT 1 FROM public.profiles AS profile
       WHERE profile.full_name='UT-BILTY-MLOC-'||v_token||'-OPERATOR'
     ) OR EXISTS (
       SELECT 1 FROM public.pakistan_locations AS location
       WHERE location.name LIKE 'UT-BILTY-MLOC-'||v_token||'-LOC-%'
     ) OR EXISTS (
       SELECT 1 FROM public.bookings AS booking
       WHERE booking.booking_no LIKE 'UT-BILTY-MLOC-'||v_token||'-%'
     ) OR EXISTS (
       SELECT 1 FROM public.bilty_items AS item
       WHERE item.goods_name LIKE 'UT-BILTY-MLOC-ITEM-'||v_token||'-%'
     ) THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_TOKEN_COLLISION';
  END IF;
  RAISE NOTICE 'PASS target, installed RPCs, wrapper security, fixture schema, and token preflight';
END;
$bilty_mloc_target_and_fixture_preflight$;

-- Build a fully synthetic operator context. These setup writes are deliberately
-- performed by the local postgres test runner because Auth and fixture-table
-- writes are not client operations; the Bilty RPC assertions below run only as
-- authenticated after the matching JWT claims are set. Adda provisioning/audit
-- triggers remain enabled and any side effects are enclosed by this transaction.
CREATE TEMP TABLE bilty_mloc_runtime_context (
  test_token text NOT NULL,
  user_id uuid NOT NULL,
  adda_id uuid NOT NULL,
  location_ids uuid[] NOT NULL,
  location_names text[] NOT NULL
) ON COMMIT DROP;

INSERT INTO pg_temp.bilty_mloc_runtime_context
SELECT pg_catalog.current_setting('ut.bilty_mloc_runtime_token',true),
       pg_catalog.gen_random_uuid(),
       pg_catalog.gen_random_uuid(),
       ARRAY[
         pg_catalog.gen_random_uuid(),
         pg_catalog.gen_random_uuid(),
         pg_catalog.gen_random_uuid()
       ]::uuid[],
       ARRAY[
         'UT-BILTY-MLOC-'||pg_catalog.current_setting('ut.bilty_mloc_runtime_token',true)||'-LOC-1',
         'UT-BILTY-MLOC-'||pg_catalog.current_setting('ut.bilty_mloc_runtime_token',true)||'-LOC-2',
         'UT-BILTY-MLOC-'||pg_catalog.current_setting('ut.bilty_mloc_runtime_token',true)||'-LOC-3'
       ]::text[];

DO $bilty_mloc_synthetic_fixture_setup$
DECLARE
  context_row record;
BEGIN
  SELECT * INTO STRICT context_row FROM pg_temp.bilty_mloc_runtime_context;

  IF EXISTS (
       SELECT 1 FROM public.addas AS adda WHERE adda.id=context_row.adda_id
     ) OR EXISTS (
       SELECT 1 FROM auth.users AS auth_user WHERE auth_user.id=context_row.user_id
     ) OR EXISTS (
       SELECT 1 FROM public.profiles AS profile WHERE profile.id=context_row.user_id
     ) OR EXISTS (
       SELECT 1 FROM public.pakistan_locations AS location
       WHERE location.id=ANY(context_row.location_ids)
     ) THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_SYNTHETIC_UUID_COLLISION_BEFORE_FIXTURE_WRITES';
  END IF;

  INSERT INTO auth.users(
    id,aud,role,email,email_confirmed_at,raw_app_meta_data,
    raw_user_meta_data,created_at,updated_at
  ) VALUES (
    context_row.user_id,'authenticated','authenticated',
    'ut-bilty-mloc-'||context_row.test_token||'@example.invalid',
    pg_catalog.now(),'{}'::jsonb,'{}'::jsonb,pg_catalog.now(),pg_catalog.now()
  );

  PERFORM pg_catalog.set_config('request.jwt.claim.sub',context_row.user_id::text,true);
  PERFORM pg_catalog.set_config('request.jwt.claim.role','authenticated',true);
  PERFORM pg_catalog.set_config(
    'request.jwt.claims',
    pg_catalog.jsonb_build_object('sub',context_row.user_id,'role','authenticated')::text,
    true
  );

  INSERT INTO public.addas(id,name)
  VALUES (context_row.adda_id,'UT-BILTY-MLOC-'||context_row.test_token||'-ADDA');

  INSERT INTO public.profiles(id,adda_id,full_name,role,is_active)
  VALUES (
    context_row.user_id,context_row.adda_id,
    'UT-BILTY-MLOC-'||context_row.test_token||'-OPERATOR','operator',true
  );

  INSERT INTO public.pakistan_locations(id,parent_id,location_type,name,is_active)
  SELECT context_row.location_ids[location_row.position],NULL,'city',
         context_row.location_names[location_row.position],true
  FROM pg_catalog.generate_series(1,3) AS location_row(position);

  IF NOT EXISTS (
       SELECT 1
       FROM auth.users AS auth_user
       JOIN public.profiles AS profile ON profile.id=auth_user.id
       JOIN public.addas AS adda ON adda.id=profile.adda_id
       WHERE auth_user.id=context_row.user_id
         AND auth_user.email='ut-bilty-mloc-'||context_row.test_token||'@example.invalid'
         AND auth_user.email_confirmed_at IS NOT NULL
         AND profile.adda_id=context_row.adda_id
         AND profile.role='operator' AND profile.is_active=true
         AND adda.name='UT-BILTY-MLOC-'||context_row.test_token||'-ADDA'
     ) OR (
       SELECT pg_catalog.count(*)
       FROM public.pakistan_locations AS location
       WHERE location.id=ANY(context_row.location_ids)
         AND location.is_active=true
         AND location.location_type='city'
         AND location.parent_id IS NULL
     )<>3 THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_SYNTHETIC_FIXTURE_SETUP_FAILED_BEFORE_BILTY_WRITES';
  END IF;

  PERFORM pg_catalog.set_config('ut.bilty_mloc_user_id',context_row.user_id::text,true);
  PERFORM pg_catalog.set_config('ut.bilty_mloc_adda_id',context_row.adda_id::text,true);
  PERFORM pg_catalog.set_config('ut.bilty_mloc_location_ids',context_row.location_ids::text,true);
  PERFORM pg_catalog.set_config('ut.bilty_mloc_location_names',context_row.location_names::text,true);
END;
$bilty_mloc_synthetic_fixture_setup$;

DO $bilty_mloc_fixture_assertion$
BEGIN
  IF (SELECT pg_catalog.count(*) FROM pg_temp.bilty_mloc_runtime_context)<>1 THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_FIXTURE_SELECTION_FAILED_BEFORE_BUSINESS_WRITES';
  END IF;
END;
$bilty_mloc_fixture_assertion$;

-- Exercise the public wrapper under the actual database role used by PostgREST.
SET LOCAL ROLE authenticated;

DO $bilty_mloc_runtime_tests$
DECLARE
  context_row record;
  v_header jsonb;
  v_bilty_id uuid;
  v_bilty_group_id uuid;
  v_single_id uuid;
  v_from_ids uuid[];
  v_to_ids uuid[];
  v_from_scalar uuid;
  v_to_scalar uuid;
  v_from_projection text;
  v_to_projection text;
  v_item_count bigint;
  v_multi_no text;
  v_single_no text;
  v_failure_no text;
  v_failure_item text;
  v_wrong_adda_no text;
  v_wrong_adda_item text;
  v_missing_location uuid;
  v_wrong_adda uuid;
  v_error_message text;
  v_failure_caught boolean := false;
  v_wrong_adda_caught boolean := false;
BEGIN
  SELECT pg_catalog.current_setting('ut.bilty_mloc_user_id',true)::uuid AS user_id,
         pg_catalog.current_setting('ut.bilty_mloc_adda_id',true)::uuid AS adda_id,
         pg_catalog.current_setting('ut.bilty_mloc_location_ids',true)::uuid[] AS location_ids,
         pg_catalog.current_setting('ut.bilty_mloc_location_names',true)::text[] AS location_names,
         pg_catalog.current_setting('ut.bilty_mloc_runtime_token',true) AS test_token
  INTO STRICT context_row;
  IF current_user IS DISTINCT FROM 'authenticated' THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_RPC_NOT_RUNNING_AS_AUTHENTICATED';
  END IF;

  PERFORM pg_catalog.set_config('request.jwt.claim.sub',context_row.user_id::text,true);
  PERFORM pg_catalog.set_config('request.jwt.claim.role','authenticated',true);
  PERFORM pg_catalog.set_config(
    'request.jwt.claims',
    pg_catalog.jsonb_build_object('sub',context_row.user_id,'role','authenticated')::text,
    true
  );
  IF auth.uid() IS DISTINCT FROM context_row.user_id
     OR public.current_user_adda_id() IS DISTINCT FROM context_row.adda_id THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_AUTHENTICATED_FIXTURE_CONTEXT_INVALID';
  END IF;

  v_multi_no:='UT-BILTY-MLOC-'||context_row.test_token||'-MULTI';
  v_single_no:='UT-BILTY-MLOC-'||context_row.test_token||'-SINGLE';
  v_failure_no:='UT-BILTY-MLOC-'||context_row.test_token||'-FAIL';
  v_failure_item:='UT-BILTY-MLOC-ITEM-'||context_row.test_token||'-FAIL';
  v_wrong_adda_no:='UT-BILTY-MLOC-'||context_row.test_token||'-WRONG-ADDA';
  v_wrong_adda_item:='UT-BILTY-MLOC-ITEM-'||context_row.test_token||'-WRONG-ADDA';

  v_header:=pg_catalog.jsonb_build_object(
    'p_bilty_id',NULL,
    'p_adda_id',context_row.adda_id,
    'p_booking_no',v_multi_no,
    'p_booking_date',CURRENT_DATE,
    'p_loading_date',CURRENT_DATE,
    'p_group_id',NULL,
    'p_trip_type','outbound',
    'p_freight_type','to_pay',
    'p_bilty_type','other_vehicle',
    'p_party_id',NULL,
    'p_broker_id',NULL,
    'p_reference_no',v_multi_no,
    'p_departure_date',NULL,
    'p_arrival_date',NULL,
    'p_vehicle_id',NULL,
    'p_external_vehicle_no','UT-RUNTIME-'||context_row.test_token,
    'p_external_vehicle_type','Runtime test vehicle',
    'p_external_owner_name','UT runtime fixture',
    'p_container_no',NULL,
    'p_container_size',NULL,
    'p_container_weight',NULL,
    'p_container_serial',NULL,
    'p_container_port',NULL,
    'p_clearing_agent',NULL,
    'p_shipping_line',NULL,
    'p_container_cargo',NULL,
    'p_from_location_id',context_row.location_ids[1],
    'p_to_location_id',context_row.location_ids[3]
  ) || pg_catalog.jsonb_build_object(
    'p_sender_name','UT runtime sender',
    'p_sender_phone','',
    'p_receiver_name','UT runtime receiver',
    'p_receiver_phone','',
    'p_freight',0,
    'p_vehicle_freight',0,
    'p_advance_vehicle',0,
    'p_advance_bilty',0,
    'p_advance_commission',0,
    'p_overweight_charges',0,
    'p_mt_charges_receivable',0,
    'p_mt_charges_payable',0,
    'p_party_commission',0,
    'p_broker_commission',0,
    'p_advance_brokerage',0,
    'p_lolo_charges',0,
    'p_other_income',0,
    'p_deduction_adjustment',0,
    'p_account_type',NULL,
    'p_items',pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'goods_name','UT-BILTY-MLOC-ITEM-'||context_row.test_token||'-MULTI',
      'quantity',1,'weight',1,'unit','runtime-test','remarks','rollback-only fixture'
    )),
    'p_loading_source','own_adda',
    'p_loading_source_other_adda_id',NULL,
    'p_freight_receivable_from','existing_counterparty',
    'p_freight_receivable_other_adda_id',NULL,
    'p_other_adda_due_date',NULL
  );

  -- 1-2. Create three ordered stops on each side and verify exact sequence.
  v_bilty_id:=public.save_bilty_with_ordered_locations(
    v_header,
    ARRAY[context_row.location_ids[1],context_row.location_ids[2],context_row.location_ids[3]]::uuid[],
    ARRAY[context_row.location_ids[3],context_row.location_ids[2],context_row.location_ids[1]]::uuid[]
  );
  SELECT
    pg_catalog.array_agg(stop.location_id ORDER BY stop.sequence_no)
      FILTER (WHERE stop.location_side='from'),
    pg_catalog.array_agg(stop.location_id ORDER BY stop.sequence_no)
      FILTER (WHERE stop.location_side='to')
  INTO v_from_ids,v_to_ids
  FROM public.bilty_location_stops AS stop
  WHERE stop.booking_id=v_bilty_id AND stop.adda_id=context_row.adda_id;
  IF v_from_ids IS DISTINCT FROM ARRAY[context_row.location_ids[1],context_row.location_ids[2],context_row.location_ids[3]]::uuid[]
     OR v_to_ids IS DISTINCT FROM ARRAY[context_row.location_ids[3],context_row.location_ids[2],context_row.location_ids[1]]::uuid[] THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_CREATE_ORDER_FAILED';
  END IF;
  RAISE NOTICE 'PASS create with multiple From/To locations persists exact order';

  SELECT booking.from_location_id,booking.to_location_id,booking.from_city,booking.to_city
  INTO v_from_scalar,v_to_scalar,v_from_projection,v_to_projection
  FROM public.bookings AS booking
  WHERE booking.id=v_bilty_id AND booking.adda_id=context_row.adda_id;
  IF NOT FOUND
     OR v_from_scalar IS DISTINCT FROM context_row.location_ids[1]
     OR v_to_scalar IS DISTINCT FROM context_row.location_ids[3]
     OR v_from_projection IS DISTINCT FROM context_row.location_names[1]||' → '||context_row.location_names[2]||' → '||context_row.location_names[3]
     OR v_to_projection IS DISTINCT FROM context_row.location_names[3]||' → '||context_row.location_names[2]||' → '||context_row.location_names[1] THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_CREATE_LEGACY_PROJECTION_FAILED';
  END IF;
  SELECT pg_catalog.count(*) INTO v_item_count
  FROM public.bilty_items AS item
  WHERE item.bilty_id=v_bilty_id
    AND item.goods_name='UT-BILTY-MLOC-ITEM-'||context_row.test_token||'-MULTI';
  IF v_item_count<>1 THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_CREATE_ITEM_NOT_SAVED';
  END IF;
  RAISE NOTICE 'PASS create preserves first-location scalar IDs and ordered from_city/to_city projections';

  SELECT booking.bilty_group_id
  INTO STRICT v_bilty_group_id
  FROM public.bookings AS booking
  WHERE booking.id=v_bilty_id AND booking.adda_id=context_row.adda_id;

  -- 3-4. Edit only this newly created Bilty and reorder both three-stop lists.
  v_header:=v_header||pg_catalog.jsonb_build_object(
    'p_bilty_id',v_bilty_id,
    'p_group_id',v_bilty_group_id,
    'p_booking_no',v_multi_no,
    'p_from_location_id',context_row.location_ids[2],
    'p_to_location_id',context_row.location_ids[1]
  );
  PERFORM public.save_bilty_with_ordered_locations(
    v_header,
    ARRAY[context_row.location_ids[2],context_row.location_ids[3],context_row.location_ids[1]]::uuid[],
    ARRAY[context_row.location_ids[1],context_row.location_ids[3],context_row.location_ids[2]]::uuid[]
  );
  SELECT
    pg_catalog.array_agg(stop.location_id ORDER BY stop.sequence_no)
      FILTER (WHERE stop.location_side='from'),
    pg_catalog.array_agg(stop.location_id ORDER BY stop.sequence_no)
      FILTER (WHERE stop.location_side='to')
  INTO v_from_ids,v_to_ids
  FROM public.bilty_location_stops AS stop
  WHERE stop.booking_id=v_bilty_id AND stop.adda_id=context_row.adda_id;
  SELECT booking.from_location_id,booking.to_location_id,booking.from_city,booking.to_city
  INTO v_from_scalar,v_to_scalar,v_from_projection,v_to_projection
  FROM public.bookings AS booking
  WHERE booking.id=v_bilty_id AND booking.adda_id=context_row.adda_id;
  IF v_from_ids IS DISTINCT FROM ARRAY[context_row.location_ids[2],context_row.location_ids[3],context_row.location_ids[1]]::uuid[]
     OR v_to_ids IS DISTINCT FROM ARRAY[context_row.location_ids[1],context_row.location_ids[3],context_row.location_ids[2]]::uuid[]
     OR v_from_scalar IS DISTINCT FROM context_row.location_ids[2]
     OR v_to_scalar IS DISTINCT FROM context_row.location_ids[1]
     OR v_from_projection IS DISTINCT FROM context_row.location_names[2]||' → '||context_row.location_names[3]||' → '||context_row.location_names[1]
     OR v_to_projection IS DISTINCT FROM context_row.location_names[1]||' → '||context_row.location_names[3]||' → '||context_row.location_names[2] THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_EDIT_REORDER_OR_PROJECTION_FAILED';
  END IF;
  SELECT pg_catalog.count(*) INTO v_item_count
  FROM public.bilty_items AS item
  WHERE item.bilty_id=v_bilty_id
    AND item.goods_name='UT-BILTY-MLOC-ITEM-'||context_row.test_token||'-MULTI';
  IF v_item_count<>1 THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_EDIT_DUPLICATED_OR_LOST_ITEM';
  END IF;
  RAISE NOTICE 'PASS edit reorders both sides and keeps scalar/text projections and items consistent';

  -- 5. A one-stop-per-side save retains legacy single-location compatibility.
  v_header:=v_header||pg_catalog.jsonb_build_object(
    'p_bilty_id',NULL,
    'p_booking_no',v_single_no,
    'p_reference_no',v_single_no,
    'p_from_location_id',context_row.location_ids[1],
    'p_to_location_id',context_row.location_ids[2],
    'p_items',pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'goods_name','UT-BILTY-MLOC-ITEM-'||context_row.test_token||'-SINGLE',
      'quantity',1,'weight',1,'unit','runtime-test','remarks','rollback-only legacy shape'
    ))
  );
  v_single_id:=public.save_bilty_with_ordered_locations(
    v_header,
    ARRAY[context_row.location_ids[1]]::uuid[],
    ARRAY[context_row.location_ids[2]]::uuid[]
  );
  SELECT
    pg_catalog.array_agg(stop.location_id ORDER BY stop.sequence_no)
      FILTER (WHERE stop.location_side='from'),
    pg_catalog.array_agg(stop.location_id ORDER BY stop.sequence_no)
      FILTER (WHERE stop.location_side='to')
  INTO v_from_ids,v_to_ids
  FROM public.bilty_location_stops AS stop
  WHERE stop.booking_id=v_single_id AND stop.adda_id=context_row.adda_id;
  SELECT booking.from_location_id,booking.to_location_id,booking.from_city,booking.to_city
  INTO v_from_scalar,v_to_scalar,v_from_projection,v_to_projection
  FROM public.bookings AS booking
  WHERE booking.id=v_single_id AND booking.adda_id=context_row.adda_id;
  IF v_from_ids IS DISTINCT FROM ARRAY[context_row.location_ids[1]]::uuid[]
     OR v_to_ids IS DISTINCT FROM ARRAY[context_row.location_ids[2]]::uuid[]
     OR v_from_scalar IS DISTINCT FROM context_row.location_ids[1]
     OR v_to_scalar IS DISTINCT FROM context_row.location_ids[2]
     OR v_from_projection IS DISTINCT FROM context_row.location_names[1]
     OR v_to_projection IS DISTINCT FROM context_row.location_names[2] THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_SINGLE_LOCATION_COMPATIBILITY_FAILED';
  END IF;
  RAISE NOTICE 'PASS single-location Bilty keeps legacy scalar and text compatibility';

  -- 6. Deliberately pass a nonexistent second From location. The header/item
  -- writer runs first; the location writer's exact validation error is caught
  -- in this PL/pgSQL subtransaction. The failed call must leave no header/items.
  LOOP
    v_missing_location:=pg_catalog.gen_random_uuid();
    EXIT WHEN NOT EXISTS (
      SELECT 1 FROM public.pakistan_locations AS location WHERE location.id=v_missing_location
    );
  END LOOP;
  v_header:=v_header||pg_catalog.jsonb_build_object(
    'p_bilty_id',NULL,
    'p_booking_no',v_failure_no,
    'p_reference_no',v_failure_no,
    'p_from_location_id',context_row.location_ids[1],
    'p_to_location_id',context_row.location_ids[2],
    'p_items',pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'goods_name',v_failure_item,'quantity',1,'weight',1,'unit','runtime-test',
      'remarks','must roll back with header'
    ))
  );
  BEGIN
    PERFORM public.save_bilty_with_ordered_locations(
      v_header,
      ARRAY[context_row.location_ids[1],v_missing_location]::uuid[],
      ARRAY[context_row.location_ids[2]]::uuid[]
    );
  EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS v_error_message=MESSAGE_TEXT;
    IF v_error_message IS DISTINCT FROM 'BILTY_LOCATION_INVALID_OR_INACTIVE_LOCATION' THEN
      RAISE;
    END IF;
    v_failure_caught:=true;
  END;
  IF NOT v_failure_caught THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_FORCED_LOCATION_FAILURE_NOT_RAISED';
  END IF;
  IF EXISTS (SELECT 1 FROM public.bookings AS booking WHERE booking.booking_no=v_failure_no)
     OR EXISTS (SELECT 1 FROM public.bilty_items AS item WHERE item.goods_name=v_failure_item) THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_HEADER_OR_ITEMS_SURVIVED_LOCATION_FAILURE';
  END IF;
  RAISE NOTICE 'PASS location-writer failure rolls back the preceding Bilty header and item write';

  -- 7. Use this non-Super-Admin actor to prove a different Adda is rejected.
  LOOP
    v_wrong_adda:=pg_catalog.gen_random_uuid();
    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.addas AS adda WHERE adda.id=v_wrong_adda);
  END LOOP;
  v_header:=v_header||pg_catalog.jsonb_build_object(
    'p_bilty_id',NULL,
    'p_adda_id',v_wrong_adda,
    'p_booking_no',v_wrong_adda_no,
    'p_reference_no',v_wrong_adda_no,
    'p_from_location_id',context_row.location_ids[1],
    'p_to_location_id',context_row.location_ids[2],
    'p_items',pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'goods_name',v_wrong_adda_item,'quantity',1,'weight',1,'unit','runtime-test',
      'remarks','unauthorized Adda must be rejected'
    ))
  );
  BEGIN
    PERFORM public.save_bilty_with_ordered_locations(
      v_header,
      ARRAY[context_row.location_ids[1]]::uuid[],
      ARRAY[context_row.location_ids[2]]::uuid[]
    );
  EXCEPTION WHEN insufficient_privilege THEN
    v_wrong_adda_caught:=true;
  END;
  IF NOT v_wrong_adda_caught THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_WRONG_ADDA_WAS_NOT_REJECTED';
  END IF;
  IF EXISTS (SELECT 1 FROM public.bookings AS booking WHERE booking.booking_no=v_wrong_adda_no)
     OR EXISTS (SELECT 1 FROM public.bilty_items AS item WHERE item.goods_name=v_wrong_adda_item) THEN
    RAISE EXCEPTION 'BILTY_MLOC_RUNTIME_WRONG_ADDA_LEFT_TEST_RECORDS';
  END IF;
  RAISE NOTICE 'PASS wrong-Adda Bilty create is rejected without leaving records';
END;
$bilty_mloc_runtime_tests$;

-- Preserve the generated Adda identifier in a psql variable so the post-rollback
-- cleanup check can also verify any Adda-trigger side effect (such as an owned
-- Oil Store) disappeared. This query is read-only and still inside the fixture
-- transaction; it does not alter test data.
RESET ROLE;
SELECT adda_id::text AS bilty_mloc_fixture_adda_id,
       user_id::text AS bilty_mloc_fixture_user_id
FROM pg_temp.bilty_mloc_runtime_context
\gset

-- Mandatory: no COMMIT in this test. Auth, profile, Adda, locations, any
-- Adda-trigger side effects, Bilties, items, and ordered stops all disappear.
ROLLBACK;

SELECT CASE WHEN NOT EXISTS (
         SELECT 1 FROM public.bookings AS booking
         WHERE booking.booking_no LIKE 'UT-BILTY-MLOC-'||:'test_token'||'-%'
       ) AND NOT EXISTS (
         SELECT 1 FROM public.bilty_items AS item
         WHERE item.goods_name LIKE 'UT-BILTY-MLOC-ITEM-'||:'test_token'||'-%'
       ) AND NOT EXISTS (
         SELECT 1
         FROM public.bilty_location_stops AS stop
         WHERE stop.adda_id=:'bilty_mloc_fixture_adda_id'::uuid
       ) AND NOT EXISTS (
         SELECT 1 FROM public.addas AS adda
         WHERE adda.name='UT-BILTY-MLOC-'||:'test_token'||'-ADDA'
       ) AND NOT EXISTS (
         SELECT 1 FROM auth.users AS auth_user
         WHERE auth_user.email='ut-bilty-mloc-'||:'test_token'||'@example.invalid'
       ) AND NOT EXISTS (
         SELECT 1 FROM auth.identities AS identity_row
         WHERE identity_row.user_id=:'bilty_mloc_fixture_user_id'::uuid
       ) AND NOT EXISTS (
         SELECT 1 FROM public.profiles AS profile
         WHERE profile.full_name='UT-BILTY-MLOC-'||:'test_token'||'-OPERATOR'
       ) AND NOT EXISTS (
         SELECT 1 FROM public.pakistan_locations AS location
         WHERE location.name LIKE 'UT-BILTY-MLOC-'||:'test_token'||'-LOC-%'
       ) THEN 'true' ELSE 'false' END AS bilty_mloc_cleanup_ok
\gset
\if :bilty_mloc_cleanup_ok
  \echo PASS explicit ROLLBACK leaves zero synthetic Auth, profile, Adda, location, Bilty, item, or stop records
\else
  \echo FAIL synthetic Bilty, item, or location records remain after ROLLBACK
  \quit 1
\endif

SELECT CASE WHEN pg_catalog.to_regclass('public.oil_shops') IS NOT NULL
            THEN 'true' ELSE 'false' END AS bilty_mloc_oil_shops_table_exists
\gset
\if :bilty_mloc_oil_shops_table_exists
  SELECT CASE WHEN NOT EXISTS (
           SELECT 1 FROM public.oil_shops AS shop
           WHERE shop.adda_id=:'bilty_mloc_fixture_adda_id'::uuid
         ) THEN 'true' ELSE 'false' END AS bilty_mloc_adda_trigger_cleanup_ok
  \gset
  \if :bilty_mloc_adda_trigger_cleanup_ok
    \echo PASS explicit ROLLBACK leaves no Adda-owned Oil Store side effect
  \else
    \echo FAIL an Adda-owned Oil Store side effect remains after ROLLBACK
    \quit 1
  \endif
\endif

SELECT CASE WHEN pg_catalog.to_regclass('public.audit_logs') IS NOT NULL
            THEN 'true' ELSE 'false' END AS bilty_mloc_audit_logs_table_exists
\gset
\if :bilty_mloc_audit_logs_table_exists
  SELECT CASE WHEN NOT EXISTS (
           SELECT 1 FROM public.audit_logs AS audit_row
           WHERE audit_row.table_name='addas'
             AND audit_row.record_id=:'bilty_mloc_fixture_adda_id'
         ) THEN 'true' ELSE 'false' END AS bilty_mloc_adda_audit_cleanup_ok
  \gset
  \if :bilty_mloc_adda_audit_cleanup_ok
    \echo PASS explicit ROLLBACK leaves no synthetic Adda audit record
  \else
    \echo FAIL a synthetic Adda audit record remains after ROLLBACK
    \quit 1
  \endif
\endif
