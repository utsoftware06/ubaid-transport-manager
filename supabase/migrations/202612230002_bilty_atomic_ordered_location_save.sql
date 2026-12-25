BEGIN;

DO $bilty_atomic_locations_preflight$
BEGIN
  IF pg_catalog.to_regclass('public.bilty_location_stops') IS NULL
     OR pg_catalog.to_regprocedure('public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[])') IS NULL
     OR pg_catalog.to_regprocedure('public.save_bilty_with_items_v2(uuid,uuid,text,date,date,uuid,text,text,text,uuid,uuid,text,date,date,uuid,text,text,text,text,text,numeric,text,text,text,text,text,uuid,uuid,text,text,text,text,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,text,jsonb,text,uuid,text,uuid,date)') IS NULL
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc AS procedure_row
         JOIN pg_catalog.pg_namespace AS namespace_row ON namespace_row.oid=procedure_row.pronamespace
         WHERE namespace_row.nspname='public' AND procedure_row.proname='save_bilty_with_items_v2')<>1
     OR pg_catalog.to_regprocedure('public.save_bilty_with_ordered_locations(jsonb,uuid[],uuid[])') IS NOT NULL THEN
    RAISE EXCEPTION 'BILTY_ATOMIC_LOCATION_REQUIRED_DEPENDENCY_OR_RPC_STATE_FAILED';
  END IF;
END;
$bilty_atomic_locations_preflight$;

-- The verified V2 signature historically granted EXECUTE to anon. Revoke only
-- that direct grant; authenticated and service_role permissions are preserved.
REVOKE EXECUTE ON FUNCTION public.save_bilty_with_items_v2(
  uuid,uuid,text,date,date,uuid,text,text,text,uuid,uuid,text,date,date,uuid,text,text,text,text,text,
  numeric,text,text,text,text,text,uuid,uuid,text,text,text,text,numeric,numeric,numeric,numeric,numeric,
  numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,text,jsonb,text,uuid,text,uuid,date
) FROM anon;

DO $bilty_atomic_locations_security_preflight$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc AS procedure_row
    WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.save_bilty_with_items_v2(uuid,uuid,text,date,date,uuid,text,text,text,uuid,uuid,text,date,date,uuid,text,text,text,text,text,numeric,text,text,text,text,text,uuid,uuid,text,text,text,text,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,text,jsonb,text,uuid,text,uuid,date)')
      AND procedure_row.prorettype='uuid'::regtype
      AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
      AND NOT procedure_row.prosecdef
      AND procedure_row.provolatile='v'
      AND pg_catalog.array_length(procedure_row.proconfig,1)=1
      AND pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(procedure_row.proconfig[1]),'[[:space:]]','','g'),'"','')='search_path='
      AND pg_catalog.has_function_privilege('authenticated',procedure_row.oid,'EXECUTE')
      AND pg_catalog.has_function_privilege('service_role',procedure_row.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',procedure_row.oid,'EXECUTE')
      AND NOT EXISTS (
        SELECT 1
        FROM pg_catalog.aclexplode(COALESCE(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) AS acl
        WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE'
      )
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc AS procedure_row
    WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[])')
      AND procedure_row.prosecdef
      AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
      AND procedure_row.provolatile='v'
      AND pg_catalog.array_length(procedure_row.proconfig,1)=1
      AND pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(procedure_row.proconfig[1]),'[[:space:]]','','g'),'"','')='search_path='
      AND pg_catalog.has_function_privilege('authenticated',procedure_row.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',procedure_row.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',procedure_row.oid,'EXECUTE')
  ) THEN
    RAISE EXCEPTION 'BILTY_ATOMIC_LOCATION_DEPENDENCY_SECURITY_CONTRACT_FAILED';
  END IF;
END;
$bilty_atomic_locations_security_preflight$;

