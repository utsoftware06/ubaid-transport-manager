BEGIN;

DO $preflight$
DECLARE
  writer_oid oid := pg_catalog.to_regprocedure('public.ut_write_driver_salary_allocations(uuid,boolean)');
  sync_oid oid := pg_catalog.to_regprocedure('public.sync_voucher_driver_earnings(bigint,uuid[])');
  writer_source text;
  sync_source text;
  manual_start integer;
  bilty_start integer;
  manual_source text;
  salary_sync_position integer;
  accounting_sync_position integer;
  insert_position integer;
  update_position integer;
  first_write_position integer;
BEGIN
  IF writer_oid IS NULL OR sync_oid IS NULL THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_RUNTIME_FIX_REQUIRED_FUNCTION_MISSING';
  END IF;

  SELECT procedure_row.prosrc INTO writer_source
  FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=writer_oid;
  SELECT procedure_row.prosrc INTO sync_source
  FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=sync_oid;

  salary_sync_position:=pg_catalog.strpos(pg_catalog.lower(writer_source),
    'set_config(''ut.driver_salary_sync'',''on'',true)');
  accounting_sync_position:=pg_catalog.strpos(pg_catalog.lower(writer_source),
    'set_config(''ut.driver_accounting_sync'',''on'',true)');
  insert_position:=pg_catalog.strpos(pg_catalog.lower(writer_source),'insert into public.driver_earnings');
  update_position:=pg_catalog.strpos(pg_catalog.lower(writer_source),'update public.driver_earnings');
  first_write_position:=CASE
    WHEN insert_position=0 THEN update_position
    WHEN update_position=0 THEN insert_position
    ELSE LEAST(insert_position,update_position)
  END;

  IF NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.oid=writer_oid
         AND procedure_row.proowner='postgres'::pg_catalog.regrole
         AND procedure_row.prosecdef
         AND procedure_row.proconfig @> ARRAY['search_path=""']::text[]
         AND NOT pg_catalog.has_function_privilege('authenticated',writer_oid,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('anon',writer_oid,'EXECUTE')
         AND NOT pg_catalog.has_function_privilege('service_role',writer_oid,'EXECUTE')
         AND NOT EXISTS (
           SELECT 1 FROM pg_catalog.aclexplode(
             COALESCE(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))
           ) acl_row WHERE acl_row.grantee=0 AND acl_row.privilege_type='EXECUTE'
         )
     ) OR writer_source !~* 'set_config\(''ut\.driver_salary_sync'',''on'',true\);'
       OR writer_source !~* 'INSERT INTO public\.driver_earnings'
       OR writer_source !~* 'UPDATE public\.driver_earnings'
       OR salary_sync_position<=0 OR first_write_position<=0
       OR salary_sync_position>=first_write_position
       OR (accounting_sync_position>0 AND
         (salary_sync_position>=accounting_sync_position OR accounting_sync_position>=first_write_position)) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_RUNTIME_FIX_WRITER_CONTRACT_MISMATCH';
  END IF;

  IF NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.oid=sync_oid
         AND procedure_row.proowner='postgres'::pg_catalog.regrole
         AND procedure_row.prosecdef
         AND procedure_row.proconfig @> ARRAY['search_path=""']::text[]
     ) OR sync_source !~* 'IF voucher_source=''manual'' THEN'
       OR pg_catalog.strpos(sync_source,'-- Existing Bilty / Movement Group behavior')=0 THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_RUNTIME_FIX_SYNC_CONTRACT_MISMATCH';
  END IF;

  manual_start:=pg_catalog.strpos(sync_source,'IF voucher_source=''manual'' THEN');
  bilty_start:=pg_catalog.strpos(sync_source,'-- Existing Bilty / Movement Group behavior');
  IF manual_start<=0 OR bilty_start<=manual_start THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_RUNTIME_FIX_BRANCH_BOUNDARY_MISSING';
  END IF;
  manual_source:=pg_catalog.substr(sync_source,manual_start,bilty_start-manual_start);
  IF manual_source !~* 'requested_count=0 AND item_count<>0'
     AND manual_source !~* 'IF requested_count>0 AND item_count>1 THEN' THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_RUNTIME_FIX_REMOVE_ALL_CONTRACT_UNKNOWN';
  END IF;

  IF NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_trigger trigger_row
       WHERE trigger_row.tgrelid='public.driver_earnings'::pg_catalog.regclass
         AND trigger_row.tgname='driver_earnings_protect'
         AND NOT trigger_row.tgisinternal
         AND trigger_row.tgenabled='O'
         AND trigger_row.tgtype=31
         AND trigger_row.tgqual IS NULL
         AND COALESCE(pg_catalog.array_length(trigger_row.tgattr::smallint[],1),0)=0
         AND trigger_row.tgfoid='public.ut_protect_driver_accounting()'::pg_catalog.regprocedure
     ) OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc guard_row
       WHERE guard_row.oid='public.ut_protect_driver_accounting()'::pg_catalog.regprocedure
         AND guard_row.prosrc ILIKE '%ut.driver_accounting_sync%'
     ) OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_trigger trigger_row
       WHERE trigger_row.tgrelid='public.driver_earnings'::pg_catalog.regclass
         AND trigger_row.tgname='driver_earnings_monthly_salary_guard'
         AND NOT trigger_row.tgisinternal
         AND trigger_row.tgenabled='O'
         AND trigger_row.tgtype=31
         AND trigger_row.tgqual IS NULL
         AND COALESCE(pg_catalog.array_length(trigger_row.tgattr::smallint[],1),0)=0
         AND trigger_row.tgfoid='public.ut_protect_driver_salary_earning_rows()'::pg_catalog.regprocedure
     ) OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc guard_row
       WHERE guard_row.oid='public.ut_protect_driver_salary_earning_rows()'::pg_catalog.regprocedure
         AND guard_row.prosrc ILIKE '%ut.driver_salary_sync%'
     ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_RUNTIME_FIX_ACCOUNTING_GUARD_MISMATCH';
  END IF;
