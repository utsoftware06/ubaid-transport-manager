-- Read-only post-migration contract verification.
WITH objects AS (
  SELECT pg_catalog.to_regclass('public.loading_driver_selections') AS loading_table,
         pg_catalog.to_regclass('public.manual_voucher_driver_selections') AS manual_table,
         pg_catalog.to_regprocedure('public.sync_loading_driver_selections(bigint,uuid,uuid[])') AS loading_rpc,
         pg_catalog.to_regprocedure('public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[])') AS manual_rpc,
         pg_catalog.to_regprocedure('public.ut_guard_loading_driver_selection()') AS loading_guard,
         pg_catalog.to_regprocedure('public.ut_guard_manual_voucher_driver_selection()') AS manual_guard,
         pg_catalog.to_regprocedure('public.ut_resolve_loading_driver_selection_adda(bigint)') AS loading_context_helper
)
SELECT check_name,pass,evidence FROM (
  SELECT 'selection tables and tenant RLS' AS check_name,
         loading_table IS NOT NULL AND manual_table IS NOT NULL
         AND coalesce((SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid=loading_table),false)
         AND coalesce((SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid=manual_table),false)
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_policy WHERE polrelid=loading_table AND polname='loading_driver_selections_tenant_select')
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_policy WHERE polrelid=manual_table AND polname='manual_voucher_driver_selections_tenant_select')
         AS pass,
         pg_catalog.jsonb_build_object('loading_table',loading_table::text,'manual_table',manual_table::text) AS evidence
  FROM objects
  UNION ALL
  SELECT 'protected RPCs and private resolver security',
         loading_rpc IS NOT NULL AND manual_rpc IS NOT NULL AND loading_guard IS NOT NULL
         AND manual_guard IS NOT NULL AND loading_context_helper IS NOT NULL
         AND (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid=loading_rpc)
         AND (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid=manual_rpc)
         AND (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid=loading_guard)
         AND (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid=manual_guard)
         AND (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid=loading_context_helper)
         AND (SELECT provolatile='s' FROM pg_catalog.pg_proc WHERE oid=loading_context_helper)
         AND (SELECT proowner='postgres'::pg_catalog.regrole FROM pg_catalog.pg_proc WHERE oid=loading_rpc)
         AND (SELECT proowner='postgres'::pg_catalog.regrole FROM pg_catalog.pg_proc WHERE oid=manual_rpc)
         AND (SELECT proowner='postgres'::pg_catalog.regrole FROM pg_catalog.pg_proc WHERE oid=loading_guard)
         AND (SELECT proowner='postgres'::pg_catalog.regrole FROM pg_catalog.pg_proc WHERE oid=manual_guard)
         AND (SELECT proowner='postgres'::pg_catalog.regrole FROM pg_catalog.pg_proc WHERE oid=loading_context_helper)
         AND (SELECT proconfig @> ARRAY['search_path=""'] FROM pg_catalog.pg_proc WHERE oid=loading_rpc)
         AND (SELECT proconfig @> ARRAY['search_path=""'] FROM pg_catalog.pg_proc WHERE oid=manual_rpc)
         AND (SELECT proconfig @> ARRAY['search_path=""'] FROM pg_catalog.pg_proc WHERE oid=loading_guard)
         AND (SELECT proconfig @> ARRAY['search_path=""'] FROM pg_catalog.pg_proc WHERE oid=manual_guard)
         AND (SELECT proconfig @> ARRAY['search_path=""'] FROM pg_catalog.pg_proc WHERE oid=loading_context_helper)
         AND pg_catalog.has_function_privilege('authenticated',loading_rpc,'EXECUTE')
         AND pg_catalog.has_function_privilege('authenticated',manual_rpc,'EXECUTE')
         AND pg_catalog.has_function_privilege('service_role',loading_rpc,'EXECUTE')
         AND pg_catalog.has_function_privilege('service_role',manual_rpc,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('anon',loading_rpc,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('anon',manual_rpc,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('authenticated',loading_context_helper,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('anon',loading_context_helper,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('service_role',loading_context_helper,'EXECUTE')
         AS pass,
         pg_catalog.jsonb_build_object('loading_rpc',loading_rpc::text,'manual_rpc',manual_rpc::text,
           'loading_context_helper',loading_context_helper::text,
           'helper_owner',(SELECT pg_catalog.pg_get_userbyid(proowner) FROM pg_catalog.pg_proc WHERE oid=loading_context_helper)) AS evidence
  FROM objects
  UNION ALL
  SELECT 'legacy primary selections backfilled',
         NOT EXISTS (
           SELECT 1 FROM public.loadings AS loading
           WHERE loading.driver_id IS NOT NULL AND NOT EXISTS (
             SELECT 1 FROM public.loading_driver_selections AS selection_row
             WHERE selection_row.loading_id=loading.id AND selection_row.driver_id=loading.driver_id AND selection_row.position=1
           )
         ) AND NOT EXISTS (
           SELECT 1 FROM public.manual_voucher_details AS detail
           WHERE detail.driver_id IS NOT NULL AND NOT EXISTS (
             SELECT 1 FROM public.manual_voucher_driver_selections AS selection_row
             WHERE selection_row.voucher_id=detail.voucher_id AND selection_row.driver_id=detail.driver_id AND selection_row.position=1
           )
         ),
         pg_catalog.jsonb_build_object('loading_primary_rows',(
           SELECT pg_catalog.count(*) FROM public.loadings AS loading WHERE loading.driver_id IS NOT NULL
         ),'manual_primary_rows',(
           SELECT pg_catalog.count(*) FROM public.manual_voucher_details AS detail WHERE detail.driver_id IS NOT NULL
         ))
  FROM objects
  UNION ALL
  SELECT 'source guards and precise bookingless fallback',
         EXISTS (SELECT 1 FROM pg_catalog.pg_trigger WHERE tgrelid=loading_table AND tgname='loading_driver_selections_tenant_guard' AND tgenabled='O' AND NOT tgisinternal)
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_trigger WHERE tgrelid=manual_table AND tgname='manual_voucher_driver_selections_tenant_guard' AND tgenabled='O' AND NOT tgisinternal)
         AND EXISTS (
           SELECT 1 FROM pg_catalog.pg_proc AS procedure_row
           WHERE procedure_row.oid=loading_context_helper
             AND procedure_row.prosrc LIKE '%public.ut_resolve_voucher_context(voucher_row.id)%'
             AND procedure_row.prosrc LIKE '%source_loading_count<>1%'
             AND procedure_row.prosrc LIKE '%source_loadings_valid IS DISTINCT FROM true%'
             AND procedure_row.prosrc LIKE '%voucher_row.voucher_source IS NOT NULL%'
             AND procedure_row.prosrc LIKE '%voucher_row.movement_group_id IS NOT NULL%'
             AND procedure_row.prosrc LIKE '%voucher_row.loading_id IS DISTINCT FROM p_loading_id%'
             AND procedure_row.prosrc LIKE '%linked_driver.adda_id IS NOT DISTINCT FROM%'
         )
         AND EXISTS (
           SELECT 1 FROM pg_catalog.pg_proc AS procedure_row
           WHERE procedure_row.oid=loading_rpc
             AND procedure_row.prosrc LIKE '%public.ut_resolve_loading_driver_selection_adda(p_loading_id)%'
         )
         AND NOT pg_catalog.has_function_privilege('authenticated',loading_guard,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('anon',loading_guard,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('service_role',loading_guard,'EXECUTE')
         AS pass,
         pg_catalog.jsonb_build_object('loading_guard',loading_guard::text,'manual_guard',manual_guard::text,
           'loading_context_helper',loading_context_helper::text) AS evidence
  FROM objects
  UNION ALL
  SELECT 'authenticated direct writes denied',
         NOT pg_catalog.has_table_privilege('authenticated','public.loading_driver_selections','INSERT,UPDATE,DELETE')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.manual_voucher_driver_selections','INSERT,UPDATE,DELETE')
         AND NOT pg_catalog.has_table_privilege('anon','public.loading_driver_selections','SELECT,INSERT,UPDATE,DELETE')
         AND NOT pg_catalog.has_table_privilege('anon','public.manual_voucher_driver_selections','SELECT,INSERT,UPDATE,DELETE')
         AND NOT pg_catalog.has_table_privilege('service_role','public.loading_driver_selections','INSERT,UPDATE,DELETE')
         AND NOT pg_catalog.has_table_privilege('service_role','public.manual_voucher_driver_selections','INSERT,UPDATE,DELETE'),
         pg_catalog.jsonb_build_object('loading_select',pg_catalog.has_table_privilege('authenticated','public.loading_driver_selections','SELECT'),
           'manual_select',pg_catalog.has_table_privilege('authenticated','public.manual_voucher_driver_selections','SELECT'))
) AS checks;
