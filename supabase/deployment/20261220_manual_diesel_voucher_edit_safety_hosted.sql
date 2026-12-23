BEGIN;

DO $preflight$
DECLARE
  guard_oid oid:=pg_catalog.to_regprocedure('public.ut_guard_manual_voucher_phase2a()');
  item_writer_oid oid:=pg_catalog.to_regprocedure('public.save_manual_voucher_expense_items(bigint,jsonb)');
  acl_ok boolean;
  trigger_count integer;
BEGIN
  IF guard_oid IS NULL OR item_writer_oid IS NULL
     OR pg_catalog.to_regclass('public.expenses') IS NULL
     OR pg_catalog.to_regclass('public.expense_items') IS NULL
     OR pg_catalog.to_regclass('public.diesel_entries') IS NULL
     OR pg_catalog.to_regclass('public.manual_voucher_details') IS NULL
     OR pg_catalog.to_regclass('public.manual_voucher_diesel_initial_payments') IS NULL
     OR pg_catalog.to_regclass('public.petrol_pump_payment_allocations') IS NULL
     OR pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets') IS NULL THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_EDIT_REQUIRED_OBJECT_MISSING';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint constraint_row
    WHERE constraint_row.conrelid='public.diesel_entries'::pg_catalog.regclass
      AND constraint_row.conname='diesel_entries_expense_item_fkey'
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)=
        'FOREIGN KEY (expense_item_id) REFERENCES expense_items(id) ON DELETE CASCADE'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint constraint_row
    WHERE constraint_row.conrelid='public.manual_voucher_diesel_initial_payments'::pg_catalog.regclass
      AND constraint_row.conname='manual_voucher_diesel_initial_payments_diesel_entry_id_fkey'
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)=
        'FOREIGN KEY (diesel_entry_id) REFERENCES diesel_entries(id) ON DELETE RESTRICT'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint constraint_row
    WHERE constraint_row.conrelid='public.petrol_pump_payment_allocations'::pg_catalog.regclass
      AND constraint_row.conname='petrol_pump_payment_allocations_diesel_entry_id_fkey'
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)=
        'FOREIGN KEY (diesel_entry_id) REFERENCES diesel_entries(id) ON DELETE RESTRICT'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint constraint_row
    WHERE constraint_row.conrelid='public.petrol_pump_payment_diesel_targets'::pg_catalog.regclass
      AND constraint_row.conname='petrol_pump_payment_diesel_targets_diesel_entry_id_fkey'
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)=
        'FOREIGN KEY (diesel_entry_id) REFERENCES diesel_entries(id) ON DELETE RESTRICT'
  ) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_EDIT_PAYMENT_HISTORY_FK_CONTRACT_FAILED';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid=guard_oid
      AND procedure_row.prorettype='pg_catalog.trigger'::pg_catalog.regtype
      AND procedure_row.prosecdef
      AND procedure_row.provolatile='v'
      AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
      AND procedure_row.proconfig=ARRAY['search_path=""']::text[]
      AND procedure_row.prosrc LIKE '%v_manual:=OLD.voucher_source=%'
      AND procedure_row.prosrc LIKE '%v_manual:=NEW.voucher_source=%'
      AND procedure_row.prosrc LIKE '%MANUAL_VOUCHER_SOURCE_IS_IMMUTABLE%'
      AND procedure_row.prosrc LIKE '%FINALIZED_MANUAL_VOUCHER_IS_IMMUTABLE%'
      AND procedure_row.prosrc LIKE '%MANUAL_VOUCHER_SETTLEMENT_CONTEXT_MISMATCH%'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid=item_writer_oid
      AND procedure_row.prorettype='pg_catalog.int4'::pg_catalog.regtype
      AND procedure_row.prosecdef
      AND procedure_row.provolatile='v'
      AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
      AND procedure_row.proconfig=ARRAY['search_path=""']::text[]
      AND procedure_row.prosrc LIKE '%MANUAL_VOUCHER_ADDA_MISMATCH%'
      AND procedure_row.prosrc LIKE '%MANUAL_VOUCHER_VEHICLE_OR_DRIVER_CONTEXT_INVALID%'
      AND procedure_row.prosrc LIKE '%ut_manual_voucher_source_items_assert%'
      AND procedure_row.prosrc LIKE '%DELETE FROM public.expense_items item%'
      AND procedure_row.prosrc LIKE '%item.expense_class=''regular_trip''%'
  ) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_EDIT_FUNCTION_CONTRACT_MISMATCH';
  END IF;

  IF NOT (
    SELECT count(*)=2
       AND pg_catalog.array_agg(coalesce(role_row.rolname::text,'PUBLIC') ORDER BY coalesce(role_row.rolname::text,'PUBLIC') COLLATE "C")=ARRAY['postgres','service_role']::text[]
       AND bool_and(acl_row.privilege_type='EXECUTE' AND NOT acl_row.is_grantable)
       AND NOT pg_catalog.has_function_privilege('anon',guard_oid,'EXECUTE')
       AND NOT pg_catalog.has_function_privilege('authenticated',guard_oid,'EXECUTE')
    FROM pg_catalog.aclexplode((SELECT procedure_row.proacl FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=guard_oid)) acl_row
    LEFT JOIN pg_catalog.pg_roles role_row ON role_row.oid=acl_row.grantee
  ) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_EDIT_GUARD_ACL_CONTRACT_MISMATCH';
  END IF;

  IF NOT (
    SELECT count(*)=3
       AND pg_catalog.array_agg(coalesce(role_row.rolname::text,'PUBLIC') ORDER BY coalesce(role_row.rolname::text,'PUBLIC') COLLATE "C")=ARRAY['authenticated','postgres','service_role']::text[]
       AND bool_and(acl_row.privilege_type='EXECUTE' AND NOT acl_row.is_grantable)
       AND pg_catalog.has_function_privilege('authenticated',item_writer_oid,'EXECUTE')
       AND pg_catalog.has_function_privilege('service_role',item_writer_oid,'EXECUTE')
       AND NOT pg_catalog.has_function_privilege('anon',item_writer_oid,'EXECUTE')
    FROM pg_catalog.aclexplode((SELECT procedure_row.proacl FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=item_writer_oid)) acl_row
    LEFT JOIN pg_catalog.pg_roles role_row ON role_row.oid=acl_row.grantee
  ) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_EDIT_ITEM_WRITER_ACL_CONTRACT_MISMATCH';
  END IF;

  SELECT pg_catalog.count(*)::integer INTO trigger_count
  FROM pg_catalog.pg_trigger trigger_row
  WHERE NOT trigger_row.tgisinternal
    AND trigger_row.tgfoid=guard_oid
    AND (
      (trigger_row.tgrelid='public.expenses'::pg_catalog.regclass
       AND trigger_row.tgname='expenses_manual_voucher_phase2a_guard' AND trigger_row.tgtype=27)
      OR (trigger_row.tgrelid='public.manual_voucher_details'::pg_catalog.regclass
       AND trigger_row.tgname='manual_voucher_details_phase2a_guard' AND trigger_row.tgtype=31)
      OR (trigger_row.tgrelid='public.manual_voucher_freight_items'::pg_catalog.regclass
       AND trigger_row.tgname='manual_voucher_freight_items_phase2a_guard' AND trigger_row.tgtype=31)
      OR (trigger_row.tgrelid='public.manual_vehicle_chakkar_settlements'::pg_catalog.regclass
       AND trigger_row.tgname='manual_vehicle_chakkar_settlements_append_only' AND trigger_row.tgtype=31)
    )
    AND trigger_row.tgenabled='O';
  IF trigger_count<>4 THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_EDIT_GUARD_TRIGGER_CONTRACT_FAILED';
  END IF;

  IF NOT (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid='public.expense_items'::pg_catalog.regclass)
     OR NOT (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid='public.diesel_entries'::pg_catalog.regclass) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_EDIT_RLS_CONTRACT_FAILED';
  END IF;
