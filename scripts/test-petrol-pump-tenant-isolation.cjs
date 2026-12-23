/* eslint-disable @typescript-eslint/no-require-imports -- This regression harness intentionally runs as CommonJS. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const ts = require("typescript");

const root = path.join(__dirname, "..");
const sourcePath = path.join(root, "src", "components", "petrolPumps", "tenantScope.ts");
const source = fs.readFileSync(sourcePath, "utf8");
const compiled = ts.transpileModule(source, {
  compilerOptions: {
    module: ts.ModuleKind.CommonJS,
    target: ts.ScriptTarget.ES2020,
  },
}).outputText;
const sandbox = { exports: {}, module: { exports: {} } };
sandbox.module.exports = sandbox.exports;
vm.runInNewContext(compiled, sandbox, { filename: sourcePath });
const {
  canManagePetrolPumpForAdda,
  isCurrentPetrolPumpRequest,
  resolvePetrolPumpTenantScope,
} = sandbox.module.exports;

const context = (overrides = {}) => ({
  profileReady: true,
  profileActive: true,
  role: "adda_admin",
  ownAddaId: "adda-a",
  selectedAddaId: null,
  ...overrides,
});
const migration = fs.readFileSync(
  path.join(root, "supabase", "migrations", "202612090002_petrol_pump_tenant_ownership.sql"),
  "utf8"
);
const pumpsUi = fs.readFileSync(
  path.join(root, "src", "components", "petrolPumps", "PetrolPumps.tsx"),
  "utf8"
);
const paymentsUi = fs.readFileSync(
  path.join(root, "src", "components", "petrolPumpPayments", "PetrolPumpPayments.tsx"),
  "utf8"
);

function expectMigration(pattern, label) {
  assert.ok(pattern.test(migration), `migration contract missing: ${label}`);
}

assert.doesNotMatch(migration, /pg_catalog\.coalesce\s*\(/i,
  "COALESCE is used as PostgreSQL special syntax, not a schema-qualified function");
expectMigration(/pg_catalog\.lower\(COALESCE\(qual,''\)\)/i, "valid normalization of the existing SELECT policy expression");
expectMigration(/pg_catalog\.lower\(COALESCE\(with_check,''\)\)/i, "valid normalization of the existing WITH CHECK policy expression");

const addaAScope = resolvePetrolPumpTenantScope(context());
assert.equal(addaAScope.allowed, true);
assert.equal(addaAScope.filterAddaId, "adda-a");
assert.equal(canManagePetrolPumpForAdda(addaAScope, "adda-a"), true);
assert.equal(canManagePetrolPumpForAdda(addaAScope, "adda-b"), false);

const addaBScope = resolvePetrolPumpTenantScope(
  context({ role: "adda_admin", ownAddaId: "adda-b" })
);
assert.equal(addaBScope.filterAddaId, "adda-b");
assert.equal(canManagePetrolPumpForAdda(addaBScope, "adda-a"), false);
assert.equal(canManagePetrolPumpForAdda(addaBScope, "adda-b"), true);

const inactiveScope = resolvePetrolPumpTenantScope(context({ profileActive: false }));
assert.equal(inactiveScope.allowed, false);
assert.equal(canManagePetrolPumpForAdda(inactiveScope, "adda-a"), false);

const unreadyScope = resolvePetrolPumpTenantScope(context({ profileReady: false }));
assert.equal(unreadyScope.allowed, false);
assert.equal(unreadyScope.filterAddaId, null);

const operatorScope = resolvePetrolPumpTenantScope(context({ role: "operator" }));
assert.equal(operatorScope.allowed, true);
assert.equal(operatorScope.filterAddaId, "adda-a");
assert.equal(operatorScope.canManage, false);
assert.equal(canManagePetrolPumpForAdda(operatorScope, "adda-a"), false);

const superAdminAllScope = resolvePetrolPumpTenantScope(
  context({ role: "super_admin", ownAddaId: null, selectedAddaId: null })
);
assert.equal(superAdminAllScope.allowed, true);
assert.equal(superAdminAllScope.filterAddaId, null);
assert.equal(superAdminAllScope.requiresAddaSelectionForChanges, true);
assert.equal(canManagePetrolPumpForAdda(superAdminAllScope, "adda-a"), false);

const superAdminSelectedScope = resolvePetrolPumpTenantScope(
  context({ role: "super_admin", ownAddaId: null, selectedAddaId: "adda-b" })
);
assert.equal(canManagePetrolPumpForAdda(superAdminSelectedScope, "adda-b"), true);
assert.equal(canManagePetrolPumpForAdda(superAdminSelectedScope, "adda-a"), false);
assert.equal(canManagePetrolPumpForAdda(superAdminSelectedScope, null), false);

assert.equal(isCurrentPetrolPumpRequest(8, 9), false);
assert.equal(isCurrentPetrolPumpRequest(9, 9), true);

// UI scope is defense in depth; database RLS/triggers remain authoritative.
assert.match(pumpsUi, /\.eq\("adda_id",\s*scope\.filterAddaId\)/);
assert.match(pumpsUi, /insert\(\{\s*\.\.\.payload,\s*adda_id:\s*scope\.filterAddaId\s*\}\)/);
assert.match(pumpsUi, /\.eq\("adda_id",\s*row\.addaId\)/);
assert.match(paymentsUi, /\.eq\("adda_id",\s*tenantScope\.filterAddaId\)/);
assert.match(paymentsUi, /\.in\("petrol_pump_id",\s*pumpIds\)/);
assert.match(pumpsUi, /isCurrentPetrolPumpRequest\(requestId,\s*dataRequestRef\.current\)/);

expectMigration(/ADD COLUMN adda_id uuid/i, "Adda ownership column");
expectMigration(/FOREIGN KEY \(adda_id\) REFERENCES public\.addas\(id\)/i, "Adda foreign key");
expectMigration(/SET adda_id=public\.ut_diesel_pump_source_adda\(pump\.id\)/i, "relationship-only legacy backfill");
expectMigration(/CREATE POLICY petrol_pumps_tenant_select[\s\S]+?ut_can_access_petrol_pump/i, "tenant-scoped pump SELECT policy");
expectMigration(/CREATE POLICY petrol_pumps_tenant_insert[\s\S]+?ut_can_manage_petrol_pump_adda/i, "authorized Adda pump INSERT policy");
expectMigration(/CREATE POLICY petrol_pumps_tenant_update[\s\S]+?ut_can_access_petrol_pump[\s\S]+?ut_can_manage_petrol_pump_adda/i, "scoped pump UPDATE policy");
expectMigration(/CREATE POLICY petrol_pumps_tenant_delete[\s\S]+?ut_can_access_petrol_pump/i, "scoped pump DELETE policy");
expectMigration(/NOT COALESCE\(actor_active,false\)/i, "active-profile authorization");
expectMigration(/actor_role='adda_admin' AND actor_adda=p_adda_id/i, "own-Adda Admin authorization");
expectMigration(/IF actor_role='super_admin' THEN RETURN public\.is_super_admin\(\); END IF/i, "Super Admin authorization helper");
expectMigration(/actor_role='operator' AND COALESCE\(p_for_write,false\) THEN RETURN false/i, "operator write denial");
expectMigration(/CREATE TRIGGER petrol_pumps_ownership_guard/i, "server-side pump ownership guard");
expectMigration(/COALESCE\(auth\.role\(\),''\)='service_role'[\s\S]+?NEW\.adda_id/i, "service-role insert requires explicit valid Adda");
expectMigration(/CREATE TRIGGER diesel_entries_petrol_pump_owner_insert/i, "Diesel source ownership insert guard");
expectMigration(/CREATE POLICY diesel_entries_petrol_pump_owner_select[\s\S]+?AS RESTRICTIVE/i, "restrictive Diesel visibility policy");
expectMigration(/CREATE OR REPLACE FUNCTION public\.ut_phase6b_can_read_petrol_pump_payment/i, "tenant-aware payment read helper");
expectMigration(/CREATE OR REPLACE FUNCTION public\.ut_can_access_petrol_pump_payment_allocation/i, "tenant-aware allocation read helper");
expectMigration(/SET search_path=''/i, "fixed empty search path for definer functions");
expectMigration(/REVOKE ALL ON FUNCTION public\.ut_can_access_petrol_pump/i, "helper execute ACL reset");
expectMigration(/GRANT EXECUTE ON FUNCTION public\.ut_can_access_petrol_pump\(uuid,boolean\) TO authenticated/i, "minimum authenticated helper grant");
assert.doesNotMatch(migration, /UPDATE\s+public\.(?:diesel_entries|petrol_pump_payments|petrol_pump_payment_allocations|cashbook_entries)/i,
  "ownership migration must not rewrite accounting rows");

console.log("PASS: Adda A/B frontend scope, operator/inactive restrictions, explicit Super Admin write context, stale request generation, and database migration contract assertions.");
