BEGIN;

-- Loading Voucher Diesel Paid Amount is a saved, real pump payment. Keep it as
-- a source baseline; later pump payments remain represented by allocations.
DO $preflight$
DECLARE
  required_relation text;
  required_column text;
  payment_rpc oid:=pg_catalog.to_regprocedure(
    'public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)'
  );
  outstanding_rpc oid:=pg_catalog.to_regprocedure(
    'public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid)'
  );
  rebuild_rpc oid:=pg_catalog.to_regprocedure(
    'public.rebuild_petrol_pump_accounting(uuid)'
  );
  rebuild_source text;
BEGIN
  FOREACH required_relation IN ARRAY ARRAY[
    'public.diesel_entries','public.petrol_pump_payments','public.petrol_pump_payment_allocations',
    'public.petrol_pump_payment_diesel_targets','public.manual_voucher_diesel_initial_payments',
    'public.loadings','public.bookings','public.voucher_loadings','public.expenses',
    'public.expense_items','public.vehicles','public.petrol_pumps','public.profiles','public.addas',
    'public.manual_voucher_details','public.cashbook_entries'
  ] LOOP
    IF pg_catalog.to_regclass(required_relation) IS NULL THEN
      RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_REQUIRED_RELATION_MISSING: %',required_relation;
    END IF;
  END LOOP;

  FOREACH required_column IN ARRAY ARRAY[
    'diesel_entries.id','diesel_entries.expense_id','diesel_entries.expense_item_id',
    'diesel_entries.loading_id','diesel_entries.manual_voucher_id','diesel_entries.vehicle_id',
    'diesel_entries.petrol_pump_id','diesel_entries.total_amount','diesel_entries.paid_amount',
    'diesel_entries.remaining_amount','diesel_entries.payment_status','diesel_entries.entry_date',
    'diesel_entries.manual_request_id','diesel_entries.legacy_adda_id',
    'petrol_pumps.id','petrol_pumps.adda_id','petrol_pumps.opening_balance',
    'petrol_pump_payments.id','petrol_pump_payments.petrol_pump_id','petrol_pump_payments.payment_date',
    'petrol_pump_payments.amount','petrol_pump_payments.advance_used','petrol_pump_payments.payment_now',
    'petrol_pump_payments.created_at','petrol_pump_payments.payment_method',
    'petrol_pump_payments.reference_no','petrol_pump_payments.remarks',
    'petrol_pump_payments.opening_applied','petrol_pump_payments.advance_created',
    'petrol_pump_payment_allocations.payment_id',
    'petrol_pump_payment_allocations.diesel_entry_id','petrol_pump_payment_allocations.amount',
    'petrol_pump_payment_diesel_targets.payment_id','petrol_pump_payment_diesel_targets.diesel_entry_id',
    'petrol_pump_payment_diesel_targets.created_by','petrol_pump_payment_diesel_targets.created_at',
    'manual_voucher_diesel_initial_payments.payment_id','manual_voucher_diesel_initial_payments.created_by',
    'manual_voucher_diesel_initial_payments.diesel_entry_id','manual_voucher_diesel_initial_payments.paid_amount',
    'manual_voucher_diesel_initial_payments.correction_status','manual_voucher_diesel_initial_payments.request_id',
    'loadings.id','loadings.vehicle_id',
    'loadings.booking_id','bookings.id','bookings.adda_id','voucher_loadings.voucher_id',
    'voucher_loadings.loading_id','expenses.id','expenses.expense_no','expenses.loading_id',
    'expenses.voucher_source','expenses.movement_group_id','expenses.archived_at','expense_items.id',
    'expense_items.expense_id','expense_items.expense_type','expense_items.expense_class',
    'expense_items.amount','vehicles.id','vehicles.adda_id','vehicles.vehicle_no',
    'petrol_pumps.id','profiles.id','profiles.is_active','addas.id','diesel_entries.slip_no',
    'manual_voucher_details.id','manual_voucher_details.voucher_id','manual_voucher_details.adda_id',
    'manual_voucher_details.vehicle_id','manual_voucher_details.status',
    'cashbook_entries.loading_id','cashbook_entries.vehicle_id','cashbook_entries.adda_id',
    'cashbook_entries.reference_type','cashbook_entries.reference_id'
  ] LOOP
    IF NOT EXISTS (
      SELECT 1 FROM information_schema.columns column_row
      WHERE column_row.table_schema='public'
        AND column_row.table_name=pg_catalog.split_part(required_column,'.',1)
        AND column_row.column_name=pg_catalog.split_part(required_column,'.',2)
    ) THEN
      RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_REQUIRED_COLUMN_MISSING: %',required_column;
    END IF;
  END LOOP;

  IF payment_rpc IS NULL OR outstanding_rpc IS NULL
     OR pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_validate_petrol_pump_payment_tenant(uuid)') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_role()') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_adda_id()') IS NULL
     OR pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)') IS NULL THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_REQUIRED_FUNCTION_MISSING';
  END IF;
  SELECT pg_catalog.regexp_replace(pg_catalog.lower(procedure_row.prosrc),'[[:space:]]','','g')
  INTO rebuild_source
  FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid=rebuild_rpc
    AND procedure_row.proowner=(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
    AND procedure_row.prosecdef AND procedure_row.provolatile='v'
    AND 'search_path=pg_catalog'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]));
  IF rebuild_source IS NULL
     OR pg_catalog.strpos(rebuild_source,'setpaid_amount=coalesce(diesel.paid_amount,0)-reversal_row.amount')=0
     OR pg_catalog.strpos(rebuild_source,'remaining_amount=coalesce(diesel.remaining_amount,0)+reversal_row.amount')=0
     OR pg_catalog.strpos(rebuild_source,'orderbydiesel.entry_date,diesel.id')=0
     OR pg_catalog.strpos(rebuild_source,'insertintopublic.petrol_pump_payment_allocations')=0
     OR pg_catalog.strpos(rebuild_source,'frompublic.petrol_pump_payment_diesel_targetsexact_link')=0
     OR pg_catalog.strpos(rebuild_source,'settlement_remaining:=settlement_remaining-applied_to_diesel')=0
     OR pg_catalog.strpos(rebuild_source,'insertintopublic.cashbook_entries')=0
     OR pg_catalog.strpos(rebuild_source,'deletefrompublic.cashbook_entriescashbook')=0
     OR pg_catalog.strpos(rebuild_source,'onconflict(reference_type,reference_id)')=0
     OR pg_catalog.strpos(rebuild_source,'legacy_paid_amount')>0 THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_REBUILD_BASELINE_CONTRACT_FAILED';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid='public.ut_diesel_pump_source_adda(uuid)'::pg_catalog.regprocedure
      AND procedure_row.prosecdef AND procedure_row.provolatile='s'
      AND procedure_row.proowner=(SELECT relation_row.relowner FROM pg_catalog.pg_class relation_row
        WHERE relation_row.oid='public.petrol_pumps'::pg_catalog.regclass)
      AND 'search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]))
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid='public.ut_validate_petrol_pump_payment_tenant(uuid)'::pg_catalog.regprocedure
      AND procedure_row.prosecdef AND procedure_row.provolatile='v'
      AND procedure_row.proowner=(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
      AND 'search_path=public, pg_temp'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]))
  ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_TENANT_HELPER_SECURITY_DRIFT';
  END IF;
  IF pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_statement(uuid,uuid)') IS NOT NULL
     OR pg_catalog.to_regprocedure('public.ut_capture_loading_diesel_legacy_paid()') IS NOT NULL
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace
         AND procedure_row.proname='get_petrol_pump_vehicle_diesel_statement'
     )
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_trigger trigger_row
       WHERE trigger_row.tgrelid='public.diesel_entries'::pg_catalog.regclass
         AND trigger_row.tgname='diesel_entries_capture_loading_legacy_paid'
         AND NOT trigger_row.tgisinternal
     ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_OBJECT_NAME_COLLISION';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid=payment_rpc AND procedure_row.prosecdef
      AND procedure_row.proowner=(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
      AND 'search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]))
      AND pg_catalog.has_function_privilege('authenticated',payment_rpc,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',payment_rpc,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',payment_rpc,'EXECUTE')
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid=outstanding_rpc AND procedure_row.prosecdef
      AND procedure_row.proowner=(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
      AND 'search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]))
      AND pg_catalog.has_function_privilege('authenticated',outstanding_rpc,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',outstanding_rpc,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('service_role',outstanding_rpc,'EXECUTE')
  ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_RPC_SECURITY_DRIFT';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.petrol_pump_payment_allocations allocation
    JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
    JOIN public.diesel_entries diesel ON diesel.id=allocation.diesel_entry_id
    WHERE payment.petrol_pump_id IS DISTINCT FROM diesel.petrol_pump_id
  ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_CROSS_PUMP_ALLOCATION';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM public.petrol_pump_payment_diesel_targets target
    JOIN public.manual_voucher_diesel_initial_payments initial_link
      ON initial_link.payment_id=target.payment_id
  ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_PAYMENT_HAS_MULTIPLE_PROVENANCE_LINKS';
  END IF;

  -- A Loading row's remainder after independently recorded allocations is its
  -- legacy Paid Amount only when all source, tenant, status, and balance facts
  -- reconcile. Otherwise stop rather than infer an amount.
  IF EXISTS (
    SELECT 1
    FROM public.diesel_entries diesel
    LEFT JOIN public.loadings loading ON loading.id=diesel.loading_id
    LEFT JOIN public.vehicles vehicle ON vehicle.id=diesel.vehicle_id
    LEFT JOIN public.expenses voucher ON voucher.id=diesel.expense_id
    LEFT JOIN public.expense_items item
      ON item.id=diesel.expense_item_id AND item.expense_id=diesel.expense_id
    LEFT JOIN LATERAL (
      SELECT coalesce(pg_catalog.sum(allocation.amount),0)::numeric(14,2) AS allocated
      FROM public.petrol_pump_payment_allocations allocation
      WHERE allocation.diesel_entry_id=diesel.id
    ) allocation_total ON true
    WHERE diesel.loading_id IS NOT NULL
      AND (
        diesel.manual_voucher_id IS NOT NULL
        OR loading.id IS NULL OR loading.vehicle_id IS DISTINCT FROM diesel.vehicle_id
        OR vehicle.id IS NULL OR vehicle.adda_id IS NULL
        OR voucher.id IS NULL OR item.id IS NULL
        OR item.expense_type IS DISTINCT FROM 'Fuel'
        OR item.expense_class IS DISTINCT FROM 'regular_trip'
        OR item.amount IS DISTINCT FROM diesel.total_amount
        OR NOT (voucher.loading_id=diesel.loading_id OR EXISTS (
          SELECT 1 FROM public.voucher_loadings link
          WHERE link.voucher_id=diesel.expense_id AND link.loading_id=diesel.loading_id
        ))
        OR public.ut_diesel_pump_source_adda(diesel.petrol_pump_id) IS DISTINCT FROM vehicle.adda_id
        OR diesel.total_amount IS NULL OR diesel.total_amount<0
        OR diesel.paid_amount IS NULL OR diesel.paid_amount<allocation_total.allocated
        OR diesel.paid_amount>diesel.total_amount
        OR diesel.remaining_amount IS DISTINCT FROM diesel.total_amount-diesel.paid_amount
        OR diesel.payment_status IS DISTINCT FROM CASE
          WHEN diesel.paid_amount<=0 THEN 'Unpaid'
          WHEN diesel.paid_amount>=diesel.total_amount THEN 'Paid'
          ELSE 'Partial' END
      )
  ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_LOADING_RECONCILIATION_REQUIRED';
  END IF;

  -- Manual initial-payment rows are payment provenance, not an extra amount.
  -- Each active payment must already be represented exactly once by its
  -- authoritative allocation to the same Diesel entry.
  IF EXISTS (
    SELECT 1
    FROM public.manual_voucher_diesel_initial_payments initial_link
    LEFT JOIN public.petrol_pump_payment_allocations allocation
      ON allocation.payment_id=initial_link.payment_id
     AND allocation.diesel_entry_id=initial_link.diesel_entry_id
    WHERE initial_link.correction_status='active'
      AND (initial_link.payment_id IS NULL
        OR allocation.payment_id IS NULL
        OR allocation.amount IS DISTINCT FROM initial_link.paid_amount)
  ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_MANUAL_PROVENANCE_ALLOCATION_MISMATCH';
  END IF;

  -- Non-Loading Manual Diesel has no legacy baseline; its paid amount must be
  -- fully accounted for by the separate payment allocation ledger.
  IF EXISTS (
    SELECT 1
    FROM public.diesel_entries diesel
    LEFT JOIN LATERAL (
      SELECT coalesce(pg_catalog.sum(allocation.amount),0)::numeric(14,2) AS allocated
      FROM public.petrol_pump_payment_allocations allocation
      WHERE allocation.diesel_entry_id=diesel.id
    ) allocation_total ON true
    WHERE diesel.loading_id IS NULL AND diesel.manual_voucher_id IS NOT NULL
      AND (diesel.paid_amount IS DISTINCT FROM allocation_total.allocated
        OR diesel.remaining_amount IS DISTINCT FROM diesel.total_amount-diesel.paid_amount
        OR diesel.payment_status IS DISTINCT FROM CASE
          WHEN diesel.paid_amount<=0 THEN 'Unpaid'
          WHEN diesel.paid_amount>=diesel.total_amount THEN 'Paid'
          ELSE 'Partial' END)
  ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_MANUAL_BALANCE_DRIFT';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.diesel_entries diesel
    WHERE (diesel.loading_id IS NULL)=(diesel.manual_voucher_id IS NULL)
  ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_SOURCE_CONTEXT_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute attribute_row
    WHERE attribute_row.attrelid='public.diesel_entries'::pg_catalog.regclass
      AND attribute_row.attname='legacy_paid_amount'
      AND attribute_row.attnum>0 AND NOT attribute_row.attisdropped
      AND (attribute_row.atttypid<>'numeric'::pg_catalog.regtype
        OR pg_catalog.format_type(attribute_row.atttypid,attribute_row.atttypmod)<>'numeric(14,2)'
        OR NOT attribute_row.attnotnull)
  ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_EXISTING_COLUMN_CONFLICT';
  END IF;
END;
$preflight$;

ALTER TABLE public.diesel_entries
  ADD COLUMN IF NOT EXISTS legacy_paid_amount numeric(14,2) NOT NULL DEFAULT 0;
ALTER TABLE public.diesel_entries
  ALTER COLUMN legacy_paid_amount SET DEFAULT 0;

-- This is a reconciliation assignment, not an additive update, so it is safe
-- to repeat: allocation values are not folded into the legacy baseline.
UPDATE public.diesel_entries diesel
SET legacy_paid_amount=CASE
  WHEN diesel.loading_id IS NOT NULL AND diesel.manual_voucher_id IS NULL
    THEN diesel.paid_amount-coalesce((
      SELECT pg_catalog.sum(allocation.amount)
      FROM public.petrol_pump_payment_allocations allocation
      WHERE allocation.diesel_entry_id=diesel.id
    ),0)
  ELSE 0
END
WHERE diesel.loading_id IS NOT NULL AND diesel.manual_voucher_id IS NULL;

DO $constraint$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint constraint_row
    WHERE constraint_row.conrelid='public.diesel_entries'::pg_catalog.regclass
      AND constraint_row.conname='diesel_entries_legacy_paid_source_check'
  ) THEN
    ALTER TABLE public.diesel_entries
      ADD CONSTRAINT diesel_entries_legacy_paid_source_check CHECK (
        legacy_paid_amount>=0 AND legacy_paid_amount<=total_amount
        AND ((loading_id IS NOT NULL AND manual_voucher_id IS NULL)
          OR (loading_id IS NULL AND manual_voucher_id IS NOT NULL AND legacy_paid_amount=0))
      ) NOT VALID;
  END IF;
END;
$constraint$;
ALTER TABLE public.diesel_entries VALIDATE CONSTRAINT diesel_entries_legacy_paid_source_check;

CREATE OR REPLACE FUNCTION public.ut_capture_loading_diesel_legacy_paid()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
BEGIN
  IF NEW.loading_id IS NOT NULL AND NEW.manual_voucher_id IS NULL THEN
    IF NEW.paid_amount IS NULL OR NEW.paid_amount<0 OR NEW.paid_amount>NEW.total_amount THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_LEGACY_PAID_LOADING_AMOUNT_INVALID';
    END IF;
    NEW.legacy_paid_amount:=NEW.paid_amount;
  ELSIF NEW.loading_id IS NULL AND NEW.manual_voucher_id IS NOT NULL THEN
    IF coalesce(NEW.paid_amount,0)<>0 THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_MANUAL_PAID_MUST_USE_PAYMENT_ALLOCATION';
    END IF;
    NEW.legacy_paid_amount:=0;
  ELSE
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_LEGACY_PAID_SOURCE_CONTEXT_INVALID';
  END IF;
  RETURN NEW;
END;
$function$;
ALTER FUNCTION public.ut_capture_loading_diesel_legacy_paid() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.ut_capture_loading_diesel_legacy_paid() FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS diesel_entries_capture_loading_legacy_paid ON public.diesel_entries;
CREATE TRIGGER diesel_entries_capture_loading_legacy_paid
BEFORE INSERT ON public.diesel_entries
FOR EACH ROW EXECUTE FUNCTION public.ut_capture_loading_diesel_legacy_paid();

-- Patch the two existing RPC bodies at exact expression anchors. CREATE OR
-- REPLACE keeps their signature and ACL/owner/security metadata; every other
-- function expression remains untouched.
DO $patch_outstanding_rpc$
DECLARE
  function_oid oid:=pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid)');
  before_row record;
  after_row record;
  old_source text;
  new_source text;
  ddl text;
BEGIN
  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.prosecdef,
         procedure_row.proconfig,procedure_row.provolatile,procedure_row.prosrc
  INTO before_row FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=function_oid;
  IF function_oid IS NULL OR NOT before_row.prosecdef OR before_row.provolatile<>'s'
     OR before_row.proowner<>(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
     OR 'search_path=""'<>ALL(coalesce(before_row.proconfig,ARRAY[]::text[])) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_OUTSTANDING_RPC_SECURITY_DRIFT';
  END IF;
  old_source:=before_row.prosrc;
  IF pg_catalog.strpos(old_source,'diesel.paid_amount IS DISTINCT FROM (diesel.legacy_paid_amount + allocation_total.allocated)')=0 THEN
    IF pg_catalog.strpos(old_source,'diesel.paid_amount IS DISTINCT FROM allocation_total.allocated')=0
       OR pg_catalog.strpos(old_source,'diesel.remaining_amount IS DISTINCT FROM diesel.total_amount-allocation_total.allocated')=0
       OR pg_catalog.strpos(old_source,'diesel.entry_date,diesel.total_amount,allocation_total.allocated,')=0
       OR pg_catalog.strpos(old_source,'diesel.total_amount-allocation_total.allocated,')=0
       OR pg_catalog.strpos(old_source,'CASE WHEN allocation_total.allocated=0 THEN')=0
       OR pg_catalog.strpos(old_source,'WHEN allocation_total.allocated=diesel.total_amount THEN')=0 THEN
      RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_OUTSTANDING_RPC_BODY_DRIFT';
    END IF;
    new_source:=pg_catalog.replace(old_source,
      'diesel.paid_amount IS DISTINCT FROM allocation_total.allocated',
      'diesel.paid_amount IS DISTINCT FROM (diesel.legacy_paid_amount + allocation_total.allocated)');
    new_source:=pg_catalog.replace(new_source,
      'diesel.remaining_amount IS DISTINCT FROM diesel.total_amount-allocation_total.allocated',
      'diesel.remaining_amount IS DISTINCT FROM diesel.total_amount-diesel.legacy_paid_amount-allocation_total.allocated');
    new_source:=pg_catalog.replace(new_source,
      'diesel.entry_date,diesel.total_amount,allocation_total.allocated,',
      'diesel.entry_date,diesel.total_amount,diesel.legacy_paid_amount+allocation_total.allocated,');
    new_source:=pg_catalog.replace(new_source,
      'diesel.total_amount-allocation_total.allocated,',
      'diesel.total_amount-diesel.legacy_paid_amount-allocation_total.allocated,');
    new_source:=pg_catalog.replace(new_source,
      'CASE WHEN allocation_total.allocated=0 THEN',
      'CASE WHEN diesel.legacy_paid_amount+allocation_total.allocated=0 THEN');
    new_source:=pg_catalog.replace(new_source,
      'WHEN allocation_total.allocated=diesel.total_amount THEN',
      'WHEN diesel.legacy_paid_amount+allocation_total.allocated=diesel.total_amount THEN');
    ddl:=pg_catalog.replace(pg_catalog.pg_get_functiondef(function_oid),old_source,new_source);
    IF ddl=pg_catalog.pg_get_functiondef(function_oid) THEN
      RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_OUTSTANDING_RPC_REPLACEMENT_FAILED';
    END IF;
    EXECUTE ddl;
  END IF;
  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.prosecdef,
         procedure_row.proconfig,procedure_row.provolatile,procedure_row.prosrc
  INTO after_row FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=function_oid;
  IF after_row.proowner IS DISTINCT FROM before_row.proowner
     OR after_row.proacl IS DISTINCT FROM before_row.proacl
     OR after_row.prosecdef IS DISTINCT FROM before_row.prosecdef
     OR after_row.proconfig IS DISTINCT FROM before_row.proconfig
     OR after_row.provolatile IS DISTINCT FROM before_row.provolatile
     OR pg_catalog.strpos(after_row.prosrc,'diesel.paid_amount IS DISTINCT FROM (diesel.legacy_paid_amount + allocation_total.allocated)')=0
     OR pg_catalog.strpos(after_row.prosrc,'diesel.remaining_amount IS DISTINCT FROM diesel.total_amount-diesel.legacy_paid_amount-allocation_total.allocated')=0
     OR pg_catalog.strpos(after_row.prosrc,'diesel.entry_date,diesel.total_amount,diesel.legacy_paid_amount+allocation_total.allocated,')=0
     OR pg_catalog.strpos(after_row.prosrc,'diesel.total_amount-diesel.legacy_paid_amount-allocation_total.allocated,')=0
     OR pg_catalog.strpos(after_row.prosrc,'CASE WHEN diesel.legacy_paid_amount+allocation_total.allocated=0 THEN')=0
     OR pg_catalog.strpos(after_row.prosrc,'WHEN diesel.legacy_paid_amount+allocation_total.allocated=diesel.total_amount THEN')=0 THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_OUTSTANDING_RPC_POSTCONDITION_FAILED';
  END IF;
END;
$patch_outstanding_rpc$;

DO $patch_installment_rpc$
DECLARE
  function_oid oid:=pg_catalog.to_regprocedure(
    'public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)'
  );
  before_row record;
  after_row record;
  old_source text;
  new_source text;
  ddl text;
BEGIN
  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.prosecdef,
         procedure_row.proconfig,procedure_row.provolatile,procedure_row.prosrc
  INTO before_row FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=function_oid;
  IF function_oid IS NULL OR NOT before_row.prosecdef OR before_row.provolatile<>'v'
     OR before_row.proowner<>(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
     OR 'search_path=""'<>ALL(coalesce(before_row.proconfig,ARRAY[]::text[])) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_INSTALLMENT_RPC_SECURITY_DRIFT';
  END IF;
  old_source:=before_row.prosrc;
  IF pg_catalog.strpos(old_source,'diesel_row.paid_amount IS DISTINCT FROM (diesel_row.legacy_paid_amount + allocated)')=0 THEN
    IF pg_catalog.strpos(old_source,'diesel_row.paid_amount IS DISTINCT FROM allocated')=0
       OR pg_catalog.strpos(old_source,'diesel_row.remaining_amount IS DISTINCT FROM diesel_row.total_amount-allocated')=0
       OR pg_catalog.strpos(old_source,'remaining:=diesel_row.total_amount-allocated;')=0
       OR pg_catalog.strpos(old_source,'saved_paid IS DISTINCT FROM allocated+normalized_amount')=0
       OR pg_catalog.strpos(old_source,'saved_remaining IS DISTINCT FROM diesel_row.total_amount-allocated-normalized_amount')=0 THEN
      RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_INSTALLMENT_RPC_BODY_DRIFT';
    END IF;
    new_source:=pg_catalog.replace(old_source,
      'diesel_row.paid_amount IS DISTINCT FROM allocated',
      'diesel_row.paid_amount IS DISTINCT FROM (diesel_row.legacy_paid_amount + allocated)');
    new_source:=pg_catalog.replace(new_source,
      'diesel_row.remaining_amount IS DISTINCT FROM diesel_row.total_amount-allocated',
      'diesel_row.remaining_amount IS DISTINCT FROM diesel_row.total_amount-diesel_row.legacy_paid_amount-allocated');
    new_source:=pg_catalog.replace(new_source,
      'remaining:=diesel_row.total_amount-allocated;',
      'remaining:=diesel_row.total_amount-diesel_row.legacy_paid_amount-allocated;');
    new_source:=pg_catalog.replace(new_source,
      'saved_paid IS DISTINCT FROM allocated+normalized_amount',
      'saved_paid IS DISTINCT FROM diesel_row.legacy_paid_amount+allocated+normalized_amount');
    new_source:=pg_catalog.replace(new_source,
      'saved_remaining IS DISTINCT FROM diesel_row.total_amount-allocated-normalized_amount',
      'saved_remaining IS DISTINCT FROM diesel_row.total_amount-diesel_row.legacy_paid_amount-allocated-normalized_amount');
    ddl:=pg_catalog.replace(pg_catalog.pg_get_functiondef(function_oid),old_source,new_source);
    IF ddl=pg_catalog.pg_get_functiondef(function_oid) THEN
      RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_INSTALLMENT_RPC_REPLACEMENT_FAILED';
    END IF;
    EXECUTE ddl;
  END IF;
  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.prosecdef,
         procedure_row.proconfig,procedure_row.provolatile,procedure_row.prosrc
  INTO after_row FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=function_oid;
  IF after_row.proowner IS DISTINCT FROM before_row.proowner
     OR after_row.proacl IS DISTINCT FROM before_row.proacl
     OR after_row.prosecdef IS DISTINCT FROM before_row.prosecdef
     OR after_row.proconfig IS DISTINCT FROM before_row.proconfig
     OR after_row.provolatile IS DISTINCT FROM before_row.provolatile
     OR pg_catalog.strpos(after_row.prosrc,'diesel_row.paid_amount IS DISTINCT FROM (diesel_row.legacy_paid_amount + allocated)')=0
     OR pg_catalog.strpos(after_row.prosrc,'diesel_row.remaining_amount IS DISTINCT FROM diesel_row.total_amount-diesel_row.legacy_paid_amount-allocated')=0
     OR pg_catalog.strpos(after_row.prosrc,'remaining:=diesel_row.total_amount-diesel_row.legacy_paid_amount-allocated;')=0
     OR pg_catalog.strpos(after_row.prosrc,'saved_paid IS DISTINCT FROM diesel_row.legacy_paid_amount+allocated+normalized_amount')=0
     OR pg_catalog.strpos(after_row.prosrc,'saved_remaining IS DISTINCT FROM diesel_row.total_amount-diesel_row.legacy_paid_amount-allocated-normalized_amount')=0 THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_INSTALLMENT_RPC_POSTCONDITION_FAILED';
  END IF;
END;
$patch_installment_rpc$;

CREATE OR REPLACE FUNCTION public.get_petrol_pump_vehicle_diesel_statement(
  p_petrol_pump_id uuid,
  p_adda_id uuid
)
RETURNS TABLE (
  diesel_entry_id bigint,
  petrol_pump_id uuid,
  vehicle_id uuid,
  vehicle_no text,
  voucher_id bigint,
  voucher_no text,
  diesel_reference text,
  entry_date date,
  total_amount numeric,
  legacy_paid_amount numeric,
  allocated_paid_amount numeric,
  effective_paid_amount numeric,
  remaining_amount numeric,
  payment_status text,
  last_payment_date date,
  payment_history jsonb
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  actor_id uuid:=auth.uid();
  actor_role text;
  actor_adda uuid;
  resolved_adda uuid;
BEGIN
  IF actor_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.profiles profile_row
    WHERE profile_row.id=actor_id AND profile_row.is_active=true
  ) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='AUTHENTICATION_REQUIRED';
  END IF;
  actor_role:=public.current_user_role();
  actor_adda:=public.current_user_adda_id();
  IF actor_role IS NULL OR actor_role NOT IN ('super_admin','adda_admin','operator') THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='PETROL_DIESEL_PAYMENT_ROLE_REQUIRED';
  END IF;
  IF p_adda_id IS NULL OR (actor_role<>'super_admin' AND p_adda_id IS DISTINCT FROM actor_adda) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='PETROL_DIESEL_PAYMENT_ADDA_REQUIRED';
  END IF;
  resolved_adda:=public.ut_validate_petrol_pump_payment_tenant(p_petrol_pump_id);
  IF resolved_adda IS DISTINCT FROM p_adda_id THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='PETROL_DIESEL_PAYMENT_PUMP_ADDA_MISMATCH';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.petrol_pump_payment_allocations allocation
    JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
    JOIN public.diesel_entries diesel ON diesel.id=allocation.diesel_entry_id
    WHERE diesel.petrol_pump_id=p_petrol_pump_id
      AND payment.petrol_pump_id IS DISTINCT FROM p_petrol_pump_id
  ) OR EXISTS (
    SELECT 1 FROM public.diesel_entries diesel
    JOIN public.vehicles vehicle ON vehicle.id=diesel.vehicle_id
    LEFT JOIN LATERAL (
      SELECT coalesce(pg_catalog.sum(allocation.amount),0)::numeric(14,2) AS allocated
      FROM public.petrol_pump_payment_allocations allocation
      JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
      WHERE allocation.diesel_entry_id=diesel.id
        AND payment.petrol_pump_id=p_petrol_pump_id
    ) allocation_total ON true
    WHERE diesel.petrol_pump_id=p_petrol_pump_id AND vehicle.adda_id=p_adda_id
      AND (diesel.paid_amount IS DISTINCT FROM diesel.legacy_paid_amount+allocation_total.allocated
        OR diesel.remaining_amount IS DISTINCT FROM diesel.total_amount-diesel.legacy_paid_amount-allocation_total.allocated
        OR diesel.legacy_paid_amount<0
        OR (diesel.manual_voucher_id IS NOT NULL AND diesel.legacy_paid_amount<>0))
  ) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_PAYMENT_ALLOCATION_STATE_DRIFT';
  END IF;

  RETURN QUERY
  SELECT diesel.id,diesel.petrol_pump_id,diesel.vehicle_id,vehicle.vehicle_no,
    diesel.expense_id,voucher.expense_no,
    coalesce(NULLIF(pg_catalog.btrim(diesel.slip_no),''),'Diesel #'||diesel.id::text),
    diesel.entry_date,diesel.total_amount,diesel.legacy_paid_amount,allocation_total.allocated,
    diesel.legacy_paid_amount+allocation_total.allocated,
    diesel.total_amount-diesel.legacy_paid_amount-allocation_total.allocated,
    CASE WHEN diesel.legacy_paid_amount+allocation_total.allocated=0 THEN 'Unpaid'
      WHEN diesel.legacy_paid_amount+allocation_total.allocated=diesel.total_amount THEN 'Paid'
      ELSE 'Partial' END,
    payment_history.last_date,coalesce(payment_history.history,'[]'::jsonb)
  FROM public.diesel_entries diesel
  JOIN public.vehicles vehicle ON vehicle.id=diesel.vehicle_id AND vehicle.adda_id=p_adda_id
  JOIN public.expenses voucher ON voucher.id=diesel.expense_id
  LEFT JOIN LATERAL (
    SELECT coalesce(pg_catalog.sum(allocation.amount),0)::numeric(14,2) AS allocated
    FROM public.petrol_pump_payment_allocations allocation
    JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
    WHERE allocation.diesel_entry_id=diesel.id AND payment.petrol_pump_id=p_petrol_pump_id
  ) allocation_total ON true
  LEFT JOIN LATERAL (
    SELECT pg_catalog.max(payment.payment_date) AS last_date,
      pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'payment_id',payment.id,'adda_id',p_adda_id,'petrol_pump_id',payment.petrol_pump_id,
        'vehicle_id',diesel.vehicle_id,'vehicle_no',vehicle.vehicle_no,
        'voucher_id',diesel.expense_id,'voucher_no',voucher.expense_no,
        'diesel_entry_id',diesel.id,'amount',allocation.amount,
        'payment_date',payment.payment_date,'payment_method',payment.payment_method,
        'reference_no',payment.reference_no,'remarks',payment.remarks,
        'created_by',coalesce(target.created_by::text,initial_link.created_by::text,
                              pg_catalog.to_jsonb(payment)->>'created_by'),
        'created_at',coalesce(target.created_at::text,pg_catalog.to_jsonb(payment)->>'created_at')
      ) ORDER BY payment.payment_date,payment.created_at,payment.id) AS history
    FROM public.petrol_pump_payment_allocations allocation
    JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
    LEFT JOIN public.petrol_pump_payment_diesel_targets target
      ON target.payment_id=payment.id AND target.diesel_entry_id=diesel.id
    LEFT JOIN public.manual_voucher_diesel_initial_payments initial_link
      ON initial_link.payment_id=payment.id AND initial_link.diesel_entry_id=diesel.id
        AND initial_link.correction_status='active'
    WHERE allocation.diesel_entry_id=diesel.id AND payment.petrol_pump_id=p_petrol_pump_id
  ) payment_history ON true
  WHERE diesel.petrol_pump_id=p_petrol_pump_id
  ORDER BY vehicle.vehicle_no,diesel.entry_date,diesel.id;
END;
$function$;
ALTER FUNCTION public.get_petrol_pump_vehicle_diesel_statement(uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.get_petrol_pump_vehicle_diesel_statement(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.get_petrol_pump_vehicle_diesel_statement(uuid,uuid) TO authenticated;

-- Match the established private accounting-function contract: browser roles
-- cannot execute the rebuild directly. Preserve service_role's effective
-- access only when it existed before this scoped reconciliation.
DO $rebuild_acl_reconciliation$
DECLARE
  rebuild_oid oid:=pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)');
  service_role_had_execute boolean;
BEGIN
  IF rebuild_oid IS NULL THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_REBUILD_SECURITY_POSTCONDITION_FAILED';
  END IF;
  service_role_had_execute:=pg_catalog.has_function_privilege('service_role',rebuild_oid,'EXECUTE');
  EXECUTE 'REVOKE ALL ON FUNCTION public.rebuild_petrol_pump_accounting(uuid) FROM PUBLIC, anon, authenticated';
  IF service_role_had_execute THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.rebuild_petrol_pump_accounting(uuid) TO service_role';
  END IF;
  IF pg_catalog.has_function_privilege('anon',rebuild_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated',rebuild_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',rebuild_oid,'EXECUTE') IS DISTINCT FROM service_role_had_execute THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_REBUILD_SECURITY_POSTCONDITION_FAILED';
  END IF;
END;
$rebuild_acl_reconciliation$;

DO $postconditions$
DECLARE
  trigger_oid oid;
  statement_oid oid:=pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_statement(uuid,uuid)');
  rebuild_oid oid:=pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)');
  rebuild_row record;
  rebuild_source text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute attribute_row
    WHERE attribute_row.attrelid='public.diesel_entries'::pg_catalog.regclass
      AND attribute_row.attname='legacy_paid_amount'
      AND attribute_row.atttypid='numeric'::pg_catalog.regtype
      AND pg_catalog.format_type(attribute_row.atttypid,attribute_row.atttypmod)='numeric(14,2)'
      AND attribute_row.attnotnull AND attribute_row.attnum>0 AND NOT attribute_row.attisdropped
      AND EXISTS (SELECT 1 FROM pg_catalog.pg_attrdef default_row
        WHERE default_row.adrelid=attribute_row.attrelid AND default_row.adnum=attribute_row.attnum
          AND pg_catalog.pg_get_expr(default_row.adbin,default_row.adrelid)='0')
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint constraint_row
    WHERE constraint_row.conrelid='public.diesel_entries'::pg_catalog.regclass
      AND constraint_row.conname='diesel_entries_legacy_paid_source_check'
      AND constraint_row.convalidated
  ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_SCHEMA_POSTCONDITION_FAILED';
  END IF;
  SELECT trigger_row.oid INTO trigger_oid FROM pg_catalog.pg_trigger trigger_row
  WHERE trigger_row.tgrelid='public.diesel_entries'::pg_catalog.regclass
    AND trigger_row.tgname='diesel_entries_capture_loading_legacy_paid'
    AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled IN ('O','A')
    AND trigger_row.tgtype=7
    AND trigger_row.tgfoid='public.ut_capture_loading_diesel_legacy_paid()'::pg_catalog.regprocedure;
  IF trigger_oid IS NULL OR statement_oid IS NULL
     OR NOT pg_catalog.has_function_privilege('authenticated',statement_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',statement_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',statement_oid,'EXECUTE')
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.oid=statement_oid AND procedure_row.prosecdef
         AND procedure_row.proowner=(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
         AND 'search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]))
         AND pg_catalog.strpos(procedure_row.prosrc,'legacy_paid_amount+allocation_total.allocated')>0
         AND pg_catalog.strpos(procedure_row.prosrc,'manual_voucher_diesel_initial_payments')>0
     ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_SECURITY_POSTCONDITION_FAILED';
  END IF;
  IF rebuild_oid IS NULL THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_REBUILD_BASELINE_CONTRACT_FAILED';
  END IF;
  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.provolatile,
         procedure_row.prosecdef,procedure_row.proconfig,procedure_row.prosrc
  INTO rebuild_row
  FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid=rebuild_oid;
  rebuild_source:=pg_catalog.regexp_replace(pg_catalog.lower(rebuild_row.prosrc),'[[:space:]]','','g');
  IF rebuild_oid IS NULL
     OR rebuild_row.proowner<>(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
     OR rebuild_row.provolatile<>'v'
     OR NOT rebuild_row.prosecdef
     OR NOT ('search_path=pg_catalog'=ANY(coalesce(rebuild_row.proconfig,ARRAY[]::text[])))
     OR pg_catalog.has_function_privilege('anon',rebuild_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated',rebuild_oid,'EXECUTE')
     OR pg_catalog.strpos(rebuild_source,'setpaid_amount=coalesce(diesel.paid_amount,0)-reversal_row.amount')=0
     OR pg_catalog.strpos(rebuild_source,'remaining_amount=coalesce(diesel.remaining_amount,0)+reversal_row.amount')=0
     OR pg_catalog.strpos(rebuild_source,'orderbydiesel.entry_date,diesel.id')=0
     OR pg_catalog.strpos(rebuild_source,'insertintopublic.petrol_pump_payment_allocations')=0
     OR pg_catalog.strpos(rebuild_source,'frompublic.petrol_pump_payment_diesel_targetsexact_link')=0
     OR pg_catalog.strpos(rebuild_source,'settlement_remaining:=settlement_remaining-applied_to_diesel')=0
     OR pg_catalog.strpos(rebuild_source,'insertintopublic.cashbook_entries')=0
     OR pg_catalog.strpos(rebuild_source,'deletefrompublic.cashbook_entriescashbook')=0
     OR pg_catalog.strpos(rebuild_source,'onconflict(reference_type,reference_id)')=0
     OR pg_catalog.strpos(rebuild_source,'legacy_paid_amount')>0 THEN
    RAISE EXCEPTION 'PETROL_DIESEL_LEGACY_PAID_REBUILD_BASELINE_CONTRACT_FAILED';
  END IF;
END;
$postconditions$;

NOTIFY pgrst,'reload schema';

COMMIT;
