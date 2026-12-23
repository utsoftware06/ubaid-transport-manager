BEGIN;

DO $preflight$
DECLARE
  sync_oid oid := pg_catalog.to_regprocedure('public.sync_voucher_driver_earnings(bigint,uuid[])');
  wrapper_oid oid := pg_catalog.to_regprocedure('public.sync_overall_voucher_driver_earnings(bigint,uuid[])');
  missing_columns text;
BEGIN
  IF sync_oid IS NULL OR wrapper_oid IS NOT NULL THEN
    RAISE EXCEPTION 'OVERALL_VOUCHER_DRIVER_SALARY_FUNCTION_CONFLICT_OR_MISSING';
  END IF;

  WITH required_columns(relation_name,column_name) AS (
    VALUES
      ('expenses','id'),('expenses','voucher_source'),('expenses','loading_id'),
      ('expenses','movement_group_id'),('expenses','archived_at'),
      ('expense_items','id'),('expense_items','expense_id'),('expense_items','expense_class'),
      ('expense_items','expense_type'),('expense_items','amount'),
      ('expense_items','payment_method'),('expense_items','remarks'),
      ('driver_earnings','id'),('driver_earnings','adda_id'),('driver_earnings','driver_id'),
      ('driver_earnings','vehicle_id'),('driver_earnings','gross_expense'),
      ('drivers','id'),('drivers','adda_id'),('vehicles','id'),('vehicles','adda_id'),
      ('voucher_driver_earnings','voucher_id'),('voucher_driver_earnings','driver_earning_id'),
      ('vehicle_chakkar_settlements','voucher_id')
  )
  SELECT pg_catalog.string_agg(required_columns.relation_name||'.'||required_columns.column_name,', ')
  INTO missing_columns
  FROM required_columns
  LEFT JOIN pg_catalog.pg_attribute attribute_row
    ON attribute_row.attrelid=pg_catalog.to_regclass('public.'||required_columns.relation_name)
   AND attribute_row.attname=required_columns.column_name
   AND attribute_row.attnum>0 AND NOT attribute_row.attisdropped
  WHERE attribute_row.attnum IS NULL;
  IF missing_columns IS NOT NULL THEN
    RAISE EXCEPTION 'OVERALL_VOUCHER_DRIVER_SALARY_REQUIRED_COLUMNS_MISSING: %',missing_columns;
  END IF;

  IF pg_catalog.to_regprocedure('public.ut_resolve_voucher_context(bigint)') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_role()') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_adda_id()') IS NULL
     OR pg_catalog.to_regprocedure('public.is_super_admin()') IS NULL
     OR pg_catalog.to_regprocedure('auth.uid()') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_sync_voucher_cashbook(text)') IS NULL THEN
    RAISE EXCEPTION 'OVERALL_VOUCHER_DRIVER_SALARY_REQUIRED_FUNCTION_MISSING';
  END IF;

  IF NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.oid=sync_oid
         AND procedure_row.proowner='postgres'::pg_catalog.regrole
         AND procedure_row.prosecdef
         AND procedure_row.proconfig @> ARRAY['search_path=""']::text[]
         AND procedure_row.prosrc ILIKE '%selected persisted gross expense totals%'
         AND procedure_row.prosrc ILIKE '%Existing Bilty / Movement Group behavior%'
     ) OR NOT pg_catalog.has_function_privilege('authenticated',sync_oid,'EXECUTE')
       OR pg_catalog.has_function_privilege('anon',sync_oid,'EXECUTE')
       OR EXISTS (
         SELECT 1 FROM pg_catalog.aclexplode(
           COALESCE((SELECT procedure_row.proacl FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=sync_oid),
                    pg_catalog.acldefault('f',(SELECT procedure_row.proowner FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=sync_oid)))
         ) acl_row WHERE acl_row.grantee=0 AND acl_row.privilege_type='EXECUTE'
       ) THEN
    RAISE EXCEPTION 'OVERALL_VOUCHER_DRIVER_SALARY_EXISTING_SYNC_CONTRACT_MISMATCH';
  END IF;

  IF NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_trigger trigger_row
       WHERE trigger_row.tgrelid='public.expense_items'::pg_catalog.regclass
         AND trigger_row.tgname='expense_items_sync_voucher_cashbook'
         AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled='O'
         AND trigger_row.tgtype=29
         AND trigger_row.tgfoid='public.ut_sync_voucher_item_cashbook_trigger()'::pg_catalog.regprocedure
     ) OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_trigger trigger_row
       WHERE trigger_row.tgrelid='public.voucher_driver_earnings'::pg_catalog.regclass
         AND trigger_row.tgname='voucher_driver_earnings_sync_cashbook'
         AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled='O'
         AND trigger_row.tgtype=13
         AND trigger_row.tgfoid='public.ut_sync_voucher_driver_link_cashbook()'::pg_catalog.regprocedure
     ) THEN
    RAISE EXCEPTION 'OVERALL_VOUCHER_DRIVER_SALARY_CASHBOOK_TRIGGER_CONTRACT_MISMATCH';
  END IF;

  IF pg_catalog.to_regclass('public.overall_voucher_driver_salary_item_one_uidx') IS NOT NULL THEN
    RAISE EXCEPTION 'OVERALL_VOUCHER_DRIVER_SALARY_INDEX_NAME_CONFLICT';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.expense_items item
    WHERE item.expense_type='Driver Salary' AND item.expense_class='vehicle_periodic'
    GROUP BY item.expense_id HAVING pg_catalog.count(*)>1
  ) THEN
    RAISE EXCEPTION 'OVERALL_VOUCHER_DRIVER_SALARY_EXISTING_DUPLICATE_ITEMS';
  END IF;
