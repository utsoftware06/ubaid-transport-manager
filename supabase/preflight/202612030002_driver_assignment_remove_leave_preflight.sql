-- Read-only preflight for 202612030002_driver_assignment_remove_leave.sql.
-- The protected action RPC permits only adda_admin and super_admin; operator access is denied server-side.
-- Reports catalog readiness only; it does not read business rows or modify the database.
WITH expected_columns(schema_name, table_name, column_name, expected_type) AS (
  VALUES
    ('public', 'drivers', 'id', 'uuid'),
    ('public', 'drivers', 'adda_id', 'uuid'),
    ('public', 'vehicles', 'id', 'uuid'),
    ('public', 'vehicles', 'adda_id', 'uuid'),
    ('public', 'driver_vehicle_assignments', 'id', 'uuid'),
    ('public', 'driver_vehicle_assignments', 'adda_id', 'uuid'),
    ('public', 'driver_vehicle_assignments', 'driver_id', 'uuid'),
    ('public', 'driver_vehicle_assignments', 'vehicle_id', 'uuid'),
    ('public', 'driver_vehicle_assignments', 'start_date', 'date'),
    ('public', 'driver_vehicle_assignments', 'end_date', 'date'),
    ('public', 'driver_vehicle_assignments', 'shift_reason', 'text'),
    ('public', 'driver_vehicle_assignments', 'remarks', 'text'),
    ('public', 'driver_vehicle_assignments', 'updated_at', 'timestamp with time zone'),
    ('auth', 'users', 'id', 'uuid'),
    ('public', 'addas', 'id', 'uuid')
),
column_checks AS (
  SELECT
    pg_catalog.format('%s.%s.%s type', e.schema_name, e.table_name, e.column_name) AS check_name,
    e.expected_type AS expected,
    coalesce(
      (
        SELECT pg_catalog.format_type(a.atttypid, a.atttypmod)
        FROM pg_catalog.pg_attribute AS a
        JOIN pg_catalog.pg_class AS c ON c.oid = a.attrelid
        JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
        WHERE n.nspname = e.schema_name
          AND c.relname = e.table_name
          AND a.attname = e.column_name
          AND a.attnum > 0
          AND NOT a.attisdropped
      ),
      'MISSING'
    ) AS actual,
    EXISTS (
      SELECT 1
      FROM pg_catalog.pg_attribute AS a
      JOIN pg_catalog.pg_class AS c ON c.oid = a.attrelid
      JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
      WHERE n.nspname = e.schema_name
        AND c.relname = e.table_name
        AND a.attname = e.column_name
        AND a.attnum > 0
        AND NOT a.attisdropped
        AND pg_catalog.format_type(a.atttypid, a.atttypmod) = e.expected_type
    ) AS passed
  FROM expected_columns AS e
),
checks AS (
  SELECT * FROM column_checks
  UNION ALL
  SELECT 'Foundation table: public.driver_vehicle_assignments', 'ordinary or partitioned table',
    coalesce((SELECT c.relkind::text FROM pg_catalog.pg_class AS c WHERE c.oid = pg_catalog.to_regclass('public.driver_vehicle_assignments')), 'MISSING'),
    EXISTS (SELECT 1 FROM pg_catalog.pg_class AS c WHERE c.oid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND c.relkind IN ('r', 'p'))
  UNION ALL
  SELECT 'Foundation table: public.drivers', 'ordinary or partitioned table',
    coalesce((SELECT c.relkind::text FROM pg_catalog.pg_class AS c WHERE c.oid = pg_catalog.to_regclass('public.drivers')), 'MISSING'),
    EXISTS (SELECT 1 FROM pg_catalog.pg_class AS c WHERE c.oid = pg_catalog.to_regclass('public.drivers') AND c.relkind IN ('r', 'p'))
  UNION ALL
  SELECT 'Auth relation: auth.users', 'ordinary or partitioned table',
    coalesce((SELECT c.relkind::text FROM pg_catalog.pg_class AS c WHERE c.oid = pg_catalog.to_regclass('auth.users')), 'MISSING'),
    EXISTS (SELECT 1 FROM pg_catalog.pg_class AS c WHERE c.oid = pg_catalog.to_regclass('auth.users') AND c.relkind IN ('r', 'p'))
  UNION ALL
  SELECT 'Auth helper: auth.uid()', 'returns uuid', coalesce((SELECT pg_catalog.format_type(p.prorettype, NULL) FROM pg_catalog.pg_proc AS p WHERE p.oid = pg_catalog.to_regprocedure('auth.uid()')), 'MISSING'), coalesce((SELECT p.prorettype = pg_catalog.to_regtype('pg_catalog.uuid') FROM pg_catalog.pg_proc AS p WHERE p.oid = pg_catalog.to_regprocedure('auth.uid()')), false)
  UNION ALL
  SELECT 'Tenant helper: public.current_user_adda_id()', 'returns uuid', coalesce((SELECT pg_catalog.format_type(p.prorettype, NULL) FROM pg_catalog.pg_proc AS p WHERE p.oid = pg_catalog.to_regprocedure('public.current_user_adda_id()')), 'MISSING'), coalesce((SELECT p.prorettype = pg_catalog.to_regtype('pg_catalog.uuid') FROM pg_catalog.pg_proc AS p WHERE p.oid = pg_catalog.to_regprocedure('public.current_user_adda_id()')), false)
  UNION ALL
  SELECT 'Role helper for admin-only assignment actions: public.current_user_role()', 'returns text', coalesce((SELECT pg_catalog.format_type(p.prorettype, NULL) FROM pg_catalog.pg_proc AS p WHERE p.oid = pg_catalog.to_regprocedure('public.current_user_role()')), 'MISSING'), coalesce((SELECT p.prorettype = pg_catalog.to_regtype('pg_catalog.text') FROM pg_catalog.pg_proc AS p WHERE p.oid = pg_catalog.to_regprocedure('public.current_user_role()')), false)
  UNION ALL
  SELECT 'Authorization helper: public.is_super_admin()', 'returns boolean', coalesce((SELECT pg_catalog.format_type(p.prorettype, NULL) FROM pg_catalog.pg_proc AS p WHERE p.oid = pg_catalog.to_regprocedure('public.is_super_admin()')), 'MISSING'), coalesce((SELECT p.prorettype = pg_catalog.to_regtype('pg_catalog.bool') FROM pg_catalog.pg_proc AS p WHERE p.oid = pg_catalog.to_regprocedure('public.is_super_admin()')), false)
  UNION ALL
  SELECT 'Unique key: public.drivers(id, adda_id)', 'valid, non-partial unique index',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_catalog.pg_index AS i
      WHERE i.indrelid = pg_catalog.to_regclass('public.drivers')
        AND i.indisunique AND i.indisvalid AND i.indisready
        AND i.indpred IS NULL AND i.indexprs IS NULL AND i.indnkeyatts = 2
        AND i.indkey[0] = (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('public.drivers') AND a.attname = 'id' AND NOT a.attisdropped)
        AND i.indkey[1] = (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('public.drivers') AND a.attname = 'adda_id' AND NOT a.attisdropped)
    ) THEN 'FOUND' ELSE 'MISSING' END,
    EXISTS (
      SELECT 1 FROM pg_catalog.pg_index AS i
      WHERE i.indrelid = pg_catalog.to_regclass('public.drivers')
        AND i.indisunique AND i.indisvalid AND i.indisready
        AND i.indpred IS NULL AND i.indexprs IS NULL AND i.indnkeyatts = 2
        AND i.indkey[0] = (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('public.drivers') AND a.attname = 'id' AND NOT a.attisdropped)
        AND i.indkey[1] = (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('public.drivers') AND a.attname = 'adda_id' AND NOT a.attisdropped)
    )
  UNION ALL
  SELECT 'Unique key: public.driver_vehicle_assignments(id)', 'valid unique key',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_catalog.pg_index AS i
      WHERE i.indrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments')
        AND i.indisunique AND i.indisvalid AND i.indisready
        AND i.indpred IS NULL AND i.indexprs IS NULL AND i.indnkeyatts = 1
        AND i.indkey[0] = (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND a.attname = 'id' AND NOT a.attisdropped)
    ) THEN 'FOUND' ELSE 'MISSING' END,
    EXISTS (
      SELECT 1 FROM pg_catalog.pg_index AS i
      WHERE i.indrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments')
        AND i.indisunique AND i.indisvalid AND i.indisready
        AND i.indpred IS NULL AND i.indexprs IS NULL AND i.indnkeyatts = 1
        AND i.indkey[0] = (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND a.attname = 'id' AND NOT a.attisdropped)
    )
  UNION ALL
  SELECT 'Unique key: auth.users(id)', 'valid unique key',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_catalog.pg_index AS i
      WHERE i.indrelid = pg_catalog.to_regclass('auth.users')
        AND i.indisunique AND i.indisvalid AND i.indisready
        AND i.indpred IS NULL AND i.indexprs IS NULL AND i.indnkeyatts = 1
        AND i.indkey[0] = (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('auth.users') AND a.attname = 'id' AND NOT a.attisdropped)
    ) THEN 'FOUND' ELSE 'MISSING' END,
    EXISTS (
      SELECT 1 FROM pg_catalog.pg_index AS i
      WHERE i.indrelid = pg_catalog.to_regclass('auth.users')
        AND i.indisunique AND i.indisvalid AND i.indisready
        AND i.indpred IS NULL AND i.indexprs IS NULL AND i.indnkeyatts = 1
        AND i.indkey[0] = (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('auth.users') AND a.attname = 'id' AND NOT a.attisdropped)
    )
  UNION ALL
  SELECT 'Existing FK: assignment driver/Adda', 'validated driver_id,adda_id -> drivers(id,adda_id)',
    coalesce((SELECT c.conname::text FROM pg_catalog.pg_constraint AS c WHERE c.conrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND c.conname = 'driver_vehicle_assignments_driver_adda_fkey' AND c.contype = 'f'), 'MISSING'),
    EXISTS (
      SELECT 1
      FROM pg_catalog.pg_constraint AS c
      WHERE c.conrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments')
        AND c.conname = 'driver_vehicle_assignments_driver_adda_fkey'
        AND c.contype = 'f' AND c.convalidated
        AND c.confupdtype = 'a' AND c.confdeltype = 'r'
        AND c.confrelid = pg_catalog.to_regclass('public.drivers')
        AND c.conkey = ARRAY[
          (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = c.conrelid AND a.attname = 'driver_id' AND NOT a.attisdropped),
          (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = c.conrelid AND a.attname = 'adda_id' AND NOT a.attisdropped)
        ]::smallint[]
        AND c.confkey = ARRAY[
          (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = c.confrelid AND a.attname = 'id' AND NOT a.attisdropped),
          (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = c.confrelid AND a.attname = 'adda_id' AND NOT a.attisdropped)
        ]::smallint[]
    )
  UNION ALL
  SELECT 'Existing FK: assignment vehicle/Adda', 'validated vehicle_id,adda_id -> vehicles(id,adda_id)',
    coalesce((SELECT c.conname::text FROM pg_catalog.pg_constraint AS c WHERE c.conrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND c.conname = 'driver_vehicle_assignments_vehicle_adda_fkey' AND c.contype = 'f'), 'MISSING'),
    EXISTS (
      SELECT 1
      FROM pg_catalog.pg_constraint AS c
      WHERE c.conrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments')
        AND c.conname = 'driver_vehicle_assignments_vehicle_adda_fkey'
        AND c.contype = 'f' AND c.convalidated
        AND c.confupdtype = 'a' AND c.confdeltype = 'r'
        AND c.confrelid = pg_catalog.to_regclass('public.vehicles')
        AND c.conkey = ARRAY[
          (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = c.conrelid AND a.attname = 'vehicle_id' AND NOT a.attisdropped),
          (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = c.conrelid AND a.attname = 'adda_id' AND NOT a.attisdropped)
        ]::smallint[]
        AND c.confkey = ARRAY[
          (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = c.confrelid AND a.attname = 'id' AND NOT a.attisdropped),
          (SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = c.confrelid AND a.attname = 'adda_id' AND NOT a.attisdropped)
        ]::smallint[]
    )
  UNION ALL
  SELECT 'Existing FK: assignment Adda', 'validated adda_id -> addas(id)',
    coalesce((SELECT c.conname::text FROM pg_catalog.pg_constraint AS c WHERE c.conrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND c.conname = 'driver_vehicle_assignments_adda_fkey' AND c.contype = 'f'), 'MISSING'),
    EXISTS (
      SELECT 1
      FROM pg_catalog.pg_constraint AS c
      WHERE c.conrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments')
        AND c.conname = 'driver_vehicle_assignments_adda_fkey'
        AND c.contype = 'f' AND c.convalidated
        AND c.confupdtype = 'a' AND c.confdeltype = 'r'
        AND c.confrelid = pg_catalog.to_regclass('public.addas')
        AND c.conkey = ARRAY[(SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = c.conrelid AND a.attname = 'adda_id' AND NOT a.attisdropped)]::smallint[]
        AND c.confkey = ARRAY[(SELECT a.attnum FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = c.confrelid AND a.attname = 'id' AND NOT a.attisdropped)]::smallint[]
    )
  UNION ALL
  SELECT 'Existing assignment date-range constraint', 'present',
    coalesce((SELECT c.conname::text FROM pg_catalog.pg_constraint AS c WHERE c.conrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND c.conname = 'driver_vehicle_assignments_date_range_check' AND c.contype = 'c'), 'MISSING'),
    EXISTS (SELECT 1 FROM pg_catalog.pg_constraint AS c WHERE c.conrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND c.conname = 'driver_vehicle_assignments_date_range_check' AND c.contype = 'c')
  UNION ALL
  SELECT 'Existing current-assignment index', 'valid unique partial index',
    coalesce((SELECT i.indexrelid::regclass::text FROM pg_catalog.pg_index AS i JOIN pg_catalog.pg_class AS ix ON ix.oid = i.indexrelid WHERE i.indrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND ix.relname = 'driver_vehicle_assignments_one_current_uidx' AND i.indisunique AND i.indisvalid AND i.indisready AND i.indpred IS NOT NULL), 'MISSING'),
    EXISTS (SELECT 1 FROM pg_catalog.pg_index AS i JOIN pg_catalog.pg_class AS ix ON ix.oid = i.indexrelid WHERE i.indrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND ix.relname = 'driver_vehicle_assignments_one_current_uidx' AND i.indisunique AND i.indisvalid AND i.indisready AND i.indpred IS NOT NULL)
  UNION ALL
  SELECT 'Existing assignment validation trigger', 'attached and enabled',
    coalesce((SELECT t.tgenabled::text FROM pg_catalog.pg_trigger AS t WHERE t.tgrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND t.tgname = 'driver_vehicle_assignments_validate' AND NOT t.tgisinternal), 'MISSING'),
    EXISTS (SELECT 1 FROM pg_catalog.pg_trigger AS t WHERE t.tgrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND t.tgname = 'driver_vehicle_assignments_validate' AND NOT t.tgisinternal AND t.tgenabled <> 'D')
  UNION ALL
  SELECT 'Existing assignment RLS', 'enabled', coalesce((SELECT c.relrowsecurity::text FROM pg_catalog.pg_class AS c WHERE c.oid = pg_catalog.to_regclass('public.driver_vehicle_assignments')), 'MISSING'), coalesce((SELECT c.relrowsecurity FROM pg_catalog.pg_class AS c WHERE c.oid = pg_catalog.to_regclass('public.driver_vehicle_assignments')), false)
  UNION ALL
  SELECT 'Existing assignment SELECT grant', 'authenticated can select',
    CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated')
      AND pg_catalog.to_regclass('public.driver_vehicle_assignments') IS NOT NULL
      AND pg_catalog.has_table_privilege('authenticated', pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'SELECT') THEN 'YES' ELSE 'NO' END,
    CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated')
      AND pg_catalog.to_regclass('public.driver_vehicle_assignments') IS NOT NULL
      THEN pg_catalog.has_table_privilege('authenticated', pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'SELECT') ELSE false END
  UNION ALL
  SELECT 'Existing assignment direct DML grants', 'authenticated has no INSERT/UPDATE/DELETE',
    CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated')
      AND pg_catalog.to_regclass('public.driver_vehicle_assignments') IS NOT NULL
      THEN pg_catalog.format('INSERT=%s UPDATE=%s DELETE=%s',
        pg_catalog.has_table_privilege('authenticated', pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'INSERT'),
        pg_catalog.has_table_privilege('authenticated', pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'UPDATE'),
        pg_catalog.has_table_privilege('authenticated', pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'DELETE'))
      ELSE 'unavailable (role or table missing)' END,
    CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated')
      AND pg_catalog.to_regclass('public.driver_vehicle_assignments') IS NOT NULL
      THEN NOT pg_catalog.has_table_privilege('authenticated', pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'INSERT')
        AND NOT pg_catalog.has_table_privilege('authenticated', pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'UPDATE')
        AND NOT pg_catalog.has_table_privilege('authenticated', pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'DELETE')
      ELSE false END
  UNION ALL
  SELECT 'Required role: postgres', 'exists', CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'postgres') THEN 'FOUND' ELSE 'MISSING' END, EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'postgres')
  UNION ALL
  SELECT 'Required role: service_role', 'exists', CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'service_role') THEN 'FOUND' ELSE 'MISSING' END, EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'service_role')
  UNION ALL
  SELECT 'Required role: authenticated', 'exists', CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated') THEN 'FOUND' ELSE 'MISSING' END, EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated')
  UNION ALL
  SELECT 'Required role: anon', 'exists', CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon') THEN 'FOUND' ELSE 'MISSING' END, EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon')
  UNION ALL
  SELECT 'Execution role: public schema CREATE', 'allowed', pg_catalog.has_schema_privilege(current_user, 'public', 'CREATE')::text, pg_catalog.has_schema_privilege(current_user, 'public', 'CREATE')
  UNION ALL
  SELECT 'Execution role: auth schema USAGE', 'allowed', pg_catalog.has_schema_privilege(current_user, 'auth', 'USAGE')::text, pg_catalog.has_schema_privilege(current_user, 'auth', 'USAGE')
  UNION ALL
  SELECT 'SECURITY DEFINER owner: postgres can access required tables', 'SELECT/UPDATE drivers and assignments; new table ownership or superuser',
    CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_roles AS r WHERE r.rolname = 'postgres' AND r.rolsuper)
       OR (current_user = 'postgres'
         AND pg_catalog.has_table_privilege('postgres', pg_catalog.to_regclass('public.drivers'), 'SELECT')
         AND pg_catalog.has_table_privilege('postgres', pg_catalog.to_regclass('public.drivers'), 'UPDATE')
         AND pg_catalog.has_table_privilege('postgres', pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'SELECT')
         AND pg_catalog.has_table_privilege('postgres', pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'UPDATE'))
      THEN 'allowed' ELSE 'missing owner/table access' END,
    EXISTS (SELECT 1 FROM pg_catalog.pg_roles AS r WHERE r.rolname = 'postgres' AND r.rolsuper)
      OR (current_user = 'postgres'
        AND pg_catalog.has_table_privilege('postgres', pg_catalog.to_regclass('public.drivers'), 'SELECT')
        AND pg_catalog.has_table_privilege('postgres', pg_catalog.to_regclass('public.drivers'), 'UPDATE')
        AND pg_catalog.has_table_privilege('postgres', pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'SELECT')
        AND pg_catalog.has_table_privilege('postgres', pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'UPDATE'))
  UNION ALL
  SELECT 'SECURITY DEFINER owner: postgres can execute authorization helpers', 'auth.uid and three public authorization helpers',
    CASE WHEN coalesce(pg_catalog.has_function_privilege('postgres', pg_catalog.to_regprocedure('auth.uid()'), 'EXECUTE'), false)
       AND coalesce(pg_catalog.has_function_privilege('postgres', pg_catalog.to_regprocedure('public.current_user_adda_id()'), 'EXECUTE'), false)
       AND coalesce(pg_catalog.has_function_privilege('postgres', pg_catalog.to_regprocedure('public.current_user_role()'), 'EXECUTE'), false)
       AND coalesce(pg_catalog.has_function_privilege('postgres', pg_catalog.to_regprocedure('public.is_super_admin()'), 'EXECUTE'), false)
      THEN 'allowed' ELSE 'missing helper EXECUTE' END,
    coalesce(pg_catalog.has_function_privilege('postgres', pg_catalog.to_regprocedure('auth.uid()'), 'EXECUTE'), false)
      AND coalesce(pg_catalog.has_function_privilege('postgres', pg_catalog.to_regprocedure('public.current_user_adda_id()'), 'EXECUTE'), false)
      AND coalesce(pg_catalog.has_function_privilege('postgres', pg_catalog.to_regprocedure('public.current_user_role()'), 'EXECUTE'), false)
      AND coalesce(pg_catalog.has_function_privilege('postgres', pg_catalog.to_regprocedure('public.is_super_admin()'), 'EXECUTE'), false)
  UNION ALL
  SELECT 'Execution role: owns assignment table', 'owner, member, or superuser',
    CASE WHEN coalesce((SELECT r.rolsuper FROM pg_catalog.pg_roles AS r WHERE r.rolname = current_user), false) THEN 'superuser'
      WHEN coalesce((SELECT pg_catalog.pg_has_role(current_user, c.relowner, 'MEMBER') FROM pg_catalog.pg_class AS c WHERE c.oid = pg_catalog.to_regclass('public.driver_vehicle_assignments')), false) THEN 'owner/member'
      ELSE 'not owner/member' END,
    (coalesce((SELECT r.rolsuper FROM pg_catalog.pg_roles AS r WHERE r.rolname = current_user), false)
      OR coalesce((SELECT pg_catalog.pg_has_role(current_user, c.relowner, 'MEMBER') FROM pg_catalog.pg_class AS c WHERE c.oid = pg_catalog.to_regclass('public.driver_vehicle_assignments')), false)
    )
  UNION ALL
  SELECT 'Execution role: REFERENCES on FK targets', 'drivers, assignments, auth.users',
    CASE WHEN pg_catalog.to_regclass('public.drivers') IS NOT NULL
       AND pg_catalog.to_regclass('public.driver_vehicle_assignments') IS NOT NULL
       AND pg_catalog.to_regclass('auth.users') IS NOT NULL
       AND pg_catalog.has_table_privilege(current_user, pg_catalog.to_regclass('public.drivers'), 'REFERENCES')
       AND pg_catalog.has_table_privilege(current_user, pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'REFERENCES')
       AND pg_catalog.has_table_privilege(current_user, pg_catalog.to_regclass('auth.users'), 'REFERENCES')
      THEN 'allowed' ELSE 'missing on one or more targets' END,
    pg_catalog.to_regclass('public.drivers') IS NOT NULL
      AND pg_catalog.to_regclass('public.driver_vehicle_assignments') IS NOT NULL
      AND pg_catalog.to_regclass('auth.users') IS NOT NULL
      AND pg_catalog.has_table_privilege(current_user, pg_catalog.to_regclass('public.drivers'), 'REFERENCES')
      AND pg_catalog.has_table_privilege(current_user, pg_catalog.to_regclass('public.driver_vehicle_assignments'), 'REFERENCES')
      AND pg_catalog.has_table_privilege(current_user, pg_catalog.to_regclass('auth.users'), 'REFERENCES')
  UNION ALL
  SELECT 'Execution role: can assign function owner postgres', 'allowed',
    CASE
      WHEN current_user = 'postgres' THEN 'YES'
      WHEN coalesce((SELECT r.rolsuper FROM pg_catalog.pg_roles AS r WHERE r.rolname = current_user), false) THEN 'YES (superuser)'
      WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'postgres') THEN CASE WHEN pg_catalog.pg_has_role(current_user, 'postgres', 'MEMBER') THEN 'YES (member)' ELSE 'NO' END
      ELSE 'NO'
    END,
    current_user = 'postgres'
      OR coalesce((SELECT r.rolsuper FROM pg_catalog.pg_roles AS r WHERE r.rolname = current_user), false)
      OR (CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'postgres') THEN pg_catalog.pg_has_role(current_user, 'postgres', 'MEMBER') ELSE false END)
  UNION ALL
  SELECT 'Target table: public.driver_leave_history', 'must not already exist', coalesce(pg_catalog.to_regclass('public.driver_leave_history')::text, 'ABSENT'), pg_catalog.to_regclass('public.driver_leave_history') IS NULL
  UNION ALL
  SELECT 'Legacy/conflict table: public.driver_leave_status', 'must be absent', coalesce(pg_catalog.to_regclass('public.driver_leave_status')::text, 'ABSENT'), pg_catalog.to_regclass('public.driver_leave_status') IS NULL
  UNION ALL
  SELECT 'Target column: driver_vehicle_assignments.closure_action', 'must not already exist', CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND a.attname = 'closure_action' AND a.attnum > 0 AND NOT a.attisdropped) THEN 'EXISTS' ELSE 'ABSENT' END, NOT EXISTS (SELECT 1 FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND a.attname = 'closure_action' AND a.attnum > 0 AND NOT a.attisdropped)
  UNION ALL
  SELECT 'Target column: driver_vehicle_assignments.closure_effective_date', 'must not already exist', CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND a.attname = 'closure_effective_date' AND a.attnum > 0 AND NOT a.attisdropped) THEN 'EXISTS' ELSE 'ABSENT' END, NOT EXISTS (SELECT 1 FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND a.attname = 'closure_effective_date' AND a.attnum > 0 AND NOT a.attisdropped)
  UNION ALL
  SELECT 'Target column: driver_vehicle_assignments.closure_actor_id', 'must not already exist', CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND a.attname = 'closure_actor_id' AND a.attnum > 0 AND NOT a.attisdropped) THEN 'EXISTS' ELSE 'ABSENT' END, NOT EXISTS (SELECT 1 FROM pg_catalog.pg_attribute AS a WHERE a.attrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND a.attname = 'closure_actor_id' AND a.attnum > 0 AND NOT a.attisdropped)
  UNION ALL
  SELECT 'Target constraint: driver_vehicle_assignments_closure_action_check', 'must not already exist', CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_constraint AS c WHERE c.conrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND c.conname = 'driver_vehicle_assignments_closure_action_check') THEN 'EXISTS' ELSE 'ABSENT' END, NOT EXISTS (SELECT 1 FROM pg_catalog.pg_constraint AS c WHERE c.conrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND c.conname = 'driver_vehicle_assignments_closure_action_check')
  UNION ALL
  SELECT 'Target history active-unique index name: public.driver_leave_history_one_active_uidx', 'must not already exist', CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_class AS c JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relname = 'driver_leave_history_one_active_uidx') THEN 'EXISTS' ELSE 'ABSENT' END, NOT EXISTS (SELECT 1 FROM pg_catalog.pg_class AS c JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relname = 'driver_leave_history_one_active_uidx')
  UNION ALL
  SELECT 'Target history Adda/date index name: public.driver_leave_history_adda_idx', 'must not already exist', CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_class AS c JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relname = 'driver_leave_history_adda_idx') THEN 'EXISTS' ELSE 'ABSENT' END, NOT EXISTS (SELECT 1 FROM pg_catalog.pg_class AS c JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relname = 'driver_leave_history_adda_idx')
  UNION ALL
  SELECT 'Target history RLS policy name: driver_leave_history_select', 'must not already exist on target table', CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_policy AS p JOIN pg_catalog.pg_class AS c ON c.oid = p.polrelid JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relname = 'driver_leave_history' AND p.polname = 'driver_leave_history_select') THEN 'EXISTS' ELSE 'ABSENT' END, NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policy AS p JOIN pg_catalog.pg_class AS c ON c.oid = p.polrelid JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relname = 'driver_leave_history' AND p.polname = 'driver_leave_history_select')
  UNION ALL
  SELECT 'Target history return constraint name: driver_leave_history_return_check', 'must not already exist on target table', CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_constraint AS c WHERE c.conrelid = pg_catalog.to_regclass('public.driver_leave_history') AND c.conname = 'driver_leave_history_return_check') THEN 'EXISTS' ELSE 'ABSENT' END, NOT EXISTS (SELECT 1 FROM pg_catalog.pg_constraint AS c WHERE c.conrelid = pg_catalog.to_regclass('public.driver_leave_history') AND c.conname = 'driver_leave_history_return_check')
  UNION ALL
  SELECT 'Target trigger: driver_vehicle_assignments_block_on_leave', 'must not already exist', CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_trigger AS t WHERE t.tgrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND t.tgname = 'driver_vehicle_assignments_block_on_leave' AND NOT t.tgisinternal) THEN 'EXISTS' ELSE 'ABSENT' END, NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger AS t WHERE t.tgrelid = pg_catalog.to_regclass('public.driver_vehicle_assignments') AND t.tgname = 'driver_vehicle_assignments_block_on_leave' AND NOT t.tgisinternal)
  UNION ALL
  SELECT 'Target routine: manage_driver_assignment_action(uuid,text,date,text,text)', 'must not already exist', coalesce(pg_catalog.to_regprocedure('public.manage_driver_assignment_action(uuid,text,date,text,text)')::text, 'ABSENT'), pg_catalog.to_regprocedure('public.manage_driver_assignment_action(uuid,text,date,text,text)') IS NULL
  UNION ALL
  SELECT 'Target trigger routine: ut_prevent_driver_assignment_while_on_leave()', 'must not already exist', coalesce(pg_catalog.to_regprocedure('public.ut_prevent_driver_assignment_while_on_leave()')::text, 'ABSENT'), pg_catalog.to_regprocedure('public.ut_prevent_driver_assignment_while_on_leave()') IS NULL
),
output AS (
  SELECT check_name, expected, actual, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS result, 0 AS sort_order
  FROM checks
  UNION ALL
  SELECT 'OVERALL', 'All prerequisites pass and all target names are clear',
    pg_catalog.format('failed_checks=%s', count(*) FILTER (WHERE passed IS DISTINCT FROM true)),
    CASE WHEN count(*) FILTER (WHERE passed IS DISTINCT FROM true) = 0 THEN 'PASS' ELSE 'FAIL' END,
    1
  FROM checks
)
SELECT check_name, expected, actual, result
FROM output
ORDER BY sort_order, check_name;
