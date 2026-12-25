BEGIN;

DO $other_adda_bilty_due_date_correction_preflight$
DECLARE
  v_due_reminder pg_catalog.pg_proc%ROWTYPE;
  v_tenant_key_evidence text;
BEGIN
  IF pg_catalog.to_regclass('public.bookings') IS NULL
     OR pg_catalog.to_regclass('public.other_addas') IS NULL
     OR pg_catalog.to_regclass('public.other_adda_transactions') IS NULL
     OR pg_catalog.to_regclass('public.other_adda_bilty_obligation_links') IS NULL
     OR pg_catalog.to_regclass('public.other_adda_bilty_due_date_corrections') IS NOT NULL
     OR pg_catalog.to_regprocedure('public.correct_other_adda_bilty_due_date(uuid,date,text,uuid)') IS NOT NULL
     OR pg_catalog.to_regprocedure('public.ut_guard_other_adda_bilty_due_date_correction()') IS NOT NULL
     OR pg_catalog.to_regprocedure('public.get_other_adda_due_reminders(uuid,date)') IS NULL THEN
    RAISE EXCEPTION 'OTHER_ADDA_BILTY_DUE_DATE_CORRECTION_PRECONDITION_FAILED';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM (VALUES
      ('bookings','id','uuid'),('bookings','adda_id','uuid'),
      ('bookings','freight','numeric'),('bookings','freight_receivable_from','text'),
      ('bookings','freight_receivable_other_adda_id','uuid'),
      ('other_addas','id','uuid'),('other_addas','adda_id','uuid'),
      ('other_adda_bilty_obligation_links','adda_id','uuid'),
      ('other_adda_bilty_obligation_links','other_adda_id','uuid'),
      ('other_adda_bilty_obligation_links','booking_id','uuid'),
      ('other_adda_bilty_obligation_links','obligation_transaction_id','uuid'),
      ('other_adda_transactions','id','uuid'),('other_adda_transactions','adda_id','uuid'),
      ('other_adda_transactions','other_adda_id','uuid'),('other_adda_transactions','transaction_date','date'),
      ('other_adda_transactions','due_date','date'),('other_adda_transactions','side','text'),
      ('other_adda_transactions','amount','numeric'),('other_adda_transactions','event_type','text'),
      ('other_adda_transactions','origin','text'),('other_adda_transactions','reverses_transaction_id','uuid'),
      ('profiles','id','uuid'),('profiles','is_active','bool')
    ) AS expected(table_name,column_name,udt_name)
    LEFT JOIN information_schema.columns actual
      ON actual.table_schema='public' AND actual.table_name=expected.table_name
     AND actual.column_name=expected.column_name
    WHERE actual.column_name IS NULL OR actual.udt_name IS DISTINCT FROM expected.udt_name
  ) THEN
    RAISE EXCEPTION 'OTHER_ADDA_BILTY_DUE_DATE_CORRECTION_SCHEMA_MISMATCH';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_index idx
    WHERE idx.indrelid='public.bookings'::pg_catalog.regclass
      AND idx.indisunique AND idx.indisvalid AND idx.indisready
      AND idx.indpred IS NULL AND idx.indnkeyatts=2
      AND idx.indkey[0]=(SELECT attnum FROM pg_catalog.pg_attribute
        WHERE attrelid=idx.indrelid AND attname='adda_id' AND attnum>0 AND NOT attisdropped)
      AND idx.indkey[1]=(SELECT attnum FROM pg_catalog.pg_attribute
        WHERE attrelid=idx.indrelid AND attname='id' AND attnum>0 AND NOT attisdropped)
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_index idx
    WHERE idx.indrelid='public.other_addas'::pg_catalog.regclass
      AND idx.indisunique AND idx.indisvalid AND idx.indisready
      AND idx.indpred IS NULL AND idx.indnkeyatts=2
      AND idx.indkey[0]=(SELECT attnum FROM pg_catalog.pg_attribute
        WHERE attrelid=idx.indrelid AND attname='adda_id' AND attnum>0 AND NOT attisdropped)
      AND idx.indkey[1]=(SELECT attnum FROM pg_catalog.pg_attribute
        WHERE attrelid=idx.indrelid AND attname='id' AND attnum>0 AND NOT attisdropped)
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_index idx
    WHERE idx.indrelid='public.other_adda_transactions'::pg_catalog.regclass
      AND idx.indisunique AND idx.indisvalid AND idx.indisready
      AND idx.indpred IS NULL AND idx.indnkeyatts=3
      AND idx.indkey[0]=(SELECT attnum FROM pg_catalog.pg_attribute
        WHERE attrelid=idx.indrelid AND attname='adda_id' AND attnum>0 AND NOT attisdropped)
      AND idx.indkey[1]=(SELECT attnum FROM pg_catalog.pg_attribute
        WHERE attrelid=idx.indrelid AND attname='other_adda_id' AND attnum>0 AND NOT attisdropped)
      AND idx.indkey[2]=(SELECT attnum FROM pg_catalog.pg_attribute
        WHERE attrelid=idx.indrelid AND attname='id' AND attnum>0 AND NOT attisdropped)
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_index idx
    WHERE idx.indrelid='public.other_adda_bilty_obligation_links'::pg_catalog.regclass
      AND idx.indisunique AND idx.indisvalid AND idx.indisready
      AND idx.indpred IS NULL AND idx.indnkeyatts=2
      AND idx.indkey[0]=(SELECT attnum FROM pg_catalog.pg_attribute
        WHERE attrelid=idx.indrelid AND attname='adda_id' AND attnum>0 AND NOT attisdropped)
      AND idx.indkey[1]=(SELECT attnum FROM pg_catalog.pg_attribute
        WHERE attrelid=idx.indrelid AND attname='booking_id' AND attnum>0 AND NOT attisdropped)
  ) THEN
    SELECT coalesce(pg_catalog.string_agg(
      pg_catalog.format(
        '%s on %s: keys=(%s), included=(%s), unique=%s, valid=%s, ready=%s, non_partial=%s; definition=%s',
        index_row.relname,
        table_row.relname,
        coalesce((SELECT pg_catalog.string_agg(
          pg_catalog.pg_get_indexdef(index_row.oid, position_row.column_no, true), ', ' ORDER BY position_row.column_no)
          FROM pg_catalog.generate_series(1, index_row.indnkeyatts::integer) AS position_row(column_no)), '(none)'),
        coalesce((SELECT pg_catalog.string_agg(
          pg_catalog.pg_get_indexdef(index_row.oid, position_row.column_no, true), ', ' ORDER BY position_row.column_no)
          FROM pg_catalog.generate_series(index_row.indnkeyatts::integer + 1, index_row.indnatts::integer) AS position_row(column_no)), '(none)'),
        idx.indisunique, idx.indisvalid, idx.indisready, idx.indpred IS NULL,
        pg_catalog.pg_get_indexdef(index_row.oid)
      ), '; ' ORDER BY table_row.relname, index_row.relname),
      'No indexes found on the four expected public relations.')
    INTO v_tenant_key_evidence
    FROM pg_catalog.pg_index idx
    JOIN pg_catalog.pg_class index_row ON index_row.oid=idx.indexrelid
    JOIN pg_catalog.pg_class table_row ON table_row.oid=idx.indrelid
    JOIN pg_catalog.pg_namespace table_schema ON table_schema.oid=table_row.relnamespace
    WHERE table_schema.nspname='public'
      AND table_row.relname IN ('bookings','other_addas','other_adda_transactions','other_adda_bilty_obligation_links');
    RAISE EXCEPTION 'OTHER_ADDA_BILTY_DUE_DATE_CORRECTION_TENANT_KEYS_MISSING'
      USING DETAIL=v_tenant_key_evidence;
  END IF;

  SELECT * INTO v_due_reminder
  FROM pg_catalog.pg_proc
  WHERE oid='public.get_other_adda_due_reminders(uuid,date)'::pg_catalog.regprocedure;
  IF v_due_reminder.proowner<>'postgres'::pg_catalog.regrole
     OR NOT v_due_reminder.prosecdef OR v_due_reminder.provolatile<>'s'
     OR NOT (v_due_reminder.proconfig @> ARRAY['search_path=""']::text[])
     OR NOT pg_catalog.has_function_privilege('authenticated',v_due_reminder.oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',v_due_reminder.oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',v_due_reminder.oid,'EXECUTE')
     OR EXISTS (
       SELECT 1 FROM pg_catalog.aclexplode(coalesce(v_due_reminder.proacl,
         pg_catalog.acldefault('f',v_due_reminder.proowner))) acl
       WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE'
     ) THEN
    RAISE EXCEPTION 'OTHER_ADDA_DUE_REMINDER_SECURITY_CONTRACT_MISMATCH';
  END IF;
