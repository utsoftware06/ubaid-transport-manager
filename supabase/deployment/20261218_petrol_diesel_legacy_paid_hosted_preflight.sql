-- READ ONLY preflight for 202612180001_petrol_pump_diesel_legacy_paid_compatibility.sql.
-- Run before the migration. No DDL/DML is present.
WITH checks AS (
  SELECT 'Existing Diesel installment dependencies exist'::text AS check_name,
    pg_catalog.to_regclass('public.diesel_entries') IS NOT NULL
    AND pg_catalog.to_regclass('public.petrol_pump_payments') IS NOT NULL
    AND pg_catalog.to_regclass('public.petrol_pump_payment_allocations') IS NOT NULL
    AND pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets') IS NOT NULL
    AND pg_catalog.to_regclass('public.manual_voucher_diesel_initial_payments') IS NOT NULL
    AND pg_catalog.to_regclass('public.loadings') IS NOT NULL
    AND pg_catalog.to_regclass('public.bookings') IS NOT NULL
    AND pg_catalog.to_regclass('public.expenses') IS NOT NULL
    AND pg_catalog.to_regclass('public.expense_items') IS NOT NULL
    AND pg_catalog.to_regclass('public.vehicles') IS NOT NULL AS passed
  UNION ALL
  SELECT 'Required outstanding, installment, source resolver, and rebuild signatures exist',
    pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_statement(uuid,uuid)') IS NULL
    AND pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)') IS NOT NULL
  UNION ALL
  SELECT 'Accounting rebuild source and security metadata match the installed exact-target/FIFO implementation',
    EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)')
        AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
        AND p.prosecdef AND p.provolatile='v'
        AND 'search_path=pg_catalog'=ANY(coalesce(p.proconfig,ARRAY[]::text[]))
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
  SELECT 'Legacy paid column is absent or has the expected type and nullability',
    NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_attribute a
      WHERE a.attrelid='public.diesel_entries'::pg_catalog.regclass
        AND a.attname='legacy_paid_amount' AND a.attnum>0 AND NOT a.attisdropped
    ) OR EXISTS (
      SELECT 1 FROM pg_catalog.pg_attribute a
      WHERE a.attrelid='public.diesel_entries'::pg_catalog.regclass
        AND a.attname='legacy_paid_amount' AND a.atttypid='numeric'::pg_catalog.regtype
        AND a.attnotnull AND a.attnum>0 AND NOT a.attisdropped
    )
  UNION ALL
  SELECT 'Existing pump allocations stay linked to their source pump',
    NOT EXISTS (
      SELECT 1 FROM public.petrol_pump_payment_allocations allocation
      JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
      JOIN public.diesel_entries diesel ON diesel.id=allocation.diesel_entry_id
      WHERE payment.petrol_pump_id IS DISTINCT FROM diesel.petrol_pump_id
    )
  UNION ALL
  SELECT 'Target and Manual initial provenance do not claim the same payment',
    NOT EXISTS (
      SELECT 1 FROM public.petrol_pump_payment_diesel_targets target
      JOIN public.manual_voucher_diesel_initial_payments initial_link
        ON initial_link.payment_id=target.payment_id
    )
  UNION ALL
  SELECT 'Loading source rows have a valid Voucher, expense item, vehicle, and Adda relationship',
    NOT EXISTS (
      SELECT 1 FROM public.diesel_entries diesel
      LEFT JOIN public.loadings loading ON loading.id=diesel.loading_id
      LEFT JOIN public.vehicles vehicle ON vehicle.id=diesel.vehicle_id
      LEFT JOIN public.expenses voucher ON voucher.id=diesel.expense_id
      LEFT JOIN public.expense_items item
        ON item.id=diesel.expense_item_id AND item.expense_id=diesel.expense_id
      WHERE diesel.loading_id IS NOT NULL AND (
        diesel.manual_voucher_id IS NOT NULL OR loading.id IS NULL
        OR loading.vehicle_id IS DISTINCT FROM diesel.vehicle_id
        OR vehicle.id IS NULL OR vehicle.adda_id IS NULL OR voucher.id IS NULL OR item.id IS NULL
        OR item.expense_type IS DISTINCT FROM 'Fuel'
        OR item.expense_class IS DISTINCT FROM 'regular_trip'
        OR item.amount IS DISTINCT FROM diesel.total_amount
        OR NOT (voucher.loading_id=diesel.loading_id OR EXISTS (
          SELECT 1 FROM public.voucher_loadings link
          WHERE link.voucher_id=diesel.expense_id AND link.loading_id=diesel.loading_id
        ))
        OR public.ut_diesel_pump_source_adda(diesel.petrol_pump_id) IS DISTINCT FROM vehicle.adda_id
      )
    )
  UNION ALL
  SELECT 'Loading paid snapshots reconcile to allocation residual and saved balances',
    NOT EXISTS (
      SELECT 1 FROM public.diesel_entries diesel
      LEFT JOIN LATERAL (
        SELECT coalesce(pg_catalog.sum(allocation.amount),0)::numeric(14,2) AS allocated
        FROM public.petrol_pump_payment_allocations allocation
        WHERE allocation.diesel_entry_id=diesel.id
      ) a ON true
      WHERE diesel.loading_id IS NOT NULL AND (
        diesel.total_amount IS NULL OR diesel.total_amount<0 OR diesel.paid_amount IS NULL
        OR diesel.paid_amount<a.allocated OR diesel.paid_amount>diesel.total_amount
        OR diesel.remaining_amount IS DISTINCT FROM diesel.total_amount-diesel.paid_amount
        OR diesel.payment_status IS DISTINCT FROM CASE
          WHEN diesel.paid_amount<=0 THEN 'Unpaid'
          WHEN diesel.paid_amount>=diesel.total_amount THEN 'Paid' ELSE 'Partial' END
      )
    )
  UNION ALL
  SELECT 'Manual initial payment links are represented once by their exact-entry allocations',
    NOT EXISTS (
      SELECT 1 FROM public.manual_voucher_diesel_initial_payments initial_link
      LEFT JOIN public.petrol_pump_payment_allocations allocation
        ON allocation.payment_id=initial_link.payment_id
       AND allocation.diesel_entry_id=initial_link.diesel_entry_id
      WHERE initial_link.correction_status='active'
        AND (initial_link.payment_id IS NULL OR allocation.payment_id IS NULL
          OR allocation.amount IS DISTINCT FROM initial_link.paid_amount)
    )
  UNION ALL
  SELECT 'Manual Diesel paid amounts reconcile to allocations without a legacy component',
    NOT EXISTS (
      SELECT 1 FROM public.diesel_entries diesel
      LEFT JOIN LATERAL (
        SELECT coalesce(pg_catalog.sum(allocation.amount),0)::numeric(14,2) AS allocated
        FROM public.petrol_pump_payment_allocations allocation
        WHERE allocation.diesel_entry_id=diesel.id
      ) a ON true
      WHERE diesel.loading_id IS NULL AND diesel.manual_voucher_id IS NOT NULL
        AND (diesel.paid_amount IS DISTINCT FROM a.allocated
          OR diesel.remaining_amount IS DISTINCT FROM diesel.total_amount-diesel.paid_amount)
    )
)
SELECT check_name,CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status
FROM checks
ORDER BY check_name;

