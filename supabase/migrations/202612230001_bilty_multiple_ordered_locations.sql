BEGIN;

DO $bilty_locations_preflight$
BEGIN
  IF pg_catalog.to_regclass('public.bookings') IS NULL
     OR pg_catalog.to_regclass('public.addas') IS NULL
     OR pg_catalog.to_regclass('public.pakistan_locations') IS NULL
     OR pg_catalog.to_regclass('public.loadings') IS NULL
     OR (SELECT pg_catalog.count(*) FROM pg_catalog.pg_proc AS procedure_row
         JOIN pg_catalog.pg_namespace AS namespace_row ON namespace_row.oid=procedure_row.pronamespace
         WHERE namespace_row.nspname='public' AND procedure_row.proname='save_bilty_with_items_v2'
           AND procedure_row.prorettype='uuid'::regtype)<>1
     OR pg_catalog.to_regprocedure('public.ut_other_adda_authorize(uuid,boolean)') IS NULL
     OR pg_catalog.to_regprocedure('public.current_user_adda_id()') IS NULL
     OR pg_catalog.to_regprocedure('public.is_super_admin()') IS NULL THEN
    RAISE EXCEPTION 'BILTY_LOCATIONS_REQUIRED_SCHEMA_OR_AUTHORIZATION_DEPENDENCY_MISSING';
  END IF;

  IF pg_catalog.to_regclass('public.bilty_location_stops') IS NOT NULL
     OR pg_catalog.to_regprocedure('public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[])') IS NOT NULL THEN
    RAISE EXCEPTION 'BILTY_LOCATIONS_UNEXPECTED_PARTIAL_OR_ALREADY_INSTALLED_STATE';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid=pg_catalog.to_regclass('public.bookings') AND attname='from_location_id'
      AND atttypid='uuid'::regtype AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid=pg_catalog.to_regclass('public.bookings') AND attname='to_location_id'
      AND atttypid='uuid'::regtype AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid=pg_catalog.to_regclass('public.bookings') AND attname='from_city'
      AND atttypid='text'::regtype AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid=pg_catalog.to_regclass('public.bookings') AND attname='to_city'
      AND atttypid='text'::regtype AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid=pg_catalog.to_regclass('public.bookings') AND attname='adda_id'
      AND atttypid='uuid'::regtype AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid=pg_catalog.to_regclass('public.loadings') AND attname='booking_id'
      AND atttypid='uuid'::regtype AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid=pg_catalog.to_regclass('public.loadings') AND attname='route'
      AND atttypid='text'::regtype AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid=pg_catalog.to_regclass('public.pakistan_locations') AND attname='id'
      AND atttypid='uuid'::regtype AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid=pg_catalog.to_regclass('public.pakistan_locations') AND attname='name'
      AND atttypid='text'::regtype AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid=pg_catalog.to_regclass('public.pakistan_locations') AND attname='is_active'
      AND atttypid='boolean'::regtype AND NOT attisdropped
  ) THEN
    RAISE EXCEPTION 'BILTY_LOCATIONS_LEGACY_ROUTE_COLUMNS_DO_NOT_MATCH_EXPECTED_TYPES';
  END IF;
END;
$bilty_locations_preflight$;

CREATE TABLE public.bilty_location_stops (
  booking_id uuid NOT NULL REFERENCES public.bookings(id) ON DELETE CASCADE,
  adda_id uuid NOT NULL REFERENCES public.addas(id) ON DELETE RESTRICT,
  location_side text NOT NULL CONSTRAINT bilty_location_stops_side_check CHECK (location_side IN ('from','to')),
  sequence_no integer NOT NULL CONSTRAINT bilty_location_stops_sequence_check CHECK (sequence_no > 0),
  location_id uuid NOT NULL REFERENCES public.pakistan_locations(id) ON DELETE RESTRICT,
  CONSTRAINT bilty_location_stops_pkey PRIMARY KEY (booking_id, location_side, sequence_no),
  CONSTRAINT bilty_location_stops_location_unique UNIQUE (booking_id, location_side, location_id)
);

CREATE INDEX bilty_location_stops_adda_booking_idx
  ON public.bilty_location_stops (adda_id, booking_id, location_side, sequence_no);

ALTER TABLE public.bilty_location_stops ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bilty_location_stops FORCE ROW LEVEL SECURITY;

CREATE POLICY bilty_location_stops_same_adda_read
  ON public.bilty_location_stops
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1
      FROM public.bookings AS booking
      WHERE booking.id=bilty_location_stops.booking_id
        AND booking.adda_id=bilty_location_stops.adda_id
        AND (
          (SELECT public.is_super_admin())
          OR booking.adda_id=(SELECT public.current_user_adda_id())
        )
    )
  );