END;
$other_adda_bilty_due_date_correction_preflight$;

CREATE TABLE public.other_adda_bilty_due_date_corrections (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  adda_id uuid NOT NULL,
  other_adda_id uuid NOT NULL,
  booking_id uuid NOT NULL,
  obligation_transaction_id uuid NOT NULL,
  previous_due_date date,
  new_due_date date NOT NULL,
  reason text NOT NULL CHECK (pg_catalog.btrim(reason)<>'' AND pg_catalog.length(reason)<=2000),
  request_id uuid NOT NULL,
  corrected_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  corrected_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  CONSTRAINT other_adda_bilty_due_correction_dates_differ
    CHECK (previous_due_date IS DISTINCT FROM new_due_date),
  CONSTRAINT other_adda_bilty_due_correction_request_unique UNIQUE (adda_id,request_id),
  CONSTRAINT other_adda_bilty_due_correction_booking_fk
    FOREIGN KEY (adda_id,booking_id) REFERENCES public.bookings(adda_id,id) ON DELETE RESTRICT,
  CONSTRAINT other_adda_bilty_due_correction_master_fk
    FOREIGN KEY (adda_id,other_adda_id) REFERENCES public.other_addas(adda_id,id) ON DELETE RESTRICT,
  CONSTRAINT other_adda_bilty_due_correction_obligation_fk
    FOREIGN KEY (adda_id,other_adda_id,obligation_transaction_id)
    REFERENCES public.other_adda_transactions(adda_id,other_adda_id,id) ON DELETE RESTRICT
);

