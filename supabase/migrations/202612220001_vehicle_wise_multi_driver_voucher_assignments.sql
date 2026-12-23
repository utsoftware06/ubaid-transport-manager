BEGIN;

DO $preflight$
BEGIN
  IF pg_catalog.to_regclass('public.driver_vehicle_assignments') IS NULL
     OR pg_catalog.to_regclass('public.loadings') IS NULL
     OR pg_catalog.to_regclass('public.bookings') IS NULL
     OR pg_catalog.to_regclass('public.vehicles') IS NULL
     OR pg_catalog.to_regclass('public.drivers') IS NULL
     OR pg_catalog.to_regclass('public.addas') IS NULL
     OR pg_catalog.to_regclass('public.manual_voucher_details') IS NULL
     OR pg_catalog.to_regclass('public.expenses') IS NULL
     OR pg_catalog.to_regclass('public.voucher_loadings') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_other_adda_authorize(uuid,boolean)') IS NULL
     OR pg_catalog.to_regprocedure('public.ut_resolve_voucher_context(bigint)') IS NULL THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_ASSIGNMENT_BASE_DEPENDENCY_MISSING';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM (VALUES
      ('public.driver_vehicle_assignments','vehicle_id'),
      ('public.driver_vehicle_assignments','driver_id'),
      ('public.driver_vehicle_assignments','adda_id'),
      ('public.driver_vehicle_assignments','end_date'),
      ('public.loadings','id'),('public.loadings','booking_id'),
      ('public.loadings','vehicle_id'),('public.loadings','driver_id'),
      ('public.bookings','id'),('public.bookings','adda_id'),
      ('public.addas','id'),
      ('public.vehicles','id'),('public.vehicles','adda_id'),
      ('public.drivers','id'),('public.drivers','adda_id'),
      ('public.manual_voucher_details','voucher_id'),('public.manual_voucher_details','adda_id'),
      ('public.manual_voucher_details','vehicle_id'),('public.manual_voucher_details','driver_id'),
      ('public.manual_voucher_details','status'),('public.expenses','id'),
      ('public.expenses','voucher_source'),('public.expenses','archived_at'),
      ('public.expenses','loading_id'),('public.expenses','movement_group_id'),
      ('public.voucher_loadings','voucher_id'),('public.voucher_loadings','loading_id')
    ) AS required_columns(relation_name,column_name)
    WHERE NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_attribute AS attribute_row
      WHERE attribute_row.attrelid=required_columns.relation_name::pg_catalog.regclass
        AND attribute_row.attname=required_columns.column_name
        AND attribute_row.attnum>0 AND NOT attribute_row.attisdropped
    )
  ) THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_ASSIGNMENT_REQUIRED_COLUMN_MISSING';
  END IF;

  IF pg_catalog.to_regclass('public.drivers_id_adda_assignment_uidx') IS NULL
     OR pg_catalog.to_regclass('public.vehicles_id_adda_assignment_uidx') IS NULL
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_constraint AS constraint_row
       WHERE constraint_row.conrelid='public.manual_voucher_details'::pg_catalog.regclass
         AND constraint_row.conname='manual_voucher_details_voucher_id_key'
         AND constraint_row.contype='u'
     ) THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_ASSIGNMENT_COMPOSITE_KEY_DEPENDENCY_MISSING';
  END IF;

  IF pg_catalog.to_regprocedure('public.ut_resolve_loading_driver_selection_adda(bigint)') IS NOT NULL
     OR pg_catalog.to_regclass('public.loading_driver_selections') IS NOT NULL
     OR pg_catalog.to_regclass('public.manual_voucher_driver_selections') IS NOT NULL
     OR pg_catalog.to_regprocedure('public.sync_loading_driver_selections(bigint,uuid,uuid[])') IS NOT NULL
     OR pg_catalog.to_regprocedure('public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[])') IS NOT NULL THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_ASSIGNMENT_PARTIAL_OR_ALREADY_INSTALLED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.loadings AS loading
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
             WHEN loading.booking_id IS NULL THEN vehicle.adda_id
             ELSE booking.adda_id
           END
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
  ) OR EXISTS (
    SELECT 1 FROM public.manual_voucher_details AS detail
    LEFT JOIN public.vehicles AS vehicle ON vehicle.id=detail.vehicle_id
    LEFT JOIN public.drivers AS driver ON driver.id=detail.driver_id
    WHERE detail.driver_id IS NOT NULL
      AND (vehicle.adda_id IS DISTINCT FROM detail.adda_id OR driver.adda_id IS DISTINCT FROM detail.adda_id)
  ) THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_SELECTION_LEGACY_TENANT_CONTEXT_AMBIGUOUS';
  END IF;
