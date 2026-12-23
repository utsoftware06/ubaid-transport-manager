BEGIN;

DO $preflight$
DECLARE
  required_relation text;
  required_column text;
  validator_oid oid:=pg_catalog.to_regprocedure('public.ut_validate_petrol_pump_payment_tenant(uuid)');
  rebuild_oid oid:=pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)');
BEGIN
  FOREACH required_relation IN ARRAY ARRAY[
    'public.profiles','public.addas','public.petrol_pumps','public.petrol_pump_payments',
    'public.petrol_pump_payment_allocations','public.diesel_entries','public.expenses',
    'public.expense_items','public.manual_voucher_details','public.vehicles','public.loadings',
    'public.bookings','public.voucher_loadings','public.cashbook_entries',
    'public.manual_voucher_diesel_initial_payments'
  ] LOOP
    IF pg_catalog.to_regclass(required_relation) IS NULL THEN
      RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_REQUIRED_RELATION_MISSING: %',required_relation;
    END IF;
  END LOOP;

  FOREACH required_column IN ARRAY ARRAY[
    'petrol_pumps.id','petrol_pumps.adda_id','petrol_pumps.opening_balance',
    'petrol_pump_payments.id','petrol_pump_payments.petrol_pump_id','petrol_pump_payments.payment_date',
    'petrol_pump_payments.amount','petrol_pump_payments.advance_used','petrol_pump_payments.payment_now',
    'petrol_pump_payments.payment_method','petrol_pump_payments.reference_no','petrol_pump_payments.remarks',
    'petrol_pump_payments.opening_applied','petrol_pump_payments.advance_created','petrol_pump_payments.created_at',
    'petrol_pump_payment_allocations.payment_id','petrol_pump_payment_allocations.diesel_entry_id','petrol_pump_payment_allocations.amount',
    'diesel_entries.id','diesel_entries.expense_id','diesel_entries.expense_item_id','diesel_entries.entry_date',
    'diesel_entries.petrol_pump_id','diesel_entries.vehicle_id','diesel_entries.loading_id','diesel_entries.manual_voucher_id',
    'diesel_entries.manual_request_id','diesel_entries.legacy_adda_id','diesel_entries.total_amount','diesel_entries.paid_amount',
    'diesel_entries.remaining_amount','diesel_entries.payment_status','diesel_entries.slip_no',
    'expenses.id','expenses.expense_no','expenses.voucher_source','expenses.loading_id','expenses.movement_group_id','expenses.archived_at',
    'expense_items.id','expense_items.expense_id','expense_items.expense_type','expense_items.expense_class','expense_items.amount',
    'manual_voucher_details.id','manual_voucher_details.voucher_id','manual_voucher_details.adda_id','manual_voucher_details.vehicle_id',
    'vehicles.id','vehicles.adda_id','vehicles.vehicle_no','loadings.id','loadings.booking_id','loadings.vehicle_id',
    'bookings.id','bookings.adda_id','voucher_loadings.voucher_id','voucher_loadings.loading_id',
    'manual_voucher_diesel_initial_payments.request_id','manual_voucher_diesel_initial_payments.payment_id',
    'manual_voucher_diesel_initial_payments.diesel_entry_id','manual_voucher_diesel_initial_payments.correction_status',
    'cashbook_entries.reference_type','cashbook_entries.reference_id','cashbook_entries.adda_id','cashbook_entries.amount'
  ] LOOP
    IF NOT EXISTS (
      SELECT 1 FROM information_schema.columns column_row
      WHERE column_row.table_schema='public'
        AND column_row.table_name=pg_catalog.split_part(required_column,'.',1)
        AND column_row.column_name=pg_catalog.split_part(required_column,'.',2)
    ) THEN
      RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_REQUIRED_COLUMN_MISSING: %',required_column;
    END IF;
  END LOOP;

  IF validator_oid IS NULL OR rebuild_oid IS NULL
     OR pg_catalog.to_regprocedure('public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_cashbook_assert_source_adda_id(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_REQUIRED_FUNCTION_MISSING';
  END IF;
  IF pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets') IS NOT NULL
     OR pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid)') IS NOT NULL
     OR pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)') IS NOT NULL
     OR pg_catalog.to_regprocedure('public.ut_guard_targeted_diesel_payment_immutable()') IS NOT NULL
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace
         AND procedure_row.proname IN (
           'get_petrol_pump_vehicle_diesel_outstanding',
           'create_petrol_pump_diesel_installment_payment',
           'ut_guard_targeted_diesel_payment_immutable'
         )
     )
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_class relation_row
       JOIN pg_catalog.pg_namespace namespace_row ON namespace_row.oid=relation_row.relnamespace
       WHERE namespace_row.nspname='public'
         AND relation_row.relname IN (
           'petrol_pump_payment_diesel_targets_pkey',
           'petrol_pump_payment_diesel_targets_payment_id_key',
           'petrol_pump_payment_diesel_targets_scope_idx',
           'petrol_pump_payment_diesel_targets_entry_idx'
         )
     )
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_trigger trigger_row
       WHERE trigger_row.tgrelid='public.petrol_pump_payments'::pg_catalog.regclass
         AND trigger_row.tgname='petrol_pump_targeted_diesel_payment_immutable'
         AND NOT trigger_row.tgisinternal
     ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_OBJECT_NAME_COLLISION';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_trigger trigger_row
    WHERE trigger_row.tgrelid='public.petrol_pump_payments'::pg_catalog.regclass
      AND trigger_row.tgname='diesel_settlement_after_pump_payment_change'
      AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled<>'D'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_trigger trigger_row
    WHERE trigger_row.tgrelid='public.petrol_pump_payments'::pg_catalog.regclass
      AND trigger_row.tgname='petrol_pump_payments_protect_accounting'
      AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled<>'D'
  ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_EXISTING_PAYMENT_TRIGGER_MISSING';
  END IF;
  IF EXISTS (
    SELECT initial_link.payment_id
    FROM public.manual_voucher_diesel_initial_payments initial_link
    WHERE initial_link.payment_id IS NOT NULL
    GROUP BY initial_link.payment_id HAVING pg_catalog.count(*)>1
  ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_DUPLICATE_LEGACY_TARGET_PAYMENT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.petrol_pump_payment_allocations allocation
    JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
    JOIN public.diesel_entries diesel ON diesel.id=allocation.diesel_entry_id
    WHERE payment.petrol_pump_id IS DISTINCT FROM diesel.petrol_pump_id
  ) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_CROSS_PUMP_ALLOCATION_EXISTS';
  END IF;
END;
$preflight$;

