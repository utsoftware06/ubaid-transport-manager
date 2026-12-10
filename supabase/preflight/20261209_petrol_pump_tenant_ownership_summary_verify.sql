-- READ ONLY: concise catalog summary. Runtime authorization must be tested
-- separately with authenticated Adda A/B, Operator, inactive and Super Admin sessions.
WITH
pump_relation AS (
  SELECT relation_row.oid,relation_row.relrowsecurity,relation_row.relforcerowsecurity
  FROM pg_catalog.pg_class relation_row
  WHERE relation_row.oid=pg_catalog.to_regclass('public.petrol_pumps')
),
policy_summary AS (
  SELECT count(*)::integer AS total,
         count(*) FILTER (WHERE policyname IN (
           'petrol_pumps_tenant_select','petrol_pumps_tenant_insert',
           'petrol_pumps_tenant_update','petrol_pumps_tenant_delete'
         ))::integer AS named_expected,
         count(*) FILTER (WHERE permissive='PERMISSIVE' AND roles=ARRAY['authenticated']::name[])::integer AS authenticated_permissive
  FROM pg_catalog.pg_policies
  WHERE schemaname='public' AND tablename='petrol_pumps'
),
trigger_summary AS (
  SELECT count(*) FILTER (WHERE tgrelid=pg_catalog.to_regclass('public.petrol_pumps')
                           AND tgname='petrol_pumps_ownership_guard'
                           AND NOT tgisinternal AND tgenabled<>'D')::integer AS pump_guard,
         count(*) FILTER (WHERE tgrelid=pg_catalog.to_regclass('public.diesel_entries')
                           AND tgname IN ('diesel_entries_petrol_pump_owner_insert','diesel_entries_petrol_pump_owner_update')
                           AND NOT tgisinternal AND tgenabled<>'D')::integer AS diesel_guards
  FROM pg_catalog.pg_trigger
),
ownership_summary AS (
  SELECT count(*)::bigint AS total_pumps,
         count(*) FILTER (WHERE pump.adda_id IS NOT NULL)::bigint AS assigned_pumps,
         count(*) FILTER (WHERE pump.adda_id IS NULL)::bigint AS unresolved_pumps,
         count(*) FILTER (WHERE pump.adda_id IS NOT NULL
               AND public.ut_diesel_pump_source_adda(pump.id) IS DISTINCT FROM pump.adda_id)::bigint AS assigned_source_conflicts,
         count(*) FILTER (WHERE pump.adda_id IS NULL
               AND public.ut_diesel_pump_source_adda(pump.id) IS NOT NULL)::bigint AS missed_provable_backfills
  FROM public.petrol_pumps pump
),
checks(check_name,passed,details) AS (
  SELECT 'pump RLS and policies',
         (SELECT relrowsecurity AND NOT relforcerowsecurity FROM pump_relation)
           AND (SELECT total=4 AND named_expected=4 AND authenticated_permissive=4 FROM policy_summary),
         (SELECT total::text || ' policies; ' || named_expected::text || ' expected tenant policies' FROM policy_summary)
  UNION ALL
  SELECT 'payment and allocation policy isolation',
         (SELECT count(*)=1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pump_payments')
           AND (SELECT count(*)=1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pump_payment_allocations')
           AND (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid=pg_catalog.to_regclass('public.petrol_pump_payments'))
           AND (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid=pg_catalog.to_regclass('public.petrol_pump_payment_allocations')),
         'Exactly one RLS policy remains on each payment relation; run detailed verifier for exact predicates and role matrix.'
  UNION ALL
  SELECT 'ownership triggers',
         (SELECT pump_guard=1 AND diesel_guards=2 FROM trigger_summary),
         (SELECT 'pump_guard='||pump_guard::text||', diesel_guards='||diesel_guards::text FROM trigger_summary)
  UNION ALL
  SELECT 'backfill integrity',
         (SELECT assigned_source_conflicts=0 AND missed_provable_backfills=0 FROM ownership_summary),
         (SELECT 'assigned='||assigned_pumps::text||', unresolved='||unresolved_pumps::text||', source_conflicts='||assigned_source_conflicts::text||', missed_provable='||missed_provable_backfills::text FROM ownership_summary)
  UNION ALL
  SELECT 'database security helpers',
         EXISTS (SELECT 1 FROM pg_catalog.pg_proc routine
                 WHERE routine.oid=pg_catalog.to_regprocedure('public.ut_can_access_petrol_pump(uuid,boolean)')
                   AND routine.prosecdef AND routine.prosrc ILIKE '%profile.is_active%'
                   AND routine.prosrc ILIKE '%actor_adda%')
           AND EXISTS (SELECT 1 FROM pg_catalog.pg_proc routine
                 WHERE routine.oid=pg_catalog.to_regprocedure('public.ut_can_manage_petrol_pump_adda(uuid)')
                   AND routine.prosecdef AND routine.prosrc ILIKE '%adda_admin%'
                   AND routine.prosrc ILIKE '%super_admin%'),
         'Catalog definition check only; not a runtime role/tenant test.'
)
SELECT check_name,
       CASE WHEN COALESCE(passed,false) THEN 'PASS' ELSE 'FAIL' END AS status,
       details
FROM checks
UNION ALL
SELECT 'OVERALL',
       CASE WHEN count(*) FILTER (WHERE NOT COALESCE(passed,false))=0 THEN 'PASS' ELSE 'FAIL' END,
       'failed_checks='||count(*) FILTER (WHERE NOT COALESCE(passed,false))::text
FROM checks
ORDER BY check_name;
