BEGIN;

-- Add per-Adda ownership to the historically shared Petrol Pump master.
-- Existing financial rows are never rewritten. Ownership is backfilled only
-- where the deployed Diesel source resolver proves one complete Adda context.
DO $petrol_pump_tenant_preflight$
DECLARE
  pump_owner text;
  resolver_oid oid;
BEGIN
  IF pg_catalog.to_regclass('public.petrol_pumps') IS NULL
     OR pg_catalog.to_regclass('public.petrol_pump_payments') IS NULL
     OR pg_catalog.to_regclass('public.petrol_pump_payment_allocations') IS NULL
     OR pg_catalog.to_regclass('public.diesel_entries') IS NULL
     OR pg_catalog.to_regclass('public.addas') IS NULL
     OR pg_catalog.to_regclass('public.profiles') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_can_access_petrol_pump_payment_allocation(bigint,bigint)') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_phase6b_can_read_petrol_pump_payment(uuid)') IS NULL THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_REQUIRED_OBJECT_MISSING';
  END IF;

  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='public' AND table_name='petrol_pumps'
      AND column_name='adda_id'
  ) OR pg_catalog.to_regclass('public.petrol_pumps_adda_id_fkey') IS NOT NULL
     OR pg_catalog.to_regclass('public.petrol_pumps_adda_pump_name_idx') IS NOT NULL
     OR pg_catalog.to_regprocedure('public.ut_can_access_petrol_pump(uuid,boolean)') IS NOT NULL
     OR pg_catalog.to_regprocedure('public.ut_can_manage_petrol_pump_adda(uuid)') IS NOT NULL
     OR pg_catalog.to_regprocedure('public.ut_guard_petrol_pump_ownership()') IS NOT NULL
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc routine
       JOIN pg_catalog.pg_namespace namespace_row ON namespace_row.oid=routine.pronamespace
       WHERE namespace_row.nspname='public'
         AND routine.proname IN (
           'ut_can_access_petrol_pump',
           'ut_can_manage_petrol_pump_adda',
           'ut_guard_petrol_pump_ownership',
           'ut_guard_diesel_petrol_pump_owner'
         )
     )
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_trigger
       WHERE tgrelid='public.petrol_pumps'::pg_catalog.regclass
         AND tgname='petrol_pumps_ownership_guard'
         AND NOT tgisinternal
     ) OR pg_catalog.to_regprocedure('public.ut_guard_diesel_petrol_pump_owner()') IS NOT NULL
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_trigger
       WHERE tgrelid='public.diesel_entries'::pg_catalog.regclass
         AND tgname IN ('diesel_entries_petrol_pump_owner_insert','diesel_entries_petrol_pump_owner_update')
         AND NOT tgisinternal
     ) OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_policy
       WHERE polrelid='public.diesel_entries'::pg_catalog.regclass
         AND polname='diesel_entries_petrol_pump_owner_select'
     ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_OBJECT_NAME_COLLISION';
  END IF;

  -- Fail before DDL if the deployed source shapes differ from the exact
  -- relationships used by the existing tenant resolver and application.
  IF EXISTS (
    SELECT 1
    FROM (VALUES
      ('petrol_pumps','id','uuid'::pg_catalog.regtype),
      ('petrol_pumps','pump_name',NULL::pg_catalog.regtype),
      ('petrol_pumps','owner_name',NULL::pg_catalog.regtype),
      ('petrol_pumps','phone',NULL::pg_catalog.regtype),
      ('petrol_pumps','address',NULL::pg_catalog.regtype),
      ('petrol_pumps','opening_balance',NULL::pg_catalog.regtype),
      ('petrol_pumps','created_at',NULL::pg_catalog.regtype),
      ('addas','id','uuid'::pg_catalog.regtype),
      ('profiles','id','uuid'::pg_catalog.regtype),
      ('profiles','role','text'::pg_catalog.regtype),
      ('profiles','adda_id','uuid'::pg_catalog.regtype),
      ('profiles','is_active','boolean'::pg_catalog.regtype),
      ('diesel_entries','id','bigint'::pg_catalog.regtype),
      ('diesel_entries','petrol_pump_id','uuid'::pg_catalog.regtype),
      ('diesel_entries','loading_id','bigint'::pg_catalog.regtype),
      ('diesel_entries','manual_voucher_id','uuid'::pg_catalog.regtype),
      ('diesel_entries','expense_id','bigint'::pg_catalog.regtype),
      ('diesel_entries','vehicle_id','uuid'::pg_catalog.regtype),
      ('diesel_entries','legacy_adda_id','uuid'::pg_catalog.regtype),
      ('loadings','id','bigint'::pg_catalog.regtype),
      ('loadings','booking_id','uuid'::pg_catalog.regtype),
      ('loadings','vehicle_id','uuid'::pg_catalog.regtype),
      ('bookings','id','uuid'::pg_catalog.regtype),
      ('bookings','adda_id','uuid'::pg_catalog.regtype),
      ('vehicles','id','uuid'::pg_catalog.regtype),
      ('vehicles','adda_id','uuid'::pg_catalog.regtype),
      ('manual_voucher_details','id','uuid'::pg_catalog.regtype),
      ('manual_voucher_details','voucher_id','bigint'::pg_catalog.regtype),
      ('manual_voucher_details','vehicle_id','uuid'::pg_catalog.regtype),
      ('manual_voucher_details','adda_id','uuid'::pg_catalog.regtype),
      ('voucher_loadings','voucher_id','bigint'::pg_catalog.regtype),
      ('voucher_loadings','loading_id','bigint'::pg_catalog.regtype),
      ('cashbook_entries','loading_id','bigint'::pg_catalog.regtype),
      ('cashbook_entries','vehicle_id','uuid'::pg_catalog.regtype),
      ('cashbook_entries','adda_id','uuid'::pg_catalog.regtype),
      ('cashbook_entries','reference_type','text'::pg_catalog.regtype),
      ('cashbook_entries','reference_id','text'::pg_catalog.regtype)
    ) required(table_name,column_name,expected_type)
    LEFT JOIN pg_catalog.pg_class relation_row
      ON relation_row.relnamespace='public'::pg_catalog.regnamespace
     AND relation_row.relname=required.table_name
    LEFT JOIN pg_catalog.pg_attribute column_row
      ON column_row.attrelid=relation_row.oid
     AND column_row.attname=required.column_name
     AND column_row.attnum>0 AND NOT column_row.attisdropped
    WHERE relation_row.oid IS NULL OR column_row.attnum IS NULL
       OR (required.expected_type IS NOT NULL
           AND column_row.atttypid IS DISTINCT FROM required.expected_type)
  ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_REQUIRED_COLUMN_OR_TYPE_DRIFT';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint constraint_row
    WHERE constraint_row.conrelid='public.petrol_pumps'::pg_catalog.regclass
      AND constraint_row.conname='petrol_pumps_adda_id_fkey'
  ) OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_class index_row
    WHERE index_row.relnamespace='public'::pg_catalog.regnamespace
      AND index_row.relname='petrol_pumps_adda_pump_name_idx'
  ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_CONSTRAINT_OR_INDEX_COLLISION';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_trigger trigger_row
    WHERE trigger_row.tgrelid='public.petrol_pumps'::pg_catalog.regclass
      AND NOT trigger_row.tgisinternal
  ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_UNREVIEWED_PUMP_TRIGGER';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_class relation_row
    WHERE relation_row.oid='public.diesel_entries'::pg_catalog.regclass
      AND relation_row.relrowsecurity
  ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_DIESEL_RLS_REQUIRED';
  END IF;

  IF (SELECT count(*) FROM pg_catalog.pg_policies
      WHERE schemaname='public' AND tablename='petrol_pumps') <> 1
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_policies
       WHERE schemaname='public' AND tablename='petrol_pumps'
         AND policyname='petrol_pumps_authenticated_shared_master_all'
         AND cmd='ALL' AND permissive='PERMISSIVE'
         AND roles=ARRAY['authenticated']::name[]
         AND pg_catalog.regexp_replace(
           pg_catalog.lower(pg_catalog.coalesce(qual,'')), '[[:space:]()]','','g'
         )='true'
         AND pg_catalog.regexp_replace(
           pg_catalog.lower(pg_catalog.coalesce(with_check,'')), '[[:space:]()]','','g'
         )='true'
     ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_SHARED_POLICY_BASELINE_DRIFT';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_class
    WHERE oid='public.petrol_pumps'::pg_catalog.regclass
      AND relrowsecurity AND NOT relforcerowsecurity
  ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_RLS_BASELINE_DRIFT';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='anon')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='service_role') THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_REQUIRED_ROLE_MISSING';
  END IF;

  IF NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','SELECT')
     OR NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','INSERT')
     OR NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','UPDATE')
     OR NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','DELETE')
     OR pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','TRUNCATE')
     OR pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','REFERENCES')
     OR pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','TRIGGER')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','SELECT')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','INSERT')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','UPDATE')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','DELETE')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','TRUNCATE')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','REFERENCES')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','TRIGGER')
     OR NOT pg_catalog.has_table_privilege('service_role','public.petrol_pumps','SELECT')
     OR NOT pg_catalog.has_table_privilege('service_role','public.petrol_pumps','INSERT')
     OR NOT pg_catalog.has_table_privilege('service_role','public.petrol_pumps','UPDATE')
     OR NOT pg_catalog.has_table_privilege('service_role','public.petrol_pumps','DELETE')
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_class relation_row
       CROSS JOIN LATERAL pg_catalog.aclexplode(
         COALESCE(relation_row.relacl,pg_catalog.acldefault('r',relation_row.relowner))
       ) acl_row
       WHERE relation_row.oid='public.petrol_pumps'::pg_catalog.regclass
         AND acl_row.grantee=0
     ) OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_attribute attribute_row
       CROSS JOIN LATERAL pg_catalog.aclexplode(attribute_row.attacl) acl_row
       WHERE attribute_row.attrelid='public.petrol_pumps'::pg_catalog.regclass
         AND attribute_row.attnum>0 AND NOT attribute_row.attisdropped
         AND acl_row.grantee=0
     ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_PUMP_ACL_BASELINE_DRIFT';
  END IF;

  resolver_oid := pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)');
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc routine
    WHERE routine.oid=resolver_oid AND routine.prosecdef
      AND routine.provolatile='s'
      AND EXISTS (
        SELECT 1 FROM pg_catalog.unnest(routine.proconfig) setting(value)
        WHERE pg_catalog.lower(pg_catalog.split_part(setting.value,'=',1))='search_path'
          AND pg_catalog.btrim(pg_catalog.substr(setting.value,pg_catalog.strpos(setting.value,'=')+1)) IN ('','""')
      )
  ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_SOURCE_RESOLVER_SECURITY_DRIFT';
  END IF;

  SELECT pg_catalog.pg_get_userbyid(relation_row.relowner)
  INTO pump_owner
  FROM pg_catalog.pg_class relation_row
  WHERE relation_row.oid='public.petrol_pumps'::pg_catalog.regclass;
  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc routine
    WHERE routine.oid IN (
      'public.ut_diesel_pump_source_adda(uuid)'::pg_catalog.regprocedure,
      'public.ut_can_access_petrol_pump_payment_allocation(bigint,bigint)'::pg_catalog.regprocedure,
      'public.ut_phase6b_can_read_petrol_pump_payment(uuid)'::pg_catalog.regprocedure
    ) AND pg_catalog.pg_get_userbyid(routine.proowner) IS DISTINCT FROM pump_owner
  ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_HELPER_OWNER_DRIFT';
  END IF;

  IF pg_catalog.to_regprocedure('auth.uid()') IS NULL
     OR pg_catalog.to_regprocedure('auth.role()') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_role()') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_adda_id()') IS NULL
     OR pg_catalog.to_regprocedure('public.is_super_admin()') IS NULL THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_AUTHORIZATION_HELPER_MISSING';
  END IF;

  IF (SELECT count(*) FROM pg_catalog.pg_policy
      WHERE polrelid='public.petrol_pump_payments'::pg_catalog.regclass) <> 1
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_policy
       WHERE polrelid='public.petrol_pump_payments'::pg_catalog.regclass
         AND polname='petrol_pump_payments_tenant_select'
         AND polcmd='r' AND polpermissive
         AND polroles=ARRAY[(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='authenticated')]::oid[]
         AND pg_catalog.pg_get_expr(polqual,polrelid) ILIKE '%ut_phase6b_can_read_petrol_pump_payment%'
     )
     OR (SELECT count(*) FROM pg_catalog.pg_policy
         WHERE polrelid='public.petrol_pump_payment_allocations'::pg_catalog.regclass) <> 1
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_policy
       WHERE polrelid='public.petrol_pump_payment_allocations'::pg_catalog.regclass
         AND polname='petrol_pump_payment_allocations_tenant_access_all'
         AND polcmd='*' AND polpermissive
         AND polroles=ARRAY[(SELECT oid FROM pg_catalog.pg_roles WHERE rolname='authenticated')]::oid[]
         AND pg_catalog.pg_get_expr(polqual,polrelid) ILIKE '%ut_can_access_petrol_pump_payment_allocation%'
         AND pg_catalog.pg_get_expr(polwithcheck,polrelid) ILIKE '%ut_can_access_petrol_pump_payment_allocation%'
     )
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_class relation_row
       WHERE relation_row.oid='public.petrol_pump_payments'::pg_catalog.regclass
         AND relation_row.relrowsecurity
     )
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_class relation_row
       WHERE relation_row.oid='public.petrol_pump_payment_allocations'::pg_catalog.regclass
         AND relation_row.relrowsecurity
     )
     OR NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payments','SELECT')
     OR pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payments','INSERT')
     OR pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payments','UPDATE')
     OR pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payments','DELETE')
     OR pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_allocations','SELECT')
     OR pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_allocations','INSERT')
     OR pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_allocations','UPDATE')
     OR pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_allocations','DELETE')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pump_payments','SELECT')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pump_payments','INSERT')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pump_payments','UPDATE')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pump_payments','DELETE')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_allocations','SELECT')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_allocations','INSERT')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_allocations','UPDATE')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_allocations','DELETE')
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_class relation_row
       CROSS JOIN LATERAL pg_catalog.aclexplode(
         COALESCE(relation_row.relacl,pg_catalog.acldefault('r',relation_row.relowner))
       ) acl_row
       WHERE relation_row.oid IN (
         'public.petrol_pump_payments'::pg_catalog.regclass,
         'public.petrol_pump_payment_allocations'::pg_catalog.regclass
       ) AND acl_row.grantee=0
     ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_PAYMENT_POLICY_BASELINE_DRIFT';
  END IF;