CREATE TABLE public.petrol_pump_payment_diesel_targets (
  request_id uuid PRIMARY KEY,
  payment_id bigint NOT NULL UNIQUE REFERENCES public.petrol_pump_payments(id) ON DELETE RESTRICT,
  petrol_pump_id uuid NOT NULL REFERENCES public.petrol_pumps(id) ON DELETE RESTRICT,
  adda_id uuid NOT NULL REFERENCES public.addas(id) ON DELETE RESTRICT,
  voucher_id bigint NOT NULL REFERENCES public.expenses(id) ON DELETE RESTRICT,
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE RESTRICT,
  diesel_entry_id bigint NOT NULL REFERENCES public.diesel_entries(id) ON DELETE RESTRICT,
  manual_voucher_id uuid NULL REFERENCES public.manual_voucher_details(id) ON DELETE RESTRICT,
  diesel_request_id uuid NULL,
  loading_id bigint NULL REFERENCES public.loadings(id) ON DELETE RESTRICT,
  legacy_adda_id uuid NULL REFERENCES public.addas(id) ON DELETE RESTRICT,
  entry_date date NOT NULL,
  diesel_total_amount numeric(14,2) NOT NULL CHECK (diesel_total_amount>0),
  payment_date date NOT NULL,
  amount numeric(14,2) NOT NULL CHECK (amount>0),
  payment_method text NOT NULL CHECK (payment_method IN ('Cash','Bank','Cheque','Online Transfer')),
  reference_no text NULL,
  remarks text NULL,
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CHECK ((manual_voucher_id IS NOT NULL) <> (loading_id IS NOT NULL))
);

ALTER TABLE public.petrol_pump_payment_diesel_targets OWNER TO postgres;
CREATE INDEX petrol_pump_payment_diesel_targets_scope_idx
  ON public.petrol_pump_payment_diesel_targets(adda_id,petrol_pump_id,vehicle_id,diesel_entry_id);
CREATE INDEX petrol_pump_payment_diesel_targets_entry_idx
  ON public.petrol_pump_payment_diesel_targets(diesel_entry_id,payment_date,payment_id);
ALTER TABLE public.petrol_pump_payment_diesel_targets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.petrol_pump_payment_diesel_targets FORCE ROW LEVEL SECURITY;
CREATE POLICY petrol_pump_payment_diesel_targets_select_own_adda
  ON public.petrol_pump_payment_diesel_targets FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles profile_row
      WHERE profile_row.id=auth.uid() AND profile_row.is_active=true
        AND (
          (profile_row.role='super_admin' AND public.is_super_admin())
          OR (profile_row.role IN ('adda_admin','operator')
              AND profile_row.adda_id=petrol_pump_payment_diesel_targets.adda_id
              AND profile_row.adda_id=public.current_user_adda_id())
        )
    )
  );
REVOKE ALL ON TABLE public.petrol_pump_payment_diesel_targets FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT(payment_id,adda_id,petrol_pump_id,voucher_id,vehicle_id,diesel_entry_id,entry_date,amount,payment_date,payment_method,reference_no,remarks)
  ON TABLE public.petrol_pump_payment_diesel_targets TO authenticated;

DO $replace_tenant_validator$
DECLARE
  validator_oid oid:=pg_catalog.to_regprocedure('public.ut_validate_petrol_pump_payment_tenant(uuid)');
  before_row record;
  after_row record;
  replacement_ddl constant text:=$ddl$
CREATE OR REPLACE FUNCTION public.ut_validate_petrol_pump_payment_tenant(
  p_petrol_pump_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  caller_role text;
  caller_adda uuid;
  source_adda uuid;
BEGIN
  caller_role:=public.current_user_role();
  caller_adda:=public.current_user_adda_id();
  IF auth.uid() IS NULL
     OR caller_role IS NULL
     OR caller_role NOT IN ('super_admin','adda_admin','operator')
     OR NOT EXISTS (
       SELECT 1 FROM public.profiles profile_row
       WHERE profile_row.id=auth.uid() AND profile_row.is_active=true
     ) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='unauthorized';
  END IF;
  IF p_petrol_pump_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.petrol_pumps pump WHERE pump.id=p_petrol_pump_id
  ) THEN
    RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='pump_not_found';
  END IF;

  source_adda:=public.ut_diesel_pump_source_adda(p_petrol_pump_id);
  IF source_adda IS NULL OR (
    caller_role<>'super_admin' AND source_adda IS DISTINCT FROM caller_adda
  ) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='invalid_tenant';
  END IF;
  RETURN source_adda;
END;
$function$;
$ddl$;
BEGIN
  IF validator_oid IS NULL THEN RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_TENANT_VALIDATOR_MISSING'; END IF;
  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.prosecdef,
         procedure_row.provolatile,procedure_row.proconfig
  INTO before_row FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=validator_oid;
  IF before_row.proowner<>(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
     OR NOT before_row.prosecdef OR before_row.provolatile<>'v'
     OR regexp_replace(coalesce(before_row.proconfig::text,''),'[{}," ]','','g')<>'search_path=publicpg_temp'
     OR pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)') IS NULL THEN
    RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_TENANT_VALIDATOR_SECURITY_DRIFT';
  END IF;
  EXECUTE replacement_ddl;
  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.prosecdef,
         procedure_row.provolatile,procedure_row.proconfig
  INTO after_row FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=validator_oid;
  IF after_row.proowner IS DISTINCT FROM before_row.proowner
     OR after_row.proacl IS DISTINCT FROM before_row.proacl
     OR after_row.prosecdef IS DISTINCT FROM before_row.prosecdef
     OR after_row.provolatile IS DISTINCT FROM before_row.provolatile
      OR after_row.proconfig IS DISTINCT FROM before_row.proconfig THEN
    RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_TENANT_VALIDATOR_POSTCONDITION_FAILED';
  END IF;
END;
$replace_tenant_validator$;

