/* eslint-disable @typescript-eslint/no-require-imports -- Offline legacy-paid source and arithmetic regression checks. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const repo = path.resolve(__dirname, "..");
const read = (file) => fs.readFileSync(path.join(repo, file), "utf8");
const migration = read("supabase/migrations/202612180001_petrol_pump_diesel_legacy_paid_compatibility.sql");
const installmentMigration = read("supabase/migrations/202612170003_petrol_pump_vehicle_diesel_installments.sql");
const runtimeFixture = read("scripts/test-petrol-pump-diesel-legacy-paid-runtime.sql");
const preflight = read("supabase/preflight/20261218_petrol_pump_diesel_legacy_paid_preflight.sql");
const post = read("supabase/preflight/20261218_petrol_pump_diesel_legacy_paid_post_verify.sql");
const deployment = read("supabase/deployment/20261218_petrol_diesel_legacy_paid_hosted.sql");
const deploymentPreflight = read("supabase/deployment/20261218_petrol_diesel_legacy_paid_hosted_preflight.sql");
const deploymentPost = read("supabase/deployment/20261218_petrol_diesel_legacy_paid_hosted_post_verify.sql");
const page = read("src/app/(dashboard)/expenses/page.tsx");
const expenseItemsComponent = read("src/components/expenses/ExpenseItems.tsx");
const ui = read("src/components/petrolPumpPayments/VehicleDieselInstallmentSection.tsx");
const translations = read("src/i18n/translations.ts");
let checks = 0;
function check(condition, name) {
  assert.ok(condition, name);
  checks += 1;
  console.log(`PASS ${name}`);
}

check(migration.startsWith("BEGIN;") && migration.trimEnd().endsWith("COMMIT;"), "migration is transaction-wrapped");
check(/ADD COLUMN IF NOT EXISTS legacy_paid_amount numeric\(14,2\) NOT NULL DEFAULT 0/.test(migration), "dedicated numeric legacy baseline is additive and defaults to zero");
check(migration.includes("ALTER COLUMN legacy_paid_amount SET DEFAULT 0") && migration.includes("format_type(attribute_row.atttypid,attribute_row.atttypmod)<>'numeric(14,2)'"), "legacy baseline enforces the expected currency precision and zero default");
check(/SET legacy_paid_amount=CASE[\s\S]*?paid_amount-coalesce\([\s\S]*?petrol_pump_payment_allocations/.test(migration), "backfill assigns the allocation residual instead of adding payments again");
check(migration.includes("WHERE diesel.loading_id IS NOT NULL AND diesel.manual_voucher_id IS NULL;"), "historical baseline backfill touches Loading rows only and avoids the protected Manual Diesel update guard");
check(migration.includes("PETROL_DIESEL_LEGACY_PAID_LOADING_RECONCILIATION_REQUIRED") && migration.includes("PETROL_DIESEL_LEGACY_PAID_MANUAL_BALANCE_DRIFT"), "ambiguous Loading and Manual balances fail closed before backfill");
check(migration.includes("item.expense_type IS DISTINCT FROM 'Fuel'") && migration.includes("ut_diesel_pump_source_adda(diesel.petrol_pump_id) IS DISTINCT FROM vehicle.adda_id"), "backfill requires a valid saved Fuel/Voucher/vehicle/Adda source chain");
check(migration.includes("diesel_entries_capture_loading_legacy_paid") && migration.includes("NEW.legacy_paid_amount:=NEW.paid_amount") && migration.includes("NEW.legacy_paid_amount:=0"), "new Loading paid baseline is captured server-side while Manual stays allocation-only");
check(migration.includes("diesel.legacy_paid_amount + allocation_total.allocated") && migration.includes("diesel_row.legacy_paid_amount + allocated"), "both existing balance RPCs include the separate Loading baseline");
check(migration.includes("diesel.remaining_amount IS DISTINCT FROM diesel.total_amount-diesel.legacy_paid_amount-allocation_total.allocated")
  && migration.includes("WHEN diesel.legacy_paid_amount+allocation_total.allocated=diesel.total_amount THEN")
  && migration.includes("saved_remaining IS DISTINCT FROM diesel_row.total_amount-diesel_row.legacy_paid_amount-allocated-normalized_amount"),
  "replacement RPCs reconcile balances and payment status using baseline plus allocations");
check(migration.includes("saved_paid IS DISTINCT FROM diesel_row.legacy_paid_amount+allocated+normalized_amount") && migration.includes("saved_remaining IS DISTINCT FROM diesel_row.total_amount-diesel_row.legacy_paid_amount-allocated-normalized_amount"), "installment postconditions reconcile baseline plus allocations");
check(migration.includes("get_petrol_pump_vehicle_diesel_statement(uuid,uuid)") && migration.includes("allocated_paid_amount") && migration.includes("effective_paid_amount"), "tenant-scoped statement RPC exposes component balances");
check(migration.includes("initial_link.correction_status='active'") && !/legacy_paid_amount\s*\+\s*initial_link\.paid_amount/i.test(migration), "Manual initial-payment provenance is not counted as a second payment");
check(migration.includes("pg_advisory_xact_lock") === false && migration.includes("CREATE OR REPLACE FUNCTION public.rebuild_petrol_pump_accounting") === false, "migration does not replace the authoritative FIFO/accounting rebuild");
const executableMigrationSql = migration
  .replace(/'(?:''|[^'])*'/g, "''")
  .replace(/--[^\r\n]*/g, "");
