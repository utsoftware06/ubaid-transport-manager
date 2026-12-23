-- Read-only post-verifier for 202612170002_manual_diesel_atomic_draft_save.sql.
WITH rpc AS (
  SELECT pg_catalog.to_regprocedure('public.save_manual_voucher_draft_with_diesel(uuid,uuid,bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date,jsonb)') AS oid
), checks AS (
  SELECT 'request table exists with forced RLS and postgres owner' AS check_name,
         EXISTS (
           SELECT 1 FROM pg_catalog.pg_class c
           WHERE c.oid=pg_catalog.to_regclass('public.manual_voucher_diesel_save_requests')
             AND c.relrowsecurity AND c.relforcerowsecurity
             AND c.relowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
         ) AS passed
  UNION ALL SELECT 'request table has no direct RLS policies',
         NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policy p WHERE p.polrelid=pg_catalog.to_regclass('public.manual_voucher_diesel_save_requests'))
  UNION ALL SELECT 'request table has request, actor, Adda, Vehicle and payload columns',
         (SELECT pg_catalog.count(DISTINCT a.attname)=7
          FROM pg_catalog.pg_attribute a
          WHERE a.attrelid=pg_catalog.to_regclass('public.manual_voucher_diesel_save_requests')
            AND a.attnum>0 AND NOT a.attisdropped
            AND a.attname IN ('request_id','actor_id','adda_id','vehicle_id','request_fingerprint','voucher_id','result_payload'))
  UNION ALL SELECT 'request table has no direct client or service table privileges',
         NOT pg_catalog.has_table_privilege('anon','public.manual_voucher_diesel_save_requests','SELECT')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.manual_voucher_diesel_save_requests','SELECT')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.manual_voucher_diesel_save_requests','INSERT')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.manual_voucher_diesel_save_requests','UPDATE')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.manual_voucher_diesel_save_requests','DELETE')
         AND NOT pg_catalog.has_table_privilege('service_role','public.manual_voucher_diesel_save_requests','SELECT')
  UNION ALL SELECT 'orchestrator is postgres-owned SECURITY DEFINER with empty search_path',
         EXISTS (SELECT 1 FROM pg_catalog.pg_proc p CROSS JOIN rpc
           WHERE p.oid=rpc.oid AND p.prosecdef
             AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
             AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::text[])))
  UNION ALL SELECT 'orchestrator execute permission is authenticated only',
         EXISTS (SELECT 1 FROM rpc WHERE rpc.oid IS NOT NULL
           AND pg_catalog.has_function_privilege('authenticated',rpc.oid,'EXECUTE')
           AND NOT pg_catalog.has_function_privilege('anon',rpc.oid,'EXECUTE')
           AND NOT pg_catalog.has_function_privilege('service_role',rpc.oid,'EXECUTE'))
  UNION ALL SELECT 'orchestrator is the only overload',
         (SELECT pg_catalog.count(*)=1 FROM pg_catalog.pg_proc p
          WHERE p.pronamespace='public'::pg_catalog.regnamespace AND p.proname='save_manual_voucher_draft_with_diesel')
  UNION ALL SELECT 'atomic body includes Adda/Vehicle checks, stable request lock, existing protected writers and JSON result',
         EXISTS (SELECT 1 FROM pg_catalog.pg_proc p CROSS JOIN rpc
           WHERE p.oid=rpc.oid
             AND pg_catalog.strpos(p.prosrc,'p_adda_id')>0
             AND pg_catalog.strpos(p.prosrc,'pg_advisory_xact_lock')>0
             AND pg_catalog.strpos(p.prosrc,'save_manual_voucher_phase2_with_dates')>0
             AND pg_catalog.strpos(p.prosrc,'save_manual_voucher_diesel_with_payment')>0
             AND pg_catalog.strpos(p.prosrc,'request_conflict')>0
             AND pg_catalog.strpos(p.prosrc,'jsonb_build_object')>0)
)
SELECT check_name, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status
FROM checks
ORDER BY check_name;