END
$petrol_pump_tenant_preflight$;

CREATE TEMP TABLE petrol_pump_tenant_row_snapshot
ON COMMIT DROP AS
SELECT pump.id, pg_catalog.to_jsonb(pump) AS row_data
FROM public.petrol_pumps pump;

ALTER TABLE public.petrol_pumps
  ADD COLUMN adda_id uuid,
  ADD CONSTRAINT petrol_pumps_adda_id_fkey
    FOREIGN KEY (adda_id) REFERENCES public.addas(id)
    ON UPDATE RESTRICT ON DELETE RESTRICT;

CREATE INDEX petrol_pumps_adda_pump_name_idx
  ON public.petrol_pumps (adda_id, pump_name, id);

-- Historical ownership is proven only by the existing resolver, which returns
-- an Adda only when every saved Diesel source row for that pump resolves to one
-- same tenant. Empty, mixed, or unresolved histories remain NULL for review.
UPDATE public.petrol_pumps pump
SET adda_id=public.ut_diesel_pump_source_adda(pump.id)
WHERE pump.adda_id IS NULL
  AND public.ut_diesel_pump_source_adda(pump.id) IS NOT NULL;

CREATE OR REPLACE FUNCTION public.ut_diesel_pump_source_adda(p_petrol_pump_id uuid)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  saved_adda uuid;
  source_adda uuid;
  source_adda_count integer;
  source_row_count integer;
  valid_source_row_count integer;
  pump_exists boolean;
