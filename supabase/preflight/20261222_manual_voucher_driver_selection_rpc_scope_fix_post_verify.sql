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
  SELECT 'function owner/security/search_path are correct',
    (SELECT rpc.proowner='postgres'::regrole AND rpc.prosecdef AND rpc.provolatile='v'
      AND rpc.proconfig @> ARRAY['search_path=""']::text[] FROM rpc),
    'owner postgres; SECURITY DEFINER; VOLATILE; empty search_path',
    (SELECT pg_catalog.concat_ws(';',pg_catalog.pg_get_userbyid(rpc.proowner),rpc.prosecdef,rpc.provolatile,rpc.proconfig::text) FROM rpc)
  UNION ALL
  SELECT 'function grants are unchanged and exact',
    (SELECT acl.execute_grantees=ARRAY['authenticated','postgres','service_role']::text[]
      AND pg_catalog.has_function_privilege('authenticated',rpc.oid,'EXECUTE')
      AND pg_catalog.has_function_privilege('service_role',rpc.oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',rpc.oid,'EXECUTE') FROM rpc CROSS JOIN acl),
    '{authenticated,postgres,service_role}; anon/PUBLIC denied',
    (SELECT COALESCE(acl.execute_grantees::text,'<missing>') FROM acl)
  UNION ALL
  SELECT 'manual context fields are selected into local variables',
    (SELECT rpc.prosrc LIKE '%source_loading_id bigint%'
      AND rpc.prosrc LIKE '%source_movement_group_id uuid%'
      AND rpc.prosrc LIKE '%voucher.loading_id,voucher.movement_group_id%'
      AND rpc.prosrc LIKE '%INTO source_adda_id,source_vehicle_id,source_status,source_type,source_archived_at,%' FROM rpc),
    'loading/movement context values selected and locally stored',
    (SELECT CASE WHEN rpc.prosrc LIKE '%source_loading_id bigint%' AND rpc.prosrc LIKE '%source_movement_group_id uuid%'
      THEN 'scope variables present' ELSE 'scope variables missing' END FROM rpc)
  UNION ALL
  SELECT 'context rejection uses selected locals, not an out-of-scope alias',
    (SELECT rpc.prosrc LIKE '%OR source_loading_id IS NOT NULL OR source_movement_group_id IS NOT NULL%'
      AND rpc.prosrc NOT LIKE '%OR voucher.loading_id IS NOT NULL OR voucher.movement_group_id IS NOT NULL%' FROM rpc),
    'manual source/link protections remain; no alias referenced outside SELECT',
    (SELECT CASE WHEN rpc.prosrc LIKE '%OR source_loading_id IS NOT NULL OR source_movement_group_id IS NOT NULL%'
      THEN 'local source-context predicate present' ELSE 'local predicate missing' END FROM rpc)
  UNION ALL
  SELECT 'tenant, driver, duplicate and draft validations remain',
    (SELECT rpc.prosrc LIKE '%public.ut_other_adda_authorize(p_adda_id,false)%'
      AND rpc.prosrc LIKE '%MANUAL_VOUCHER_DRIVER_SELECTION_DRIVER_ADDA_MISMATCH%'
      AND rpc.prosrc LIKE '%MANUAL_VOUCHER_DRIVER_SELECTION_LIST_INVALID%'
      AND rpc.prosrc LIKE '%source_status IS DISTINCT FROM ''draft''%' FROM rpc),
    'authorized Adda; same-Adda drivers; duplicate rejection; draft-only source',
    (SELECT 'checked function source' FROM rpc)
)
SELECT check_name,CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS result,expected,actual
FROM checks
ORDER BY check_name;
