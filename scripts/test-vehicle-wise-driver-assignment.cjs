const fs = require("node:fs");
const path = require("node:path");
const ts = require("typescript");

const root = path.resolve(__dirname, "..");
const read = (relativePath) => fs.readFileSync(path.join(root, relativePath), "utf8");
let passed = 0;

function check(name, condition) {
  if (!condition) {
    console.error(`FAIL ${name}`);
    process.exitCode = 1;
    return;
  }
  passed += 1;
  console.log(`PASS ${name}`);
}

const helperSource = read("src/lib/drivers/vehicleDriverSelection.ts");
const helperModule = { exports: {} };
const helperJs = ts.transpileModule(helperSource, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
}).outputText;
new Function("module", "exports", helperJs)(helperModule, helperModule.exports);
const { initialVehicleDriverIds, uniqueDriverIds, updateDriverSelection } = helperModule.exports;

const loadingDriverNamesSource = read("src/lib/loading/loadingDriverNames.ts");
const loadingDriverNamesModule = { exports: {} };
const loadingDriverNamesJs = ts.transpileModule(loadingDriverNamesSource, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
}).outputText;
new Function("module", "exports", loadingDriverNamesJs)(loadingDriverNamesModule, loadingDriverNamesModule.exports);
const { getLoadingDriverNames } = loadingDriverNamesModule.exports;

check("empty vehicle assignment starts with no drivers", initialVehicleDriverIds({ isEditing: false, assignedDriverIds: [] }).length === 0);
check("one current assignment is automatically selected", JSON.stringify(initialVehicleDriverIds({ isEditing: false, assignedDriverIds: ["driver-a"] })) === JSON.stringify(["driver-a"]));
check("two current assignments are both selected", JSON.stringify(initialVehicleDriverIds({ isEditing: false, assignedDriverIds: ["driver-a", "driver-b"] })) === JSON.stringify(["driver-a", "driver-b"]));
check("more than two assignments are all selected", JSON.stringify(initialVehicleDriverIds({ isEditing: false, assignedDriverIds: ["a", "b", "c", "d"] })) === JSON.stringify(["a", "b", "c", "d"]));
check("duplicate current assignments are removed", JSON.stringify(uniqueDriverIds(["a", "a", "b", "", "b"])) === JSON.stringify(["a", "b"]));
check("editing restores saved drivers instead of current assignments", JSON.stringify(initialVehicleDriverIds({ isEditing: true, savedDriverIds: ["old-a", "old-b"], legacyDriverId: "old-a", assignedDriverIds: ["current-c"] })) === JSON.stringify(["old-a", "old-b"]));
check("editing an older single-driver record falls back to its saved primary driver", JSON.stringify(initialVehicleDriverIds({ isEditing: true, savedDriverIds: [], legacyDriverId: "legacy", assignedDriverIds: ["new"] })) === JSON.stringify(["legacy"]));
check("selection toggle adds without duplicates and removes exact driver", JSON.stringify(updateDriverSelection(["a", "a"], "b", true)) === JSON.stringify(["a", "b"]) && JSON.stringify(updateDriverSelection(["a", "b"], "a", false)) === JSON.stringify(["b"]));
check("Bilty Loading card shows its persisted single driver", JSON.stringify(getLoadingDriverNames({ selections: [{ driver_id: "saved-a", position: 1, drivers: { name: "Saved Driver" } }] })) === JSON.stringify(["Saved Driver"]));
check("Bilty Loading card shows every persisted driver in saved order", JSON.stringify(getLoadingDriverNames({ selections: [{ driver_id: "saved-b", position: 2, drivers: [{ name: "Second Driver" }] }, { driver_id: "saved-a", position: 1, drivers: { name: "First Driver" } }, { driver_id: "saved-a", position: 3, drivers: { name: "Duplicate Row" } }] })) === JSON.stringify(["First Driver", "Second Driver"]));
check("multiple Loadings retain separate driver lists", JSON.stringify([{ selections: [{ driver_id: "a", position: 1, drivers: { name: "Alpha" } }] }, { selections: [{ driver_id: "b", position: 1, drivers: { name: "Beta" } }, { driver_id: "c", position: 2, drivers: { name: "Gamma" } }] }].map((loading) => getLoadingDriverNames(loading))) === JSON.stringify([["Alpha"], ["Beta", "Gamma"]]));
check("legacy Loading uses saved primary driver only when no multi-driver rows exist", JSON.stringify(getLoadingDriverNames({ selections: [], legacyDriverName: "Historical Driver" })) === JSON.stringify(["Historical Driver"]));
check("Loading with no persisted driver returns empty for the translated empty state", getLoadingDriverNames({ selections: [], legacyDriverName: null }).length === 0 && read("src/i18n/translations.ts").includes('noDriverAssigned: "No driver assigned"') && read("src/i18n/translations.ts").includes('noDriverAssigned: "کوئی ڈرائیور مقرر نہیں"'));
check("saved selection rows take precedence over the legacy primary and do not use current assignments", JSON.stringify(getLoadingDriverNames({ selections: [{ driver_id: "historical", position: 1, drivers: { name: "Historical Driver" } }], legacyDriverName: "Different Primary" })) === JSON.stringify(["Historical Driver"]));
check("saved selection rows with no visible valid driver do not fall back to a different legacy name", getLoadingDriverNames({ selections: [{ driver_id: "selection-without-visible-relation", position: 1, drivers: null }], legacyDriverName: "Different Historical Driver" }).length === 0);

