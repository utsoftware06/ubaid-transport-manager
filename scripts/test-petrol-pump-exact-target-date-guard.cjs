/* eslint-disable @typescript-eslint/no-require-imports */
const fs = require("node:fs");
const path = require("node:path");

const root = path.resolve(__dirname, "..");
const migrationPath = path.join(root, "supabase/migrations/202612210001_petrol_pump_exact_target_date_guard.sql");
const preflightPath = path.join(root, "supabase/preflight/20261221_petrol_pump_exact_target_date_guard_preflight.sql");
const diagnosticPath = path.join(root, "supabase/preflight/20261221_petrol_pump_exact_target_date_guard_diagnostic.sql");
const postPath = path.join(root, "supabase/preflight/20261221_petrol_pump_exact_target_date_guard_post_verify.sql");
const runtimePath = path.join(root, "scripts/test-petrol-pump-diesel-legacy-paid-runtime.sql");
const historicalGuardPath = path.join(root, "supabase/migrations/202610130004_manual_diesel_selected_payment.sql");
const aclHardeningPath = path.join(root, "supabase/migrations/202609250001_cashbook_supplier_payment_tenant_hardening.sql");
const installmentMigrationPath = path.join(root, "supabase/migrations/202612170003_petrol_pump_vehicle_diesel_installments.sql");
const migration = fs.readFileSync(migrationPath, "utf8");
const preflight = fs.readFileSync(preflightPath, "utf8");
const diagnostic = fs.readFileSync(diagnosticPath, "utf8");
const post = fs.readFileSync(postPath, "utf8");
const runtime = fs.readFileSync(runtimePath, "utf8");
const historicalGuard = fs.readFileSync(historicalGuardPath, "utf8");
const aclHardening = fs.readFileSync(aclHardeningPath, "utf8");
const installmentMigration = fs.readFileSync(installmentMigrationPath, "utf8");
let checks = 0;
function check(condition, label) {
  checks += 1;
  if (!condition) throw new Error(`FAIL ${label}`);
  console.log(`PASS ${label}`);
}

const genericSignature = "public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text)";
const helperSignature = "public.ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean)";
const targetSignature = "public.create_petrol_pump_diesel_installment_payment(uuid,uuid,uuid,bigint,date,numeric,text,text,text)";
const genericDateGuard = "PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT";
const allocationGuard = "PETROL_DIESEL_INSTALLMENT_WOULD_REASSIGN_HISTORICAL_FIFO";

check(migration.includes("DO $exact_target_date_guard$")
  && [...migration.matchAll(/\bDO\s+\$[^$]+\$/gi)].length === 1
  && !/^\s*(?:BEGIN|COMMIT)\s*;/im.test(migration), "migration keeps every write and postcondition inside one atomic DO statement");
check(!migration.includes("CREATE TEMP TABLE")
  && !migration.includes("ut_exact_target_date_guard_security_snapshot")
  && migration.includes("generic_before record")
  && migration.includes("generic_after.proconfig IS DISTINCT FROM generic_before.proconfig"), "security snapshots use same-block PL/pgSQL records, not session-scoped temp relations");
check(!preflight.includes("ut_exact_target_date_guard_security_snapshot")
  && !post.includes("ut_exact_target_date_guard_security_snapshot"), "standalone preflight and post-verifier have no dependency on a session-scoped snapshot relation");
check(migration.includes(genericSignature) && migration.includes(helperSignature) && migration.includes(targetSignature), "migration uses the exact existing writer and target signatures");
check(migration.includes("guard_anchor constant text") && migration.includes(genericDateGuard), "migration fails closed unless the existing chronology guard source anchor exists");
check(migration.includes("expected_helper_source:=pg_catalog.replace(generic_source,guard_anchor,guard_replacement)")
  && migration.includes("helper_source IS DISTINCT FROM expected_helper_source"), "postcondition proves helper differs from generic body only at the single chronology predicate");
