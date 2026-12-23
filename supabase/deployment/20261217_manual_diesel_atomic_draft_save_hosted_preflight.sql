-- Read-only preflight for 202612170002_manual_diesel_atomic_draft_save.sql.
-- PASS means the required current contracts exist and the new names are free.
WITH checks AS (
  SELECT 'manual voucher header RPC signature' AS check_name,
         pg_catalog.to_regprocedure('public.save_manual_voucher_phase2_with_dates(bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date)') IS NOT NULL AS passed
  UNION ALL SELECT 'protected Manual Diesel writer signature',
         pg_catalog.to_regprocedure('public.save_manual_voucher_diesel_with_payment(bigint,bigint,uuid,date,uuid,numeric,numeric,text,text,date,numeric,text,text,text)') IS NOT NULL
  UNION ALL SELECT 'Manual source assertion signature',
         pg_catalog.to_regprocedure('public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)') IS NOT NULL
  UNION ALL SELECT 'authoritative pump Adda resolver signature',
         pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)') IS NOT NULL
  UNION ALL SELECT 'protected writer owner and SECURITY DEFINER',
         EXISTS (
           SELECT 1 FROM pg_catalog.pg_proc p
           WHERE p.oid=pg_catalog.to_regprocedure('public.save_manual_voucher_diesel_with_payment(bigint,bigint,uuid,date,uuid,numeric,numeric,text,text,date,numeric,text,text,text)')
             AND p.prosecdef
             AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
         )
  UNION ALL SELECT 'active Manual Diesel guard trigger',
         EXISTS (
           SELECT 1 FROM pg_catalog.pg_trigger t
           WHERE t.tgrelid=pg_catalog.to_regclass('public.diesel_entries')
             AND t.tgname='diesel_entries_manual_voucher_guard'
             AND NOT t.tgisinternal AND t.tgenabled<>'D'
             AND t.tgfoid=pg_catalog.to_regprocedure('public.ut_guard_manual_voucher_diesel_entry()')
         )
  UNION ALL SELECT 'request table name is unused',
         pg_catalog.to_regclass('public.manual_voucher_diesel_save_requests') IS NULL
  UNION ALL SELECT 'orchestrator name/signature is unused',
         pg_catalog.to_regprocedure('public.save_manual_voucher_draft_with_diesel(uuid,uuid,bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date,jsonb)') IS NULL
         AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
          WHERE p.pronamespace='public'::pg_catalog.regnamespace AND p.proname='save_manual_voucher_draft_with_diesel')
         AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
          WHERE n.nspname='public' AND c.relname='manual_voucher_diesel_save_requests_pkey')
  UNION ALL SELECT 'Adda and Vehicle ownership columns exist',
         EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='vehicles' AND column_name='adda_id')
         AND EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='manual_voucher_details' AND column_name IN ('adda_id','vehicle_id','voucher_id') GROUP BY table_name HAVING pg_catalog.count(*)=3)
  UNION ALL SELECT 'Voucher source/context columns exist',
         EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='expenses' AND column_name IN ('voucher_source','loading_id','movement_group_id','archived_at') GROUP BY table_name HAVING pg_catalog.count(*)=4)
  UNION ALL SELECT 'Diesel idempotency/source columns exist',
         EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='diesel_entries' AND column_name IN ('manual_voucher_id','manual_request_id','expense_id','expense_item_id','loading_id','vehicle_id','petrol_pump_id') GROUP BY table_name HAVING pg_catalog.count(*)=7)
)
SELECT check_name, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status
FROM checks
ORDER BY check_name;
