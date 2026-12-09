BEGIN;

DO $migration$
BEGIN
  IF pg_catalog.to_regclass('public.oil_shops') IS NULL THEN
    RAISE EXCEPTION 'OIL_OWNED_STORE_MIGRATION_REQUIRES_PUBLIC_OIL_SHOPS';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.oil_shops AS shop
    WHERE shop.shop_type = 'adda_owned'
    GROUP BY shop.adda_id
    HAVING count(*) > 1
  ) THEN
    RAISE EXCEPTION 'OIL_OWNED_STORE_DUPLICATES_EXIST_RUN_20261202_PREFLIGHT';
  END IF;
END;
$migration$;

CREATE UNIQUE INDEX oil_shops_one_adda_owned_per_adda_uidx
  ON public.oil_shops (adda_id)
  WHERE shop_type = 'adda_owned';

COMMIT;