END;
$preflight$;

CREATE OR REPLACE FUNCTION public.ut_guard_manual_voucher_phase2a()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_detail public.manual_voucher_details%ROWTYPE;
  v_manual boolean:=false;
BEGIN
  IF TG_TABLE_NAME='expenses' THEN
    IF TG_OP='DELETE' THEN
      v_manual:=coalesce(OLD.voucher_source='manual',false);
      IF v_manual IS DISTINCT FROM true THEN RETURN OLD; END IF;
      SELECT detail.* INTO v_detail FROM public.manual_voucher_details detail
      WHERE detail.voucher_id=OLD.id FOR KEY SHARE;
      IF NOT FOUND
         AND coalesce(pg_catalog.current_setting('ut.manual_voucher_sync',true),'')='on' THEN
        RETURN OLD;
      END IF;
    ELSE
      v_manual:=coalesce(NEW.voucher_source='manual',false)
        OR (TG_OP='UPDATE' AND coalesce(OLD.voucher_source='manual',false));
      IF v_manual IS DISTINCT FROM true THEN RETURN NEW; END IF;
      IF NEW.voucher_source IS DISTINCT FROM 'manual' THEN
        RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_SOURCE_IS_IMMUTABLE';
      END IF;
      SELECT detail.* INTO v_detail FROM public.manual_voucher_details detail
      WHERE detail.voucher_id=NEW.id FOR KEY SHARE;
    END IF;
    IF NOT FOUND OR v_detail.status<>'draft'
       OR coalesce(pg_catalog.current_setting('ut.manual_voucher_sync',true),'')<>'on' THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_DRAFT_RPC_REQUIRED';
    END IF;
    RETURN CASE WHEN TG_OP='DELETE' THEN OLD ELSE NEW END;
  ELSIF TG_TABLE_NAME='manual_voucher_details' THEN
    IF TG_OP='INSERT' THEN
      IF NEW.status<>'draft' OR NEW.finalized_at IS NOT NULL OR NEW.finalized_by IS NOT NULL
         OR coalesce(pg_catalog.current_setting('ut.manual_voucher_sync',true),'')<>'on' THEN
        RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_DRAFT_RPC_REQUIRED';
      END IF;
      RETURN NEW;
    ELSIF TG_OP='DELETE' THEN
      IF OLD.status<>'draft'
         OR coalesce(pg_catalog.current_setting('ut.manual_voucher_sync',true),'')<>'on' THEN
        RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='FINALIZED_MANUAL_VOUCHER_IS_IMMUTABLE';
      END IF;
      RETURN OLD;
    END IF;
    IF OLD.status='finalized' THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='FINALIZED_MANUAL_VOUCHER_IS_IMMUTABLE';
    END IF;
    IF coalesce(pg_catalog.current_setting('ut.manual_voucher_sync',true),'')='on'
       AND NEW.status='draft'
       AND NEW.finalized_at IS NULL AND NEW.finalized_by IS NULL THEN
      RETURN NEW;
    END IF;
    IF coalesce(pg_catalog.current_setting('ut.manual_voucher_finalizing',true),'')='on'
       AND OLD.status='draft' AND NEW.status='finalized'
       AND NEW.id IS NOT DISTINCT FROM OLD.id
       AND NEW.voucher_id IS NOT DISTINCT FROM OLD.voucher_id
       AND NEW.adda_id IS NOT DISTINCT FROM OLD.adda_id
       AND NEW.vehicle_id IS NOT DISTINCT FROM OLD.vehicle_id
       AND NEW.driver_id IS NOT DISTINCT FROM OLD.driver_id
       AND NEW.voucher_date IS NOT DISTINCT FROM OLD.voucher_date
       AND NEW.chakkar_days IS NOT DISTINCT FROM OLD.chakkar_days
       AND NEW.remarks IS NOT DISTINCT FROM OLD.remarks
       AND NEW.created_by IS NOT DISTINCT FROM OLD.created_by
       AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at
       AND NEW.finalized_at IS NOT NULL AND NEW.finalized_by=auth.uid() THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_DRAFT_RPC_REQUIRED';
  ELSIF TG_TABLE_NAME='manual_voucher_freight_items' THEN
    SELECT detail.* INTO v_detail
    FROM public.manual_voucher_details detail
    WHERE detail.id=CASE WHEN TG_OP='DELETE' THEN OLD.manual_voucher_id ELSE NEW.manual_voucher_id END
    FOR KEY SHARE;
    IF NOT FOUND OR v_detail.status<>'draft'
       OR coalesce(pg_catalog.current_setting('ut.manual_voucher_sync',true),'')<>'on' THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_DRAFT_RPC_REQUIRED';
    END IF;
    IF TG_OP='UPDATE' AND OLD.manual_voucher_id IS DISTINCT FROM NEW.manual_voucher_id THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_FREIGHT_OWNERSHIP_IMMUTABLE';
    END IF;
    RETURN CASE WHEN TG_OP='DELETE' THEN OLD ELSE NEW END;
  ELSIF TG_TABLE_NAME='manual_vehicle_chakkar_settlements' THEN
    IF TG_OP<>'INSERT'
       OR coalesce(pg_catalog.current_setting('ut.manual_voucher_finalizing',true),'')<>'on' THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_SETTLEMENT_APPEND_ONLY';
    END IF;
    SELECT detail.* INTO v_detail
    FROM public.manual_voucher_details detail
    WHERE detail.id=NEW.manual_voucher_id AND detail.voucher_id=NEW.voucher_id
      AND detail.adda_id=NEW.adda_id AND detail.vehicle_id=NEW.vehicle_id
      AND detail.driver_id IS NOT DISTINCT FROM NEW.driver_id
      AND detail.voucher_date=NEW.settlement_date AND detail.chakkar_days=NEW.chakkar_days
      AND detail.status='draft'
    FOR KEY SHARE;
    IF NOT FOUND OR NOT EXISTS(
      SELECT 1 FROM public.expenses voucher
      WHERE voucher.id=NEW.voucher_id AND voucher.voucher_source='manual'
        AND voucher.loading_id IS NULL AND voucher.movement_group_id IS NULL
        AND voucher.archived_at IS NULL
    ) THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_VOUCHER_SETTLEMENT_CONTEXT_MISMATCH';
    END IF;
    RETURN NEW;
  END IF;
  RETURN CASE WHEN TG_OP='DELETE' THEN OLD ELSE NEW END;
