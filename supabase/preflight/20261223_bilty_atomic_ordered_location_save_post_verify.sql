-- Read-only post-verifier for 202612230002_bilty_atomic_ordered_location_save.sql.
WITH atomic_function AS (
  SELECT procedure_row.oid, procedure_row.proowner, procedure_row.prosecdef,
    procedure_row.provolatile, procedure_row.proconfig, procedure_row.prosrc, procedure_row.proacl
  FROM pg_catalog.pg_proc AS procedure_row
  WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.save_bilty_with_ordered_locations(jsonb,uuid[],uuid[])')
), v2_function AS (
  SELECT procedure_row.oid, procedure_row.proowner, procedure_row.prosecdef,
    procedure_row.provolatile, procedure_row.proconfig, procedure_row.proacl
  FROM pg_catalog.pg_proc AS procedure_row
  WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.save_bilty_with_items_v2(uuid,uuid,text,date,date,uuid,text,text,text,uuid,uuid,text,date,date,uuid,text,text,text,text,text,numeric,text,text,text,text,text,uuid,uuid,text,text,text,text,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,text,jsonb,text,uuid,text,uuid,date)')
), location_function AS (
  SELECT procedure_row.oid, procedure_row.proowner, procedure_row.prosecdef,
    procedure_row.provolatile, procedure_row.proconfig, procedure_row.prosrc, procedure_row.proacl
  FROM pg_catalog.pg_proc AS procedure_row
  WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[])')
), checks AS (
  SELECT 'atomic Bilty save RPC has the expected invoker security metadata'::text AS check_name,
    EXISTS (SELECT 1 FROM atomic_function WHERE pg_catalog.pg_get_userbyid(proowner)='postgres' AND NOT prosecdef AND provolatile='v'
      AND pg_catalog.array_length(proconfig,1)=1
      AND pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(proconfig[1]),'[[:space:]]','','g'),'"','')='search_path=') AS passed,
    'The wrapper is postgres-owned, VOLATILE, SECURITY INVOKER, and fixed to an empty search_path.'::text AS evidence
  UNION ALL
  SELECT 'atomic Bilty save RPC is authenticated-only',
    pg_catalog.has_function_privilege('authenticated','public.save_bilty_with_ordered_locations(jsonb,uuid[],uuid[])','EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon','public.save_bilty_with_ordered_locations(jsonb,uuid[],uuid[])','EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role','public.save_bilty_with_ordered_locations(jsonb,uuid[],uuid[])','EXECUTE')
      AND NOT EXISTS (SELECT 1 FROM atomic_function, LATERAL pg_catalog.aclexplode(COALESCE(proacl,pg_catalog.acldefault('f',proowner))) AS acl WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE'),
    'Only authenticated has direct EXECUTE; PUBLIC, anon, and service_role do not.'
  UNION ALL
  SELECT 'header and location writers execute in one ordered RPC body',
    EXISTS (SELECT 1 FROM atomic_function WHERE prosrc IS NOT NULL
      AND pg_catalog.strpos(prosrc,'public.save_bilty_with_items_v2(')>0
      AND pg_catalog.strpos(prosrc,'public.save_bilty_location_stops(')>pg_catalog.strpos(prosrc,'public.save_bilty_with_items_v2(')
      AND pg_catalog.strpos(prosrc,'p_from_location_ids[1]')>0
      AND pg_catalog.strpos(prosrc,'p_to_location_ids[1]')>0
      AND prosrc NOT ILIKE '%EXCEPTION WHEN%'),
    'The existing header writer runs before the protected ordered-location writer; errors propagate without a catch block.'
  UNION ALL
  SELECT 'existing V2 writer preserves authenticated and service_role access and denies anon and PUBLIC',
    EXISTS (SELECT 1 FROM v2_function
      WHERE pg_catalog.pg_get_userbyid(proowner)='postgres'
        AND NOT prosecdef AND provolatile='v'
        AND pg_catalog.array_length(proconfig,1)=1
        AND pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(proconfig[1]),'[[:space:]]','','g'),'"','')='search_path='
        AND pg_catalog.has_function_privilege('authenticated',oid,'EXECUTE')
        AND pg_catalog.has_function_privilege('service_role',oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('anon',oid,'EXECUTE')
        AND NOT EXISTS (SELECT 1 FROM pg_catalog.aclexplode(COALESCE(proacl,pg_catalog.acldefault('f',proowner))) AS acl WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE')),
    'The exact V2 writer remains postgres-owned, SECURITY INVOKER, VOLATILE, empty-search_path; authenticated/service_role remain allowed and anon/PUBLIC are denied.'
  UNION ALL
  SELECT 'location writer retains tenant authorization and its protected security contract',
    EXISTS (SELECT 1 FROM location_function
      WHERE prosecdef AND pg_catalog.pg_get_userbyid(proowner)='postgres'
        AND provolatile='v'
        AND pg_catalog.array_length(proconfig,1)=1
        AND pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(proconfig[1]),'[[:space:]]','','g'),'"','')='search_path='
        AND pg_catalog.has_function_privilege('authenticated',oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('anon',oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',oid,'EXECUTE')
        AND prosrc LIKE '%auth.uid()%'
        AND prosrc LIKE '%profile.is_active%'
        AND prosrc LIKE '%ut_other_adda_authorize%'
        AND prosrc LIKE '%v_profile_adda_id IS DISTINCT FROM p_adda_id%'
        AND prosrc LIKE '%v_booking_adda_id IS DISTINCT FROM p_adda_id%'
        AND NOT EXISTS (SELECT 1 FROM pg_catalog.aclexplode(COALESCE(proacl,pg_catalog.acldefault('f',proowner))) AS acl WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE')),
    'The SECURITY DEFINER location writer retains active-user, authorized-Adda, and booking/Adda match checks; only authenticated can execute it.'
  UNION ALL
  SELECT 'ordered locations retain forced tenant RLS and authenticated read-only access',
    EXISTS (SELECT 1 FROM pg_catalog.pg_class AS relation_row WHERE relation_row.oid='public.bilty_location_stops'::regclass AND relrowsecurity AND relforcerowsecurity)
      AND pg_catalog.has_table_privilege('authenticated','public.bilty_location_stops','SELECT')
      AND NOT pg_catalog.has_table_privilege('authenticated','public.bilty_location_stops','INSERT')
      AND NOT pg_catalog.has_table_privilege('authenticated','public.bilty_location_stops','UPDATE')
      AND NOT pg_catalog.has_table_privilege('authenticated','public.bilty_location_stops','DELETE')
      AND NOT pg_catalog.has_table_privilege('anon','public.bilty_location_stops','SELECT')
      AND NOT pg_catalog.has_table_privilege('service_role','public.bilty_location_stops','SELECT')
      AND NOT pg_catalog.has_table_privilege('service_role','public.bilty_location_stops','INSERT')
      AND NOT pg_catalog.has_table_privilege('service_role','public.bilty_location_stops','UPDATE')
      AND NOT pg_catalog.has_table_privilege('service_role','public.bilty_location_stops','DELETE')
      AND EXISTS (
        SELECT 1 FROM pg_catalog.pg_policy AS policy_row
        WHERE policy_row.polrelid='public.bilty_location_stops'::regclass
          AND policy_row.polname='bilty_location_stops_same_adda_read'
          AND policy_row.polcmd='r' AND policy_row.polpermissive
          AND policy_row.polroles=ARRAY[(SELECT role_row.oid FROM pg_catalog.pg_roles AS role_row WHERE role_row.rolname='authenticated')]::oid[]
          AND NOT (0::oid=ANY(policy_row.polroles))
          AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles AS role_row WHERE role_row.rolname='anon' AND role_row.oid=ANY(policy_row.polroles))
          AND pg_catalog.strpos(pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid)),'[[:space:]()]','','g'),'"',''),'booking.id=bilty_location_stops.booking_id')>0
          AND pg_catalog.strpos(pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid)),'[[:space:]()]','','g'),'"',''),'booking.adda_id=bilty_location_stops.adda_id')>0
          AND pg_catalog.strpos(pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid)),'[[:space:]()]','','g'),'"',''),'is_super_admin')>0
          AND pg_catalog.strpos(pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid)),'[[:space:]()]','','g'),'"',''),'current_user_adda_id')>0
      ),
    'Forced RLS scopes SELECT to authenticated same-Adda rows; authenticated has no direct write privileges.'
)
SELECT check_name, passed, evidence
FROM checks
ORDER BY check_name;
