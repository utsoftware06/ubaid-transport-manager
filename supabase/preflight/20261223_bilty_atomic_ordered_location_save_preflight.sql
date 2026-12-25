-- Read-only preflight for 202612230002_bilty_atomic_ordered_location_save.sql.
WITH target_functions AS (
  SELECT procedure_row.oid, procedure_row.prorettype, procedure_row.proowner, procedure_row.prosecdef,
    procedure_row.provolatile, procedure_row.proconfig, procedure_row.proacl, procedure_row.prosrc,
    procedure_row.proname
  FROM pg_catalog.pg_proc AS procedure_row
  WHERE procedure_row.oid IN (
    pg_catalog.to_regprocedure('public.save_bilty_with_items_v2(uuid,uuid,text,date,date,uuid,text,text,text,uuid,uuid,text,date,date,uuid,text,text,text,text,text,numeric,text,text,text,text,text,uuid,uuid,text,text,text,text,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,text,jsonb,text,uuid,text,uuid,date)'),
    pg_catalog.to_regprocedure('public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[])')
  )
), checks AS (
  SELECT 'ordered location persistence dependency is installed'::text AS check_name,
    pg_catalog.to_regclass('public.bilty_location_stops') IS NOT NULL
      AND pg_catalog.to_regprocedure('public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[])') IS NOT NULL AS passed,
    'The ordered stop table and protected location writer from 202612230001 are required.'::text AS evidence
  UNION ALL
  SELECT 'existing Bilty header RPC has the exact 53-argument signature',
    pg_catalog.to_regprocedure('public.save_bilty_with_items_v2(uuid,uuid,text,date,date,uuid,text,text,text,uuid,uuid,text,date,date,uuid,text,text,text,text,text,numeric,text,text,text,text,text,uuid,uuid,text,text,text,text,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,text,jsonb,text,uuid,text,uuid,date)') IS NOT NULL
      AND (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc AS procedure_row
           JOIN pg_catalog.pg_namespace AS namespace_row ON namespace_row.oid=procedure_row.pronamespace
           WHERE namespace_row.nspname='public' AND procedure_row.proname='save_bilty_with_items_v2')=1,
    'The expected UUID-returning V2 overload exists exactly once.'
  UNION ALL
  SELECT 'V2 authenticated and service_role access plus security metadata are preserved',
    EXISTS (
      SELECT 1 FROM target_functions AS procedure_row
      WHERE procedure_row.proname='save_bilty_with_items_v2'
        AND procedure_row.prorettype='uuid'::regtype
        AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
        AND NOT procedure_row.prosecdef AND procedure_row.provolatile='v'
        AND pg_catalog.array_length(procedure_row.proconfig,1)=1
        AND pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(procedure_row.proconfig[1]),'[[:space:]]','','g'), '"','')='search_path='
        AND pg_catalog.has_function_privilege('authenticated',procedure_row.oid,'EXECUTE')
        AND pg_catalog.has_function_privilege('service_role',procedure_row.oid,'EXECUTE')
    ),
    COALESCE((
      SELECT pg_catalog.concat_ws('; ',
        'owner=' || COALESCE(pg_catalog.pg_get_userbyid(procedure_row.proowner),'<null>'),
        'return_type=' || COALESCE(procedure_row.prorettype::regtype::text,'<null>'),
        'security_invoker=' || (NOT procedure_row.prosecdef)::text,
        'volatile=' || (procedure_row.provolatile='v')::text,
        'search_path=' || COALESCE(procedure_row.proconfig::text,'<null>'),
        'authenticated_execute=' || COALESCE(pg_catalog.has_function_privilege('authenticated',procedure_row.oid,'EXECUTE')::text,'<null>'),
        'service_role_execute=' || COALESCE(pg_catalog.has_function_privilege('service_role',procedure_row.oid,'EXECUTE')::text,'<null>')
      )
      FROM target_functions AS procedure_row
      WHERE procedure_row.proname='save_bilty_with_items_v2'
    ),'V2 target function was not resolved.')
  UNION ALL
  SELECT 'V2 PUBLIC EXECUTE is denied before migration',
    NOT EXISTS (
      SELECT 1 FROM target_functions AS procedure_row,
        LATERAL pg_catalog.aclexplode(COALESCE(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) AS acl
      WHERE procedure_row.proname='save_bilty_with_items_v2'
        AND acl.grantee=0 AND acl.privilege_type='EXECUTE'
    ),
    'PUBLIC must not have a direct EXECUTE ACL; an existing anon grant is checked separately because migration 230002 revokes it.'
  UNION ALL
  SELECT 'V2 anon EXECUTE is absent or is a direct grant scheduled for revocation',
    EXISTS (SELECT 1 FROM target_functions AS procedure_row WHERE procedure_row.proname='save_bilty_with_items_v2')
      AND (
        NOT pg_catalog.has_function_privilege('anon',
          pg_catalog.to_regprocedure('public.save_bilty_with_items_v2(uuid,uuid,text,date,date,uuid,text,text,text,uuid,uuid,text,date,date,uuid,text,text,text,text,text,numeric,text,text,text,text,text,uuid,uuid,text,text,text,text,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,text,jsonb,text,uuid,text,uuid,date)')::oid,
          'EXECUTE')
        OR EXISTS (
          SELECT 1 FROM target_functions AS procedure_row,
            LATERAL pg_catalog.aclexplode(COALESCE(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) AS acl
          WHERE procedure_row.proname='save_bilty_with_items_v2'
            AND acl.grantee=(SELECT role_row.oid FROM pg_catalog.pg_roles AS role_row WHERE role_row.rolname='anon')
            AND acl.privilege_type='EXECUTE'
        )
      ),
    CASE WHEN COALESCE(pg_catalog.has_function_privilege('anon',
      pg_catalog.to_regprocedure('public.save_bilty_with_items_v2(uuid,uuid,text,date,date,uuid,text,text,text,uuid,uuid,text,date,date,uuid,text,text,text,text,text,numeric,text,text,text,text,text,uuid,uuid,text,text,text,text,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,text,jsonb,text,uuid,text,uuid,date)')::oid,
      'EXECUTE'),false)
      THEN 'An anon EXECUTE grant is present; migration 230002 will revoke it from this exact V2 signature.'
      ELSE 'Anon EXECUTE is not currently effective; the migration REVOKE remains safe and idempotent.'
    END
  UNION ALL
  SELECT 'location writer retains its tenant/security contract',
    EXISTS (
      SELECT 1 FROM target_functions AS procedure_row
      WHERE procedure_row.proname='save_bilty_location_stops'
        AND procedure_row.prosecdef AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
        AND procedure_row.provolatile='v'
        AND pg_catalog.array_length(procedure_row.proconfig,1)=1
        AND pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(procedure_row.proconfig[1]),'[[:space:]]','','g'), '"','')='search_path='
        AND pg_catalog.has_function_privilege('authenticated',procedure_row.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('anon',procedure_row.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',procedure_row.oid,'EXECUTE')
        AND procedure_row.prosrc LIKE '%auth.uid()%'
        AND procedure_row.prosrc LIKE '%profile.is_active%'
        AND procedure_row.prosrc LIKE '%ut_other_adda_authorize%'
        AND procedure_row.prosrc LIKE '%v_profile_adda_id IS DISTINCT FROM p_adda_id%'
        AND procedure_row.prosrc LIKE '%v_booking_adda_id IS DISTINCT FROM p_adda_id%'
    ) AND NOT EXISTS (
      SELECT 1 FROM target_functions AS procedure_row,
        LATERAL pg_catalog.aclexplode(COALESCE(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) AS acl
      WHERE procedure_row.proname='save_bilty_location_stops'
        AND acl.grantee=0 AND acl.privilege_type='EXECUTE'
    ),
    'The protected location writer must retain active-user, Adda authorization and booking/Adda mismatch checks; authenticated is the only direct caller.'
  UNION ALL
  SELECT 'atomic wrapper is not already present',
    pg_catalog.to_regprocedure('public.save_bilty_with_ordered_locations(jsonb,uuid[],uuid[])') IS NULL,
    'No existing wrapper will be replaced or overwritten.'
)
SELECT check_name, passed, evidence
FROM checks
ORDER BY check_name;
