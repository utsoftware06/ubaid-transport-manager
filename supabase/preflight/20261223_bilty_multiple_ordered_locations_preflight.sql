-- Read-only preflight for 202612230001_bilty_multiple_ordered_locations.sql.
SELECT check_name, passed, evidence
FROM (
  SELECT 'base relations and authorization RPCs exist' AS check_name,
    pg_catalog.to_regclass('public.bookings') IS NOT NULL
    AND pg_catalog.to_regclass('public.addas') IS NOT NULL
    AND pg_catalog.to_regclass('public.pakistan_locations') IS NOT NULL
    AND pg_catalog.to_regclass('public.loadings') IS NOT NULL
    AND (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc AS procedure_row
         JOIN pg_catalog.pg_namespace AS namespace_row ON namespace_row.oid=procedure_row.pronamespace
         WHERE namespace_row.nspname='public' AND procedure_row.proname='save_bilty_with_items_v2'
           AND procedure_row.prorettype='uuid'::regtype)=1
    AND pg_catalog.to_regprocedure('public.ut_other_adda_authorize(uuid,boolean)') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.current_user_adda_id()') IS NOT NULL
    AND pg_catalog.to_regprocedure('public.is_super_admin()') IS NOT NULL AS passed,
    'Required existing Bilty, Loading, location and tenant authorization objects are present.' AS evidence
  UNION ALL
  SELECT 'legacy route columns have expected types',
    EXISTS (SELECT 1 FROM pg_catalog.pg_attribute WHERE attrelid=pg_catalog.to_regclass('public.bookings') AND attname='from_location_id' AND atttypid='uuid'::regtype AND NOT attisdropped)
    AND EXISTS (SELECT 1 FROM pg_catalog.pg_attribute WHERE attrelid=pg_catalog.to_regclass('public.bookings') AND attname='to_location_id' AND atttypid='uuid'::regtype AND NOT attisdropped)
    AND EXISTS (SELECT 1 FROM pg_catalog.pg_attribute WHERE attrelid=pg_catalog.to_regclass('public.bookings') AND attname='from_city' AND atttypid='text'::regtype AND NOT attisdropped)
    AND EXISTS (SELECT 1 FROM pg_catalog.pg_attribute WHERE attrelid=pg_catalog.to_regclass('public.bookings') AND attname='to_city' AND atttypid='text'::regtype AND NOT attisdropped)
    AND EXISTS (SELECT 1 FROM pg_catalog.pg_attribute WHERE attrelid=pg_catalog.to_regclass('public.bookings') AND attname='adda_id' AND atttypid='uuid'::regtype AND NOT attisdropped)
    AND EXISTS (SELECT 1 FROM pg_catalog.pg_attribute WHERE attrelid=pg_catalog.to_regclass('public.loadings') AND attname='booking_id' AND atttypid='uuid'::regtype AND NOT attisdropped)
    AND EXISTS (SELECT 1 FROM pg_catalog.pg_attribute WHERE attrelid=pg_catalog.to_regclass('public.loadings') AND attname='route' AND atttypid='text'::regtype AND NOT attisdropped)
    AND EXISTS (SELECT 1 FROM pg_catalog.pg_attribute WHERE attrelid=pg_catalog.to_regclass('public.pakistan_locations') AND attname='id' AND atttypid='uuid'::regtype AND NOT attisdropped)
    AND EXISTS (SELECT 1 FROM pg_catalog.pg_attribute WHERE attrelid=pg_catalog.to_regclass('public.pakistan_locations') AND attname='name' AND atttypid='text'::regtype AND NOT attisdropped)
    AND EXISTS (SELECT 1 FROM pg_catalog.pg_attribute WHERE attrelid=pg_catalog.to_regclass('public.pakistan_locations') AND attname='is_active' AND atttypid='boolean'::regtype AND NOT attisdropped),
    'Bookings and Loadings expose the expected compatibility route columns.'
  UNION ALL
  SELECT 'new relation is absent before migration',
    pg_catalog.to_regclass('public.bilty_location_stops') IS NULL,
    'No existing location-stop relation would be overwritten.'
  UNION ALL
  SELECT 'new RPC overload is absent before migration',
    pg_catalog.to_regprocedure('public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[])') IS NULL,
    'No existing location-save RPC would be replaced.'
) AS checks
ORDER BY check_name;
