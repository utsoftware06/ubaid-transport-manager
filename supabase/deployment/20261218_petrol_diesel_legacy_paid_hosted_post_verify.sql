-- READ ONLY post-verifier for 202612180001_petrol_pump_diesel_legacy_paid_compatibility.sql.
WITH checks AS (
  SELECT 'legacy_paid_amount is numeric, not null, defaulted to zero'::text AS check_name,
    EXISTS (
      SELECT 1 FROM pg_catalog.pg_attribute a
      JOIN pg_catalog.pg_attrdef d ON d.adrelid=a.attrelid AND d.adnum=a.attnum
      WHERE a.attrelid='public.diesel_entries'::pg_catalog.regclass
        AND a.attname='legacy_paid_amount' AND a.atttypid='numeric'::pg_catalog.regtype
        AND pg_catalog.format_type(a.atttypid,a.atttypmod)='numeric(14,2)'
        AND a.attnotnull AND a.attnum>0 AND NOT a.attisdropped
        AND pg_catalog.pg_get_expr(d.adbin,d.adrelid)='0'
    ) AS passed
  UNION ALL
  SELECT 'legacy source check is validated',
    EXISTS (SELECT 1 FROM pg_catalog.pg_constraint c
      WHERE c.conrelid='public.diesel_entries'::pg_catalog.regclass
        AND c.conname='diesel_entries_legacy_paid_source_check'
        AND c.contype='c' AND c.convalidated
        AND pg_catalog.pg_get_constraintdef(c.oid) ILIKE '%legacy_paid_amount%total_amount%loading_id%manual_voucher_id%')
  UNION ALL
  SELECT 'Loading INSERT trigger captures saved Paid Amount and is enabled',
    EXISTS (SELECT 1 FROM pg_catalog.pg_trigger t
      WHERE t.tgrelid='public.diesel_entries'::pg_catalog.regclass
        AND t.tgname='diesel_entries_capture_loading_legacy_paid'
        AND NOT t.tgisinternal AND t.tgenabled IN ('O','A') AND t.tgtype=7
        AND t.tgfoid='public.ut_capture_loading_diesel_legacy_paid()'::pg_catalog.regprocedure)
  UNION ALL
  SELECT 'capture trigger function is postgres-owned SECURITY DEFINER with fixed empty search_path and no client execute',
    EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure('public.ut_capture_loading_diesel_legacy_paid()')
        AND p.prosecdef AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
        AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::text[]))
        AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE'))
  UNION ALL
  SELECT 'existing outstanding RPC keeps signature and reconciles baseline plus allocations',
    EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid)')
        AND p.prosecdef AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
        AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::text[]))
        AND pg_catalog.strpos(p.prosrc,'legacy_paid_amount')>0
        AND pg_catalog.strpos(p.prosrc,'allocation_total.allocated')>0
        AND pg_catalog.strpos(p.prosrc,'diesel.paid_amount IS DISTINCT FROM (diesel.legacy_paid_amount + allocation_total.allocated)')>0
        AND pg_catalog.strpos(p.prosrc,'diesel.remaining_amount IS DISTINCT FROM diesel.total_amount-diesel.legacy_paid_amount-allocation_total.allocated')>0
        AND pg_catalog.strpos(p.prosrc,'diesel.entry_date,diesel.total_amount,diesel.legacy_paid_amount+allocation_total.allocated,')>0
        AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE'))
  UNION ALL
  SELECT 'exact installment RPC validates effective paid and remaining with legacy baseline',
    EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)')
        AND p.prosecdef AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
        AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::text[]))
        AND pg_catalog.strpos(p.prosrc,'legacy_paid_amount')>0
        AND pg_catalog.strpos(p.prosrc,'PETROL_DIESEL_INSTALLMENT_EXCEEDS_OUTSTANDING')>0
        AND pg_catalog.strpos(p.prosrc,'diesel_row.paid_amount IS DISTINCT FROM (diesel_row.legacy_paid_amount + allocated)')>0
        AND pg_catalog.strpos(p.prosrc,'remaining:=diesel_row.total_amount-diesel_row.legacy_paid_amount-allocated;')>0
        AND pg_catalog.strpos(p.prosrc,'saved_paid IS DISTINCT FROM diesel_row.legacy_paid_amount+allocated+normalized_amount')>0
        AND pg_catalog.strpos(p.prosrc,'saved_remaining IS DISTINCT FROM diesel_row.total_amount-diesel_row.legacy_paid_amount-allocated-normalized_amount')>0
        AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE'))
  UNION ALL
  SELECT 'statement RPC exposes source breakdown and is tenant-protected',
    EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_statement(uuid,uuid)')
        AND p.prosecdef AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
        AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::text[]))
        AND pg_catalog.strpos(p.prosrc,'public.ut_validate_petrol_pump_payment_tenant')>0
        AND pg_catalog.strpos(p.prosrc,'legacy_paid_amount')>0
        AND pg_catalog.strpos(p.prosrc,'manual_voucher_diesel_initial_payments')>0
        AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE'))
  UNION ALL
  SELECT 'tenant resolver and validator retain their established security metadata',
    EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)')
        AND p.prosecdef AND p.provolatile='s'
        AND p.proowner=(SELECT c.relowner FROM pg_catalog.pg_class c
          WHERE c.oid='public.petrol_pumps'::pg_catalog.regclass)
        AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::text[])))
    AND EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure('public.ut_validate_petrol_pump_payment_tenant(uuid)')
        AND p.prosecdef AND p.provolatile='v'
        AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
        AND 'search_path=public, pg_temp'=ANY(coalesce(p.proconfig,ARRAY[]::text[])))
  UNION ALL
  SELECT 'accounting rebuild preserves its original baseline/FIFO/Cashbook implementation',
    EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)')
        AND p.prosecdef AND p.provolatile='v'
        AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
        AND 'search_path=pg_catalog'=ANY(coalesce(p.proconfig,ARRAY[]::text[]))
        AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
        AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]','','g'),'setpaid_amount=coalesce(diesel.paid_amount,0)-reversal_row.amount')>0
        AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]','','g'),'remaining_amount=coalesce(diesel.remaining_amount,0)+reversal_row.amount')>0
        AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]','','g'),'orderbydiesel.entry_date,diesel.id')>0
        AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]','','g'),'insertintopublic.petrol_pump_payment_allocations')>0
        AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]','','g'),'frompublic.petrol_pump_payment_diesel_targetsexact_link')>0
        AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]','','g'),'settlement_remaining:=settlement_remaining-applied_to_diesel')>0
        AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]','','g'),'insertintopublic.cashbook_entries')>0
        AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]','','g'),'deletefrompublic.cashbook_entriescashbook')>0
        AND pg_catalog.strpos(pg_catalog.regexp_replace(pg_catalog.lower(p.prosrc),'[[:space:]]','','g'),'onconflict(reference_type,reference_id)')>0
        AND pg_catalog.strpos(pg_catalog.lower(p.prosrc),'legacy_paid_amount')=0)
  UNION ALL
  SELECT 'all Diesel rows reconcile without counting Manual provenance as a second payment',
    NOT EXISTS (
      SELECT 1 FROM public.diesel_entries diesel
      LEFT JOIN LATERAL (
        SELECT coalesce(pg_catalog.sum(allocation.amount),0)::numeric(14,2) AS allocated
        FROM public.petrol_pump_payment_allocations allocation
        WHERE allocation.diesel_entry_id=diesel.id
      ) a ON true
      WHERE diesel.paid_amount IS DISTINCT FROM diesel.legacy_paid_amount+a.allocated
        OR diesel.remaining_amount IS DISTINCT FROM diesel.total_amount-diesel.legacy_paid_amount-a.allocated
        OR diesel.payment_status IS DISTINCT FROM CASE
          WHEN diesel.legacy_paid_amount+a.allocated<=0 THEN 'Unpaid'
          WHEN diesel.legacy_paid_amount+a.allocated>=diesel.total_amount THEN 'Paid'
          ELSE 'Partial' END
        OR (diesel.manual_voucher_id IS NOT NULL AND diesel.legacy_paid_amount<>0)
    )
  UNION ALL
  SELECT 'active Manual initial payments map to their own allocation exactly once',
    NOT EXISTS (
      SELECT 1 FROM public.manual_voucher_diesel_initial_payments link
      LEFT JOIN public.petrol_pump_payment_allocations allocation
        ON allocation.payment_id=link.payment_id AND allocation.diesel_entry_id=link.diesel_entry_id
      WHERE link.correction_status='active'
        AND (allocation.payment_id IS NULL OR allocation.amount IS DISTINCT FROM link.paid_amount)
    )
  UNION ALL
  SELECT 'no cross-pump allocation or duplicate source provenance exists',
    NOT EXISTS (
      SELECT 1 FROM public.petrol_pump_payment_allocations allocation
      JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
      JOIN public.diesel_entries diesel ON diesel.id=allocation.diesel_entry_id
      WHERE payment.petrol_pump_id IS DISTINCT FROM diesel.petrol_pump_id
    ) AND NOT EXISTS (
      SELECT 1 FROM public.petrol_pump_payment_diesel_targets target
      JOIN public.manual_voucher_diesel_initial_payments initial_link
        ON initial_link.payment_id=target.payment_id
    )
)
SELECT check_name,CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status
FROM checks
ORDER BY check_name;

-- Informational only: the migration preserves service_role's effective
-- EXECUTE state from immediately before its scoped ACL reconciliation.
SELECT pg_catalog.has_function_privilege(
  'service_role',
  'public.rebuild_petrol_pump_accounting(uuid)'::pg_catalog.regprocedure,
  'EXECUTE'
) AS rebuild_service_role_execute_after_migration;
