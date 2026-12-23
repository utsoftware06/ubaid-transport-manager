-- Repairs only the stale Manual Voucher source assertion helper.
-- Body is copied verbatim from 202612110001_manual_voucher_driver_salary_support.sql.
-- The helper owner, ACL, security-definer flag, and search_path are checked before/after.
BEGIN;

DO $repair$
DECLARE
  helper_oid oid;
  helper_owner_before oid;
  helper_acl_before aclitem[];
  helper_config_before text[];
  helper_secdef_before boolean;
  helper_owner_after oid;
  helper_acl_after aclitem[];
  helper_config_after text[];
  helper_secdef_after boolean;
  helper_source_after text;
  helper_procedure_language oid;
  helper_return_type oid;
  helper_guard_start integer;
  helper_error_pos integer;
  helper_guard text;
  sync_oid oid;
  sync_owner_before oid;
  sync_acl_before aclitem[];
  sync_config_before text[];
  sync_secdef_before boolean;
  sync_source_before text;
  sync_owner_after oid;
  sync_acl_after aclitem[];
  sync_config_after text[];
  sync_secdef_after boolean;
  sync_source_after text;
BEGIN
  IF pg_catalog.to_regrole('anon') IS NULL
     OR pg_catalog.to_regrole('authenticated') IS NULL
     OR pg_catalog.to_regrole('service_role') IS NULL THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_ASSERT_REPAIR_REQUIRED_ROLES_MISSING';
  END IF;

  helper_oid := pg_catalog.to_regprocedure(
    'public.ut_manual_voucher_source_items_assert(bigint,uuid,uuid)'
  );
  sync_oid := pg_catalog.to_regprocedure(
    'public.sync_voucher_driver_earnings(bigint,uuid[])'
  );

  IF helper_oid IS NULL OR sync_oid IS NULL
     OR (SELECT pg_catalog.count(*)
         FROM pg_catalog.pg_proc p
         JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
         WHERE n.nspname='public'
           AND p.proname='ut_manual_voucher_source_items_assert')<>1
     OR (SELECT pg_catalog.count(*)
         FROM pg_catalog.pg_proc p
         JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
         WHERE n.nspname='public'
           AND p.proname='sync_voucher_driver_earnings')<>1 THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_ASSERT_REPAIR_SIGNATURE_OR_OVERLOAD_CONFLICT';
  END IF;

  IF pg_catalog.to_regclass('public.manual_voucher_details') IS NULL
     OR pg_catalog.to_regclass('public.voucher_loadings') IS NULL
     OR pg_catalog.to_regclass('public.cashbook_entries') IS NULL
     OR pg_catalog.to_regclass('public.voucher_driver_earnings') IS NULL
     OR pg_catalog.to_regclass('public.driver_earnings') IS NULL
     OR pg_catalog.to_regclass('public.drivers') IS NULL
     OR pg_catalog.to_regclass('public.vehicles') IS NULL
     OR pg_catalog.to_regclass('public.expense_items') IS NULL
     OR pg_catalog.to_regclass('public.diesel_entries') IS NULL
     OR pg_catalog.to_regclass('public.voucher_workshop_entries') IS NULL
     OR pg_catalog.to_regclass('public.workshop_entries') IS NULL
     OR pg_catalog.to_regclass('public.voucher_oil_entries') IS NULL
     OR pg_catalog.to_regclass('public.oil_vehicle_entries') IS NULL
     OR pg_catalog.to_regclass('public.voucher_tyre_entries') IS NULL
     OR pg_catalog.to_regclass('public.tyre_vehicle_entries') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)') IS NULL THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_ASSERT_REPAIR_DEPENDENCY_MISSING';
  END IF;

  SELECT p.proowner,p.proacl,p.proconfig,p.prosecdef,p.prolang,p.prorettype
  INTO helper_owner_before,helper_acl_before,helper_config_before,
       helper_secdef_before,helper_procedure_language,helper_return_type
  FROM pg_catalog.pg_proc p
  WHERE p.oid=helper_oid;

  IF NOT FOUND
     OR helper_owner_before IS NULL
     OR NOT helper_secdef_before
     OR helper_config_before IS NULL
     OR NOT helper_config_before @> ARRAY['search_path=""']::text[]
     OR helper_procedure_language IS DISTINCT FROM
       (SELECT l.oid FROM pg_catalog.pg_language l WHERE l.lanname='plpgsql')
     OR helper_return_type IS DISTINCT FROM 'pg_catalog.void'::regtype
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.pg_proc p
       CROSS JOIN LATERAL pg_catalog.aclexplode(
         coalesce(p.proacl,pg_catalog.acldefault('f',p.proowner))
       ) privilege
       WHERE p.oid=helper_oid
         AND privilege.grantee IN (
           0,'anon'::regrole::oid,'authenticated'::regrole::oid
         )
         AND privilege.privilege_type='EXECUTE'
     ) THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_ASSERT_REPAIR_HELPER_SECURITY_CONTRACT_INVALID';
  END IF;

  SELECT p.proowner,p.proacl,p.proconfig,p.prosecdef,p.prosrc
  INTO sync_owner_before,sync_acl_before,sync_config_before,
       sync_secdef_before,sync_source_before
  FROM pg_catalog.pg_proc p
  WHERE p.oid=sync_oid;

  IF NOT FOUND OR NOT sync_secdef_before
     OR sync_config_before IS NULL
     OR NOT sync_config_before @> ARRAY['search_path=""']::text[]
     OR sync_source_before NOT ILIKE '%ut_manual_voucher_source_items_assert%' THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_ASSERT_REPAIR_SYNC_DEPENDENCY_INVALID';
  END IF;

  EXECUTE $ddl$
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
$ddl$;

  SELECT p.prosrc,p.proowner,p.proacl,p.proconfig,p.prosecdef
  INTO helper_source_after,helper_owner_after,helper_acl_after,helper_config_after,helper_secdef_after
  FROM pg_catalog.pg_proc p
  WHERE p.oid=helper_oid;

  helper_guard_start := pg_catalog.strpos(
    pg_catalog.upper(helper_source_after),
    'IF EXISTS ('
  );
  helper_error_pos := pg_catalog.strpos(
    pg_catalog.upper(helper_source_after),
    'MANUAL_VOUCHER_UNSUPPORTED_SOURCE_OR_CASHBOOK_DEPENDENCY'
  );

  IF helper_guard_start=0 OR helper_error_pos<=helper_guard_start THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_ASSERT_REPAIR_UNSUPPORTED_GUARD_MISSING';
  END IF;

  helper_guard := pg_catalog.substr(
    helper_source_after,
    helper_guard_start,
    helper_error_pos-helper_guard_start
  );

  IF helper_guard NOT ILIKE '%public.voucher_loadings%'
     OR helper_guard NOT ILIKE '%link.voucher_id=p_voucher_id%'
     OR helper_guard NOT ILIKE '%public.cashbook_entries%'
     OR helper_guard NOT ILIKE '%cashbook.reference_type=''voucher''%'
     OR helper_guard NOT ILIKE '%cashbook.reference_id=p_voucher_id::text%'
     OR helper_guard ILIKE '%voucher_driver_earnings%'
     OR helper_guard ILIKE '%diesel_entries%'
     OR helper_guard ILIKE '%voucher_tyre_entries%' THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_ASSERT_REPAIR_UNSUPPORTED_GUARD_POSTCONDITION_FAILED';
  END IF;

  IF helper_source_after NOT ILIKE '%MANUAL_DRIVER_SALARY_LINK_OR_ITEM_TOTAL_MISMATCH%'
     OR helper_source_after NOT ILIKE '%source.gross_expense%'
     OR helper_source_after NOT ILIKE '%link.adda_id IS DISTINCT FROM p_adda_id%'
     OR helper_source_after NOT ILIKE '%source.vehicle_id IS DISTINCT FROM p_vehicle_id%'
     OR helper_source_after NOT ILIKE '%MANUAL_DIESEL_SOURCE_OR_ITEM_MISMATCH%'
     OR helper_source_after NOT ILIKE '%MANUAL_TYRE_SOURCE_ADDA_VEHICLE_OR_ORIGIN_MISMATCH%'
     OR helper_source_after NOT ILIKE '%MANUAL_TYRE_ITEM_SOURCE_TOTAL_MISMATCH%'
     OR helper_source_after NOT ILIKE '%MANUAL_OIL_SOURCE_ADDA_VEHICLE_OR_ORIGIN_MISMATCH%'
     OR helper_source_after NOT ILIKE '%MANUAL_WORKSHOP_SOURCE_ADDA_VEHICLE_OR_ORIGIN_MISMATCH%' THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_ASSERT_REPAIR_VALIDATION_POSTCONDITION_FAILED';
  END IF;

  IF helper_owner_after IS DISTINCT FROM helper_owner_before
     OR helper_acl_after IS DISTINCT FROM helper_acl_before
     OR helper_config_after IS DISTINCT FROM helper_config_before
     OR helper_secdef_after IS DISTINCT FROM helper_secdef_before
     OR NOT helper_secdef_after
     OR helper_config_after IS NULL
     OR NOT helper_config_after @> ARRAY['search_path=""']::text[] THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_ASSERT_REPAIR_HELPER_SECURITY_POSTCONDITION_FAILED';
  END IF;

  SELECT p.proowner,p.proacl,p.proconfig,p.prosecdef,p.prosrc
  INTO sync_owner_after,sync_acl_after,sync_config_after,
       sync_secdef_after,sync_source_after
  FROM pg_catalog.pg_proc p
  WHERE p.oid=sync_oid;

  IF sync_owner_after IS DISTINCT FROM sync_owner_before
     OR sync_acl_after IS DISTINCT FROM sync_acl_before
     OR sync_config_after IS DISTINCT FROM sync_config_before
     OR sync_secdef_after IS DISTINCT FROM sync_secdef_before
     OR sync_source_after IS DISTINCT FROM sync_source_before THEN
    RAISE EXCEPTION 'MANUAL_VOUCHER_ASSERT_REPAIR_SYNC_FUNCTION_CHANGED';
  END IF;
END
$repair$;

COMMIT;