END
$preflight$;

CREATE TEMP TABLE pg_temp.overall_voucher_driver_salary_sync_snapshot
ON COMMIT DROP AS
SELECT procedure_row.oid,procedure_row.proowner,procedure_row.proacl,
  procedure_row.proconfig,procedure_row.prosecdef,
  pg_catalog.md5(procedure_row.prosrc) AS source_hash
FROM pg_catalog.pg_proc procedure_row
WHERE procedure_row.oid='public.sync_voucher_driver_earnings(bigint,uuid[])'::pg_catalog.regprocedure;

CREATE UNIQUE INDEX overall_voucher_driver_salary_item_one_uidx
ON public.expense_items(expense_id)
WHERE expense_type='Driver Salary' AND expense_class='vehicle_periodic';

CREATE FUNCTION public.sync_overall_voucher_driver_earnings(
  p_voucher_id bigint,
  p_driver_earning_ids uuid[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  actor_id uuid:=auth.uid();
  voucher_row public.expenses%ROWTYPE;
  voucher_context record;
  requested_count integer;
  valid_count integer;
  requested_total numeric;
  salary_item_count integer;
  invalid_existing_link_count integer;
  source_lock record;
BEGIN
  IF actor_id IS NULL OR NOT EXISTS (
       SELECT 1 FROM public.profiles profile WHERE profile.id=actor_id AND profile.is_active=true
     ) OR public.current_user_role() IS NULL
       OR public.current_user_role() NOT IN('super_admin','adda_admin','operator') THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='OVERALL_VOUCHER_DRIVER_SALARY_NOT_AUTHORIZED';
  END IF;
  IF p_voucher_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='OVERALL_VOUCHER_ID_REQUIRED';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('overall-voucher-driver-salary:'||p_voucher_id::text,0));
  SELECT voucher.* INTO voucher_row
  FROM public.expenses voucher WHERE voucher.id=p_voucher_id FOR UPDATE;
  IF NOT FOUND OR voucher_row.voucher_source IS NOT NULL
     OR voucher_row.archived_at IS NOT NULL
     OR voucher_row.movement_group_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='OVERALL_VOUCHER_DRIVER_SALARY_CONTEXT_INVALID';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.vehicle_chakkar_settlements settlement
    WHERE settlement.voucher_id=p_voucher_id
  ) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='FINALIZED_VOUCHER_DRIVER_SALARY_IS_IMMUTABLE';
  END IF;

  SELECT * INTO voucher_context FROM public.ut_resolve_voucher_context(p_voucher_id);
  IF NOT FOUND OR voucher_context.context_archived_at IS NOT NULL
     OR voucher_context.context_adda_id IS NULL OR voucher_context.context_vehicle_id IS NULL
     OR voucher_context.context_movement_group_id IS DISTINCT FROM voucher_row.movement_group_id THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='OVERALL_VOUCHER_DRIVER_SALARY_CONTEXT_INVALID';
  END IF;
  IF NOT public.is_super_admin()
     AND voucher_context.context_adda_id IS DISTINCT FROM public.current_user_adda_id() THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Voucher belongs to another Adda';
  END IF;

  SELECT pg_catalog.count(DISTINCT requested.id)::integer INTO requested_count
  FROM pg_catalog.unnest(coalesce(p_driver_earning_ids,ARRAY[]::uuid[])) AS requested(id);
  IF requested_count<>coalesce(pg_catalog.array_length(p_driver_earning_ids,1),0) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='Duplicate or NULL Driver earning selection';
  END IF;

  IF requested_count=0 THEN
    -- Editing a Voucher removes and reinserts its editable expense rows before
    -- this call. Validate the existing reference set, then remove only this
    -- draft Voucher's salary expense item and let the established protected
    -- sync remove its links. The earnings and payment history remain untouched.
    FOR source_lock IN
      SELECT source.id
      FROM public.voucher_driver_earnings existing_link
      JOIN public.driver_earnings source ON source.id=existing_link.driver_earning_id
      WHERE existing_link.voucher_id=p_voucher_id
      ORDER BY source.id FOR UPDATE OF source
    LOOP
      NULL;
    END LOOP;

    SELECT pg_catalog.count(*) FILTER (WHERE source.id IS NULL
        OR existing_link.adda_id IS DISTINCT FROM voucher_context.context_adda_id
        OR source.adda_id IS DISTINCT FROM voucher_context.context_adda_id
        OR source.vehicle_id IS DISTINCT FROM voucher_context.context_vehicle_id
        OR source.gross_expense IS NULL OR source.gross_expense<=0
        OR source.gross_expense::text IN('NaN','Infinity','-Infinity')
        OR NOT EXISTS (SELECT 1 FROM public.drivers driver
          WHERE driver.id=source.driver_id AND driver.adda_id=voucher_context.context_adda_id)
        OR NOT EXISTS (SELECT 1 FROM public.vehicles vehicle
          WHERE vehicle.id=source.vehicle_id AND vehicle.adda_id=voucher_context.context_adda_id)
        OR EXISTS (SELECT 1 FROM public.voucher_driver_earnings other_link
          WHERE other_link.driver_earning_id=existing_link.driver_earning_id
            AND other_link.voucher_id<>p_voucher_id))::integer
    INTO invalid_existing_link_count
    FROM public.voucher_driver_earnings existing_link
    LEFT JOIN public.driver_earnings source ON source.id=existing_link.driver_earning_id
    WHERE existing_link.voucher_id=p_voucher_id;
    IF invalid_existing_link_count<>0 THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='OVERALL_VOUCHER_DRIVER_SALARY_EXISTING_LINK_INVALID';
    END IF;

    IF EXISTS (
      SELECT 1 FROM public.expense_items item
      WHERE item.expense_id=p_voucher_id AND item.expense_type='Driver Salary'
        AND item.expense_class IS DISTINCT FROM 'vehicle_periodic'
    ) THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='OVERALL_VOUCHER_DRIVER_SALARY_CLASS_INVALID';
    END IF;
    SELECT pg_catalog.count(*)::integer INTO salary_item_count
    FROM public.expense_items item
    WHERE item.expense_id=p_voucher_id AND item.expense_type='Driver Salary'
      AND item.expense_class='vehicle_periodic';
    IF salary_item_count>1 THEN
      RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='OVERALL_VOUCHER_DRIVER_SALARY_DUPLICATE_ITEMS';
    END IF;

    DELETE FROM public.expense_items item
    WHERE item.expense_id=p_voucher_id AND item.expense_type='Driver Salary'
      AND item.expense_class='vehicle_periodic';
    PERFORM public.sync_voucher_driver_earnings(p_voucher_id,ARRAY[]::uuid[]);
    RETURN;
  END IF;

  FOR source_lock IN
    SELECT source.id FROM public.driver_earnings source
    WHERE source.id=ANY(p_driver_earning_ids)
    ORDER BY source.id FOR UPDATE
  LOOP
    NULL;
  END LOOP;

  SELECT pg_catalog.count(*)::integer INTO valid_count
  FROM public.driver_earnings source
  JOIN public.drivers driver ON driver.id=source.driver_id AND driver.adda_id=source.adda_id
  JOIN public.vehicles vehicle ON vehicle.id=source.vehicle_id AND vehicle.adda_id=source.adda_id
  WHERE source.id=ANY(p_driver_earning_ids)
    AND source.adda_id=voucher_context.context_adda_id
    AND source.vehicle_id=voucher_context.context_vehicle_id
    AND source.gross_expense>0
    AND source.gross_expense::text NOT IN('NaN','Infinity','-Infinity')
    AND NOT EXISTS (
      SELECT 1 FROM public.voucher_driver_earnings existing_link
      WHERE existing_link.driver_earning_id=source.id
        AND existing_link.voucher_id<>p_voucher_id
    );
  IF valid_count<>requested_count THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='Driver earning is unavailable, invalid, attached elsewhere, or outside the Voucher Vehicle/Adda';
  END IF;

  SELECT coalesce(pg_catalog.sum(source.gross_expense),0)
  INTO requested_total
  FROM public.driver_earnings source WHERE source.id=ANY(p_driver_earning_ids);
  IF requested_total<=0 OR requested_total::text IN('NaN','Infinity','-Infinity')
     OR requested_total<>pg_catalog.round(requested_total,2) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='OVERALL_VOUCHER_DRIVER_SALARY_TOTAL_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.expense_items item
    WHERE item.expense_id=p_voucher_id AND item.expense_type='Driver Salary'
      AND item.expense_class IS DISTINCT FROM 'vehicle_periodic'
  ) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='OVERALL_VOUCHER_DRIVER_SALARY_CLASS_INVALID';
  END IF;
  SELECT pg_catalog.count(*)::integer INTO salary_item_count
  FROM public.expense_items item
  WHERE item.expense_id=p_voucher_id AND item.expense_type='Driver Salary'
    AND item.expense_class='vehicle_periodic';
  IF salary_item_count>1 THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='OVERALL_VOUCHER_DRIVER_SALARY_DUPLICATE_ITEMS';
  ELSIF salary_item_count=0 THEN
    INSERT INTO public.expense_items(
      expense_id,expense_class,expense_type,amount,payment_method,remarks
    ) VALUES (
      p_voucher_id,'vehicle_periodic','Driver Salary',requested_total,'Not Paid',NULL
    );
  ELSE
    UPDATE public.expense_items item SET amount=requested_total
    WHERE item.expense_id=p_voucher_id AND item.expense_type='Driver Salary'
      AND item.expense_class='vehicle_periodic'
      AND item.amount IS DISTINCT FROM requested_total;
  END IF;

  -- The existing protected sync remains the authority for link validation and
  -- writes. Item reconciliation and link changes commit or roll back together.
  PERFORM public.sync_voucher_driver_earnings(p_voucher_id,p_driver_earning_ids);
