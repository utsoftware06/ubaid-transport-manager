import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import * as ts from "typescript";

const scriptDirectory = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(scriptDirectory, "..");
const helperPath = path.join(root, "src/components/oil/tenantContext.ts");
const source = fs.readFileSync(helperPath, "utf8");
const managerSource = fs.readFileSync(path.join(root, "src/components/oil/OilManager.tsx"), "utf8");
const migrationSource = fs.readFileSync(path.join(root, "supabase/migrations/202612020001_oil_owned_store_per_adda_unique.sql"), "utf8");
const provisioningMigrationSource = fs.readFileSync(path.join(root, "supabase/migrations/202612030001_oil_owned_store_auto_provision.sql"), "utf8");
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
});
const helperModule = { exports: {} };
new Function("exports", "module", compiled.outputText)(helperModule.exports, helperModule);

const { resolveOilTargetAddaId, resolveOwnedOilStore } = helperModule.exports;

assert.equal(resolveOilTargetAddaId("adda_admin", "adda-a", "adda-b"), "adda-a");
assert.equal(resolveOilTargetAddaId("super_admin", null, ""), "");
assert.equal(resolveOilTargetAddaId("super_admin", "profile-adda", "adda-b"), "adda-b");
assert.equal(resolveOilTargetAddaId("operator", "adda-a", "adda-b"), "");

const ownActive = { id: "own", addaId: "adda-a", shopType: "adda_owned", isActive: true };
const ownInactive = { ...ownActive, id: "inactive", isActive: false };
const otherActive = { ...ownActive, id: "other", addaId: "adda-b" };

const missing = resolveOwnedOilStore([], "adda-a");
assert.equal(missing.state, "missing");
assert.equal(missing.store, null);
assert.equal(resolveOwnedOilStore([ownActive], "adda-a").state, "active");
assert.equal(resolveOwnedOilStore([ownInactive], "adda-a").state, "inactive");

const otherTenantOnly = resolveOwnedOilStore([otherActive], "adda-a");
assert.equal(otherTenantOnly.state, "missing");
assert.equal(otherTenantOnly.store, null);
const duplicate = resolveOwnedOilStore([ownInactive, ownActive], "adda-a");
assert.equal(duplicate.state, "duplicate");
assert.equal(duplicate.store, null);

for (const table of ["oil_shops", "oil_products", "vehicles", "parties", "oil_purchases", "oil_stock_movements", "oil_vehicle_entries", "oil_external_sales", "oil_supplier_bills", "expenses"]) {
  assert.match(managerSource, new RegExp(`from\\("${table}"\\)[^\\n]*?\\.eq\\("adda_id", targetAddaId\\)`), `${table} read is explicitly Adda-scoped`);
}
assert.match(managerSource, /requestId !== loadRequestRef\.current/, "stale tenant loads are ignored");
const expectedTabs = ["dashboard", "shops", "account", "products", "store", "vehicle", "sales", "stock", "history"];
for (const tab of expectedTabs) {
  assert.ok(managerSource.includes(`"${tab}"`), `${tab} remains in the Oil navigation`);
  assert.ok(managerSource.includes(`tab==="${tab}"`), `${tab} remains connected to its view`);
}
assert.match(managerSource, /const needsStore=name==="sales"\|\|name==="stock"/, "only stock ledger and external sales require an active owned store");
assert.match(managerSource, /ownStoreEnabled=\{Boolean\(ownStore\?\.isActive\)\}/, "vehicle oil receives the selected Adda's owned-store state");
assert.match(managerSource, /storeState === "duplicate"/, "duplicate owned-store configuration fails closed");
assert.match(managerSource, /resolveOwnedOilStore\(shops, addaId\)/, "owned-store resolution uses the selected Adda context");
assert.match(migrationSource, /CREATE UNIQUE INDEX oil_shops_one_adda_owned_per_adda_uidx[\s\S]*WHERE shop_type = 'adda_owned'/, "database index prevents duplicate owned stores per Adda");
assert.match(migrationSource, /DO \$migration\$[\s\S]*?END;\s*\$migration\$;/, "migration anonymous block is terminated");

assert.match(provisioningMigrationSource, /REQUIRES_202612020001_UNIQUE_INDEX/, "provisioning requires the existing owned-store uniqueness migration");
assert.match(provisioningMigrationSource, /CREATE OR REPLACE FUNCTION public\.ut_provision_default_owned_oil_store[\s\S]*SECURITY DEFINER[\s\S]*SET search_path = pg_catalog/, "internal provisioning helper has a fixed safe search_path");
assert.match(provisioningMigrationSource, /shop\.adda_id = p_adda_id[\s\S]*shop\.shop_type = 'adda_owned'[\s\S]*RETURN;/, "existing Adda store rows are preserved on repeat provisioning");
assert.match(provisioningMigrationSource, /ON CONFLICT \(adda_id\) WHERE \(shop_type = 'adda_owned'\) DO NOTHING/, "concurrent provisioning cannot create a second owned store");
assert.match(provisioningMigrationSource, /WHEN unique_violation[\s\S]*v_suffix := v_suffix \+ 1/, "existing shop-name collisions are retried without changing supplier records");
assert.match(provisioningMigrationSource, /REVOKE ALL ON FUNCTION public\.ut_provision_default_owned_oil_store\(uuid\)[\s\S]*FROM PUBLIC, anon, authenticated, service_role/, "internal helper is not directly executable by client roles");
assert.match(provisioningMigrationSource, /CREATE TRIGGER addas_create_default_owned_oil_store\s+AFTER INSERT ON public\.addas[\s\S]*EXECUTE FUNCTION public\.ut_adda_create_default_owned_oil_store\(\)/, "every newly inserted Adda provisions its own store");
assert.match(provisioningMigrationSource, /FOR adda_row IN[\s\S]*SELECT adda\.id[\s\S]*FROM public\.addas[\s\S]*PERFORM public\.ut_provision_default_owned_oil_store\(adda_row\.id\)/, "existing Addas are backfilled idempotently");
assert.doesNotMatch(provisioningMigrationSource, /DELETE FROM public\.oil_shops|UPDATE public\.oil_shops/i, "provisioning never deletes or rewrites existing Oil shop records");

console.log("Oil tenant context and scope checks passed.");
