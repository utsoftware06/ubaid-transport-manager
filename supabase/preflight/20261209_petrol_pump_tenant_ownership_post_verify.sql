-- READ ONLY: post-migration catalog and ownership verification.
-- Catalog checks do not replace authenticated runtime/RLS tests.
WITH
target AS (
  SELECT pg_catalog.to_regclass('public.petrol_pumps') AS pump_oid,
         pg_catalog.to_regclass('public.diesel_entries') AS diesel_oid,
         pg_catalog.to_regclass('public.petrol_pump_payments') AS payment_oid,
         pg_catalog.to_regclass('public.petrol_pump_payment_allocations') AS allocation_oid
),
function_acl AS (
  SELECT signature,expected_auth,expected_anon,expected_public,
         routine.oid,routine.prosecdef,routine.provolatile,routine.proconfig,
         routine.prosrc, routine.proowner,
         COALESCE(pg_catalog.has_function_privilege('authenticated',routine.oid,'EXECUTE'),false) AS auth_execute,
         COALESCE(pg_catalog.has_function_privilege('anon',routine.oid,'EXECUTE'),false) AS anon_execute,
         COALESCE(pg_catalog.has_function_privilege('service_role',routine.oid,'EXECUTE'),false) AS service_execute,
         EXISTS (
           SELECT 1 FROM pg_catalog.aclexplode(
             COALESCE(routine.proacl,pg_catalog.acldefault('f',routine.proowner))
           ) acl_row
           WHERE acl_row.grantee=0 AND acl_row.privilege_type='EXECUTE'
         ) AS public_execute
  FROM (VALUES
    ('public.ut_diesel_pump_source_adda(uuid)',false,false,false),
    ('public.ut_can_access_petrol_pump(uuid,boolean)',true,false,false),
    ('public.ut_can_manage_petrol_pump_adda(uuid)',true,false,false),
    ('public.ut_guard_petrol_pump_ownership()',false,false,false),
    ('public.ut_guard_diesel_petrol_pump_owner()',false,false,false),
    ('public.ut_phase6b_can_read_petrol_pump_payment(uuid)',true,false,false),
    ('public.ut_can_access_petrol_pump_payment_allocation(bigint,bigint)',true,false,false),
    ('public.ut_validate_petrol_pump_payment_tenant(uuid)',false,false,false),
    ('public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)',true,false,false),
    ('public.delete_petrol_pump_payment(bigint)',true,false,false)
  ) expected(signature,expected_auth,expected_anon,expected_public)
  LEFT JOIN pg_catalog.pg_proc routine
    ON routine.oid=pg_catalog.to_regprocedure(expected.signature)
),
checks AS (
  SELECT 'pump_adda_column_and_fk'::text AS check_name,
         EXISTS (
           SELECT 1 FROM pg_catalog.pg_attribute adda_col
           JOIN pg_catalog.pg_constraint fk
             ON fk.conrelid=adda_col.attrelid AND fk.contype='f'
            AND adda_col.attnum=ANY(fk.conkey)
           JOIN pg_catalog.pg_attribute adda_id
             ON adda_id.attrelid=fk.confrelid AND adda_id.attnum=ANY(fk.confkey)
           WHERE adda_col.attrelid=pg_catalog.to_regclass('public.petrol_pumps')
             AND adda_col.attname='adda_id' AND adda_col.atttypid='uuid'::pg_catalog.regtype
             AND NOT adda_col.attnotnull
             AND fk.conname='petrol_pumps_adda_id_fkey'
             AND fk.confrelid=pg_catalog.to_regclass('public.addas')
             AND adda_id.attname='id' AND fk.convalidated
             AND fk.confupdtype='r' AND fk.confdeltype='r'
         ) AS passed,
         'Nullable ownership preserves unproven legacy rows; validated FK restricts changes to saved Addas.'::text AS details
  UNION ALL
  SELECT 'adda_index_contract',
         EXISTS (
           SELECT 1 FROM pg_catalog.pg_index index_row
           JOIN pg_catalog.pg_class index_class ON index_class.oid=index_row.indexrelid
           WHERE index_row.indrelid=pg_catalog.to_regclass('public.petrol_pumps')
             AND index_class.relname='petrol_pumps_adda_pump_name_idx'
             AND index_row.indisvalid AND index_row.indisready AND NOT index_row.indisunique
             AND pg_catalog.pg_get_indexdef(index_row.indexrelid) ~* 'USING btree \(adda_id, pump_name, id\)'
         ),
         'Nonunique B-tree index on (adda_id, pump_name, id), valid and ready.'
  UNION ALL
  SELECT 'rls_enabled',
         (SELECT COALESCE(relrowsecurity AND NOT relforcerowsecurity,false) FROM pg_catalog.pg_class WHERE oid=(SELECT pump_oid FROM target))
           AND (SELECT COALESCE(relrowsecurity,false) FROM pg_catalog.pg_class WHERE oid=(SELECT diesel_oid FROM target)),
         'RLS is enabled on pumps and Diesel; pump table remains non-FORCE as in its approved baseline.'
  UNION ALL
  SELECT 'pump_policy_contract',
         (SELECT count(*)=4 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pumps')
         AND NOT EXISTS (
           SELECT 1 FROM pg_catalog.pg_policies policy
           WHERE policy.schemaname='public' AND policy.tablename='petrol_pumps'
             AND (policy.permissive<>'PERMISSIVE' OR policy.roles<>ARRAY['authenticated']::name[])
         )
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pumps' AND policyname='petrol_pumps_tenant_select' AND cmd='SELECT' AND qual ILIKE '%ut_can_access_petrol_pump%')
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pumps' AND policyname='petrol_pumps_tenant_insert' AND cmd='INSERT' AND with_check ILIKE '%ut_can_manage_petrol_pump_adda%')
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pumps' AND policyname='petrol_pumps_tenant_update' AND cmd='UPDATE' AND qual ILIKE '%ut_can_access_petrol_pump%' AND with_check ILIKE '%ut_can_manage_petrol_pump_adda%')
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pumps' AND policyname='petrol_pumps_tenant_delete' AND cmd='DELETE' AND qual ILIKE '%ut_can_access_petrol_pump%'),
         'Exactly four authenticated tenant policies; no additional permissive pump policy.'
  UNION ALL
  SELECT 'diesel_visibility_contract',
         EXISTS (
           SELECT 1 FROM pg_catalog.pg_policies policy
           WHERE policy.schemaname='public' AND policy.tablename='diesel_entries'
             AND policy.policyname='diesel_entries_petrol_pump_owner_select'
             AND policy.cmd='SELECT' AND policy.permissive='RESTRICTIVE'
             AND policy.roles=ARRAY['authenticated']::name[]
             AND policy.qual ILIKE '%petrol_pumps%'
         )
         AND (SELECT count(*)=2 FROM pg_catalog.pg_trigger trigger_row
              WHERE trigger_row.tgrelid=(SELECT diesel_oid FROM target)
                AND trigger_row.tgname IN ('diesel_entries_petrol_pump_owner_insert','diesel_entries_petrol_pump_owner_update')
                AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled<>'D'),
         'Restrictive Diesel SELECT gate plus enabled insert/update source-owner guards.'
  UNION ALL
  SELECT 'payment_policy_contract',
         (SELECT count(*)=1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pump_payments')
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pump_payments' AND policyname='petrol_pump_payments_tenant_select' AND cmd='SELECT' AND permissive='PERMISSIVE' AND roles=ARRAY['authenticated']::name[] AND qual ILIKE '%ut_phase6b_can_read_petrol_pump_payment%')
         AND (SELECT count(*)=1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pump_payment_allocations')
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pump_payment_allocations' AND policyname='petrol_pump_payment_allocations_tenant_access_all' AND cmd='ALL' AND permissive='PERMISSIVE' AND roles=ARRAY['authenticated']::name[] AND qual ILIKE '%ut_can_access_petrol_pump_payment_allocation%' AND with_check ILIKE '%ut_can_access_petrol_pump_payment_allocation%')
         AND (SELECT COALESCE(relrowsecurity,false) FROM pg_catalog.pg_class WHERE oid=(SELECT payment_oid FROM target))
         AND (SELECT COALESCE(relrowsecurity,false) FROM pg_catalog.pg_class WHERE oid=(SELECT allocation_oid FROM target)),
         'Exact tenant policy contract and RLS for payments and allocations; no extra policies are accepted.'
  UNION ALL
  SELECT 'pump_owner_trigger_contract',
         (SELECT count(*)=1 FROM pg_catalog.pg_trigger trigger_row
          WHERE trigger_row.tgrelid=(SELECT pump_oid FROM target)
            AND trigger_row.tgname='petrol_pumps_ownership_guard'
            AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled<>'D'
            AND pg_catalog.pg_get_triggerdef(trigger_row.oid) ILIKE '%ut_guard_petrol_pump_ownership%'),
         'One enabled trigger validates Adda on insert and keeps saved ownership immutable.'
  UNION ALL
  SELECT 'security_definer_function_acl',
         NOT EXISTS (
           SELECT 1 FROM function_acl routine
           WHERE routine.oid IS NULL
              OR routine.prosecdef IS DISTINCT FROM true
              OR routine.auth_execute IS DISTINCT FROM routine.expected_auth
              OR routine.anon_execute IS DISTINCT FROM routine.expected_anon
              OR routine.public_execute IS DISTINCT FROM routine.expected_public
              OR (routine.signature NOT IN (
                   'public.ut_validate_petrol_pump_payment_tenant(uuid)',
                   'public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)',
                   'public.delete_petrol_pump_payment(bigint)'
                 ) AND NOT EXISTS (
                   SELECT 1 FROM pg_catalog.unnest(routine.proconfig) config(setting)
                   WHERE pg_catalog.lower(pg_catalog.split_part(config.setting,'=',1))='search_path'
                     AND pg_catalog.btrim(pg_catalog.substr(config.setting,pg_catalog.strpos(config.setting,'=')+1)) IN ('','""')
                 ))
         ),
         'Helper ACLs and empty search_path; existing payment RPC signatures retain authenticated-only browser execution.'
  UNION ALL
  SELECT 'source_and_authorization_contract',
         EXISTS (SELECT 1 FROM function_acl WHERE signature='public.ut_diesel_pump_source_adda(uuid)' AND provolatile='s' AND prosrc ILIKE '%saved_adda%' AND prosrc ILIKE '%diesel_entries%')
         AND EXISTS (SELECT 1 FROM function_acl WHERE signature='public.ut_can_access_petrol_pump(uuid,boolean)' AND prosrc ILIKE '%profile.is_active%' AND prosrc ILIKE '%actor_adda%' AND prosrc ILIKE '%operator%')
         AND EXISTS (SELECT 1 FROM function_acl WHERE signature='public.ut_can_manage_petrol_pump_adda(uuid)' AND prosrc ILIKE '%profile.is_active%' AND prosrc ILIKE '%adda_admin%' AND prosrc ILIKE '%super_admin%')
         AND EXISTS (SELECT 1 FROM function_acl WHERE signature='public.ut_guard_petrol_pump_ownership()' AND prosrc ILIKE '%auth.role%' AND prosrc ILIKE '%service_role%' AND prosrc ILIKE '%adda_id%')
         AND EXISTS (SELECT 1 FROM function_acl WHERE signature='public.ut_phase6b_can_read_petrol_pump_payment(uuid)' AND prosrc ILIKE '%ut_diesel_pump_source_adda%')
         AND EXISTS (SELECT 1 FROM function_acl WHERE signature='public.ut_can_access_petrol_pump_payment_allocation(bigint,bigint)' AND prosrc ILIKE '%ut_diesel_pump_source_adda%')
         AND EXISTS (SELECT 1 FROM function_acl WHERE signature='public.ut_validate_petrol_pump_payment_tenant(uuid)' AND prosrc ILIKE '%ut_diesel_pump_source_adda%' AND prosrc ILIKE '%is_active%')
         AND EXISTS (SELECT 1 FROM function_acl WHERE signature='public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)' AND prosrc ILIKE '%ut_validate_petrol_pump_payment_tenant%')
         AND EXISTS (SELECT 1 FROM function_acl WHERE signature='public.delete_petrol_pump_payment(bigint)' AND prosrc ILIKE '%ut_validate_petrol_pump_payment_tenant%'),
         'Saved Adda ownership/source helper remains the authority used by payment reads, allocations, validation and protected RPCs.'
  UNION ALL
  SELECT 'existing_payment_rpc_search_path',
         NOT EXISTS (
           SELECT 1 FROM function_acl routine
           WHERE routine.signature IN (
             'public.ut_validate_petrol_pump_payment_tenant(uuid)',
             'public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)',
             'public.delete_petrol_pump_payment(bigint)'
           ) AND NOT EXISTS (
             SELECT 1 FROM pg_catalog.unnest(routine.proconfig) config(setting)
             WHERE pg_catalog.lower(pg_catalog.split_part(config.setting,'=',1))='search_path'
               AND pg_catalog.regexp_replace(pg_catalog.lower(pg_catalog.substr(config.setting,pg_catalog.strpos(config.setting,'=')+1)),'[[:space:]" ]','','g')='public,pg_temp'
           )
         ),
         'Existing payment validation/save/delete RPCs retain the deployed public, pg_temp path.'
  UNION ALL
  SELECT 'table_acl_contract',
         pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','SELECT')
         AND pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','INSERT')
         AND pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','UPDATE')
         AND pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','DELETE')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','TRUNCATE')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','REFERENCES')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','TRIGGER')
         AND NOT (pg_catalog.current_setting('server_version_num')::integer>=170000 AND pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','MAINTAIN'))
         AND NOT EXISTS (
           SELECT 1 FROM pg_catalog.pg_class relation_row
           CROSS JOIN LATERAL pg_catalog.aclexplode(COALESCE(relation_row.relacl,pg_catalog.acldefault('r',relation_row.relowner))) acl
           WHERE relation_row.oid=(SELECT pump_oid FROM target) AND acl.grantee=0
         )
         AND NOT EXISTS (
           SELECT 1 FROM pg_catalog.pg_attribute attribute_row
           CROSS JOIN LATERAL pg_catalog.aclexplode(attribute_row.attacl) acl
           WHERE attribute_row.attrelid=(SELECT pump_oid FROM target)
             AND attribute_row.attnum>0 AND NOT attribute_row.attisdropped AND acl.grantee=0
         )
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pumps','SELECT')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pumps','INSERT')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pumps','UPDATE')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pumps','DELETE')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pumps','TRUNCATE')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pumps','REFERENCES')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pumps','TRIGGER')
         AND pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payments','SELECT')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payments','INSERT')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payments','UPDATE')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payments','DELETE')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_allocations','SELECT')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_allocations','INSERT')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_allocations','UPDATE')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_allocations','DELETE')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payments','SELECT')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payments','INSERT')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payments','UPDATE')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payments','DELETE')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_allocations','SELECT')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_allocations','INSERT')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_allocations','UPDATE')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_allocations','DELETE')
         AND pg_catalog.has_table_privilege('service_role','public.petrol_pumps','SELECT')
         AND pg_catalog.has_table_privilege('service_role','public.petrol_pumps','INSERT')
         AND pg_catalog.has_table_privilege('service_role','public.petrol_pumps','UPDATE')
         AND pg_catalog.has_table_privilege('service_role','public.petrol_pumps','DELETE'),
         'Authenticated retains CRUD only, anon/PUBLIC have no effective table/column rights, service_role retains CRUD.'
  UNION ALL
  SELECT 'ownership_integrity',
         NOT EXISTS (
           SELECT 1 FROM public.petrol_pumps pump
           WHERE (pump.adda_id IS NOT NULL AND public.ut_diesel_pump_source_adda(pump.id) IS DISTINCT FROM pump.adda_id)
              OR (pump.adda_id IS NULL AND public.ut_diesel_pump_source_adda(pump.id) IS NOT NULL)
         ),
         (SELECT count(*)::text FROM public.petrol_pumps WHERE adda_id IS NULL)
           || ' unresolved/unassigned legacy pumps remain intentionally unowned until manual mapping.'
)
SELECT check_name,
       CASE WHEN COALESCE(passed,false) THEN 'PASS' ELSE 'FAIL' END AS status,
       details
FROM checks
UNION ALL
SELECT 'OVERALL',
       CASE WHEN count(*) FILTER (WHERE NOT COALESCE(passed,false))=0 THEN 'PASS' ELSE 'FAIL' END,
       'failed_checks=' || count(*) FILTER (WHERE NOT COALESCE(passed,false))::text
FROM checks
ORDER BY check_name;