BEGIN
  IF p_petrol_pump_id IS NULL THEN RETURN NULL; END IF;

  SELECT pump.adda_id INTO saved_adda
  FROM public.petrol_pumps pump
  WHERE pump.id=p_petrol_pump_id;
  pump_exists:=FOUND;
  IF NOT pump_exists THEN RETURN NULL; END IF;

  SELECT pg_catalog.count(*)::integer,
         pg_catalog.count(DISTINCT resolved.adda_id)::integer,
         pg_catalog.count(resolved.adda_id)::integer,
         (pg_catalog.array_agg(DISTINCT resolved.adda_id)
           FILTER (WHERE resolved.adda_id IS NOT NULL))[1]
  INTO source_row_count,source_adda_count,valid_source_row_count,source_adda
  FROM (
    SELECT CASE
      WHEN diesel.loading_id IS NULL AND diesel.manual_voucher_id IS NOT NULL
        AND detail.voucher_id=diesel.expense_id
        AND detail.vehicle_id=diesel.vehicle_id
        THEN detail.adda_id
      WHEN diesel.loading_id IS NOT NULL AND diesel.manual_voucher_id IS NULL
        AND loading.id IS NOT NULL AND loading.booking_id IS NOT NULL
        THEN booking.adda_id
      WHEN diesel.loading_id IS NOT NULL AND diesel.manual_voucher_id IS NULL
        AND loading.id IS NOT NULL AND loading.booking_id IS NULL
        AND diesel.legacy_adda_id IS NOT NULL
        AND loading.vehicle_id=diesel.vehicle_id
        AND vehicle.adda_id=diesel.legacy_adda_id
        AND EXISTS (
          SELECT 1 FROM public.voucher_loadings link
          WHERE link.voucher_id=diesel.expense_id
            AND link.loading_id=diesel.loading_id
        )
        AND (SELECT pg_catalog.count(*) FROM public.cashbook_entries cashbook
             WHERE cashbook.loading_id=diesel.loading_id
               AND cashbook.vehicle_id=diesel.vehicle_id
               AND cashbook.adda_id=diesel.legacy_adda_id
               AND cashbook.reference_type='voucher'
               AND cashbook.reference_id=diesel.expense_id::text)=1
        THEN diesel.legacy_adda_id
      ELSE NULL::uuid
    END AS adda_id
    FROM public.diesel_entries diesel
    LEFT JOIN public.loadings loading ON loading.id=diesel.loading_id
    LEFT JOIN public.bookings booking ON booking.id=loading.booking_id
    LEFT JOIN public.vehicles vehicle ON vehicle.id=diesel.vehicle_id
    LEFT JOIN public.manual_voucher_details detail
      ON detail.id=diesel.manual_voucher_id
    WHERE diesel.petrol_pump_id=p_petrol_pump_id
  ) resolved;

  IF source_row_count=0 THEN
    RETURN saved_adda;
  END IF;

  IF source_adda_count<>1 OR valid_source_row_count<>source_row_count
     OR source_adda IS NULL
     OR NOT EXISTS (SELECT 1 FROM public.addas adda WHERE adda.id=source_adda) THEN
    RETURN NULL;
  END IF;

  IF saved_adda IS NOT NULL AND saved_adda IS DISTINCT FROM source_adda THEN
    RETURN NULL;
  END IF;
  RETURN COALESCE(saved_adda,source_adda);
