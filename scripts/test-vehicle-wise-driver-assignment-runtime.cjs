const { spawnSync } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");

const root = path.resolve(__dirname, "..");
const container = "supabase_db_ubaid-transport-manager";
const project = "ubaid-transport-manager";
const read = (relativePath) => fs.readFileSync(path.join(root, relativePath), "utf8");

function run(command, args, options = {}) {
  const result = spawnSync(command, args, { cwd: root, encoding: "utf8", maxBuffer: 16 * 1024 * 1024, ...options });
  if (result.error) throw result.error;
  return result;
}

function fail(message, result) {
  console.error(`FAIL ${message}`);
  if (result?.stdout) process.stdout.write(result.stdout);
  if (result?.stderr) process.stderr.write(result.stderr);
  process.exitCode = 1;
}

const functionSnapshotSql = `
WITH wanted(signature) AS (VALUES
  ('public.ut_resolve_loading_driver_selection_adda(bigint)'::text),
  ('public.ut_guard_loading_driver_selection()'::text),
  ('public.sync_loading_driver_selections(bigint,uuid,uuid[])'::text)
)
SELECT COALESCE(pg_catalog.string_agg(
  wanted.signature||'|'||COALESCE(pg_catalog.pg_get_userbyid(procedure_row.proowner),'<absent>')||'|'
  ||COALESCE(procedure_row.prosecdef::text,'<absent>')||'|'
  ||COALESCE(procedure_row.provolatile::text,'<absent>')||'|'
  ||COALESCE(procedure_row.proconfig::text,'<null>')||'|'
  ||COALESCE(procedure_row.proacl::text,'<null>')||'|'
  ||COALESCE(procedure_row.prosrc,'<absent>')||'|'
  ||COALESCE(pg_catalog.pg_get_functiondef(procedure_row.oid),'<absent>'),E'\\n' ORDER BY wanted.signature),'<no function snapshot>')
FROM wanted
LEFT JOIN LATERAL pg_catalog.to_regprocedure(wanted.signature) AS function_oid(oid) ON true
LEFT JOIN pg_catalog.pg_proc AS procedure_row ON procedure_row.oid=function_oid.oid
`;
function captureFunctionSnapshot() {
  const result = run("docker", [
    "exec", "-i", container, "psql", "-U", "postgres", "-d", "postgres", "-X", "-A", "-t", "-v", "ON_ERROR_STOP=1",
  ], { input: functionSnapshotSql });
  if (result.status !== 0) {
    fail("could not capture local function definitions/security metadata", result);
    process.exit(1);
  }
  return crypto.createHash("sha256").update(result.stdout).digest("hex");
}

const identity = run("docker", [
  "inspect", "--format", '{{.Name}}|{{index .Config.Labels "com.docker.compose.project"}}|{{.State.Running}}', container,
]);
if (identity.status !== 0 || identity.stdout.trim() !== `/${container}|${project}|true`) {
  fail("local Docker target identity is not the verified UT Software project", identity);
  process.exit(1);
}
console.log(`PASS verified Docker container ${container} (${project})`);

const dbIdentity = run("docker", [
  "exec", container, "psql", "-U", "postgres", "-d", "postgres", "-X", "-A", "-t", "-v", "ON_ERROR_STOP=1",
  "-c", "SELECT current_database()||'|'||current_setting('server_version')||'|'||current_user||'|'||session_user",
]);
if (dbIdentity.status !== 0 || dbIdentity.stdout.trim() !== "postgres|17.6|postgres|postgres") {
  fail("local PostgreSQL identity check failed", dbIdentity);
  process.exit(1);
}
console.log(`PASS local database identity ${dbIdentity.stdout.trim()}`);
const preRuntimeFunctionFingerprint = captureFunctionSnapshot();
console.log("PASS captured pre-test Loading function definitions and security metadata");

