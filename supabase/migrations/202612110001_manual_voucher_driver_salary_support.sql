-- Add protected Driver Salary link support to Manual / Without Bilty Vouchers.
-- This migration changes no financial source records or payment history.
-- CREATE OR REPLACE retains each function's owner and ACL; the transaction
-- snapshot below verifies that guarantee before commit.
BEGIN;

DO $preflight$
DECLARE
  salary_link_policy record;
BEGIN
  IF pg_catalog.to_regrole('authenticated') IS NULL
     OR pg_catalog.to_regrole('anon') IS NULL
     OR pg_catalog.to_regrole('service_role') IS NULL THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_SUPABASE_ROLES_MISSING';
  END IF;

  IF pg_catalog.to_regclass('public.expenses') IS NULL
     OR pg_catalog.to_regclass('public.expense_items') IS NULL
     OR pg_catalog.to_regclass('public.manual_voucher_details') IS NULL
     OR pg_catalog.to_regclass('public.driver_earnings') IS NULL
     OR pg_catalog.to_regclass('public.voucher_driver_earnings') IS NULL
     OR pg_catalog.to_regclass('public.drivers') IS NULL
     OR pg_catalog.to_regclass('public.vehicles') IS NULL
     OR pg_catalog.to_regclass('public.profiles') IS NULL
     OR pg_catalog.to_regclass('public.addas') IS NULL
     OR pg_catalog.to_regclass('public.manual_voucher_freight_items') IS NULL
     OR pg_catalog.to_regclass('public.voucher_loadings') IS NULL
     OR pg_catalog.to_regclass('public.cashbook_entries') IS NULL
     OR pg_catalog.to_regclass('public.diesel_entries') IS NULL
     OR pg_catalog.to_regclass('public.voucher_workshop_entries') IS NULL
     OR pg_catalog.to_regclass('public.voucher_oil_entries') IS NULL
     OR pg_catalog.to_regclass('public.voucher_tyre_entries') IS NULL
     OR pg_catalog.to_regclass('public.workshop_entries') IS NULL
     OR pg_catalog.to_regclass('public.oil_vehicle_entries') IS NULL
     OR pg_catalog.to_regclass('public.tyre_vehicle_entries') IS NULL
     OR pg_catalog.to_regclass('public.manual_vehicle_chakkar_settlements') IS NULL
     OR pg_catalog.to_regclass('public.vehicle_chakkar_settlements') IS NULL
     OR pg_catalog.to_regclass('public.owner_gari_account_transactions') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_resolve_voucher_context(bigint)') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)') IS NULL
     OR pg_catalog.to_regprocedure('public.sync_voucher_driver_earnings(bigint,uuid[])') IS NULL
     OR pg_catalog.to_regprocedure('public.save_manual_voucher(bigint,text,date,uuid,uuid,integer,text,jsonb)') IS NULL
     OR pg_catalog.to_regprocedure('public.save_manual_voucher_phase2(bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb)') IS NULL
     OR pg_catalog.to_regprocedure('public.save_manual_voucher_phase2_with_dates(bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date)') IS NULL
     OR pg_catalog.to_regprocedure('public.save_manual_voucher_expense_items(bigint,jsonb)') IS NULL
     OR pg_catalog.to_regprocedure('public.sync_manual_voucher_source_entries(bigint,bigint[],uuid[],uuid[])') IS NULL
     OR pg_catalog.to_regprocedure('public.finalize_manual_voucher(bigint)') IS NULL
     OR pg_catalog.to_regprocedure('public.delete_manual_voucher_draft(bigint)') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_role()') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_adda_id()') IS NULL
     OR pg_catalog.to_regprocedure('public.is_super_admin()') IS NULL THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_REQUIRED_OBJECT_MISSING';
  END IF;

  IF EXISTS (
    SELECT required.relation_name,required.column_name
    FROM (VALUES
      ('expenses','id'),('expenses','voucher_source'),('expenses','loading_id'),
      ('expenses','movement_group_id'),('expenses','archived_at'),
      ('profiles','id'),('profiles','is_active'),('addas','id'),
      ('expense_items','id'),('expense_items','expense_id'),('expense_items','expense_class'),
      ('expense_items','expense_type'),('expense_items','amount'),('expense_items','payment_method'),
      ('expense_items','remarks'),('manual_voucher_details','id'),('manual_voucher_details','voucher_id'),
      ('manual_voucher_details','adda_id'),('manual_voucher_details','vehicle_id'),
      ('manual_voucher_details','status'),('driver_earnings','id'),('driver_earnings','adda_id'),
      ('driver_earnings','driver_id'),('driver_earnings','vehicle_id'),('driver_earnings','gross_expense'),
      ('manual_voucher_freight_items','id'),('manual_voucher_freight_items','manual_voucher_id'),
      ('voucher_driver_earnings','adda_id'),('voucher_driver_earnings','voucher_id'),
      ('voucher_driver_earnings','driver_earning_id'),('drivers','id'),('drivers','adda_id'),
      ('vehicles','id'),('vehicles','adda_id'),
      ('voucher_loadings','voucher_id'),('cashbook_entries','reference_type'),('cashbook_entries','reference_id'),
      ('diesel_entries','expense_id'),('diesel_entries','manual_voucher_id'),('diesel_entries','loading_id'),
      ('diesel_entries','vehicle_id'),('diesel_entries','total_amount'),('diesel_entries','expense_item_id'),
      ('diesel_entries','petrol_pump_id'),
      ('voucher_workshop_entries','voucher_id'),('voucher_workshop_entries','workshop_entry_id'),
      ('voucher_workshop_entries','link_origin'),('workshop_entries','id'),('workshop_entries','adda_id'),
      ('workshop_entries','vehicle_id'),('workshop_entries','total_cost'),('workshop_entries','created_from_voucher_id'),
      ('voucher_oil_entries','voucher_id'),('voucher_oil_entries','oil_vehicle_entry_id'),
      ('voucher_oil_entries','link_origin'),
      ('oil_vehicle_entries','id'),('oil_vehicle_entries','adda_id'),('oil_vehicle_entries','vehicle_id'),
      ('oil_vehicle_entries','total_amount'),('oil_vehicle_entries','created_from_voucher_id'),
      ('voucher_tyre_entries','voucher_id'),('voucher_tyre_entries','tyre_vehicle_entry_id'),
      ('voucher_tyre_entries','link_origin'),
      ('tyre_vehicle_entries','id'),('tyre_vehicle_entries','adda_id'),('tyre_vehicle_entries','vehicle_id'),
      ('tyre_vehicle_entries','total_amount'),('tyre_vehicle_entries','created_from_voucher_id'),
      ('manual_vehicle_chakkar_settlements','voucher_id'),('vehicle_chakkar_settlements','voucher_id'),
      ('owner_gari_account_transactions','source_manual_settlement_id')
    ) AS required(relation_name,column_name)
    WHERE NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_attribute attribute
      WHERE attribute.attrelid=pg_catalog.to_regclass('public.'||required.relation_name)
        AND attribute.attname=required.column_name
        AND attribute.attnum>0 AND NOT attribute.attisdropped
    )
  ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_REQUIRED_COLUMN_MISSING';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_class relation_row
    WHERE relation_row.oid='public.voucher_driver_earnings'::regclass
      AND relation_row.relrowsecurity
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_policy policy_row
    WHERE policy_row.polrelid='public.voucher_driver_earnings'::regclass
      AND policy_row.polname='voucher_driver_earnings_select'
      AND policy_row.polcmd='r'
      AND policy_row.polroles @> ARRAY['authenticated'::regrole::oid]
      AND pg_catalog.pg_get_expr(policy_row.polqual,policy_row.polrelid)
        ILIKE '%ut_can_access_voucher_source%'
  ) OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_policy policy_row
    WHERE policy_row.polrelid='public.voucher_driver_earnings'::regclass
      AND policy_row.polcmd IN('a','w','d','*')
      AND (policy_row.polroles @> ARRAY[0::oid]
        OR policy_row.polroles @> ARRAY['anon'::regrole::oid]
        OR policy_row.polroles @> ARRAY['authenticated'::regrole::oid])
  ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_LINK_RLS_CONTRACT_INVALID';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint constraint_row
    WHERE constraint_row.conrelid='public.voucher_driver_earnings'::regclass
      AND constraint_row.conname='voucher_driver_earnings_earning_fkey'
      AND constraint_row.contype='f' AND constraint_row.convalidated
      AND constraint_row.confrelid='public.driver_earnings'::regclass
      AND (
        SELECT pg_catalog.array_agg(attribute_row.attname ORDER BY key_column.ordinality)
        FROM pg_catalog.unnest(constraint_row.conkey) WITH ORDINALITY AS key_column(attnum,ordinality)
        JOIN pg_catalog.pg_attribute attribute_row
          ON attribute_row.attrelid=constraint_row.conrelid
         AND attribute_row.attnum=key_column.attnum
      )=ARRAY['driver_earning_id','adda_id']::name[]
      AND (
        SELECT pg_catalog.array_agg(attribute_row.attname ORDER BY key_column.ordinality)
        FROM pg_catalog.unnest(constraint_row.confkey) WITH ORDINALITY AS key_column(attnum,ordinality)
        JOIN pg_catalog.pg_attribute attribute_row
          ON attribute_row.attrelid=constraint_row.confrelid
         AND attribute_row.attnum=key_column.attnum
      )=ARRAY['id','adda_id']::name[]
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint constraint_row
    WHERE constraint_row.conrelid='public.voucher_driver_earnings'::regclass
      AND constraint_row.conname='voucher_driver_earnings_earning_key'
      AND constraint_row.contype='u' AND constraint_row.convalidated
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)='UNIQUE (driver_earning_id)'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint constraint_row
    WHERE constraint_row.conrelid='public.voucher_driver_earnings'::regclass
      AND constraint_row.conname='voucher_driver_earnings_pair_key'
      AND constraint_row.contype='u' AND constraint_row.convalidated
      AND pg_catalog.pg_get_constraintdef(constraint_row.oid)='UNIQUE (voucher_id, driver_earning_id)'
  ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_LINK_CONSTRAINT_CONTRACT_INVALID';
  END IF;

  SELECT trigger_row.tgname,trigger_row.tgenabled,trigger_row.tgtype::integer,function_row.proname
  INTO salary_link_policy
  FROM pg_catalog.pg_trigger trigger_row
  JOIN pg_catalog.pg_proc function_row ON function_row.oid=trigger_row.tgfoid
  WHERE trigger_row.tgrelid='public.voucher_driver_earnings'::regclass
    AND trigger_row.tgname='voucher_driver_earnings_sync_cashbook'
    AND NOT trigger_row.tgisinternal;
  IF NOT FOUND OR salary_link_policy.tgenabled<>'O'
     OR salary_link_policy.tgtype<>13
     OR salary_link_policy.proname<>'ut_sync_voucher_driver_link_cashbook' THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_LINK_TRIGGER_CONTRACT_INVALID';
  END IF;

  IF pg_catalog.has_table_privilege('authenticated','public.voucher_driver_earnings','INSERT')
     OR pg_catalog.has_table_privilege('authenticated','public.voucher_driver_earnings','UPDATE')
     OR pg_catalog.has_table_privilege('authenticated','public.voucher_driver_earnings','DELETE')
     OR pg_catalog.has_table_privilege('authenticated','public.voucher_driver_earnings','TRUNCATE')
     OR pg_catalog.has_table_privilege('anon','public.voucher_driver_earnings','INSERT')
     OR pg_catalog.has_table_privilege('anon','public.voucher_driver_earnings','UPDATE')
     OR pg_catalog.has_table_privilege('anon','public.voucher_driver_earnings','DELETE')
     OR pg_catalog.has_table_privilege('anon','public.voucher_driver_earnings','TRUNCATE')
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_attribute attribute
        CROSS JOIN LATERAL pg_catalog.aclexplode(attribute.attacl) privilege
       WHERE attribute.attrelid='public.voucher_driver_earnings'::regclass
         AND attribute.attnum>0 AND NOT attribute.attisdropped
         AND privilege.grantee IN(0,'anon'::regrole::oid,'authenticated'::regrole::oid)
         AND privilege.privilege_type IN('INSERT','UPDATE','REFERENCES')
     ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_DIRECT_LINK_DML_GRANT_PRESENT';
  END IF;

  IF NOT pg_catalog.has_function_privilege('authenticated',
       'public.sync_voucher_driver_earnings(bigint,uuid[])','EXECUTE')
     OR pg_catalog.has_function_privilege('anon',
       'public.sync_voucher_driver_earnings(bigint,uuid[])','EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated',
       'public.delete_manual_voucher_draft(bigint)','EXECUTE')
     OR pg_catalog.has_function_privilege('anon',
       'public.delete_manual_voucher_draft(bigint)','EXECUTE') THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_EXISTING_RPC_ACL_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_proc procedure_row
    CROSS JOIN LATERAL pg_catalog.aclexplode(
      coalesce(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))
    ) privilege
    WHERE procedure_row.oid IN (
      'public.sync_voucher_driver_earnings(bigint,uuid[])'::regprocedure,
      'public.delete_manual_voucher_draft(bigint)'::regprocedure
    )
      AND privilege.grantee=0 AND privilege.privilege_type='EXECUTE'
  ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_PUBLIC_EXECUTE_PRESENT';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid IN (
      'public.sync_voucher_driver_earnings(bigint,uuid[])'::regprocedure,
      'public.delete_manual_voucher_draft(bigint)'::regprocedure,
      'public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)'::regprocedure
    )
      AND (NOT procedure_row.prosecdef OR procedure_row.proconfig IS NULL
        OR NOT procedure_row.proconfig @> ARRAY['search_path=""']::text[])
  ) OR (
    SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid IN (
      'public.sync_voucher_driver_earnings(bigint,uuid[])'::regprocedure,
      'public.delete_manual_voucher_draft(bigint)'::regprocedure,
      'public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)'::regprocedure
    )
  )<>3 THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_SECURITY_DEFINER_CONTRACT_INVALID';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    CROSS JOIN LATERAL pg_catalog.aclexplode(
      coalesce(procedure_row.proacl,pg_catalog.acldefault('f',procedure_row.proowner))
    ) privilege
    WHERE procedure_row.oid='public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)'::regprocedure
      AND privilege.grantee IN (0,'anon'::regrole::oid,'authenticated'::regrole::oid)
      AND privilege.privilege_type='EXECUTE'
  ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_INTERNAL_ASSERTION_ACL_INVALID';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid='public.ut_resolve_voucher_context(bigint)'::regprocedure
      AND procedure_row.prosrc ILIKE '%voucher_source%manual%'
      AND procedure_row.prosrc ILIKE '%manual_voucher_details%'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid='public.save_manual_voucher_expense_items(bigint,jsonb)'::regprocedure
      AND procedure_row.prosrc ILIKE '%ut_manual_voucher_source_items_assert%'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid='public.sync_manual_voucher_source_entries(bigint,bigint[],uuid[],uuid[])'::regprocedure
      AND procedure_row.prosrc ILIKE '%ut_manual_voucher_source_items_assert%'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid='public.finalize_manual_voucher(bigint)'::regprocedure
      AND procedure_row.prosrc ILIKE '%ut_manual_voucher_source_items_assert%'
      AND procedure_row.prosrc ILIKE '%expense_items%'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid='public.save_manual_voucher(bigint,text,date,uuid,uuid,integer,text,jsonb)'::regprocedure
      AND procedure_row.prosrc ILIKE '%ut_manual_voucher_source_items_assert%'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid='public.save_manual_voucher_phase2(bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb)'::regprocedure
      AND procedure_row.prosrc ILIKE '%save_manual_voucher_expense_items%'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid='public.save_manual_voucher_phase2_with_dates(bigint,text,date,uuid,uuid,integer,text,jsonb,jsonb,date,date)'::regprocedure
      AND procedure_row.prosrc ILIKE '%save_manual_voucher_phase2%'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid='public.ut_sync_voucher_cashbook(text)'::regprocedure
      AND procedure_row.prosrc ILIKE '%voucher_source%manual%'
      AND procedure_row.prosrc ILIKE '%ut.voucher_delete_sync%'
      AND procedure_row.prosrc ILIKE '%Driver Salary%'
  ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_LIFECYCLE_DEPENDENCY_INVALID';
  END IF;

  -- Do not silently adopt or repair data created outside the protected APIs.
  -- Existing valid source/payment rows are left untouched by this migration.
  IF EXISTS (
    SELECT 1
    FROM public.expenses voucher
    LEFT JOIN public.manual_voucher_details detail ON detail.voucher_id=voucher.id
    LEFT JOIN LATERAL (
      SELECT pg_catalog.count(*)::integer link_count,
        coalesce(pg_catalog.sum(source.gross_expense),0) gross_total,
        pg_catalog.count(*) FILTER (WHERE source.id IS NULL
          OR link.adda_id IS DISTINCT FROM detail.adda_id
          OR source.adda_id IS DISTINCT FROM detail.adda_id
          OR source.vehicle_id IS DISTINCT FROM detail.vehicle_id
          OR source.gross_expense IS NULL OR source.gross_expense<=0
          OR source.gross_expense::text IN('NaN','Infinity','-Infinity')
          OR NOT EXISTS (SELECT 1 FROM public.drivers driver
            WHERE driver.id=source.driver_id AND driver.adda_id=detail.adda_id)
          OR NOT EXISTS (SELECT 1 FROM public.vehicles vehicle
            WHERE vehicle.id=source.vehicle_id AND vehicle.adda_id=detail.adda_id)
        )::integer invalid_count
      FROM public.voucher_driver_earnings link
      LEFT JOIN public.driver_earnings source ON source.id=link.driver_earning_id
      WHERE link.voucher_id=voucher.id
    ) salary_links ON true
    LEFT JOIN LATERAL (
      SELECT pg_catalog.count(*)::integer exact_item_count,
        coalesce(pg_catalog.sum(item.amount),0) item_total,
        pg_catalog.count(*) FILTER (WHERE item.expense_class IS DISTINCT FROM 'vehicle_periodic')::integer wrong_class_count
      FROM public.expense_items item
      WHERE item.expense_id=voucher.id AND item.expense_type='Driver Salary'
    ) salary_items ON true
    WHERE voucher.voucher_source='manual'
      AND ((detail.id IS NULL AND (coalesce(salary_links.link_count,0)>0
          OR coalesce(salary_items.exact_item_count,0)>0))
        OR coalesce(salary_links.invalid_count,0)>0
        OR (coalesce(salary_links.link_count,0)=0 AND coalesce(salary_items.exact_item_count,0)>0)
        OR (coalesce(salary_links.link_count,0)>0 AND
          (salary_items.exact_item_count<>1 OR salary_items.wrong_class_count<>0
            OR salary_items.item_total IS DISTINCT FROM salary_links.gross_total)))
  ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_EXISTING_LINK_STATE_INVALID';
  END IF;
END
$preflight$;

CREATE TEMP TABLE manual_voucher_driver_salary_function_snapshot
ON COMMIT DROP AS
SELECT procedure_row.oid,procedure_row.proowner,procedure_row.proacl,procedure_row.proconfig
FROM pg_catalog.pg_proc procedure_row
WHERE procedure_row.oid IN (
  'public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)'::regprocedure,
  'public.sync_voucher_driver_earnings(bigint,uuid[])'::regprocedure,
  'public.delete_manual_voucher_draft(bigint)'::regprocedure
);

CREATE OR REPLACE FUNCTION public.ut_manual_voucher_source_items_assert(
  p_voucher_id bigint,
  p_adda_id uuid,
  p_vehicle_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  detail_id uuid;
  source_count integer;
  item_count integer;
  source_total numeric;
  item_total numeric;
  salary_link_count integer;
  salary_invalid_count integer;
  salary_total numeric;
  salary_item_count integer;
  salary_item_total numeric;
BEGIN
  SELECT detail.id INTO detail_id
  FROM public.manual_voucher_details detail
  WHERE detail.voucher_id=p_voucher_id
    AND detail.adda_id=p_adda_id
    AND detail.vehicle_id=p_vehicle_id;
  IF detail_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_VOUCHER_DETAIL_CONTEXT_INVALID';
  END IF;

  IF EXISTS (
       SELECT 1 FROM public.voucher_loadings link
       WHERE link.voucher_id=p_voucher_id
     ) OR EXISTS (
       SELECT 1 FROM public.cashbook_entries cashbook
       WHERE cashbook.reference_type='voucher'
         AND cashbook.reference_id=p_voucher_id::text
     ) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_VOUCHER_UNSUPPORTED_SOURCE_OR_CASHBOOK_DEPENDENCY';
  END IF;

  SELECT pg_catalog.count(*)::integer,
    pg_catalog.count(*) FILTER (WHERE source.id IS NULL
      OR link.adda_id IS DISTINCT FROM p_adda_id
      OR source.adda_id IS DISTINCT FROM p_adda_id
      OR source.vehicle_id IS DISTINCT FROM p_vehicle_id
      OR source.gross_expense IS NULL OR source.gross_expense<=0
      OR source.gross_expense::text IN('NaN','Infinity','-Infinity')
      OR NOT EXISTS (SELECT 1 FROM public.drivers driver
        WHERE driver.id=source.driver_id AND driver.adda_id=p_adda_id)
      OR NOT EXISTS (SELECT 1 FROM public.vehicles vehicle
        WHERE vehicle.id=source.vehicle_id AND vehicle.adda_id=p_adda_id)
    )::integer,
    coalesce(pg_catalog.sum(source.gross_expense),0)
  INTO salary_link_count,salary_invalid_count,salary_total
  FROM public.voucher_driver_earnings link
  LEFT JOIN public.driver_earnings source ON source.id=link.driver_earning_id
  WHERE link.voucher_id=p_voucher_id;

  SELECT pg_catalog.count(*)::integer,coalesce(pg_catalog.sum(item.amount),0)
  INTO salary_item_count,salary_item_total
  FROM public.expense_items item
  WHERE item.expense_id=p_voucher_id AND item.expense_type='Driver Salary'
    AND item.expense_class='vehicle_periodic';

  IF EXISTS (
    SELECT 1 FROM public.expense_items item
    WHERE item.expense_id=p_voucher_id AND item.expense_type='Driver Salary'
      AND item.expense_class IS DISTINCT FROM 'vehicle_periodic'
  ) OR salary_invalid_count<>0
     OR (salary_link_count=0 AND salary_item_count<>0)
     OR (salary_link_count>0 AND
       (salary_item_count<>1 OR salary_item_total IS DISTINCT FROM salary_total)) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_DRIVER_SALARY_LINK_OR_ITEM_TOTAL_MISMATCH';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.diesel_entries diesel
    LEFT JOIN public.expense_items item
      ON item.id=diesel.expense_item_id
     AND item.expense_id=diesel.expense_id
     AND item.expense_type='Fuel'
     AND item.expense_class='regular_trip'
    WHERE diesel.expense_id=p_voucher_id
      AND (diesel.manual_voucher_id IS DISTINCT FROM detail_id
        OR diesel.loading_id IS NOT NULL
        OR diesel.vehicle_id IS DISTINCT FROM p_vehicle_id
        OR diesel.total_amount IS NULL OR diesel.total_amount<=0
        OR diesel.total_amount::text IN('NaN','Infinity','-Infinity')
        OR item.id IS NULL OR item.amount IS DISTINCT FROM diesel.total_amount
        OR public.ut_diesel_pump_source_adda(diesel.petrol_pump_id)
          IS DISTINCT FROM p_adda_id)
  ) OR EXISTS (
    SELECT 1
    FROM public.expense_items item
    WHERE item.expense_id=p_voucher_id
      AND item.expense_type='Fuel'
      AND (item.expense_class IS DISTINCT FROM 'regular_trip'
        OR (SELECT pg_catalog.count(*)
            FROM public.diesel_entries diesel
            WHERE diesel.manual_voucher_id=detail_id
              AND diesel.expense_id=p_voucher_id
              AND diesel.expense_item_id=item.id)<>1)
  ) OR EXISTS (
    SELECT 1
    FROM public.diesel_entries diesel
    WHERE diesel.manual_voucher_id=detail_id
      AND diesel.expense_id IS DISTINCT FROM p_voucher_id
  ) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_DIESEL_SOURCE_OR_ITEM_MISMATCH';
  END IF;

  SELECT pg_catalog.count(*)::integer,coalesce(pg_catalog.sum(source.total_cost),0)
  INTO source_count,source_total
  FROM public.voucher_workshop_entries link
  JOIN public.workshop_entries source ON source.id=link.workshop_entry_id
  WHERE link.voucher_id=p_voucher_id;
  IF EXISTS (
    SELECT 1 FROM public.voucher_workshop_entries link
    JOIN public.workshop_entries source ON source.id=link.workshop_entry_id
    WHERE link.voucher_id=p_voucher_id AND (source.adda_id IS DISTINCT FROM p_adda_id
      OR source.vehicle_id IS DISTINCT FROM p_vehicle_id OR source.total_cost<=0
      OR (link.link_origin='voucher_created' AND source.created_from_voucher_id IS DISTINCT FROM p_voucher_id)
      OR (link.link_origin='existing_link' AND source.created_from_voucher_id IS NOT NULL))
  ) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_WORKSHOP_SOURCE_ADDA_VEHICLE_OR_ORIGIN_MISMATCH';
  END IF;
  SELECT pg_catalog.count(*)::integer,coalesce(pg_catalog.sum(item.amount),0)
  INTO item_count,item_total FROM public.expense_items item
  WHERE item.expense_id=p_voucher_id AND item.expense_type='Workshop';
  IF (source_count=0 AND item_count<>0) OR (source_count>0 AND
      (item_count<>1 OR item_total<>source_total OR NOT EXISTS(
        SELECT 1 FROM public.expense_items item WHERE item.expense_id=p_voucher_id
          AND item.expense_type='Workshop' AND item.expense_class='vehicle_periodic'))) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_WORKSHOP_ITEM_SOURCE_TOTAL_MISMATCH';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.voucher_oil_entries link
    JOIN public.oil_vehicle_entries source ON source.id=link.oil_vehicle_entry_id
    WHERE link.voucher_id=p_voucher_id AND (source.adda_id IS DISTINCT FROM p_adda_id
      OR source.vehicle_id IS DISTINCT FROM p_vehicle_id OR source.total_amount<=0
      OR (link.link_origin='voucher_created' AND source.created_from_voucher_id IS DISTINCT FROM p_voucher_id)
      OR (link.link_origin='existing_link' AND source.created_from_voucher_id IS NOT NULL))
  ) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_OIL_SOURCE_ADDA_VEHICLE_OR_ORIGIN_MISMATCH';
  END IF;
  SELECT pg_catalog.count(*)::integer,coalesce(pg_catalog.sum(source.total_amount),0)
  INTO source_count,source_total FROM public.voucher_oil_entries link
  JOIN public.oil_vehicle_entries source ON source.id=link.oil_vehicle_entry_id
  WHERE link.voucher_id=p_voucher_id;
  SELECT pg_catalog.count(*)::integer,coalesce(pg_catalog.sum(item.amount),0)
  INTO item_count,item_total FROM public.expense_items item
  WHERE item.expense_id=p_voucher_id AND item.expense_type='Oil / Lubricants';
  IF (source_count=0 AND item_count<>0) OR (source_count>0 AND
      (item_count<>1 OR item_total<>source_total OR NOT EXISTS(
        SELECT 1 FROM public.expense_items item WHERE item.expense_id=p_voucher_id
          AND item.expense_type='Oil / Lubricants' AND item.expense_class='vehicle_periodic'))) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_OIL_ITEM_SOURCE_TOTAL_MISMATCH';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.voucher_tyre_entries link
    JOIN public.tyre_vehicle_entries source ON source.id=link.tyre_vehicle_entry_id
    WHERE link.voucher_id=p_voucher_id AND (source.adda_id IS DISTINCT FROM p_adda_id
      OR source.vehicle_id IS DISTINCT FROM p_vehicle_id OR source.total_amount<=0
      OR (link.link_origin='voucher_created' AND source.created_from_voucher_id IS DISTINCT FROM p_voucher_id)
      OR (link.link_origin='existing_link' AND source.created_from_voucher_id IS NOT NULL)
    )
  ) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_TYRE_SOURCE_ADDA_VEHICLE_OR_ORIGIN_MISMATCH';
  END IF;
  SELECT pg_catalog.count(*)::integer,coalesce(pg_catalog.sum(source.total_amount),0)
  INTO source_count,source_total FROM public.voucher_tyre_entries link
  JOIN public.tyre_vehicle_entries source ON source.id=link.tyre_vehicle_entry_id
  WHERE link.voucher_id=p_voucher_id;
  SELECT pg_catalog.count(*)::integer,coalesce(pg_catalog.sum(item.amount),0)
  INTO item_count,item_total FROM public.expense_items item
  WHERE item.expense_id=p_voucher_id AND item.expense_type='Tyre';
  IF (source_count=0 AND item_count<>0) OR (source_count>0 AND
      (item_count<>1 OR item_total<>source_total OR NOT EXISTS(
        SELECT 1 FROM public.expense_items item WHERE item.expense_id=p_voucher_id
          AND item.expense_type='Tyre' AND item.expense_class='vehicle_periodic'))) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_TYRE_ITEM_SOURCE_TOTAL_MISMATCH';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.expense_items item
    WHERE item.expense_id=p_voucher_id AND NOT (
      (item.expense_class='regular_trip' AND item.expense_type IN (
        'Toll Tax','Food','Labour','Maintenance','Police','Parking','Other',
        'Driver Kharcha','Munshiana','Loading / Unloading'
      ))
      OR (item.expense_class='regular_trip' AND item.expense_type='Fuel'
        AND EXISTS (SELECT 1 FROM public.diesel_entries diesel
          WHERE diesel.expense_id=p_voucher_id
            AND diesel.manual_voucher_id=detail_id
            AND diesel.expense_item_id=item.id
            AND diesel.total_amount=item.amount))
      OR (item.expense_class='vehicle_periodic'
        AND item.expense_type IN('Workshop','Oil / Lubricants','Tyre'))
      OR (item.expense_class='vehicle_periodic' AND item.expense_type='Driver Salary'
        AND salary_link_count>0)
    )
  ) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_VOUCHER_EXPENSE_SOURCE_TYPE_UNSUPPORTED';
  END IF;
