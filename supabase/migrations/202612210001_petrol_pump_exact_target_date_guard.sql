-- Exact-target Diesel installment date-guard compatibility.
-- Keep all writes and their postconditions in one DO statement: SQL Editor
-- execution boundaries cannot discard a temporary snapshot between statements.
DO $exact_target_date_guard$
DECLARE
  generic_oid oid:=pg_catalog.to_regprocedure(
    'public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)'
  );
  target_oid oid:=pg_catalog.to_regprocedure(
    'public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)'
  );
  helper_oid oid;
  source_body text;
  generic_source text;
  target_source_before text;
  helper_source text;
  target_source text;
  expected_helper_source text;
  expected_target_source text;
  patched_body text;
  target_definition text;
  patched_definition text;
  match_count integer;
  generic_before record;
  target_before record;
  generic_after record;
  target_after record;
  helper_after record;
  guard_anchor constant text:=
    'if exists(select 1 from public.manual_voucher_diesel_initial_payments link join public.petrol_pump_payments targeted_payment on targeted_payment.id=link.payment_id where targeted_payment.petrol_pump_id=p_petrol_pump_id and p_payment_date<targeted_payment.payment_date) then raise exception using errcode=''23514'',message=''PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT''; end if;';
  guard_replacement constant text:=
    'if p_allow_locked_manual_backdate is not true and exists(select 1 from public.manual_voucher_diesel_initial_payments link join public.petrol_pump_payments targeted_payment on targeted_payment.id=link.payment_id where targeted_payment.petrol_pump_id=p_petrol_pump_id and p_payment_date<targeted_payment.payment_date) then raise exception using errcode=''23514'',message=''PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT''; end if;';
  target_call_pattern constant text:=
    'public[.]save_petrol_pump_payment[[:space:]]*[(][[:space:]]*NULL[[:space:]]*,[[:space:]]*p_petrol_pump_id[[:space:]]*,[[:space:]]*p_payment_date[[:space:]]*,[[:space:]]*0[[:space:]]*,[[:space:]]*normalized_amount[[:space:]]*,[[:space:]]*p_payment_method[[:space:]]*,[[:space:]]*normalized_reference[[:space:]]*,[[:space:]]*normalized_remarks[[:space:]]*[)]';
  target_call_replacement constant text:=
    'public.ut_save_petrol_pump_payment_internal(NULL,p_petrol_pump_id,p_payment_date,0,normalized_amount,p_payment_method,normalized_reference,normalized_remarks,true)';
