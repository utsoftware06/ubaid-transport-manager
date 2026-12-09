-- READ ONLY evidence check for the 17 reviewed SECURITY DEFINER routines
-- plus create_audit_log(), against the 2026-11-03 09:08 schema-only snapshot.
-- Exposes hashes and catalog metadata only; no function bodies or row data.
-- Baseline body hashes use the exact bytes between the matching dollar-quote
-- delimiters. Preserve mixed CRLF/LF and boundary newlines; do not normalize.
WITH expected_routines(
  signature, body_md5, language_name, return_type, volatility,
  search_path_setting, expected_authenticated_execute
) AS (
  VALUES
    ('public.create_audit_log()'::text, 'e6e7842b423f7aad9d2f9613e5fa94c8'::text, 'plpgsql'::text, 'trigger'::text, 'v'::text, 'search_path=public, auth, pg_temp'::text, false),
    ('public.current_user_adda_id()'::text, 'ff0ef680217a48e90f65c80d6dffdee1'::text, 'sql'::text, 'uuid'::text, 's'::text, 'search_path=pg_catalog, public'::text, true),
    ('public.current_user_role()'::text, '415ba9bbfc7aa0abaec7ae05c21be601'::text, 'sql'::text, 'text'::text, 's'::text, 'search_path=pg_catalog, public'::text, true),
    ('public.delete_oil_external_sale(uuid)'::text, '3fa7adda15fc8cd6c993b31edcdddca1'::text, 'plpgsql'::text, 'void'::text, 'v'::text, 'search_path=public, pg_temp'::text, true),
    ('public.delete_oil_purchase(uuid)'::text, 'c0ae289954243a876c2bb75f516da046'::text, 'plpgsql'::text, 'void'::text, 'v'::text, 'search_path=public, pg_temp'::text, true),
    ('public.delete_oil_supplier_payment(bigint)'::text, 'abf53fdcdc0f0399ebe47e1a23c8f8af'::text, 'plpgsql'::text, 'void'::text, 'v'::text, 'search_path=public, pg_temp'::text, true),
    ('public.delete_oil_vehicle_entry(uuid)'::text, '3380cf30c60393ac7dc37049167ec802'::text, 'plpgsql'::text, 'void'::text, 'v'::text, 'search_path=public, pg_temp'::text, true),
    ('public.delete_tyre_shop_payment(bigint)'::text, 'fd02d8bdd49536e1e5a81741b793e1fb'::text, 'plpgsql'::text, 'void'::text, 'v'::text, 'search_path=public, pg_temp'::text, true),
    ('public.delete_vehicle_tyre_entry(uuid)'::text, '688f94591377a83f886f069b3f9fda72'::text, 'plpgsql'::text, 'void'::text, 'v'::text, 'search_path=public, pg_temp'::text, true),
    ('public.delete_workshop_payment(bigint)'::text, 'a5e8f6a8b1478f28a954e3c605e86b95'::text, 'plpgsql'::text, 'void'::text, 'v'::text, 'search_path=public, pg_temp'::text, true),
    ('public.is_super_admin()'::text, '8902f8dd85936394e6615191bdca15e3'::text, 'sql'::text, 'boolean'::text, 's'::text, 'search_path=pg_catalog, public'::text, true),
    ('public.save_oil_external_sale(uuid,date,uuid,text,uuid,text,text,numeric,numeric,numeric,text,text)'::text, '85d114db3390d4d8600fd59499a23722'::text, 'plpgsql'::text, 'uuid'::text, 'v'::text, 'search_path=public, pg_temp'::text, true),
    ('public.save_oil_vehicle_entry(uuid,date,uuid,text,uuid,uuid,numeric,numeric,text,bigint,date,text)'::text, 'e8cfb63380f393c75986526d61f9844e'::text, 'plpgsql'::text, 'uuid'::text, 'v'::text, 'search_path=public, pg_temp'::text, true),
    ('public.ut_prepare_oil_supplier_source_mutation()'::text, '11362b4ce7163ffbd6a37524158c017b'::text, 'plpgsql'::text, 'trigger'::text, 'v'::text, 'search_path=public, pg_temp'::text, false),
    ('public.ut_sync_oil_supplier_source_bill()'::text, '7604a240a7c1d305e272439a10e0e07d'::text, 'plpgsql'::text, 'trigger'::text, 'v'::text, 'search_path=public, pg_temp'::text, false),
    ('public.ut_sync_tyre_shop_source_bill()'::text, '998f3083cf239742335088a3c95d9bff'::text, 'plpgsql'::text, 'trigger'::text, 'v'::text, 'search_path=public, pg_temp'::text, false),
    ('public.ut_tyre_authorize_adda(uuid)'::text, '321520aa88da808e42d92247c9185703'::text, 'plpgsql'::text, 'void'::text, 'v'::text, 'search_path=public, pg_temp'::text, false),
    ('public.ut_validate_petrol_pump_payment_tenant(uuid)'::text, '1dcc2293aaa87078db431e9a011c2b77'::text, 'plpgsql'::text, 'uuid'::text, 'v'::text, 'search_path=public, pg_temp'::text, false)
), role_ids AS (
  SELECT
    (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = 'anon') AS anon_oid,
    (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = 'authenticated') AS authenticated_oid,
    (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = 'service_role') AS service_role_oid
), routine_state AS (
  SELECT e.*,
    pg_catalog.to_regprocedure(e.signature)::oid AS routine_oid,
    CASE WHEN p.oid IS NOT NULL THEN pg_catalog.md5(p.prosrc) END AS current_body_md5,
    p.proconfig,
    p.prosecdef,
    p.provolatile::text AS current_volatility,
    pg_catalog.pg_get_function_result(p.oid) AS current_return_type,
    language_row.lanname AS current_language,
    pg_catalog.pg_get_userbyid(p.proowner) AS current_owner,
    p.prokind::text AS current_kind,
    COALESCE(acl.public_execute, false) AS public_execute,
    COALESCE(pg_catalog.has_function_privilege(role_ids.anon_oid, p.oid, 'EXECUTE'), false) AS anon_execute,
    COALESCE(pg_catalog.has_function_privilege(role_ids.authenticated_oid, p.oid, 'EXECUTE'), false) AS authenticated_execute,
    COALESCE(pg_catalog.has_function_privilege(role_ids.service_role_oid, p.oid, 'EXECUTE'), false) AS service_role_execute
  FROM expected_routines AS e
  LEFT JOIN pg_catalog.pg_proc AS p ON p.oid = pg_catalog.to_regprocedure(e.signature)::oid
  LEFT JOIN pg_catalog.pg_language AS language_row ON language_row.oid = p.prolang
  CROSS JOIN role_ids
  LEFT JOIN LATERAL (
    SELECT pg_catalog.bool_or(acl_row.grantee = 0 AND acl_row.privilege_type = 'EXECUTE') AS public_execute
    FROM pg_catalog.aclexplode(COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))) AS acl_row
  ) AS acl ON true
), routine_checks AS (
  SELECT
    'ROUTINE_PARITY'::text AS report_section,
    state.signature::text AS object_name,
    pg_catalog.jsonb_build_object(
      'baseline_body_md5', state.body_md5,
      'owner', 'postgres', 'security_definer', true,
      'language', state.language_name, 'return_type', state.return_type,
      'volatility', state.volatility, 'search_path', state.search_path_setting,
      'anon_execute', false, 'PUBLIC_execute', false,
      'authenticated_execute', state.expected_authenticated_execute,
      'service_role_execute', true
    )::text AS expected,
    pg_catalog.jsonb_build_object(
      'exists', state.routine_oid IS NOT NULL,
      'current_body_md5', state.current_body_md5,
      'owner', state.current_owner, 'security_definer', state.prosecdef,
      'language', state.current_language, 'return_type', state.current_return_type,
      'volatility', state.current_volatility, 'proconfig', state.proconfig,
      'anon_execute', state.anon_execute, 'PUBLIC_execute', state.public_execute,
      'authenticated_execute', state.authenticated_execute,
      'service_role_execute', state.service_role_execute
    )::text AS actual,
    CASE WHEN state.routine_oid IS NOT NULL
      AND state.current_body_md5 IS NOT DISTINCT FROM state.body_md5
      AND state.current_owner = 'postgres'
      AND state.prosecdef IS TRUE
      AND state.current_language IS NOT DISTINCT FROM state.language_name
      AND state.current_return_type IS NOT DISTINCT FROM state.return_type
      AND state.current_volatility IS NOT DISTINCT FROM state.volatility
      AND state.proconfig IS NOT DISTINCT FROM ARRAY[state.search_path_setting]::text[]
      AND state.anon_execute IS FALSE
      AND state.public_execute IS FALSE
      AND state.authenticated_execute IS NOT DISTINCT FROM state.expected_authenticated_execute
      AND state.service_role_execute IS TRUE
      AND state.current_kind = 'f'
      THEN 'PASS' ELSE 'FAIL' END::text AS result
  FROM routine_state AS state
), expected_triggers(signature, trigger_name, relation_name, trigger_type, enabled) AS (
  VALUES
    ('public.create_audit_log()'::text, 'addas_audit_log_trigger'::text, 'public.addas'::text, 29::integer, 'O'::text),
    ('public.create_audit_log()', 'bookings_audit_log_trigger', 'public.bookings', 29, 'O'),
    ('public.create_audit_log()', 'drivers_audit_log_trigger', 'public.drivers', 29, 'O'),
    ('public.create_audit_log()', 'expenses_audit_log_trigger', 'public.expenses', 29, 'O'),
    ('public.create_audit_log()', 'loadings_audit_log_trigger', 'public.loadings', 29, 'O'),
    ('public.create_audit_log()', 'trips_audit_log_trigger', 'public.trips', 29, 'O'),
    ('public.create_audit_log()', 'vehicle_documents_audit_log_trigger', 'public.vehicle_documents', 29, 'O'),
    ('public.create_audit_log()', 'vehicles_audit_log_trigger', 'public.vehicles', 29, 'O'),
    ('public.ut_prepare_oil_supplier_source_mutation()', 'oil_purchases_prepare_supplier_bill', 'public.oil_purchases', 31, 'O'),
    ('public.ut_prepare_oil_supplier_source_mutation()', 'oil_vehicle_entries_prepare_supplier_bill', 'public.oil_vehicle_entries', 31, 'O'),
    ('public.ut_sync_oil_supplier_source_bill()', 'oil_purchases_supplier_bill', 'public.oil_purchases', 29, 'O'),
    ('public.ut_sync_oil_supplier_source_bill()', 'oil_vehicle_entries_supplier_bill', 'public.oil_vehicle_entries', 29, 'O'),
    ('public.ut_sync_tyre_shop_source_bill()', 'tyre_vehicle_entries_shop_bill', 'public.tyre_vehicle_entries', 29, 'O')
), actual_triggers AS (
  SELECT
    state.signature,
    trigger_row.tgname AS trigger_name,
    namespace_row.nspname || '.' || relation_row.relname AS relation_name,
    trigger_row.tgtype::integer AS trigger_type,
    trigger_row.tgenabled::text AS enabled,
    trigger_row.tgisinternal AS is_internal
  FROM routine_state AS state
  JOIN pg_catalog.pg_trigger AS trigger_row ON trigger_row.tgfoid = state.routine_oid
  JOIN pg_catalog.pg_class AS relation_row ON relation_row.oid = trigger_row.tgrelid
  JOIN pg_catalog.pg_namespace AS namespace_row ON namespace_row.oid = relation_row.relnamespace
  WHERE NOT trigger_row.tgisinternal
), trigger_checks AS (
  SELECT
    'TRIGGER_ATTACHMENT'::text AS report_section,
    expected.signature || ':' || expected.trigger_name AS object_name,
    pg_catalog.jsonb_build_object(
      'relation', expected.relation_name, 'trigger_type', expected.trigger_type,
      'enabled', expected.enabled, 'internal', false
    )::text AS expected,
    COALESCE(pg_catalog.jsonb_build_object(
      'relation', actual.relation_name, 'trigger_type', actual.trigger_type,
      'enabled', actual.enabled, 'internal', actual.is_internal
    )::text, 'missing') AS actual,
    CASE WHEN actual.trigger_name IS NOT NULL
      AND actual.relation_name = expected.relation_name
      AND actual.trigger_type = expected.trigger_type
      AND actual.enabled = expected.enabled
      AND actual.is_internal IS FALSE
      THEN 'PASS' ELSE 'FAIL' END::text AS result
  FROM expected_triggers AS expected
  LEFT JOIN actual_triggers AS actual
    ON actual.signature = expected.signature
   AND actual.trigger_name = expected.trigger_name
   AND actual.relation_name = expected.relation_name
), unexpected_triggers AS (
  SELECT
    'UNEXPECTED_TRIGGER_ATTACHMENT'::text AS report_section,
    actual.signature || ':' || actual.trigger_name AS object_name,
    'no additional non-internal triggers attached to reviewed routines'::text AS expected,
    pg_catalog.jsonb_build_object(
      'relation', actual.relation_name, 'trigger_type', actual.trigger_type,
      'enabled', actual.enabled, 'internal', actual.is_internal
    )::text AS actual,
    'FAIL'::text AS result
  FROM actual_triggers AS actual
  WHERE NOT EXISTS (
    SELECT 1 FROM expected_triggers AS expected
    WHERE expected.signature = actual.signature
      AND expected.trigger_name = actual.trigger_name
      AND expected.relation_name = actual.relation_name
      AND expected.trigger_type = actual.trigger_type
      AND expected.enabled = actual.enabled
  )
), schema_targets(schema_name) AS (
  VALUES ('public'::text), ('auth'::text)
), schema_state AS (
  SELECT
    target.schema_name,
    namespace_row.oid,
    pg_catalog.pg_get_userbyid(namespace_row.nspowner) AS owner_name,
    COALESCE((
      SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'grantee', COALESCE(role_row.rolname, CASE WHEN acl_row.grantee = 0 THEN 'PUBLIC' END),
        'grantor', pg_catalog.pg_get_userbyid(acl_row.grantor),
        'privilege', acl_row.privilege_type,
        'grantable', acl_row.is_grantable
      ) ORDER BY acl_row.grantee, acl_row.privilege_type)
      FROM pg_catalog.aclexplode(COALESCE(namespace_row.nspacl, pg_catalog.acldefault('n', namespace_row.nspowner))) AS acl_row
      LEFT JOIN pg_catalog.pg_roles AS role_row ON role_row.oid = acl_row.grantee
      WHERE acl_row.privilege_type IN ('CREATE','USAGE')
    ), '[]'::jsonb) AS create_usage_acl,
    CASE WHEN namespace_row.oid IS NULL THEN NULL ELSE pg_catalog.has_schema_privilege(role_ids.anon_oid, namespace_row.oid, 'CREATE') END AS anon_create,
    CASE WHEN namespace_row.oid IS NULL THEN NULL ELSE pg_catalog.has_schema_privilege(role_ids.authenticated_oid, namespace_row.oid, 'CREATE') END AS authenticated_create,
    CASE WHEN namespace_row.oid IS NULL THEN NULL ELSE pg_catalog.has_schema_privilege(role_ids.service_role_oid, namespace_row.oid, 'CREATE') END AS service_role_create,
    COALESCE((
      SELECT pg_catalog.bool_or(acl_row.grantee = 0 AND acl_row.privilege_type = 'CREATE')
      FROM pg_catalog.aclexplode(COALESCE(namespace_row.nspacl, pg_catalog.acldefault('n', namespace_row.nspowner))) AS acl_row
    ), false) AS public_direct_create
  FROM schema_targets AS target
  LEFT JOIN pg_catalog.pg_namespace AS namespace_row ON namespace_row.nspname = target.schema_name
  CROSS JOIN role_ids
), database_state AS (
  SELECT
    database_row.datname,
    pg_catalog.pg_get_userbyid(database_row.datdba) AS owner_name,
    CASE WHEN role_ids.anon_oid IS NOT NULL THEN pg_catalog.has_database_privilege(role_ids.anon_oid, database_row.oid, 'TEMP') END AS anon_temp,
    CASE WHEN role_ids.authenticated_oid IS NOT NULL THEN pg_catalog.has_database_privilege(role_ids.authenticated_oid, database_row.oid, 'TEMP') END AS authenticated_temp,
    CASE WHEN role_ids.service_role_oid IS NOT NULL THEN pg_catalog.has_database_privilege(role_ids.service_role_oid, database_row.oid, 'TEMP') END AS service_role_temp,
    COALESCE((
      SELECT pg_catalog.bool_or(acl_row.grantee = 0 AND acl_row.privilege_type = 'TEMP')
      FROM pg_catalog.aclexplode(COALESCE(database_row.datacl, pg_catalog.acldefault('d', database_row.datdba))) AS acl_row
    ), false) AS public_direct_temp,
    COALESCE((
      SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'grantee', COALESCE(role_row.rolname, CASE WHEN acl_row.grantee = 0 THEN 'PUBLIC' END),
        'grantor', pg_catalog.pg_get_userbyid(acl_row.grantor),
        'privilege', acl_row.privilege_type,
        'grantable', acl_row.is_grantable
      ) ORDER BY acl_row.grantee, acl_row.privilege_type)
      FROM pg_catalog.aclexplode(COALESCE(database_row.datacl, pg_catalog.acldefault('d', database_row.datdba))) AS acl_row
      LEFT JOIN pg_catalog.pg_roles AS role_row ON role_row.oid = acl_row.grantee
      WHERE acl_row.privilege_type IN ('TEMP','CONNECT')
    ), '[]'::jsonb) AS temp_connect_acl
  FROM pg_catalog.pg_database AS database_row
  CROSS JOIN role_ids
  WHERE database_row.datname = pg_catalog.current_database()
), evidence_rows AS (
  SELECT report_section, object_name, expected, actual, result FROM routine_checks
  UNION ALL
  SELECT report_section, object_name, expected, actual, result FROM trigger_checks
  UNION ALL
  SELECT report_section, object_name, expected, actual, result FROM unexpected_triggers
  UNION ALL
  SELECT
    'SCHEMA_CREATE_PRIVILEGES'::text,
    COALESCE('schema.' || schema_name, '<schema missing>')::text,
    'current effective CREATE plus direct PUBLIC/role ACL; informational, compare to reviewed source'::text,
    pg_catalog.jsonb_build_object(
      'schema_exists', oid IS NOT NULL, 'owner', owner_name,
      'PUBLIC_direct_CREATE', public_direct_create,
      'anon_effective_CREATE', anon_create,
      'authenticated_effective_CREATE', authenticated_create,
      'service_role_effective_CREATE', service_role_create,
      'direct_CREATE_and_USAGE_ACL', create_usage_acl
    )::text,
    'INFO'::text
  FROM schema_state
  UNION ALL
  SELECT
    'DATABASE_TEMP_PRIVILEGES'::text,
    'database.' || datname,
    'current effective TEMP plus direct PUBLIC ACL; informational'::text,
    pg_catalog.jsonb_build_object(
      'owner', owner_name, 'PUBLIC_direct_TEMP', public_direct_temp,
      'anon_effective_TEMP', anon_temp,
      'authenticated_effective_TEMP', authenticated_temp,
      'service_role_effective_TEMP', service_role_temp,
      'direct_TEMP_and_CONNECT_ACL', temp_connect_acl
    )::text,
    'INFO'::text
  FROM database_state
), totals AS (
  SELECT pg_catalog.count(*) FILTER (WHERE result = 'FAIL')::bigint AS failed_checks
  FROM evidence_rows
)
SELECT report_section, object_name, expected, actual, result
FROM evidence_rows
UNION ALL
SELECT
  'OVERALL'::text,
  '<routine parity and expected trigger set>'::text,
  'failed_checks=0; schema/TEMP rows are informational'::text,
  pg_catalog.format('failed_checks=%s', failed_checks),
  CASE WHEN failed_checks = 0 THEN 'PASS' ELSE 'FAIL' END::text
FROM totals
ORDER BY report_section, object_name;