CREATE INDEX other_adda_bilty_due_correction_history_idx
  ON public.other_adda_bilty_due_date_corrections
    (adda_id,obligation_transaction_id,corrected_at DESC,id DESC);

COMMENT ON TABLE public.other_adda_bilty_due_date_corrections IS
  'Append-only due-date-only amendments for linked Bilty Other Adda receivables. Never changes financial identity, amount, settlement, allocation, or Cashbook history.';

CREATE FUNCTION public.ut_guard_other_adda_bilty_due_date_correction()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
BEGIN
  RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='OTHER_ADDA_BILTY_DUE_DATE_CORRECTIONS_ARE_APPEND_ONLY';
END;
$function$;

CREATE TRIGGER other_adda_bilty_due_date_corrections_no_update_delete
BEFORE UPDATE OR DELETE ON public.other_adda_bilty_due_date_corrections
FOR EACH ROW EXECUTE FUNCTION public.ut_guard_other_adda_bilty_due_date_correction();
CREATE TRIGGER other_adda_bilty_due_date_corrections_no_truncate
BEFORE TRUNCATE ON public.other_adda_bilty_due_date_corrections
FOR EACH STATEMENT EXECUTE FUNCTION public.ut_guard_other_adda_bilty_due_date_correction();

ALTER TABLE public.other_adda_bilty_due_date_corrections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.other_adda_bilty_due_date_corrections FORCE ROW LEVEL SECURITY;
CREATE POLICY other_adda_bilty_due_date_corrections_tenant_read
ON public.other_adda_bilty_due_date_corrections
FOR SELECT TO authenticated
USING (
  public.current_user_role() IN ('super_admin','adda_admin','operator')
  AND EXISTS (SELECT 1 FROM public.profiles profile
    WHERE profile.id=auth.uid() AND profile.is_active=true)
  AND (adda_id=public.current_user_adda_id() OR public.is_super_admin())
);

