-- Read-only preflight for 202612170003_petrol_pump_vehicle_diesel_installments.sql.
WITH checks AS (
  SELECT 'Diesel pump ownership resolver exists' AS check_name,
         pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)') IS NOT NULL AS passed
  UNION ALL SELECT 'existing pump payment writer and accounting rebuild exist',
         pg_catalog.to_regprocedure('public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)') IS NOT NULL
         AND pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)') IS NOT NULL
  UNION ALL SELECT 'current payment tenant validator is protected with expected contract',
         EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
          WHERE p.oid=pg_catalog.to_regprocedure('public.ut_validate_petrol_pump_payment_tenant(uuid)')
            AND p.prosecdef AND p.provolatile='v'
            AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
            AND 'search_path=public, pg_temp'=ANY(coalesce(p.proconfig,ARRAY[]::text[])))
  UNION ALL SELECT 'accounting rebuild is postgres-owned SECURITY DEFINER with pg_catalog search path',
         EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
          WHERE p.oid=pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)')
            AND p.prosecdef AND p.provolatile='v'
            AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
            AND 'search_path=pg_catalog'=ANY(coalesce(p.proconfig,ARRAY[]::text[])))
  UNION ALL SELECT 'rebuild has the exact legacy target and FIFO patch anchors',
         EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
          WHERE p.oid=pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)')
            AND pg_catalog.strpos(p.prosrc,'targeted_payment public.manual_voucher_diesel_initial_payments%ROWTYPE')>0
            AND pg_catalog.strpos(p.prosrc,'SELECT link.* INTO targeted_payment')>0
            AND pg_catalog.strpos(p.prosrc,'AND diesel.manual_request_id=targeted_payment.request_id')>0
            AND pg_catalog.strpos(p.prosrc,'Unmarked payments preserve the deployed opening-first, Diesel FIFO path.')>0
            AND pg_catalog.strpos(p.prosrc,'petrol_pump_payment_diesel_targets')=0)
  UNION ALL SELECT 'existing Diesel payment and payment-accounting triggers are enabled',
         EXISTS (SELECT 1 FROM pg_catalog.pg_trigger t
          WHERE t.tgrelid=pg_catalog.to_regclass('public.petrol_pump_payments')
            AND t.tgname='diesel_settlement_after_pump_payment_change'
            AND NOT t.tgisinternal AND t.tgenabled<>'D')
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_trigger t
          WHERE t.tgrelid=pg_catalog.to_regclass('public.petrol_pump_payments')
            AND t.tgname='petrol_pump_payments_protect_accounting'
            AND NOT t.tgisinternal AND t.tgenabled<>'D')
  UNION ALL SELECT 'required target source relations exist',
         pg_catalog.to_regclass('public.profiles') IS NOT NULL
         AND pg_catalog.to_regclass('public.addas') IS NOT NULL
         AND pg_catalog.to_regclass('public.petrol_pumps') IS NOT NULL
         AND pg_catalog.to_regclass('public.petrol_pump_payments') IS NOT NULL
         AND pg_catalog.to_regclass('public.petrol_pump_payment_allocations') IS NOT NULL
         AND pg_catalog.to_regclass('public.diesel_entries') IS NOT NULL
         AND pg_catalog.to_regclass('public.expenses') IS NOT NULL
         AND pg_catalog.to_regclass('public.expense_items') IS NOT NULL
         AND pg_catalog.to_regclass('public.manual_voucher_details') IS NOT NULL
         AND pg_catalog.to_regclass('public.vehicles') IS NOT NULL
         AND pg_catalog.to_regclass('public.loadings') IS NOT NULL
         AND pg_catalog.to_regclass('public.bookings') IS NOT NULL
         AND pg_catalog.to_regclass('public.voucher_loadings') IS NOT NULL
         AND pg_catalog.to_regclass('public.cashbook_entries') IS NOT NULL
         AND pg_catalog.to_regclass('public.manual_voucher_diesel_initial_payments') IS NOT NULL
  UNION ALL SELECT 'required source columns are present',
         NOT EXISTS (
           SELECT 1
           FROM (VALUES
             ('petrol_pumps','id'),('petrol_pumps','adda_id'),('petrol_pumps','opening_balance'),
             ('petrol_pump_payments','id'),('petrol_pump_payments','petrol_pump_id'),('petrol_pump_payments','payment_date'),
             ('petrol_pump_payments','amount'),('petrol_pump_payments','advance_used'),('petrol_pump_payments','payment_now'),
             ('petrol_pump_payments','payment_method'),('petrol_pump_payments','reference_no'),('petrol_pump_payments','remarks'),
             ('petrol_pump_payments','opening_applied'),('petrol_pump_payments','advance_created'),('petrol_pump_payments','created_at'),
             ('petrol_pump_payment_allocations','payment_id'),('petrol_pump_payment_allocations','diesel_entry_id'),('petrol_pump_payment_allocations','amount'),
             ('diesel_entries','id'),('diesel_entries','expense_id'),('diesel_entries','expense_item_id'),('diesel_entries','entry_date'),
             ('diesel_entries','petrol_pump_id'),('diesel_entries','vehicle_id'),('diesel_entries','loading_id'),('diesel_entries','manual_voucher_id'),
             ('diesel_entries','manual_request_id'),('diesel_entries','legacy_adda_id'),('diesel_entries','total_amount'),('diesel_entries','paid_amount'),
             ('diesel_entries','remaining_amount'),('diesel_entries','payment_status'),('diesel_entries','slip_no'),
             ('expenses','id'),('expenses','expense_no'),('expenses','voucher_source'),('expenses','loading_id'),
             ('expenses','movement_group_id'),('expenses','archived_at'),
             ('expense_items','id'),('expense_items','expense_id'),('expense_items','expense_type'),('expense_items','expense_class'),('expense_items','amount'),
             ('manual_voucher_details','id'),('manual_voucher_details','voucher_id'),('manual_voucher_details','adda_id'),('manual_voucher_details','vehicle_id'),
             ('vehicles','id'),('vehicles','adda_id'),('vehicles','vehicle_no'),
             ('loadings','id'),('loadings','booking_id'),('loadings','vehicle_id'),
             ('bookings','id'),('bookings','adda_id'),
             ('voucher_loadings','voucher_id'),('voucher_loadings','loading_id'),
             ('manual_voucher_diesel_initial_payments','request_id'),('manual_voucher_diesel_initial_payments','payment_id'),
             ('manual_voucher_diesel_initial_payments','diesel_entry_id'),('manual_voucher_diesel_initial_payments','correction_status'),
             ('cashbook_entries','reference_type'),('cashbook_entries','reference_id'),('cashbook_entries','adda_id'),('cashbook_entries','amount')
           ) AS required_columns(table_name,column_name)
           LEFT JOIN information_schema.columns column_row
             ON column_row.table_schema='public'
            AND column_row.table_name=required_columns.table_name
            AND column_row.column_name=required_columns.column_name
           WHERE column_row.column_name IS NULL
         )
  UNION ALL SELECT 'new target table, guard and RPC names are unused',
         pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets') IS NULL
         AND pg_catalog.to_regprocedure('public.ut_guard_targeted_diesel_payment_immutable()') IS NULL
         AND pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid)') IS NULL
         AND pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)') IS NULL
         AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
          WHERE p.pronamespace='public'::pg_catalog.regnamespace
            AND p.proname IN ('ut_guard_targeted_diesel_payment_immutable','get_petrol_pump_vehicle_diesel_outstanding','create_petrol_pump_diesel_installment_payment'))
         AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
          WHERE n.nspname='public' AND c.relname IN ('petrol_pump_payment_diesel_targets_pkey','petrol_pump_payment_diesel_targets_payment_id_key','petrol_pump_payment_diesel_targets_scope_idx','petrol_pump_payment_diesel_targets_entry_idx'))
         AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger t
          WHERE t.tgrelid=pg_catalog.to_regclass('public.petrol_pump_payments')
            AND t.tgname='petrol_pump_targeted_diesel_payment_immutable' AND NOT t.tgisinternal)
  UNION ALL SELECT 'no duplicate legacy payment targets exist',
         NOT EXISTS (SELECT payment_id FROM public.manual_voucher_diesel_initial_payments
          WHERE payment_id IS NOT NULL GROUP BY payment_id HAVING pg_catalog.count(*)>1)
  UNION ALL SELECT 'no cross-pump Diesel allocations exist',
         NOT EXISTS (SELECT 1 FROM public.petrol_pump_payment_allocations a
          JOIN public.petrol_pump_payments p ON p.id=a.payment_id
          JOIN public.diesel_entries d ON d.id=a.diesel_entry_id
          WHERE p.petrol_pump_id IS DISTINCT FROM d.petrol_pump_id)
)
SELECT check_name, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status
FROM checks
ORDER BY check_name;