BEGIN
  -- Fail closed on signature drift, duplicate overloads, or replay.
  IF generic_oid IS NULL OR target_oid IS NULL
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row
         WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace
           AND procedure_row.proname='save_petrol_pump_payment')<>1
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row
         WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace
           AND procedure_row.proname='create_petrol_pump_diesel_installment_payment')<>1
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row
         WHERE procedure_row.pronamespace='public'::pg_catalog.regnamespace
           AND procedure_row.proname='ut_save_petrol_pump_payment_internal')<>0
     OR pg_catalog.to_regprocedure(
       'public.ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean)'
     ) IS NOT NULL THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_PREFLIGHT_SIGNATURE_OR_REPLAY_CONFLICT';
  END IF;

  SELECT procedure_row.prosrc INTO source_body
  FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=generic_oid;
  SELECT procedure_row.prosrc INTO target_source_before
  FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=target_oid;
  generic_source:=source_body;

  IF pg_catalog.strpos(source_body,guard_anchor)=0
     OR pg_catalog.strpos(source_body,'MANUAL_DIESEL_SELECTED_PAYMENT_EDIT_LOCKED')=0
     OR pg_catalog.strpos(source_body,'rebuild_petrol_pump_accounting')=0
     OR pg_catalog.strpos(target_source_before,'public.save_petrol_pump_payment(')=0
     OR pg_catalog.strpos(target_source_before,'prior_allocations')=0
     OR pg_catalog.strpos(target_source_before,'rebuilt_prior_allocations IS DISTINCT FROM prior_allocations')=0
     OR pg_catalog.strpos(target_source_before,'PETROL_DIESEL_INSTALLMENT_WOULD_REASSIGN_HISTORICAL_FIFO')=0 THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_PREFLIGHT_SOURCE_CONTRACT_FAILED';
  END IF;

  -- The public writer historically had either the original public, pg_temp
  -- path or the already hardened pg_catalog path. No other configuration,
  -- owner, security mode, volatility, or grant state is accepted.
  IF (SELECT procedure_row.proowner<>(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
         OR NOT procedure_row.prosecdef OR procedure_row.provolatile<>'v'
         OR regexp_replace(coalesce(procedure_row.proconfig::text,''),'[{}," ]','','g') NOT IN ('search_path=pg_catalog','search_path=publicpg_temp')
      FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=generic_oid)
     OR (SELECT procedure_row.proowner<>(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
         OR NOT procedure_row.prosecdef OR procedure_row.provolatile<>'v'
         OR NOT ('search_path=""'=ANY(coalesce(procedure_row.proconfig,ARRAY[]::text[])))
      FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=target_oid)
     OR NOT pg_catalog.has_function_privilege('authenticated',generic_oid,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role',generic_oid,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated',target_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',target_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',target_oid,'EXECUTE')
     OR EXISTS(
       SELECT 1 FROM pg_catalog.pg_proc procedure_row,
         LATERAL pg_catalog.aclexplode(coalesce(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) acl_row
       WHERE procedure_row.oid=generic_oid AND acl_row.privilege_type='EXECUTE'
         AND acl_row.grantee<>0
         AND acl_row.grantee NOT IN (
           procedure_row.proowner,
           (SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='authenticated'),
           (SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='service_role'),
           (SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='anon')
         )
     ) THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_PREFLIGHT_SECURITY_CONTRACT_FAILED';
  END IF;

  -- Keep these changes and all subsequent function work in this DO statement.
  EXECUTE 'REVOKE ALL ON FUNCTION public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text) FROM PUBLIC,anon';
  EXECUTE 'ALTER FUNCTION public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text) SET search_path = pg_catalog';

  -- Snapshot metadata in PL/pgSQL records after the intentional ACL/path
  -- normalization, before CREATE OR REPLACE touches the exact-target RPC.
  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.prosecdef,
         procedure_row.provolatile,procedure_row.proconfig,procedure_row.prosrc
    INTO generic_before
  FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=generic_oid;
  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.prosecdef,
         procedure_row.provolatile,procedure_row.proconfig,procedure_row.prosrc
    INTO target_before
  FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=target_oid;

  -- Build a private copy of the complete generic writer, changing only the
  -- pump-wide chronology predicate. Its public version keeps that guard.
  IF source_body IS NULL OR pg_catalog.strpos(source_body,guard_anchor)=0
     OR pg_catalog.strpos(source_body,guard_replacement)>0 THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_PRIVATE_WRITER_SOURCE_MISMATCH';
  END IF;
  patched_body:=pg_catalog.replace(source_body,guard_anchor,guard_replacement);
  IF pg_catalog.strpos(patched_body,'MANUAL_DIESEL_SELECTED_PAYMENT_EDIT_LOCKED')=0
     OR pg_catalog.strpos(patched_body,'PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT')=0
     OR pg_catalog.strpos(patched_body,'public.rebuild_petrol_pump_accounting')=0 THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_PRIVATE_WRITER_VALIDATION_FAILED';
  END IF;

  EXECUTE pg_catalog.format(
    'CREATE OR REPLACE FUNCTION public.ut_save_petrol_pump_payment_internal(p_payment_id bigint,p_petrol_pump_id uuid,p_payment_date date,p_advance_used numeric,p_payment_now numeric,p_payment_method text,p_reference_no text,p_remarks text,p_allow_locked_manual_backdate boolean) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS %L',
    patched_body
  );
  helper_oid:=pg_catalog.to_regprocedure(
    'public.ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean)'
  );
  EXECUTE 'ALTER FUNCTION public.ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean) OWNER TO postgres';
  EXECUTE 'REVOKE ALL ON FUNCTION public.ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean) FROM PUBLIC,anon,authenticated,service_role';

  -- Patch only the exact-target wrapper's one generic-writer invocation.
  SELECT pg_catalog.pg_get_functiondef(target_oid) INTO target_definition;
  SELECT pg_catalog.count(*)::integer INTO match_count
  FROM pg_catalog.regexp_matches(target_definition,target_call_pattern,'gi');
  IF match_count<>1 THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_TARGET_CALL_SHAPE_UNEXPECTED';
  END IF;
  patched_definition:=pg_catalog.regexp_replace(target_definition,target_call_pattern,target_call_replacement,'i');
  IF pg_catalog.strpos(patched_definition,'rebuilt_prior_allocations IS DISTINCT FROM prior_allocations')=0
     OR pg_catalog.strpos(patched_definition,'PETROL_DIESEL_INSTALLMENT_WOULD_REASSIGN_HISTORICAL_FIFO')=0
     OR pg_catalog.strpos(patched_definition,'ut_save_petrol_pump_payment_internal(NULL,p_petrol_pump_id,p_payment_date,0,normalized_amount,p_payment_method,normalized_reference,normalized_remarks,true)')=0 THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_TARGET_ASSERTION_SHAPE_UNEXPECTED';
  END IF;
  EXECUTE patched_definition;

  SELECT procedure_row.prosrc INTO generic_source
  FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=generic_oid;
  SELECT procedure_row.prosrc INTO helper_source
  FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=helper_oid;
  SELECT procedure_row.prosrc INTO target_source
  FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=target_oid;
  expected_target_source:=pg_catalog.regexp_replace(target_source_before,target_call_pattern,target_call_replacement,'i');
  expected_helper_source:=pg_catalog.replace(generic_source,guard_anchor,guard_replacement);

  IF generic_oid IS NULL OR helper_oid IS NULL OR target_oid IS NULL
     OR pg_catalog.strpos(generic_source,'PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT')=0
     OR pg_catalog.strpos(generic_source,'ut_save_petrol_pump_payment_internal')>0
     OR pg_catalog.strpos(helper_source,'if p_allow_locked_manual_backdate is not true and exists(')=0
     OR pg_catalog.strpos(helper_source,'MANUAL_DIESEL_SELECTED_PAYMENT_EDIT_LOCKED')=0
     OR pg_catalog.strpos(helper_source,'PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT')=0
     OR helper_source IS DISTINCT FROM expected_helper_source
     OR pg_catalog.strpos(target_source,'public.ut_save_petrol_pump_payment_internal(')=0
     OR pg_catalog.strpos(target_source,'normalized_remarks,true')=0
     OR pg_catalog.strpos(target_source,'public.save_petrol_pump_payment(')>0
     OR pg_catalog.strpos(target_source,'rebuilt_prior_allocations IS DISTINCT FROM prior_allocations')=0
     OR pg_catalog.strpos(target_source,'PETROL_DIESEL_INSTALLMENT_WOULD_REASSIGN_HISTORICAL_FIFO')=0
     OR expected_target_source IS DISTINCT FROM target_source
     OR generic_source IS DISTINCT FROM source_body THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_POSTCONDITION_SOURCE_FAILED';
  END IF;

  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.prosecdef,
         procedure_row.provolatile,procedure_row.proconfig,procedure_row.prosrc
    INTO generic_after
  FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=generic_oid;
  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.prosecdef,
         procedure_row.provolatile,procedure_row.proconfig,procedure_row.prosrc
    INTO target_after
  FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=target_oid;
  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.prosecdef,
         procedure_row.provolatile,procedure_row.proconfig,procedure_row.prosrc
    INTO helper_after
  FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=helper_oid;

  IF generic_after.proowner IS DISTINCT FROM generic_before.proowner
     OR generic_after.proacl IS DISTINCT FROM generic_before.proacl
     OR generic_after.prosecdef IS DISTINCT FROM generic_before.prosecdef
     OR generic_after.provolatile IS DISTINCT FROM generic_before.provolatile
     OR generic_after.proconfig IS DISTINCT FROM generic_before.proconfig
     OR target_after.proowner IS DISTINCT FROM target_before.proowner
     OR target_after.proacl IS DISTINCT FROM target_before.proacl
     OR target_after.prosecdef IS DISTINCT FROM target_before.prosecdef
     OR target_after.provolatile IS DISTINCT FROM target_before.provolatile
     OR target_after.proconfig IS DISTINCT FROM target_before.proconfig THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_PUBLIC_RPC_SECURITY_METADATA_CHANGED';
  END IF;

  IF helper_after.proowner<>(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
     OR NOT helper_after.prosecdef OR helper_after.provolatile<>'v'
     OR regexp_replace(coalesce(helper_after.proconfig::text,''),'[{}," ]','','g')<>'search_path=pg_catalog'
     OR generic_after.proowner<>(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
     OR NOT generic_after.prosecdef OR generic_after.provolatile<>'v'
     OR regexp_replace(coalesce(generic_after.proconfig::text,''),'[{}," ]','','g')<>'search_path=pg_catalog'
     OR target_after.proowner<>(SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='postgres')
     OR NOT target_after.prosecdef OR target_after.provolatile<>'v'
     OR NOT ('search_path=""'=ANY(coalesce(target_after.proconfig,ARRAY[]::text[])))
     OR pg_catalog.has_function_privilege('anon',helper_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated',helper_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',helper_oid,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('postgres',helper_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',generic_oid,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated',generic_oid,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role',generic_oid,'EXECUTE')
     OR EXISTS(
       SELECT 1 FROM pg_catalog.pg_proc procedure_row,
         LATERAL pg_catalog.aclexplode(coalesce(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))) acl_row
       WHERE procedure_row.oid=generic_oid
         AND acl_row.privilege_type='EXECUTE'
         AND acl_row.grantee IN (
           0,
           (SELECT role_row.oid FROM pg_catalog.pg_roles role_row WHERE role_row.rolname='anon')
         )
     )
     OR pg_catalog.has_function_privilege('anon',target_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',target_oid,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated',target_oid,'EXECUTE') THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_POSTCONDITION_SECURITY_FAILED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.prosrc ILIKE '%ut_save_petrol_pump_payment_internal%'
      AND procedure_row.oid<>target_oid
  ) OR (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row
        WHERE procedure_row.prosrc ILIKE '%ut_save_petrol_pump_payment_internal%')<>1 THEN
    RAISE EXCEPTION 'EXACT_TARGET_DATE_GUARD_UNEXPECTED_HELPER_CALLER';
  END IF;
END;
$exact_target_date_guard$;