CREATE FUNCTION public.correct_other_adda_bilty_due_date(
  p_bilty_id uuid,
  p_new_due_date date,
  p_reason text,
  p_request_id uuid
)
RETURNS uuid
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  v_booking public.bookings%ROWTYPE;
  v_link public.other_adda_bilty_obligation_links%ROWTYPE;
  v_obligation public.other_adda_transactions%ROWTYPE;
  v_existing public.other_adda_bilty_due_date_corrections%ROWTYPE;
  v_adda_id uuid;
  v_reason text;
  v_current_due_date date;
  v_correction_id uuid;
  v_link_count bigint;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='active_authenticated_profile_required';
  END IF;
  IF p_bilty_id IS NULL OR p_new_due_date IS NULL OR p_request_id IS NULL
     OR p_reason IS NULL OR pg_catalog.btrim(p_reason)=''
     OR pg_catalog.length(pg_catalog.btrim(p_reason))>2000 THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='invalid_other_adda_bilty_due_date_correction_payload';
  END IF;
  v_reason:=pg_catalog.btrim(p_reason);

  SELECT booking.* INTO v_booking
  FROM public.bookings booking
  WHERE booking.id=p_bilty_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='other_adda_bilty_not_found';
  END IF;
  v_adda_id:=public.ut_other_adda_authorize(v_booking.adda_id,true);
  IF v_adda_id IS DISTINCT FROM v_booking.adda_id THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='tenant_mismatch';
  END IF;
  IF v_booking.freight_receivable_from IS DISTINCT FROM 'other_adda'
     OR v_booking.freight_receivable_other_adda_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='other_adda_bilty_obligation_not_found';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_adda_id::text||':'||p_request_id::text,0));

  SELECT link.* INTO v_link
  FROM public.other_adda_bilty_obligation_links link
  WHERE link.adda_id=v_adda_id AND link.booking_id=v_booking.id
    AND link.other_adda_id=v_booking.freight_receivable_other_adda_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='other_adda_bilty_obligation_not_found';
  END IF;
  SELECT pg_catalog.count(*) INTO v_link_count
  FROM public.other_adda_bilty_obligation_links link
  WHERE link.adda_id=v_adda_id AND link.booking_id=v_booking.id;
  IF v_link_count<>1 THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='other_adda_bilty_obligation_mismatch';
  END IF;

  SELECT obligation.* INTO v_obligation
  FROM public.other_adda_transactions obligation
  WHERE obligation.id=v_link.obligation_transaction_id
    AND obligation.adda_id=v_link.adda_id
    AND obligation.other_adda_id=v_link.other_adda_id
  FOR UPDATE;
  IF NOT FOUND
     OR v_link.adda_id IS DISTINCT FROM v_booking.adda_id
     OR v_link.other_adda_id IS DISTINCT FROM v_booking.freight_receivable_other_adda_id
     OR v_obligation.event_type IS DISTINCT FROM 'obligation'
     OR v_obligation.origin IS DISTINCT FROM 'bilty'
     OR v_obligation.side IS DISTINCT FROM 'receivable'
     OR v_obligation.amount IS DISTINCT FROM v_booking.freight THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='other_adda_bilty_obligation_mismatch';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.other_adda_transactions reversal
    WHERE reversal.adda_id=v_obligation.adda_id
      AND reversal.other_adda_id=v_obligation.other_adda_id
      AND reversal.event_type='reversal'
      AND reversal.reverses_transaction_id=v_obligation.id
  ) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='other_adda_bilty_obligation_reversed';
  END IF;
  IF p_new_due_date<v_obligation.transaction_date THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='other_adda_bilty_due_date_invalid';
  END IF;

  SELECT correction.* INTO v_existing
  FROM public.other_adda_bilty_due_date_corrections correction
  WHERE correction.adda_id=v_adda_id AND correction.request_id=p_request_id;
  IF FOUND THEN
    IF v_existing.other_adda_id IS DISTINCT FROM v_link.other_adda_id
       OR v_existing.booking_id IS DISTINCT FROM v_booking.id
       OR v_existing.obligation_transaction_id IS DISTINCT FROM v_obligation.id
       OR v_existing.new_due_date IS DISTINCT FROM p_new_due_date
       OR v_existing.reason IS DISTINCT FROM v_reason
       OR v_existing.corrected_by IS DISTINCT FROM auth.uid() THEN
      RAISE EXCEPTION USING ERRCODE='23505',MESSAGE='other_adda_bilty_due_date_idempotency_mismatch';
    END IF;
    RETURN v_existing.id;
  END IF;

  SELECT correction.new_due_date INTO v_current_due_date
  FROM public.other_adda_bilty_due_date_corrections correction
  WHERE correction.adda_id=v_adda_id
    AND correction.obligation_transaction_id=v_obligation.id
  ORDER BY correction.corrected_at DESC,correction.id DESC
  LIMIT 1;
  IF NOT FOUND THEN v_current_due_date:=v_obligation.due_date; END IF;
  IF v_current_due_date IS NOT DISTINCT FROM p_new_due_date THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='other_adda_bilty_due_date_unchanged';
  END IF;

  INSERT INTO public.other_adda_bilty_due_date_corrections(
    adda_id,other_adda_id,booking_id,obligation_transaction_id,
    previous_due_date,new_due_date,reason,request_id,corrected_by
  ) VALUES (
    v_adda_id,v_link.other_adda_id,v_booking.id,v_obligation.id,
    v_current_due_date,p_new_due_date,v_reason,p_request_id,auth.uid()
  ) RETURNING id INTO v_correction_id;
  RETURN v_correction_id;