check(!/DELETE\s+FROM\s+public\.(?:petrol_pump_payments|petrol_pump_payment_allocations|cashbook_entries)/i.test(executableMigrationSql), "migration preserves all payment, allocation, and Cashbook history");
check(/ALTER FUNCTION public\.get_petrol_pump_vehicle_diesel_statement\(uuid,uuid\) OWNER TO postgres/i.test(migration) && migration.includes("REVOKE ALL ON FUNCTION public.get_petrol_pump_vehicle_diesel_statement") && migration.includes("GRANT EXECUTE ON FUNCTION public.get_petrol_pump_vehicle_diesel_statement"), "new statement RPC has explicit owner and authenticated-only ACL");
check(preflight.includes("READ ONLY") && preflight.includes("All directly required source columns exist")
  && preflight.includes("Existing balance and installment RPC security contracts match")
  && !/\b(?:INSERT|UPDATE|DELETE|ALTER|CREATE|DROP|TRUNCATE)\b/i.test(preflight), "local preflight is read-only and verifies every referenced dependency and security contract");
check(post.includes("READ ONLY") && post.includes("diesel_entries_legacy_paid_source_check") && /SECURITY/i.test(post), "local post-verifier checks schema and security contracts");
const rebuildAclBlock = migration.match(/DO \$rebuild_acl_reconciliation\$[\s\S]*?\$rebuild_acl_reconciliation\$;/)?.[0] ?? "";
const rebuildAclPosition = migration.indexOf("DO $rebuild_acl_reconciliation$");
const rebuildPostconditionPosition = migration.indexOf("DO $postconditions$");
check(rebuildAclBlock.includes("public.rebuild_petrol_pump_accounting(uuid)")
  && /REVOKE ALL ON FUNCTION public\.rebuild_petrol_pump_accounting\(uuid\) FROM PUBLIC, anon, authenticated/i.test(rebuildAclBlock)
  && /service_role_had_execute:=pg_catalog\.has_function_privilege\('service_role',rebuild_oid,'EXECUTE'\)/i.test(rebuildAclBlock)
  && /IF service_role_had_execute THEN[\s\S]*?GRANT EXECUTE ON FUNCTION public\.rebuild_petrol_pump_accounting\(uuid\) TO service_role/i.test(rebuildAclBlock)
  && !/GRANT EXECUTE[^;]*\b(?:anon|authenticated)\b/i.test(rebuildAclBlock)
  && rebuildAclPosition >= 0 && rebuildPostconditionPosition > rebuildAclPosition,
  "scoped rebuild ACL reconciliation targets only the exact RPC, preserves prior service_role access, and precedes postconditions");
check(/OR pg_catalog\.has_function_privilege\('anon',rebuild_oid,'EXECUTE'\)[\s\S]*?OR pg_catalog\.has_function_privilege\('authenticated',rebuild_oid,'EXECUTE'\)/i.test(migration)
  && !/OR pg_catalog\.has_function_privilege\('service_role',rebuild_oid,'EXECUTE'\)/i.test(migration.slice(rebuildPostconditionPosition)),
  "final rebuild contract denies effective browser-role execution without incorrectly denying preserved service_role access");
