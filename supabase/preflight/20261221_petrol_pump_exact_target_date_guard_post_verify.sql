-- READ ONLY: verify 202612210001_petrol_pump_exact_target_date_guard.sql.
WITH resolved AS (
  SELECT
    pg_catalog.to_regprocedure('public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)') AS generic_oid,
    pg_catalog.to_regprocedure('public.ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean)') AS helper_oid,
    pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)') AS target_oid
), sources AS (
  SELECT resolved.*,
    (SELECT procedure_row.prosrc FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=resolved.generic_oid) AS generic_source,
    (SELECT procedure_row.prosrc FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=resolved.helper_oid) AS helper_source,
    (SELECT procedure_row.prosrc FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=resolved.target_oid) AS target_source
  FROM resolved
), checks AS (
  SELECT 'private helper signature exists'::text AS check_name,helper_oid IS NOT NULL AS passed,
         'ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean)'::text AS expected,
         coalesce(helper_oid::text,'missing') AS actual FROM sources
  UNION ALL SELECT 'public generic chronology guard remains active',
         pg_catalog.strpos(coalesce(generic_source,''),'PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT')>0
           AND pg_catalog.strpos(coalesce(generic_source,''),'ut_save_petrol_pump_payment_internal')=0,
         'generic writer retains its guard and does not route through the helper',
         CASE WHEN pg_catalog.strpos(coalesce(generic_source,''),'PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT')>0
                    AND pg_catalog.strpos(coalesce(generic_source,''),'ut_save_petrol_pump_payment_internal')=0 THEN 'guard present; no helper call' ELSE 'contract mismatch' END FROM sources
  UNION ALL SELECT 'helper skips only the pump-wide chronology predicate',
         pg_catalog.strpos(coalesce(helper_source,''),'if p_allow_locked_manual_backdate is not true and exists(')>0
           AND pg_catalog.strpos(coalesce(helper_source,''),'MANUAL_DIESEL_SELECTED_PAYMENT_EDIT_LOCKED')>0
           AND pg_catalog.strpos(coalesce(helper_source,''),'PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT')>0
           AND pg_catalog.strpos(coalesce(helper_source,''),'public.rebuild_petrol_pump_accounting')>0,
         'only chronology is conditional; locked-payment edit protection and accounting rebuild remain',
         CASE WHEN pg_catalog.strpos(coalesce(helper_source,''),'if p_allow_locked_manual_backdate is not true and exists(')>0
                    AND pg_catalog.strpos(coalesce(helper_source,''),'MANUAL_DIESEL_SELECTED_PAYMENT_EDIT_LOCKED')>0
                    AND pg_catalog.strpos(coalesce(helper_source,''),'public.rebuild_petrol_pump_accounting')>0 THEN 'expected guards present' ELSE 'contract mismatch' END FROM sources
  UNION ALL SELECT 'exact-target RPC calls helper with internal bypass flag',
         pg_catalog.strpos(coalesce(target_source,''),'public.ut_save_petrol_pump_payment_internal(')>0
           AND pg_catalog.strpos(coalesce(target_source,''),'normalized_remarks,true')>0
           AND pg_catalog.strpos(coalesce(target_source,''),'public.save_petrol_pump_payment(')=0,
         'one private helper call with final argument TRUE; no generic writer call',
         CASE WHEN pg_catalog.strpos(coalesce(target_source,''),'public.ut_save_petrol_pump_payment_internal(')>0
                    AND pg_catalog.strpos(coalesce(target_source,''),'normalized_remarks,true')>0 THEN 'private call present' ELSE 'contract mismatch' END FROM sources
  UNION ALL SELECT 'historical allocation snapshot and rejection remain',
         pg_catalog.strpos(coalesce(target_source,''),'prior_allocations')>0
           AND pg_catalog.strpos(coalesce(target_source,''),'rebuilt_prior_allocations IS DISTINCT FROM prior_allocations')>0
           AND pg_catalog.strpos(coalesce(target_source,''),'PETROL_DIESEL_INSTALLMENT_WOULD_REASSIGN_HISTORICAL_FIFO')>0,
         'old allocation snapshot is compared after rebuild and mismatch raises',
         CASE WHEN pg_catalog.strpos(coalesce(target_source,''),'rebuilt_prior_allocations IS DISTINCT FROM prior_allocations')>0 THEN 'present' ELSE 'missing' END FROM sources
  UNION ALL SELECT 'helper security metadata is locked down',
         EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=helper_oid
           AND procedure_row.proowner=(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
           AND procedure_row.prosecdef AND procedure_row.provolatile='v'
           AND 'search_path=pg_catalog'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[])))
           AND NOT pg_catalog.has_function_privilege('anon',helper_oid,'EXECUTE')
           AND NOT pg_catalog.has_function_privilege('authenticated',helper_oid,'EXECUTE')
           AND NOT pg_catalog.has_function_privilege('service_role',helper_oid,'EXECUTE')
           AND NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row,
             LATERAL pg_catalog.aclexplode(coalesce(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) acl_row
             WHERE procedure_row.oid=helper_oid AND acl_row.grantee=0 AND acl_row.privilege_type='EXECUTE'),
         'postgres-owned SECURITY DEFINER, VOLATILE, search_path=pg_catalog; no PUBLIC/browser/service EXECUTE',
         coalesce((SELECT pg_catalog.concat_ws(';',owner_row.rolname,procedure_row.prosecdef,procedure_row.provolatile,procedure_row.proconfig,procedure_row.proacl)
           FROM pg_catalog.pg_proc procedure_row JOIN pg_catalog.pg_roles owner_row ON owner_row.oid=procedure_row.proowner
           WHERE procedure_row.oid=helper_oid),'missing') FROM sources
  UNION ALL SELECT 'existing public RPC metadata and execution contracts remain',
         EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=generic_oid
           AND procedure_row.proowner=(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
           AND procedure_row.prosecdef AND procedure_row.provolatile='v'
           AND regexp_replace(coalesce(procedure_row.proconfig::text,''),'[{}," ]','','g')='search_path=pg_catalog')
           AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=target_oid
           AND procedure_row.proowner=(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
           AND procedure_row.prosecdef AND procedure_row.provolatile='v'
           AND 'search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[])))
           AND pg_catalog.has_function_privilege('authenticated',generic_oid,'EXECUTE')
           AND NOT pg_catalog.has_function_privilege('anon',generic_oid,'EXECUTE')
           AND pg_catalog.has_function_privilege('service_role',generic_oid,'EXECUTE')
           AND pg_catalog.has_function_privilege('authenticated',target_oid,'EXECUTE')
           AND NOT pg_catalog.has_function_privilege('anon',target_oid,'EXECUTE')
           AND NOT pg_catalog.has_function_privilege('service_role',target_oid,'EXECUTE'),
         'generic and target remain postgres-owned SECDEF with their fixed paths and existing role contracts',
         'generic auth='||coalesce(pg_catalog.has_function_privilege('authenticated',generic_oid,'EXECUTE')::text,'missing')||
           ', generic service_role='||coalesce(pg_catalog.has_function_privilege('service_role',generic_oid,'EXECUTE')::text,'missing')||
           ', generic anon='||coalesce(pg_catalog.has_function_privilege('anon',generic_oid,'EXECUTE')::text,'missing')||
           ', target auth='||coalesce(pg_catalog.has_function_privilege('authenticated',target_oid,'EXECUTE')::text,'missing') FROM sources
  UNION ALL SELECT 'generic writer has no PUBLIC or anon EXECUTE grant',
         NOT pg_catalog.has_function_privilege('anon',generic_oid,'EXECUTE')
           AND NOT EXISTS(
             SELECT 1 FROM pg_catalog.pg_proc procedure_row,
               LATERAL pg_catalog.aclexplode(coalesce(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) acl_row
             WHERE procedure_row.oid=generic_oid AND acl_row.privilege_type='EXECUTE'
               AND acl_row.grantee IN (0,(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='anon'))
           )
           AND pg_catalog.has_function_privilege('authenticated',generic_oid,'EXECUTE')
           AND pg_catalog.has_function_privilege('service_role',generic_oid,'EXECUTE'),
         'PUBLIC/anon denied while authenticated and service_role are preserved',
         'auth='||coalesce(pg_catalog.has_function_privilege('authenticated',generic_oid,'EXECUTE')::text,'missing')||
           ', service_role='||coalesce(pg_catalog.has_function_privilege('service_role',generic_oid,'EXECUTE')::text,'missing')||
           ', anon='||coalesce(pg_catalog.has_function_privilege('anon',generic_oid,'EXECUTE')::text,'missing') FROM sources
  UNION ALL SELECT 'helper has exactly one trusted caller',
         (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row
          WHERE procedure_row.prosrc ILIKE '%ut_save_petrol_pump_payment_internal%')=1
           AND pg_catalog.strpos(coalesce(target_source,''),'ut_save_petrol_pump_payment_internal')>0,
         'only create_petrol_pump_diesel_installment_payment references helper',
         (SELECT pg_catalog.count(*)::text FROM pg_catalog.pg_proc procedure_row
          WHERE procedure_row.prosrc ILIKE '%ut_save_petrol_pump_payment_internal%') FROM sources
  UNION ALL SELECT 'no unexpected writer/helper overloads',
         (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace AND procedure_row.proname='save_petrol_pump_payment')=1
           AND (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace AND procedure_row.proname='create_petrol_pump_diesel_installment_payment')=1
           AND (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace AND procedure_row.proname='ut_save_petrol_pump_payment_internal')=1,
         'one writer overload, one target overload, one private helper overload',
         (SELECT pg_catalog.count(*)::text FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace AND procedure_row.proname='save_petrol_pump_payment')||' writer / '||
           (SELECT pg_catalog.count(*)::text FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace AND procedure_row.proname='create_petrol_pump_diesel_installment_payment')||' target / '||
           (SELECT pg_catalog.count(*)::text FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace AND procedure_row.proname='ut_save_petrol_pump_payment_internal')||' helper' FROM sources
)
SELECT check_name,CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status,expected,actual
FROM checks ORDER BY check_name;