END
$function$;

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
    IF (requested_count=0 AND item_count<>0)
       OR (requested_count>0 AND item_count>1) THEN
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
END
$function$;

CREATE OR REPLACE FUNCTION public.delete_manual_voucher_draft(p_voucher_id bigint)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  actor_id uuid:=auth.uid();
  voucher_row public.expenses%ROWTYPE;
  detail_row public.manual_voucher_details%ROWTYPE;
  account_transaction_count integer;
BEGIN
  IF actor_id IS NULL OR NOT EXISTS(
    SELECT 1 FROM public.profiles profile WHERE profile.id=actor_id AND profile.is_active=true
  ) OR public.current_user_role() IS NULL
    OR public.current_user_role() NOT IN('super_admin','adda_admin','operator') THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_DELETE_NOT_AUTHORIZED';
  END IF;
  IF p_voucher_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='MANUAL_VOUCHER_ID_REQUIRED';
  END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('manual-voucher:'||p_voucher_id::text,0));
  SELECT voucher.* INTO voucher_row
  FROM public.expenses voucher WHERE voucher.id=p_voucher_id FOR UPDATE;
  IF NOT FOUND OR voucher_row.voucher_source IS DISTINCT FROM 'manual' THEN
    RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='MANUAL_VOUCHER_NOT_FOUND';
  END IF;
  SELECT detail.* INTO detail_row FROM public.manual_voucher_details detail
  WHERE detail.voucher_id=p_voucher_id FOR UPDATE;
  IF NOT FOUND OR detail_row.status<>'draft' THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_VOUCHER_DRAFT_ONLY';
  END IF;
  IF voucher_row.archived_at IS NOT NULL OR voucher_row.loading_id IS NOT NULL
     OR voucher_row.movement_group_id IS NOT NULL THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_VOUCHER_CONTEXT_CONFLICT';
  END IF;
  IF NOT public.is_super_admin()
     AND detail_row.adda_id IS DISTINCT FROM public.current_user_adda_id() THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_ADDA_MISMATCH';
  END IF;

  PERFORM public.ut_manual_voucher_source_items_assert(
    p_voucher_id,detail_row.adda_id,detail_row.vehicle_id);

  SELECT pg_catalog.count(*)::integer INTO account_transaction_count
  FROM public.owner_gari_account_transactions transaction_row
  WHERE transaction_row.source_manual_settlement_id IN(
    SELECT settlement.id FROM public.manual_vehicle_chakkar_settlements settlement
    WHERE settlement.voucher_id=p_voucher_id);
  IF EXISTS(SELECT 1 FROM public.manual_vehicle_chakkar_settlements settlement
      WHERE settlement.voucher_id=p_voucher_id)
     OR account_transaction_count<>0
     OR EXISTS(SELECT 1 FROM public.vehicle_chakkar_settlements settlement
       WHERE settlement.voucher_id=p_voucher_id)
     OR EXISTS(SELECT 1 FROM public.diesel_entries diesel WHERE diesel.expense_id=p_voucher_id)
     OR EXISTS(SELECT 1 FROM public.voucher_loadings link WHERE link.voucher_id=p_voucher_id)
     OR EXISTS(SELECT 1 FROM public.voucher_workshop_entries link WHERE link.voucher_id=p_voucher_id)
     OR EXISTS(SELECT 1 FROM public.voucher_oil_entries link WHERE link.voucher_id=p_voucher_id)
     OR EXISTS(SELECT 1 FROM public.voucher_tyre_entries link WHERE link.voucher_id=p_voucher_id)
     OR EXISTS(SELECT 1 FROM public.cashbook_entries cashbook
       WHERE cashbook.reference_type='voucher' AND cashbook.reference_id=p_voucher_id::text)
     OR EXISTS(SELECT 1 FROM public.expense_items item WHERE item.expense_id=p_voucher_id
       AND NOT (
         (item.expense_class='regular_trip' AND item.expense_type IN(
           'Toll Tax','Food','Labour','Maintenance','Police','Parking','Other',
           'Driver Kharcha','Munshiana','Loading / Unloading'))
         OR (item.expense_class='vehicle_periodic' AND item.expense_type='Driver Salary'
           AND EXISTS(SELECT 1 FROM public.voucher_driver_earnings link
             WHERE link.voucher_id=p_voucher_id))
       )) THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='MANUAL_VOUCHER_HAS_UNSAFE_ACCOUNTING_DEPENDENCIES';
  END IF;

  PERFORM pg_catalog.set_config('ut.manual_voucher_sync','on',true);
  PERFORM pg_catalog.set_config('ut.manual_voucher_expense_sync','on',true);
  PERFORM pg_catalog.set_config('ut.voucher_delete_sync','on',true);

  -- Remove only reference rows. Driver earnings, payments, payment allocations,
  -- Cashbook rows, and all financial history remain untouched.
  DELETE FROM public.voucher_driver_earnings link
  WHERE link.voucher_id=p_voucher_id;
  DELETE FROM public.expense_items item WHERE item.expense_id=p_voucher_id;
  DELETE FROM public.manual_voucher_freight_items item
  WHERE item.manual_voucher_id=detail_row.id;
  DELETE FROM public.manual_voucher_details detail
  WHERE detail.id=detail_row.id AND detail.status='draft';
  DELETE FROM public.expenses voucher
  WHERE voucher.id=p_voucher_id AND voucher.voucher_source='manual';
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE='P0002',MESSAGE='MANUAL_VOUCHER_DELETE_FAILED';
  END IF;