END;
$function$;

ALTER FUNCTION public.ut_guard_other_adda_bilty_due_date_correction() OWNER TO postgres;
ALTER FUNCTION public.correct_other_adda_bilty_due_date(uuid,date,text,uuid) OWNER TO postgres;

REVOKE ALL ON public.other_adda_bilty_due_date_corrections
  FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.other_adda_bilty_due_date_corrections TO authenticated;
REVOKE ALL ON FUNCTION public.ut_guard_other_adda_bilty_due_date_correction()
  FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.correct_other_adda_bilty_due_date(uuid,date,text,uuid)
  FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.correct_other_adda_bilty_due_date(uuid,date,text,uuid)
  TO authenticated,service_role;

CREATE OR REPLACE FUNCTION public.get_other_adda_due_reminders(
  p_other_adda_id uuid,p_as_of_date date DEFAULT NULL
)
RETURNS TABLE(
  transaction_id uuid,transaction_date date,due_date date,side text,amount numeric,
  reference_no text,description text,due_status text,days_overdue integer,days_remaining integer
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  v_tenant uuid;
  v_as_of date;
BEGIN
  SELECT master.adda_id INTO v_tenant
  FROM public.other_addas master WHERE master.id=p_other_adda_id;
  v_tenant:=public.ut_other_adda_authorize(v_tenant,false);
  IF NOT EXISTS (SELECT 1 FROM public.other_addas master
    WHERE master.id=p_other_adda_id AND master.adda_id=v_tenant) THEN
    RAISE EXCEPTION 'other_adda_not_found';
  END IF;
  v_as_of:=coalesce(p_as_of_date,
    pg_catalog.timezone('Asia/Karachi',pg_catalog.statement_timestamp())::date);
  RETURN QUERY
  SELECT obligation.id,obligation.transaction_date,effective_due.due_date,obligation.side,
    obligation.amount-coalesce(allocation_state.net_allocated,0),
    obligation.reference_no,obligation.description,
    CASE WHEN effective_due.due_date<v_as_of THEN 'overdue'
      WHEN effective_due.due_date=v_as_of THEN 'due_today' ELSE 'upcoming' END,
    CASE WHEN effective_due.due_date<v_as_of THEN v_as_of-effective_due.due_date ELSE NULL END,
    CASE WHEN effective_due.due_date>v_as_of THEN effective_due.due_date-v_as_of ELSE NULL END
  FROM public.other_adda_transactions obligation
  LEFT JOIN LATERAL (
    SELECT correction.new_due_date AS due_date
    FROM public.other_adda_bilty_due_date_corrections correction
    WHERE correction.adda_id=obligation.adda_id
      AND correction.obligation_transaction_id=obligation.id
    ORDER BY correction.corrected_at DESC,correction.id DESC
    LIMIT 1
  ) latest_correction ON true
  CROSS JOIN LATERAL (
    SELECT coalesce(latest_correction.due_date,obligation.due_date) AS due_date
  ) effective_due
  LEFT JOIN LATERAL (
    SELECT coalesce(pg_catalog.sum(CASE WHEN payment.event_type='payment'
      THEN allocation.amount ELSE -allocation.amount END),0) AS net_allocated
    FROM public.other_adda_payment_allocations allocation
    JOIN public.other_adda_payments payment ON payment.id=allocation.payment_id
      AND payment.adda_id=allocation.adda_id AND payment.other_adda_id=allocation.other_adda_id
    WHERE allocation.obligation_transaction_id=obligation.id
      AND allocation.adda_id=obligation.adda_id
      AND allocation.other_adda_id=obligation.other_adda_id
  ) allocation_state ON true
  WHERE obligation.adda_id=v_tenant AND obligation.other_adda_id=p_other_adda_id
    AND obligation.event_type='obligation' AND effective_due.due_date IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM public.other_adda_transactions reversal
      WHERE reversal.adda_id=obligation.adda_id
        AND reversal.other_adda_id=obligation.other_adda_id
        AND reversal.event_type='reversal'
        AND reversal.reverses_transaction_id=obligation.id)
    AND obligation.amount-coalesce(allocation_state.net_allocated,0)>0
  ORDER BY effective_due.due_date,obligation.transaction_date,obligation.id;
