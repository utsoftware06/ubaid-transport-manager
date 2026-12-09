WITH duplicate_addas AS (
  SELECT
    shop.adda_id,
    count(*)::integer AS owned_store_count,
    jsonb_agg(
      jsonb_build_object(
        'oil_shop_id', shop.id,
        'shop_name', shop.shop_name,
        'is_active', shop.is_active
      ) ORDER BY shop.shop_name, shop.id
    ) AS stores
  FROM public.oil_shops AS shop
  WHERE shop.shop_type = 'adda_owned'
  GROUP BY shop.adda_id
  HAVING count(*) > 1
)
SELECT
  count(*)::integer AS duplicate_adda_count,
  coalesce(jsonb_agg(jsonb_build_object(
    'adda_id', duplicate_addas.adda_id,
    'owned_store_count', duplicate_addas.owned_store_count,
    'stores', duplicate_addas.stores
  ) ORDER BY duplicate_addas.adda_id), '[]'::jsonb) AS duplicate_configurations
FROM duplicate_addas;