const helperReplacementBodies = [...migration.matchAll(/guard_replacement constant text:=\s*\r?\n\s*'([^\r\n]+)'/g)].map((match) => match[1]);
check(helperReplacementBodies.length === 1
  && helperReplacementBodies[0].includes("p_allow_locked_manual_backdate is not true and exists(")
  && migration.includes("patched_body:=pg_catalog.replace(source_body,guard_anchor,guard_replacement)")
  && migration.includes("expected_helper_source:=pg_catalog.replace(generic_source,guard_anchor,guard_replacement)"), "one NULL-safe guard replacement is reused for helper generation and exact postcondition comparison");
check(historicalGuard.includes(genericDateGuard) && /targeted_payment\.petrol_pump_id=p_petrol_pump_id[\s\S]{0,180}p_payment_date<targeted_payment\.payment_date/i.test(historicalGuard), "the preserved generic pump-wide chronology rule matches its historical migration");
check(/revoke all on function public\.save_petrol_pump_payment\([\s\S]*?\) from public, anon/i.test(aclHardening)
  && /grant execute on function public\.save_petrol_pump_payment\([\s\S]*?\) to authenticated/i.test(aclHardening), "historical ACL contract explicitly revokes PUBLIC/anon and grants authenticated");
check(aclHardening.includes("preserve_service_role") && aclHardening.includes("has_function_privilege('service_role',to_regprocedure(target_signature),'EXECUTE')"), "historical ACL reconciliation preserves an existing service_role grant");
check(!/grant execute on function public\.save_petrol_pump_payment\([^;]+\) to anon/i.test(aclHardening), "no historical migration intentionally grants anon access to the generic writer");
check(migration.includes("if p_allow_locked_manual_backdate is not true and exists("), "private writer conditions only the pump-wide chronology guard and treats NULL as guarded");
check(migration.includes("MANUAL_DIESEL_SELECTED_PAYMENT_EDIT_LOCKED") && migration.includes("source_body text")
  && migration.includes("SELECT procedure_row.prosrc INTO source_body") && migration.includes("patched_body:=pg_catalog.replace(source_body"), "private writer is derived from the complete existing generic body and retains its original validations");