-- Per-entry backfill evidence. legacy candidate = saved paid snapshot minus
-- every distinct valid allocation; no payment or Manual link is added twice.
SELECT diesel.id AS diesel_entry_id,diesel.expense_id AS voucher_id,
       diesel.total_amount,diesel.paid_amount AS saved_paid_amount,
       coalesce(allocation_total.allocated,0)::numeric(14,2) AS allocated_paid_amount,
       CASE WHEN diesel.loading_id IS NOT NULL AND diesel.manual_voucher_id IS NULL
         THEN diesel.paid_amount-coalesce(allocation_total.allocated,0)
         ELSE 0 END::numeric(14,2) AS inferred_legacy_paid_amount,
       diesel.remaining_amount,
       CASE WHEN diesel.loading_id IS NOT NULL AND diesel.manual_voucher_id IS NULL
              AND diesel.paid_amount>=coalesce(allocation_total.allocated,0)
              AND diesel.remaining_amount=diesel.total_amount-diesel.paid_amount
            THEN 'SAFE_LOADING_BASELINE_CANDIDATE'
            WHEN diesel.loading_id IS NULL AND diesel.manual_voucher_id IS NOT NULL
              AND diesel.paid_amount=coalesce(allocation_total.allocated,0)
            THEN 'MANUAL_ALLOCATION_ONLY'
            ELSE 'REVIEW_REQUIRED' END AS reconciliation_status