CREATE FUNCTION public.save_bilty_with_ordered_locations(
  p_bilty_header jsonb,
  p_from_location_ids uuid[],
  p_to_location_ids uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY INVOKER
VOLATILE
SET search_path=''
AS $function$
DECLARE
  v_bilty_id uuid;
  v_adda_id uuid;
  v_header_from_location_id uuid;
  v_header_to_location_id uuid;
BEGIN
  IF p_bilty_header IS NULL OR pg_catalog.jsonb_typeof(p_bilty_header) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='BILTY_ATOMIC_LOCATION_HEADER_REQUIRED';
  END IF;

  v_adda_id:=NULLIF(p_bilty_header->>'p_adda_id','')::uuid;
  v_header_from_location_id:=NULLIF(p_bilty_header->>'p_from_location_id','')::uuid;
  v_header_to_location_id:=NULLIF(p_bilty_header->>'p_to_location_id','')::uuid;
  IF v_adda_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='BILTY_ATOMIC_LOCATION_ADDA_REQUIRED';
  END IF;
  IF v_header_from_location_id IS DISTINCT FROM p_from_location_ids[1]
     OR v_header_to_location_id IS DISTINCT FROM p_to_location_ids[1] THEN
    RAISE EXCEPTION USING ERRCODE='23514', MESSAGE='BILTY_ATOMIC_LOCATION_FIRST_LOCATION_MISMATCH';
  END IF;

  -- Both protected writers execute in this RPC request's transaction. Any location
  -- validation or write error below aborts the preceding header/item write as well.
  v_bilty_id:=public.save_bilty_with_items_v2(
    NULLIF(p_bilty_header->>'p_bilty_id','')::uuid,
    v_adda_id,
    p_bilty_header->>'p_booking_no',
    NULLIF(p_bilty_header->>'p_booking_date','')::date,
    NULLIF(p_bilty_header->>'p_loading_date','')::date,
    NULLIF(p_bilty_header->>'p_group_id','')::uuid,
    p_bilty_header->>'p_trip_type',
    p_bilty_header->>'p_freight_type',
    p_bilty_header->>'p_bilty_type',
    NULLIF(p_bilty_header->>'p_party_id','')::uuid,
    NULLIF(p_bilty_header->>'p_broker_id','')::uuid,
    p_bilty_header->>'p_reference_no',
    NULLIF(p_bilty_header->>'p_departure_date','')::date,
    NULLIF(p_bilty_header->>'p_arrival_date','')::date,
    NULLIF(p_bilty_header->>'p_vehicle_id','')::uuid,
    p_bilty_header->>'p_external_vehicle_no',
    p_bilty_header->>'p_external_vehicle_type',
    p_bilty_header->>'p_external_owner_name',
    p_bilty_header->>'p_container_no',
    p_bilty_header->>'p_container_size',
    NULLIF(p_bilty_header->>'p_container_weight','')::numeric,
    p_bilty_header->>'p_container_serial',
    p_bilty_header->>'p_container_port',
    p_bilty_header->>'p_clearing_agent',
    p_bilty_header->>'p_shipping_line',
    p_bilty_header->>'p_container_cargo',
    NULLIF(p_bilty_header->>'p_from_location_id','')::uuid,
    NULLIF(p_bilty_header->>'p_to_location_id','')::uuid,
    p_bilty_header->>'p_sender_name',
    p_bilty_header->>'p_sender_phone',
    p_bilty_header->>'p_receiver_name',
    p_bilty_header->>'p_receiver_phone',
    NULLIF(p_bilty_header->>'p_freight','')::numeric,
    NULLIF(p_bilty_header->>'p_vehicle_freight','')::numeric,
    NULLIF(p_bilty_header->>'p_advance_vehicle','')::numeric,
    NULLIF(p_bilty_header->>'p_advance_bilty','')::numeric,
    NULLIF(p_bilty_header->>'p_advance_commission','')::numeric,
    NULLIF(p_bilty_header->>'p_overweight_charges','')::numeric,
    NULLIF(p_bilty_header->>'p_mt_charges_receivable','')::numeric,
    NULLIF(p_bilty_header->>'p_mt_charges_payable','')::numeric,
    NULLIF(p_bilty_header->>'p_party_commission','')::numeric,
    NULLIF(p_bilty_header->>'p_broker_commission','')::numeric,
    NULLIF(p_bilty_header->>'p_advance_brokerage','')::numeric,
    NULLIF(p_bilty_header->>'p_lolo_charges','')::numeric,
    NULLIF(p_bilty_header->>'p_other_income','')::numeric,
    NULLIF(p_bilty_header->>'p_deduction_adjustment','')::numeric,
    p_bilty_header->>'p_account_type',
    p_bilty_header->'p_items',
    p_bilty_header->>'p_loading_source',
    NULLIF(p_bilty_header->>'p_loading_source_other_adda_id','')::uuid,
    p_bilty_header->>'p_freight_receivable_from',
    NULLIF(p_bilty_header->>'p_freight_receivable_other_adda_id','')::uuid,
    NULLIF(p_bilty_header->>'p_other_adda_due_date','')::date
  );

  PERFORM public.save_bilty_location_stops(
    v_bilty_id,
    v_adda_id,
    p_from_location_ids,
    p_to_location_ids
  );
  RETURN v_bilty_id;
END;
$function$;

ALTER FUNCTION public.save_bilty_with_ordered_locations(jsonb,uuid[],uuid[]) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.save_bilty_with_ordered_locations(jsonb,uuid[],uuid[]) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.save_bilty_with_ordered_locations(jsonb,uuid[],uuid[]) TO authenticated;

DO $bilty_atomic_locations_postcondition$
DECLARE
  v_proc oid:=pg_catalog.to_regprocedure('public.save_bilty_with_ordered_locations(jsonb,uuid[],uuid[])');
  v_v2_proc oid:=pg_catalog.to_regprocedure('public.save_bilty_with_items_v2(uuid,uuid,text,date,date,uuid,text,text,text,uuid,uuid,text,date,date,uuid,text,text,text,text,text,numeric,text,text,text,text,text,uuid,uuid,text,text,text,text,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,text,jsonb,text,uuid,text,uuid,date)');
  v_source text;
BEGIN
  SELECT procedure_row.prosrc INTO v_source FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=v_proc;
  IF v_proc IS NULL
     OR v_v2_proc IS NULL
     OR NOT pg_catalog.has_function_privilege('authenticated',v_v2_proc,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role',v_v2_proc,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',v_v2_proc,'EXECUTE')
     OR EXISTS (SELECT 1 FROM pg_catalog.aclexplode((SELECT COALESCE(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner)) FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=v_v2_proc)) AS acl WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE')
     OR pg_catalog.pg_get_userbyid((SELECT procedure_row.proowner FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=v_proc))<>'postgres'
     OR (SELECT procedure_row.prosecdef FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=v_proc)
     OR (SELECT procedure_row.provolatile FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=v_proc)<>'v'
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_proc AS procedure_row, LATERAL pg_catalog.unnest(procedure_row.proconfig) AS config(setting)
                    WHERE procedure_row.oid=v_proc AND pg_catalog.replace(pg_catalog.lower(config.setting),'"','')='search_path=')
     OR pg_catalog.has_function_privilege('authenticated',v_proc,'EXECUTE') IS NOT TRUE
     OR pg_catalog.has_function_privilege('anon',v_proc,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',v_proc,'EXECUTE')
     OR EXISTS (SELECT 1 FROM pg_catalog.aclexplode((SELECT COALESCE(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner)) FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=v_proc)) AS acl WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE')
     OR v_source IS NULL
     OR pg_catalog.strpos(v_source,'public.save_bilty_with_items_v2(')=0
     OR pg_catalog.strpos(v_source,'public.save_bilty_location_stops(')<=pg_catalog.strpos(v_source,'public.save_bilty_with_items_v2(')
     OR pg_catalog.strpos(v_source,'p_from_location_ids[1]')=0
     OR pg_catalog.strpos(v_source,'p_to_location_ids[1]')=0 THEN
    RAISE EXCEPTION 'BILTY_ATOMIC_LOCATION_POSTCONDITION_FAILED';
  END IF;
END;
$bilty_atomic_locations_postcondition$;

NOTIFY pgrst, 'reload schema';

COMMIT;
