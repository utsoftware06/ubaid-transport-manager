BEGIN;

DO $preflight$
DECLARE
  target_oid oid;
  required_column text;
BEGIN
  IF pg_catalog.to_regclass('public.profiles') IS NULL
     OR pg_catalog.to_regclass('public.addas') IS NULL
     OR pg_catalog.to_regclass('public.vehicles') IS NULL
     OR pg_catalog.to_regclass('public.expenses') IS NULL
     OR pg_catalog.to_regclass('public.manual_voucher_details') IS NULL
     OR pg_catalog.to_regclass('public.diesel_entries') IS NULL
     OR pg_catalog.to_regclass('public.expense_items') IS NULL THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_ATOMIC_SAVE_REQUIRED_RELATION_MISSING';
  END IF;
  FOREACH required_column IN ARRAY ARRAY[
    'profiles.id','profiles.role','profiles.adda_id','profiles.is_active','addas.id',
    'vehicles.id','vehicles.adda_id','expenses.id','expenses.voucher_source','expenses.loading_id',
    'expenses.movement_group_id','expenses.archived_at','manual_voucher_details.id',
    'manual_voucher_details.voucher_id','manual_voucher_details.adda_id','manual_voucher_details.vehicle_id',
    'manual_voucher_details.status','diesel_entries.id','diesel_entries.expense_id',
    'diesel_entries.expense_item_id','diesel_entries.entry_date','diesel_entries.petrol_pump_id',
    'diesel_entries.vehicle_id','diesel_entries.loading_id','diesel_entries.manual_voucher_id',
    'diesel_entries.manual_request_id','diesel_entries.liters','diesel_entries.rate',
    'diesel_entries.total_amount','diesel_entries.paid_amount','diesel_entries.slip_no','diesel_entries.remarks',
    'expense_items.id','expense_items.expense_id','expense_items.expense_type','expense_items.expense_class','expense_items.amount'
  ] LOOP
    IF NOT EXISTS (
      SELECT 1 FROM information_schema.columns c
      WHERE c.table_schema='public'
        AND c.table_name=pg_catalog.split_part(required_column,'.',1)
        AND c.column_name=pg_catalog.split_part(required_column,'.',2)
    ) THEN
      RAISE EXCEPTION 'MANUAL_DIESEL_ATOMIC_SAVE_REQUIRED_COLUMN_MISSING: %',required_column;
    END IF;
  END LOOP;
  IF pg_catalog.to_regprocedure(
       'public.save_manual_voucher_phase2_with_dates(bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date)'
     ) IS NULL
     OR pg_catalog.to_regprocedure(
       'public.save_manual_voucher_diesel_with_payment(bigint,bigint,uuid,date,uuid,numeric,numeric,text,text,date,numeric,text,text,text)'
     ) IS NULL
     OR pg_catalog.to_regprocedure(
       'public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)'
     ) IS NULL
     OR pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_role()') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_adda_id()') IS NULL
     OR pg_catalog.to_regprocedure('auth.uid()') IS NULL THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_ATOMIC_SAVE_REQUIRED_RPC_MISSING';
  END IF;

  IF pg_catalog.to_regclass('public.manual_voucher_diesel_save_requests') IS NOT NULL
     OR pg_catalog.to_regprocedure(
       'public.save_manual_voucher_draft_with_diesel(uuid,uuid,bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date,jsonb)'
     ) IS NOT NULL THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_ATOMIC_SAVE_OBJECT_NAME_COLLISION';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace
      AND procedure_row.proname='save_manual_voucher_draft_with_diesel'
  ) OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_class relation_row
    JOIN pg_catalog.pg_namespace namespace_row ON namespace_row.oid=relation_row.relnamespace
    WHERE namespace_row.nspname='public'
      AND relation_row.relname IN (
        'manual_voucher_diesel_save_requests_pkey',
        'manual_voucher_diesel_save_requests_request_fingerprint_check'
      )
  ) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_ATOMIC_SAVE_OBJECT_NAME_COLLISION';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_trigger trigger_row
    WHERE trigger_row.tgrelid='public.diesel_entries'::pg_catalog.regclass
      AND trigger_row.tgname='diesel_entries_manual_voucher_guard'
      AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled<>'D'
      AND trigger_row.tgfoid='public.ut_guard_manual_voucher_diesel_entry()'::pg_catalog.regprocedure
  ) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_ATOMIC_SAVE_SOURCE_GUARD_MISSING';
  END IF;

  SELECT procedure_row.oid INTO target_oid
  FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid='public.save_manual_voucher_diesel_with_payment(bigint,bigint,uuid,date,uuid,numeric,numeric,text,text,date,numeric,text,text,text)'::pg_catalog.regprocedure
    AND procedure_row.prosecdef
    AND procedure_row.proowner=(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres');
  IF target_oid IS NULL THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_ATOMIC_SAVE_PROTECTED_WRITER_CONTRACT_MISMATCH';
  END IF;
END;
$preflight$;

CREATE TABLE public.manual_voucher_diesel_save_requests (
  request_id uuid PRIMARY KEY,
  actor_id uuid NOT NULL,
  adda_id uuid NOT NULL,
  vehicle_id uuid NOT NULL,
  request_fingerprint text NOT NULL CHECK (request_fingerprint ~ '^[0-9a-f]{32}$'),
  voucher_id bigint NOT NULL,
  result_payload jsonb NOT NULL CHECK (pg_catalog.jsonb_typeof(result_payload)='object'),
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now()
);

ALTER TABLE public.manual_voucher_diesel_save_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.manual_voucher_diesel_save_requests FORCE ROW LEVEL SECURITY;
ALTER TABLE public.manual_voucher_diesel_save_requests OWNER TO postgres;
REVOKE ALL ON TABLE public.manual_voucher_diesel_save_requests FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.save_manual_voucher_draft_with_diesel(
  p_request_id uuid,
  p_adda_id uuid,
  p_voucher_id bigint,
  p_expense_no text,
  p_voucher_date date,
  p_vehicle_id uuid,
  p_driver_id uuid,
  p_chakkar_days integer,
  p_remarks text,
  p_freight_items jsonb,
  p_expense_items jsonb,
  p_departure_date date,
  p_arrival_date date,
  p_diesel_rows jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  actor_id uuid:=auth.uid();
  actor_role text;
  actor_adda_id uuid;
  normalized_diesel_rows jsonb:=coalesce(p_diesel_rows,'[]'::jsonb);
  request_fingerprint text;
  request_row public.manual_voucher_diesel_save_requests%ROWTYPE;
  saved_voucher_id bigint;
  manual_detail_id uuid;
  manual_adda_id uuid;
  manual_vehicle_id uuid;
  manual_status text;
  diesel_input record;
  existing_diesel public.diesel_entries%ROWTYPE;
  existing_item public.expense_items%ROWTYPE;
  unchanged_persisted boolean;
  saved_diesel_id bigint;
  result_rows jsonb:='[]'::jsonb;
  result_payload jsonb;
BEGIN
  IF actor_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.profiles profile_row
    WHERE profile_row.id=actor_id AND profile_row.is_active=true
  ) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='AUTHENTICATION_REQUIRED';
  END IF;
  actor_role:=public.current_user_role();
  actor_adda_id:=public.current_user_adda_id();
  IF actor_role IS NULL OR actor_role NOT IN ('super_admin','adda_admin','operator') THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_DIESEL_ROLE_REQUIRED';
  END IF;
  IF p_request_id IS NULL OR p_adda_id IS NULL OR p_vehicle_id IS NULL
     OR pg_catalog.jsonb_typeof(normalized_diesel_rows) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='MANUAL_DIESEL_ATOMIC_SAVE_REQUEST_INVALID';
  END IF;
  IF actor_role<>'super_admin' AND p_adda_id IS DISTINCT FROM actor_adda_id THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_DIESEL_SAVE_ADDA_MISMATCH';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.vehicles vehicle_row
    WHERE vehicle_row.id=p_vehicle_id AND vehicle_row.adda_id=p_adda_id
  ) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_DIESEL_SAVE_VEHICLE_ADDA_MISMATCH';
  END IF;

  request_fingerprint:=pg_catalog.md5(pg_catalog.jsonb_build_object(
    'adda_id',p_adda_id,
    'voucher_id',p_voucher_id,
    'expense_no',p_expense_no,
    'voucher_date',p_voucher_date,
    'vehicle_id',p_vehicle_id,
    'driver_id',p_driver_id,
    'chakkar_days',p_chakkar_days,
    'remarks',p_remarks,
    'freight_items',coalesce(p_freight_items,'[]'::jsonb),
    'expense_items',coalesce(p_expense_items,'[]'::jsonb),
    'departure_date',p_departure_date,
    'arrival_date',p_arrival_date,
    'diesel_rows',normalized_diesel_rows
  )::text);

  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('manual-diesel-save-request:'||p_request_id::text,0)
  );

  SELECT saved_request.* INTO request_row
  FROM public.manual_voucher_diesel_save_requests saved_request
  WHERE saved_request.request_id=p_request_id
  FOR UPDATE;
  IF FOUND THEN
    IF request_row.actor_id IS DISTINCT FROM actor_id THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_DIESEL_SAVE_REQUEST_OWNER_MISMATCH';
    END IF;
    IF request_row.adda_id IS DISTINCT FROM p_adda_id
       OR (actor_role<>'super_admin' AND request_row.adda_id IS DISTINCT FROM actor_adda_id) THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_DIESEL_SAVE_REQUEST_CONTEXT_MISMATCH';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.expenses voucher
      JOIN public.manual_voucher_details detail ON detail.voucher_id=voucher.id
      WHERE voucher.id=request_row.voucher_id AND voucher.voucher_source='manual'
        AND voucher.loading_id IS NULL AND voucher.movement_group_id IS NULL
        AND voucher.archived_at IS NULL
        AND detail.adda_id=request_row.adda_id
        AND detail.vehicle_id=request_row.vehicle_id
        AND detail.status='draft'
    ) THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_DIESEL_SAVE_REPLAY_TARGET_MISSING';
    END IF;
    IF request_row.request_fingerprint IS DISTINCT FROM request_fingerprint THEN
      RETURN pg_catalog.jsonb_build_object(
        'voucher_id',request_row.voucher_id,
      'adda_id',request_row.adda_id,
      'vehicle_id',request_row.vehicle_id,
        'request_conflict',true,
        'diesel_entries',coalesce(request_row.result_payload->'diesel_entries','[]'::jsonb)
      );
    END IF;
    RETURN request_row.result_payload||pg_catalog.jsonb_build_object('replayed',true);
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_catalog.jsonb_to_recordset(normalized_diesel_rows) AS row_data(
      request_id uuid,diesel_entry_id bigint,entry_date date,petrol_pump_id uuid,
      liters numeric,rate numeric,slip_no text,remarks text,payment_date date,
      paid_amount numeric,payment_method text,payment_reference text,payment_remarks text
    )
    WHERE row_data.request_id IS NULL OR row_data.entry_date IS NULL
       OR row_data.petrol_pump_id IS NULL OR row_data.liters IS NULL OR row_data.rate IS NULL
  ) THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='MANUAL_DIESEL_REQUIRED_FIELDS_MISSING';
  END IF;
  IF EXISTS (
    SELECT row_data.request_id
    FROM pg_catalog.jsonb_to_recordset(normalized_diesel_rows) AS row_data(
      request_id uuid,diesel_entry_id bigint,entry_date date,petrol_pump_id uuid,
      liters numeric,rate numeric,slip_no text,remarks text,payment_date date,
      paid_amount numeric,payment_method text,payment_reference text,payment_remarks text
    ) GROUP BY row_data.request_id HAVING pg_catalog.count(*)>1
  ) OR EXISTS (
    SELECT row_data.diesel_entry_id
    FROM pg_catalog.jsonb_to_recordset(normalized_diesel_rows) AS row_data(
      request_id uuid,diesel_entry_id bigint,entry_date date,petrol_pump_id uuid,
      liters numeric,rate numeric,slip_no text,remarks text,payment_date date,
      paid_amount numeric,payment_method text,payment_reference text,payment_remarks text
    ) WHERE row_data.diesel_entry_id IS NOT NULL
    GROUP BY row_data.diesel_entry_id HAVING pg_catalog.count(*)>1
  ) THEN
    RAISE EXCEPTION USING ERRCODE='23505',MESSAGE='MANUAL_DIESEL_DUPLICATE_REQUEST_OR_ENTRY';
  END IF;

  saved_voucher_id:=public.save_manual_voucher_phase2_with_dates(
    p_voucher_id,p_expense_no,p_voucher_date,p_vehicle_id,p_driver_id,
    p_chakkar_days,p_remarks,p_freight_items,coalesce(p_expense_items,'[]'::jsonb),
    p_departure_date,p_arrival_date
  );
  SELECT detail.id,detail.adda_id,detail.vehicle_id,detail.status
  INTO manual_detail_id,manual_adda_id,manual_vehicle_id,manual_status
  FROM public.manual_voucher_details detail
  JOIN public.expenses voucher ON voucher.id=detail.voucher_id
  WHERE detail.voucher_id=saved_voucher_id AND voucher.voucher_source='manual'
    AND voucher.loading_id IS NULL AND voucher.movement_group_id IS NULL
    AND voucher.archived_at IS NULL
  FOR UPDATE OF detail,voucher;
  IF NOT FOUND OR manual_status IS DISTINCT FROM 'draft'
     OR manual_vehicle_id IS DISTINCT FROM p_vehicle_id THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_DIESEL_VOUCHER_CONTEXT_INVALID';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.diesel_entries saved_diesel
    WHERE saved_diesel.expense_id=saved_voucher_id
      AND saved_diesel.manual_voucher_id=manual_detail_id
      AND saved_diesel.loading_id IS NULL
      AND NOT EXISTS (
        SELECT 1
        FROM pg_catalog.jsonb_to_recordset(normalized_diesel_rows) AS row_data(
          request_id uuid,diesel_entry_id bigint,entry_date date,petrol_pump_id uuid,
          liters numeric,rate numeric,slip_no text,remarks text,payment_date date,
          paid_amount numeric,payment_method text,payment_reference text,payment_remarks text
        )
        WHERE row_data.diesel_entry_id=saved_diesel.id
          AND row_data.request_id IS NOT DISTINCT FROM saved_diesel.manual_request_id
      )
  ) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_DIESEL_PERSISTED_ENTRY_OMITTED';
  END IF;

  FOR diesel_input IN
    SELECT row_data.*
    FROM pg_catalog.jsonb_to_recordset(normalized_diesel_rows) AS row_data(
      request_id uuid,diesel_entry_id bigint,entry_date date,petrol_pump_id uuid,
      liters numeric,rate numeric,slip_no text,remarks text,payment_date date,
      paid_amount numeric,payment_method text,payment_reference text,payment_remarks text
    )
    ORDER BY row_data.petrol_pump_id,row_data.request_id
  LOOP
    unchanged_persisted:=false;
    IF diesel_input.diesel_entry_id IS NOT NULL THEN
      SELECT diesel.* INTO existing_diesel
      FROM public.diesel_entries diesel
      WHERE diesel.id=diesel_input.diesel_entry_id
      FOR UPDATE;
      IF FOUND
         AND existing_diesel.expense_id=saved_voucher_id
         AND existing_diesel.manual_voucher_id=manual_detail_id
         AND existing_diesel.manual_request_id=diesel_input.request_id
         AND existing_diesel.loading_id IS NULL
         AND existing_diesel.vehicle_id=manual_vehicle_id
         AND existing_diesel.entry_date=diesel_input.entry_date
         AND existing_diesel.petrol_pump_id=diesel_input.petrol_pump_id
         AND existing_diesel.liters=diesel_input.liters
         AND existing_diesel.rate=diesel_input.rate
         AND existing_diesel.total_amount=pg_catalog.round(diesel_input.liters*diesel_input.rate,2)
         AND existing_diesel.slip_no IS NOT DISTINCT FROM NULLIF(pg_catalog.btrim(diesel_input.slip_no),'')
         AND existing_diesel.remarks IS NOT DISTINCT FROM NULLIF(pg_catalog.btrim(diesel_input.remarks),'')
         AND existing_diesel.paid_amount=coalesce(diesel_input.paid_amount,0) THEN
        SELECT item.* INTO existing_item
        FROM public.expense_items item
        WHERE item.id=existing_diesel.expense_item_id
          AND item.expense_id=saved_voucher_id
          AND item.expense_type='Fuel'
          AND item.expense_class='regular_trip'
          AND item.amount=existing_diesel.total_amount
        FOR UPDATE;
        unchanged_persisted:=FOUND;
      END IF;
    END IF;

    IF unchanged_persisted THEN
      saved_diesel_id:=existing_diesel.id;
    ELSE
      saved_diesel_id:=public.save_manual_voucher_diesel_with_payment(
        saved_voucher_id,diesel_input.diesel_entry_id,diesel_input.request_id,
        diesel_input.entry_date,diesel_input.petrol_pump_id,diesel_input.liters,
        diesel_input.rate,diesel_input.slip_no,diesel_input.remarks,
        CASE WHEN coalesce(diesel_input.paid_amount,0)>0 THEN diesel_input.payment_date ELSE NULL END,
        coalesce(diesel_input.paid_amount,0),
        CASE WHEN coalesce(diesel_input.paid_amount,0)>0 THEN diesel_input.payment_method ELSE NULL END,
        CASE WHEN coalesce(diesel_input.paid_amount,0)>0 THEN diesel_input.payment_reference ELSE NULL END,
        CASE WHEN coalesce(diesel_input.paid_amount,0)>0 THEN diesel_input.payment_remarks ELSE NULL END
      );
    END IF;
    result_rows:=result_rows||pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'request_id',diesel_input.request_id,'diesel_entry_id',saved_diesel_id
    ));
  END LOOP;

  -- Recheck the complete source set after the last row so the RPC cannot
  -- report success with a partially reconciled Voucher/Diesel snapshot.
  PERFORM public.ut_manual_voucher_source_items_assert(
    saved_voucher_id,manual_adda_id,manual_vehicle_id
  );

  IF manual_adda_id IS DISTINCT FROM p_adda_id THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_DIESEL_SAVE_ADDA_MISMATCH';
  END IF;
  result_payload:=pg_catalog.jsonb_build_object(
    'voucher_id',saved_voucher_id,'adda_id',manual_adda_id,'vehicle_id',manual_vehicle_id,
    'request_conflict',false,'replayed',false,
    'diesel_entries',result_rows
  );
  INSERT INTO public.manual_voucher_diesel_save_requests(
    request_id,actor_id,adda_id,vehicle_id,request_fingerprint,voucher_id,result_payload
  ) VALUES(p_request_id,actor_id,manual_adda_id,manual_vehicle_id,request_fingerprint,saved_voucher_id,result_payload);
  RETURN result_payload;
