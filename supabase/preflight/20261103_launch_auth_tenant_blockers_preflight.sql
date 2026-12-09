-- READ-ONLY launch follow-up for authenticated grants on public.addas/profiles.
-- Does not return profile/customer rows or function source text.
-- Rerun 20261022_final_supabase_security_audit.sql unchanged for current
-- severity totals and exact REVIEW findings; this query does not reclassify them.
WITH target_names(table_name) AS (
  VALUES ('addas'::text), ('profiles'::text)
), role_ids AS (
  SELECT
    (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = 'anon') AS anon_oid,
    (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = 'authenticated') AS authenticated_oid,
    (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = 'service_role') AS service_role_oid
), target_relations AS (
  SELECT
    target.table_name,
    relation_row.oid,
    relation_row.relowner,
    pg_catalog.pg_get_userbyid(relation_row.relowner) AS owner_name,
    relation_row.relrowsecurity AS rls_enabled,
    relation_row.relforcerowsecurity AS force_rls,
    relation_row.relacl
  FROM target_names AS target
  LEFT JOIN pg_catalog.pg_class AS relation_row
    ON relation_row.relnamespace = pg_catalog.to_regnamespace('public')
   AND relation_row.relname = target.table_name
   AND relation_row.relkind IN ('r', 'p')
), table_acl_rows AS (
  SELECT
    target.table_name,
    acl_row.grantee,
    grantee_row.rolname AS grantee_name,
    pg_catalog.pg_get_userbyid(acl_row.grantor) AS grantor_name,
    acl_row.privilege_type,
    acl_row.is_grantable
  FROM target_relations AS target
  CROSS JOIN role_ids
  CROSS JOIN LATERAL pg_catalog.aclexplode(
    COALESCE(target.relacl, pg_catalog.acldefault('r', target.relowner))
  ) AS acl_row
  LEFT JOIN pg_catalog.pg_roles AS grantee_row
    ON grantee_row.oid = acl_row.grantee
  WHERE target.oid IS NOT NULL
    AND (
      acl_row.grantee = 0
      OR acl_row.grantee = role_ids.anon_oid
      OR acl_row.grantee = role_ids.authenticated_oid
      OR acl_row.grantee = role_ids.service_role_oid
    )
), table_acl_summary AS (
  SELECT
    table_acl.table_name,
    COALESCE(
      pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'grantee', COALESCE(table_acl.grantee_name, 'PUBLIC'),
          'grantor', table_acl.grantor_name,
          'privilege', table_acl.privilege_type,
          'grantable', table_acl.is_grantable
        ) ORDER BY COALESCE(table_acl.grantee_name, 'PUBLIC'), table_acl.privilege_type
      ),
      '[]'::jsonb
    ) AS direct_table_acl
  FROM table_acl_rows AS table_acl
  GROUP BY table_acl.table_name
), column_acl_rows AS (
  SELECT
    target.table_name,
    attribute_row.attname AS column_name,
    acl_row.grantee,
    grantee_row.rolname AS grantee_name,
    pg_catalog.pg_get_userbyid(acl_row.grantor) AS grantor_name,
    acl_row.privilege_type,
    acl_row.is_grantable
  FROM target_relations AS target
  JOIN pg_catalog.pg_attribute AS attribute_row
    ON attribute_row.attrelid = target.oid
   AND attribute_row.attnum > 0
   AND NOT attribute_row.attisdropped
  CROSS JOIN role_ids
  CROSS JOIN LATERAL pg_catalog.aclexplode(attribute_row.attacl) AS acl_row
  LEFT JOIN pg_catalog.pg_roles AS grantee_row
    ON grantee_row.oid = acl_row.grantee
  WHERE attribute_row.attacl IS NOT NULL
    AND (
      acl_row.grantee = 0
      OR acl_row.grantee = role_ids.anon_oid
      OR acl_row.grantee = role_ids.authenticated_oid
      OR acl_row.grantee = role_ids.service_role_oid
    )
), column_acl_summary AS (
  SELECT
    column_acl.table_name,
    COALESCE(
      pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'column', column_acl.column_name,
          'grantee', COALESCE(column_acl.grantee_name, 'PUBLIC'),
          'grantor', column_acl.grantor_name,
          'privilege', column_acl.privilege_type,
          'grantable', column_acl.is_grantable
        ) ORDER BY column_acl.column_name, COALESCE(column_acl.grantee_name, 'PUBLIC'), column_acl.privilege_type
      ),
      '[]'::jsonb
    ) AS direct_column_acl
  FROM column_acl_rows AS column_acl
  GROUP BY column_acl.table_name
), effective_column_access AS (
  SELECT
    target.table_name,
    COALESCE(
      pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'column', attribute_row.attname,
          'authenticated', pg_catalog.jsonb_build_object(
            'select', CASE WHEN role_ids.authenticated_oid IS NOT NULL THEN pg_catalog.has_column_privilege(role_ids.authenticated_oid, target.oid, attribute_row.attname, 'SELECT') ELSE false END,
            'insert', CASE WHEN role_ids.authenticated_oid IS NOT NULL THEN pg_catalog.has_column_privilege(role_ids.authenticated_oid, target.oid, attribute_row.attname, 'INSERT') ELSE false END,
            'update', CASE WHEN role_ids.authenticated_oid IS NOT NULL THEN pg_catalog.has_column_privilege(role_ids.authenticated_oid, target.oid, attribute_row.attname, 'UPDATE') ELSE false END,
            'references', CASE WHEN role_ids.authenticated_oid IS NOT NULL THEN pg_catalog.has_column_privilege(role_ids.authenticated_oid, target.oid, attribute_row.attname, 'REFERENCES') ELSE false END
          ),
          'anon', pg_catalog.jsonb_build_object(
            'select', CASE WHEN role_ids.anon_oid IS NOT NULL THEN pg_catalog.has_column_privilege(role_ids.anon_oid, target.oid, attribute_row.attname, 'SELECT') ELSE false END,
            'insert', CASE WHEN role_ids.anon_oid IS NOT NULL THEN pg_catalog.has_column_privilege(role_ids.anon_oid, target.oid, attribute_row.attname, 'INSERT') ELSE false END,
            'update', CASE WHEN role_ids.anon_oid IS NOT NULL THEN pg_catalog.has_column_privilege(role_ids.anon_oid, target.oid, attribute_row.attname, 'UPDATE') ELSE false END,
            'references', CASE WHEN role_ids.anon_oid IS NOT NULL THEN pg_catalog.has_column_privilege(role_ids.anon_oid, target.oid, attribute_row.attname, 'REFERENCES') ELSE false END
          )
        ) ORDER BY attribute_row.attnum
      ),
      '[]'::jsonb
    ) AS effective_column_privileges
  FROM target_relations AS target
  JOIN pg_catalog.pg_attribute AS attribute_row
    ON attribute_row.attrelid = target.oid
   AND attribute_row.attnum > 0
   AND NOT attribute_row.attisdropped
  CROSS JOIN role_ids
  WHERE target.oid IS NOT NULL
  GROUP BY target.table_name
), policy_summary AS (
  SELECT
    target.table_name,
    COALESCE(
      pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'policy', policy_row.policyname,
          'permissive', policy_row.permissive,
          'roles', policy_row.roles,
          'command', policy_row.cmd,
          'using', policy_row.qual,
          'with_check', policy_row.with_check
        ) ORDER BY policy_row.policyname
      ) FILTER (WHERE policy_row.policyname IS NOT NULL),
      '[]'::jsonb
    ) AS policies,
    pg_catalog.count(policy_row.policyname)::bigint AS policy_count
  FROM target_names AS target
  LEFT JOIN pg_catalog.pg_policies AS policy_row
    ON policy_row.schemaname = 'public'
   AND policy_row.tablename = target.table_name
  GROUP BY target.table_name
), table_access AS (
  SELECT
    target.table_name,
    target.oid IS NOT NULL AS relation_exists,
    target.owner_name,
    target.rls_enabled,
    target.force_rls,
    COALESCE(table_acl.direct_table_acl, '[]'::jsonb) AS direct_table_acl,
    COALESCE(column_acl.direct_column_acl, '[]'::jsonb) AS direct_column_acl,
    COALESCE(column_access.effective_column_privileges, '[]'::jsonb) AS effective_column_privileges,
    COALESCE(policy.policy_count, 0) AS policy_count,
    COALESCE(policy.policies, '[]'::jsonb) AS policies,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.authenticated_oid, target.oid, 'SELECT') FROM role_ids WHERE role_ids.authenticated_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS auth_select,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.authenticated_oid, target.oid, 'INSERT') FROM role_ids WHERE role_ids.authenticated_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS auth_insert,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.authenticated_oid, target.oid, 'UPDATE') FROM role_ids WHERE role_ids.authenticated_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS auth_update,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.authenticated_oid, target.oid, 'DELETE') FROM role_ids WHERE role_ids.authenticated_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS auth_delete,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.authenticated_oid, target.oid, 'TRUNCATE') FROM role_ids WHERE role_ids.authenticated_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS auth_truncate,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.authenticated_oid, target.oid, 'REFERENCES') FROM role_ids WHERE role_ids.authenticated_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS auth_references,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.authenticated_oid, target.oid, 'TRIGGER') FROM role_ids WHERE role_ids.authenticated_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS auth_trigger,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.anon_oid, target.oid, 'SELECT') FROM role_ids WHERE role_ids.anon_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS anon_select,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.anon_oid, target.oid, 'INSERT') FROM role_ids WHERE role_ids.anon_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS anon_insert,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.anon_oid, target.oid, 'UPDATE') FROM role_ids WHERE role_ids.anon_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS anon_update,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.anon_oid, target.oid, 'DELETE') FROM role_ids WHERE role_ids.anon_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS anon_delete,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.service_role_oid, target.oid, 'SELECT') FROM role_ids WHERE role_ids.service_role_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS service_select,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.service_role_oid, target.oid, 'INSERT') FROM role_ids WHERE role_ids.service_role_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS service_insert,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.service_role_oid, target.oid, 'UPDATE') FROM role_ids WHERE role_ids.service_role_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS service_update,
    COALESCE((SELECT pg_catalog.has_table_privilege(role_ids.service_role_oid, target.oid, 'DELETE') FROM role_ids WHERE role_ids.service_role_oid IS NOT NULL AND target.oid IS NOT NULL), false) AS service_delete
  FROM target_relations AS target
  LEFT JOIN table_acl_summary AS table_acl ON table_acl.table_name = target.table_name
  LEFT JOIN column_acl_summary AS column_acl ON column_acl.table_name = target.table_name
  LEFT JOIN effective_column_access AS column_access ON column_access.table_name = target.table_name
  LEFT JOIN policy_summary AS policy ON policy.table_name = target.table_name
), profile_role_counts AS (
  SELECT
    COALESCE(profile_row.role, '<NULL>') AS role_name,
    profile_row.is_active,
    pg_catalog.count(*)::bigint AS profile_count
  FROM public.profiles AS profile_row
  GROUP BY profile_row.role, profile_row.is_active
), profile_counts AS (
  SELECT
    pg_catalog.count(*)::bigint AS profile_count,
    pg_catalog.count(*) FILTER (WHERE profile_row.is_active IS TRUE)::bigint AS active_profiles,
    pg_catalog.count(*) FILTER (WHERE profile_row.is_active IS FALSE)::bigint AS inactive_profiles,
    pg_catalog.count(*) FILTER (WHERE profile_row.is_active IS NULL)::bigint AS null_active_profiles,
    pg_catalog.count(*) FILTER (WHERE profile_row.adda_id IS NULL)::bigint AS null_adda_profiles,
    pg_catalog.count(*) FILTER (
      WHERE profile_row.adda_id IS NOT NULL AND adda_row.id IS NULL
    )::bigint AS orphan_adda_profiles,
    COALESCE((
      SELECT pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'role', role_count.role_name,
          'is_active', role_count.is_active,
          'count', role_count.profile_count
        ) ORDER BY role_count.role_name, role_count.is_active
      )
      FROM profile_role_counts AS role_count
    ), '[]'::jsonb) AS profile_role_counts
  FROM public.profiles AS profile_row
  LEFT JOIN public.addas AS adda_row
    ON adda_row.id = profile_row.adda_id
), helper_names(helper_name) AS (
  VALUES ('current_user_adda_id'::text), ('current_user_role'::text), ('is_super_admin'::text)
), auth_helpers AS (
  SELECT
    helper.helper_name,
    procedure_row.oid,
    pg_catalog.pg_get_function_identity_arguments(procedure_row.oid) AS identity_arguments,
    pg_catalog.pg_get_userbyid(procedure_row.proowner) AS owner_name,
    procedure_row.prosecdef AS security_definer,
    procedure_row.proconfig,
    pg_catalog.has_function_privilege('authenticated', procedure_row.oid, 'EXECUTE') AS auth_execute,
    pg_catalog.has_function_privilege('anon', procedure_row.oid, 'EXECUTE') AS anon_execute,
    COALESCE((
      SELECT pg_catalog.bool_or(acl_row.grantee = 0 AND acl_row.privilege_type = 'EXECUTE')
      FROM pg_catalog.aclexplode(
        COALESCE(procedure_row.proacl, pg_catalog.acldefault('f', procedure_row.proowner))
      ) AS acl_row
    ), false) AS public_execute,
    pg_catalog.jsonb_build_object(
      'source_mentions_auth_uid', pg_catalog.strpos(pg_catalog.lower(procedure_row.prosrc), 'auth.uid') > 0,
      'source_mentions_profiles', pg_catalog.strpos(pg_catalog.lower(procedure_row.prosrc), 'profiles') > 0,
      'source_mentions_active_flag', pg_catalog.strpos(pg_catalog.lower(procedure_row.prosrc), 'is_active') > 0,
      'source_mentions_adda_id', pg_catalog.strpos(pg_catalog.lower(procedure_row.prosrc), 'adda_id') > 0,
      'source_mentions_super_admin', pg_catalog.strpos(pg_catalog.lower(procedure_row.prosrc), 'super_admin') > 0,
      'source_review_note', 'Markers are triage hints, not proof of authorization semantics; source text is intentionally not emitted.'
    ) AS source_markers
  FROM helper_names AS helper
  LEFT JOIN pg_catalog.pg_proc AS procedure_row
    ON procedure_row.pronamespace = pg_catalog.to_regnamespace('public')
   AND procedure_row.proname = helper.helper_name
   AND procedure_row.prokind IN ('f', 'p')
), helper_summary AS (
  SELECT
    auth_helpers.helper_name,
    pg_catalog.count(auth_helpers.oid)::bigint AS overload_count,
    COALESCE(
      pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'signature', auth_helpers.helper_name || '(' || auth_helpers.identity_arguments || ')',
          'owner', auth_helpers.owner_name,
          'security_definer', auth_helpers.security_definer,
          'proconfig', auth_helpers.proconfig,
          'authenticated_execute', auth_helpers.auth_execute,
          'anon_execute', auth_helpers.anon_execute,
          'PUBLIC_execute', auth_helpers.public_execute,
          'source_markers', auth_helpers.source_markers
        ) ORDER BY auth_helpers.identity_arguments
      ) FILTER (WHERE auth_helpers.oid IS NOT NULL),
      '[]'::jsonb
    ) AS contracts
  FROM auth_helpers
  GROUP BY auth_helpers.helper_name
), profile_summary AS (
  SELECT
    profile_counts.profile_count,
    profile_counts.active_profiles,
    profile_counts.inactive_profiles,
    profile_counts.null_active_profiles,
    profile_counts.null_adda_profiles,
    profile_counts.orphan_adda_profiles,
    profile_counts.profile_role_counts,
    (SELECT pg_catalog.count(*)::bigint FROM public.addas) AS adda_count
  FROM profile_counts
)
SELECT
  'ADDAS_PROFILES_ACCESS'::text AS report_section,
  ('public.' || table_access.table_name)::text AS object_name,
  CASE WHEN table_access.relation_exists THEN 'CATALOG' ELSE 'FAIL' END::text AS result,
  'INFO'::text AS severity,
  pg_catalog.jsonb_build_object(
    'exists', table_access.relation_exists,
    'owner', table_access.owner_name,
    'rls_enabled', table_access.rls_enabled,
    'force_rls', table_access.force_rls,
    'authenticated_effective_table_privileges', pg_catalog.jsonb_build_object(
      'select', table_access.auth_select,
      'insert', table_access.auth_insert,
      'update', table_access.auth_update,
      'delete', table_access.auth_delete,
      'truncate', table_access.auth_truncate,
      'references', table_access.auth_references,
      'trigger', table_access.auth_trigger
    ),
    'anon_effective_crud', pg_catalog.jsonb_build_object(
      'select', table_access.anon_select,
      'insert', table_access.anon_insert,
      'update', table_access.anon_update,
      'delete', table_access.anon_delete
    ),
    'service_role_effective_crud', pg_catalog.jsonb_build_object(
      'select', table_access.service_select,
      'insert', table_access.service_insert,
      'update', table_access.service_update,
      'delete', table_access.service_delete
    ),
    'direct_table_acl', table_access.direct_table_acl,
    'direct_column_acl', table_access.direct_column_acl,
    'effective_column_privileges', table_access.effective_column_privileges,
    'policy_count', table_access.policy_count,
    'policies', table_access.policies
  ) AS details