END
$function$;

CREATE OR REPLACE FUNCTION public.save_manual_voucher_expense_items(
  p_voucher_id bigint,
  p_items jsonb
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  actor_id uuid:=auth.uid();
  actor_role text;
  voucher_row public.expenses%ROWTYPE;
  detail_row public.manual_voucher_details%ROWTYPE;
  item_row jsonb;
  item_type text;
  item_amount numeric;
  item_count integer:=0;
BEGIN
  IF actor_id IS NULL OR NOT EXISTS(
    SELECT 1 FROM public.profiles profile
    WHERE profile.id=actor_id AND profile.is_active=true
  ) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='AUTHENTICATION_REQUIRED';
  END IF;
  actor_role:=public.current_user_role();
  IF actor_role IS NULL OR actor_role NOT IN('super_admin','adda_admin','operator') THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_EXPENSE_ROLE_REQUIRED';
  END IF;
  IF p_voucher_id IS NULL OR p_items IS NULL
     OR pg_catalog.jsonb_typeof(p_items)<>'array'
     OR pg_catalog.jsonb_array_length(p_items)>100 THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='MANUAL_VOUCHER_EXPENSE_PAYLOAD_INVALID';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('manual-voucher:'||p_voucher_id::text,0)
  );
  SELECT voucher.* INTO voucher_row
  FROM public.expenses voucher
  WHERE voucher.id=p_voucher_id
  FOR UPDATE;
  IF NOT FOUND OR voucher_row.voucher_source IS DISTINCT FROM 'manual' THEN
    RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='MANUAL_VOUCHER_NOT_FOUND';
  END IF;
  IF voucher_row.archived_at IS NOT NULL OR voucher_row.loading_id IS NOT NULL
     OR voucher_row.movement_group_id IS NOT NULL THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_VOUCHER_CONTEXT_INVALID';
  END IF;
  SELECT detail.* INTO detail_row
  FROM public.manual_voucher_details detail
  WHERE detail.voucher_id=p_voucher_id
  FOR UPDATE;
  IF NOT FOUND OR detail_row.status<>'draft' THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='FINALIZED_MANUAL_VOUCHER_IS_IMMUTABLE';
  END IF;
  IF NOT public.is_super_admin()
     AND detail_row.adda_id IS DISTINCT FROM public.current_user_adda_id() THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_ADDA_MISMATCH';
  END IF;
  IF NOT EXISTS(
    SELECT 1 FROM public.vehicles vehicle
    WHERE vehicle.id=detail_row.vehicle_id AND vehicle.adda_id=detail_row.adda_id
  ) OR (detail_row.driver_id IS NOT NULL AND NOT EXISTS(
    SELECT 1 FROM public.drivers driver
    WHERE driver.id=detail_row.driver_id AND driver.adda_id=detail_row.adda_id
  )) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_VOUCHER_VEHICLE_OR_DRIVER_CONTEXT_INVALID';
  END IF;
  IF EXISTS(SELECT 1 FROM public.manual_vehicle_chakkar_settlements settlement
      WHERE settlement.voucher_id=p_voucher_id)
     OR EXISTS(SELECT 1 FROM public.vehicle_chakkar_settlements settlement
      WHERE settlement.voucher_id=p_voucher_id)
     OR EXISTS(SELECT 1 FROM public.owner_gari_account_transactions txn
      WHERE txn.source_manual_settlement_id IN(
        SELECT settlement.id FROM public.manual_vehicle_chakkar_settlements settlement
        WHERE settlement.voucher_id=p_voucher_id
      )) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='FINALIZED_MANUAL_VOUCHER_IS_IMMUTABLE';
  END IF;

  PERFORM public.ut_manual_voucher_source_items_assert(
    p_voucher_id,detail_row.adda_id,detail_row.vehicle_id
  );

  FOR item_row IN
    SELECT value FROM pg_catalog.jsonb_array_elements(p_items) AS items(value)
  LOOP
    IF pg_catalog.jsonb_typeof(item_row)<>'object'
       OR item_row->>'expense_class'<>'regular_trip' THEN
      RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='MANUAL_VOUCHER_EXPENSE_CLASS_UNSUPPORTED';
    END IF;
    item_type:=item_row->>'expense_type';
    IF item_type IS NULL OR item_type NOT IN(
      'Toll Tax','Food','Labour','Maintenance','Police','Parking','Other',
      'Driver Kharcha','Munshiana','Loading / Unloading'
    ) THEN
      RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='MANUAL_VOUCHER_EXPENSE_TYPE_UNSUPPORTED';
    END IF;
    IF pg_catalog.jsonb_typeof(item_row->'amount') NOT IN('number','string')
       OR coalesce(item_row->>'amount','') !~ '^[0-9]+([.][0-9]{1,2})?$' THEN
      RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='MANUAL_VOUCHER_EXPENSE_AMOUNT_INVALID';
    END IF;
    item_amount:=(item_row->>'amount')::numeric;
    IF item_amount<=0 OR item_amount::text IN('NaN','Infinity','-Infinity')
       OR item_amount<>pg_catalog.round(item_amount,2) THEN
      RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='MANUAL_VOUCHER_EXPENSE_AMOUNT_INVALID';
    END IF;
    item_count:=item_count+1;
  END LOOP;

  PERFORM pg_catalog.set_config('ut.manual_voucher_expense_sync','on',true);
  DELETE FROM public.expense_items item
  WHERE item.expense_id=p_voucher_id
    AND item.expense_class='regular_trip'
    AND NOT EXISTS(
      SELECT 1 FROM public.diesel_entries diesel
      WHERE diesel.expense_item_id=item.id
    );
  FOR item_row IN
    SELECT value FROM pg_catalog.jsonb_array_elements(p_items) AS items(value)
  LOOP
    INSERT INTO public.expense_items(
      expense_id,expense_class,expense_type,amount,payment_method,remarks
    ) VALUES(
      p_voucher_id,'regular_trip',item_row->>'expense_type',
      (item_row->>'amount')::numeric,'Not Paid',
      NULLIF(pg_catalog.btrim(item_row->>'remarks'),'')
    );
  END LOOP;

  PERFORM public.ut_manual_voucher_source_items_assert(
    p_voucher_id,detail_row.adda_id,detail_row.vehicle_id
  );
  RETURN item_count;