const loadingPage = read("src/app/(dashboard)/loading/page.tsx");
const loadingForm = read("src/components/loading/LoadingForm.tsx");
const expensesPage = read("src/app/(dashboard)/expenses/page.tsx");
const expensesForm = read("src/components/expenses/ExpenseForm.tsx");
const biltyManager = read("src/components/bilty/BiltyManager.tsx");
const migration = read("supabase/migrations/202612220001_vehicle_wise_multi_driver_voucher_assignments.sql");
const scopeFixMigration = read("supabase/migrations/202612220002_manual_voucher_driver_selection_rpc_scope_fix.sql");
const preflight = read("supabase/preflight/20261222_vehicle_wise_multi_driver_voucher_assignments_preflight.sql");
const postVerify = read("supabase/preflight/20261222_vehicle_wise_multi_driver_voucher_assignments_post_verify.sql");
const scopeFixPreflight = read("supabase/preflight/20261222_manual_voucher_driver_selection_rpc_scope_fix_preflight.sql");
const scopeFixPostVerify = read("supabase/preflight/20261222_manual_voucher_driver_selection_rpc_scope_fix_post_verify.sql");

check("Loading fetch is scoped to selected vehicle and Adda current assignments", loadingPage.includes('.from("driver_vehicle_assignments")') && loadingPage.includes('.eq("adda_id", addaId)') && loadingPage.includes('.eq("vehicle_id", nextVehicleId)') && loadingPage.includes('.is("end_date", null)'));
check("Loading form presents a multi-select driver list", loadingForm.includes("VehicleAssignedDriverSelector") && loadingForm.includes("driverIds") && loadingForm.includes("assignedDriverIds"));
check("Loading saves the complete selection through the protected RPC", loadingPage.includes('rpc("sync_loading_driver_selections"') && loadingPage.includes("p_driver_ids: driverIds"));
check("Loading edit restores persisted selections before the legacy primary fallback", loadingPage.includes("loading.loading_driver_selections") && loadingPage.includes("legacyDriverId: loading.driver_id"));
check("Manual Voucher fetch is scoped to selected vehicle and Adda current assignments", expensesPage.includes('.from("driver_vehicle_assignments")') && expensesPage.includes(".eq(\"adda_id\", addaId)") && expensesPage.includes(".eq(\"vehicle_id\", nextVehicleId)") && expensesPage.includes('.is("end_date", null)'));
check("Manual and Manual Chakkar form share the multi-driver selector", expensesPage.includes("VehicleAssignedDriverSelector") && expensesPage.includes("manualDriverIds"));
check("Manual Voucher persists all drivers after the existing protected draft save", expensesPage.includes('rpc("sync_manual_voucher_driver_selections"') && expensesPage.includes("p_driver_ids: manualDriverIds"));
check("Manual Voucher edit restores saved driver links and falls back to the legacy primary", expensesPage.includes("manual_voucher_driver_selections") && expensesPage.includes("savedDriverIds: detail.driver_ids") && expensesPage.includes("legacyDriverId: detail.driver_id"));
check("Bilty Voucher Loading query fetches saved multi-driver names through RLS", expensesPage.includes("loading_driver_selections(driver_id, position, drivers(name))") && expensesPage.includes('async function loadLoadings(') && (expensesPage.match(/\.select\(loadingSelect\)/g) ?? []).length >= 2 && expensesPage.includes('.from("loadings")'));
check("Bilty Voucher Loading cards display saved multi-driver names with legacy fallback", expensesForm.includes("getLoadingDriverNames") && expensesForm.includes("t(\"expenses.form.noDriverAssigned\")"));
check("switching Movement Groups reloads Loading records with driver selections", expensesPage.includes("async function handleMovementGroupSelection") && expensesPage.includes("prepareMovementGroupLoadings(group.id)") && expensesPage.includes("const refreshedLoadings = await loadLoadings(groupBookingIds)"));
check("Bilty create/edit form renders the shared Assigned Drivers selector under vehicle details", biltyManager.includes("<FormSectionHeading icon={Truck} title={t(\"bilty.sections.vehicle\")} />") && biltyManager.includes("<VehicleAssignedDriverSelector") && biltyManager.includes("onChange={setSelectedDriverIds}"));
check("Bilty driver options and current assignments are scoped to the active Adda and selected vehicle", biltyManager.includes('.from("drivers").select("id, adda_id, name").eq("adda_id", otherAddaTenantId)') && biltyManager.includes('.from("driver_vehicle_assignments")') && biltyManager.includes('.eq("adda_id", form.addaId)') && biltyManager.includes('.eq("vehicle_id", effectiveVehicleId)') && biltyManager.includes('.is("end_date", null)'));
check("new Bilty automatically selects all current vehicle drivers", biltyManager.includes("initialVehicleDriverIds({") && biltyManager.includes("isEditing: false,") && biltyManager.includes("assignedDriverIds: returnedDriverIds"));
check("Bilty edit restores saved Loading selections before legacy driver_id fallback without current-assignment fallback", biltyManager.includes('loading_driver_selections(driver_id, position)') && biltyManager.includes("legacyDriverId: linkedLoading?.driver_id ?? null") && biltyManager.includes("assignedDriverIds: [],"));
check("Bilty edit validates restored drivers against the freshly loaded Adda-scoped list", biltyManager.includes("addaDriversRef.current.some((driver) => driver.id === driverId && driver.adda_id === bilty.adda_id)"));
check("Bilty create and edit persist selections through protected Loading RPC", (biltyManager.match(/rpc\("sync_loading_driver_selections"/g) ?? []).length >= 2 && biltyManager.includes("p_loading_id: targetLoadingId") && biltyManager.includes("p_driver_ids: selectedDriverIds"));
check("authorized manual same-Adda selection remains available if current-assignment lookup fails", !biltyManager.includes("if (selectionCanBeSaved && driverAssignmentError)") && biltyManager.includes("selectedDriverIds.some((driverId) => !activeAddaDriverIds.has(driverId))"));
check("older Bilty without a linked Loading does not infer current drivers or claim selections can be saved", biltyManager.includes("editingId && linkedLoadingId === null") && biltyManager.includes("bilty.messages.loadingDriverSelectionUnavailable"));
check("migration persists complete Loading and Manual driver lists", migration.includes("CREATE TABLE public.loading_driver_selections") && migration.includes("CREATE TABLE public.manual_voucher_driver_selections"));
check("migration restricts direct writes and keeps Adda-filtered reads", migration.includes("ENABLE ROW LEVEL SECURITY") && migration.includes("FOR SELECT TO authenticated") && migration.includes("GRANT SELECT") && migration.includes("REVOKE ALL ON TABLE"));
check("protected sync RPCs validate active Adda and source context", migration.includes("public.ut_other_adda_authorize(p_adda_id,false)") && migration.includes("LOADING_DRIVER_SELECTION_SOURCE_NOT_AUTHORIZED") && migration.includes("MANUAL_VOUCHER_DRIVER_SELECTION_SOURCE_NOT_AUTHORIZED"));
check("Loading tenant resolver supports booking-linked and bookingless same-Adda records", migration.includes("CASE WHEN loading.booking_id IS NULL THEN vehicle.adda_id ELSE booking.adda_id END AS effective_adda_id") && migration.includes("source_row.driver_adda_id IS DISTINCT FROM source_row.effective_adda_id") && migration.includes("public.ut_resolve_loading_driver_selection_adda(loading.id)"));
check("legacy Voucher fallback requires one unique primary linked Loading", migration.includes("source_loading_count<>1") && migration.includes("source_loadings_match IS DISTINCT FROM true") && migration.includes("voucher_row.loading_id IS DISTINCT FROM p_loading_id") && migration.includes("voucher_row.voucher_source IS NOT NULL") && migration.includes("voucher_row.movement_group_id IS NOT NULL") && migration.includes("detail.voucher_id=voucher_row.id"));
check("all Voucher-linked Loading vehicle and driver Addas are validated", migration.includes("linked_driver.adda_id IS NOT DISTINCT FROM") && migration.includes("source_loadings_valid IS DISTINCT FROM true") && migration.includes("UNION\n      SELECT voucher_loading.loading_id"));
check("Loading backfill, guard and protected RPC use the scoped resolver", (migration.match(/public\.ut_resolve_loading_driver_selection_adda\(p_loading_id\)/g) ?? []).length >= 2 && migration.includes("public.ut_resolve_loading_driver_selection_adda(loading.id)") && migration.includes("public.ut_resolve_loading_driver_selection_adda(bigint)"));
const loadingBackfill = migration.slice(migration.indexOf("-- Preserve the existing singular driver_id"), migration.indexOf("INSERT INTO public.manual_voucher_driver_selections"));
check("legacy Loading backfill adds selection rows without rewriting primary driver IDs", loadingBackfill.includes("INSERT INTO public.loading_driver_selections") && !/\bUPDATE\s+public\.loadings\b/i.test(loadingBackfill));
check("bookingless Loading preflight applies the same strict Voucher fallback", preflight.includes("source_set.source_loading_count=1") && preflight.includes("source_set.source_loadings_valid IS TRUE") && preflight.includes("ambiguous_loading_primary_count"));
check("private resolver security and fallback behavior are post-verified", postVerify.includes("loading_context_helper") && postVerify.includes("has_function_privilege('authenticated',loading_context_helper,'EXECUTE')") && postVerify.includes("source_loading_count<>1") && postVerify.includes("linked_driver.adda_id IS NOT DISTINCT FROM"));
check("migration preflight and postconditions cover required state", preflight.includes("existing primary drivers have verifiable same-Adda context") && postVerify.includes("legacy primary selections backfilled") && postVerify.includes("loading_context_helper") && migration.includes("VEHICLE_DRIVER_ASSIGNMENT_ACL_POSTCONDITION_FAILED"));
check("manual selection scope repair stores Voucher source fields in local variables", scopeFixMigration.includes("source_loading_id bigint") && scopeFixMigration.includes("source_movement_group_id uuid") && scopeFixMigration.includes("OR source_loading_id IS NOT NULL OR source_movement_group_id IS NOT NULL") && !scopeFixMigration.includes("OR voucher.loading_id IS NOT NULL OR voucher.movement_group_id IS NOT NULL"));
check("manual selection scope repair preserves authorization, draft, duplicate and Adda checks", scopeFixMigration.includes("public.ut_other_adda_authorize(p_adda_id,false)") && scopeFixMigration.includes("MANUAL_VOUCHER_DRIVER_SELECTION_LIST_INVALID") && scopeFixMigration.includes("MANUAL_VOUCHER_DRIVER_SELECTION_DRIVER_ADDA_MISMATCH") && scopeFixMigration.includes("source_status IS DISTINCT FROM 'draft'"));
check("manual selection scope repair verifies owner, SECURITY DEFINER, fixed search_path and ACL", scopeFixMigration.includes("prosecdef") && scopeFixMigration.includes("search_path=\"\"") && scopeFixMigration.includes("authenticated','postgres','service_role") && scopeFixMigration.includes("MANUAL_VOUCHER_DRIVER_SELECTION_RPC_SCOPE_FIX_POSTCONDITION_FAILED"));
check("manual selection scope repair has read-only preflight/post-verifier and transaction wrapper", scopeFixPreflight.includes("exact function signature exists once") && scopeFixPostVerify.includes("context rejection uses selected locals") && scopeFixMigration.startsWith("BEGIN;") && scopeFixMigration.trimEnd().endsWith("COMMIT;"));
check("rollback-only runtime harness targets only the verified local Docker container", read("scripts/test-vehicle-wise-driver-assignment-runtime.cjs").includes("supabase_db_ubaid-transport-manager") && read("scripts/test-vehicle-wise-driver-assignment-runtime.cjs").includes("ROLLBACK;"));

console.log(`Vehicle-wise driver assignment source checks: ${passed} passed.`);
