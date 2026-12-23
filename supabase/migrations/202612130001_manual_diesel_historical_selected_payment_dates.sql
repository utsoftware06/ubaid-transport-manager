BEGIN;

-- A selected Manual Voucher Diesel payment belongs to the exact Diesel row
-- chosen by the protected wrapper. Its date is independent of unrelated
-- payments previously recorded for the same pump.
DO $manual_diesel_historical_payment_dates$
DECLARE
  helper_oid oid:=pg_catalog.to_regprocedure(
    'public.ut_apply_manual_voucher_diesel_selected_payment(bigint,uuid,uuid,uuid,bigint,uuid,uuid,date,numeric,text,text,text,uuid)'
  );
  wrapper_oid oid:=pg_catalog.to_regprocedure(
    'public.save_manual_voucher_diesel_with_payment(bigint,bigint,uuid,date,uuid,numeric,numeric,text,text,date,numeric,text,text,text)'
  );
  helper_before pg_catalog.pg_proc%ROWTYPE;
  helper_after pg_catalog.pg_proc%ROWTYPE;
  wrapper_owner oid;
  helper_definition text;
  patched_definition text;
  patched_source text;
  match_count integer;
  date_guard_pattern constant text:=
    'SELECT[[:space:]]+pg_catalog[.]max[(]payment[.]payment_date[)][[:space:]]+'||
    'INTO[[:space:]]+latest_payment_date[[:space:]]+'||
    'FROM[[:space:]]+public[.]petrol_pump_payments[[:space:]]+payment[[:space:]]+'||
    'WHERE[[:space:]]+payment[.]petrol_pump_id[[:space:]]*=[[:space:]]*p_petrol_pump_id[[:space:]]*;[[:space:]]+'||
    'IF[[:space:]]+latest_payment_date[[:space:]]+IS[[:space:]]+NOT[[:space:]]+NULL[[:space:]]+'||
    'AND[[:space:]]+p_payment_date[[:space:]]*<[[:space:]]*latest_payment_date[[:space:]]+THEN[[:space:]]+'||
    'RAISE[[:space:]]+EXCEPTION[[:space:]]+USING[[:space:]]+ERRCODE[[:space:]]*=[[:space:]]*''23514''[[:space:]]*,'||
    '[[:space:]]*MESSAGE[[:space:]]*=[[:space:]]*''MANUAL_DIESEL_SELECTED_PAYMENT_BACKDATE_NOT_ALLOWED''[[:space:]]*;[[:space:]]+'||
    'END[[:space:]]+IF[[:space:]]*;';