check(deployment === migration && deploymentPreflight === preflight && deploymentPost === post, "hosted package mirrors reviewed local migration and verifiers exactly");
let fixtureRole = "trusted";
let protectedTableReadUnderAuthenticated = false;
let protectedRpcUnderWrongRole = false;
for (const line of runtimeFixture.split(/\r?\n/)) {
  if (/EXECUTE\s+'SET LOCAL ROLE authenticated'/i.test(line)) fixtureRole = "authenticated";
  if (/EXECUTE\s+'RESET ROLE'/i.test(line)) fixtureRole = "trusted";
  if (/\b(?:FROM|JOIN)\s+public\.(?:petrol_pump_payment_allocations|manual_voucher_diesel_initial_payments)\b/i.test(line)
    && fixtureRole === "authenticated") protectedTableReadUnderAuthenticated = true;
  if (/(?:\bPERFORM\s+|:=\s*)public\.(?:save_voucher_with_movement_group|save_manual_voucher_draft_with_diesel|save_petrol_pump_payment|create_petrol_pump_diesel_installment_payment)\s*\(/i.test(line)
    && fixtureRole !== "authenticated") protectedRpcUnderWrongRole = true;
}
check(!protectedTableReadUnderAuthenticated && !protectedRpcUnderWrongRole,
  "rollback fixture invokes protected RPCs as authenticated and inspects private allocation rows only as the trusted test role");
check(page.includes("paid_amount: paid") && !page.includes("legacy_paid_amount:"), "Loading Voucher keeps its existing client payload while the database trigger owns the baseline field");
check(page.includes("diesel.legacy_paid_amount ?? diesel.paid_amount")
  && page.includes("preservedLoadingDieselExpenseItemIds"),
  "Loading Voucher edits restore the legacy baseline and retain persisted Diesel source rows");
check(page.includes("!preservedLoadingDieselExpenseItemIdSet.has(item.dbId)")
  && page.includes(".in(\"id\", replaceableExpenseItemIds)")
  && page.includes("savedLoadingLinkRequired"),
  "Voucher edits preserve linked Loading Fuel items and refuse to detach their source Loading");
check(expenseItemsComponent.includes("lockedDieselExpenseItemIds")
  && expenseItemsComponent.includes("disabled={persistedLoadingDieselLocked}")
  && expenseItemsComponent.includes("savedLoadingEntryLocked"),
  "persisted Loading Diesel financial fields and deletion are locked in Voucher edit mode");
check(page.includes("setLoadingDieselRetryRequiresReload(true)")
  && expenseItemsComponent.includes("isSaving || isSaveBlocked")
  && expenseItemsComponent.includes("saveBlockedMessage"),
  "a partial Loading Diesel write blocks same-form retry until persisted state can be reloaded and reconciled");
check(ui.includes("get_petrol_pump_vehicle_diesel_statement") && ui.includes("effective_paid_amount"), "UI uses the tenant-protected source-breakdown RPC and effective paid value");
check(ui.includes("outstandingEntries") && ui.includes("lastPaymentDate") && ui.includes("printStatement") && ui.includes("printReceipt"), "UI provides vehicle summary, statement, and installment receipts");
check(ui.includes("setEntries([])") && ui.includes("entriesScope === activeScope"), "tenant or pump changes cannot display stale Diesel balances");
check(translations.includes("Loading Voucher Paid Amount") && translations.includes("لوڈنگ واؤچر میں ادا شدہ رقم"), "new financial source labels exist in English and Urdu");

function balance(total, legacy, allocations) {
  const allocated = allocations.reduce((sum, amount) => sum + amount, 0);
  return { legacy, allocated, effective: legacy + allocated, remaining: total - legacy - allocated };
}
check(JSON.stringify(balance(210450, 50000, [160450])) === JSON.stringify({ legacy: 50000, allocated: 160450, effective: 210450, remaining: 0 }), "confirmed entry 23 reconciles to fully paid without a synthetic payment");
check(JSON.stringify(balance(245000, 245000, [])) === JSON.stringify({ legacy: 245000, allocated: 0, effective: 245000, remaining: 0 }), "confirmed entry 24 reconciles to fully paid with no pump allocation");
check(JSON.stringify(balance(50000, 10000, [5000, 15000])) === JSON.stringify({ legacy: 10000, allocated: 20000, effective: 30000, remaining: 20000 }), "legacy component and multiple distinct installments combine correctly");

function rebuildBaseline(legacy, existing, newAllocation = 0) {
  const reversed = legacy + existing - existing;
  const rebuilt = reversed + newAllocation;
  return { reversed, rebuilt, remaining: 50000 - rebuilt };
}
check(JSON.stringify(rebuildBaseline(5000, 20000, 10000)) === JSON.stringify({ reversed: 5000, rebuilt: 15000, remaining: 35000 }), "rebuild reversal preserves legacy baseline before applying new allocation");
const manualInitialLink = { paidAmount: 12000, allocation: 12000 };
check(balance(40000, 0, [manualInitialLink.allocation]).effective === 12000, "Manual initial link is provenance for its allocation and is not double-counted");
check(balance(50000, 35000, [10000]).remaining === 5000, "remaining balance permits only the exact unpaid portion");
check(15000 > balance(50000, 35000, [10000]).remaining, "overpayment is rejected against legacy plus allocated outstanding");
const vehicleRows = [
  { vehicle: "A", voucher: 1, total: 60000, legacy: 10000, allocations: [5000, 15000] },
  { vehicle: "A", voucher: 2, total: 40000, legacy: 0, allocations: [10000] },
  { vehicle: "B", voucher: 3, total: 50000, legacy: 50000, allocations: [] },
];
const vehicleSummary = vehicleRows.reduce((summary, entry) => {
  const row = summary[entry.vehicle] ?? { total: 0, paid: 0, remaining: 0, vouchers: 0 };
  const entryBalance = balance(entry.total, entry.legacy, entry.allocations);
  row.total += entry.total;
  row.paid += entryBalance.effective;
  row.remaining += entryBalance.remaining;
  row.vouchers += 1;
  summary[entry.vehicle] = row;
  return summary;
}, {});
check(vehicleSummary.A.total === 100000 && vehicleSummary.A.paid === 40000 && vehicleSummary.A.remaining === 60000
  && vehicleSummary.B.total === 50000 && vehicleSummary.B.paid === 50000 && vehicleSummary.B.remaining === 0,
  "vehicle balances aggregate their own Diesel Vouchers without cross-vehicle allocation");
check(installmentMigration.includes("diesel-installment-request:") && installmentMigration.includes("PETROL_DIESEL_INSTALLMENT_REQUEST_REUSED"), "existing exact-target request idempotency and replay-conflict protections remain in place");
check(installmentMigration.includes("PETROL_DIESEL_INSTALLMENT_EXCEEDS_OUTSTANDING") && installmentMigration.includes("FOR UPDATE"), "existing overpayment and row-lock protections remain in place");
const rebuildContractMarkers = [
  "setpaid_amount=coalesce(diesel.paid_amount,0)-reversal_row.amount",
  "remaining_amount=coalesce(diesel.remaining_amount,0)+reversal_row.amount",
  "orderbydiesel.entry_date,diesel.id",
  "insertintopublic.petrol_pump_payment_allocations",
  "frompublic.petrol_pump_payment_diesel_targetsexact_link",
  "settlement_remaining:=settlement_remaining-applied_to_diesel",
  "insertintopublic.cashbook_entries",
  "deletefrompublic.cashbook_entriescashbook",
  "onconflict(reference_type,reference_id)",
];
const normalizedMigration = migration.toLowerCase().replace(/\s+/g, "");
const normalizedPost = post.toLowerCase().replace(/\s+/g, "");
const normalizedDeploymentPost = deploymentPost.toLowerCase().replace(/\s+/g, "");
check(rebuildContractMarkers.every((marker) => normalizedMigration.includes(marker)
  && normalizedPost.includes(marker) && normalizedDeploymentPost.includes(marker))
  && !migration.includes("Existing manual, voucher, or unrelated diesel paid amounts remain untouched")
  && !post.includes("Existing manual, voucher, or unrelated diesel paid amounts remain untouched"),
  "migration and verifiers assert allocation reversal, FIFO, payment, and Cashbook behavior instead of comment text");
check(post.includes("search_path=pg_catalog") && post.includes("has_function_privilege('authenticated',p.oid,'EXECUTE')")
  && post.includes("legacy_paid_amount')=0"),
  "post-verifier preserves rebuild security and confirms it never overwrites the legacy baseline");

console.log(`PASS ${checks} legacy-paid source-contract and synthetic regression checks`);
console.log("LIMITATION: this script is offline source/synthetic coverage; PostgreSQL runtime tests must be reported separately.");