REVOKE ALL PRIVILEGES ON TABLE public.bilty_location_stops FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.bilty_location_stops TO authenticated;

INSERT INTO public.bilty_location_stops (booking_id, adda_id, location_side, sequence_no, location_id)
SELECT booking.id, booking.adda_id, 'from', 1, booking.from_location_id
FROM public.bookings AS booking
WHERE booking.adda_id IS NOT NULL AND booking.from_location_id IS NOT NULL;

INSERT INTO public.bilty_location_stops (booking_id, adda_id, location_side, sequence_no, location_id)
SELECT booking.id, booking.adda_id, 'to', 1, booking.to_location_id
FROM public.bookings AS booking
WHERE booking.adda_id IS NOT NULL AND booking.to_location_id IS NOT NULL;

CREATE FUNCTION public.save_bilty_location_stops(
  p_bilty_id uuid,
  p_adda_id uuid,
  p_from_location_ids uuid[],
  p_to_location_ids uuid[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_role text;
  v_profile_adda_id uuid;
  v_active boolean;
  v_authorized_adda_id uuid;
  v_booking_adda_id uuid;
  v_from_city text;
  v_to_city text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='BILTY_LOCATION_AUTHENTICATION_REQUIRED';
  END IF;

  SELECT profile.role, profile.adda_id, profile.is_active
    INTO v_role, v_profile_adda_id, v_active
  FROM public.profiles AS profile
  WHERE profile.id=auth.uid();
  IF v_active IS DISTINCT FROM true OR v_role NOT IN ('super_admin','adda_admin','operator') THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='BILTY_LOCATION_ACCESS_DENIED';
  END IF;

  IF p_bilty_id IS NULL OR p_adda_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='BILTY_LOCATION_BOOKING_AND_ADDA_REQUIRED';
  END IF;
  v_authorized_adda_id:=public.ut_other_adda_authorize(p_adda_id,false);
  IF v_authorized_adda_id IS DISTINCT FROM p_adda_id
     OR (v_role<>'super_admin' AND v_profile_adda_id IS DISTINCT FROM p_adda_id) THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='BILTY_LOCATION_TENANT_ACCESS_DENIED';
  END IF;

  IF p_from_location_ids IS NULL OR pg_catalog.cardinality(p_from_location_ids)<1
     OR pg_catalog.array_position(p_from_location_ids,NULL) IS NOT NULL
     OR p_to_location_ids IS NULL OR pg_catalog.cardinality(p_to_location_ids)<1
     OR pg_catalog.array_position(p_to_location_ids,NULL) IS NOT NULL THEN
    RAISE EXCEPTION USING ERRCODE='23514', MESSAGE='BILTY_LOCATION_BOTH_SIDES_REQUIRED';
  END IF;

  IF (SELECT pg_catalog.count(*)<>pg_catalog.count(DISTINCT location_id)
      FROM pg_catalog.unnest(p_from_location_ids) AS input(location_id))
     OR (SELECT pg_catalog.count(*)<>pg_catalog.count(DISTINCT location_id)
      FROM pg_catalog.unnest(p_to_location_ids) AS input(location_id)) THEN
    RAISE EXCEPTION USING ERRCODE='23514', MESSAGE='BILTY_LOCATION_DUPLICATE_LOCATION';
  END IF;

  IF (SELECT pg_catalog.count(*) FROM public.pakistan_locations AS location
      WHERE location.id=ANY(p_from_location_ids) AND location.is_active=true)
       <> pg_catalog.cardinality(p_from_location_ids)
     OR (SELECT pg_catalog.count(*) FROM public.pakistan_locations AS location
      WHERE location.id=ANY(p_to_location_ids) AND location.is_active=true)
       <> pg_catalog.cardinality(p_to_location_ids) THEN
    RAISE EXCEPTION USING ERRCODE='23514', MESSAGE='BILTY_LOCATION_INVALID_OR_INACTIVE_LOCATION';
  END IF;

  SELECT booking.adda_id INTO v_booking_adda_id
  FROM public.bookings AS booking
  WHERE booking.id=p_bilty_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='BILTY_LOCATION_BOOKING_NOT_FOUND';
  END IF;
  IF v_booking_adda_id IS DISTINCT FROM p_adda_id THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='BILTY_LOCATION_BOOKING_ADDA_MISMATCH';
  END IF;

  SELECT pg_catalog.string_agg(location.name,' → ' ORDER BY input.ordinality)
    INTO v_from_city
  FROM pg_catalog.unnest(p_from_location_ids) WITH ORDINALITY AS input(location_id,ordinality)
  JOIN public.pakistan_locations AS location ON location.id=input.location_id AND location.is_active=true;
  SELECT pg_catalog.string_agg(location.name,' → ' ORDER BY input.ordinality)
    INTO v_to_city
  FROM pg_catalog.unnest(p_to_location_ids) WITH ORDINALITY AS input(location_id,ordinality)
  JOIN public.pakistan_locations AS location ON location.id=input.location_id AND location.is_active=true;

  DELETE FROM public.bilty_location_stops AS stop
  WHERE stop.booking_id=p_bilty_id AND stop.adda_id=p_adda_id;

  INSERT INTO public.bilty_location_stops (booking_id,adda_id,location_side,sequence_no,location_id)
  SELECT p_bilty_id,p_adda_id,'from',input.ordinality::integer,input.location_id
  FROM pg_catalog.unnest(p_from_location_ids) WITH ORDINALITY AS input(location_id,ordinality)
  ORDER BY input.ordinality;
  INSERT INTO public.bilty_location_stops (booking_id,adda_id,location_side,sequence_no,location_id)
  SELECT p_bilty_id,p_adda_id,'to',input.ordinality::integer,input.location_id
  FROM pg_catalog.unnest(p_to_location_ids) WITH ORDINALITY AS input(location_id,ordinality)
  ORDER BY input.ordinality;

  UPDATE public.bookings AS booking
  SET from_location_id=p_from_location_ids[1],
      to_location_id=p_to_location_ids[1],
      from_city=v_from_city,
      to_city=v_to_city
  WHERE booking.id=p_bilty_id AND booking.adda_id=p_adda_id;

  UPDATE public.loadings AS loading
  SET route=v_from_city || ' → ' || v_to_city
  WHERE loading.booking_id=p_bilty_id
    AND loading.route IS DISTINCT FROM v_from_city || ' → ' || v_to_city;
END;
$function$;

ALTER FUNCTION public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[]) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[]) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[]) TO authenticated;