-- Extend the existing authoritative rebuild in-place. The reverse replacements
-- below prove that every other part, including opening dues, Cashbook sync, and
-- generic FIFO, is byte-for-byte unchanged.
DO $extend_accounting_rebuild$
DECLARE
  rebuild_oid oid:=pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)');
  before_row record;
  after_row record;
  rebuild_ddl text;
  rebuild_before text;
  rebuild_after text;
  restored_source text;
  old_declaration constant text:=$old$targeted_payment public.manual_voucher_diesel_initial_payments%ROWTYPE;$old$;
  new_declaration constant text:=$new$targeted_payment record;$new$;
  old_selection constant text:=$old$
    SELECT link.* INTO targeted_payment
    FROM public.manual_voucher_diesel_initial_payments link
    WHERE link.payment_id=payment_row.id;$old$;
  new_selection constant text:=$new$
    SELECT mapping.* INTO targeted_payment
    FROM (
      SELECT 'manual_initial'::text AS target_type,
             link.request_id AS request_id,link.request_id AS diesel_request_id,
             link.voucher_id,link.manual_voucher_id,link.adda_id,link.vehicle_id,
             link.diesel_entry_id,NULL::uuid AS petrol_pump_id,
             NULL::bigint AS loading_id,NULL::uuid AS legacy_adda_id,
             NULL::date AS entry_date,NULL::numeric(14,2) AS diesel_total_amount,
             link.payment_id,link.payment_date,link.paid_amount,
             link.payment_method,link.reference_no,link.payment_remarks,
             link.correction_status
      FROM public.manual_voucher_diesel_initial_payments link
      WHERE link.payment_id=payment_row.id
      UNION ALL
      SELECT 'exact_entry'::text AS target_type,
             target.request_id,target.diesel_request_id,target.voucher_id,
             target.manual_voucher_id,target.adda_id,target.vehicle_id,
             target.diesel_entry_id,target.petrol_pump_id,target.loading_id,
             target.legacy_adda_id,target.entry_date,target.diesel_total_amount,
             target.payment_id,target.payment_date,target.amount,
             target.payment_method,target.reference_no,target.remarks,'active'::text
      FROM public.petrol_pump_payment_diesel_targets target
      WHERE target.payment_id=payment_row.id
    ) mapping;$new$;
  old_validation constant text:=$old$
      SELECT diesel.id,diesel.remaining_amount,diesel.total_amount,
             diesel.petrol_pump_id,diesel.manual_voucher_id,diesel.vehicle_id,
             diesel.expense_id,diesel.manual_request_id,detail.adda_id
      INTO targeted_diesel
      FROM public.diesel_entries diesel
      JOIN public.manual_voucher_details detail
        ON detail.id=diesel.manual_voucher_id
      JOIN public.vehicles vehicle
        ON vehicle.id=diesel.vehicle_id AND vehicle.adda_id=detail.adda_id
      JOIN public.expense_items item
        ON item.id=diesel.expense_item_id
       AND item.expense_id=diesel.expense_id
       AND item.expense_type='Fuel'
       AND item.expense_class='regular_trip'
       AND item.amount=diesel.total_amount
      WHERE diesel.id=targeted_payment.diesel_entry_id
        AND diesel.petrol_pump_id=p_petrol_pump_id
        AND diesel.loading_id IS NULL
        AND diesel.manual_voucher_id=targeted_payment.manual_voucher_id
        AND diesel.manual_request_id=targeted_payment.request_id
        AND diesel.expense_id=targeted_payment.voucher_id
        AND diesel.vehicle_id=targeted_payment.vehicle_id
        AND detail.voucher_id=targeted_payment.voucher_id
        AND detail.adda_id=targeted_payment.adda_id
        AND detail.vehicle_id=targeted_payment.vehicle_id;
      IF NOT FOUND OR targeted_diesel.adda_id IS DISTINCT FROM source_adda THEN
        RAISE EXCEPTION USING ERRCODE='23514',
          MESSAGE='MANUAL_DIESEL_SELECTED_PAYMENT_TARGET_CONTEXT_DRIFT';
      END IF;$old$;
  new_validation constant text:=$new$
      IF targeted_payment.target_type='manual_initial' THEN
        SELECT diesel.id,diesel.remaining_amount,diesel.total_amount,
               diesel.petrol_pump_id,diesel.manual_voucher_id,diesel.vehicle_id,
               diesel.expense_id,diesel.manual_request_id,detail.adda_id
        INTO targeted_diesel
        FROM public.diesel_entries diesel
        JOIN public.manual_voucher_details detail ON detail.id=diesel.manual_voucher_id
        JOIN public.vehicles vehicle ON vehicle.id=diesel.vehicle_id AND vehicle.adda_id=detail.adda_id
        JOIN public.expense_items item ON item.id=diesel.expense_item_id
          AND item.expense_id=diesel.expense_id AND item.expense_type='Fuel'
          AND item.expense_class='regular_trip' AND item.amount=diesel.total_amount
        WHERE diesel.id=targeted_payment.diesel_entry_id
          AND diesel.petrol_pump_id=p_petrol_pump_id AND diesel.loading_id IS NULL
          AND diesel.manual_voucher_id=targeted_payment.manual_voucher_id
          AND diesel.manual_request_id=targeted_payment.diesel_request_id
          AND diesel.expense_id=targeted_payment.voucher_id
          AND diesel.vehicle_id=targeted_payment.vehicle_id
          AND detail.voucher_id=targeted_payment.voucher_id
          AND detail.adda_id=targeted_payment.adda_id
          AND detail.vehicle_id=targeted_payment.vehicle_id;
        IF NOT FOUND OR targeted_diesel.adda_id IS DISTINCT FROM source_adda THEN
          RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_DIESEL_SELECTED_PAYMENT_TARGET_CONTEXT_DRIFT';
        END IF;
      ELSE
        SELECT diesel.id,diesel.remaining_amount,diesel.total_amount,
               diesel.petrol_pump_id,diesel.manual_voucher_id,diesel.vehicle_id,
               diesel.expense_id,diesel.manual_request_id,
               public.ut_diesel_pump_source_adda(diesel.petrol_pump_id) AS adda_id
        INTO targeted_diesel
        FROM public.diesel_entries diesel
        JOIN public.vehicles vehicle ON vehicle.id=diesel.vehicle_id
          AND vehicle.adda_id=targeted_payment.adda_id
        JOIN public.expenses voucher ON voucher.id=diesel.expense_id
        JOIN public.expense_items item ON item.id=diesel.expense_item_id
          AND item.expense_id=diesel.expense_id AND item.expense_type='Fuel'
          AND item.expense_class='regular_trip' AND item.amount=diesel.total_amount
        LEFT JOIN public.manual_voucher_details detail ON detail.id=diesel.manual_voucher_id
        LEFT JOIN public.loadings loading ON loading.id=diesel.loading_id
        LEFT JOIN public.bookings booking ON booking.id=loading.booking_id
        WHERE diesel.id=targeted_payment.diesel_entry_id
          AND diesel.petrol_pump_id=p_petrol_pump_id
          AND diesel.expense_id=targeted_payment.voucher_id
          AND diesel.vehicle_id=targeted_payment.vehicle_id
          AND diesel.entry_date=targeted_payment.entry_date
          AND diesel.total_amount=targeted_payment.diesel_total_amount
          AND diesel.manual_voucher_id IS NOT DISTINCT FROM targeted_payment.manual_voucher_id
          AND diesel.manual_request_id IS NOT DISTINCT FROM targeted_payment.diesel_request_id
          AND diesel.loading_id IS NOT DISTINCT FROM targeted_payment.loading_id
          AND diesel.legacy_adda_id IS NOT DISTINCT FROM targeted_payment.legacy_adda_id
          AND public.ut_diesel_pump_source_adda(diesel.petrol_pump_id)=targeted_payment.adda_id
          AND (
            (targeted_payment.manual_voucher_id IS NOT NULL
             AND diesel.loading_id IS NULL
             AND detail.voucher_id=diesel.expense_id
             AND detail.adda_id=targeted_payment.adda_id
             AND detail.vehicle_id=targeted_payment.vehicle_id
             AND voucher.voucher_source='manual'
             AND voucher.loading_id IS NULL AND voucher.movement_group_id IS NULL
             AND voucher.archived_at IS NULL)
            OR
            (targeted_payment.loading_id IS NOT NULL
             AND diesel.manual_voucher_id IS NULL
             AND loading.vehicle_id=targeted_payment.vehicle_id
             AND ((loading.booking_id IS NOT NULL AND booking.adda_id=targeted_payment.adda_id)
               OR (loading.booking_id IS NULL
                   AND diesel.legacy_adda_id=targeted_payment.adda_id
                   AND EXISTS (SELECT 1 FROM public.voucher_loadings voucher_loading
                               WHERE voucher_loading.voucher_id=diesel.expense_id
                                 AND voucher_loading.loading_id=diesel.loading_id)
                   AND (SELECT pg_catalog.count(*) FROM public.cashbook_entries cashbook
                        WHERE cashbook.loading_id=diesel.loading_id
                          AND cashbook.vehicle_id=diesel.vehicle_id
                          AND cashbook.adda_id=targeted_payment.adda_id
                          AND cashbook.reference_type='voucher'
                          AND cashbook.reference_id=diesel.expense_id::text)=1)))
          );
        IF NOT FOUND OR targeted_diesel.adda_id IS DISTINCT FROM targeted_payment.adda_id THEN
          RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_INSTALLMENT_TARGET_CONTEXT_DRIFT';
        END IF;
      END IF;$new$;
  old_fifo constant text:=$old$
          AND NOT EXISTS (
            SELECT 1
            FROM public.manual_voucher_diesel_initial_payments targeted_link
            JOIN public.petrol_pump_payments target_payment
              ON target_payment.id=targeted_link.payment_id
            WHERE targeted_link.diesel_entry_id=diesel.id
              AND target_payment.petrol_pump_id=p_petrol_pump_id
              AND (
                target_payment.payment_date>payment_row.payment_date
                OR (target_payment.payment_date=payment_row.payment_date
                    AND target_payment.created_at>payment_row.created_at)
                OR (target_payment.payment_date=payment_row.payment_date
                    AND target_payment.created_at=payment_row.created_at
                    AND target_payment.id>payment_row.id)
              )
          )$old$;
  new_fifo constant text:=$new$
          AND NOT EXISTS (
            SELECT 1
            FROM public.manual_voucher_diesel_initial_payments targeted_link
            JOIN public.petrol_pump_payments target_payment
              ON target_payment.id=targeted_link.payment_id
            WHERE targeted_link.diesel_entry_id=diesel.id
              AND target_payment.petrol_pump_id=p_petrol_pump_id
              AND (
                target_payment.payment_date>payment_row.payment_date
                OR (target_payment.payment_date=payment_row.payment_date
                    AND target_payment.created_at>payment_row.created_at)
                OR (target_payment.payment_date=payment_row.payment_date
                    AND target_payment.created_at=payment_row.created_at
                    AND target_payment.id>payment_row.id)
              )
          )
          AND NOT EXISTS (
            SELECT 1
            FROM public.petrol_pump_payment_diesel_targets exact_link
            JOIN public.petrol_pump_payments exact_payment ON exact_payment.id=exact_link.payment_id
            WHERE exact_link.diesel_entry_id=diesel.id
              AND exact_payment.petrol_pump_id=p_petrol_pump_id
              AND (exact_payment.payment_date>payment_row.payment_date
                OR (exact_payment.payment_date=payment_row.payment_date AND exact_payment.created_at>payment_row.created_at)
                OR (exact_payment.payment_date=payment_row.payment_date AND exact_payment.created_at=payment_row.created_at
                    AND exact_payment.id>payment_row.id))
          )$new$;
  matches integer;
  line_break text;
  old_selection_runtime text;
  new_selection_runtime text;
  old_validation_runtime text;
  new_validation_runtime text;
  old_fifo_runtime text;
  new_fifo_runtime text;
