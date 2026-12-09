BEGIN;

DO $precondition$
BEGIN
  IF pg_catalog.to_regclass('public.addas') IS NULL
     OR pg_catalog.to_regclass('public.oil_shops') IS NULL THEN
    RAISE EXCEPTION USING
      ERRCODE = '55000',
      MESSAGE = 'OIL_OWNED_STORE_AUTO_PROVISION_REQUIRED_TABLE_MISSING';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_index AS index_row
    WHERE index_row.indexrelid = pg_catalog.to_regclass(
      'public.oil_shops_one_adda_owned_per_adda_uidx'
    )
      AND index_row.indrelid = pg_catalog.to_regclass('public.oil_shops')
      AND index_row.indisunique
      AND index_row.indisvalid
      AND index_row.indpred IS NOT NULL
  ) THEN
    RAISE EXCEPTION USING
      ERRCODE = '55000',
      MESSAGE = 'OIL_OWNED_STORE_AUTO_PROVISION_REQUIRES_202612020001_UNIQUE_INDEX';
  END IF;

  IF pg_catalog.to_regrole('anon') IS NULL
     OR pg_catalog.to_regrole('authenticated') IS NULL
     OR pg_catalog.to_regrole('service_role') IS NULL
     OR pg_catalog.to_regrole('postgres') IS NULL THEN
    RAISE EXCEPTION USING
      ERRCODE = '55000',
      MESSAGE = 'OIL_OWNED_STORE_AUTO_PROVISION_REQUIRED_ROLE_MISSING';
  END IF;
END;
$precondition$;

CREATE OR REPLACE FUNCTION public.ut_provision_default_owned_oil_store(
  p_adda_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
DECLARE
  v_shop_name text;
  v_suffix integer := 0;
BEGIN
  IF p_adda_id IS NULL
     OR NOT EXISTS (
       SELECT 1
       FROM public.addas AS adda
       WHERE adda.id = p_adda_id
     ) THEN
    RAISE EXCEPTION USING
      ERRCODE = '23503',
      MESSAGE = 'OIL_OWNED_STORE_AUTO_PROVISION_ADDA_NOT_FOUND';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.oil_shops AS shop
    WHERE shop.adda_id = p_adda_id
      AND shop.shop_type = 'adda_owned'
  ) THEN
    RETURN;
  END IF;

  LOOP
    v_shop_name := CASE
      WHEN v_suffix = 0 THEN 'Own Oil Store'
      ELSE pg_catalog.format('Own Oil Store (%s)', v_suffix)
    END;

    BEGIN
      INSERT INTO public.oil_shops (
        adda_id,
        shop_name,
        shop_type,
        opening_balance,
        is_active
      )
      VALUES (
        p_adda_id,
        v_shop_name,
        'adda_owned',
        0,
        true
      )
      ON CONFLICT (adda_id) WHERE (shop_type = 'adda_owned') DO NOTHING;

      RETURN;
    EXCEPTION
      WHEN unique_violation THEN
        IF EXISTS (
          SELECT 1
          FROM public.oil_shops AS shop
          WHERE shop.adda_id = p_adda_id
            AND shop.shop_type = 'adda_owned'
        ) THEN
          RETURN;
        END IF;

        -- The general per-Adda shop-name index may conflict with an existing
        -- external supplier named "Own Oil Store". Try the next readable name.
        v_suffix := v_suffix + 1;
    END;
  END LOOP;
END;
$function$;

ALTER FUNCTION public.ut_provision_default_owned_oil_store(uuid)
  OWNER TO postgres;
REVOKE ALL ON FUNCTION public.ut_provision_default_owned_oil_store(uuid)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.ut_adda_create_default_owned_oil_store()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
BEGIN
  PERFORM public.ut_provision_default_owned_oil_store(NEW.id);
  RETURN NEW;
END;
$function$;

ALTER FUNCTION public.ut_adda_create_default_owned_oil_store()
  OWNER TO postgres;
REVOKE ALL ON FUNCTION public.ut_adda_create_default_owned_oil_store()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS addas_create_default_owned_oil_store
  ON public.addas;
CREATE TRIGGER addas_create_default_owned_oil_store
  AFTER INSERT ON public.addas
  FOR EACH ROW
  EXECUTE FUNCTION public.ut_adda_create_default_owned_oil_store();

DO $backfill$
DECLARE
  adda_row record;
BEGIN
  FOR adda_row IN
    SELECT adda.id
    FROM public.addas AS adda
    ORDER BY adda.id
  LOOP
    PERFORM public.ut_provision_default_owned_oil_store(adda_row.id);
  END LOOP;
END;
$backfill$;

COMMIT;
