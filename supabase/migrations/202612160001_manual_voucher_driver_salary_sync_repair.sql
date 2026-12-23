-- Repair the installed Driver Salary Voucher sync with the repository's
-- authoritative Manual branch and the 20261212 remove-all runtime fix.
-- The Bilty/Movement Group branch is copied unchanged from 202612110001.
-- CREATE OR REPLACE preserves the existing owner and ACL; metadata is checked
-- before commit. This migration changes one function body only.
BEGIN;

DO $preflight$
DECLARE
  target_oid oid := pg_catalog.to_regprocedure('public.sync_voucher_driver_earnings(bigint,uuid[])');
  overload_count integer;
  missing_columns text;
BEGIN
  IF pg_catalog.to_regrole('authenticated') IS NULL
     OR pg_catalog.to_regrole('anon') IS NULL
     OR pg_catalog.to_regrole('postgres') IS NULL THEN
    RAISE EXCEPTION 'DRIVER_SALARY_SYNC_REPAIR_REQUIRED_ROLES_MISSING';
  END IF;

  SELECT pg_catalog.count(*)::integer INTO overload_count
  FROM pg_catalog.pg_proc procedure_row
  JOIN pg_catalog.pg_namespace namespace_row ON namespace_row.oid=procedure_row.pronamespace
  WHERE namespace_row.nspname='public'
    AND procedure_row.proname='sync_voucher_driver_earnings';
  IF target_oid IS NULL OR overload_count<>1 THEN
    RAISE EXCEPTION 'DRIVER_SALARY_SYNC_REPAIR_FUNCTION_SIGNATURE_OR_OVERLOAD_CONFLICT';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid=target_oid
      AND procedure_row.proowner='postgres'::pg_catalog.regrole
      AND procedure_row.prosecdef
      AND procedure_row.proconfig @> ARRAY['search_path=""']::text[]
      AND procedure_row.prosrc ILIKE '%selected persisted gross expense totals%'
      AND pg_catalog.has_function_privilege('authenticated',target_oid,'EXECUTE')
      AND NOT pg_catalog.has_function_privilege('anon',target_oid,'EXECUTE')
      AND NOT EXISTS (
        SELECT 1
        FROM pg_catalog.aclexplode(
          coalesce(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))
        ) privilege
        WHERE privilege.grantee=0 AND privilege.privilege_type='EXECUTE'
      )
  ) THEN
    RAISE EXCEPTION 'DRIVER_SALARY_SYNC_REPAIR_EXISTING_SECURITY_CONTRACT_MISMATCH';
  END IF;

  IF pg_catalog.to_regprocedure('auth.uid()') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_role()') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_adda_id()') IS NULL
     OR pg_catalog.to_regprocedure('public.is_super_admin()') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_resolve_voucher_context(bigint)') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'DRIVER_SALARY_SYNC_REPAIR_REQUIRED_HELPER_MISSING';
  END IF;

  WITH required_columns(relation_name,column_name) AS (
    VALUES
      ('expenses','id'),('expenses','voucher_source'),('expenses','loading_id'),
      ('expenses','movement_group_id'),('expenses','archived_at'),
      ('profiles','id'),('profiles','is_active'),
      ('manual_voucher_details','voucher_id'),('manual_voucher_details','adda_id'),
      ('manual_voucher_details','vehicle_id'),('manual_voucher_details','status'),
      ('driver_earnings','id'),('driver_earnings','adda_id'),('driver_earnings','driver_id'),
      ('driver_earnings','vehicle_id'),('driver_earnings','gross_expense'),
      ('drivers','id'),('drivers','adda_id'),('vehicles','id'),('vehicles','adda_id'),
      ('voucher_driver_earnings','adda_id'),('voucher_driver_earnings','voucher_id'),
      ('voucher_driver_earnings','driver_earning_id'),
      ('expense_items','expense_id'),('expense_items','expense_class'),
      ('expense_items','expense_type'),('expense_items','amount'),
      ('expense_items','payment_method'),('expense_items','remarks')
  )
  SELECT pg_catalog.string_agg(required.relation_name||'.'||required.column_name,', ' ORDER BY required.relation_name,required.column_name)
  INTO missing_columns
  FROM required_columns required
  LEFT JOIN pg_catalog.pg_attribute attribute_row
    ON attribute_row.attrelid=pg_catalog.to_regclass('public.'||required.relation_name)
   AND attribute_row.attname=required.column_name
   AND attribute_row.attnum>0 AND NOT attribute_row.attisdropped
  WHERE attribute_row.attnum IS NULL;

  IF missing_columns IS NOT NULL THEN
    RAISE EXCEPTION 'DRIVER_SALARY_SYNC_REPAIR_REQUIRED_COLUMNS_MISSING: %',missing_columns;
  END IF;