BEGIN
  IF rebuild_oid IS NULL THEN RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_REBUILD_MISSING'; END IF;
  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.provolatile,
         procedure_row.prosecdef,procedure_row.proconfig,procedure_row.prosrc
  INTO before_row FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=rebuild_oid;
  IF before_row.proowner<>(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
     OR NOT before_row.prosecdef OR before_row.provolatile<>'v'
     OR regexp_replace(coalesce(before_row.proconfig::text,''),'[{}," ]','','g')<>'search_path=pg_catalog' THEN
    RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_REBUILD_SECURITY_DRIFT';
  END IF;
  rebuild_before:=before_row.prosrc;
  rebuild_ddl:=pg_catalog.pg_get_functiondef(rebuild_oid);

  IF pg_catalog.strpos(pg_catalog.replace(rebuild_before,E'\r\n',''),E'\n')>0 THEN
    RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_REBUILD_MIXED_LINE_ENDINGS';
  END IF;
  line_break:=E'\n';
  IF pg_catalog.strpos(rebuild_before,E'\r\n')>0 THEN
    line_break:=E'\r\n';
  END IF;
  old_selection_runtime:=pg_catalog.replace(
    pg_catalog.replace(old_selection,E'\r\n',E'\n'),E'\n',line_break);
  new_selection_runtime:=pg_catalog.replace(
    pg_catalog.replace(new_selection,E'\r\n',E'\n'),E'\n',line_break);
  old_validation_runtime:=pg_catalog.replace(
    pg_catalog.replace(old_validation,E'\r\n',E'\n'),E'\n',line_break);
  new_validation_runtime:=pg_catalog.replace(
    pg_catalog.replace(new_validation,E'\r\n',E'\n'),E'\n',line_break);
  old_fifo_runtime:=pg_catalog.replace(
    pg_catalog.replace(old_fifo,E'\r\n',E'\n'),E'\n',line_break);
  new_fifo_runtime:=pg_catalog.replace(
    pg_catalog.replace(new_fifo,E'\r\n',E'\n'),E'\n',line_break);

  IF pg_catalog.strpos(rebuild_before,old_declaration)=0
     OR pg_catalog.strpos(rebuild_before,old_selection_runtime)=0
     OR pg_catalog.strpos(rebuild_before,old_validation_runtime)=0
     OR pg_catalog.strpos(rebuild_before,old_fifo_runtime)=0
     OR pg_catalog.strpos(rebuild_before,new_selection_runtime)>0 THEN
    RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_REBUILD_SOURCE_DRIFT';
  END IF;
  rebuild_ddl:=pg_catalog.replace(rebuild_ddl,old_declaration,new_declaration);
  rebuild_ddl:=pg_catalog.replace(rebuild_ddl,old_selection_runtime,new_selection_runtime);
  rebuild_ddl:=pg_catalog.replace(rebuild_ddl,old_validation_runtime,new_validation_runtime);
  rebuild_ddl:=pg_catalog.replace(rebuild_ddl,old_fifo_runtime,new_fifo_runtime);
  EXECUTE rebuild_ddl;

  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.provolatile,
         procedure_row.prosecdef,procedure_row.proconfig,procedure_row.prosrc
  INTO after_row FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=rebuild_oid;
  rebuild_after:=after_row.prosrc;
  restored_source:=pg_catalog.replace(rebuild_after,new_declaration,old_declaration);
  restored_source:=pg_catalog.replace(restored_source,new_selection_runtime,old_selection_runtime);
  restored_source:=pg_catalog.replace(restored_source,new_validation_runtime,old_validation_runtime);
  restored_source:=pg_catalog.replace(restored_source,new_fifo_runtime,old_fifo_runtime);
  IF restored_source IS DISTINCT FROM rebuild_before
     OR after_row.proowner IS DISTINCT FROM before_row.proowner
     OR after_row.proacl IS DISTINCT FROM before_row.proacl
     OR after_row.provolatile IS DISTINCT FROM before_row.provolatile
     OR after_row.prosecdef IS DISTINCT FROM before_row.prosecdef
     OR after_row.proconfig IS DISTINCT FROM before_row.proconfig THEN
    RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_REBUILD_POSTCONDITION_FAILED';
  END IF;
END;
$extend_accounting_rebuild$;

CREATE FUNCTION public.ut_guard_targeted_diesel_payment_immutable()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
BEGIN
  IF TG_OP='DELETE' THEN
    IF EXISTS (SELECT 1 FROM public.petrol_pump_payment_diesel_targets target WHERE target.payment_id=OLD.id) THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_INSTALLMENT_PAYMENT_DELETE_LOCKED';
    END IF;
    RETURN OLD;
  END IF;
  IF EXISTS (SELECT 1 FROM public.petrol_pump_payment_diesel_targets target WHERE target.payment_id=OLD.id) THEN
    IF NEW.petrol_pump_id IS DISTINCT FROM OLD.petrol_pump_id
       OR NEW.payment_date IS DISTINCT FROM OLD.payment_date
       OR NEW.amount IS DISTINCT FROM OLD.amount
       OR NEW.advance_used IS DISTINCT FROM OLD.advance_used
       OR NEW.payment_now IS DISTINCT FROM OLD.payment_now
       OR NEW.payment_method IS DISTINCT FROM OLD.payment_method
       OR NEW.reference_no IS DISTINCT FROM OLD.reference_no
       OR NEW.remarks IS DISTINCT FROM OLD.remarks THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_INSTALLMENT_PAYMENT_EDIT_LOCKED';
    END IF;
    IF pg_catalog.current_setting('ut.petrol_pump_payment_sync',true) IS DISTINCT FROM 'on' THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_INSTALLMENT_PAYMENT_EDIT_LOCKED';
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;
ALTER FUNCTION public.ut_guard_targeted_diesel_payment_immutable() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.ut_guard_targeted_diesel_payment_immutable() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER petrol_pump_targeted_diesel_payment_immutable
BEFORE UPDATE OR DELETE ON public.petrol_pump_payments
FOR EACH ROW EXECUTE FUNCTION public.ut_guard_targeted_diesel_payment_immutable();

CREATE FUNCTION public.get_petrol_pump_vehicle_diesel_outstanding(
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
  paid_amount numeric,
  remaining_amount numeric,
  payment_status text,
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
    SELECT 1 FROM public.profiles profile_row WHERE profile_row.id=actor_id AND profile_row.is_active=true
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
    SELECT 1 FROM public.diesel_entries diesel
    JOIN public.vehicles vehicle ON vehicle.id=diesel.vehicle_id
    LEFT JOIN LATERAL (
      SELECT coalesce(pg_catalog.sum(allocation.amount),0)::numeric(14,2) AS allocated
      FROM public.petrol_pump_payment_allocations allocation
      JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
      WHERE allocation.diesel_entry_id=diesel.id AND payment.petrol_pump_id=p_petrol_pump_id
    ) allocation_total ON true
    WHERE diesel.petrol_pump_id=p_petrol_pump_id AND vehicle.adda_id=p_adda_id
      AND (diesel.paid_amount IS DISTINCT FROM allocation_total.allocated
        OR diesel.remaining_amount IS DISTINCT FROM diesel.total_amount-allocation_total.allocated)
  ) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_PAYMENT_ALLOCATION_STATE_DRIFT';
  END IF;

  RETURN QUERY
  SELECT diesel.id,diesel.petrol_pump_id,diesel.vehicle_id,vehicle.vehicle_no,
         diesel.expense_id,voucher.expense_no,
         coalesce(NULLIF(pg_catalog.btrim(diesel.slip_no),''),'Diesel #'||diesel.id::text),
         diesel.entry_date,diesel.total_amount,allocation_total.allocated,
         diesel.total_amount-allocation_total.allocated,
         CASE WHEN allocation_total.allocated=0 THEN 'Unpaid'
              WHEN allocation_total.allocated=diesel.total_amount THEN 'Paid' ELSE 'Partial' END,
         coalesce(payment_history.history,'[]'::jsonb)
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
    SELECT pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'payment_id',payment.id,'payment_date',payment.payment_date,'amount',allocation.amount,
      'payment_method',payment.payment_method,'reference_no',payment.reference_no,
      'remarks',payment.remarks
    ) ORDER BY payment.payment_date,payment.created_at,payment.id) AS history
    FROM public.petrol_pump_payment_allocations allocation
    JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
    WHERE allocation.diesel_entry_id=diesel.id AND payment.petrol_pump_id=p_petrol_pump_id
  ) payment_history ON true
  WHERE diesel.petrol_pump_id=p_petrol_pump_id
  ORDER BY vehicle.vehicle_no,diesel.entry_date,diesel.id;