END;
$function$;

ALTER FUNCTION public.save_manual_voucher_draft_with_diesel(
  uuid,uuid,bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date,jsonb
) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.save_manual_voucher_draft_with_diesel(
  uuid,uuid,bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date,jsonb
) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.save_manual_voucher_draft_with_diesel(
  uuid,uuid,bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date,jsonb
) TO authenticated;

DO $postconditions$
DECLARE
  rpc_oid oid:=pg_catalog.to_regprocedure(
    'public.save_manual_voucher_draft_with_diesel(uuid,uuid,bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date,jsonb)'
  );
BEGIN
  IF rpc_oid IS NULL
     OR NOT (SELECT procedure_row.prosecdef FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=rpc_oid)
     OR (SELECT procedure_row.proowner FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=rpc_oid)<>
        (SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.oid=rpc_oid AND 'search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[]))
     )
     OR NOT pg_catalog.has_function_privilege('authenticated',rpc_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',rpc_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',rpc_oid,'EXECUTE')
     OR pg_catalog.has_table_privilege('anon','public.manual_voucher_diesel_save_requests','SELECT')
     OR pg_catalog.has_table_privilege('authenticated','public.manual_voucher_diesel_save_requests','SELECT')
     OR pg_catalog.has_table_privilege('authenticated','public.manual_voucher_diesel_save_requests','INSERT')
     OR pg_catalog.has_table_privilege('authenticated','public.manual_voucher_diesel_save_requests','UPDATE')
     OR pg_catalog.has_table_privilege('authenticated','public.manual_voucher_diesel_save_requests','DELETE')
     OR pg_catalog.has_table_privilege('service_role','public.manual_voucher_diesel_save_requests','SELECT')
     OR NOT (SELECT relation_row.relrowsecurity AND relation_row.relforcerowsecurity
             FROM pg_catalog.pg_class relation_row
             WHERE relation_row.oid='public.manual_voucher_diesel_save_requests'::pg_catalog.regclass) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_ATOMIC_SAVE_POSTCONDITION_FAILED';
  END IF;
  IF (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row
      WHERE procedure_row.proname='save_manual_voucher_draft_with_diesel'
        AND procedure_row.pronamespace='public'::pg_catalog.regnamespace)<>1 THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_ATOMIC_SAVE_UNEXPECTED_OVERLOAD';
  END IF;
END;
$postconditions$;

-- Refresh PostgREST's schema cache for the newly exposed authenticated RPC.
NOTIFY pgrst, 'reload schema';

COMMIT;
