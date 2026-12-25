-- Read-only post-verifier for 202612230001_bilty_multiple_ordered_locations.sql.
WITH target_function AS (
  SELECT procedure_row.oid,
    procedure_row.proowner,
    procedure_row.prosecdef,
    procedure_row.provolatile,
    procedure_row.proconfig,
    procedure_row.prosrc,
    procedure_row.proacl
  FROM pg_catalog.pg_proc AS procedure_row
  WHERE procedure_row.oid=pg_catalog.to_regprocedure('public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[])')
), checks AS (
  SELECT 'ordered location table and constraints exist'::text AS check_name,
    pg_catalog.to_regclass('public.bilty_location_stops') IS NOT NULL
      AND EXISTS (SELECT 1 FROM pg_catalog.pg_constraint WHERE conrelid='public.bilty_location_stops'::regclass AND conname='bilty_location_stops_pkey' AND contype='p' AND convalidated)
      AND EXISTS (SELECT 1 FROM pg_catalog.pg_constraint WHERE conrelid='public.bilty_location_stops'::regclass AND conname='bilty_location_stops_location_unique' AND contype='u' AND convalidated)
      AND EXISTS (SELECT 1 FROM pg_catalog.pg_constraint WHERE conrelid='public.bilty_location_stops'::regclass AND conname='bilty_location_stops_side_check' AND contype='c' AND convalidated)
      AND EXISTS (SELECT 1 FROM pg_catalog.pg_constraint WHERE conrelid='public.bilty_location_stops'::regclass AND conname='bilty_location_stops_sequence_check' AND contype='c' AND convalidated)
      AND EXISTS (SELECT 1 FROM pg_catalog.pg_constraint WHERE conrelid='public.bilty_location_stops'::regclass AND contype='f' AND confrelid='public.bookings'::regclass AND convalidated)
      AND EXISTS (SELECT 1 FROM pg_catalog.pg_constraint WHERE conrelid='public.bilty_location_stops'::regclass AND contype='f' AND confrelid='public.addas'::regclass AND convalidated)
      AND EXISTS (SELECT 1 FROM pg_catalog.pg_constraint WHERE conrelid='public.bilty_location_stops'::regclass AND contype='f' AND confrelid='public.pakistan_locations'::regclass AND convalidated) AS passed,
    'Composite side/order key, duplicate, side, sequence and source foreign-key constraints are installed.'::text AS evidence
  UNION ALL
  SELECT 'tenant-scoped RLS is enabled and forced',
    EXISTS (SELECT 1 FROM pg_catalog.pg_class WHERE oid='public.bilty_location_stops'::regclass AND relrowsecurity AND relforcerowsecurity)
      AND EXISTS (
        SELECT 1 FROM pg_catalog.pg_policy AS policy_row
        WHERE policy_row.polrelid='public.bilty_location_stops'::regclass
          AND policy_row.polname='bilty_location_stops_same_adda_read'
          AND policy_row.polcmd='r' AND policy_row.polpermissive
          AND pg_catalog.strpos(pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid)),'[[:space:]()]','','g'),'"',''),'booking.id=bilty_location_stops.booking_id')>0
          AND pg_catalog.strpos(pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid)),'[[:space:]()]','','g'),'"',''),'booking.adda_id=bilty_location_stops.adda_id')>0
          AND pg_catalog.strpos(pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid)),'[[:space:]()]','','g'),'"',''),'is_super_admin')>0
          AND pg_catalog.strpos(pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid)),'[[:space:]()]','','g'),'"',''),'current_user_adda_id')>0
      ),
    'Authenticated reads require a matching booking Adda and active Adda context.'
  UNION ALL
  SELECT 'location read policy applies only to authenticated',
    EXISTS (
      SELECT 1 FROM pg_catalog.pg_policy AS policy_row
      WHERE policy_row.polrelid='public.bilty_location_stops'::regclass
        AND policy_row.polname='bilty_location_stops_same_adda_read'
        AND policy_row.polcmd='r' AND policy_row.polpermissive
        AND policy_row.polroles=ARRAY[(SELECT role_row.oid FROM pg_catalog.pg_roles AS role_row WHERE role_row.rolname='authenticated')]::oid[]
        AND NOT (0::oid=ANY(policy_row.polroles))
        AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles AS role_row WHERE role_row.rolname='anon' AND role_row.oid=ANY(policy_row.polroles))
    ),
    'The named permissive SELECT policy is assigned exactly to authenticated, not PUBLIC or anon.'
  UNION ALL
  SELECT 'table write permissions remain protected',
    NOT pg_catalog.has_table_privilege('anon','public.bilty_location_stops','SELECT')
      AND pg_catalog.has_table_privilege('authenticated','public.bilty_location_stops','SELECT')
      AND NOT pg_catalog.has_table_privilege('authenticated','public.bilty_location_stops','INSERT')
      AND NOT pg_catalog.has_table_privilege('authenticated','public.bilty_location_stops','UPDATE')
      AND NOT pg_catalog.has_table_privilege('authenticated','public.bilty_location_stops','DELETE')
      AND NOT pg_catalog.has_table_privilege('anon','public.bilty_location_stops','INSERT')
      AND NOT pg_catalog.has_table_privilege('anon','public.bilty_location_stops','UPDATE')
      AND NOT pg_catalog.has_table_privilege('anon','public.bilty_location_stops','DELETE')
      AND NOT pg_catalog.has_table_privilege('service_role','public.bilty_location_stops','SELECT')
      AND NOT pg_catalog.has_table_privilege('service_role','public.bilty_location_stops','INSERT')
      AND NOT pg_catalog.has_table_privilege('service_role','public.bilty_location_stops','UPDATE')
      AND NOT pg_catalog.has_table_privilege('service_role','public.bilty_location_stops','DELETE'),
    'Authenticated has read-only access; direct writes are not granted.'
  UNION ALL
  SELECT 'protected save RPC has expected signature and security metadata',
    EXISTS (SELECT 1 FROM target_function WHERE pg_catalog.pg_get_userbyid(proowner)='postgres' AND prosecdef AND provolatile='v'
      AND pg_catalog.array_length(proconfig,1)=1
      AND pg_catalog.replace(pg_catalog.regexp_replace(pg_catalog.lower(proconfig[1]),'[[:space:]]','','g'),'"','')='search_path='),
    'Function is postgres-owned, SECURITY DEFINER, VOLATILE, and fixed to an empty search_path.'
  UNION ALL
  SELECT 'RPC grants are authenticated-only',
    pg_catalog.has_function_privilege('authenticated','public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[])','EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon','public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[])','EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role','public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[])','EXECUTE')
      AND NOT EXISTS (SELECT 1 FROM target_function, LATERAL pg_catalog.aclexplode(coalesce(proacl,pg_catalog.acldefault('f',proowner))) AS acl WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE'),
    'PUBLIC/anon/service_role are denied direct execution; authenticated is granted execution.'
  UNION ALL
  SELECT 'save RPC validates tenant, locations, order, and updates legacy route fields',
    EXISTS (SELECT 1 FROM target_function WHERE prosrc LIKE '%auth.uid()%' AND prosrc LIKE '%profile.is_active%' AND prosrc LIKE '%ut_other_adda_authorize%' AND prosrc LIKE '%array_position%' AND prosrc LIKE '%count(DISTINCT location_id)%' AND prosrc LIKE '%is_active=true%' AND prosrc LIKE '%WITH ORDINALITY%' AND prosrc LIKE '%UPDATE public.bookings%' AND prosrc LIKE '%UPDATE public.loadings%'),
    'Function validates an active authorized user/Adda, required distinct active locations, and retains compatibility route projections.'
  UNION ALL
  SELECT 'legacy scalar location records were backfilled',
    NOT EXISTS (
      SELECT 1 FROM public.bookings AS booking
      WHERE booking.adda_id IS NOT NULL AND booking.from_location_id IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM public.bilty_location_stops AS stop WHERE stop.booking_id=booking.id AND stop.adda_id=booking.adda_id AND stop.location_side='from' AND stop.sequence_no=1 AND stop.location_id=booking.from_location_id)
    ) AND NOT EXISTS (
      SELECT 1 FROM public.bookings AS booking
      WHERE booking.adda_id IS NOT NULL AND booking.to_location_id IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM public.bilty_location_stops AS stop WHERE stop.booking_id=booking.id AND stop.adda_id=booking.adda_id AND stop.location_side='to' AND stop.sequence_no=1 AND stop.location_id=booking.to_location_id)
    ),
    'Each legacy non-null first location is represented as ordered position 1.'
)
SELECT check_name, passed, evidence
FROM checks
ORDER BY check_name;