END
$function$;

COMMENT ON FUNCTION public.save_manual_voucher_expense_items(bigint,jsonb) IS
  'Replaces Manual Voucher regular-trip items while preserving every expense item referenced by a persisted Diesel entry; Diesel identity, payment provenance, allocations, and Cashbook history remain attached and are revalidated by the protected draft writer.';

DO $postcondition$
DECLARE
  guard_oid oid:=pg_catalog.to_regprocedure('public.ut_guard_manual_voucher_phase2a()');
  item_writer_oid oid:=pg_catalog.to_regprocedure('public.save_manual_voucher_expense_items(bigint,jsonb)');
  acl_ok boolean;
  trigger_count integer;
BEGIN
  IF guard_oid IS NULL OR item_writer_oid IS NULL
     OR NOT EXISTS(
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.oid=guard_oid
         AND procedure_row.prosrc LIKE '%v_manual:=coalesce(OLD.voucher_source=''manual'',false)%'
         AND procedure_row.prosrc LIKE '%IF v_manual IS DISTINCT FROM true THEN RETURN OLD; END IF;%'
         AND procedure_row.prosrc LIKE '%v_manual:=coalesce(NEW.voucher_source=''manual'',false)%'
         AND procedure_row.prosrc LIKE '%IF v_manual IS DISTINCT FROM true THEN RETURN NEW; END IF;%'
         AND procedure_row.prosecdef
         AND procedure_row.provolatile='v'
         AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
         AND procedure_row.proconfig=ARRAY['search_path=""']::text[]
     ) OR NOT EXISTS(
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.oid=item_writer_oid
         AND procedure_row.prosrc LIKE '%item.expense_class=''regular_trip''%'
         AND procedure_row.prosrc LIKE '%diesel.expense_item_id=item.id%'
         AND procedure_row.prosrc LIKE '%ut_manual_voucher_source_items_assert%'
         AND procedure_row.prosecdef
         AND procedure_row.provolatile='v'
         AND pg_catalog.pg_get_userbyid(procedure_row.proowner)='postgres'
         AND procedure_row.proconfig=ARRAY['search_path=""']::text[]
     ) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_EDIT_FUNCTION_POSTCONDITION_FAILED';
  END IF;

  IF NOT (
    SELECT count(*)=2
       AND pg_catalog.array_agg(coalesce(role_row.rolname::text,'PUBLIC') ORDER BY coalesce(role_row.rolname::text,'PUBLIC') COLLATE "C")=ARRAY['postgres','service_role']::text[]
       AND bool_and(acl_row.privilege_type='EXECUTE' AND NOT acl_row.is_grantable)
       AND NOT pg_catalog.has_function_privilege('anon',guard_oid,'EXECUTE')
       AND NOT pg_catalog.has_function_privilege('authenticated',guard_oid,'EXECUTE')
    FROM pg_catalog.aclexplode((SELECT procedure_row.proacl FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=guard_oid)) acl_row
    LEFT JOIN pg_catalog.pg_roles role_row ON role_row.oid=acl_row.grantee
  ) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_EDIT_GUARD_ACL_POSTCONDITION_FAILED';
  END IF;
  IF NOT (
    SELECT count(*)=3
       AND pg_catalog.array_agg(coalesce(role_row.rolname::text,'PUBLIC') ORDER BY coalesce(role_row.rolname::text,'PUBLIC') COLLATE "C")=ARRAY['authenticated','postgres','service_role']::text[]
       AND bool_and(acl_row.privilege_type='EXECUTE' AND NOT acl_row.is_grantable)
       AND pg_catalog.has_function_privilege('authenticated',item_writer_oid,'EXECUTE')
       AND pg_catalog.has_function_privilege('service_role',item_writer_oid,'EXECUTE')
       AND NOT pg_catalog.has_function_privilege('anon',item_writer_oid,'EXECUTE')
    FROM pg_catalog.aclexplode((SELECT procedure_row.proacl FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=item_writer_oid)) acl_row
    LEFT JOIN pg_catalog.pg_roles role_row ON role_row.oid=acl_row.grantee
  ) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_EDIT_ITEM_WRITER_ACL_POSTCONDITION_FAILED';
  END IF;

  SELECT pg_catalog.count(*)::integer INTO trigger_count
  FROM pg_catalog.pg_trigger trigger_row
  WHERE NOT trigger_row.tgisinternal AND trigger_row.tgfoid=guard_oid AND trigger_row.tgenabled='O'
    AND (
      (trigger_row.tgrelid='public.expenses'::pg_catalog.regclass AND trigger_row.tgname='expenses_manual_voucher_phase2a_guard' AND trigger_row.tgtype=27)
      OR (trigger_row.tgrelid='public.manual_voucher_details'::pg_catalog.regclass AND trigger_row.tgname='manual_voucher_details_phase2a_guard' AND trigger_row.tgtype=31)
      OR (trigger_row.tgrelid='public.manual_voucher_freight_items'::pg_catalog.regclass AND trigger_row.tgname='manual_voucher_freight_items_phase2a_guard' AND trigger_row.tgtype=31)
      OR (trigger_row.tgrelid='public.manual_vehicle_chakkar_settlements'::pg_catalog.regclass AND trigger_row.tgname='manual_vehicle_chakkar_settlements_append_only' AND trigger_row.tgtype=31)
    );
  IF trigger_count<>4 THEN RAISE EXCEPTION 'MANUAL_DIESEL_EDIT_GUARD_TRIGGER_POSTCONDITION_FAILED'; END IF;

  IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_constraint WHERE conrelid='public.diesel_entries'::pg_catalog.regclass AND conname='diesel_entries_expense_item_fkey')
     OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_constraint WHERE conrelid='public.manual_voucher_diesel_initial_payments'::pg_catalog.regclass AND conname='manual_voucher_diesel_initial_payments_diesel_entry_id_fkey')
     OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_constraint WHERE conrelid='public.petrol_pump_payment_allocations'::pg_catalog.regclass AND conname='petrol_pump_payment_allocations_diesel_entry_id_fkey')
     OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_constraint WHERE conrelid='public.petrol_pump_payment_diesel_targets'::pg_catalog.regclass AND conname='petrol_pump_payment_diesel_targets_diesel_entry_id_fkey')
     OR NOT (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid='public.expense_items'::pg_catalog.regclass)
     OR NOT (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid='public.diesel_entries'::pg_catalog.regclass) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_EDIT_PAYMENT_OR_RLS_POSTCONDITION_FAILED';
  END IF;
END;
$postcondition$;

COMMIT;