END
$preflight$;

CREATE TABLE public.loading_driver_selections (
  loading_id bigint NOT NULL REFERENCES public.loadings(id) ON DELETE CASCADE,
  adda_id uuid NOT NULL REFERENCES public.addas(id) ON DELETE RESTRICT,
  driver_id uuid NOT NULL,
  position smallint NOT NULL CHECK (position BETWEEN 1 AND 100),
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT loading_driver_selections_pk PRIMARY KEY (loading_id,driver_id),
  CONSTRAINT loading_driver_selections_position_uq UNIQUE (loading_id,position),
  CONSTRAINT loading_driver_selections_driver_adda_fk
    FOREIGN KEY (driver_id,adda_id) REFERENCES public.drivers(id,adda_id) ON DELETE RESTRICT
);

CREATE TABLE public.manual_voucher_driver_selections (
  voucher_id bigint NOT NULL REFERENCES public.manual_voucher_details(voucher_id) ON DELETE CASCADE,
  adda_id uuid NOT NULL REFERENCES public.addas(id) ON DELETE RESTRICT,
  driver_id uuid NOT NULL,
  position smallint NOT NULL CHECK (position BETWEEN 1 AND 100),
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  CONSTRAINT manual_voucher_driver_selections_pk PRIMARY KEY (voucher_id,driver_id),
  CONSTRAINT manual_voucher_driver_selections_position_uq UNIQUE (voucher_id,position),
  CONSTRAINT manual_voucher_driver_selections_driver_adda_fk
    FOREIGN KEY (driver_id,adda_id) REFERENCES public.drivers(id,adda_id) ON DELETE RESTRICT
);

CREATE INDEX loading_driver_selections_adda_driver_idx
  ON public.loading_driver_selections(adda_id,driver_id,loading_id);
CREATE INDEX manual_voucher_driver_selections_adda_driver_idx
  ON public.manual_voucher_driver_selections(adda_id,driver_id,voucher_id);

-- This resolver is deliberately scoped to Loading driver-selection writes.
-- It accepts a bookingless Loading only when the vehicle and primary driver
-- prove the same non-null Adda, and permits the legacy NULL-source Voucher
-- fallback only when that Voucher uniquely references this verified Loading.
CREATE FUNCTION public.ut_resolve_loading_driver_selection_adda(p_loading_id bigint)
RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  source_row record;
  voucher_row record;
  resolver_context_count integer;
  resolver_context_matches boolean;
  source_loading_count integer;
  source_loadings_match boolean;
  source_loadings_valid boolean;