END;
$function$;

DO $other_adda_bilty_due_date_correction_postcondition$
DECLARE
  v_corrector pg_catalog.pg_proc%ROWTYPE;
  v_reminder pg_catalog.pg_proc%ROWTYPE;
  v_table oid:=pg_catalog.to_regclass('public.other_adda_bilty_due_date_corrections');
  v_authenticated oid:=(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='authenticated');
BEGIN
  IF v_table IS NULL OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_class relation
    WHERE relation.oid=v_table AND relation.relrowsecurity AND relation.relforcerowsecurity
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_policy policy
    WHERE policy.polrelid=v_table AND policy.polname='other_adda_bilty_due_date_corrections_tenant_read'
      AND policy.polcmd='r' AND policy.polpermissive
      AND policy.polroles=ARRAY[v_authenticated]::oid[]
      AND pg_catalog.pg_get_expr(policy.polqual,policy.polrelid) ILIKE '%current_user_adda_id%'
      AND pg_catalog.pg_get_expr(policy.polqual,policy.polrelid) ILIKE '%is_super_admin%'
      AND pg_catalog.pg_get_expr(policy.polqual,policy.polrelid) ILIKE '%is_active%'
  ) THEN
    RAISE EXCEPTION 'OTHER_ADDA_BILTY_DUE_DATE_CORRECTION_RLS_POSTCONDITION_FAILED';
  END IF;
  IF NOT pg_catalog.has_table_privilege('authenticated',v_table,'SELECT')
     OR pg_catalog.has_table_privilege('authenticated',v_table,'INSERT')
     OR pg_catalog.has_table_privilege('authenticated',v_table,'UPDATE')
     OR pg_catalog.has_table_privilege('authenticated',v_table,'DELETE')
     OR pg_catalog.has_table_privilege('anon',v_table,'SELECT') THEN
    RAISE EXCEPTION 'OTHER_ADDA_BILTY_DUE_DATE_CORRECTION_TABLE_ACL_FAILED';
  END IF;
  IF pg_catalog.to_regprocedure('public.correct_other_adda_bilty_due_date(uuid,date,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'OTHER_ADDA_BILTY_DUE_DATE_CORRECTION_RPC_MISSING';
  END IF;
  SELECT * INTO v_corrector FROM pg_catalog.pg_proc
  WHERE oid='public.correct_other_adda_bilty_due_date(uuid,date,text,uuid)'::pg_catalog.regprocedure;
  IF v_corrector.proowner<>'postgres'::pg_catalog.regrole OR NOT v_corrector.prosecdef
     OR v_corrector.provolatile<>'v'
     OR NOT (v_corrector.proconfig @> ARRAY['search_path=""']::text[])
     OR NOT pg_catalog.has_function_privilege('authenticated',v_corrector.oid,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role',v_corrector.oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',v_corrector.oid,'EXECUTE')
     OR EXISTS (SELECT 1 FROM pg_catalog.aclexplode(coalesce(v_corrector.proacl,
       pg_catalog.acldefault('f',v_corrector.proowner))) acl
       WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE') THEN
    RAISE EXCEPTION 'OTHER_ADDA_BILTY_DUE_DATE_CORRECTION_RPC_SECURITY_FAILED';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger trigger_row
    WHERE trigger_row.tgrelid=v_table AND NOT trigger_row.tgisinternal
      AND trigger_row.tgname='other_adda_bilty_due_date_corrections_no_update_delete'
      AND trigger_row.tgenabled<>'D')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_trigger trigger_row
    WHERE trigger_row.tgrelid=v_table AND NOT trigger_row.tgisinternal
      AND trigger_row.tgname='other_adda_bilty_due_date_corrections_no_truncate'
      AND trigger_row.tgenabled<>'D') THEN
    RAISE EXCEPTION 'OTHER_ADDA_BILTY_DUE_DATE_CORRECTION_APPEND_ONLY_FAILED';
  END IF;
  SELECT * INTO v_reminder FROM pg_catalog.pg_proc
  WHERE oid='public.get_other_adda_due_reminders(uuid,date)'::pg_catalog.regprocedure;
  IF v_reminder.proowner<>'postgres'::pg_catalog.regrole OR NOT v_reminder.prosecdef
     OR v_reminder.provolatile<>'s'
     OR NOT (v_reminder.proconfig @> ARRAY['search_path=""']::text[])
     OR NOT pg_catalog.has_function_privilege('authenticated',v_reminder.oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',v_reminder.oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',v_reminder.oid,'EXECUTE')
     OR EXISTS (SELECT 1 FROM pg_catalog.aclexplode(coalesce(v_reminder.proacl,
       pg_catalog.acldefault('f',v_reminder.proowner))) acl
       WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE')
     OR pg_catalog.pg_get_functiondef(v_reminder.oid) NOT ILIKE '%other_adda_bilty_due_date_corrections%'
     OR pg_catalog.pg_get_functiondef(v_reminder.oid) NOT ILIKE '%other_adda_payment_allocations%' THEN
    RAISE EXCEPTION 'OTHER_ADDA_DUE_REMINDER_CORRECTION_POSTCONDITION_FAILED';
  END IF;
END;
$other_adda_bilty_due_date_correction_postcondition$;

COMMIT;