END;
$function$;
ALTER FUNCTION public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid) TO authenticated;

CREATE FUNCTION public.create_petrol_pump_diesel_installment_payment(
  p_request_id uuid,
  p_petrol_pump_id uuid,
  p_adda_id uuid,
  p_diesel_entry_id bigint,
  p_payment_date date,
  p_amount numeric,
  p_payment_method text,
  p_reference_no text,
  p_remarks text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  actor_id uuid:=auth.uid();
  actor_role text;
  resolved_adda uuid;
  pump_row public.petrol_pumps%ROWTYPE;
  diesel_row public.diesel_entries%ROWTYPE;
  existing_target public.petrol_pump_payment_diesel_targets%ROWTYPE;
  source_adda uuid;
  voucher_adda uuid;
  allocated numeric(14,2);
  remaining numeric(14,2);
  normalized_amount numeric(14,2):=pg_catalog.round(coalesce(p_amount,0),2)::numeric(14,2);
  normalized_reference text:=NULLIF(pg_catalog.btrim(p_reference_no),'');
  normalized_remarks text:=NULLIF(pg_catalog.btrim(p_remarks),'');
  saved_payment_id bigint;
  allocated_to_entry numeric(14,2);
  saved_paid numeric(14,2);
  saved_remaining numeric(14,2);
  payment_row public.petrol_pump_payments%ROWTYPE;
  cashbook_count bigint;
  cashbook_amount numeric(14,2);
  prior_allocations jsonb;
  rebuilt_prior_allocations jsonb;
BEGIN
  IF actor_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.profiles profile_row WHERE profile_row.id=actor_id AND profile_row.is_active=true
  ) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='AUTHENTICATION_REQUIRED';
  END IF;
  actor_role:=public.current_user_role();
  IF actor_role IS NULL OR actor_role NOT IN ('super_admin','adda_admin','operator') THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='PETROL_DIESEL_PAYMENT_ROLE_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_petrol_pump_id IS NULL OR p_adda_id IS NULL
     OR p_diesel_entry_id IS NULL OR p_payment_date IS NULL
     OR normalized_amount<=0 OR normalized_amount::text IN ('NaN','Infinity','-Infinity')
     OR normalized_amount<>coalesce(p_amount,0)
     OR p_payment_method IS NULL
     OR p_payment_method NOT IN ('Cash','Bank','Cheque','Online Transfer')
     OR NOT pg_catalog.isfinite(p_payment_date) THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='PETROL_DIESEL_INSTALLMENT_INPUT_INVALID';
  END IF;
  IF actor_role<>'super_admin' AND p_adda_id IS DISTINCT FROM public.current_user_adda_id() THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='PETROL_DIESEL_PAYMENT_ADDA_MISMATCH';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('diesel-installment-request:'||p_request_id::text,0));
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_petrol_pump_id::text,0));
  SELECT pump.* INTO pump_row FROM public.petrol_pumps pump
  WHERE pump.id=p_petrol_pump_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='pump_not_found'; END IF;
  resolved_adda:=public.ut_validate_petrol_pump_payment_tenant(p_petrol_pump_id);
  IF resolved_adda IS DISTINCT FROM p_adda_id OR pump_row.adda_id IS DISTINCT FROM p_adda_id THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='PETROL_DIESEL_PAYMENT_PUMP_ADDA_MISMATCH';
  END IF;

  SELECT target.* INTO existing_target
  FROM public.petrol_pump_payment_diesel_targets target
  WHERE target.request_id=p_request_id FOR UPDATE;
  IF FOUND THEN
    IF existing_target.created_by IS DISTINCT FROM actor_id
       OR existing_target.petrol_pump_id IS DISTINCT FROM p_petrol_pump_id
       OR existing_target.adda_id IS DISTINCT FROM p_adda_id
       OR existing_target.diesel_entry_id IS DISTINCT FROM p_diesel_entry_id
       OR existing_target.payment_date IS DISTINCT FROM p_payment_date
       OR existing_target.amount IS DISTINCT FROM normalized_amount
       OR existing_target.payment_method IS DISTINCT FROM p_payment_method
       OR existing_target.reference_no IS DISTINCT FROM normalized_reference
       OR existing_target.remarks IS DISTINCT FROM normalized_remarks THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_INSTALLMENT_REQUEST_REUSED';
    END IF;
    SELECT diesel.paid_amount,diesel.remaining_amount INTO saved_paid,saved_remaining
    FROM public.diesel_entries diesel WHERE diesel.id=p_diesel_entry_id
      AND diesel.petrol_pump_id=p_petrol_pump_id AND diesel.vehicle_id=existing_target.vehicle_id;
    IF NOT FOUND OR NOT EXISTS (
      SELECT 1 FROM public.petrol_pump_payment_allocations allocation
      WHERE allocation.payment_id=existing_target.payment_id
        AND allocation.diesel_entry_id=p_diesel_entry_id AND allocation.amount=normalized_amount
    ) THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_INSTALLMENT_RETRY_STATE_DRIFT';
    END IF;
    RETURN pg_catalog.jsonb_build_object(
      'payment_id',existing_target.payment_id,'diesel_entry_id',p_diesel_entry_id,
      'paid_amount',saved_paid,'remaining_amount',saved_remaining,'replayed',true
    );
  END IF;

  SELECT diesel.* INTO diesel_row FROM public.diesel_entries diesel
  WHERE diesel.id=p_diesel_entry_id AND diesel.petrol_pump_id=p_petrol_pump_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='diesel_entry_not_found'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.vehicles vehicle
    WHERE vehicle.id=diesel_row.vehicle_id AND vehicle.adda_id=p_adda_id
  ) THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='PETROL_DIESEL_PAYMENT_VEHICLE_ADDA_MISMATCH'; END IF;

  IF diesel_row.manual_voucher_id IS NOT NULL AND diesel_row.loading_id IS NULL THEN
    SELECT detail.adda_id INTO voucher_adda
    FROM public.manual_voucher_details detail
    JOIN public.expenses voucher ON voucher.id=detail.voucher_id
    WHERE detail.id=diesel_row.manual_voucher_id
      AND detail.voucher_id=diesel_row.expense_id
      AND detail.vehicle_id=diesel_row.vehicle_id
      AND voucher.voucher_source='manual' AND voucher.loading_id IS NULL
      AND voucher.movement_group_id IS NULL AND voucher.archived_at IS NULL;
    IF NOT FOUND OR voucher_adda IS DISTINCT FROM p_adda_id THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_PAYMENT_MANUAL_CONTEXT_INVALID';
    END IF;
  ELSIF diesel_row.loading_id IS NOT NULL AND diesel_row.manual_voucher_id IS NULL THEN
    SELECT booking.adda_id INTO voucher_adda
    FROM public.loadings loading
    JOIN public.bookings booking ON booking.id=loading.booking_id
    WHERE loading.id=diesel_row.loading_id AND loading.vehicle_id=diesel_row.vehicle_id;
    IF NOT FOUND THEN
      IF diesel_row.legacy_adda_id IS NULL
         OR public.ut_diesel_pump_source_adda(p_petrol_pump_id) IS DISTINCT FROM diesel_row.legacy_adda_id
         OR NOT EXISTS (
           SELECT 1 FROM public.voucher_loadings voucher_loading
           WHERE voucher_loading.voucher_id=diesel_row.expense_id
             AND voucher_loading.loading_id=diesel_row.loading_id
         ) OR (SELECT pg_catalog.count(*) FROM public.cashbook_entries cashbook
               WHERE cashbook.loading_id=diesel_row.loading_id
                 AND cashbook.vehicle_id=diesel_row.vehicle_id
                 AND cashbook.adda_id=diesel_row.legacy_adda_id
                 AND cashbook.reference_type='voucher'
                 AND cashbook.reference_id=diesel_row.expense_id::text)<>1 THEN
        RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_PAYMENT_LOADING_CONTEXT_INVALID';
      END IF;
      voucher_adda:=diesel_row.legacy_adda_id;
    END IF;
    IF voucher_adda IS DISTINCT FROM p_adda_id THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='PETROL_DIESEL_PAYMENT_LOADING_ADDA_MISMATCH';
    END IF;
  ELSE
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_PAYMENT_SOURCE_CONTEXT_INVALID';
  END IF;
  source_adda:=public.ut_diesel_pump_source_adda(p_petrol_pump_id);
  IF source_adda IS DISTINCT FROM p_adda_id OR voucher_adda IS DISTINCT FROM p_adda_id THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='PETROL_DIESEL_PAYMENT_SOURCE_ADDA_MISMATCH';
  END IF;

  SELECT coalesce(pg_catalog.sum(allocation.amount),0)::numeric(14,2)
  INTO allocated
  FROM public.petrol_pump_payment_allocations allocation
  JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
  WHERE allocation.diesel_entry_id=p_diesel_entry_id
    AND payment.petrol_pump_id=p_petrol_pump_id;
  IF EXISTS (
    SELECT 1 FROM public.petrol_pump_payment_allocations allocation
    JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
    WHERE allocation.diesel_entry_id=p_diesel_entry_id
      AND payment.petrol_pump_id IS DISTINCT FROM p_petrol_pump_id
  ) OR diesel_row.paid_amount IS DISTINCT FROM allocated
     OR diesel_row.remaining_amount IS DISTINCT FROM diesel_row.total_amount-allocated THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_PAYMENT_ALLOCATION_STATE_DRIFT';
  END IF;
  remaining:=diesel_row.total_amount-allocated;
  IF remaining<=0 THEN RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_ENTRY_ALREADY_SETTLED'; END IF;
  IF normalized_amount>remaining THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='PETROL_DIESEL_INSTALLMENT_EXCEEDS_OUTSTANDING'; END IF;

  -- Exact-target payments must not silently rewrite any allocation that
  -- existed before this request. This also protects historical FIFO when a
  -- user enters a backdated payment date: the full request rolls back if the
  -- authoritative rebuild would move an earlier allocation.
  SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_array(
           allocation.payment_id,allocation.diesel_entry_id,allocation.amount
         ) ORDER BY allocation.payment_id,allocation.diesel_entry_id), '[]'::jsonb)
  INTO prior_allocations
  FROM public.petrol_pump_payment_allocations allocation
  JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
  WHERE payment.petrol_pump_id=p_petrol_pump_id;

  saved_payment_id:=public.save_petrol_pump_payment(
    NULL,p_petrol_pump_id,p_payment_date,0,normalized_amount,
    p_payment_method,normalized_reference,normalized_remarks
  );
  INSERT INTO public.petrol_pump_payment_diesel_targets(
    request_id,payment_id,petrol_pump_id,adda_id,voucher_id,vehicle_id,diesel_entry_id,
    manual_voucher_id,diesel_request_id,loading_id,legacy_adda_id,entry_date,
    diesel_total_amount,payment_date,amount,payment_method,reference_no,remarks,created_by
  ) VALUES (
    p_request_id,saved_payment_id,p_petrol_pump_id,p_adda_id,diesel_row.expense_id,
    diesel_row.vehicle_id,p_diesel_entry_id,diesel_row.manual_voucher_id,diesel_row.manual_request_id,
    diesel_row.loading_id,diesel_row.legacy_adda_id,diesel_row.entry_date,
    diesel_row.total_amount,p_payment_date,normalized_amount,p_payment_method,
    normalized_reference,normalized_remarks,actor_id
  );
  PERFORM public.rebuild_petrol_pump_accounting(p_petrol_pump_id);

  SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_array(
           allocation.payment_id,allocation.diesel_entry_id,allocation.amount
         ) ORDER BY allocation.payment_id,allocation.diesel_entry_id), '[]'::jsonb)
  INTO rebuilt_prior_allocations
  FROM public.petrol_pump_payment_allocations allocation
  JOIN public.petrol_pump_payments payment ON payment.id=allocation.payment_id
  WHERE payment.petrol_pump_id=p_petrol_pump_id
    AND payment.id<>saved_payment_id;
  IF rebuilt_prior_allocations IS DISTINCT FROM prior_allocations THEN
    RAISE EXCEPTION USING ERRCODE='23514',
      MESSAGE='PETROL_DIESEL_INSTALLMENT_WOULD_REASSIGN_HISTORICAL_FIFO';
  END IF;

  SELECT coalesce(pg_catalog.sum(allocation.amount),0)::numeric(14,2)
  INTO allocated_to_entry FROM public.petrol_pump_payment_allocations allocation
  WHERE allocation.payment_id=saved_payment_id AND allocation.diesel_entry_id=p_diesel_entry_id;
  SELECT diesel.paid_amount,diesel.remaining_amount INTO saved_paid,saved_remaining
  FROM public.diesel_entries diesel WHERE diesel.id=p_diesel_entry_id FOR UPDATE;
  SELECT payment.* INTO payment_row FROM public.petrol_pump_payments payment
  WHERE payment.id=saved_payment_id;
  SELECT pg_catalog.count(*),coalesce(pg_catalog.max(cashbook.amount),0)::numeric(14,2)
  INTO cashbook_count,cashbook_amount
  FROM public.cashbook_entries cashbook
  WHERE cashbook.reference_type='petrol_pump_payment'
    AND cashbook.reference_id=saved_payment_id::text
    AND cashbook.adda_id=p_adda_id;
  IF allocated_to_entry IS DISTINCT FROM normalized_amount
     OR payment_row.payment_now IS DISTINCT FROM normalized_amount
     OR payment_row.advance_used IS DISTINCT FROM 0
     OR payment_row.opening_applied IS DISTINCT FROM 0
     OR payment_row.advance_created IS DISTINCT FROM 0
     OR cashbook_count<>1 OR cashbook_amount IS DISTINCT FROM normalized_amount
     OR saved_paid IS DISTINCT FROM allocated+normalized_amount
     OR saved_remaining IS DISTINCT FROM diesel_row.total_amount-allocated-normalized_amount THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_DIESEL_INSTALLMENT_ACCOUNTING_POSTCONDITION_FAILED';
  END IF;
  RETURN pg_catalog.jsonb_build_object(
    'payment_id',saved_payment_id,'diesel_entry_id',p_diesel_entry_id,
    'paid_amount',saved_paid,'remaining_amount',saved_remaining,'replayed',false
  );