END
$preflight$;

CREATE TEMP TABLE pg_temp.manual_voucher_driver_salary_runtime_fix_snapshot
ON COMMIT DROP AS
SELECT procedure_row.oid AS function_oid,procedure_row.proowner,procedure_row.proacl,
  procedure_row.proconfig,procedure_row.prosecdef,
  CASE WHEN procedure_row.oid='public.sync_voucher_driver_earnings(bigint,uuid[])'::pg_catalog.regprocedure
    THEN pg_catalog.md5(pg_catalog.substr(procedure_row.prosrc,
      pg_catalog.strpos(procedure_row.prosrc,'-- Existing Bilty / Movement Group behavior')))
    ELSE NULL END AS bilty_branch_hash
FROM pg_catalog.pg_proc procedure_row
WHERE procedure_row.oid IN (
  'public.ut_write_driver_salary_allocations(uuid,boolean)'::pg_catalog.regprocedure,
  'public.sync_voucher_driver_earnings(bigint,uuid[])'::pg_catalog.regprocedure
);

DO $replace_functions$
DECLARE
  writer_oid oid := 'public.ut_write_driver_salary_allocations(uuid,boolean)'::pg_catalog.regprocedure;
  sync_oid oid := 'public.sync_voucher_driver_earnings(bigint,uuid[])'::pg_catalog.regprocedure;
  writer_definition text;
  writer_source text;
  sync_definition text;
  sync_source text;
  manual_start integer;
  bilty_start integer;
  manual_source text;
  fixed_manual_source text;
  fixed_sync_definition text;
BEGIN
  SELECT procedure_row.prosrc INTO writer_source FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid=writer_oid;
  IF writer_source !~* 'set_config\(''ut\.driver_accounting_sync'',''on'',true\);' THEN
    writer_definition:=pg_catalog.pg_get_functiondef(writer_oid);
    writer_definition:=pg_catalog.regexp_replace(
      writer_definition,
      'pg_catalog\.set_config\(''ut\.driver_salary_sync'',''on'',true\);',
      'pg_catalog.set_config(''ut.driver_salary_sync'',''on'',true); PERFORM pg_catalog.set_config(''ut.driver_accounting_sync'',''on'',true);',
      'gi'
    );
    IF writer_definition=pg_catalog.pg_get_functiondef(writer_oid)
       OR writer_definition !~* 'set_config\(''ut\.driver_salary_sync'',''on'',true\);[[:space:]]+PERFORM pg_catalog\.set_config\(''ut\.driver_accounting_sync'',''on'',true\);' THEN
      RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_RUNTIME_FIX_WRITER_PATCH_FAILED';
    END IF;
    EXECUTE writer_definition;
  END IF;

  SELECT procedure_row.prosrc INTO sync_source FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid=sync_oid;
  manual_start:=pg_catalog.strpos(sync_source,'IF voucher_source=''manual'' THEN');
  bilty_start:=pg_catalog.strpos(sync_source,'-- Existing Bilty / Movement Group behavior');
  manual_source:=pg_catalog.substr(sync_source,manual_start,bilty_start-manual_start);
  IF manual_source ~* 'requested_count=0 AND item_count<>0' THEN
    fixed_manual_source:=pg_catalog.regexp_replace(
      manual_source,
      'IF[[:space:]]+\(requested_count=0[[:space:]]+AND[[:space:]]+item_count<>0\)[[:space:]]+OR[[:space:]]+\(requested_count>0[[:space:]]+AND[[:space:]]+item_count>1\)[[:space:]]+THEN',
      'IF requested_count>0 AND item_count>1 THEN',
      'gi'
    );
    IF fixed_manual_source=manual_source THEN
      RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_RUNTIME_FIX_REMOVE_ALL_PATCH_FAILED';
    END IF;
    sync_definition:=pg_catalog.pg_get_functiondef(sync_oid);
    fixed_sync_definition:=pg_catalog.replace(sync_definition,manual_source,fixed_manual_source);
    IF fixed_sync_definition=sync_definition THEN
      RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_RUNTIME_FIX_SYNC_PATCH_FAILED';
    END IF;
    EXECUTE fixed_sync_definition;
  END IF;