FROM table_access

UNION ALL

SELECT
  'PROFILE_TENANT_COUNTS'::text AS report_section,
  'public.profiles / public.addas'::text AS object_name,
  'AGGREGATE_ONLY'::text AS result,
  'INFO'::text AS severity,
  pg_catalog.jsonb_build_object(
    'adda_count', profile_summary.adda_count,
    'profile_count', profile_summary.profile_count,
    'active_profiles', profile_summary.active_profiles,
    'inactive_profiles', profile_summary.inactive_profiles,
    'null_is_active_profiles', profile_summary.null_active_profiles,
    'null_adda_profiles', profile_summary.null_adda_profiles,
    'orphan_adda_profiles', profile_summary.orphan_adda_profiles,
    'profile_counts_by_role_and_active_state', profile_summary.profile_role_counts
  ) AS details
FROM profile_summary

UNION ALL

SELECT
  'AUTH_HELPER_CONTRACTS'::text AS report_section,
  ('public.' || helper_summary.helper_name)::text AS object_name,
  CASE WHEN helper_summary.overload_count > 0 THEN 'CATALOG' ELSE 'MISSING' END::text AS result,
  'INFO'::text AS severity,
  pg_catalog.jsonb_build_object(
    'overload_count', helper_summary.overload_count,
    'functions', helper_summary.contracts
  ) AS details
FROM helper_summary
ORDER BY report_section, object_name;
