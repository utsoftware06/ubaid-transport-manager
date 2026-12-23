-- Read-only post-verifier for 202612170003_petrol_pump_vehicle_diesel_installments.sql.
WITH target AS (
  SELECT pg_catalog.to_regclass('public.petrol_pump_payment_diesel_targets') AS table_oid,
         pg_catalog.to_regprocedure('public.get_petrol_pump_vehicle_diesel_outstanding(uuid,uuid)') AS read_rpc,
         pg_catalog.to_regprocedure('public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)') AS write_rpc,
         pg_catalog.to_regprocedure('public.ut_guard_targeted_diesel_payment_immutable()') AS guard_fn
), checks AS (
  SELECT 'target payment table exists with forced RLS' AS check_name,
         EXISTS (SELECT 1 FROM pg_catalog.pg_class c CROSS JOIN target t
           WHERE c.oid=t.table_oid AND c.relrowsecurity AND c.relforcerowsecurity
             AND c.relowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')) AS passed
  UNION ALL SELECT 'target table has no direct insert/update/delete policies',
         NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policy p CROSS JOIN target t
           WHERE p.polrelid=t.table_oid AND p.polcmd<>'r')
  UNION ALL SELECT 'target SELECT policy is authenticated-only and Adda scoped',
         EXISTS (SELECT 1 FROM pg_catalog.pg_policy p CROSS JOIN target t
           WHERE p.polrelid=t.table_oid AND p.polname='petrol_pump_payment_diesel_targets_select_own_adda'
             AND p.polcmd='r'
             AND p.polroles=ARRAY[(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='authenticated')]::oid[]
             AND pg_catalog.pg_get_expr(p.polqual,p.polrelid) ILIKE '%is_active%'
             AND pg_catalog.pg_get_expr(p.polqual,p.polrelid) ILIKE '%current_user_adda_id%'
             AND pg_catalog.pg_get_expr(p.polqual,p.polrelid) ILIKE '%super_admin%')
  UNION ALL SELECT 'payment mapping is unique and indexed by Adda/pump/vehicle/entry',
         EXISTS (SELECT 1 FROM pg_catalog.pg_index i CROSS JOIN target t
           WHERE i.indrelid=t.table_oid AND i.indisunique AND i.indisvalid AND i.indisready
             AND i.indpred IS NULL AND i.indnkeyatts=1
             AND i.indkey[0]=(SELECT a.attnum FROM pg_catalog.pg_attribute a
               WHERE a.attrelid=t.table_oid AND a.attname='payment_id' AND NOT a.attisdropped))
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_index i CROSS JOIN target t
           WHERE i.indrelid=t.table_oid AND i.indisvalid AND i.indisready
             AND NOT i.indisunique AND i.indpred IS NULL AND i.indnkeyatts=4
             AND i.indkey[0]=(SELECT a.attnum FROM pg_catalog.pg_attribute a WHERE a.attrelid=t.table_oid AND a.attname='adda_id' AND NOT a.attisdropped)
             AND i.indkey[1]=(SELECT a.attnum FROM pg_catalog.pg_attribute a WHERE a.attrelid=t.table_oid AND a.attname='petrol_pump_id' AND NOT a.attisdropped)
             AND i.indkey[2]=(SELECT a.attnum FROM pg_catalog.pg_attribute a WHERE a.attrelid=t.table_oid AND a.attname='vehicle_id' AND NOT a.attisdropped)
             AND i.indkey[3]=(SELECT a.attnum FROM pg_catalog.pg_attribute a WHERE a.attrelid=t.table_oid AND a.attname='diesel_entry_id' AND NOT a.attisdropped))
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_index i CROSS JOIN target t
           WHERE i.indrelid=t.table_oid AND i.indisvalid AND i.indisready
             AND NOT i.indisunique AND i.indpred IS NULL AND i.indnkeyatts=3
             AND i.indkey[0]=(SELECT a.attnum FROM pg_catalog.pg_attribute a WHERE a.attrelid=t.table_oid AND a.attname='diesel_entry_id' AND NOT a.attisdropped)
             AND i.indkey[1]=(SELECT a.attnum FROM pg_catalog.pg_attribute a WHERE a.attrelid=t.table_oid AND a.attname='payment_date' AND NOT a.attisdropped)
             AND i.indkey[2]=(SELECT a.attnum FROM pg_catalog.pg_attribute a WHERE a.attrelid=t.table_oid AND a.attname='payment_id' AND NOT a.attisdropped))
  UNION ALL SELECT 'target source constraint forbids missing or dual source links',
         EXISTS (SELECT 1 FROM pg_catalog.pg_constraint c CROSS JOIN target t
           WHERE c.conrelid=t.table_oid AND c.contype='c'
             AND pg_catalog.pg_get_constraintdef(c.oid) ILIKE '%manual_voucher_id%loading_id%')
  UNION ALL SELECT 'authenticated has only the required target read columns',
         pg_catalog.has_column_privilege('authenticated','public.petrol_pump_payment_diesel_targets','payment_id','SELECT')
         AND pg_catalog.has_column_privilege('authenticated','public.petrol_pump_payment_diesel_targets','voucher_id','SELECT')
         AND pg_catalog.has_column_privilege('authenticated','public.petrol_pump_payment_diesel_targets','vehicle_id','SELECT')
         AND pg_catalog.has_column_privilege('authenticated','public.petrol_pump_payment_diesel_targets','diesel_entry_id','SELECT')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_diesel_targets','INSERT')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_diesel_targets','UPDATE')
         AND NOT pg_catalog.has_table_privilege('authenticated','public.petrol_pump_payment_diesel_targets','DELETE')
         AND NOT pg_catalog.has_table_privilege('anon','public.petrol_pump_payment_diesel_targets','SELECT')
         AND NOT pg_catalog.has_table_privilege('service_role','public.petrol_pump_payment_diesel_targets','SELECT')
  UNION ALL SELECT 'read/write RPCs are protected postgres-owned functions with empty search_path',
         EXISTS (SELECT 1 FROM pg_catalog.pg_proc p CROSS JOIN target t
           WHERE p.oid=t.read_rpc AND p.prosecdef
             AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
             AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::text[])))
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_proc p CROSS JOIN target t
           WHERE p.oid=t.write_rpc AND p.prosecdef
             AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
             AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::text[])))
  UNION ALL SELECT 'RPC execute grants are authenticated-only',
         EXISTS (SELECT 1 FROM target t WHERE pg_catalog.has_function_privilege('authenticated',t.read_rpc,'EXECUTE')
           AND pg_catalog.has_function_privilege('authenticated',t.write_rpc,'EXECUTE')
           AND NOT pg_catalog.has_function_privilege('anon',t.read_rpc,'EXECUTE')
           AND NOT pg_catalog.has_function_privilege('anon',t.write_rpc,'EXECUTE')
           AND NOT pg_catalog.has_function_privilege('service_role',t.read_rpc,'EXECUTE')
           AND NOT pg_catalog.has_function_privilege('service_role',t.write_rpc,'EXECUTE'))
  UNION ALL SELECT 'payment edit/delete guard is enabled for exact target rows',
         EXISTS (SELECT 1 FROM pg_catalog.pg_trigger tr CROSS JOIN target t
           WHERE tr.tgrelid=pg_catalog.to_regclass('public.petrol_pump_payments')
             AND tr.tgname='petrol_pump_targeted_diesel_payment_immutable'
             AND NOT tr.tgisinternal AND tr.tgenabled<>'D' AND tr.tgtype=27 AND tr.tgfoid=t.guard_fn
             AND pg_catalog.pg_get_triggerdef(tr.oid) ILIKE '%BEFORE DELETE OR UPDATE ON public.petrol_pump_payments%EXECUTE FUNCTION ut_guard_targeted_diesel_payment_immutable()%')
  UNION ALL SELECT 'existing payment accounting triggers remain enabled',
         EXISTS (SELECT 1 FROM pg_catalog.pg_trigger tr
           WHERE tr.tgrelid=pg_catalog.to_regclass('public.petrol_pump_payments')
             AND tr.tgname='diesel_settlement_after_pump_payment_change' AND NOT tr.tgisinternal AND tr.tgenabled<>'D')
         AND EXISTS (SELECT 1 FROM pg_catalog.pg_trigger tr
           WHERE tr.tgrelid=pg_catalog.to_regclass('public.petrol_pump_payments')
             AND tr.tgname='petrol_pump_payments_protect_accounting' AND NOT tr.tgisinternal AND tr.tgenabled<>'D')
  UNION ALL SELECT 'rebuild supports exact target allocations and still contains generic FIFO/Cashbook paths',
         EXISTS (SELECT 1 FROM pg_catalog.pg_proc p
           WHERE p.oid=pg_catalog.to_regprocedure('public.rebuild_petrol_pump_accounting(uuid)')
             AND p.prosecdef AND p.proowner=(SELECT r.oid FROM pg_catalog.pg_roles r WHERE r.rolname='postgres')
             AND 'search_path=pg_catalog'=ANY(coalesce(p.proconfig,ARRAY[]::text[]))
             AND pg_catalog.strpos(p.prosrc,'petrol_pump_payment_diesel_targets')>0
             AND pg_catalog.strpos(p.prosrc,'Unmarked payments preserve the deployed opening-first, Diesel FIFO path.')>0
             AND pg_catalog.strpos(p.prosrc,'cashbook_entries')>0
             AND pg_catalog.strpos(p.prosrc,'manual_voucher_diesel_initial_payments')>0)
  UNION ALL SELECT 'new payment RPCs have no unexpected overloads',
         (SELECT pg_catalog.count(*)=2 FROM pg_catalog.pg_proc p
          WHERE p.pronamespace='public'::pg_catalog.regnamespace
            AND p.proname IN ('get_petrol_pump_vehicle_diesel_outstanding','create_petrol_pump_diesel_installment_payment'))
)
SELECT check_name, CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS status
FROM checks
ORDER BY check_name;
