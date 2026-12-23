BEGIN;

DO $preflight$
DECLARE
  rpc_oid oid:=pg_catalog.to_regprocedure('public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[])');
  execute_grantees text[];
BEGIN
  IF rpc_oid IS NULL THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SELECTION_RPC_MISSING';
  END IF;
  SELECT pg_catalog.array_agg(COALESCE(role_row.rolname::text,'PUBLIC') ORDER BY COALESCE(role_row.rolname::text,'PUBLIC') COLLATE "C")
  INTO execute_grantees
  FROM pg_catalog.aclexplode(COALESCE(
    (SELECT procedure_row.proacl FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=rpc_oid),
    pg_catalog.acldefault('f',(SELECT procedure_row.proowner FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=rpc_oid))
  )) AS acl_row
  LEFT JOIN pg_catalog.pg_roles AS role_row ON role_row.oid=acl_row.grantee
  WHERE acl_row.privilege_type='EXECUTE';

  IF (SELECT procedure_row.proowner FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=rpc_oid) IS DISTINCT FROM 'postgres'::pg_catalog.regrole
     OR NOT (SELECT procedure_row.prosecdef FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=rpc_oid)
     OR (SELECT procedure_row.provolatile FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=rpc_oid) IS DISTINCT FROM 'v'
     OR NOT (SELECT procedure_row.proconfig @> ARRAY['search_path=""']::text[] FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=rpc_oid)
     OR execute_grantees IS DISTINCT FROM ARRAY['authenticated','postgres','service_role']::text[]
     OR NOT pg_catalog.has_function_privilege('authenticated',rpc_oid,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role',rpc_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',rpc_oid,'EXECUTE')
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc AS procedure_row
       WHERE procedure_row.oid=rpc_oid
         AND procedure_row.prosrc LIKE '%public.ut_other_adda_authorize(p_adda_id,false)%'
         AND procedure_row.prosrc LIKE '%manual_voucher_driver_selections%'
         AND procedure_row.prosrc LIKE '%MANUAL_VOUCHER_DRIVER_SELECTION_DRIVER_ADDA_MISMATCH%'
     ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SELECTION_RPC_SECURITY_OR_SOURCE_PREFLIGHT_FAILED';
  END IF;
END
$preflight$;

CREATE OR REPLACE FUNCTION public.sync_manual_voucher_driver_selections(
  p_voucher_id bigint,
  p_adda_id uuid,
  p_driver_ids uuid[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  authorized_adda_id uuid;
  source_adda_id uuid;
  source_vehicle_id uuid;
  source_status text;
  source_type text;
  source_archived_at timestamptz;
  source_loading_id bigint;
  source_movement_group_id uuid;
BEGIN
  authorized_adda_id:=public.ut_other_adda_authorize(p_adda_id,false);
  IF p_voucher_id IS NULL OR p_adda_id IS NULL OR authorized_adda_id IS DISTINCT FROM p_adda_id THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_DRIVER_SELECTION_CONTEXT_INVALID';
  END IF;
  IF p_driver_ids IS NULL OR pg_catalog.cardinality(p_driver_ids)>100
     OR EXISTS (SELECT 1 FROM pg_catalog.unnest(p_driver_ids) AS selected(driver_id) WHERE selected.driver_id IS NULL)
     OR (SELECT pg_catalog.count(DISTINCT selected.driver_id) FROM pg_catalog.unnest(p_driver_ids) AS selected(driver_id))<>pg_catalog.cardinality(p_driver_ids) THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='MANUAL_VOUCHER_DRIVER_SELECTION_LIST_INVALID';
  END IF;

  SELECT detail.adda_id,detail.vehicle_id,detail.status,voucher.voucher_source,voucher.archived_at,
         voucher.loading_id,voucher.movement_group_id
    INTO source_adda_id,source_vehicle_id,source_status,source_type,source_archived_at,
         source_loading_id,source_movement_group_id
  FROM public.manual_voucher_details AS detail
  JOIN public.expenses AS voucher ON voucher.id=detail.voucher_id
  JOIN public.vehicles AS vehicle ON vehicle.id=detail.vehicle_id AND vehicle.adda_id=detail.adda_id
  WHERE detail.voucher_id=p_voucher_id
  FOR UPDATE OF detail,voucher;
  IF NOT FOUND OR source_type IS DISTINCT FROM 'manual' OR source_archived_at IS NOT NULL
     OR source_status IS DISTINCT FROM 'draft' OR source_adda_id IS DISTINCT FROM authorized_adda_id
     OR source_loading_id IS NOT NULL OR source_movement_group_id IS NOT NULL THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_DRIVER_SELECTION_SOURCE_NOT_AUTHORIZED';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_catalog.unnest(p_driver_ids) AS selected(driver_id)
    WHERE NOT EXISTS (SELECT 1 FROM public.drivers AS driver WHERE driver.id=selected.driver_id AND driver.adda_id=source_adda_id)
  ) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_DRIVER_SELECTION_DRIVER_ADDA_MISMATCH';
  END IF;

  PERFORM pg_catalog.set_config('ut.manual_voucher_sync','on',true);
  PERFORM pg_catalog.set_config('ut.manual_voucher_adda_id',source_adda_id::text,true);
  PERFORM pg_catalog.set_config('ut.manual_voucher_vehicle_id',source_vehicle_id::text,true);
  UPDATE public.manual_voucher_details AS detail
  SET driver_id=p_driver_ids[1],updated_at=pg_catalog.now()
  WHERE detail.voucher_id=p_voucher_id AND detail.status='draft';
  DELETE FROM public.manual_voucher_driver_selections AS selection_row WHERE selection_row.voucher_id=p_voucher_id;
  INSERT INTO public.manual_voucher_driver_selections(voucher_id,adda_id,driver_id,position)
  SELECT p_voucher_id,source_adda_id,selected.driver_id,selected.ordinality::smallint
  FROM pg_catalog.unnest(p_driver_ids) WITH ORDINALITY AS selected(driver_id,ordinality);
END
$function$;

ALTER FUNCTION public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[]) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[]) TO authenticated,service_role;

