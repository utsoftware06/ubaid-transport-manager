WITH rpc AS (
  SELECT procedure_row.oid,procedure_row.prosrc,procedure_row.proowner,procedure_row.prosecdef,
         procedure_row.provolatile,procedure_row.proconfig,procedure_row.proacl
  FROM pg_catalog.pg_proc AS procedure_row
  JOIN pg_catalog.pg_namespace AS namespace_row ON namespace_row.oid=procedure_row.pronamespace
  WHERE namespace_row.nspname='public' AND procedure_row.proname='sync_manual_voucher_driver_selections'
    AND procedure_row.proargtypes='20 2950 2951'::oidvector
), acl AS (
  SELECT pg_catalog.array_agg(COALESCE(role_row.rolname::text,'PUBLIC')
    ORDER BY COALESCE(role_row.rolname::text,'PUBLIC') COLLATE "C") AS execute_grantees
  FROM rpc
  CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(rpc.proacl,pg_catalog.acldefault('f',rpc.proowner))) AS acl_row
  LEFT JOIN pg_catalog.pg_roles AS role_row ON role_row.oid=acl_row.grantee
  WHERE acl_row.privilege_type='EXECUTE'
), checks AS (
  SELECT 'exact function signature exists once'::text AS check_name,
    (SELECT count(*)=1 FROM rpc) AS passed,'one void RPC with (bigint,uuid,uuid[])'::text AS expected,
    (SELECT count(*)::text FROM rpc) AS actual
  UNION ALL
  SELECT 'function security contract is preserved',
    (SELECT rpc.proowner='postgres'::regrole AND rpc.prosecdef AND rpc.provolatile='v'
      AND rpc.proconfig @> ARRAY['search_path=""']::text[] FROM rpc),
    'owner postgres; SECURITY DEFINER; VOLATILE; empty search_path',
    (SELECT pg_catalog.concat_ws(';',pg_catalog.pg_get_userbyid(rpc.proowner),rpc.prosecdef,rpc.provolatile,rpc.proconfig::text) FROM rpc)
  UNION ALL
  SELECT 'direct execute ACL is authenticated/service_role only',
    (SELECT acl.execute_grantees=ARRAY['authenticated','postgres','service_role']::text[]
      AND pg_catalog.has_function_privilege('authenticated',rpc.oid,'EXECUTE')
      AND pg_catalog.has_function_privilege('service_role',rpc.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',rpc.oid,'EXECUTE') FROM rpc CROSS JOIN acl),
    '{authenticated,postgres,service_role}; anon/PUBLIC denied',
    (SELECT COALESCE(acl.execute_grantees::text,'<missing>') FROM acl)
  UNION ALL
  SELECT 'known pre-fix Manual context predicate is present for correction',
    (SELECT rpc.prosrc LIKE '%public.ut_other_adda_authorize(p_adda_id,false)%'
      AND rpc.prosrc LIKE '%MANUAL_VOUCHER_DRIVER_SELECTION_DRIVER_ADDA_MISMATCH%'
      AND rpc.prosrc LIKE '%manual_voucher_driver_selections%' FROM rpc),
    'tenant authorization, duplicate checks and protected selection writes',
    (SELECT CASE
      WHEN rpc.prosrc LIKE '%voucher.loading_id IS NOT NULL%'
       AND rpc.prosrc LIKE '%voucher.movement_group_id IS NOT NULL%'
        THEN 'known installed implementation references SELECT alias from a later IF; correction required'
      WHEN rpc.prosrc LIKE '%source_loading_id bigint%'
       AND rpc.prosrc LIKE '%source_movement_group_id uuid%'
        THEN 'corrected local-variable implementation already installed; do not reapply blindly'
      ELSE 'expected source anchors not found'
    END FROM rpc)
  UNION ALL
  SELECT 'required tables and related functions are present',
    pg_catalog.to_regclass('public.manual_voucher_details') IS NOT NULL
      AND pg_catalog.to_regclass('public.manual_voucher_driver_selections') IS NOT NULL
      AND pg_catalog.to_regprocedure('public.ut_other_adda_authorize(uuid,boolean)') IS NOT NULL,
    'Manual Voucher detail/link tables and authorization helper',
    pg_catalog.concat_ws(', ',pg_catalog.to_regclass('public.manual_voucher_details')::text,
      pg_catalog.to_regclass('public.manual_voucher_driver_selections')::text,
      pg_catalog.to_regprocedure('public.ut_other_adda_authorize(uuid,boolean)')::text)
)
SELECT check_name,CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS result,expected,actual
FROM checks
ORDER BY check_name;
