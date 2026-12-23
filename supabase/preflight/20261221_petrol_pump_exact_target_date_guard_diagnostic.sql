-- READ ONLY: inspect the exact-target date-guard migration state.
-- Run only against the intended Supabase project after confirming its identity.

-- 1. Complete definitions of the generic writer, private helper, and exact-target RPC.
WITH requested(signature, oid) AS (
  VALUES
    ('public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)'::text,
     pg_catalog.to_regprocedure('public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)')),
    ('public.ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean)'::text,
     pg_catalog.to_regprocedure('public.ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean)')),
    ('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)'::text,
     pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)'))
)
SELECT signature,
       CASE WHEN oid IS NULL THEN 'MISSING' ELSE pg_catalog.pg_get_functiondef(oid) END AS function_definition
FROM requested
ORDER BY signature;

-- 2. Function security metadata, direct ACL entries, and effective API-role permissions.
WITH requested(signature, oid) AS (
  VALUES
    ('generic_writer'::text,
     pg_catalog.to_regprocedure('public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)')),
    ('private_helper'::text,
     pg_catalog.to_regprocedure('public.ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean)')),
    ('exact_target_rpc'::text,
     pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)'))
)
SELECT requested.signature,
       coalesce(procedure_row.oid::regprocedure::text,'MISSING') AS resolved_signature,
       owner_row.rolname AS owner,
       procedure_row.prosecdef AS security_definer,
       procedure_row.provolatile AS volatility,
       procedure_row.proconfig AS function_settings,
       procedure_row.proacl AS raw_acl,
       coalesce((
         SELECT pg_catalog.array_agg(
           CASE WHEN acl_row.grantee=0 THEN 'PUBLIC' ELSE coalesce(grantee_row.rolname::text,'<unknown>') END
             || ':' || acl_row.privilege_type || ':' || acl_row.is_grantable::text
           ORDER BY CASE WHEN acl_row.grantee=0 THEN 'PUBLIC' ELSE coalesce(grantee_row.rolname::text,'<unknown>') END,
                    acl_row.privilege_type
         )
         FROM pg_catalog.aclexplode(coalesce(procedure_row.proacl,
              pg_catalog.acldefault('f',procedure_row.proowner))) acl_row
         LEFT JOIN pg_catalog.pg_roles grantee_row ON grantee_row.oid=acl_row.grantee
       ),ARRAY[]::text[]) AS direct_acl_entries,
       coalesce(pg_catalog.has_function_privilege('postgres',requested.oid,'EXECUTE'),false) AS postgres_execute,
       coalesce(pg_catalog.has_function_privilege('anon',requested.oid,'EXECUTE'),false) AS anon_execute,
       coalesce(pg_catalog.has_function_privilege('authenticated',requested.oid,'EXECUTE'),false) AS authenticated_execute,
       coalesce(pg_catalog.has_function_privilege('service_role',requested.oid,'EXECUTE'),false) AS service_role_execute
FROM requested
LEFT JOIN pg_catalog.pg_proc procedure_row ON procedure_row.oid=requested.oid
LEFT JOIN pg_catalog.pg_roles owner_row ON owner_row.oid=procedure_row.proowner
ORDER BY requested.signature;

-- 3. All-schema source-bearing routines and SQL objects that mention the helper.
WITH object_sources AS (
  SELECT namespace_row.nspname AS schema_name,
         'function'::text AS object_kind,
         procedure_row.proname||'('||pg_catalog.pg_get_function_identity_arguments(procedure_row.oid)||')' AS object_name,
         procedure_row.prosrc AS definition_text,
         procedure_row.proowner::regrole::text AS owner,
         procedure_row.prosecdef AS security_definer,
         procedure_row.proconfig AS function_settings
  FROM pg_catalog.pg_proc procedure_row
  JOIN pg_catalog.pg_namespace namespace_row ON namespace_row.oid=procedure_row.pronamespace
  UNION ALL
  SELECT namespace_row.nspname,'view'::text,relation_row.relname,
         pg_catalog.pg_get_viewdef(relation_row.oid,true),NULL::text,NULL::boolean,NULL::text[]
  FROM pg_catalog.pg_class relation_row
  JOIN pg_catalog.pg_namespace namespace_row ON namespace_row.oid=relation_row.relnamespace
  WHERE relation_row.relkind IN ('v','m')
  UNION ALL
  SELECT namespace_row.nspname,'rule'::text,relation_row.relname||'.'||rewrite_row.rulename,
         pg_catalog.pg_get_ruledef(rewrite_row.oid,true),NULL::text,NULL::boolean,NULL::text[]
  FROM pg_catalog.pg_rewrite rewrite_row
  JOIN pg_catalog.pg_class relation_row ON relation_row.oid=rewrite_row.ev_class
  JOIN pg_catalog.pg_namespace namespace_row ON namespace_row.oid=relation_row.relnamespace
  UNION ALL
  SELECT namespace_row.nspname,'policy'::text,relation_row.relname||'.'||policy_row.polname,
         coalesce(pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid,true),'')||' '||
           coalesce(pg_catalog.pg_get_expr(policy_row.polwithcheck,policy_row.polrelid,true),''),
         NULL::text,NULL::boolean,NULL::text[]
  FROM pg_catalog.pg_policy policy_row
  JOIN pg_catalog.pg_class relation_row ON relation_row.oid=policy_row.polrelid
  JOIN pg_catalog.pg_namespace namespace_row ON namespace_row.oid=relation_row.relnamespace
)
SELECT schema_name,object_kind,object_name,owner,security_definer,function_settings,definition_text
FROM object_sources
WHERE definition_text ILIKE '%ut_save_petrol_pump_payment_internal%'
ORDER BY schema_name,object_kind,object_name;