DO $postcondition$
DECLARE
  rpc_oid oid:=pg_catalog.to_regprocedure('public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[])');
  execute_grantees text[];
BEGIN
  SELECT pg_catalog.array_agg(COALESCE(role_row.rolname::text,'PUBLIC') ORDER BY COALESCE(role_row.rolname::text,'PUBLIC') COLLATE "C")
  INTO execute_grantees
  FROM pg_catalog.aclexplode(COALESCE(
    (SELECT procedure_row.proacl FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=rpc_oid),
    pg_catalog.acldefault('f',(SELECT procedure_row.proowner FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=rpc_oid))
  )) AS acl_row
  LEFT JOIN pg_catalog.pg_roles AS role_row ON role_row.oid=acl_row.grantee
  WHERE acl_row.privilege_type='EXECUTE';

  IF rpc_oid IS NULL
     OR (SELECT procedure_row.proowner FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=rpc_oid) IS DISTINCT FROM 'postgres'::pg_catalog.regrole
     OR NOT (SELECT procedure_row.prosecdef FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=rpc_oid)
     OR (SELECT procedure_row.provolatile FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=rpc_oid) IS DISTINCT FROM 'v'
     OR NOT (SELECT procedure_row.proconfig @> ARRAY['search_path=""']::text[] FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=rpc_oid)
     OR execute_grantees IS DISTINCT FROM ARRAY['authenticated','postgres','service_role']::text[]
     OR NOT pg_catalog.has_function_privilege('authenticated',rpc_oid,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role',rpc_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',rpc_oid,'EXECUTE')
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc AS procedure_row
       WHERE procedure_row.oid=rpc_oid
         AND procedure_row.prosrc LIKE '%source_loading_id bigint%'
         AND procedure_row.prosrc LIKE '%voucher.loading_id,voucher.movement_group_id%'
         AND procedure_row.prosrc LIKE '%OR source_loading_id IS NOT NULL OR source_movement_group_id IS NOT NULL%'
         AND procedure_row.prosrc LIKE '%public.ut_other_adda_authorize(p_adda_id,false)%'
         AND procedure_row.prosrc LIKE '%MANUAL_VOUCHER_DRIVER_SELECTION_DRIVER_ADDA_MISMATCH%'
     ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SELECTION_RPC_SCOPE_FIX_POSTCONDITION_FAILED';
  END IF;
END
$postcondition$;

COMMIT;