BEGIN
  IF p_loading_id IS NULL THEN RETURN NULL; END IF;

  SELECT loading.id,loading.booking_id,loading.vehicle_id,loading.driver_id,
         booking.id AS booking_row_id,booking.adda_id AS booking_adda_id,
         vehicle.id AS vehicle_row_id,vehicle.adda_id AS vehicle_adda_id,
         driver.id AS driver_row_id,driver.adda_id AS driver_adda_id,
         CASE WHEN loading.booking_id IS NULL THEN vehicle.adda_id ELSE booking.adda_id END AS effective_adda_id
  INTO source_row
  FROM public.loadings AS loading
  LEFT JOIN public.bookings AS booking ON booking.id=loading.booking_id
  LEFT JOIN public.vehicles AS vehicle ON vehicle.id=loading.vehicle_id
  LEFT JOIN public.drivers AS driver ON driver.id=loading.driver_id
  WHERE loading.id=p_loading_id;
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF source_row.vehicle_row_id IS NULL
     OR source_row.vehicle_adda_id IS NULL
     OR NOT EXISTS (SELECT 1 FROM public.addas AS adda WHERE adda.id=source_row.vehicle_adda_id)
     OR (source_row.booking_id IS NOT NULL AND
         (source_row.booking_row_id IS NULL OR source_row.booking_adda_id IS NULL
          OR source_row.vehicle_adda_id IS DISTINCT FROM source_row.booking_adda_id))
     OR (source_row.driver_id IS NOT NULL AND
         (source_row.driver_row_id IS NULL OR source_row.driver_adda_id IS DISTINCT FROM source_row.effective_adda_id)) THEN
    RETURN NULL;
  END IF;

  FOR voucher_row IN
    SELECT voucher.id,voucher.loading_id,voucher.voucher_source,voucher.movement_group_id
    FROM public.expenses AS voucher
    WHERE voucher.loading_id=p_loading_id
    UNION
    SELECT voucher.id,voucher.loading_id,voucher.voucher_source,voucher.movement_group_id
    FROM public.voucher_loadings AS voucher_loading
    JOIN public.expenses AS voucher ON voucher.id=voucher_loading.voucher_id
    WHERE voucher_loading.loading_id=p_loading_id
  LOOP
    -- Validate every unique Loading linked to the Voucher, not only the
    -- primary Loading. The canonical resolver does not prove ownership for
    -- every linked Loading driver's Adda.
    SELECT pg_catalog.count(*)::integer,
           pg_catalog.bool_and(source_loading.loading_id=p_loading_id),
           pg_catalog.bool_and(
             linked_loading.id IS NOT NULL
             AND linked_vehicle.id IS NOT NULL
             AND linked_vehicle.adda_id IS NOT NULL
             AND EXISTS (
               SELECT 1 FROM public.addas AS adda
               WHERE adda.id=CASE WHEN linked_loading.booking_id IS NULL
                                  THEN linked_vehicle.adda_id ELSE linked_booking.adda_id END
             )
             AND (linked_loading.booking_id IS NULL OR
                  (linked_booking.id IS NOT NULL
                   AND linked_booking.adda_id IS NOT NULL
                   AND linked_vehicle.adda_id IS NOT DISTINCT FROM linked_booking.adda_id))
             AND (CASE WHEN linked_loading.booking_id IS NULL
                       THEN linked_vehicle.adda_id ELSE linked_booking.adda_id END)
                   IS NOT DISTINCT FROM source_row.effective_adda_id
             AND (linked_loading.driver_id IS NULL OR
                  (linked_driver.id IS NOT NULL
                   AND linked_driver.adda_id IS NOT DISTINCT FROM
                       CASE WHEN linked_loading.booking_id IS NULL
                            THEN linked_vehicle.adda_id ELSE linked_booking.adda_id END))
           )
    INTO source_loading_count,source_loadings_match,source_loadings_valid
    FROM (
      SELECT voucher_row.loading_id AS loading_id
      WHERE voucher_row.loading_id IS NOT NULL
      UNION
      SELECT voucher_loading.loading_id
      FROM public.voucher_loadings AS voucher_loading
      WHERE voucher_loading.voucher_id=voucher_row.id
    ) AS source_loading
    LEFT JOIN public.loadings AS linked_loading ON linked_loading.id=source_loading.loading_id
    LEFT JOIN public.vehicles AS linked_vehicle ON linked_vehicle.id=linked_loading.vehicle_id
    LEFT JOIN public.bookings AS linked_booking ON linked_booking.id=linked_loading.booking_id
    LEFT JOIN public.drivers AS linked_driver ON linked_driver.id=linked_loading.driver_id;
    IF source_loading_count=0 OR source_loadings_valid IS DISTINCT FROM true THEN RETURN NULL; END IF;

    SELECT pg_catalog.count(*)::integer,
           pg_catalog.bool_and(context.context_adda_id IS NOT DISTINCT FROM source_row.effective_adda_id)
    INTO resolver_context_count,resolver_context_matches
    FROM public.ut_resolve_voucher_context(voucher_row.id) AS context;
    IF resolver_context_count=1 AND resolver_context_matches IS TRUE
       AND source_loadings_valid IS TRUE THEN
      CONTINUE;
    END IF;
    IF resolver_context_count<>0 THEN RETURN NULL; END IF;

    IF source_row.booking_id IS NOT NULL
       OR voucher_row.voucher_source IS NOT NULL
       OR voucher_row.movement_group_id IS NOT NULL
       OR voucher_row.loading_id IS DISTINCT FROM p_loading_id
       OR source_loading_count<>1
       OR source_loadings_match IS DISTINCT FROM true
       OR EXISTS (
         SELECT 1 FROM public.manual_voucher_details AS detail
         WHERE detail.voucher_id=voucher_row.id
       ) THEN
      RETURN NULL;
    END IF;
  END LOOP;

  RETURN source_row.effective_adda_id;