END;
$preflight$;

DO $repair_and_verify$
DECLARE
  target_oid oid := 'public.sync_voucher_driver_earnings(bigint,uuid[])'::pg_catalog.regprocedure;
  before_row record;
  current_row record;
  sync_source text;
  manual_start integer;
  bilty_start integer;
  manual_source text;
  bilty_hash text;
BEGIN
  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.prosecdef,procedure_row.proconfig
  INTO before_row
  FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid=target_oid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'DRIVER_SALARY_SYNC_REPAIR_FUNCTION_SIGNATURE_OR_OVERLOAD_CONFLICT';
  END IF;

  EXECUTE $ddl$
CREATE OR REPLACE FUNCTION public.sync_voucher_driver_earnings(
  p_voucher_id bigint,
  p_driver_earning_ids uuid[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  voucher_source text;
  voucher_row public.expenses%ROWTYPE;
  voucher_context record;
  manual_detail public.manual_voucher_details%ROWTYPE;
  requested_count integer;
  valid_count integer;
  requested_total numeric;
  item_count integer;
  item_total numeric;
  source_lock record;
BEGIN
  IF auth.uid() IS NULL OR public.current_user_role() NOT IN('super_admin','adda_admin','operator') THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Unauthorized Voucher Driver linkage';
  END IF;

  SELECT voucher.voucher_source INTO voucher_source
  FROM public.expenses voucher WHERE voucher.id=p_voucher_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='Voucher not found';
  END IF;
  IF voucher_source='manual' THEN
    IF public.current_user_role() IS NULL
       OR public.current_user_role() NOT IN('super_admin','adda_admin','operator')
       OR NOT EXISTS (SELECT 1 FROM public.profiles profile
      WHERE profile.id=auth.uid() AND profile.is_active=true) THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_DRIVER_SALARY_ACTIVE_PROFILE_REQUIRED';
    END IF;
    PERFORM pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('manual-voucher:'||p_voucher_id::text,0));
  END IF;

  SELECT voucher.* INTO voucher_row
  FROM public.expenses voucher WHERE voucher.id=p_voucher_id FOR UPDATE;
  IF NOT FOUND OR voucher_row.voucher_source IS DISTINCT FROM voucher_source THEN
    RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='Voucher not found';
  END IF;
  SELECT * INTO voucher_context FROM public.ut_resolve_voucher_context(p_voucher_id);
  IF NOT FOUND OR voucher_context.context_archived_at IS NOT NULL THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='Voucher or tenant context is unavailable/read-only';
  END IF;
  IF NOT public.is_super_admin()
     AND voucher_context.context_adda_id IS DISTINCT FROM public.current_user_adda_id() THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Voucher belongs to another Adda';
  END IF;

  SELECT pg_catalog.count(*) INTO requested_count
  FROM (
    SELECT DISTINCT requested.id
    FROM pg_catalog.unnest(coalesce(p_driver_earning_ids,ARRAY[]::uuid[])) AS requested(id)
  ) requested;
  IF requested_count<>coalesce(pg_catalog.array_length(p_driver_earning_ids,1),0) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='Duplicate Driver earning selection';
  END IF;

  IF voucher_source='manual' THEN
    SELECT detail.* INTO manual_detail
    FROM public.manual_voucher_details detail
    WHERE detail.voucher_id=p_voucher_id FOR UPDATE;
    IF NOT FOUND OR voucher_row.voucher_source IS DISTINCT FROM 'manual'
       OR manual_detail.status IS DISTINCT FROM 'draft'
       OR voucher_row.archived_at IS NOT NULL
       OR voucher_row.loading_id IS NOT NULL OR voucher_row.movement_group_id IS NOT NULL
       OR manual_detail.adda_id IS DISTINCT FROM voucher_context.context_adda_id
       OR manual_detail.vehicle_id IS DISTINCT FROM voucher_context.context_vehicle_id
       OR NOT EXISTS (SELECT 1 FROM public.vehicles vehicle
         WHERE vehicle.id=manual_detail.vehicle_id AND vehicle.adda_id=manual_detail.adda_id) THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_VOUCHER_NOT_DRAFT_OR_CONTEXT_INVALID';
    END IF;
    IF NOT public.is_super_admin()
       AND manual_detail.adda_id IS DISTINCT FROM public.current_user_adda_id() THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Voucher belongs to another Adda';
    END IF;

    PERFORM public.ut_manual_voucher_source_items_assert(
      p_voucher_id,manual_detail.adda_id,manual_detail.vehicle_id);

    FOR source_lock IN
      SELECT source.id FROM public.driver_earnings source
      WHERE source.id=ANY(coalesce(p_driver_earning_ids,ARRAY[]::uuid[]))
      ORDER BY source.id FOR UPDATE
    LOOP
      NULL;
    END LOOP;
    SELECT pg_catalog.count(*)::integer INTO valid_count
    FROM public.driver_earnings source
    JOIN public.drivers driver ON driver.id=source.driver_id AND driver.adda_id=source.adda_id
    JOIN public.vehicles vehicle ON vehicle.id=source.vehicle_id AND vehicle.adda_id=source.adda_id
    WHERE source.id=ANY(coalesce(p_driver_earning_ids,ARRAY[]::uuid[]))
      AND source.adda_id=manual_detail.adda_id
      AND source.vehicle_id=manual_detail.vehicle_id
      AND source.gross_expense>0
      AND source.gross_expense::text NOT IN('NaN','Infinity','-Infinity')
      AND NOT EXISTS (SELECT 1 FROM public.voucher_driver_earnings existing_link
        WHERE existing_link.driver_earning_id=source.id
          AND existing_link.voucher_id<>p_voucher_id);
    IF valid_count<>requested_count THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='Driver earning is unavailable, invalid, or outside the Manual Voucher Vehicle/Adda';
    END IF;

    SELECT coalesce(pg_catalog.sum(source.gross_expense),0)
    INTO requested_total FROM public.driver_earnings source
    WHERE source.id=ANY(coalesce(p_driver_earning_ids,ARRAY[]::uuid[]));
    IF requested_count>0 AND (requested_total<=0
       OR requested_total::text IN('NaN','Infinity','-Infinity')) THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_DRIVER_SALARY_TOTAL_INVALID';
    END IF;

    SELECT pg_catalog.count(*)::integer,coalesce(pg_catalog.sum(item.amount),0)
    INTO item_count,item_total FROM public.expense_items item
    WHERE item.expense_id=p_voucher_id AND item.expense_type='Driver Salary'
      AND item.expense_class='vehicle_periodic';
    IF EXISTS (SELECT 1 FROM public.expense_items item
      WHERE item.expense_id=p_voucher_id AND item.expense_type='Driver Salary'
        AND item.expense_class IS DISTINCT FROM 'vehicle_periodic') THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_DRIVER_SALARY_EXPENSE_CLASS_INVALID';
    END IF;
    IF requested_count>0 AND item_count>1 THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_DRIVER_SALARY_EXPENSE_ITEM_DUPLICATE_OR_ORPHANED';
    END IF;

    PERFORM pg_catalog.set_config('ut.manual_voucher_expense_sync','on',true);
    IF requested_count=0 THEN
      DELETE FROM public.voucher_driver_earnings link
      WHERE link.voucher_id=p_voucher_id;
      DELETE FROM public.expense_items item
      WHERE item.expense_id=p_voucher_id AND item.expense_type='Driver Salary'
        AND item.expense_class='vehicle_periodic';
    ELSE
      IF item_count=1 THEN
        UPDATE public.expense_items item SET amount=requested_total
        WHERE item.expense_id=p_voucher_id AND item.expense_type='Driver Salary'
          AND item.expense_class='vehicle_periodic';
      ELSE
        INSERT INTO public.expense_items(
          expense_id,expense_class,expense_type,amount,payment_method,remarks
        ) VALUES (p_voucher_id,'vehicle_periodic','Driver Salary',requested_total,'Not Paid',NULL);
      END IF;
      DELETE FROM public.voucher_driver_earnings link
      WHERE link.voucher_id=p_voucher_id
        AND NOT (link.driver_earning_id=ANY(coalesce(p_driver_earning_ids,ARRAY[]::uuid[])));
      INSERT INTO public.voucher_driver_earnings(adda_id,voucher_id,driver_earning_id)
      SELECT manual_detail.adda_id,p_voucher_id,requested.id
      FROM pg_catalog.unnest(coalesce(p_driver_earning_ids,ARRAY[]::uuid[])) AS requested(id)
      ON CONFLICT(voucher_id,driver_earning_id) DO NOTHING;
    END IF;
    PERFORM public.ut_manual_voucher_source_items_assert(
      p_voucher_id,manual_detail.adda_id,manual_detail.vehicle_id);
    RETURN;
  END IF;

  -- Existing Bilty / Movement Group behavior: keep the established item-first
  -- contract and source validation unchanged.
  SELECT pg_catalog.count(*) INTO valid_count FROM public.driver_earnings source
  WHERE source.id=ANY(coalesce(p_driver_earning_ids,ARRAY[]::uuid[]))
    AND source.adda_id=voucher_context.context_adda_id
    AND source.vehicle_id=voucher_context.context_vehicle_id
    AND source.gross_expense>0
    AND NOT EXISTS(SELECT 1 FROM public.voucher_driver_earnings link
      WHERE link.driver_earning_id=source.id AND link.voucher_id<>p_voucher_id);
  IF valid_count<>requested_count THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='Driver earning is unavailable, invalid, or outside the Voucher Vehicle/Adda';
  END IF;
  SELECT coalesce(pg_catalog.sum(source.gross_expense),0) INTO requested_total
  FROM public.driver_earnings source
  WHERE source.id=ANY(coalesce(p_driver_earning_ids,ARRAY[]::uuid[]));
  SELECT pg_catalog.count(*),coalesce(pg_catalog.sum(item.amount),0)
  INTO item_count,item_total FROM public.expense_items item
  WHERE item.expense_id=p_voucher_id AND item.expense_type='Driver Salary'
    AND item.expense_class='vehicle_periodic';
  IF (requested_count=0 AND item_count<>0)
     OR (requested_count>0 AND (item_count<>1 OR item_total<>requested_total)) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='Driver Salary Voucher item must exactly match selected persisted gross expense totals';
  END IF;
  DELETE FROM public.voucher_driver_earnings link
  WHERE link.voucher_id=p_voucher_id
    AND NOT (link.driver_earning_id=ANY(coalesce(p_driver_earning_ids,ARRAY[]::uuid[])));
  INSERT INTO public.voucher_driver_earnings(adda_id,voucher_id,driver_earning_id)
  SELECT voucher_context.context_adda_id,p_voucher_id,requested.id
  FROM pg_catalog.unnest(coalesce(p_driver_earning_ids,ARRAY[]::uuid[])) AS requested(id)
  ON CONFLICT(voucher_id,driver_earning_id) DO NOTHING;
END;
$function$;
$ddl$;


  SELECT procedure_row.prosrc INTO sync_source
  FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid=target_oid;

  manual_start:=pg_catalog.strpos(pg_catalog.lower(sync_source),'if voucher_source=''manual'' then');
  bilty_start:=pg_catalog.strpos(sync_source,'-- Existing Bilty / Movement Group behavior');
  IF manual_start<=0 OR bilty_start<=manual_start THEN
    RAISE EXCEPTION 'DRIVER_SALARY_SYNC_REPAIR_BRANCH_BOUNDARY_INVALID';
  END IF;
  manual_source:=pg_catalog.substr(sync_source,manual_start,bilty_start-manual_start);
  bilty_hash:=pg_catalog.md5(pg_catalog.replace(
    pg_catalog.replace(pg_catalog.substr(sync_source,bilty_start),E'\r\n',E'\n'),
    E'\r',''
  ));

  IF manual_source NOT ILIKE '%MANUAL_VOUCHER_NOT_DRAFT_OR_CONTEXT_INVALID%'
     OR manual_source NOT ILIKE '%MANUAL_DRIVER_SALARY_EXPENSE_ITEM_DUPLICATE_OR_ORPHANED%'
     OR manual_source NOT ILIKE '%IF requested_count>0 AND item_count>1 THEN%'
     OR manual_source ILIKE '%requested_count=0 AND item_count<>0%'
     OR manual_source NOT ILIKE '%source.adda_id=manual_detail.adda_id%'
     OR manual_source NOT ILIKE '%source.vehicle_id=manual_detail.vehicle_id%'
     OR manual_source NOT ILIKE '%source.gross_expense%'
     OR manual_source NOT ILIKE '%current_user_adda_id()%'
     OR manual_source NOT ILIKE '%ut.manual_voucher_expense_sync%'
     OR pg_catalog.strpos(pg_catalog.lower(sync_source),
       'driver salary voucher item must exactly match selected persisted gross expense totals')<=bilty_start
     OR bilty_hash<>'bbcee571ff49afda58dfd67e4068a4a7' THEN
    RAISE EXCEPTION 'DRIVER_SALARY_SYNC_REPAIR_BODY_POSTCONDITION_FAILED';
  END IF;

  SELECT procedure_row.proowner,procedure_row.proacl,procedure_row.prosecdef,procedure_row.proconfig
  INTO current_row
  FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid=target_oid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'DRIVER_SALARY_SYNC_REPAIR_SECURITY_METADATA_CHANGED';
  END IF;
  IF current_row.proowner IS DISTINCT FROM before_row.proowner
     OR current_row.proacl IS DISTINCT FROM before_row.proacl
     OR current_row.prosecdef IS DISTINCT FROM before_row.prosecdef
     OR current_row.proconfig IS DISTINCT FROM before_row.proconfig
     OR current_row.proowner<>'postgres'::pg_catalog.regrole
     OR NOT current_row.prosecdef
     OR current_row.proconfig @> ARRAY['search_path=""']::text[] IS NOT TRUE THEN
    RAISE EXCEPTION 'DRIVER_SALARY_SYNC_REPAIR_SECURITY_METADATA_CHANGED';
  END IF;

  IF NOT pg_catalog.has_function_privilege('authenticated',target_oid,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',target_oid,'EXECUTE')
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(
         coalesce(
           (SELECT procedure_row.proacl FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=target_oid),
           pg_catalog.acldefault('f',(SELECT procedure_row.proowner FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=target_oid))
         )
       ) privilege
       WHERE privilege.grantee=0 AND privilege.privilege_type='EXECUTE'
     ) THEN
    RAISE EXCEPTION 'DRIVER_SALARY_SYNC_REPAIR_ACL_POSTCONDITION_FAILED';
  END IF;
END;
$repair_and_verify$;



COMMIT;