END
$function$;

CREATE FUNCTION public.ut_can_access_petrol_pump(
  p_petrol_pump_id uuid,
  p_for_write boolean
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  actor_role text;
  actor_adda uuid;
  pump_adda uuid;
  source_adda uuid;
  actor_active boolean;
BEGIN
  IF auth.uid() IS NULL OR p_petrol_pump_id IS NULL THEN RETURN false; END IF;
  SELECT profile.role,profile.adda_id,profile.is_active
  INTO actor_role,actor_adda,actor_active
  FROM public.profiles profile
  WHERE profile.id=auth.uid();
  IF NOT COALESCE(actor_active,false)
     OR actor_role NOT IN ('super_admin','adda_admin','operator') THEN
    RETURN false;
  END IF;
  IF actor_role='super_admin' THEN
    RETURN public.is_super_admin()
      AND EXISTS (SELECT 1 FROM public.petrol_pumps pump WHERE pump.id=p_petrol_pump_id);
  END IF;
  IF actor_role='operator' AND COALESCE(p_for_write,false) THEN RETURN false; END IF;
  IF actor_role='adda_admin' AND actor_adda IS NULL THEN RETURN false; END IF;

  SELECT pump.adda_id INTO pump_adda
  FROM public.petrol_pumps pump
  WHERE pump.id=p_petrol_pump_id;
  IF NOT FOUND OR pump_adda IS NULL OR pump_adda IS DISTINCT FROM actor_adda THEN
    RETURN false;
  END IF;
  source_adda:=public.ut_diesel_pump_source_adda(p_petrol_pump_id);
  RETURN source_adda IS NOT NULL AND source_adda IS NOT DISTINCT FROM pump_adda;
END
$function$;

CREATE FUNCTION public.ut_can_manage_petrol_pump_adda(p_adda_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  actor_role text;
  actor_adda uuid;
  actor_active boolean;
BEGIN
  IF auth.uid() IS NULL OR p_adda_id IS NULL
     OR NOT EXISTS (SELECT 1 FROM public.addas adda WHERE adda.id=p_adda_id) THEN
    RETURN false;
  END IF;
  SELECT profile.role,profile.adda_id,profile.is_active
  INTO actor_role,actor_adda,actor_active
  FROM public.profiles profile
  WHERE profile.id=auth.uid();
  IF NOT COALESCE(actor_active,false) THEN RETURN false; END IF;
  IF actor_role='super_admin' THEN RETURN public.is_super_admin(); END IF;
  RETURN actor_role='adda_admin' AND actor_adda=p_adda_id;
END
$function$;

CREATE FUNCTION public.ut_guard_petrol_pump_ownership()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.adda_id IS NULL
       OR NOT EXISTS (SELECT 1 FROM public.addas adda WHERE adda.id=NEW.adda_id) THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='PETROL_PUMP_ADDA_REQUIRED_OR_UNAUTHORIZED';
    END IF;
    -- Trusted service-role callers keep their existing table access, but must
    -- still provide an explicit valid tenant instead of creating an ownerless
    -- or guessed pump record.
    IF COALESCE(auth.role(),'')='service_role' THEN RETURN NEW; END IF;
    IF NOT public.ut_can_manage_petrol_pump_adda(NEW.adda_id) THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='PETROL_PUMP_ADDA_REQUIRED_OR_UNAUTHORIZED';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_PUMP_ID_IMMUTABLE';
  END IF;
  IF NEW.adda_id IS DISTINCT FROM OLD.adda_id THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='PETROL_PUMP_ADDA_OWNERSHIP_IMMUTABLE';
  END IF;
  RETURN NEW;
END
$function$;

CREATE FUNCTION public.ut_guard_diesel_petrol_pump_owner()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  source_adda uuid;
  pump_adda uuid;
BEGIN
  IF NEW.petrol_pump_id IS NULL THEN RETURN NEW; END IF;

  IF NEW.loading_id IS NOT NULL AND NEW.manual_voucher_id IS NULL THEN
    SELECT CASE
      WHEN loading.booking_id IS NOT NULL THEN booking.adda_id
      WHEN NEW.legacy_adda_id IS NOT NULL
       AND loading.vehicle_id=NEW.vehicle_id
       AND vehicle.adda_id=NEW.legacy_adda_id
       AND EXISTS (
         SELECT 1 FROM public.voucher_loadings link
         WHERE link.voucher_id=NEW.expense_id
           AND link.loading_id=NEW.loading_id
       )
       AND (SELECT pg_catalog.count(*) FROM public.cashbook_entries cashbook
            WHERE cashbook.loading_id=NEW.loading_id
              AND cashbook.vehicle_id=NEW.vehicle_id
              AND cashbook.adda_id=NEW.legacy_adda_id
              AND cashbook.reference_type='voucher'
              AND cashbook.reference_id=NEW.expense_id::text)=1
       THEN NEW.legacy_adda_id
      ELSE NULL::uuid
    END INTO source_adda
    FROM public.loadings loading
    LEFT JOIN public.bookings booking ON booking.id=loading.booking_id
    LEFT JOIN public.vehicles vehicle ON vehicle.id=NEW.vehicle_id
    WHERE loading.id=NEW.loading_id;
  ELSIF NEW.loading_id IS NULL AND NEW.manual_voucher_id IS NOT NULL THEN
    SELECT detail.adda_id INTO source_adda
    FROM public.manual_voucher_details detail
    WHERE detail.id=NEW.manual_voucher_id
      AND detail.voucher_id=NEW.expense_id
      AND detail.vehicle_id=NEW.vehicle_id;
  ELSE
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DIESEL_PETROL_PUMP_SOURCE_CONTEXT_UNSUPPORTED';
  END IF;

  SELECT pump.adda_id INTO pump_adda
  FROM public.petrol_pumps pump
  WHERE pump.id=NEW.petrol_pump_id;
  IF NOT FOUND OR pump_adda IS NULL OR source_adda IS NULL
     OR source_adda IS DISTINCT FROM pump_adda THEN
    RAISE EXCEPTION USING ERRCODE='23514',MESSAGE='DIESEL_PETROL_PUMP_ADDA_MISMATCH';
  END IF;
  RETURN NEW;
END
$function$;

DO $petrol_pump_tenant_helper_owners$
DECLARE
  pump_owner text;
BEGIN
  SELECT pg_catalog.pg_get_userbyid(relation_row.relowner)
  INTO pump_owner
  FROM pg_catalog.pg_class relation_row
  WHERE relation_row.oid='public.petrol_pumps'::pg_catalog.regclass;
  EXECUTE pg_catalog.format('ALTER FUNCTION public.ut_can_access_petrol_pump(uuid,boolean) OWNER TO %I',pump_owner);
  EXECUTE pg_catalog.format('ALTER FUNCTION public.ut_can_manage_petrol_pump_adda(uuid) OWNER TO %I',pump_owner);
  EXECUTE pg_catalog.format('ALTER FUNCTION public.ut_guard_petrol_pump_ownership() OWNER TO %I',pump_owner);
  EXECUTE pg_catalog.format(
    'ALTER FUNCTION public.ut_guard_diesel_petrol_pump_owner() OWNER TO %I',
    (SELECT pg_catalog.pg_get_userbyid(relation_row.relowner)
     FROM pg_catalog.pg_class relation_row
     WHERE relation_row.oid='public.diesel_entries'::pg_catalog.regclass)
  );
END
$petrol_pump_tenant_helper_owners$;

REVOKE ALL ON FUNCTION public.ut_can_access_petrol_pump(uuid,boolean) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.ut_can_manage_petrol_pump_adda(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.ut_guard_petrol_pump_ownership() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.ut_guard_diesel_petrol_pump_owner() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ut_can_access_petrol_pump(uuid,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ut_can_manage_petrol_pump_adda(uuid) TO authenticated;

DROP POLICY petrol_pumps_authenticated_shared_master_all ON public.petrol_pumps;
CREATE POLICY petrol_pumps_tenant_select
  ON public.petrol_pumps FOR SELECT TO authenticated
  USING (public.ut_can_access_petrol_pump(id,false));
CREATE POLICY petrol_pumps_tenant_insert
  ON public.petrol_pumps FOR INSERT TO authenticated
  WITH CHECK (adda_id IS NOT NULL AND public.ut_can_manage_petrol_pump_adda(adda_id));
CREATE POLICY petrol_pumps_tenant_update
  ON public.petrol_pumps FOR UPDATE TO authenticated
  USING (public.ut_can_access_petrol_pump(id,true))
  WITH CHECK (adda_id IS NOT NULL AND public.ut_can_manage_petrol_pump_adda(adda_id));
CREATE POLICY petrol_pumps_tenant_delete
  ON public.petrol_pumps FOR DELETE TO authenticated
  USING (public.ut_can_access_petrol_pump(id,true));

ALTER TABLE public.petrol_pumps ENABLE ROW LEVEL SECURITY;

CREATE TRIGGER petrol_pumps_ownership_guard
BEFORE INSERT OR UPDATE ON public.petrol_pumps
FOR EACH ROW EXECUTE FUNCTION public.ut_guard_petrol_pump_ownership();

CREATE TRIGGER diesel_entries_petrol_pump_owner_insert
BEFORE INSERT ON public.diesel_entries
FOR EACH ROW EXECUTE FUNCTION public.ut_guard_diesel_petrol_pump_owner();
CREATE TRIGGER diesel_entries_petrol_pump_owner_update
BEFORE UPDATE OF petrol_pump_id,loading_id,manual_voucher_id,expense_id,vehicle_id
ON public.diesel_entries
FOR EACH ROW EXECUTE FUNCTION public.ut_guard_diesel_petrol_pump_owner();

-- A tenant may read a Diesel source only when the related pump is also visible
-- to that tenant. This blocks legacy mismatched links without changing rows.
CREATE POLICY diesel_entries_petrol_pump_owner_select
  ON public.diesel_entries AS RESTRICTIVE
  FOR SELECT TO authenticated
  USING (
    petrol_pump_id IS NULL
    OR EXISTS (
      SELECT 1 FROM public.petrol_pumps pump
      WHERE pump.id=diesel_entries.petrol_pump_id
    )
  );

CREATE OR REPLACE FUNCTION public.ut_phase6b_can_read_petrol_pump_payment(p_petrol_pump_id uuid)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  actor_role text;
  actor_adda uuid;
  actor_active boolean;
  source_adda uuid;
BEGIN
  IF p_petrol_pump_id IS NULL OR auth.uid() IS NULL THEN RETURN false; END IF;
  SELECT profile.role,profile.adda_id,profile.is_active
  INTO actor_role,actor_adda,actor_active
  FROM public.profiles profile
  WHERE profile.id=auth.uid();
  IF NOT COALESCE(actor_active,false)
     OR actor_role NOT IN ('super_admin','adda_admin','operator') THEN
    RETURN false;
  END IF;
  IF actor_role='super_admin' THEN RETURN public.is_super_admin(); END IF;
  source_adda:=public.ut_diesel_pump_source_adda(p_petrol_pump_id);
  RETURN source_adda IS NOT NULL AND actor_adda IS NOT NULL
     AND actor_adda=source_adda;
END
$function$;

CREATE OR REPLACE FUNCTION public.ut_can_access_petrol_pump_payment_allocation(
  p_payment_id bigint,
  p_diesel_entry_id bigint
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  payment_pump_id uuid;
  diesel_pump_id uuid;
  source_adda uuid;
  actor_adda uuid;
  actor_role text;
  actor_active boolean;
BEGIN
  IF p_payment_id IS NULL OR p_diesel_entry_id IS NULL OR auth.uid() IS NULL THEN
    RETURN false;
  END IF;
  SELECT profile.role,profile.adda_id,profile.is_active
  INTO actor_role,actor_adda,actor_active
  FROM public.profiles profile
  WHERE profile.id=auth.uid();
  IF NOT COALESCE(actor_active,false)
     OR actor_role NOT IN ('super_admin','adda_admin','operator') THEN
    RETURN false;
  END IF;

  SELECT payment.petrol_pump_id,diesel.petrol_pump_id
  INTO payment_pump_id,diesel_pump_id
  FROM public.petrol_pump_payments payment
  JOIN public.diesel_entries diesel ON diesel.id=p_diesel_entry_id
  WHERE payment.id=p_payment_id;
  IF NOT FOUND OR payment_pump_id IS NULL
     OR payment_pump_id IS DISTINCT FROM diesel_pump_id THEN
    RETURN false;
  END IF;
  IF actor_role='super_admin' THEN RETURN public.is_super_admin(); END IF;
  source_adda:=public.ut_diesel_pump_source_adda(payment_pump_id);
  RETURN source_adda IS NOT NULL AND actor_adda IS NOT NULL
     AND source_adda=actor_adda;
END
$function$;

DO $petrol_pump_tenant_postconditions$
DECLARE
  expected_pump_count bigint;
  actual_pump_count bigint;
  resolver_oid oid:=pg_catalog.to_regprocedure('public.ut_diesel_pump_source_adda(uuid)');
  policy_count integer;
BEGIN
  SELECT pg_catalog.count(*) INTO expected_pump_count
  FROM pg_temp.petrol_pump_tenant_row_snapshot;
  SELECT pg_catalog.count(*) INTO actual_pump_count FROM public.petrol_pumps;
  IF expected_pump_count IS DISTINCT FROM actual_pump_count THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_PUMP_ROW_COUNT_CHANGED';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_temp.petrol_pump_tenant_row_snapshot before_row
    FULL JOIN public.petrol_pumps after_row ON after_row.id=before_row.id
    WHERE before_row.id IS NULL OR after_row.id IS NULL
       OR before_row.row_data IS DISTINCT FROM (pg_catalog.to_jsonb(after_row)-'adda_id')
  ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_NONOWNERSHIP_PUMP_FIELDS_CHANGED';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.petrol_pumps pump
    WHERE pump.adda_id IS NOT NULL
      AND public.ut_diesel_pump_source_adda(pump.id) IS DISTINCT FROM pump.adda_id
  ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_BACKFILL_CONSISTENCY_FAILED';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_index index_row
    JOIN pg_catalog.pg_class index_class ON index_class.oid=index_row.indexrelid
    WHERE index_row.indrelid='public.petrol_pumps'::pg_catalog.regclass
      AND index_class.relname='petrol_pumps_adda_pump_name_idx'
      AND index_row.indisvalid AND index_row.indisready AND NOT index_row.indisunique
      AND pg_catalog.pg_get_indexdef(index_row.indexrelid) ~* 'USING btree \(adda_id, pump_name, id\)'
  ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_INDEX_POSTCONDITION_FAILED';
  END IF;

  SELECT pg_catalog.count(*) INTO policy_count
  FROM pg_catalog.pg_policies policy
  WHERE policy.schemaname='public' AND policy.tablename='petrol_pumps';
  IF policy_count<>4
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pumps' AND policyname='petrol_pumps_tenant_select' AND cmd='SELECT' AND roles=ARRAY['authenticated']::name[] AND qual ILIKE '%ut_can_access_petrol_pump%')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pumps' AND policyname='petrol_pumps_tenant_insert' AND cmd='INSERT' AND roles=ARRAY['authenticated']::name[] AND with_check ILIKE '%ut_can_manage_petrol_pump_adda%')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pumps' AND policyname='petrol_pumps_tenant_update' AND cmd='UPDATE' AND roles=ARRAY['authenticated']::name[] AND qual ILIKE '%ut_can_access_petrol_pump%' AND with_check ILIKE '%ut_can_manage_petrol_pump_adda%')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname='public' AND tablename='petrol_pumps' AND policyname='petrol_pumps_tenant_delete' AND cmd='DELETE' AND roles=ARRAY['authenticated']::name[] AND qual ILIKE '%ut_can_access_petrol_pump%') THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_POLICY_POSTCONDITION_FAILED';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc routine
    WHERE routine.oid=resolver_oid AND routine.prosecdef
      AND routine.provolatile='s'
      AND EXISTS (SELECT 1 FROM pg_catalog.unnest(routine.proconfig) setting(value)
        WHERE pg_catalog.lower(pg_catalog.split_part(setting.value,'=',1))='search_path'
          AND pg_catalog.btrim(pg_catalog.substr(setting.value,pg_catalog.strpos(setting.value,'=')+1)) IN ('','""'))
      AND routine.prosrc ILIKE '%petrol_pumps%'
      AND routine.prosrc ILIKE '%diesel_entries%'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_trigger trigger_row
    WHERE trigger_row.tgrelid='public.petrol_pumps'::pg_catalog.regclass
      AND trigger_row.tgname='petrol_pumps_ownership_guard'
      AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled<>'D'
      AND pg_catalog.pg_get_triggerdef(trigger_row.oid) ILIKE '%ut_guard_petrol_pump_ownership%'
  ) OR (SELECT pg_catalog.count(*) FROM pg_catalog.pg_trigger trigger_row
       WHERE trigger_row.tgrelid='public.diesel_entries'::pg_catalog.regclass
         AND trigger_row.tgname IN ('diesel_entries_petrol_pump_owner_insert','diesel_entries_petrol_pump_owner_update')
         AND NOT trigger_row.tgisinternal AND trigger_row.tgenabled<>'D')<>2
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_policies policy
       WHERE policy.schemaname='public' AND policy.tablename='diesel_entries'
         AND policy.policyname='diesel_entries_petrol_pump_owner_select'
         AND policy.cmd='SELECT' AND policy.permissive='RESTRICTIVE'
         AND policy.roles=ARRAY['authenticated']::name[]
         AND policy.qual ILIKE '%petrol_pumps%'
     ) THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_RESOLVER_OR_TRIGGER_POSTCONDITION_FAILED';
  END IF;

  IF NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_class relation_row
       WHERE relation_row.oid='public.petrol_pumps'::pg_catalog.regclass
         AND relation_row.relrowsecurity AND NOT relation_row.relforcerowsecurity
     ) OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_class relation_row
       WHERE relation_row.oid='public.diesel_entries'::pg_catalog.regclass
         AND relation_row.relrowsecurity
     ) OR NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','SELECT')
     OR NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','INSERT')
     OR NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','UPDATE')
     OR NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','DELETE')
     OR pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','TRUNCATE')
     OR pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','REFERENCES')
     OR pg_catalog.has_table_privilege('authenticated','public.petrol_pumps','TRIGGER')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','SELECT')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','INSERT')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','UPDATE')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','DELETE')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','TRUNCATE')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','REFERENCES')
     OR pg_catalog.has_table_privilege('anon','public.petrol_pumps','TRIGGER')
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_class relation_row
       CROSS JOIN LATERAL pg_catalog.aclexplode(
         COALESCE(relation_row.relacl,pg_catalog.acldefault('r',relation_row.relowner))
       ) acl_row
       WHERE relation_row.oid='public.petrol_pumps'::pg_catalog.regclass
         AND acl_row.grantee=0
     )
     OR NOT pg_catalog.has_table_privilege('service_role','public.petrol_pumps','SELECT')
     OR NOT pg_catalog.has_table_privilege('service_role','public.petrol_pumps','INSERT')
     OR NOT pg_catalog.has_table_privilege('service_role','public.petrol_pumps','UPDATE')
     OR NOT pg_catalog.has_table_privilege('service_role','public.petrol_pumps','DELETE') THEN
    RAISE EXCEPTION 'PETROL_PUMP_TENANT_TABLE_GRANT_POSTCONDITION_FAILED';
  END IF;
END
$petrol_pump_tenant_postconditions$;

COMMIT;
