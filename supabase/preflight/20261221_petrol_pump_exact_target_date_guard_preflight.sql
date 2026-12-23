-- READ ONLY: classify 202612210001_petrol_pump_exact_target_date_guard.sql.
-- CLEAN_PRE_MIGRATION may be migrated once. INSTALLED_FINAL_STATE must not be
-- migrated again. Any other shape/security combination is unsafe and blocks work.
WITH resolved AS (
  SELECT
    pg_catalog.to_regprocedure('public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)') AS generic_oid,
    pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)') AS target_oid,
    pg_catalog.to_regprocedure('public.ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean)') AS helper_oid,
    (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row
     WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace
       AND procedure_row.proname='save_petrol_pump_payment') AS generic_overloads,
    (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row
     WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace
       AND procedure_row.proname='create_petrol_pump_diesel_installment_payment') AS target_overloads,
    (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row
     WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace
       AND procedure_row.proname='ut_save_petrol_pump_payment_internal') AS helper_overloads
), source_text AS (
  SELECT resolved.*,
    (SELECT procedure_row.prosrc FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=resolved.generic_oid) AS generic_source,
    (SELECT procedure_row.prosrc FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=resolved.helper_oid) AS helper_source,
    (SELECT procedure_row.prosrc FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=resolved.target_oid) AS target_source
  FROM resolved
), constants AS (
  SELECT
    'if exists(select 1 from public.manual_voucher_diesel_initial_payments link join public.petrol_pump_payments targeted_payment on targeted_payment.id=link.payment_id where targeted_payment.petrol_pump_id=p_petrol_pump_id and p_payment_date<targeted_payment.payment_date) then raise exception using errcode=''23514'',message=''PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT''; end if;'::text AS guard_anchor,
    'if p_allow_locked_manual_backdate is not true and exists(select 1 from public.manual_voucher_diesel_initial_payments link join public.petrol_pump_payments targeted_payment on targeted_payment.id=link.payment_id where targeted_payment.petrol_pump_id=p_petrol_pump_id and p_payment_date<targeted_payment.payment_date) then raise exception using errcode=''23514'',message=''PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT''; end if;'::text AS guard_replacement
), measured AS (
  SELECT source_text.*,
    (SELECT pg_catalog.count(*) FROM pg_catalog.regexp_matches(coalesce(source_text.target_source,''),'public[.]save_petrol_pump_payment[[:space:]]*[(][[:space:]]*NULL[[:space:]]*,[[:space:]]*p_petrol_pump_id[[:space:]]*,[[:space:]]*p_payment_date[[:space:]]*,[[:space:]]*0[[:space:]]*,[[:space:]]*normalized_amount[[:space:]]*,[[:space:]]*p_payment_method[[:space:]]*,[[:space:]]*normalized_reference[[:space:]]*,[[:space:]]*normalized_remarks[[:space:]]*[)]','gi')) AS target_generic_calls,
    (SELECT pg_catalog.count(*) FROM pg_catalog.regexp_matches(coalesce(source_text.target_source,''),'public[.]ut_save_petrol_pump_payment_internal[[:space:]]*[(][[:space:]]*NULL[[:space:]]*,[[:space:]]*p_petrol_pump_id[[:space:]]*,[[:space:]]*p_payment_date[[:space:]]*,[[:space:]]*0[[:space:]]*,[[:space:]]*normalized_amount[[:space:]]*,[[:space:]]*p_payment_method[[:space:]]*,[[:space:]]*normalized_reference[[:space:]]*,[[:space:]]*normalized_remarks[[:space:]]*,[[:space:]]*true[[:space:]]*[)]','gi')) AS target_helper_calls,
    (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row
     WHERE procedure_row.prosrc ILIKE '%ut_save_petrol_pump_payment_internal%') AS helper_reference_count,
    (SELECT count(*) FROM pg_catalog.pg_proc procedure_row
     WHERE procedure_row.prosrc ILIKE '%ut_save_petrol_pump_payment_internal%'
       AND procedure_row.oid<>source_text.target_oid) AS non_target_helper_callers,
    (SELECT pg_catalog.count(*) FROM (
       SELECT pg_catalog.pg_get_viewdef(relation_row.oid,true) AS definition_text
       FROM pg_catalog.pg_class relation_row WHERE relation_row.relkind IN ('v','m')
       UNION ALL
       SELECT pg_catalog.pg_get_ruledef(rewrite_row.oid,true) FROM pg_catalog.pg_rewrite rewrite_row
       UNION ALL
       SELECT coalesce(pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid,true),'')||' '||
              coalesce(pg_catalog.pg_get_expr(policy_row.polwithcheck,policy_row.polrelid,true),'')
       FROM pg_catalog.pg_policy policy_row
       UNION ALL
       SELECT namespace_row.nspname||'.'||relation_row.relname||'.'||trigger_row.tgname
       FROM pg_catalog.pg_trigger trigger_row
       JOIN pg_catalog.pg_class relation_row ON relation_row.oid=trigger_row.tgrelid
       JOIN pg_catalog.pg_namespace namespace_row ON namespace_row.oid=relation_row.relnamespace
       WHERE trigger_row.tgfoid=source_text.helper_oid
     ) reference_row
     WHERE reference_row.definition_text ILIKE '%ut_save_petrol_pump_payment_internal%') AS non_function_helper_references,
    EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=source_text.generic_oid
      AND procedure_row.proowner=(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
      AND procedure_row.prosecdef AND procedure_row.provolatile='v'
      AND regexp_replace(coalesce(procedure_row.proconfig::text,''),'[{}," ]','','g') IN ('search_path=pg_catalog','search_path=publicpg_temp')) AS generic_security_known,
    EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=source_text.generic_oid
      AND procedure_row.proowner=(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
      AND procedure_row.prosecdef AND procedure_row.provolatile='v'
      AND regexp_replace(coalesce(procedure_row.proconfig::text,''),'[{}," ]','','g')='search_path=pg_catalog') AS generic_security_final,
    EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=source_text.target_oid
      AND procedure_row.proowner=(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
      AND procedure_row.prosecdef AND procedure_row.provolatile='v'
      AND 'search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]))) AS target_security_ok,
    EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=source_text.generic_oid
      AND pg_catalog.strpos(procedure_row.prosrc,'PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT')>0
      AND pg_catalog.strpos(procedure_row.prosrc,'MANUAL_DIESEL_SELECTED_PAYMENT_EDIT_LOCKED')>0
      AND pg_catalog.strpos(procedure_row.prosrc,constants.guard_anchor)>0) AS generic_guards_ok,
    EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=source_text.target_oid
      AND pg_catalog.strpos(procedure_row.prosrc,'rebuilt_prior_allocations IS DISTINCT FROM prior_allocations')>0
      AND pg_catalog.strpos(procedure_row.prosrc,'PETROL_DIESEL_INSTALLMENT_WOULD_REASSIGN_HISTORICAL_FIFO')>0) AS target_allocation_guard_ok,
    coalesce(pg_catalog.has_function_privilege('authenticated',source_text.generic_oid,'EXECUTE'),false)
      AND coalesce(pg_catalog.has_function_privilege('service_role',source_text.generic_oid,'EXECUTE'),false) AS generic_trusted_roles_ok,
    NOT coalesce(pg_catalog.has_function_privilege('anon',source_text.generic_oid,'EXECUTE'),false)
      AND NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row,
        LATERAL pg_catalog.aclexplode(coalesce(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) acl_row
        WHERE procedure_row.oid=source_text.generic_oid AND acl_row.privilege_type='EXECUTE'
          AND acl_row.grantee IN (0,(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='anon'))) AS generic_public_anon_denied,
    NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row,
      LATERAL pg_catalog.aclexplode(coalesce(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) acl_row
      WHERE procedure_row.oid=source_text.generic_oid AND acl_row.privilege_type='EXECUTE'
        AND acl_row.grantee<>0
        AND acl_row.grantee NOT IN (
          procedure_row.proowner,
          (SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='authenticated'),
          (SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='service_role'),
          (SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='anon')
        )) AS generic_acl_no_unknown_grantees,
    coalesce(pg_catalog.has_function_privilege('authenticated',source_text.target_oid,'EXECUTE'),false)
      AND NOT coalesce(pg_catalog.has_function_privilege('anon',source_text.target_oid,'EXECUTE'),false)
      AND NOT coalesce(pg_catalog.has_function_privilege('service_role',source_text.target_oid,'EXECUTE'),false) AS target_acl_ok,
    NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row,
      LATERAL pg_catalog.aclexplode(coalesce(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) acl_row
      WHERE procedure_row.oid=source_text.target_oid AND acl_row.privilege_type='EXECUTE'
        AND (acl_row.grantee=0 OR (
          acl_row.grantee<>procedure_row.proowner
          AND acl_row.grantee IS DISTINCT FROM
            (SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='authenticated')
        ))) AS target_acl_no_unexpected_grantees,
    source_text.helper_oid IS NOT NULL
      AND EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=source_text.helper_oid
        AND procedure_row.proowner=(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
        AND procedure_row.prosecdef AND procedure_row.provolatile='v'
        AND regexp_replace(coalesce(procedure_row.proconfig::text,''),'[{}," ]','','g')='search_path=pg_catalog')
      AND NOT coalesce(pg_catalog.has_function_privilege('anon',source_text.helper_oid,'EXECUTE'),false)
      AND NOT coalesce(pg_catalog.has_function_privilege('authenticated',source_text.helper_oid,'EXECUTE'),false)
      AND NOT coalesce(pg_catalog.has_function_privilege('service_role',source_text.helper_oid,'EXECUTE'),false)
      AND NOT EXISTS(SELECT 1 FROM pg_catalog.pg_proc procedure_row,
        LATERAL pg_catalog.aclexplode(coalesce(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) acl_row
        WHERE procedure_row.oid=source_text.helper_oid AND acl_row.privilege_type='EXECUTE'
          AND (acl_row.grantee=0 OR acl_row.grantee<>procedure_row.proowner)) AS helper_security_private,
    source_text.helper_oid IS NOT NULL
      AND source_text.helper_source IS NOT DISTINCT FROM pg_catalog.replace(source_text.generic_source,constants.guard_anchor,constants.guard_replacement)
      AND pg_catalog.strpos(coalesce(source_text.helper_source,''),'if p_allow_locked_manual_backdate is not true and exists(')>0
      AND pg_catalog.strpos(coalesce(source_text.helper_source,''),'MANUAL_DIESEL_SELECTED_PAYMENT_EDIT_LOCKED')>0
      AND pg_catalog.strpos(coalesce(source_text.helper_source,''),'public.rebuild_petrol_pump_accounting')>0 AS helper_body_matches,
    source_text.generic_overloads=1 AND source_text.target_overloads=1
      AND source_text.helper_overloads=0 AND source_text.helper_oid IS NULL
      AND (SELECT pg_catalog.count(*) FROM pg_catalog.regexp_matches(coalesce(source_text.target_source,''),'public[.]save_petrol_pump_payment[[:space:]]*[(][[:space:]]*NULL[[:space:]]*,[[:space:]]*p_petrol_pump_id[[:space:]]*,[[:space:]]*p_payment_date[[:space:]]*,[[:space:]]*0[[:space:]]*,[[:space:]]*normalized_amount[[:space:]]*,[[:space:]]*p_payment_method[[:space:]]*,[[:space:]]*normalized_reference[[:space:]]*,[[:space:]]*normalized_remarks[[:space:]]*[)]','gi'))=1
      AND (SELECT pg_catalog.count(*) FROM pg_catalog.regexp_matches(coalesce(source_text.target_source,''),'public[.]ut_save_petrol_pump_payment_internal[[:space:]]*[(]','gi'))=0
      AND (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.prosrc ILIKE '%ut_save_petrol_pump_payment_internal%')=0
      AND (SELECT pg_catalog.count(*) FROM pg_catalog.pg_class relation_row
           WHERE relation_row.relkind IN ('v','m') AND pg_catalog.pg_get_viewdef(relation_row.oid,true) ILIKE '%ut_save_petrol_pump_payment_internal%')=0
      AND (SELECT pg_catalog.count(*) FROM pg_catalog.pg_rewrite rewrite_row
           WHERE pg_catalog.pg_get_ruledef(rewrite_row.oid,true) ILIKE '%ut_save_petrol_pump_payment_internal%')=0
      AND (SELECT pg_catalog.count(*) FROM pg_catalog.pg_policy policy_row
           WHERE (coalesce(pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid,true),'')||' '||
             coalesce(pg_catalog.pg_get_expr(policy_row.polwithcheck,policy_row.polrelid,true),'')) ILIKE '%ut_save_petrol_pump_payment_internal%')=0 AS clean_architecture,
    source_text.generic_overloads=1 AND source_text.target_overloads=1
      AND source_text.helper_overloads=1 AND source_text.helper_oid IS NOT NULL
      AND (SELECT pg_catalog.count(*) FROM pg_catalog.regexp_matches(coalesce(source_text.target_source,''),'public[.]save_petrol_pump_payment[[:space:]]*[(]','gi'))=0
      AND source_text.target_helper_calls=1
      AND source_text.helper_reference_count=1
      AND source_text.non_target_helper_callers=0
      AND source_text.non_function_helper_references=0 AS final_architecture
  FROM source_text CROSS JOIN constants
), classified AS (
  SELECT measured.*,
    CASE
      WHEN measured.clean_architecture
       AND measured.generic_security_known AND measured.target_security_ok
       AND measured.generic_guards_ok AND measured.target_allocation_guard_ok
       AND measured.generic_trusted_roles_ok AND measured.generic_acl_no_unknown_grantees
       AND measured.generic_public_anon_denied
       AND measured.target_acl_ok AND measured.target_acl_no_unexpected_grantees
        THEN 'CLEAN_PRE_MIGRATION'
      WHEN measured.final_architecture
       AND measured.generic_security_final AND measured.target_security_ok
       AND measured.generic_guards_ok AND measured.target_allocation_guard_ok
       AND measured.generic_trusted_roles_ok AND measured.generic_acl_no_unknown_grantees
       AND measured.generic_public_anon_denied AND measured.target_acl_ok
       AND measured.target_acl_no_unexpected_grantees
       AND measured.helper_security_private AND measured.helper_body_matches
        THEN 'INSTALLED_FINAL_STATE'
      ELSE 'UNSAFE_OR_INCOMPLETE_PARTIAL_STATE'
    END::text AS migration_state
  FROM measured
), checks AS (
  SELECT 'migration state classification'::text AS check_name,
         migration_state<>'UNSAFE_OR_INCOMPLETE_PARTIAL_STATE' AS passed,
         'CLEAN_PRE_MIGRATION or INSTALLED_FINAL_STATE only'::text AS expected,
         CASE WHEN migration_state='CLEAN_PRE_MIGRATION'
           THEN 'CLEAN_PRE_MIGRATION; may apply the migration once'
           WHEN migration_state='INSTALLED_FINAL_STATE'
           THEN 'INSTALLED_FINAL_STATE; do not rerun migration, use post-verifier'
           ELSE 'UNSAFE_OR_INCOMPLETE_PARTIAL_STATE; stop and inspect diagnostic' END AS actual
  FROM classified
  UNION ALL SELECT 'exact signatures and overload counts',
         generic_oid IS NOT NULL AND target_oid IS NOT NULL
           AND generic_overloads=1 AND target_overloads=1
           AND helper_overloads IN (0,1),
         'one exact generic writer, one exact target RPC, helper count consistent with clean/final state',
         generic_overloads::text||' writer / '||target_overloads::text||' target / '||helper_overloads::text||' helper'
  FROM classified
  UNION ALL SELECT 'generic chronology and locked-payment guards',
         generic_guards_ok,'both generic writer guards remain present',
         'chronology='||pg_catalog.strpos(coalesce(generic_source,''),'PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT')::text||
         '; locked_edit='||pg_catalog.strpos(coalesce(generic_source,''),'MANUAL_DIESEL_SELECTED_PAYMENT_EDIT_LOCKED')::text
  FROM classified
  UNION ALL SELECT 'exact-target allocation snapshot protection',
         target_allocation_guard_ok,'prior allocations compared after rebuild and mismatch rejected',
         CASE WHEN target_allocation_guard_ok THEN 'present' ELSE 'missing' END
  FROM classified
  UNION ALL SELECT 'target route matches a complete architecture',
         (clean_architecture OR final_architecture),
         'clean: one generic call; final: one private-helper call with TRUE; no mixed route',
         'generic_calls='||target_generic_calls::text||'; helper_calls='||target_helper_calls::text
  FROM classified
  UNION ALL SELECT 'generic owner/security/path is a documented state',
         generic_security_known,
         'postgres, SECURITY DEFINER, VOLATILE; search_path is pg_catalog or public, pg_temp before/after pinning',
         coalesce((SELECT owner_row.rolname||';secdef='||procedure_row.prosecdef::text||';vol='||procedure_row.provolatile::text||';config='||procedure_row.proconfig::text
           FROM pg_catalog.pg_proc procedure_row JOIN pg_catalog.pg_roles owner_row ON owner_row.oid=procedure_row.proowner
           WHERE procedure_row.oid=generic_oid),'missing')
  FROM classified
  UNION ALL SELECT 'generic permissions match the classified state',
         generic_trusted_roles_ok AND generic_acl_no_unknown_grantees
           AND (migration_state='CLEAN_PRE_MIGRATION' OR (migration_state='INSTALLED_FINAL_STATE' AND generic_public_anon_denied)),
         'authenticated/service_role retained; no unknown grantees; PUBLIC/anon denied in final state',
         'auth='||coalesce(pg_catalog.has_function_privilege('authenticated',generic_oid,'EXECUTE')::text,'missing')||
         ';service_role='||coalesce(pg_catalog.has_function_privilege('service_role',generic_oid,'EXECUTE')::text,'missing')||
         ';anon='||coalesce(pg_catalog.has_function_privilege('anon',generic_oid,'EXECUTE')::text,'missing')||
         ';state='||migration_state
  FROM classified
  UNION ALL SELECT 'target security and permissions remain',
         target_security_ok AND target_acl_ok AND target_acl_no_unexpected_grantees,
         'postgres SECURITY DEFINER VOLATILE, empty path; direct EXECUTE only for owner and authenticated',
         'auth='||coalesce(pg_catalog.has_function_privilege('authenticated',target_oid,'EXECUTE')::text,'missing')||
         ';anon='||coalesce(pg_catalog.has_function_privilege('anon',target_oid,'EXECUTE')::text,'missing')||
         ';service_role='||coalesce(pg_catalog.has_function_privilege('service_role',target_oid,'EXECUTE')::text,'missing')
  FROM classified
  UNION ALL SELECT 'target has no unexpected direct EXECUTE grantee',
         target_acl_no_unexpected_grantees,
         'only owner and authenticated may hold direct EXECUTE; PUBLIC, anon, service_role and other roles denied',
         coalesce((SELECT pg_catalog.string_agg(
           CASE WHEN acl_row.grantee=0 THEN 'PUBLIC' ELSE coalesce(role_row.rolname::text,'<unknown>') END,
           ', ' ORDER BY CASE WHEN acl_row.grantee=0 THEN 'PUBLIC' ELSE coalesce(role_row.rolname::text,'<unknown>') END)
           FROM pg_catalog.pg_proc procedure_row,
             LATERAL pg_catalog.aclexplode(coalesce(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) acl_row
           LEFT JOIN pg_catalog.pg_roles role_row ON role_row.oid=acl_row.grantee
           WHERE procedure_row.oid=target_oid AND acl_row.privilege_type='EXECUTE'),'<none>')
  FROM classified
  UNION ALL SELECT 'helper security and exact body match',
         (migration_state='CLEAN_PRE_MIGRATION' AND helper_oid IS NULL)
           OR (migration_state='INSTALLED_FINAL_STATE' AND helper_security_private AND helper_body_matches),
         'absent only in clean state; final helper must be exact source-derived body with postgres-only EXECUTE',
         CASE WHEN helper_oid IS NULL THEN 'absent'
           ELSE coalesce((SELECT owner_row.rolname||';secdef='||procedure_row.prosecdef::text||';vol='||procedure_row.provolatile::text||';config='||procedure_row.proconfig::text
             FROM pg_catalog.pg_proc procedure_row JOIN pg_catalog.pg_roles owner_row ON owner_row.oid=procedure_row.proowner
             WHERE procedure_row.oid=helper_oid),'unresolved') END
  FROM classified
  UNION ALL SELECT 'helper has no unexpected all-schema caller',
         (migration_state='CLEAN_PRE_MIGRATION' AND helper_reference_count=0)
           OR (migration_state='INSTALLED_FINAL_STATE' AND helper_reference_count=1 AND non_target_helper_callers=0 AND non_function_helper_references=0),
         'zero references before migration or one exact-target function caller and no SQL-object/trigger references after migration',
         'function_references='||helper_reference_count::text||';non_target_functions='||non_target_helper_callers::text||
         ';non_function_references='||non_function_helper_references::text
  FROM classified
)
SELECT check_name,
       CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status,
       expected,
       actual
FROM checks
ORDER BY check_name;