END
$function$;

-- Preserve the existing singular driver_id as the primary-driver compatibility
-- value, while safely backfilling the same reliably tenant-resolved selections.
INSERT INTO public.loading_driver_selections(loading_id,adda_id,driver_id,position)
SELECT loading.id,source_context.adda_id,loading.driver_id,1
FROM public.loadings AS loading
CROSS JOIN LATERAL (
  SELECT public.ut_resolve_loading_driver_selection_adda(loading.id) AS adda_id
) AS source_context
WHERE loading.driver_id IS NOT NULL AND source_context.adda_id IS NOT NULL
ON CONFLICT (loading_id,driver_id) DO NOTHING;

INSERT INTO public.manual_voucher_driver_selections(voucher_id,adda_id,driver_id,position)
SELECT detail.voucher_id,detail.adda_id,detail.driver_id,1
FROM public.manual_voucher_details AS detail
JOIN public.vehicles AS vehicle ON vehicle.id=detail.vehicle_id AND vehicle.adda_id=detail.adda_id
JOIN public.drivers AS driver ON driver.id=detail.driver_id AND driver.adda_id=detail.adda_id
WHERE detail.driver_id IS NOT NULL
ON CONFLICT (voucher_id,driver_id) DO NOTHING;

ALTER TABLE public.loading_driver_selections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.manual_voucher_driver_selections ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.loading_driver_selections,public.manual_voucher_driver_selections FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON TABLE public.loading_driver_selections,public.manual_voucher_driver_selections TO authenticated,service_role;

CREATE POLICY loading_driver_selections_tenant_select
ON public.loading_driver_selections FOR SELECT TO authenticated
USING (public.is_super_admin() OR adda_id=public.current_user_adda_id());

CREATE POLICY manual_voucher_driver_selections_tenant_select
ON public.manual_voucher_driver_selections FOR SELECT TO authenticated
USING (public.is_super_admin() OR adda_id=public.current_user_adda_id());

CREATE FUNCTION public.ut_guard_loading_driver_selection()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  source_adda_id uuid;
BEGIN
  source_adda_id:=public.ut_resolve_loading_driver_selection_adda(NEW.loading_id);
  IF source_adda_id IS NULL OR source_adda_id IS DISTINCT FROM NEW.adda_id
     OR NOT EXISTS (SELECT 1 FROM public.drivers AS driver WHERE driver.id=NEW.driver_id AND driver.adda_id=NEW.adda_id) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='LOADING_DRIVER_SELECTION_TENANT_OR_SOURCE_MISMATCH';
  END IF;
  RETURN NEW;
END
$function$;

CREATE TRIGGER loading_driver_selections_tenant_guard
BEFORE INSERT OR UPDATE ON public.loading_driver_selections
FOR EACH ROW EXECUTE FUNCTION public.ut_guard_loading_driver_selection();

CREATE FUNCTION public.ut_guard_manual_voucher_driver_selection()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  source_adda_id uuid;
  source_vehicle_id uuid;
  source_status text;
  source_type text;
  source_archived_at timestamptz;
BEGIN
  SELECT detail.adda_id,detail.vehicle_id,detail.status,voucher.voucher_source,voucher.archived_at
    INTO source_adda_id,source_vehicle_id,source_status,source_type,source_archived_at
  FROM public.manual_voucher_details AS detail
  JOIN public.expenses AS voucher ON voucher.id=detail.voucher_id
  JOIN public.vehicles AS vehicle ON vehicle.id=detail.vehicle_id AND vehicle.adda_id=detail.adda_id
  WHERE detail.voucher_id=NEW.voucher_id
  FOR KEY SHARE OF detail,voucher,vehicle;
  IF NOT FOUND OR source_type IS DISTINCT FROM 'manual' OR source_archived_at IS NOT NULL
     OR source_status IS DISTINCT FROM 'draft' OR source_adda_id IS DISTINCT FROM NEW.adda_id
     OR NOT EXISTS (SELECT 1 FROM public.drivers AS driver WHERE driver.id=NEW.driver_id AND driver.adda_id=NEW.adda_id) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_DRIVER_SELECTION_TENANT_OR_SOURCE_MISMATCH';
  END IF;
  RETURN NEW;