BEGIN
  IF helper_oid IS NULL OR wrapper_oid IS NULL THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_HISTORICAL_PAYMENT_REQUIRED_ROUTINE_MISSING';
  END IF;

  SELECT * INTO STRICT helper_before
  FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid=helper_oid;
  SELECT procedure_row.proowner INTO STRICT wrapper_owner
  FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid=wrapper_oid;

  IF helper_before.prosecdef IS DISTINCT FROM true
     OR helper_before.provolatile IS DISTINCT FROM 'v'
     OR helper_before.prolang IS DISTINCT FROM (
       SELECT language_row.oid
       FROM pg_catalog.pg_language language_row
       WHERE language_row.lanname='plpgsql'
     )
     OR helper_before.proowner IS DISTINCT FROM wrapper_owner
     OR NOT EXISTS (
       SELECT 1
       FROM pg_catalog.unnest(helper_before.proconfig) config_row(setting)
       WHERE pg_catalog.lower(pg_catalog.split_part(config_row.setting,'=',1))='search_path'
         AND pg_catalog.btrim(pg_catalog.substr(
           config_row.setting,pg_catalog.strpos(config_row.setting,'=')+1
         )) IN ('','""')
     )
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.unnest(helper_before.proconfig) config_row(setting)
       WHERE pg_catalog.lower(pg_catalog.split_part(config_row.setting,'=',1))='search_path'
         AND pg_catalog.btrim(pg_catalog.substr(
           config_row.setting,pg_catalog.strpos(config_row.setting,'=')+1
         )) NOT IN ('','""')
     ) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_HISTORICAL_PAYMENT_HELPER_SECURITY_CONTRACT_MISMATCH';
  END IF;

  IF pg_catalog.has_function_privilege('anon',helper_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated',helper_oid,'EXECUTE')
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(coalesce(
         helper_before.proacl,
         pg_catalog.acldefault('f',helper_before.proowner)
       )) acl_row
       WHERE acl_row.grantee=0 AND acl_row.privilege_type='EXECUTE'
     ) THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_HISTORICAL_PAYMENT_HELPER_ACL_MISMATCH';
  END IF;

  IF helper_before.prosrc !~* 'INSERT[[:space:]]+INTO[[:space:]]+public[.]petrol_pump_payment_allocations'
     OR helper_before.prosrc !~* 'saved_payment_id[[:space:]]*,[[:space:]]*p_diesel_entry_id[[:space:]]*,[[:space:]]*normalized_amount' THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_HISTORICAL_PAYMENT_SELECTED_ALLOCATION_CONTRACT_MISMATCH';
  END IF;

  SELECT pg_catalog.count(*)::integer INTO match_count
  FROM pg_catalog.regexp_matches(helper_before.prosrc,date_guard_pattern,'gi');
  IF match_count<>1 THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_HISTORICAL_PAYMENT_DATE_GUARD_SHAPE_UNEXPECTED';
  END IF;

  helper_definition:=pg_catalog.pg_get_functiondef(helper_oid);
  SELECT pg_catalog.count(*)::integer INTO match_count
  FROM pg_catalog.regexp_matches(helper_definition,date_guard_pattern,'gi');
  IF match_count<>1 THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_HISTORICAL_PAYMENT_DEFINITION_SHAPE_UNEXPECTED';
  END IF;

  patched_source:=pg_catalog.regexp_replace(helper_before.prosrc,date_guard_pattern,E'\n  ','i');
  patched_definition:=pg_catalog.regexp_replace(helper_definition,date_guard_pattern,E'\n  ','i');
  IF patched_source IS NOT DISTINCT FROM helper_before.prosrc
     OR patched_source ~* 'MANUAL_DIESEL_SELECTED_PAYMENT_BACKDATE_NOT_ALLOWED'
     OR patched_source ~* 'p_payment_date[[:space:]]*<[[:space:]]*latest_payment_date' THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_HISTORICAL_PAYMENT_DATE_GUARD_REMAINS';
  END IF;

  -- Recreate only this private helper from its current catalog definition.
  -- CREATE OR REPLACE preserves its owner and ACL; postconditions below check
  -- those, SECURITY DEFINER, search_path, signature, and all other attributes.
  EXECUTE patched_definition;

  SELECT * INTO STRICT helper_after
  FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid=helper_oid;

  IF helper_after.prosrc IS DISTINCT FROM patched_source
     OR helper_after.proowner IS DISTINCT FROM helper_before.proowner
     OR helper_after.proacl IS DISTINCT FROM helper_before.proacl
     OR helper_after.prosecdef IS DISTINCT FROM helper_before.prosecdef
     OR helper_after.proconfig IS DISTINCT FROM helper_before.proconfig
     OR helper_after.provolatile IS DISTINCT FROM helper_before.provolatile
     OR helper_after.prolang IS DISTINCT FROM helper_before.prolang
     OR helper_after.proargtypes IS DISTINCT FROM helper_before.proargtypes
     OR helper_after.proargnames IS DISTINCT FROM helper_before.proargnames
     OR helper_after.proargmodes IS DISTINCT FROM helper_before.proargmodes
     OR helper_after.provariadic IS DISTINCT FROM helper_before.provariadic
     OR helper_after.prorettype IS DISTINCT FROM helper_before.prorettype
     OR helper_after.proretset IS DISTINCT FROM helper_before.proretset
     OR helper_after.proisstrict IS DISTINCT FROM helper_before.proisstrict
     OR helper_after.proparallel IS DISTINCT FROM helper_before.proparallel
     OR helper_after.proleakproof IS DISTINCT FROM helper_before.proleakproof
     OR helper_after.prokind IS DISTINCT FROM helper_before.prokind THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_HISTORICAL_PAYMENT_HELPER_CONTRACT_CHANGED';
  END IF;

  IF helper_after.prosrc ~* 'MANUAL_DIESEL_SELECTED_PAYMENT_BACKDATE_NOT_ALLOWED'
     OR helper_after.prosrc ~* 'p_payment_date[[:space:]]*<[[:space:]]*latest_payment_date'
     OR helper_after.prosrc !~* 'saved_payment_id[[:space:]]*,[[:space:]]*p_diesel_entry_id[[:space:]]*,[[:space:]]*normalized_amount' THEN
    RAISE EXCEPTION 'MANUAL_DIESEL_HISTORICAL_PAYMENT_POSTCONDITION_FAILED';
  END IF;
END
$manual_diesel_historical_payment_dates$;

COMMIT;
