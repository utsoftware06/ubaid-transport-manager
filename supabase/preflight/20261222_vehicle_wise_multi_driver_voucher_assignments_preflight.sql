-- Read-only preflight for the additive multi-driver Voucher migration.
WITH dependencies AS (
  SELECT required.schema_name,required.relation_name,required.column_name,
         relation_row.oid IS NOT NULL AS relation_present,
         attribute_row.attname IS NOT NULL AS column_present
  FROM (VALUES
    ('public','driver_vehicle_assignments','vehicle_id'),
    ('public','driver_vehicle_assignments','driver_id'),
    ('public','driver_vehicle_assignments','adda_id'),
    ('public','driver_vehicle_assignments','end_date'),
    ('public','loadings','id'),('public','loadings','booking_id'),('public','loadings','vehicle_id'),('public','loadings','driver_id'),
    ('public','bookings','id'),('public','bookings','adda_id'),
    ('public','addas','id'),
    ('public','vehicles','id'),('public','vehicles','adda_id'),
    ('public','drivers','id'),('public','drivers','adda_id'),
    ('public','manual_voucher_details','voucher_id'),('public','manual_voucher_details','adda_id'),
    ('public','manual_voucher_details','vehicle_id'),('public','manual_voucher_details','driver_id'),('public','manual_voucher_details','status'),
    ('public','expenses','id'),('public','expenses','voucher_source'),('public','expenses','archived_at'),
    ('public','expenses','loading_id'),('public','expenses','movement_group_id'),
    ('public','voucher_loadings','voucher_id'),('public','voucher_loadings','loading_id')
  ) AS required(schema_name,relation_name,column_name)
  LEFT JOIN pg_catalog.pg_class AS relation_row
    ON relation_row.oid=pg_catalog.to_regclass(required.schema_name||'.'||required.relation_name)
  LEFT JOIN pg_catalog.pg_attribute AS attribute_row
    ON attribute_row.attrelid=relation_row.oid AND attribute_row.attname=required.column_name
   AND attribute_row.attnum>0 AND NOT attribute_row.attisdropped
),
function_state AS (
  SELECT pg_catalog.to_regprocedure('public.ut_other_adda_authorize(uuid,boolean)') IS NOT NULL AS auth_helper_present,
         pg_catalog.to_regprocedure('public.ut_resolve_voucher_context(bigint)') IS NOT NULL AS voucher_context_resolver_present,
         pg_catalog.to_regprocedure('public.ut_resolve_loading_driver_selection_adda(bigint)') IS NOT NULL AS loading_context_helper_present,
         pg_catalog.to_regprocedure('public.sync_loading_driver_selections(bigint,uuid,uuid[])') IS NOT NULL AS loading_sync_present,
         pg_catalog.to_regprocedure('public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[])') IS NOT NULL AS manual_sync_present
),
ambiguous_loading AS (
  SELECT loading.id
  FROM public.loadings AS loading
  LEFT JOIN public.bookings AS booking ON booking.id=loading.booking_id
  LEFT JOIN public.vehicles AS vehicle ON vehicle.id=loading.vehicle_id
  LEFT JOIN public.drivers AS driver ON driver.id=loading.driver_id
  WHERE loading.driver_id IS NOT NULL
    AND (
      vehicle.id IS NULL OR vehicle.adda_id IS NULL
      OR NOT EXISTS (SELECT 1 FROM public.addas AS adda WHERE adda.id=vehicle.adda_id)
      OR (loading.booking_id IS NOT NULL AND
          (booking.id IS NULL OR booking.adda_id IS NULL OR vehicle.adda_id IS DISTINCT FROM booking.adda_id))
      OR driver.id IS NULL
      OR driver.adda_id IS DISTINCT FROM CASE
           WHEN loading.booking_id IS NULL THEN vehicle.adda_id ELSE booking.adda_id END
      OR EXISTS (
        SELECT 1
        FROM (
          SELECT voucher.id
          FROM public.expenses AS voucher
          WHERE voucher.loading_id=loading.id
          UNION
          SELECT voucher_loading.voucher_id
          FROM public.voucher_loadings AS voucher_loading
          WHERE voucher_loading.loading_id=loading.id
        ) AS linked_voucher
        JOIN public.expenses AS voucher ON voucher.id=linked_voucher.id
        CROSS JOIN LATERAL (
          SELECT pg_catalog.count(*)::integer AS context_count,
                 pg_catalog.bool_and(context.context_adda_id IS NOT DISTINCT FROM
                   CASE WHEN loading.booking_id IS NULL THEN vehicle.adda_id ELSE booking.adda_id END) AS context_matches
          FROM public.ut_resolve_voucher_context(voucher.id) AS context
        ) AS resolver
        CROSS JOIN LATERAL (
          SELECT pg_catalog.count(*)::integer AS source_loading_count,
                 pg_catalog.bool_and(source_loading.loading_id=loading.id) AS source_loadings_match,
                 pg_catalog.bool_and(
                   linked_loading.id IS NOT NULL
                   AND linked_vehicle.id IS NOT NULL
                   AND linked_vehicle.adda_id IS NOT NULL
                   AND EXISTS (
                     SELECT 1 FROM public.addas AS linked_adda
                     WHERE linked_adda.id=CASE WHEN linked_loading.booking_id IS NULL
                                               THEN linked_vehicle.adda_id ELSE linked_booking.adda_id END
                   )
                   AND (linked_loading.booking_id IS NULL OR
                        (linked_booking.id IS NOT NULL AND linked_booking.adda_id IS NOT NULL
                         AND linked_vehicle.adda_id IS NOT DISTINCT FROM linked_booking.adda_id))
                   AND (CASE WHEN linked_loading.booking_id IS NULL
                             THEN linked_vehicle.adda_id ELSE linked_booking.adda_id END)
                         IS NOT DISTINCT FROM
                       CASE WHEN loading.booking_id IS NULL THEN vehicle.adda_id ELSE booking.adda_id END
                   AND (linked_loading.driver_id IS NULL OR
                        (linked_driver.id IS NOT NULL
                         AND linked_driver.adda_id IS NOT DISTINCT FROM
                           CASE WHEN linked_loading.booking_id IS NULL
                                THEN linked_vehicle.adda_id ELSE linked_booking.adda_id END))
                 ) AS source_loadings_valid
          FROM (
            SELECT voucher.loading_id AS loading_id
            WHERE voucher.loading_id IS NOT NULL
            UNION
            SELECT voucher_loading.loading_id
            FROM public.voucher_loadings AS voucher_loading
            WHERE voucher_loading.voucher_id=voucher.id
          ) AS source_loading
          LEFT JOIN public.loadings AS linked_loading ON linked_loading.id=source_loading.loading_id
          LEFT JOIN public.vehicles AS linked_vehicle ON linked_vehicle.id=linked_loading.vehicle_id
          LEFT JOIN public.bookings AS linked_booking ON linked_booking.id=linked_loading.booking_id
          LEFT JOIN public.drivers AS linked_driver ON linked_driver.id=linked_loading.driver_id
        ) AS source_set
        WHERE NOT (
          (resolver.context_count=1 AND resolver.context_matches IS TRUE
           AND source_set.source_loadings_valid IS TRUE)
          OR (
            loading.booking_id IS NULL
            AND voucher.voucher_source IS NULL
            AND voucher.movement_group_id IS NULL
            AND voucher.loading_id=loading.id
            AND source_set.source_loading_count=1
            AND source_set.source_loadings_match IS TRUE
            AND source_set.source_loadings_valid IS TRUE
            AND NOT EXISTS (
              SELECT 1 FROM public.manual_voucher_details AS detail
              WHERE detail.voucher_id=voucher.id
            )
          )
        )
      )
    )
),
ambiguous_manual AS (
  SELECT detail.voucher_id
  FROM public.manual_voucher_details AS detail
  LEFT JOIN public.vehicles AS vehicle ON vehicle.id=detail.vehicle_id
  LEFT JOIN public.drivers AS driver ON driver.id=detail.driver_id
  WHERE detail.driver_id IS NOT NULL
    AND (vehicle.adda_id IS DISTINCT FROM detail.adda_id OR driver.adda_id IS DISTINCT FROM detail.adda_id)
)
SELECT check_name,pass,evidence FROM (
  SELECT 'base relations and required columns' AS check_name,
         pg_catalog.bool_and(relation_present AND column_present) AS pass,
         pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
           'relation',schema_name||'.'||relation_name,'column',column_name,
           'relation_present',relation_present,'column_present',column_present
         ) ORDER BY relation_name,column_name) AS evidence
  FROM dependencies
  UNION ALL
  SELECT 'authorization and canonical Voucher resolver present',auth_helper_present AND voucher_context_resolver_present,
         pg_catalog.jsonb_build_object('authorization_helper','public.ut_other_adda_authorize(uuid,boolean)',
           'voucher_context_resolver','public.ut_resolve_voucher_context(bigint)',
           'resolver_present',voucher_context_resolver_present)
  FROM function_state
  UNION ALL
  SELECT 'composite tenant foreign-key dependencies present',
         pg_catalog.to_regclass('public.drivers_id_adda_assignment_uidx') IS NOT NULL
         AND pg_catalog.to_regclass('public.vehicles_id_adda_assignment_uidx') IS NOT NULL
         AND EXISTS (
           SELECT 1 FROM pg_catalog.pg_constraint AS constraint_row
           WHERE constraint_row.conrelid='public.manual_voucher_details'::pg_catalog.regclass
             AND constraint_row.conname='manual_voucher_details_voucher_id_key'
             AND constraint_row.contype='u'
         ),
         pg_catalog.jsonb_build_object(
           'driver_composite_key',pg_catalog.to_regclass('public.drivers_id_adda_assignment_uidx') IS NOT NULL,
           'vehicle_composite_key',pg_catalog.to_regclass('public.vehicles_id_adda_assignment_uidx') IS NOT NULL,
           'manual_voucher_id_unique',EXISTS (
             SELECT 1 FROM pg_catalog.pg_constraint AS constraint_row
             WHERE constraint_row.conrelid='public.manual_voucher_details'::pg_catalog.regclass
               AND constraint_row.conname='manual_voucher_details_voucher_id_key'
               AND constraint_row.contype='u'
           )
         )
  FROM function_state
  UNION ALL
  SELECT 'migration not partially installed',
         pg_catalog.to_regclass('public.loading_driver_selections') IS NULL
         AND pg_catalog.to_regclass('public.manual_voucher_driver_selections') IS NULL
         AND NOT loading_context_helper_present AND NOT loading_sync_present AND NOT manual_sync_present,
         pg_catalog.jsonb_build_object(
           'loading_table_present',pg_catalog.to_regclass('public.loading_driver_selections') IS NOT NULL,
           'manual_table_present',pg_catalog.to_regclass('public.manual_voucher_driver_selections') IS NOT NULL,
           'loading_context_helper_present',loading_context_helper_present,
           'loading_rpc_present',loading_sync_present,'manual_rpc_present',manual_sync_present
         )
  FROM function_state
  UNION ALL
  SELECT 'existing primary drivers have verifiable same-Adda context',
         NOT EXISTS (SELECT 1 FROM ambiguous_loading)
         AND NOT EXISTS (SELECT 1 FROM ambiguous_manual),
         pg_catalog.jsonb_build_object(
           'ambiguous_loading_primary_count',(SELECT pg_catalog.count(*) FROM ambiguous_loading),
           'ambiguous_manual_primary_count',(SELECT pg_catalog.count(*) FROM ambiguous_manual)
         )
) AS checks;