END;
$function$;
ALTER FUNCTION public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text) TO authenticated;

ALTER FUNCTION public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid) OWNER TO postgres;
DO $postconditions$
DECLARE
  target_table oid:='public.petrol_pump_payment_diesel_targets'::pg_catalog.regclass;
  target_rpc oid:=pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)');
  read_rpc oid:=pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid)');
  trigger_oid oid;
BEGIN
  SELECT trigger_row.oid INTO trigger_oid FROM pg_catalog.pg_trigger trigger_row
  WHERE trigger_row.tgrelid='public.petrol_pump_payments'::pg_catalog.regclass
    AND trigger_row.tgname='petrol_pump_targeted_diesel_payment_immutable'
    AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled<>'D'
    AND trigger_row.tgtype=27
    AND trigger_row.tgfoid='public.ut_guard_targeted_diesel_payment_immutable()'::pg_catalog.regprocedure;
  IF target_table IS NULL OR target_rpc IS NULL OR read_rpc IS NULL OR trigger_oid IS NULL
     OR NOT (SELECT relation_row.relrowsecurity AND relation_row.relforcerowsecurity FROM pg_catalog.pg_class relation_row WHERE relation_row.oid=target_table)
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policy policy_row WHERE policy_row.polrelid=target_table AND policy_row.polname='petrol_pump_payment_diesel_targets_select_own_adda')
     OR EXISTS (SELECT 1 FROM pg_catalog.pg_policy policy_row WHERE policy_row.polrelid=target_table AND policy_row.polcmd<>'r')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_index index_row WHERE index_row.indrelid=target_table AND index_row.indisunique AND index_row.indisvalid AND index_row.indisready
         AND index_row.indpred IS NULL AND index_row.indnkeyatts=1
         AND index_row.indkey[0]=(SELECT attribute_row.attnum FROM pg_catalog.pg_attribute attribute_row
           WHERE attribute_row.attrelid=target_table AND attribute_row.attname='payment_id' AND NOT attribute_row.attisdropped))
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_index index_row WHERE index_row.indrelid=target_table
         AND NOT index_row.indisunique AND index_row.indisvalid AND index_row.indisready
         AND index_row.indpred IS NULL AND index_row.indnkeyatts=4
         AND index_row.indkey[0]=(SELECT attribute_row.attnum FROM pg_catalog.pg_attribute attribute_row WHERE attribute_row.attrelid=target_table AND attribute_row.attname='adda_id' AND NOT attribute_row.attisdropped)
         AND index_row.indkey[1]=(SELECT attribute_row.attnum FROM pg_catalog.pg_attribute attribute_row WHERE attribute_row.attrelid=target_table AND attribute_row.attname='petrol_pump_id' AND NOT attribute_row.attisdropped)
         AND index_row.indkey[2]=(SELECT attribute_row.attnum FROM pg_catalog.pg_attribute attribute_row WHERE attribute_row.attrelid=target_table AND attribute_row.attname='vehicle_id' AND NOT attribute_row.attisdropped)
         AND index_row.indkey[3]=(SELECT attribute_row.attnum FROM pg_catalog.pg_attribute attribute_row WHERE attribute_row.attrelid=target_table AND attribute_row.attname='diesel_entry_id' AND NOT attribute_row.attisdropped))
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_index index_row WHERE index_row.indrelid=target_table
         AND NOT index_row.indisunique AND index_row.indisvalid AND index_row.indisready
         AND index_row.indpred IS NULL AND index_row.indnkeyatts=3
         AND index_row.indkey[0]=(SELECT attribute_row.attnum FROM pg_catalog.pg_attribute attribute_row WHERE attribute_row.attrelid=target_table AND attribute_row.attname='diesel_entry_id' AND NOT attribute_row.attisdropped)
         AND index_row.indkey[1]=(SELECT attribute_row.attnum FROM pg_catalog.pg_attribute attribute_row WHERE attribute_row.attrelid=target_table AND attribute_row.attname='payment_date' AND NOT attribute_row.attisdropped)
         AND index_row.indkey[2]=(SELECT attribute_row.attnum FROM pg_catalog.pg_attribute attribute_row WHERE attribute_row.attrelid=target_table AND attribute_row.attname='payment_id' AND NOT attribute_row.attisdropped))
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_constraint constraint_row WHERE constraint_row.conrelid=target_table AND constraint_row.contype='c'
         AND pg_catalog.pg_get_constraintdef(constraint_row.oid) ILIKE '%manual_voucher_id%loading_id%')
     OR NOT pg_catalog.has_function_privilege('authenticated',target_rpc,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',target_rpc,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',target_rpc,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated',read_rpc,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',read_rpc,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',read_rpc,'EXECUTE')
     OR pg_catalog.has_table_privilege('anon',target_table,'SELECT')
     OR pg_catalog.has_table_privilege('authenticated',target_table,'INSERT')
     OR pg_catalog.has_table_privilege('authenticated',target_table,'UPDATE')
     OR pg_catalog.has_table_privilege('authenticated',target_table,'DELETE')
     OR pg_catalog.has_table_privilege('service_role',target_table,'SELECT')
     OR NOT pg_catalog.has_column_privilege('authenticated',target_table,'payment_id','SELECT')
     OR NOT pg_catalog.has_column_privilege('authenticated',target_table,'voucher_id','SELECT')
     OR NOT pg_catalog.has_column_privilege('authenticated',target_table,'vehicle_id','SELECT')
     OR NOT pg_catalog.has_column_privilege('authenticated',target_table,'diesel_entry_id','SELECT')
     OR pg_catalog.pg_get_triggerdef(trigger_oid) NOT ILIKE '%BEFORE DELETE OR UPDATE ON public.petrol_pump_payments%EXECUTE FUNCTION ut_guard_targeted_diesel_payment_immutable()%'
     OR (SELECT NOT procedure_row.prosecdef OR procedure_row.proowner<>(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
         OR NOT ('search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[])))
         FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=target_rpc)
     OR (SELECT NOT procedure_row.prosecdef OR procedure_row.proowner<>(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
         OR NOT ('search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[])))
         FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=read_rpc) THEN
    RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_POSTCONDITION_FAILED';
  END IF;
  IF (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row
      WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace
        AND procedure_row.proname IN ('create_petrol_pump_diesel_installment_payment','get_petrol_pump_vehicle_diesel_outstanding'))<>2 THEN
    RAISE EXCEPTION 'PETROL_DIESEL_INSTALLMENT_UNEXPECTED_RPC_OVERLOAD';
  END IF;
END;
$postconditions$;

NOTIFY pgrst, 'reload schema';

COMMIT;