const migration = read("supabase/migrations/202612220001_vehicle_wise_multi_driver_voucher_assignments.sql");
const postVerifySql = read("supabase/preflight/20261222_vehicle_wise_multi_driver_voucher_assignments_post_verify.sql");
const migrationPostconditionMatch = migration.match(/DO \$postcondition\$[\s\S]*?\$postcondition\$;/i);
if (!migrationPostconditionMatch) {
  fail("candidate migration postcondition block was not found");
  process.exit(1);
}
const requiredFunctions = [
  "ut_resolve_loading_driver_selection_adda",
  "ut_guard_loading_driver_selection",
  "sync_loading_driver_selections",
];
function extractFunction(functionName) {
  const escapedName = functionName.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const pattern = new RegExp(`CREATE FUNCTION public\\.${escapedName}\\([\\s\\S]*?\\$function\\$;`, "i");
  const match = migration.match(pattern);
  if (!match) throw new Error(`Required runtime function definition not found: ${functionName}`);
  return match[0].replace(/^CREATE FUNCTION/i, "CREATE OR REPLACE FUNCTION");
}
const temporaryFunctionDefinitions = requiredFunctions.map(extractFunction).join("\n\n");
if (/^\s*(COMMIT|ROLLBACK)\s*;/im.test(temporaryFunctionDefinitions)) {
  fail("temporary runtime function definitions contain a transaction-breaking command");
  process.exit(1);
}
const temporarySecuritySql = `
ALTER FUNCTION public.ut_resolve_loading_driver_selection_adda(bigint) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.ut_resolve_loading_driver_selection_adda(bigint) FROM PUBLIC,anon,authenticated,service_role;
`;

const testToken = crypto.randomUUID().replaceAll("-", "").slice(0, 12);
const fixture = read("scripts/test-vehicle-wise-driver-assignment-runtime.sql")
  .replaceAll("__VEHICLE_DRIVER_RUNTIME_TOKEN__", testToken);
if (/^\s*(BEGIN|COMMIT)\s*;/im.test(fixture) || /\b(?:DROP|TRUNCATE)\s+(?:TABLE|SCHEMA|DATABASE)\b/i.test(fixture)) {
  fail("runtime fixture contains a non-rollback or destructive statement");
  process.exit(1);
}

const combinedSql = ["\\set ON_ERROR_STOP on", "BEGIN;", temporaryFunctionDefinitions, temporarySecuritySql,
  migrationPostconditionMatch[0], postVerifySql, fixture, "ROLLBACK;"].join("\n");
console.log("Temporarily installing only the Loading resolver/guard/RPC definitions and running synthetic fixtures inside one rollback-only transaction.");
const runtime = run("docker", [
  "exec", "-i", container, "psql", "-U", "postgres", "-d", "postgres", "-X", "-A", "-F", "|", "-v", "ON_ERROR_STOP=1",
], { input: combinedSql });
if (runtime.stdout) process.stdout.write(runtime.stdout);
if (runtime.stderr) process.stderr.write(runtime.stderr);

