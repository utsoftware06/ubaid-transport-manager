-- Read-only catalog post-verifier for
-- 202612030002_driver_assignment_remove_leave.sql.
-- Reports catalog contracts only; it does not read business rows or modify data.
WITH
expected_columns(column_name, expected_type, expected_not_null) AS (
  VALUES
    ('id', 'uuid', true),
    ('driver_id', 'uuid', true),
    ('adda_id', 'uuid', true),
    ('source_assignment_id', 'uuid', true),
    ('on_leave_since', 'date', true),
    ('reason', 'text', true),
    ('remarks', 'text', true),
    ('created_by', 'uuid', true),
    ('created_at', 'timestamp with time zone', true),
    ('available_on', 'date', false),
    ('available_by', 'uuid', false)
),
assignment_table AS (
  SELECT c.oid, c.relkind
  FROM pg_catalog.pg_class AS c
  JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relname = 'driver_vehicle_assignments'
),
expected_closure_columns(column_name, expected_type) AS (
  VALUES ('closure_action', 'text'), ('closure_effective_date', 'date'), ('closure_actor_id', 'uuid')
),
closure_column_observations AS (
  SELECT e.column_name, e.expected_type, pg_catalog.count(a.attname)::integer AS actual_count,
         pg_catalog.min(pg_catalog.format_type(a.atttypid, a.atttypmod)) AS actual_type,
         pg_catalog.bool_and(NOT a.attnotnull) AS nullable
  FROM expected_closure_columns AS e
  LEFT JOIN assignment_table AS t ON true
  LEFT JOIN pg_catalog.pg_attribute AS a
    ON a.attrelid = t.oid AND a.attname = e.column_name AND a.attnum > 0 AND NOT a.attisdropped
  GROUP BY e.column_name, e.expected_type
),
closure_column_summary AS (
  SELECT pg_catalog.count(*) FILTER (WHERE actual_count = 0) AS missing_count,
         pg_catalog.count(*) FILTER (WHERE actual_count > 1) AS duplicate_count,
         pg_catalog.count(*) FILTER (WHERE actual_count = 1 AND actual_type IS DISTINCT FROM expected_type) AS wrong_type_count,
         pg_catalog.count(*) FILTER (WHERE actual_count = 1 AND nullable IS DISTINCT FROM true) AS wrong_nullability_count
  FROM closure_column_observations
),
leave_table AS (
  SELECT c.oid, c.relkind, c.relrowsecurity, c.relforcerowsecurity, c.relacl, c.relowner
  FROM pg_catalog.pg_class AS c
  JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relname = 'driver_leave_history'
),
column_observations AS (
  SELECT e.column_name, e.expected_type, e.expected_not_null,
         pg_catalog.count(a.attname)::integer AS actual_count,
         pg_catalog.min(pg_catalog.format_type(a.atttypid, a.atttypmod)) AS actual_type,
         pg_catalog.bool_and(a.attnotnull) AS actual_not_null
  FROM expected_columns AS e
  LEFT JOIN leave_table AS t ON true
  LEFT JOIN pg_catalog.pg_attribute AS a
    ON a.attrelid = t.oid AND a.attname = e.column_name
   AND a.attnum > 0 AND NOT a.attisdropped
  GROUP BY e.column_name, e.expected_type, e.expected_not_null
),
column_summary AS (
  SELECT pg_catalog.count(*) FILTER (WHERE actual_count = 0) AS missing_count,
         pg_catalog.count(*) FILTER (WHERE actual_count > 1) AS duplicate_count,
         pg_catalog.count(*) FILTER (WHERE actual_count = 1 AND actual_type IS DISTINCT FROM expected_type) AS wrong_type_count,
         pg_catalog.count(*) FILTER (WHERE actual_count = 1 AND actual_not_null IS DISTINCT FROM expected_not_null) AS wrong_nullability_count
  FROM column_observations
),
expected_foreign_keys(check_name, constraint_name, local_columns, referenced_table, referenced_columns) AS (
  VALUES
    ('FK: source assignment', 'driver_leave_history_source_assignment_id_fkey', ARRAY['source_assignment_id']::text[], 'public.driver_vehicle_assignments', ARRAY['id']::text[]),
    ('FK: Driver/Adda tenant pair', 'driver_leave_history_driver_adda_fkey', ARRAY['driver_id', 'adda_id']::text[], 'public.drivers', ARRAY['id', 'adda_id']::text[]),
    ('FK: leave creator', 'driver_leave_history_created_by_fkey', ARRAY['created_by']::text[], 'auth.users', ARRAY['id']::text[]),
    ('FK: return actor', 'driver_leave_history_available_by_fkey', ARRAY['available_by']::text[], 'auth.users', ARRAY['id']::text[])
),
foreign_key_observations AS (
  SELECT e.check_name, e.constraint_name, e.local_columns, e.referenced_table, e.referenced_columns,
         pg_catalog.count(c.oid)::integer AS actual_count,
         coalesce(pg_catalog.bool_and(
           c.contype = 'f' AND c.convalidated
           AND c.confrelid = pg_catalog.to_regclass(e.referenced_table)
           AND c.confupdtype = 'a' AND c.confdeltype = 'r'
           AND ARRAY(
             SELECT a.attname::text
             FROM pg_catalog.unnest(c.conkey) WITH ORDINALITY AS k(attnum, ord)
             JOIN pg_catalog.pg_attribute AS a ON a.attrelid = c.conrelid AND a.attnum = k.attnum
             ORDER BY k.ord
           ) = e.local_columns
           AND ARRAY(
             SELECT a.attname::text
             FROM pg_catalog.unnest(c.confkey) WITH ORDINALITY AS k(attnum, ord)
             JOIN pg_catalog.pg_attribute AS a ON a.attrelid = c.confrelid AND a.attnum = k.attnum
             ORDER BY k.ord
           ) = e.referenced_columns
         ), false) AS contract_matches
  FROM expected_foreign_keys AS e
  LEFT JOIN pg_catalog.pg_constraint AS c
    ON c.conrelid = (SELECT oid FROM leave_table) AND c.conname = e.constraint_name
  GROUP BY e.check_name, e.constraint_name, e.local_columns, e.referenced_table, e.referenced_columns
),
closure_actor_fk AS (
  SELECT c.oid, c.convalidated, c.confrelid, c.confupdtype, c.confdeltype,
         ARRAY(
           SELECT a.attname::text
           FROM pg_catalog.unnest(c.conkey) WITH ORDINALITY AS k(attnum, ord)
           JOIN pg_catalog.pg_attribute AS a ON a.attrelid = c.conrelid AND a.attnum = k.attnum
           ORDER BY k.ord
         ) AS local_columns,
         ARRAY(
           SELECT a.attname::text
           FROM pg_catalog.unnest(c.confkey) WITH ORDINALITY AS k(attnum, ord)
           JOIN pg_catalog.pg_attribute AS a ON a.attrelid = c.confrelid AND a.attnum = k.attnum
           ORDER BY k.ord
         ) AS referenced_columns
  FROM pg_catalog.pg_constraint AS c
  WHERE c.conrelid = (SELECT oid FROM assignment_table)
    AND c.conname = 'driver_vehicle_assignments_closure_actor_id_fkey'
),
expected_indexes(index_name, key_columns, is_unique, is_primary, is_active_partial) AS (
  VALUES
    ('driver_leave_history_pkey', ARRAY['id']::text[], true, true, false),
    ('driver_leave_history_source_assignment_id_key', ARRAY['source_assignment_id']::text[], true, false, false),
    ('driver_leave_history_one_active_uidx', ARRAY['driver_id']::text[], true, false, true),
    ('driver_leave_history_adda_idx', ARRAY['adda_id', 'on_leave_since']::text[], false, false, false)
),
index_observations AS (
  SELECT e.index_name, e.key_columns, e.is_unique, e.is_primary, e.is_active_partial,
         pg_catalog.count(i.indexrelid)::integer AS actual_count,
         coalesce(pg_catalog.bool_and(
           i.indisunique = e.is_unique AND i.indisprimary = e.is_primary
           AND i.indisvalid AND i.indisready
           AND i.indnkeyatts = pg_catalog.cardinality(e.key_columns)
           AND i.indnatts = i.indnkeyatts AND i.indexprs IS NULL
           AND CASE WHEN e.is_active_partial
             THEN coalesce(pg_catalog.lower(pg_catalog.pg_get_expr(i.indpred, i.indrelid)), '') ~ 'available_on[[:space:]]+is[[:space:]]+null'
             ELSE i.indpred IS NULL
           END
           AND ARRAY(
             SELECT a.attname::text
             FROM pg_catalog.generate_series(0, i.indnkeyatts - 1) AS pos(n)
             JOIN pg_catalog.pg_attribute AS a
               ON a.attrelid = i.indrelid AND a.attnum = i.indkey[pos.n]
             ORDER BY pos.n
           ) = e.key_columns
         ), false) AS contract_matches
  FROM expected_indexes AS e
  LEFT JOIN pg_catalog.pg_class AS ix
    ON ix.relnamespace = pg_catalog.to_regnamespace('public') AND ix.relname = e.index_name
  LEFT JOIN pg_catalog.pg_index AS i
    ON i.indexrelid = ix.oid AND i.indrelid = (SELECT oid FROM leave_table)
  GROUP BY e.index_name, e.key_columns, e.is_unique, e.is_primary, e.is_active_partial
),
leave_policy AS (
  SELECT p.*, pg_catalog.lower(coalesce(pg_catalog.pg_get_expr(p.polqual, p.polrelid), '')) AS qual_text,
         ARRAY(
           SELECT r.rolname::text
           FROM pg_catalog.unnest(p.polroles) AS role_oid(oid)
           JOIN pg_catalog.pg_roles AS r ON r.oid = role_oid.oid
           ORDER BY r.rolname
         ) AS role_names
  FROM pg_catalog.pg_policy AS p
  WHERE p.polrelid = (SELECT oid FROM leave_table)
    AND p.polname = 'driver_leave_history_select'
),
leave_rpc AS (
  SELECT p.*, r.rolname AS owner_name,
         pg_catalog.lower(p.prosrc) AS body_text,
         (pg_catalog.regexp_match(pg_catalog.lower(p.prosrc),
           'v_role[[:space:]]+is[[:space:]]+null[[:space:]]+or[[:space:]]+v_role[[:space:]]+not[[:space:]]+in[[:space:]]*[(]([^)]*)[)]'))[1] AS role_allowlist,
         coalesce(p.proacl, pg_catalog.acldefault('f', p.proowner)) AS effective_acl
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_roles AS r ON r.oid = p.proowner
  WHERE p.oid = pg_catalog.to_regprocedure('public.manage_driver_assignment_action(uuid,text,date,text,text)')
),
leave_trigger_function AS (
  SELECT p.*, r.rolname AS owner_name, pg_catalog.lower(p.prosrc) AS body_text
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_roles AS r ON r.oid = p.proowner
  WHERE p.oid = pg_catalog.to_regprocedure('public.ut_prevent_driver_assignment_while_on_leave()')
),
leave_trigger AS (
  SELECT t.*
  FROM pg_catalog.pg_trigger AS t
  WHERE t.tgrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments')
    AND t.tgname = 'driver_vehicle_assignments_block_on_leave'
    AND NOT t.tgisinternal
),
assignment_validation_trigger AS (
  SELECT t.*
  FROM pg_catalog.pg_trigger AS t
  WHERE t.tgrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments')
    AND t.tgname = 'driver_vehicle_assignments_validate'
    AND NOT t.tgisinternal
),
transfer_rpc AS (
  SELECT p.*, r.rolname AS owner_name, pg_catalog.lower(p.prosrc) AS body_text,
         coalesce(p.proacl, pg_catalog.acldefault('f', p.proowner)) AS effective_acl
  FROM pg_catalog.pg_proc AS p
  JOIN pg_catalog.pg_roles AS r ON r.oid = p.proowner
  WHERE p.oid = pg_catalog.to_regprocedure('public.shift_driver_vehicle(uuid,uuid,date,text,text)')
),
table_privilege_expected(role_name, privilege_name, expected) AS (
  VALUES
    ('anon', 'SELECT', false), ('anon', 'INSERT', false), ('anon', 'UPDATE', false), ('anon', 'DELETE', false), ('anon', 'TRUNCATE', false), ('anon', 'REFERENCES', false), ('anon', 'TRIGGER', false),
    ('authenticated', 'SELECT', true), ('authenticated', 'INSERT', false), ('authenticated', 'UPDATE', false), ('authenticated', 'DELETE', false), ('authenticated', 'TRUNCATE', false), ('authenticated', 'REFERENCES', false), ('authenticated', 'TRIGGER', false),
    ('service_role', 'SELECT', true), ('service_role', 'INSERT', true), ('service_role', 'UPDATE', true), ('service_role', 'DELETE', true), ('service_role', 'TRUNCATE', true), ('service_role', 'REFERENCES', true), ('service_role', 'TRIGGER', true)
),
table_privilege_observations AS (
  SELECT e.role_name, e.privilege_name, e.expected,
         CASE WHEN (SELECT oid FROM leave_table) IS NULL THEN false
              ELSE coalesce(pg_catalog.has_table_privilege(e.role_name::name, (SELECT oid FROM leave_table), e.privilege_name), false)
         END AS actual
  FROM table_privilege_expected AS e
),
expected_constraint_names(name) AS (
  VALUES
    ('driver_leave_history_pkey'),
    ('driver_leave_history_source_assignment_id_key'),
    ('driver_leave_history_source_assignment_id_fkey'),
    ('driver_leave_history_driver_adda_fkey'),
    ('driver_leave_history_created_by_fkey'),
    ('driver_leave_history_available_by_fkey'),
    ('driver_leave_history_return_check'),
    ('driver_leave_history_reason_check'),
    ('driver_leave_history_remarks_check')
),
-- The applied migration explicitly revokes PUBLIC/anon and grants authenticated
-- on the management RPC, but does not set service_role; the verifier reports
-- that effective ACL without inventing a service_role expectation.
checks(check_name, expected, actual, passed) AS (
  SELECT '1. Leave-history table and required columns',
         'One public table; exactly 11 required columns with expected types/nullability',
         pg_catalog.format('table_count=%s relkind=%s; missing_columns=%s wrong_types=%s wrong_nullability=%s column_count=%s',
           (SELECT pg_catalog.count(*) FROM leave_table),
           coalesce((SELECT relkind::text FROM leave_table LIMIT 1), 'MISSING'),
           (SELECT missing_count FROM column_summary),
           (SELECT wrong_type_count FROM column_summary),
           (SELECT wrong_nullability_count FROM column_summary),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_attribute WHERE attrelid = (SELECT oid FROM leave_table) AND attnum > 0 AND NOT attisdropped)),
         (SELECT pg_catalog.count(*) = 1 AND pg_catalog.bool_and(relkind = 'r') FROM leave_table)
           AND (SELECT missing_count = 0 AND duplicate_count = 0 AND wrong_type_count = 0 AND wrong_nullability_count = 0 FROM column_summary)
           AND (SELECT pg_catalog.count(*) = 11 FROM pg_catalog.pg_attribute WHERE attrelid = (SELECT oid FROM leave_table) AND attnum > 0 AND NOT attisdropped)
  UNION ALL
  SELECT '1a. Assignment closure metadata added by migration',
         'Three nullable closure columns, the closure consistency constraint, and closure-actor FK to auth.users with RESTRICT delete',
         pg_catalog.format('assignment_table_count=%s missing_columns=%s wrong_types=%s wrong_nullability=%s closure_check_count=%s closure_actor_fk_count=%s',
           (SELECT pg_catalog.count(*) FROM assignment_table),
           (SELECT missing_count FROM closure_column_summary),
           (SELECT wrong_type_count FROM closure_column_summary),
           (SELECT wrong_nullability_count FROM closure_column_summary),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_constraint WHERE conrelid = (SELECT oid FROM assignment_table) AND conname = 'driver_vehicle_assignments_closure_action_check' AND contype = 'c'),
           (SELECT pg_catalog.count(*) FROM closure_actor_fk)),
         (SELECT pg_catalog.count(*) = 1 AND pg_catalog.bool_and(relkind = 'r') FROM assignment_table)
           AND (SELECT missing_count = 0 AND duplicate_count = 0 AND wrong_type_count = 0 AND wrong_nullability_count = 0 FROM closure_column_summary)
           AND (SELECT pg_catalog.count(*) = 1 AND pg_catalog.bool_and(
             c.convalidated
             AND
             pg_catalog.lower(pg_catalog.pg_get_constraintdef(c.oid)) LIKE '%closure_action is null%'
             AND pg_catalog.lower(pg_catalog.pg_get_constraintdef(c.oid)) LIKE '%closure_effective_date is null%'
             AND pg_catalog.lower(pg_catalog.pg_get_constraintdef(c.oid)) LIKE '%closure_actor_id is null%'
             AND pg_catalog.lower(pg_catalog.pg_get_constraintdef(c.oid)) LIKE '%removed%'
             AND pg_catalog.lower(pg_catalog.pg_get_constraintdef(c.oid)) LIKE '%on_leave%'
             AND pg_catalog.lower(pg_catalog.pg_get_constraintdef(c.oid)) LIKE '%shift_reason%'
             AND pg_catalog.lower(pg_catalog.pg_get_constraintdef(c.oid)) LIKE '%remarks%'
             AND pg_catalog.lower(pg_catalog.pg_get_constraintdef(c.oid)) ~ 'closure_effective_date[[:space:]]*>[[:space:]]*start_date'
             AND pg_catalog.lower(pg_catalog.pg_get_constraintdef(c.oid)) LIKE '%end_date%closure_effective_date%'
           ) FROM pg_catalog.pg_constraint c WHERE c.conrelid = (SELECT oid FROM assignment_table) AND c.conname = 'driver_vehicle_assignments_closure_action_check' AND c.contype = 'c')
           AND (SELECT pg_catalog.count(*) = 1 AND pg_catalog.bool_and(
             convalidated AND confrelid = pg_catalog.to_regclass('auth.users')
             AND confupdtype = 'a' AND confdeltype = 'r'
             AND local_columns = ARRAY['closure_actor_id']::text[]
             AND referenced_columns = ARRAY['id']::text[]
           ) FROM closure_actor_fk)
  UNION ALL
  SELECT '2. Foreign keys and return-date constraint',
         'Four exact validated FKs (NO ACTION update, RESTRICT delete) and the paired return-date/actor constraint',
         pg_catalog.format('fk_matches=%s/4 total_fks=%s; return_constraint_count=%s',
           (SELECT pg_catalog.count(*) FROM foreign_key_observations WHERE actual_count = 1 AND contract_matches),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_constraint WHERE conrelid = (SELECT oid FROM leave_table) AND contype = 'f'),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_constraint WHERE conrelid = (SELECT oid FROM leave_table) AND conname = 'driver_leave_history_return_check' AND contype = 'c')),
         (SELECT pg_catalog.count(*) = 4 FROM foreign_key_observations WHERE actual_count = 1 AND contract_matches)
           AND (SELECT pg_catalog.count(*) = 4 FROM pg_catalog.pg_constraint WHERE conrelid = (SELECT oid FROM leave_table) AND contype = 'f')
           AND (SELECT pg_catalog.count(*) = 1 AND pg_catalog.bool_and(
             convalidated
             AND
             pg_catalog.lower(pg_catalog.pg_get_constraintdef(oid)) LIKE '%available_on is null%'
             AND pg_catalog.lower(pg_catalog.pg_get_constraintdef(oid)) LIKE '%available_by is null%'
             AND pg_catalog.lower(pg_catalog.pg_get_constraintdef(oid)) LIKE '%available_on is not null%'
             AND pg_catalog.lower(pg_catalog.pg_get_constraintdef(oid)) LIKE '%available_by is not null%'
             AND pg_catalog.lower(pg_catalog.pg_get_constraintdef(oid)) ~ 'available_on[[:space:]]*>=[[:space:]]*on_leave_since'
           ) FROM pg_catalog.pg_constraint WHERE conrelid = (SELECT oid FROM leave_table) AND conname = 'driver_leave_history_return_check' AND contype = 'c')
  UNION ALL
  SELECT '3. Required FK definitions', fk.check_name,
         pg_catalog.format('named_constraints=%s exact_contract=%s', fk.actual_count, fk.contract_matches),
         fk.actual_count = 1 AND fk.contract_matches
  FROM foreign_key_observations AS fk
  UNION ALL
  SELECT '4. Active-leave unique and Adda/date indexes',
         'Exactly four valid/ready indexes; unique driver active-leave predicate and ordered Adda/date index',
         pg_catalog.format('index_contracts=%s/4 table_index_count=%s',
           (SELECT pg_catalog.count(*) FROM index_observations WHERE actual_count = 1 AND contract_matches),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_index WHERE indrelid = (SELECT oid FROM leave_table))),
         (SELECT pg_catalog.count(*) = 4 FROM index_observations WHERE actual_count = 1 AND contract_matches)
           AND (SELECT pg_catalog.count(*) = 4 FROM pg_catalog.pg_index WHERE indrelid = (SELECT oid FROM leave_table))
  UNION ALL
  SELECT pg_catalog.format('4a. Index %s', i.index_name),
         pg_catalog.format('keys=%s unique=%s primary=%s active_partial=%s', i.key_columns, i.is_unique, i.is_primary, i.is_active_partial),
         pg_catalog.format('named_indexes=%s exact_contract=%s', i.actual_count, i.contract_matches),
         i.actual_count = 1 AND i.contract_matches
  FROM index_observations AS i
  UNION ALL
  SELECT '5. RLS and Adda/Super Admin SELECT policy',
         'RLS enabled; exactly one permissive authenticated SELECT policy scoped by Adda helper OR Super Admin helper',
         pg_catalog.format('rls=%s policy_count=%s command=%s roles=%s qual_has_adda=%s qual_has_super_admin=%s qual_has_or=%s',
           coalesce((SELECT relrowsecurity::text FROM leave_table), 'MISSING'),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_policy WHERE polrelid = (SELECT oid FROM leave_table)),
           coalesce((SELECT polcmd::text FROM leave_policy LIMIT 1), 'MISSING'),
           coalesce((SELECT role_names::text FROM leave_policy LIMIT 1), 'MISSING'),
           coalesce((SELECT pg_catalog.strpos(qual_text, 'current_user_adda_id') > 0 FROM leave_policy LIMIT 1), false),
           coalesce((SELECT pg_catalog.strpos(qual_text, 'is_super_admin') > 0 FROM leave_policy LIMIT 1), false),
           coalesce((SELECT pg_catalog.strpos(qual_text, ' or ') > 0 FROM leave_policy LIMIT 1), false)),
         coalesce((SELECT relrowsecurity FROM leave_table), false)
           AND (SELECT pg_catalog.count(*) = 1 AND pg_catalog.bool_and(
             polcmd = 'r' AND polpermissive AND role_names = ARRAY['authenticated']::text[]
             AND polwithcheck IS NULL
             AND pg_catalog.strpos(qual_text, 'current_user_adda_id') > 0
             AND pg_catalog.strpos(qual_text, 'is_super_admin') > 0
             AND pg_catalog.strpos(qual_text, 'adda_id') > 0
             AND pg_catalog.strpos(qual_text, ' or ') > 0
           ) FROM leave_policy)
           AND (SELECT pg_catalog.count(*) = 1 FROM pg_catalog.pg_policy WHERE polrelid = (SELECT oid FROM leave_table))
  UNION ALL
  SELECT '5a. Leave-history table ACL',
         'authenticated=SELECT only; anon/PUBLIC=none; service_role retains ALL table privileges',
         coalesce((SELECT pg_catalog.string_agg(pg_catalog.format('%s.%s=%s', role_name, privilege_name, actual), ', ' ORDER BY role_name, privilege_name) FROM table_privilege_observations), 'MISSING'),
         coalesce((SELECT pg_catalog.bool_and(actual = expected) FROM table_privilege_observations), false)
           AND NOT EXISTS (
             SELECT 1 FROM leave_table AS t
             CROSS JOIN LATERAL pg_catalog.aclexplode(coalesce(t.relacl, pg_catalog.acldefault('r', t.relowner))) AS acl
             WHERE acl.grantee = 0 AND acl.privilege_type IN ('SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER')
           )
  UNION ALL
  SELECT '6. Management RPC signature and SECURITY DEFINER',
         'One UUID-returning RPC, SECURITY DEFINER, owner postgres, empty search_path',
         coalesce((SELECT pg_catalog.format('routine_count=1 owner=%s definer=%s return_type=%s search_path_safe=%s', owner_name, prosecdef,
           pg_catalog.format_type(prorettype, NULL), coalesce(proconfig @> ARRAY['search_path=""']::text[], false)) FROM leave_rpc), 'MISSING'),
         (SELECT pg_catalog.count(*) = 1 AND pg_catalog.bool_and(
           prosecdef AND owner_name = 'postgres' AND prorettype = pg_catalog.to_regtype('pg_catalog.uuid')
           AND coalesce(proconfig @> ARRAY['search_path=""']::text[], false)
         ) FROM leave_rpc)
           AND (SELECT pg_catalog.count(*) = 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'manage_driver_assignment_action')
  UNION ALL
  SELECT '6a. Management RPC EXECUTE ACL',
         'PUBLIC/anon denied; authenticated allowed; service_role effective privilege is reported because this migration does not explicitly change it',
         pg_catalog.format('PUBLIC=%s anon=%s authenticated=%s service_role=%s',
           EXISTS (SELECT 1 FROM leave_rpc r CROSS JOIN LATERAL pg_catalog.aclexplode(r.effective_acl) acl WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'),
           coalesce((SELECT pg_catalog.has_function_privilege('anon', oid, 'EXECUTE') FROM leave_rpc), false),
           coalesce((SELECT pg_catalog.has_function_privilege('authenticated', oid, 'EXECUTE') FROM leave_rpc), false),
           coalesce((SELECT pg_catalog.has_function_privilege('service_role', oid, 'EXECUTE') FROM leave_rpc), false)),
         NOT EXISTS (SELECT 1 FROM leave_rpc r CROSS JOIN LATERAL pg_catalog.aclexplode(r.effective_acl) acl WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE')
           AND NOT coalesce((SELECT pg_catalog.has_function_privilege('anon', oid, 'EXECUTE') FROM leave_rpc), false)
           AND coalesce((SELECT pg_catalog.has_function_privilege('authenticated', oid, 'EXECUTE') FROM leave_rpc), false)
  UNION ALL
  SELECT '6b. Management RPC role and tenant authorization',
         'Only super_admin and adda_admin allowlisted; requires authenticated active-role helper and blocks cross-Adda access',
         coalesce((SELECT pg_catalog.format('role_allowlist=%s auth_uid_guard=%s role_helper=%s super_admin_helper=%s tenant_helper=%s permission_error=%s',
           role_allowlist,
           pg_catalog.strpos(body_text, 'auth.uid() is null') > 0,
           pg_catalog.strpos(body_text, 'public.current_user_role()') > 0,
           pg_catalog.strpos(body_text, 'public.is_super_admin()') > 0,
           pg_catalog.strpos(body_text, 'public.current_user_adda_id()') > 0,
           pg_catalog.strpos(body_text, 'errcode = ''42501''') > 0) FROM leave_rpc), 'MISSING'),
         (SELECT pg_catalog.count(*) = 1 AND pg_catalog.bool_and(
           coalesce(pg_catalog.regexp_replace(role_allowlist, '[[:space:]]', '', 'g') IN ('''super_admin'',''adda_admin''', '''adda_admin'',''super_admin'''), false)
           AND pg_catalog.strpos(body_text, 'auth.uid() is null') > 0
           AND pg_catalog.strpos(body_text, 'public.current_user_role()') > 0
           AND pg_catalog.strpos(body_text, 'public.is_super_admin()') > 0
           AND pg_catalog.strpos(body_text, 'public.current_user_adda_id()') > 0
           AND body_text ~ 'v_driver[.]adda_id[[:space:]]+is[[:space:]]+distinct[[:space:]]+from[[:space:]]+public[.]current_user_adda_id'
           AND pg_catalog.strpos(body_text, 'errcode = ''42501''') > 0
         ) FROM leave_rpc)
  UNION ALL
  SELECT '7. Leave trigger exists, enabled, and correctly attached',
         'Exactly one BEFORE ROW INSERT OR UPDATE trigger on assignments calls the leave guard',
         pg_catalog.format('trigger_count=%s function=%s enabled=%s tgtype=%s',
           (SELECT pg_catalog.count(*) FROM leave_trigger),
           coalesce((SELECT tgfoid::regprocedure::text FROM leave_trigger LIMIT 1), 'MISSING'),
           coalesce((SELECT tgenabled::text FROM leave_trigger LIMIT 1), 'MISSING'),
           coalesce((SELECT tgtype::text FROM leave_trigger LIMIT 1), 'MISSING')),
         (SELECT pg_catalog.count(*) = 1 AND pg_catalog.bool_and(
           tgfoid = pg_catalog.to_regprocedure('public.ut_prevent_driver_assignment_while_on_leave()')
           AND tgtype = 23 AND tgenabled IN ('O', 'A') AND tgqual IS NULL
         ) FROM leave_trigger)
  UNION ALL
  SELECT '7a. Leave trigger function protection',
         'SECURITY DEFINER owned by postgres, empty search_path, no PUBLIC/anon/authenticated/service_role EXECUTE',
         coalesce((SELECT pg_catalog.format('routine_count=1 owner=%s definer=%s return_type=%s safe_search_path=%s', owner_name, prosecdef,
           pg_catalog.format_type(prorettype, NULL),
           coalesce(proconfig @> ARRAY['search_path=""']::text[], false)) FROM leave_trigger_function), 'MISSING'),
         (SELECT pg_catalog.count(*) = 1 AND pg_catalog.bool_and(
           prosecdef AND owner_name = 'postgres' AND prorettype = pg_catalog.to_regtype('pg_catalog.trigger')
           AND coalesce(proconfig @> ARRAY['search_path=""']::text[], false)
           AND NOT pg_catalog.has_function_privilege('anon', oid, 'EXECUTE')
           AND NOT pg_catalog.has_function_privilege('authenticated', oid, 'EXECUTE')
           AND NOT pg_catalog.has_function_privilege('service_role', oid, 'EXECUTE')
           AND NOT EXISTS (SELECT 1 FROM pg_catalog.aclexplode(coalesce(proacl, pg_catalog.acldefault('f', proowner))) acl WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE')
         ) FROM leave_trigger_function)
           AND (SELECT pg_catalog.count(*) = 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'ut_prevent_driver_assignment_while_on_leave')
  UNION ALL
  SELECT '8. Inclusive active and historical leave overlap guard',
         'Rejects inclusive overlap for active and returned periods; NULL leave/assignment end uses infinity',
         coalesce((SELECT pg_catalog.format('routine_count=1 reads_leave_history=%s checks_driver_and_adda=%s start_le_end=%s leave_start_le_end=%s infinity=%s',
           pg_catalog.strpos(body_text, 'public.driver_leave_history') > 0,
           pg_catalog.strpos(body_text, 'leave_history.driver_id = new.driver_id') > 0 AND pg_catalog.strpos(body_text, 'leave_history.adda_id = new.adda_id') > 0,
           pg_catalog.strpos(body_text, 'new.start_date <= coalesce(leave_history.available_on, ''infinity''::date)') > 0,
           pg_catalog.strpos(body_text, 'leave_history.on_leave_since <= coalesce(new.end_date, ''infinity''::date)') > 0,
           pg_catalog.strpos(body_text, '''infinity''::date') > 0) FROM leave_trigger_function), 'MISSING'),
         (SELECT pg_catalog.count(*) = 1 AND pg_catalog.bool_and(
           pg_catalog.strpos(body_text, 'public.driver_leave_history') > 0
           AND pg_catalog.strpos(body_text, 'leave_history.driver_id = new.driver_id') > 0
           AND pg_catalog.strpos(body_text, 'leave_history.adda_id = new.adda_id') > 0
           AND pg_catalog.strpos(body_text, 'new.start_date <= coalesce(leave_history.available_on, ''infinity''::date)') > 0
           AND pg_catalog.strpos(body_text, 'leave_history.on_leave_since <= coalesce(new.end_date, ''infinity''::date)') > 0
           AND pg_catalog.strpos(body_text, '''infinity''::date') > 0
           AND pg_catalog.strpos(body_text, 'raise exception') > 0
         ) FROM leave_trigger_function)
  UNION ALL
  SELECT '9. Existing assignment validation and transfer behavior remains present',
         'Validation trigger remains enabled; transfer RPC keeps signature, tenant/role checks, and authenticated access; service_role is reported unchanged',
         pg_catalog.format('validation_trigger_count=%s validation_function=%s transfer_rpc_count=%s transfer_owner=%s transfer_definer=%s transfer_has_operator=%s transfer_has_tenant_helper=%s transfer_service_role_execute=%s',
           (SELECT pg_catalog.count(*) FROM assignment_validation_trigger),
           coalesce((SELECT tgfoid::regprocedure::text FROM assignment_validation_trigger LIMIT 1), 'MISSING'),
           (SELECT pg_catalog.count(*) FROM transfer_rpc),
           coalesce((SELECT owner_name FROM transfer_rpc), 'MISSING'),
           coalesce((SELECT prosecdef FROM transfer_rpc)::text, 'MISSING'),
           coalesce((SELECT pg_catalog.strpos(body_text, 'operator') > 0 FROM transfer_rpc), false),
           coalesce((SELECT pg_catalog.strpos(body_text, 'public.current_user_adda_id()') > 0 FROM transfer_rpc), false),
           coalesce((SELECT pg_catalog.has_function_privilege('service_role', oid, 'EXECUTE') FROM transfer_rpc), false)),
         (SELECT pg_catalog.count(*) = 1 AND pg_catalog.bool_and(
           tgfoid = pg_catalog.to_regprocedure('public.ut_validate_driver_vehicle_assignment()')
           AND tgtype = 23 AND tgenabled IN ('O', 'A') AND tgqual IS NULL
         ) FROM assignment_validation_trigger)
           AND (SELECT pg_catalog.count(*) = 1 AND pg_catalog.bool_and(
             owner_name = 'postgres' AND prosecdef
             AND coalesce(proconfig @> ARRAY['search_path=""']::text[], false)
             AND pg_catalog.strpos(body_text, 'operator') > 0
             AND pg_catalog.strpos(body_text, 'public.current_user_adda_id()') > 0
             AND pg_catalog.strpos(body_text, 'insert into public.driver_vehicle_assignments') > 0
             AND pg_catalog.strpos(body_text, 'update public.driver_vehicle_assignments') > 0
             AND NOT pg_catalog.has_function_privilege('anon', oid, 'EXECUTE')
             AND pg_catalog.has_function_privilege('authenticated', oid, 'EXECUTE')
             AND NOT EXISTS (SELECT 1 FROM pg_catalog.aclexplode(effective_acl) acl WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE')
           ) FROM transfer_rpc)
  UNION ALL
  SELECT '10. No unexpected missing or duplicate target objects',
         'Exact leave-history objects and migration-added assignment closure objects; no legacy status table',
         pg_catalog.format('leave_table=%s leave_columns=%s leave_constraints=%s expected_constraint_names=%s leave_indexes=%s policies=%s manage_rpcs=%s trigger_functions=%s leave_triggers=%s closure_columns=%s closure_check=%s closure_actor_fk=%s legacy_status=%s',
           (SELECT pg_catalog.count(*) FROM leave_table),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_attribute WHERE attrelid = (SELECT oid FROM leave_table) AND attnum > 0 AND NOT attisdropped),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_constraint WHERE conrelid = (SELECT oid FROM leave_table)),
           (SELECT pg_catalog.count(*) FROM expected_constraint_names e JOIN pg_catalog.pg_constraint c ON c.conrelid = (SELECT oid FROM leave_table) AND c.conname = e.name),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_index WHERE indrelid = (SELECT oid FROM leave_table)),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_policy WHERE polrelid = (SELECT oid FROM leave_table)),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'manage_driver_assignment_action'),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'ut_prevent_driver_assignment_while_on_leave'),
           (SELECT pg_catalog.count(*) FROM leave_trigger),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_attribute WHERE attrelid = (SELECT oid FROM assignment_table) AND attname IN ('closure_action', 'closure_effective_date', 'closure_actor_id') AND attnum > 0 AND NOT attisdropped),
           (SELECT pg_catalog.count(*) FROM pg_catalog.pg_constraint WHERE conrelid = (SELECT oid FROM assignment_table) AND conname = 'driver_vehicle_assignments_closure_action_check' AND contype = 'c'),
           (SELECT pg_catalog.count(*) FROM closure_actor_fk),
           coalesce(pg_catalog.to_regclass('public.driver_leave_status')::text, 'ABSENT')),
         (SELECT pg_catalog.count(*) = 1 FROM leave_table)
           AND (SELECT pg_catalog.count(*) = 11 FROM pg_catalog.pg_attribute WHERE attrelid = (SELECT oid FROM leave_table) AND attnum > 0 AND NOT attisdropped)
           AND (SELECT pg_catalog.count(*) = 9 FROM pg_catalog.pg_constraint WHERE conrelid = (SELECT oid FROM leave_table))
           AND (SELECT pg_catalog.count(*) = 9 FROM expected_constraint_names e JOIN pg_catalog.pg_constraint c ON c.conrelid = (SELECT oid FROM leave_table) AND c.conname = e.name)
           AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_constraint c WHERE c.conrelid = (SELECT oid FROM leave_table) AND NOT EXISTS (SELECT 1 FROM expected_constraint_names e WHERE e.name = c.conname))
           AND (SELECT pg_catalog.count(*) = 4 FROM pg_catalog.pg_index WHERE indrelid = (SELECT oid FROM leave_table))
           AND (SELECT pg_catalog.count(*) = 1 FROM pg_catalog.pg_policy WHERE polrelid = (SELECT oid FROM leave_table))
           AND (SELECT pg_catalog.count(*) = 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'manage_driver_assignment_action')
           AND (SELECT pg_catalog.count(*) = 1 FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'ut_prevent_driver_assignment_while_on_leave')
           AND (SELECT pg_catalog.count(*) = 1 FROM leave_trigger)
           AND (SELECT pg_catalog.count(*) = 3 FROM pg_catalog.pg_attribute WHERE attrelid = (SELECT oid FROM assignment_table) AND attname IN ('closure_action', 'closure_effective_date', 'closure_actor_id') AND attnum > 0 AND NOT attisdropped)
           AND (SELECT pg_catalog.count(*) = 1 FROM pg_catalog.pg_constraint WHERE conrelid = (SELECT oid FROM assignment_table) AND conname = 'driver_vehicle_assignments_closure_action_check' AND contype = 'c')
           AND (SELECT pg_catalog.count(*) = 1 FROM closure_actor_fk)
           AND pg_catalog.to_regclass('public.driver_leave_status') IS NULL
),
output AS (
  SELECT check_name, expected, actual,
         CASE WHEN passed IS TRUE THEN 'PASS' ELSE 'FAIL' END AS result,
         0 AS sort_order
  FROM checks
  UNION ALL
  SELECT 'OVERALL', 'All post-migration catalog checks pass',
         pg_catalog.format('failed_checks=%s', pg_catalog.count(*) FILTER (WHERE passed IS DISTINCT FROM true)),
         CASE WHEN pg_catalog.count(*) FILTER (WHERE passed IS DISTINCT FROM true) = 0 THEN 'PASS' ELSE 'FAIL' END,
         1
  FROM checks
)
SELECT check_name, expected, actual, result
FROM output
ORDER BY sort_order, check_name;