END
$function$;

CREATE TRIGGER manual_voucher_driver_selections_tenant_guard
BEFORE INSERT OR UPDATE ON public.manual_voucher_driver_selections
FOR EACH ROW EXECUTE FUNCTION public.ut_guard_manual_voucher_driver_selection();

CREATE FUNCTION public.sync_loading_driver_selections(
  p_loading_id bigint,
  p_adda_id uuid,
  p_driver_ids uuid[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  authorized_adda_id uuid;
  source_adda_id uuid;
  source_vehicle_id uuid;
BEGIN
  authorized_adda_id:=public.ut_other_adda_authorize(p_adda_id,false);
  IF p_loading_id IS NULL OR p_adda_id IS NULL OR authorized_adda_id IS DISTINCT FROM p_adda_id THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='LOADING_DRIVER_SELECTION_CONTEXT_INVALID';
  END IF;
  IF p_driver_ids IS NULL OR pg_catalog.cardinality(p_driver_ids)<1 OR pg_catalog.cardinality(p_driver_ids)>100
     OR EXISTS (SELECT 1 FROM pg_catalog.unnest(p_driver_ids) AS selected(driver_id) WHERE selected.driver_id IS NULL)
     OR (SELECT pg_catalog.count(DISTINCT selected.driver_id) FROM pg_catalog.unnest(p_driver_ids) AS selected(driver_id))<>pg_catalog.cardinality(p_driver_ids) THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='LOADING_DRIVER_SELECTION_LIST_INVALID';
  END IF;

  SELECT loading.vehicle_id INTO source_vehicle_id
  FROM public.loadings AS loading
  WHERE loading.id=p_loading_id
  FOR UPDATE OF loading;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='LOADING_DRIVER_SELECTION_SOURCE_NOT_AUTHORIZED';
  END IF;
  source_adda_id:=public.ut_resolve_loading_driver_selection_adda(p_loading_id);
  IF source_adda_id IS NULL OR source_adda_id IS DISTINCT FROM authorized_adda_id THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='LOADING_DRIVER_SELECTION_SOURCE_NOT_AUTHORIZED';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_catalog.unnest(p_driver_ids) AS selected(driver_id)
    WHERE NOT EXISTS (SELECT 1 FROM public.drivers AS driver WHERE driver.id=selected.driver_id AND driver.adda_id=source_adda_id)
  ) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='LOADING_DRIVER_SELECTION_DRIVER_ADDA_MISMATCH';
  END IF;

  UPDATE public.loadings AS loading
  SET driver_id=p_driver_ids[1]
  WHERE loading.id=p_loading_id AND loading.driver_id IS DISTINCT FROM p_driver_ids[1];
  DELETE FROM public.loading_driver_selections AS selection_row WHERE selection_row.loading_id=p_loading_id;
  INSERT INTO public.loading_driver_selections(loading_id,adda_id,driver_id,position)
  SELECT p_loading_id,source_adda_id,selected.driver_id,selected.ordinality::smallint
  FROM pg_catalog.unnest(p_driver_ids) WITH ORDINALITY AS selected(driver_id,ordinality);
END
$function$;

CREATE FUNCTION public.sync_manual_voucher_driver_selections(
  p_voucher_id bigint,
  p_adda_id uuid,
  p_driver_ids uuid[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  authorized_adda_id uuid;
  source_adda_id uuid;
  source_vehicle_id uuid;
  source_status text;
  source_type text;
  source_archived_at timestamptz;
BEGIN
  authorized_adda_id:=public.ut_other_adda_authorize(p_adda_id,false);
  IF p_voucher_id IS NULL OR p_adda_id IS NULL OR authorized_adda_id IS DISTINCT FROM p_adda_id THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_DRIVER_SELECTION_CONTEXT_INVALID';
  END IF;
  IF p_driver_ids IS NULL OR pg_catalog.cardinality(p_driver_ids)>100
     OR EXISTS (SELECT 1 FROM pg_catalog.unnest(p_driver_ids) AS selected(driver_id) WHERE selected.driver_id IS NULL)
     OR (SELECT pg_catalog.count(DISTINCT selected.driver_id) FROM pg_catalog.unnest(p_driver_ids) AS selected(driver_id))<>pg_catalog.cardinality(p_driver_ids) THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='MANUAL_VOUCHER_DRIVER_SELECTION_LIST_INVALID';
  END IF;

  SELECT detail.adda_id,detail.vehicle_id,detail.status,voucher.voucher_source,voucher.archived_at
    INTO source_adda_id,source_vehicle_id,source_status,source_type,source_archived_at
  FROM public.manual_voucher_details AS detail
  JOIN public.expenses AS voucher ON voucher.id=detail.voucher_id
  JOIN public.vehicles AS vehicle ON vehicle.id=detail.vehicle_id AND vehicle.adda_id=detail.adda_id
  WHERE detail.voucher_id=p_voucher_id
  FOR UPDATE OF detail,voucher;
  IF NOT FOUND OR source_type IS DISTINCT FROM 'manual' OR source_archived_at IS NOT NULL
     OR source_status IS DISTINCT FROM 'draft' OR source_adda_id IS DISTINCT FROM authorized_adda_id
     OR voucher.loading_id IS NOT NULL OR voucher.movement_group_id IS NOT NULL THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_DRIVER_SELECTION_SOURCE_NOT_AUTHORIZED';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_catalog.unnest(p_driver_ids) AS selected(driver_id)
    WHERE NOT EXISTS (SELECT 1 FROM public.drivers AS driver WHERE driver.id=selected.driver_id AND driver.adda_id=source_adda_id)
  ) THEN
    RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='MANUAL_VOUCHER_DRIVER_SELECTION_DRIVER_ADDA_MISMATCH';
  END IF;

  PERFORM pg_catalog.set_config('ut.manual_voucher_sync','on',true);
  PERFORM pg_catalog.set_config('ut.manual_voucher_adda_id',source_adda_id::text,true);
  PERFORM pg_catalog.set_config('ut.manual_voucher_vehicle_id',source_vehicle_id::text,true);
  UPDATE public.manual_voucher_details AS detail
  SET driver_id=p_driver_ids[1],updated_at=pg_catalog.now()
  WHERE detail.voucher_id=p_voucher_id AND detail.status='draft';
  DELETE FROM public.manual_voucher_driver_selections AS selection_row WHERE selection_row.voucher_id=p_voucher_id;
  INSERT INTO public.manual_voucher_driver_selections(voucher_id,adda_id,driver_id,position)
  SELECT p_voucher_id,source_adda_id,selected.driver_id,selected.ordinality::smallint
  FROM pg_catalog.unnest(p_driver_ids) WITH ORDINALITY AS selected(driver_id,ordinality);
END
$function$;

ALTER TABLE public.loading_driver_selections OWNER TO postgres;
ALTER TABLE public.manual_voucher_driver_selections OWNER TO postgres;
ALTER FUNCTION public.ut_resolve_loading_driver_selection_adda(bigint) OWNER TO postgres;
ALTER FUNCTION public.ut_guard_loading_driver_selection() OWNER TO postgres;
ALTER FUNCTION public.ut_guard_manual_voucher_driver_selection() OWNER TO postgres;
ALTER FUNCTION public.sync_loading_driver_selections(bigint,uuid,uuid[]) OWNER TO postgres;
ALTER FUNCTION public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[]) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.ut_guard_loading_driver_selection(),
  public.ut_resolve_loading_driver_selection_adda(bigint),
  public.ut_guard_manual_voucher_driver_selection(),
  public.sync_loading_driver_selections(bigint,uuid,uuid[]),
  public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[])
FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sync_loading_driver_selections(bigint,uuid,uuid[]),
  public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[])
TO authenticated,service_role;

DO $postcondition$
DECLARE
  loading_rpc regprocedure:=pg_catalog.to_regprocedure('public.sync_loading_driver_selections(bigint,uuid,uuid[])');
  manual_rpc regprocedure:=pg_catalog.to_regprocedure('public.sync_manual_voucher_driver_selections(bigint,uuid,uuid[])');
  loading_context_helper regprocedure:=pg_catalog.to_regprocedure('public.ut_resolve_loading_driver_selection_adda(bigint)');
BEGIN
  IF pg_catalog.to_regclass('public.loading_driver_selections') IS NULL
     OR pg_catalog.to_regclass('public.manual_voucher_driver_selections') IS NULL
     OR NOT (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid='public.loading_driver_selections'::pg_catalog.regclass)
     OR NOT (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid='public.manual_voucher_driver_selections'::pg_catalog.regclass)
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.pg_policy WHERE polrelid='public.loading_driver_selections'::pg_catalog.regclass AND polname='loading_driver_selections_tenant_select')<>1
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.pg_policy WHERE polrelid='public.manual_voucher_driver_selections'::pg_catalog.regclass AND polname='manual_voucher_driver_selections_tenant_select')<>1 THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_ASSIGNMENT_TABLE_RLS_POSTCONDITION_FAILED';
  END IF;
  IF (SELECT pg_catalog.count(*) FROM pg_catalog.pg_trigger WHERE tgrelid='public.loading_driver_selections'::pg_catalog.regclass AND tgname='loading_driver_selections_tenant_guard' AND tgenabled='O' AND NOT tgisinternal)<>1
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.pg_trigger WHERE tgrelid='public.manual_voucher_driver_selections'::pg_catalog.regclass AND tgname='manual_voucher_driver_selections_tenant_guard' AND tgenabled='O' AND NOT tgisinternal)<>1 THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_ASSIGNMENT_GUARD_POSTCONDITION_FAILED';
  END IF;
  IF loading_rpc IS NULL OR manual_rpc IS NULL OR loading_context_helper IS NULL
     OR (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid=loading_rpc) IS DISTINCT FROM true
     OR (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid=manual_rpc) IS DISTINCT FROM true
     OR (SELECT proowner FROM pg_catalog.pg_proc WHERE oid=loading_rpc) IS DISTINCT FROM 'postgres'::pg_catalog.regrole
     OR (SELECT proowner FROM pg_catalog.pg_proc WHERE oid=manual_rpc) IS DISTINCT FROM 'postgres'::pg_catalog.regrole
     OR NOT (SELECT proconfig @> ARRAY['search_path=""'] FROM pg_catalog.pg_proc WHERE oid=loading_rpc)
     OR NOT (SELECT proconfig @> ARRAY['search_path=""'] FROM pg_catalog.pg_proc WHERE oid=manual_rpc)
     OR NOT (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid='public.ut_guard_loading_driver_selection()'::pg_catalog.regprocedure)
     OR NOT (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid='public.ut_guard_manual_voucher_driver_selection()'::pg_catalog.regprocedure)
     OR (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid=loading_context_helper) IS DISTINCT FROM true
     OR (SELECT provolatile FROM pg_catalog.pg_proc WHERE oid=loading_context_helper) IS DISTINCT FROM 's'
     OR (SELECT proowner FROM pg_catalog.pg_proc WHERE oid=loading_context_helper) IS DISTINCT FROM 'postgres'::pg_catalog.regrole
     OR NOT (SELECT proconfig @> ARRAY['search_path=""'] FROM pg_catalog.pg_proc WHERE oid=loading_context_helper)
     OR (SELECT proowner FROM pg_catalog.pg_proc WHERE oid='public.ut_guard_loading_driver_selection()'::pg_catalog.regprocedure) IS DISTINCT FROM 'postgres'::pg_catalog.regrole
     OR (SELECT proowner FROM pg_catalog.pg_proc WHERE oid='public.ut_guard_manual_voucher_driver_selection()'::pg_catalog.regprocedure) IS DISTINCT FROM 'postgres'::pg_catalog.regrole
     OR NOT (SELECT proconfig @> ARRAY['search_path=""'] FROM pg_catalog.pg_proc WHERE oid='public.ut_guard_loading_driver_selection()'::pg_catalog.regprocedure)
     OR NOT (SELECT proconfig @> ARRAY['search_path=""'] FROM pg_catalog.pg_proc WHERE oid='public.ut_guard_manual_voucher_driver_selection()'::pg_catalog.regprocedure) THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_ASSIGNMENT_RPC_SECURITY_POSTCONDITION_FAILED';
  END IF;
  IF EXISTS (
       SELECT 1 FROM public.loadings AS loading
       WHERE loading.driver_id IS NOT NULL AND NOT EXISTS (
         SELECT 1 FROM public.loading_driver_selections AS selection_row
         WHERE selection_row.loading_id=loading.id AND selection_row.driver_id=loading.driver_id AND selection_row.position=1
       )
     ) OR EXISTS (
       SELECT 1 FROM public.manual_voucher_details AS detail
       WHERE detail.driver_id IS NOT NULL AND NOT EXISTS (
         SELECT 1 FROM public.manual_voucher_driver_selections AS selection_row
         WHERE selection_row.voucher_id=detail.voucher_id AND selection_row.driver_id=detail.driver_id AND selection_row.position=1
       )
     ) THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_ASSIGNMENT_BACKFILL_POSTCONDITION_FAILED';
  END IF;
  IF NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc AS procedure_row
       WHERE procedure_row.oid=loading_context_helper
         AND procedure_row.prosrc LIKE '%linked_driver.adda_id IS NOT DISTINCT FROM%'
         AND procedure_row.prosrc LIKE '%source_loading_count<>1%'
         AND procedure_row.prosrc LIKE '%source_loadings_valid IS DISTINCT FROM true%'
         AND procedure_row.prosrc LIKE '%voucher_row.voucher_source IS NOT NULL%'
         AND procedure_row.prosrc LIKE '%voucher_row.movement_group_id IS NOT NULL%'
         AND procedure_row.prosrc LIKE '%voucher_row.loading_id IS DISTINCT FROM p_loading_id%'
         AND procedure_row.prosrc LIKE '%public.ut_resolve_voucher_context(voucher_row.id)%'
     )
     OR pg_catalog.has_function_privilege('authenticated',loading_context_helper,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',loading_context_helper,'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role',loading_context_helper,'EXECUTE')
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc AS procedure_row
       WHERE procedure_row.oid=loading_rpc
         AND procedure_row.prosrc LIKE '%public.ut_resolve_loading_driver_selection_adda(p_loading_id)%'
     ) THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_ASSIGNMENT_LOADING_CONTEXT_HELPER_POSTCONDITION_FAILED';
  END IF;
  IF NOT pg_catalog.has_function_privilege('authenticated',loading_rpc,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role',loading_rpc,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',loading_rpc,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated',manual_rpc,'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role',manual_rpc,'EXECUTE')
     OR pg_catalog.has_function_privilege('anon',manual_rpc,'EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated','public.ut_guard_loading_driver_selection()','EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated','public.ut_guard_manual_voucher_driver_selection()','EXECUTE')
     OR pg_catalog.has_function_privilege('anon','public.ut_guard_loading_driver_selection()','EXECUTE')
     OR pg_catalog.has_function_privilege('anon','public.ut_guard_manual_voucher_driver_selection()','EXECUTE')
     OR pg_catalog.has_function_privilege('service_role','public.ut_guard_loading_driver_selection()','EXECUTE')
     OR pg_catalog.has_function_privilege('service_role','public.ut_guard_manual_voucher_driver_selection()','EXECUTE')
     OR pg_catalog.has_table_privilege('authenticated','public.loading_driver_selections','INSERT,UPDATE,DELETE')
     OR pg_catalog.has_table_privilege('authenticated','public.manual_voucher_driver_selections','INSERT,UPDATE,DELETE')
     OR pg_catalog.has_table_privilege('anon','public.loading_driver_selections','SELECT,INSERT,UPDATE,DELETE')
     OR pg_catalog.has_table_privilege('anon','public.manual_voucher_driver_selections','SELECT,INSERT,UPDATE,DELETE')
     OR pg_catalog.has_table_privilege('service_role','public.loading_driver_selections','INSERT,UPDATE,DELETE')
     OR pg_catalog.has_table_privilege('service_role','public.manual_voucher_driver_selections','INSERT,UPDATE,DELETE') THEN
    RAISE EXCEPTION 'VEHICLE_DRIVER_ASSIGNMENT_ACL_POSTCONDITION_FAILED';
  END IF;
END
$postcondition$;

COMMIT;