-- 4. Migration-relevant overload counts and exact-target routing counts.
WITH resolved AS (
  SELECT pg_catalog.to_regprocedure('public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)') AS generic_oid,
         pg_catalog.to_regprocedure('public.ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean)') AS helper_oid,
         pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)') AS target_oid
), counts AS (
  SELECT
    (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace AND procedure_row.proname='save_petrol_pump_payment') AS generic_overloads,
    (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace AND procedure_row.proname='ut_save_petrol_pump_payment_internal') AS helper_overloads,
    (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace AND procedure_row.proname='create_petrol_pump_diesel_installment_payment') AS target_overloads,
    (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.prosrc ILIKE '%ut_save_petrol_pump_payment_internal%') AS helper_reference_count,
    (SELECT pg_catalog.count(*) FROM pg_catalog.regexp_matches(coalesce((SELECT procedure_row.prosrc FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=resolved.target_oid),''),
      'public[.]save_petrol_pump_payment[[:space:]]*[(][[:space:]]*NULL[[:space:]]*,[[:space:]]*p_petrol_pump_id[[:space:]]*,[[:space:]]*p_payment_date[[:space:]]*,[[:space:]]*0[[:space:]]*,[[:space:]]*normalized_amount[[:space:]]*,[[:space:]]*p_payment_method[[:space:]]*,[[:space:]]*normalized_reference[[:space:]]*,[[:space:]]*normalized_remarks[[:space:]]*[)]','gi')) AS target_generic_call_count,
    (SELECT pg_catalog.count(*) FROM pg_catalog.regexp_matches(coalesce((SELECT procedure_row.prosrc FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=resolved.target_oid),''),
      'public[.]ut_save_petrol_pump_payment_internal[[:space:]]*[(][[:space:]]*NULL[[:space:]]*,[[:space:]]*p_petrol_pump_id[[:space:]]*,[[:space:]]*p_payment_date[[:space:]]*,[[:space:]]*0[[:space:]]*,[[:space:]]*normalized_amount[[:space:]]*,[[:space:]]*p_payment_method[[:space:]]*,[[:space:]]*normalized_reference[[:space:]]*,[[:space:]]*normalized_remarks[[:space:]]*,[[:space:]]*true[[:space:]]*[)]','gi')) AS target_helper_call_count
  FROM resolved
)
SELECT counts.* FROM counts;

-- 5. Catalog dependencies and direct trigger bindings to the helper, if any.
WITH helper AS (
  SELECT pg_catalog.to_regprocedure(
    'public.ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean)'
  ) AS helper_oid
)
SELECT 'catalog_dependency'::text AS reference_kind,
       pg_catalog.pg_describe_object(dependency_row.classid,dependency_row.objid,dependency_row.objsubid) AS referring_object
FROM pg_catalog.pg_depend dependency_row CROSS JOIN helper
WHERE helper.helper_oid IS NOT NULL
  AND dependency_row.refclassid='pg_catalog.pg_proc'::pg_catalog.regclass
  AND dependency_row.refobjid=helper.helper_oid
UNION ALL
SELECT 'trigger_binding'::text,
       namespace_row.nspname||'.'||relation_row.relname||'.'||trigger_row.tgname
FROM pg_catalog.pg_trigger trigger_row
JOIN pg_catalog.pg_class relation_row ON relation_row.oid=trigger_row.tgrelid
JOIN pg_catalog.pg_namespace namespace_row ON namespace_row.oid=relation_row.relnamespace
CROSS JOIN helper
WHERE helper.helper_oid IS NOT NULL AND trigger_row.tgfoid=helper.helper_oid
ORDER BY reference_kind,referring_object;