check(migration.includes("ALTER FUNCTION public.ut_save_petrol_pump_payment_internal") && migration.includes("FROM PUBLIC,anon,authenticated,service_role"), "private writer is owner-controlled and revoked from all API roles and PUBLIC");
check(migration.includes("EXECUTE 'REVOKE ALL ON FUNCTION public.save_petrol_pump_payment(bigint,uuid,date,numeric,numeric,text,text,text) FROM PUBLIC,anon'")
  && !/REVOKE ALL ON FUNCTION public\.save_petrol_pump_payment\([^;]+ FROM [^;]*(?:authenticated|service_role)/i.test(migration), "generic ACL repair revokes only PUBLIC/anon and preserves authenticated/service_role");
check(migration.includes("generic_before record")
  && migration.includes("target_before record")
  && migration.includes("EXACT_TARGET_DATE_GUARD_PUBLIC_RPC_SECURITY_METADATA_CHANGED")
  && /ALTER FUNCTION public\.save_petrol_pump_payment\(bigint,uuid,date,numeric,numeric,text,text,text\)\s+SET search_path\s*=\s*pg_catalog/i.test(migration)
  && migration.includes("search_path=publicpg_temp"), "migration accepts only documented generic-writer path baselines, pins pg_catalog, then preserves owner/ACL/SECURITY DEFINER/volatility/config across target replacement");
check(migration.includes("SET search_path=pg_catalog") && migration.includes("SECURITY DEFINER"), "private writer has fixed search_path and SECURITY DEFINER");
check(migration.includes("CREATE OR REPLACE FUNCTION") && migration.includes("pg_get_functiondef(target_oid)"), "target body is patched from the existing definition without replacing unrelated routines");
const targetStart = installmentMigration.indexOf("CREATE FUNCTION public.create_petrol_pump_diesel_installment_payment(");
const targetEnd = installmentMigration.indexOf("ALTER FUNCTION public.create_petrol_pump_diesel_installment_payment(", targetStart);
const targetDefinition = installmentMigration.slice(targetStart, targetEnd > targetStart ? targetEnd : undefined);
const genericCallCount = targetDefinition.match(/public\.save_petrol_pump_payment\s*\(\s*NULL\s*,\s*p_petrol_pump_id\s*,\s*p_payment_date\s*,\s*0\s*,\s*normalized_amount\s*,\s*p_payment_method\s*,\s*normalized_reference\s*,\s*normalized_remarks\s*\)/gi)?.length ?? 0;
check(targetStart >= 0 && genericCallCount === 1, "the source installment definition contains exactly one intended writer call to patch");
check(migration.includes("normalized_remarks,true") && migration.includes("EXACT_TARGET_DATE_GUARD_TARGET_CALL_SHAPE_UNEXPECTED"), "only the exact-target call is routed to the private bypass with a fail-closed single-call check");
check(migration.includes("prior_allocations") && migration.includes("rebuilt_prior_allocations IS DISTINCT FROM prior_allocations") && migration.includes(allocationGuard), "historical allocation snapshot and rollback rejection are retained");
check(!/set_config\s*\(\s*['"]ut\.[^'"]*(?:bypass|backdate|date_guard)/i.test(migration), "no client-settable GUC authorizes chronology bypass");
check(migration.includes("EXACT_TARGET_DATE_GUARD_POSTCONDITION_SECURITY_FAILED") && migration.includes("UNEXPECTED_HELPER_CALLER"), "postconditions verify security and helper caller restriction");
const migrationCallerAssertion = migration.match(/IF EXISTS \([\s\S]*?EXACT_TARGET_DATE_GUARD_UNEXPECTED_HELPER_CALLER[\s\S]*?END IF;/)?.[0] ?? "";
const verifierCallerAssertion = post.match(/'helper has exactly one trusted caller'[\s\S]*?FROM sources/)?.[0] ?? "";
check(migrationCallerAssertion.includes("FROM pg_catalog.pg_proc procedure_row")
  && !migrationCallerAssertion.includes("pronamespace='public'::pg_catalog.regnamespace")
  && verifierCallerAssertion.includes("FROM pg_catalog.pg_proc procedure_row")
  && !verifierCallerAssertion.includes("pronamespace='public'::pg_catalog.regnamespace"),
  "migration and post-verifier check the sole helper caller across all schemas");
check(preflight.includes("-- READ ONLY") && preflight.includes("exact-target allocation snapshot protection")
  && preflight.includes("generic_public_anon_denied") && preflight.includes("generic_acl_no_unknown_grantees"), "preflight is read-only and preserves strict generic ACL checks");
check(preflight.includes("generic owner/security/path is a documented state")
  && preflight.includes("search_path=publicpg_temp") && preflight.includes("search_path=pg_catalog"), "preflight accepts only the two historical generic-writer path inputs; final hardened path is enforced separately");
check(preflight.includes("CLEAN_PRE_MIGRATION") && preflight.includes("INSTALLED_FINAL_STATE")
  && preflight.includes("UNSAFE_OR_INCOMPLETE_PARTIAL_STATE")
  && preflight.includes("do not rerun migration"), "preflight separates clean, already-installed, and unsafe partial states without recommending replay");
check(preflight.includes("helper_body_matches") && preflight.includes("helper_security_private")
  && preflight.includes("non_function_helper_references") && preflight.includes("target_acl_no_unexpected_grantees")
  && preflight.includes("constants.guard_anchor") && preflight.includes("if p_allow_locked_manual_backdate is not true and exists("), "final-state classification verifies the guarded helper source, private ACL, caller scope, and target RPC ACL");
check(!/\b(?:INSERT|UPDATE|DELETE|ALTER|CREATE|DROP|TRUNCATE)\b/i.test(preflight.replace(/--[^\r\n]*/g, "")), "preflight contains no database writes or DDL");
check(diagnostic.includes("pg_get_functiondef") && diagnostic.includes("proacl")
  && diagnostic.includes("pg_get_function_identity_arguments")
  && diagnostic.includes("pg_get_viewdef") && diagnostic.includes("pg_get_ruledef")
  && diagnostic.includes("pg_get_expr") && diagnostic.includes("helper_reference_count")
  && diagnostic.includes("catalog_dependency") && diagnostic.includes("trigger_binding"), "read-only diagnostic covers definitions, metadata, ACLs, overloads, and all-schema helper references");
check(!/\b(?:INSERT|UPDATE|DELETE|ALTER|CREATE|DROP|TRUNCATE|GRANT|REVOKE)\b/i.test(diagnostic.replace(/--[^\r\n]*/g, "")), "diagnostic contains no database writes, DDL, or permission changes");
check(post.includes("-- READ ONLY") && post.includes("helper has exactly one trusted caller")
  && post.includes("if p_allow_locked_manual_backdate is not true and exists(")
  && post.includes("regexp_replace(coalesce(procedure_row.proconfig::text,''),'[{},\" ]','','g')='search_path=pg_catalog'")
  && post.includes("generic writer has no PUBLIC or anon EXECUTE grant")
  && post.includes("generic service_role="), "post-verifier is read-only and verifies helper routing and the final generic ACL contract");
check(!/\b(?:INSERT|UPDATE|DELETE|ALTER|CREATE|DROP|TRUNCATE)\b/i.test(post.replace(/--[^\r\n]*/g, "")), "post-verifier contains no database writes or DDL");
check(runtime.includes("public.save_petrol_pump_payment(") && runtime.includes("PETROL_PAYMENT_CANNOT_PRECEDE_LOCKED_MANUAL_DIESEL_PAYMENT"), "runtime fixture asserts the generic Dec 7 payment remains blocked");
check(runtime.includes("date_guard_request_two,loading_pump_id,adda_id,date_guard_entry,DATE '2026-12-07',40000") && runtime.includes("DATE '2026-12-17'"), "runtime fixture covers exact-target Dec 7 installment against Dec 17 Manual Diesel payment");
check(runtime.includes("locked_payment_allocations_after IS DISTINCT FROM locked_payment_allocations_before"), "runtime fixture proves the later locked allocation remains unchanged");
check(runtime.includes("remaining_amount FROM public.diesel_entries diesel WHERE diesel.id=date_guard_entry)<>41500"), "runtime fixture asserts Rs. 41,500 remaining after Rs. 40,000 installment");
check(migration.includes(allocationGuard)
  && runtime.includes("fifo_guard_allocations_before")
  && runtime.includes("fifo_guard_result:=public.create_petrol_pump_diesel_installment_payment(")
  && runtime.includes("EXACT_TARGET_DATE_GUARD_FIFO_PRIOR_ALLOCATION_CHANGED")
  && runtime.includes("target.diesel_entry_id=fifo_guard_entry_target AND target.amount=400"),
  "runtime fixture proves a valid backdated exact-target payment preserves prior FIFO allocation while the snapshot rejection guard remains installed");
check(runtime.includes("ROLLBACK;") && runtime.includes("LEGACY_DIESEL_RUNTIME_ROLLBACK_CLEANUP_FAILED"), "runtime fixture rolls back and checks that tagged synthetic rows are absent");
check(runtime.includes("ut_save_petrol_pump_payment_internal(bigint,uuid,date,numeric,numeric,text,text,text,boolean)"), "runtime fixture fails closed unless the protected helper migration is installed");
check(runtime.includes("EXACT_TARGET_DATE_GUARD_RUNTIME_GENERIC_ACL_CONTRACT_FAILED")
  && runtime.includes("exact-target RPC remains authenticated-only"), "rollback fixture validates generic auth/service_role access and preserves exact-target authenticated-only ACL");

console.log(`PASS ${checks}/${checks} exact-target date-guard source/regression contract checks`);
console.log("NOTE PostgreSQL runtime assertions are authored in the rollback-only SQL fixture; execution is reported separately.");