END
$function$;

ALTER FUNCTION public.sync_overall_voucher_driver_earnings(bigint,uuid[]) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.sync_overall_voucher_driver_earnings(bigint,uuid[]) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.sync_overall_voucher_driver_earnings(bigint,uuid[]) TO authenticated;

DO $postconditions$
DECLARE
  wrapper_oid oid := 'public.sync_overall_voucher_driver_earnings(bigint,uuid[])'::pg_catalog.regprocedure;
  index_oid oid := 'public.overall_voucher_driver_salary_item_one_uidx'::pg_catalog.regclass;
  current_sync_hash text;
  previous_sync_hash text;
  current_sync_owner oid;
  previous_sync_owner oid;
  current_sync_acl pg_catalog.aclitem[];
  previous_sync_acl pg_catalog.aclitem[];
  current_sync_config text[];
  previous_sync_config text[];
  current_sync_security boolean;
  previous_sync_security boolean;
  predicate text;
  key_columns name[];
BEGIN
  SELECT pg_catalog.md5(procedure_row.prosrc),procedure_row.proowner,
    procedure_row.proacl,procedure_row.proconfig,procedure_row.prosecdef
  INTO current_sync_hash,current_sync_owner,current_sync_acl,current_sync_config,current_sync_security
  FROM pg_catalog.pg_proc procedure_row
  WHERE procedure_row.oid='public.sync_voucher_driver_earnings(bigint,uuid[])'::pg_catalog.regprocedure;
  SELECT source_hash,proowner,proacl,proconfig,prosecdef
  INTO previous_sync_hash,previous_sync_owner,previous_sync_acl,previous_sync_config,previous_sync_security
  FROM pg_temp.overall_voucher_driver_salary_sync_snapshot;
  SELECT pg_catalog.lower(pg_catalog.pg_get_expr(index_row.indpred,index_row.indrelid))
  INTO predicate
  FROM pg_catalog.pg_index index_row WHERE index_row.indexrelid=index_oid;
  SELECT pg_catalog.array_agg(attribute_row.attname::name ORDER BY index_key.ordinality)
  INTO key_columns
  FROM pg_catalog.pg_index index_row
  CROSS JOIN LATERAL pg_catalog.unnest(index_row.indkey::smallint[]) WITH ORDINALITY index_key(attnum,ordinality)
  JOIN pg_catalog.pg_attribute attribute_row
    ON attribute_row.attrelid=index_row.indrelid AND attribute_row.attnum=index_key.attnum
  WHERE index_row.indexrelid=index_oid AND index_key.ordinality<=index_row.indnkeyatts;

  IF NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc procedure_row
       WHERE procedure_row.oid=wrapper_oid
         AND procedure_row.proowner='postgres'::pg_catalog.regrole
         AND procedure_row.prosecdef
         AND procedure_row.proconfig @> ARRAY['search_path=""']::text[]
         AND procedure_row.prosrc ILIKE '%voucher_source IS NOT NULL%'
         AND procedure_row.prosrc ILIKE '%movement_group_id IS NULL%'
         AND procedure_row.prosrc ILIKE '%DELETE FROM public.expense_items%'
         AND procedure_row.prosrc ILIKE '%ut_resolve_voucher_context%'
         AND procedure_row.prosrc ILIKE '%gross_expense%'
         AND procedure_row.prosrc ILIKE '%sync_voucher_driver_earnings%'
     ) OR NOT pg_catalog.has_function_privilege('authenticated',wrapper_oid,'EXECUTE')
       OR pg_catalog.has_function_privilege('anon',wrapper_oid,'EXECUTE')
       OR EXISTS (
         SELECT 1 FROM pg_catalog.aclexplode(
           COALESCE((SELECT procedure_row.proacl FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=wrapper_oid),
                    pg_catalog.acldefault('f',(SELECT procedure_row.proowner FROM pg_catalog.pg_proc procedure_row WHERE procedure_row.oid=wrapper_oid)))
         ) acl_row WHERE acl_row.grantee=0 AND acl_row.privilege_type='EXECUTE'
       ) THEN
    RAISE EXCEPTION 'OVERALL_VOUCHER_DRIVER_SALARY_RPC_SECURITY_POSTCONDITION_FAILED';
  END IF;

  IF current_sync_hash IS DISTINCT FROM previous_sync_hash
     OR current_sync_owner IS DISTINCT FROM previous_sync_owner
     OR current_sync_acl IS DISTINCT FROM previous_sync_acl
     OR current_sync_config IS DISTINCT FROM previous_sync_config
     OR current_sync_security IS DISTINCT FROM previous_sync_security
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_index index_row
       WHERE index_row.indexrelid=index_oid AND index_row.indrelid='public.expense_items'::pg_catalog.regclass
         AND index_row.indisunique AND index_row.indisvalid AND index_row.indisready
         AND pg_catalog.pg_get_indexdef(index_row.indexrelid) ILIKE '%USING btree (expense_id)%'
         AND key_columns=ARRAY['expense_id']::name[]
         AND predicate='((expense_type = ''driver salary''::text) and (expense_class = ''vehicle_periodic''::text))'
     ) THEN
    RAISE EXCEPTION 'OVERALL_VOUCHER_DRIVER_SALARY_INDEX_OR_BILTY_REGRESSION_POSTCONDITION_FAILED';
  END IF;
END
$postconditions$;

COMMENT ON FUNCTION public.sync_overall_voucher_driver_earnings(bigint,uuid[]) IS
  'Protected Overall Voucher salary sync. Derives exactly one Driver Salary expense item from selected persisted gross earnings, then invokes the existing protected link sync in the same transaction. It creates no salary earning, payment, allocation, or independent Cashbook event.';

COMMIT;