END
$replace_functions$;

DO $postconditions$
DECLARE
  writer_oid oid := 'public.ut_write_driver_salary_allocations(uuid,boolean)'::pg_catalog.regprocedure;
  sync_oid oid := 'public.sync_voucher_driver_earnings(bigint,uuid[])'::pg_catalog.regprocedure;
  writer_source text;
  sync_source text;
  manual_start integer;
  bilty_start integer;
  manual_source text;
  salary_sync_position integer;
  accounting_sync_position integer;
  insert_position integer;
  update_position integer;
  first_write_position integer;
BEGIN
  SELECT procedure_row.prosrc INTO writer_source FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid=writer_oid;
  SELECT procedure_row.prosrc INTO sync_source FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid=sync_oid;
  salary_sync_position:=pg_catalog.strpos(pg_catalog.lower(writer_source),
    'set_config(''ut.driver_salary_sync'',''on'',true)');
  accounting_sync_position:=pg_catalog.strpos(pg_catalog.lower(writer_source),
    'set_config(''ut.driver_accounting_sync'',''on'',true)');
  insert_position:=pg_catalog.strpos(pg_catalog.lower(writer_source),'insert into public.driver_earnings');
  update_position:=pg_catalog.strpos(pg_catalog.lower(writer_source),'update public.driver_earnings');
  first_write_position:=CASE
    WHEN insert_position=0 THEN update_position
    WHEN update_position=0 THEN insert_position
    ELSE LEAST(insert_position,update_position)
  END;
  manual_start:=pg_catalog.strpos(sync_source,'IF voucher_source=''manual'' THEN');
  bilty_start:=pg_catalog.strpos(sync_source,'-- Existing Bilty / Movement Group behavior');
  manual_source:=pg_catalog.substr(sync_source,manual_start,bilty_start-manual_start);

  IF writer_source !~* 'set_config\(''ut\.driver_salary_sync'',''on'',true\);'
     OR writer_source !~* 'set_config\(''ut\.driver_accounting_sync'',''on'',true\);'
     OR salary_sync_position<=0 OR accounting_sync_position<=0 OR first_write_position<=0
     OR salary_sync_position>=first_write_position
     OR accounting_sync_position>=first_write_position
     OR salary_sync_position>=accounting_sync_position
     OR manual_source !~* 'IF requested_count>0 AND item_count>1 THEN'
     OR manual_source ~* 'requested_count=0 AND item_count<>0'
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc current_row
         JOIN pg_temp.manual_voucher_driver_salary_runtime_fix_snapshot before_row
           ON before_row.function_oid=current_row.oid
         WHERE current_row.proowner IS NOT DISTINCT FROM before_row.proowner
           AND current_row.proacl IS NOT DISTINCT FROM before_row.proacl
           AND current_row.proconfig IS NOT DISTINCT FROM before_row.proconfig
           AND current_row.prosecdef IS NOT DISTINCT FROM before_row.prosecdef)<>2 THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_RUNTIME_FIX_POSTCONDITION_FAILED';
  END IF;

  IF (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc current_row
      JOIN pg_temp.manual_voucher_driver_salary_runtime_fix_snapshot before_row
        ON before_row.function_oid=current_row.oid)<>2
     OR (SELECT before_row.bilty_branch_hash
         FROM pg_temp.manual_voucher_driver_salary_runtime_fix_snapshot before_row
         WHERE before_row.function_oid=sync_oid)
        IS DISTINCT FROM
        (SELECT pg_catalog.md5(pg_catalog.substr(current_row.prosrc,
           pg_catalog.strpos(current_row.prosrc,'-- Existing Bilty / Movement Group behavior')))
         FROM pg_catalog.pg_proc current_row WHERE current_row.oid=sync_oid)
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_trigger trigger_row
       WHERE trigger_row.tgrelid='public.driver_earnings'::pg_catalog.regclass
         AND trigger_row.tgname='driver_earnings_protect'
         AND NOT trigger_row.tgisinternal
         AND trigger_row.tgenabled='O'
         AND trigger_row.tgtype=31
         AND trigger_row.tgqual IS NULL
         AND COALESCE(pg_catalog.array_length(trigger_row.tgattr::smallint[],1),0)=0
         AND trigger_row.tgfoid='public.ut_protect_driver_accounting()'::pg_catalog.regprocedure
     ) OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_trigger trigger_row
       WHERE trigger_row.tgrelid='public.driver_earnings'::pg_catalog.regclass
         AND trigger_row.tgname='driver_earnings_monthly_salary_guard'
         AND NOT trigger_row.tgisinternal
         AND trigger_row.tgenabled='O'
         AND trigger_row.tgtype=31
         AND trigger_row.tgqual IS NULL
         AND COALESCE(pg_catalog.array_length(trigger_row.tgattr::smallint[],1),0)=0
         AND trigger_row.tgfoid='public.ut_protect_driver_salary_earning_rows()'::pg_catalog.regprocedure
     ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_RUNTIME_FIX_SECURITY_OR_BILTY_CONTRACT_CHANGED';
  END IF;
END
$postconditions$;

COMMIT;