FROM public.diesel_entries diesel
LEFT JOIN LATERAL (
  SELECT pg_catalog.sum(allocation.amount) AS allocated
  FROM public.petrol_pump_payment_allocations allocation
  WHERE allocation.diesel_entry_id=diesel.id
) allocation_total ON true
ORDER BY diesel.id;

-- Full migration dependency and replacement-contract check. This remains
-- read-only and is intentionally independent of the new column/table changes.
WITH required_columns(table_name,column_name) AS (
  VALUES
    ('diesel_entries','id'),('diesel_entries','expense_id'),('diesel_entries','expense_item_id'),
    ('diesel_entries','loading_id'),('diesel_entries','manual_voucher_id'),('diesel_entries','manual_request_id'),
    ('diesel_entries','legacy_adda_id'),('diesel_entries','vehicle_id'),('diesel_entries','petrol_pump_id'),
    ('diesel_entries','total_amount'),('diesel_entries','paid_amount'),('diesel_entries','remaining_amount'),
    ('diesel_entries','payment_status'),('diesel_entries','entry_date'),('diesel_entries','slip_no'),
    ('petrol_pumps','id'),('petrol_pumps','adda_id'),('petrol_pumps','opening_balance'),
    ('petrol_pump_payments','id'),('petrol_pump_payments','petrol_pump_id'),('petrol_pump_payments','payment_date'),
    ('petrol_pump_payments','amount'),('petrol_pump_payments','advance_used'),('petrol_pump_payments','payment_now'),
    ('petrol_pump_payments','payment_method'),('petrol_pump_payments','reference_no'),('petrol_pump_payments','remarks'),
    ('petrol_pump_payments','opening_applied'),('petrol_pump_payments','advance_created'),('petrol_pump_payments','created_at'),
    ('petrol_pump_payment_allocations','payment_id'),('petrol_pump_payment_allocations','diesel_entry_id'),('petrol_pump_payment_allocations','amount'),
    ('petrol_pump_payment_diesel_targets','request_id'),('petrol_pump_payment_diesel_targets','payment_id'),
    ('petrol_pump_payment_diesel_targets','petrol_pump_id'),('petrol_pump_payment_diesel_targets','adda_id'),
    ('petrol_pump_payment_diesel_targets','voucher_id'),('petrol_pump_payment_diesel_targets','vehicle_id'),
    ('petrol_pump_payment_diesel_targets','diesel_entry_id'),('petrol_pump_payment_diesel_targets','manual_voucher_id'),
    ('petrol_pump_payment_diesel_targets','diesel_request_id'),('petrol_pump_payment_diesel_targets','loading_id'),
    ('petrol_pump_payment_diesel_targets','legacy_adda_id'),('petrol_pump_payment_diesel_targets','entry_date'),
    ('petrol_pump_payment_diesel_targets','diesel_total_amount'),('petrol_pump_payment_diesel_targets','payment_date'),
    ('petrol_pump_payment_diesel_targets','amount'),('petrol_pump_payment_diesel_targets','payment_method'),
    ('petrol_pump_payment_diesel_targets','reference_no'),('petrol_pump_payment_diesel_targets','remarks'),
    ('petrol_pump_payment_diesel_targets','created_by'),('petrol_pump_payment_diesel_targets','created_at'),
    ('manual_voucher_diesel_initial_payments','request_id'),('manual_voucher_diesel_initial_payments','payment_id'),
    ('manual_voucher_diesel_initial_payments','diesel_entry_id'),('manual_voucher_diesel_initial_payments','paid_amount'),
    ('manual_voucher_diesel_initial_payments','created_by'),('manual_voucher_diesel_initial_payments','correction_status'),
    ('loadings','id'),('loadings','vehicle_id'),('loadings','booking_id'),('bookings','id'),('bookings','adda_id'),
    ('voucher_loadings','voucher_id'),('voucher_loadings','loading_id'),
    ('expenses','id'),('expenses','expense_no'),('expenses','loading_id'),
    ('expense_items','id'),('expense_items','expense_id'),('expense_items','expense_type'),
    ('expense_items','expense_class'),('expense_items','amount'),
    ('vehicles','id'),('vehicles','adda_id'),('vehicles','vehicle_no'),
    ('profiles','id'),('profiles','is_active'),('addas','id'),
    ('manual_voucher_details','id'),('manual_voucher_details','voucher_id'),
    ('manual_voucher_details','adda_id'),('manual_voucher_details','vehicle_id'),('manual_voucher_details','status'),
    ('expenses','voucher_source'),('expenses','movement_group_id'),('expenses','archived_at'),
    ('cashbook_entries','loading_id'),('cashbook_entries','vehicle_id'),('cashbook_entries','adda_id'),
    ('cashbook_entries','reference_type'),('cashbook_entries','reference_id')
), checks AS (
  SELECT 'All directly required source columns exist'::text AS check_name,
    NOT EXISTS (
      SELECT 1 FROM required_columns required
      LEFT JOIN information_schema.columns actual
        ON actual.table_schema='public' AND actual.table_name=required.table_name
       AND actual.column_name=required.column_name
      WHERE actual.column_name IS NULL
    ) AS passed
  UNION ALL
  SELECT 'Required source RPC signatures exist and new statement names are unused',
    pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.ut_validate_petrol_pump_payment_tenant(uuid)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.current_user_role()') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.current_user_adda_id()') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_statement(uuid,uuid)') IS NULL
    AND pg_catalog.to_regprocedure('public.ut_capture_loading_diesel_legacy_paid()') IS NULL
    AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.pronamespace='public'::pg_catalog.regnamespace
        AND p.proname='get_petrol_pump_vehicle_diesel_statement')
    AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger t
      WHERE t.tgrelid='public.diesel_entries'::pg_catalog.regclass
        AND t.tgname='diesel_entries_capture_loading_legacy_paid' AND NOT t.tgisinternal)
  UNION ALL
  SELECT 'Existing balance and installment RPC security contracts match',
    EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid)')
        AND p.prosecdef AND p.provolatile='s'
        AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
        AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::text[]))
        AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
        AND pg_catalog.strpos(p.prosrc,'diesel.paid_amount IS DISTINCT FROM allocation_total.allocated')>0)
    AND EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)')
        AND p.prosecdef AND p.provolatile='v'
        AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
        AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::text[]))
        AND pg_catalog.has_function_privilege('authenticated',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('anon',p.oid,'EXECUTE')
        AND NOT pg_catalog.has_function_privilege('service_role',p.oid,'EXECUTE')
        AND pg_catalog.strpos(p.prosrc,'diesel_row.paid_amount IS DISTINCT FROM allocated')>0
        AND pg_catalog.strpos(p.prosrc,'remaining:=diesel_row.total_amount-allocated;')>0
        AND pg_catalog.strpos(p.prosrc,'saved_paid IS DISTINCT FROM allocated+normalized_amount')>0)
  UNION ALL
  SELECT 'Tenant resolver and validator retain their established protected contracts',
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
  SELECT 'Legacy baseline is absent or has the exact numeric not-null contract',
    NOT EXISTS (SELECT 1 FROM pg_catalog.pg_attribute a
      WHERE a.attrelid='public.diesel_entries'::pg_catalog.regclass
        AND a.attname='legacy_paid_amount' AND a.attnum>0 AND NOT a.attisdropped)
    OR EXISTS (SELECT 1 FROM pg_catalog.pg_attribute a
      WHERE a.attrelid='public.diesel_entries'::pg_catalog.regclass
        AND a.attname='legacy_paid_amount' AND a.atttypid='numeric'::pg_catalog.regtype
        AND pg_catalog.format_type(a.atttypid,a.atttypmod)='numeric(14,2)'
        AND a.attnotnull AND a.attnum>0 AND NOT a.attisdropped)
)
SELECT check_name,CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status
FROM checks
ORDER BY check_name;