const cleanupSql = `
SELECT CASE WHEN
  NOT EXISTS (SELECT 1 FROM public.addas WHERE name LIKE 'UT-VD-RUNTIME-${testToken}-%')
  AND NOT EXISTS (SELECT 1 FROM auth.users WHERE email LIKE 'ut-vd-runtime-%-${testToken}@example.invalid')
  AND NOT EXISTS (SELECT 1 FROM public.profiles WHERE full_name LIKE 'UT Runtime %-${testToken}')
  AND NOT EXISTS (SELECT 1 FROM public.vehicles WHERE vehicle_no LIKE 'UT-VD-%-${testToken}')
  AND NOT EXISTS (SELECT 1 FROM public.drivers WHERE name LIKE 'UT Runtime Driver %-${testToken}')
  AND NOT EXISTS (SELECT 1 FROM public.bookings WHERE booking_no LIKE 'UT-VD-BOOKING-%-${testToken}')
  AND NOT EXISTS (SELECT 1 FROM public.loadings WHERE loading_no LIKE 'UT-VD-LOADING-%-${testToken}')
  AND NOT EXISTS (SELECT 1 FROM public.expenses WHERE expense_no LIKE 'UT-VD-%-${testToken}')
  AND NOT EXISTS (SELECT 1 FROM public.manual_voucher_details AS detail JOIN public.expenses AS voucher ON voucher.id=detail.voucher_id WHERE voucher.expense_no LIKE 'UT-VD-%-${testToken}')
  AND NOT EXISTS (SELECT 1 FROM public.manual_voucher_freight_items AS freight JOIN public.manual_voucher_details AS detail ON detail.id=freight.manual_voucher_id JOIN public.expenses AS voucher ON voucher.id=detail.voucher_id WHERE voucher.expense_no LIKE 'UT-VD-%-${testToken}')
  AND NOT EXISTS (SELECT 1 FROM public.driver_vehicle_assignments AS assignment JOIN public.drivers AS driver ON driver.id=assignment.driver_id WHERE driver.name LIKE 'UT Runtime Driver %-${testToken}')
  AND NOT EXISTS (SELECT 1 FROM public.loading_driver_selections AS selection_row JOIN public.drivers AS driver ON driver.id=selection_row.driver_id WHERE driver.name LIKE 'UT Runtime Driver %-${testToken}')
  AND NOT EXISTS (SELECT 1 FROM public.manual_voucher_driver_selections AS selection_row JOIN public.drivers AS driver ON driver.id=selection_row.driver_id WHERE driver.name LIKE 'UT Runtime Driver %-${testToken}')
  AND NOT EXISTS (SELECT 1 FROM public.audit_logs AS log_row WHERE log_row.new_data::text LIKE '%${testToken}%')
  AND NOT EXISTS (SELECT 1 FROM public.cashbook_entries AS cashbook WHERE cashbook.reference_id IN ('900000000000000101','900000000000000102','900000000000000103','900000000000000104','900000000000000105','900000000000000106','900000000000000107','900000000000000108','900000000000000207','900000000000000208'))
  AND NOT EXISTS (SELECT 1 FROM public.adda_loading_margin_events AS event WHERE event.loading_id BETWEEN 900000000000000101 AND 900000000000000108)
THEN 'PASS all synthetic rows and transactional changes were rolled back'
ELSE 'FAIL synthetic data remains after rollback'
END AS cleanup_result`;
const cleanup = run("docker", [
  "exec", container, "psql", "-U", "postgres", "-d", "postgres", "-X", "-A", "-t", "-v", "ON_ERROR_STOP=1", "-c", cleanupSql,
]);
if (cleanup.stdout) process.stdout.write(cleanup.stdout);
if (cleanup.stderr) process.stderr.write(cleanup.stderr);
const cleanupPassed = cleanup.status === 0 && cleanup.stdout.includes("PASS all synthetic rows and transactional changes were rolled back");
const postRuntimeFunctionFingerprint = captureFunctionSnapshot();
const functionRollbackPassed = postRuntimeFunctionFingerprint === preRuntimeFunctionFingerprint;
if (!functionRollbackPassed) console.error("FAIL temporary Loading function replacement/security metadata was not rolled back");
const postVerifyPassCount = (runtime.stdout.match(/\|t\|/g) ?? []).length;
if (runtime.status !== 0 || postVerifyPassCount !== 5 || !cleanupPassed || !functionRollbackPassed) {
  console.error(`Migration post-verifier checks: ${postVerifyPassCount}/5 PASS`);
  fail("rollback-only PostgreSQL vehicle driver assignment tests failed", { stdout: "", stderr: "" });
  process.exit(1);
}
console.log("PASS candidate migration internal postcondition block");
console.log("PASS migration post-verifier 5/5");
console.log("PASS original function definitions and security metadata restored by rollback");
console.log("PASS rollback cleanup verification");