END
$function$;

DO $postcondition$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM pg_temp.manual_voucher_driver_salary_function_snapshot before_row
    JOIN pg_catalog.pg_proc procedure_row ON procedure_row.oid=before_row.oid
    WHERE procedure_row.proowner IS DISTINCT FROM before_row.proowner
       OR procedure_row.proacl IS DISTINCT FROM before_row.proacl
       OR procedure_row.proconfig IS DISTINCT FROM before_row.proconfig
       OR NOT procedure_row.prosecdef
  ) OR (SELECT pg_catalog.count(*) FROM pg_temp.manual_voucher_driver_salary_function_snapshot)<>3 THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_FUNCTION_OWNER_ACL_OR_SECURITY_DRIFT';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid='public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)'::regprocedure
      AND procedure_row.prosrc ILIKE '%MANUAL_DRIVER_SALARY_LINK_OR_ITEM_TOTAL_MISMATCH%'
      AND procedure_row.prosrc ILIKE '%source.gross_expense%'
      AND procedure_row.prosrc ILIKE '%expense_type=%Driver Salary%%'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid='public.sync_voucher_driver_earnings(bigint,uuid[])'::regprocedure
      AND procedure_row.prosrc ILIKE '%manual_detail.status%'
      AND procedure_row.prosrc ILIKE '%ut.manual_voucher_expense_sync%'
      AND procedure_row.prosrc ILIKE '%voucher_source text%'
      AND procedure_row.prosrc ILIKE '%selected persisted gross expense totals%'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc procedure_row
    WHERE procedure_row.oid='public.delete_manual_voucher_draft(bigint)'::regprocedure
      AND procedure_row.prosrc ILIKE '%ut_manual_voucher_source_items_assert%'
      AND procedure_row.prosrc ILIKE '%DELETE FROM public.voucher_driver_earnings%'
      AND procedure_row.prosrc NOT ILIKE '%DELETE FROM public.driver_earnings%'
  ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_FUNCTION_BODY_POSTCONDITION_FAILED';
  END IF;

  IF NOT pg_catalog.has_function_privilege('authenticated',
       'public.sync_voucher_driver_earnings(bigint,uuid[])','EXECUTE')
     OR pg_catalog.has_function_privilege('anon',
       'public.sync_voucher_driver_earnings(bigint,uuid[])','EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated',
       'public.delete_manual_voucher_draft(bigint)','EXECUTE')
     OR pg_catalog.has_function_privilege('anon',
       'public.delete_manual_voucher_draft(bigint)','EXECUTE') THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_DRIVER_SALARY_RPC_ACL_POSTCONDITION_FAILED';
  END IF;
END
$postcondition$;

COMMENT ON FUNCTION public.sync_voucher_driver_earnings(bigint,uuid[]) IS
  'Protected idempotent Driver Salary reference sync. Bilty keeps the existing item-first contract; Manual Voucher draft sync atomically maintains one matching vehicle_periodic Driver Salary item and reference links. No earning, payment, allocation, or Cashbook source is created.';
COMMENT ON FUNCTION public.delete_manual_voucher_draft(bigint) IS
  'Deletes only an authorized Manual Voucher draft with no accounting/source dependencies. Valid Driver Salary link rows are unlinked; the earning and all payment history are retained.';

COMMIT;