DO $bilty_locations_postcondition$
DECLARE
  v_proc oid:=pg_catalog.to_regprocedure('public.save_bilty_location_stops(uuid,uuid,uuid[],uuid[])');
BEGIN
  IF pg_catalog.to_regclass('public.bilty_location_stops') IS NULL
     OR v_proc IS NULL
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_class WHERE oid='public.bilty_location_stops'::regclass AND relrowsecurity AND relforcerowsecurity)
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policy WHERE polrelid='public.bilty_location_stops'::regclass AND polname='bilty_location_stops_same_adda_read' AND polcmd='r' AND polpermissive)
     OR pg_catalog.has_table_privilege('anon','public.bilty_location_stops','SELECT')
     OR pg_catalog.has_table_privilege('authenticated','public.bilty_location_stops','INSERT')
     OR pg_catalog.has_table_privilege('authenticated','public.bilty_location_stops','UPDATE')
     OR pg_catalog.has_table_privilege('authenticated','public.bilty_location_stops','DELETE')
     OR pg_catalog.has_table_privilege('service_role','public.bilty_location_stops','SELECT')
     OR pg_catalog.has_table_privilege('service_role','public.bilty_location_stops','INSERT')
     OR pg_catalog.has_table_privilege('service_role','public.bilty_location_stops','UPDATE')
     OR pg_catalog.has_table_privilege('service_role','public.bilty_location_stops','DELETE')
     OR pg_catalog.pg_get_userbyid((SELECT procedure_row.proowner FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=v_proc))<>'postgres'
     OR NOT (SELECT procedure_row.prosecdef FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=v_proc)
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.unnest((SELECT procedure_row.proconfig FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=v_proc)) AS config(setting) WHERE pg_catalog.replace(config.setting,'"','')='search_path=')
     OR pg_catalog.has_function_privilege('anon',v_proc,'EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated',v_proc,'EXECUTE') IS NOT TRUE
     OR pg_catalog.has_function_privilege('service_role',v_proc,'EXECUTE')
     OR EXISTS (SELECT 1 FROM pg_catalog.aclexplode(coalesce((SELECT procedure_row.proacl FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=v_proc),pg_catalog.acldefault('f',(SELECT procedure_row.proowner FROM pg_catalog.pg_proc AS procedure_row WHERE procedure_row.oid=v_proc)))) AS acl WHERE acl.grantee=0 AND acl.privilege_type='EXECUTE') THEN
    RAISE EXCEPTION 'BILTY_LOCATIONS_POSTCONDITION_FAILED';
  END IF;
END;
$bilty_locations_postcondition$;

NOTIFY pgrst, 'reload schema';

COMMIT;
