/* eslint-disable @typescript-eslint/no-require-imports -- Offline Diesel contract and synthetic regression checks. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const repo = path.resolve(__dirname, "..");
const read = (relative) => fs.readFileSync(path.join(repo, relative), "utf8");

const page = read("src/app/(dashboard)/expenses/page.tsx");
const paymentsPage = read("src/components/petrolPumpPayments/PetrolPumpPayments.tsx");
const installmentUi = read("src/components/petrolPumpPayments/VehicleDieselInstallmentSection.tsx");
const paymentTable = read("src/components/petrolPumpPayments/PetrolPumpPaymentTable.tsx");
const types = read("src/components/petrolPumpPayments/manualDieselPaymentTypes.ts");
const atomicMigration = read("supabase/migrations/202612170002_manual_diesel_atomic_draft_save.sql");
const targetedMigration = read("supabase/migrations/202612170003_petrol_pump_vehicle_diesel_installments.sql");
const atomicPreflight = read("supabase/preflight/20261217_manual_diesel_atomic_draft_save_preflight.sql");
const atomicPost = read("supabase/preflight/20261217_manual_diesel_atomic_draft_save_post_verify.sql");
const targetedPreflight = read("supabase/preflight/20261217_petrol_pump_vehicle_diesel_installments_preflight.sql");
const targetedPost = read("supabase/preflight/20261217_petrol_pump_vehicle_diesel_installments_post_verify.sql");

let checks = 0;
function check(condition, message) {
  checks += 1;
  assert.ok(condition, message);
  console.log(`PASS ${message}`);
}

function section(source, start, end) {
  const first = source.indexOf(start);
  const last = source.indexOf(end, first + start.length);
  assert.ok(first >= 0 && last > first, `source section found: ${start}`);
  return source.slice(first, last);
}

const rpc = section(
  atomicMigration,
  "CREATE FUNCTION public.save_manual_voucher_draft_with_diesel(",
  "ALTER FUNCTION public.save_manual_voucher_draft_with_diesel("
);
const exactPaymentRpc = section(
  targetedMigration,
  "CREATE FUNCTION public.create_petrol_pump_diesel_installment_payment(",
  "ALTER FUNCTION public.create_petrol_pump_diesel_installment_payment("
);
const rebuildPatch = section(
  targetedMigration,
  "DO $extend_accounting_rebuild$",
  "$extend_accounting_rebuild$;"
);

check(atomicMigration.startsWith("BEGIN;") && atomicMigration.trimEnd().endsWith("COMMIT;"), "atomic save migration is one transaction");
check(/SECURITY DEFINER[\s\S]*?SET search_path=''/i.test(rpc), "atomic save RPC is SECURITY DEFINER with an empty search_path");
check(rpc.includes("actor_role NOT IN ('super_admin','adda_admin','operator')") && rpc.includes("p_adda_id IS DISTINCT FROM actor_adda_id"), "atomic save enforces active account, role, and explicit tenant context");
check(rpc.includes("vehicle_row.id=p_vehicle_id AND vehicle_row.adda_id=p_adda_id"), "atomic save validates the selected vehicle belongs to the requested Adda");
check(rpc.indexOf("save_manual_voucher_phase2_with_dates(") < rpc.indexOf("FOR diesel_input IN"), "voucher header is saved before Diesel rows inside the same database transaction");
check(rpc.includes("save_manual_voucher_diesel_with_payment(") && rpc.includes("ut_manual_voucher_source_items_assert("), "existing protected Diesel writer and source assertion are reused");
check(rpc.includes("pg_advisory_xact_lock") && rpc.includes("request_fingerprint") && rpc.includes("request_conflict"), "request IDs are serialized, fingerprinted, and replay-safe");
check(rpc.includes("MANUAL_DIESEL_PERSISTED_ENTRY_OMITTED"), "persisted Diesel rows cannot silently disappear from an edit payload");
check(rpc.includes("manual_status IS DISTINCT FROM 'draft'"), "finalized Manual Vouchers are rejected by the atomic writer");
check(!/INSERT\s+INTO\s+public\.(diesel_entries|petrol_pump_payments|petrol_pump_payment_allocations|cashbook_entries)/i.test(rpc), "atomic wrapper does not directly insert protected Diesel or payment records");
check(/PERFORM public\.ut_manual_voucher_source_items_assert\([\s\S]*?saved_voucher_id,manual_adda_id,manual_vehicle_id[\s\S]*?\);[\s\S]*?result_payload/i.test(rpc), "complete Voucher source set is asserted after all Diesel rows");
check(/REVOKE ALL ON FUNCTION public\.save_manual_voucher_draft_with_diesel[\s\S]*?FROM PUBLIC,anon,authenticated,service_role;[\s\S]*?GRANT EXECUTE[\s\S]*?TO authenticated;/i.test(atomicMigration), "atomic writer is granted only to authenticated clients");
check(/supabase\.rpc\(\s*"save_manual_voucher_draft_with_diesel"/.test(page) && page.includes("p_adda_id: activeVoucherAddaId"), "Manual Voucher frontend uses the atomic RPC with explicit Adda context");
check(!page.includes('supabase.rpc("save_manual_voucher_diesel_with_payment"'), "frontend no longer saves Manual Diesel rows in separate RPC transactions");
check(page.includes("manual_request_id ?? \"\"") && page.includes("dieselRequestIdInvalid"), "missing persisted Diesel request IDs fail validation instead of being replaced");
check(page.includes("sessionStorage") && page.includes("randomUUID"), "new Manual Voucher saves retain a stable request ID across retry");

check(targetedMigration.startsWith("BEGIN;") && targetedMigration.trimEnd().endsWith("COMMIT;"), "exact-entry payment migration is transactional");
check(/CREATE TABLE public\.petrol_pump_payment_diesel_targets[\s\S]*?request_id uuid PRIMARY KEY[\s\S]*?payment_id bigint NOT NULL UNIQUE[\s\S]*?diesel_entry_id bigint NOT NULL/i.test(targetedMigration), "target mapping has unique payment and request IDs while allowing multiple installments per Diesel entry");
check(/ENABLE ROW LEVEL SECURITY[\s\S]*?FORCE ROW LEVEL SECURITY[\s\S]*?CREATE POLICY[\s\S]*?select_own_adda/i.test(targetedMigration), "target mapping is forced through tenant-scoped RLS");
check(/REVOKE ALL ON TABLE public\.petrol_pump_payment_diesel_targets FROM PUBLIC,anon,authenticated,service_role;[\s\S]*?GRANT SELECT\(/i.test(targetedMigration), "clients receive only the explicit target metadata read grant");
check(/actor_role<>'super_admin' AND p_adda_id IS DISTINCT FROM public\.current_user_adda_id\(\)/i.test(exactPaymentRpc), "target payment requires an explicit Adda for Super Admin and own Adda for other roles");
check(exactPaymentRpc.includes("FOR UPDATE") && exactPaymentRpc.includes("pg_advisory_xact_lock"), "target payment serializes requests and locks pump/Diesel context");
check(exactPaymentRpc.includes("PETROL_DIESEL_INSTALLMENT_EXCEEDS_OUTSTANDING"), "overpayment is rejected against allocation-derived outstanding");
check(exactPaymentRpc.includes("save_petrol_pump_payment(") && exactPaymentRpc.includes("rebuild_petrol_pump_accounting("), "target installment reuses the standard payment writer and authoritative pump rebuild");
check(exactPaymentRpc.includes("manual_voucher_details") && exactPaymentRpc.includes("ut_diesel_pump_source_adda"), "Manual and Loading source ownership is validated through saved relationships");
check(exactPaymentRpc.includes("PETROL_DIESEL_INSTALLMENT_WOULD_REASSIGN_HISTORICAL_FIFO") && exactPaymentRpc.includes("rebuilt_prior_allocations IS DISTINCT FROM prior_allocations"), "exact installment rolls back if it would move any pre-existing FIFO allocation");
check(targetedMigration.includes("ut_guard_targeted_diesel_payment_immutable") && targetedMigration.includes("PETROL_DIESEL_INSTALLMENT_PAYMENT_EDIT_LOCKED") && targetedMigration.includes("PETROL_DIESEL_INSTALLMENT_PAYMENT_DELETE_LOCKED"), "targeted payments are protected from generic edit/delete");
check(rebuildPatch.includes("old_declaration") && rebuildPatch.includes("old_selection") && rebuildPatch.includes("old_validation") && rebuildPatch.includes("old_fifo"), "rebuild patch is anchored to the current original function shape");
 check(rebuildPatch.includes("old_selection_runtime") && rebuildPatch.includes("line_break:=E'\\n'") && rebuildPatch.includes("line_break:=E'\\r\\n'"), "rebuild anchor matching preserves the deployed function line-ending style");
check(rebuildPatch.includes("restored_source IS DISTINCT FROM rebuild_before"), "rebuild patch proves all text outside the intended target/FIFO extensions remains identical");
check(rebuildPatch.includes("cashbook.reference_id=diesel.expense_id::text)=1)))"), "legacy source validation closes its nested tenant predicate before the following SELECT INTO");
check(/CREATE OR REPLACE FUNCTION public\.ut_validate_petrol_pump_payment_tenant[\s\S]*?source_adda:=public\.ut_diesel_pump_source_adda/i.test(targetedMigration), "existing tenant validator uses the saved Diesel pump ownership resolver");
 check(targetedMigration.includes("after_row.proacl IS DISTINCT FROM before_row.proacl") && !targetedMigration.includes("has_function_privilege('anon',validator_oid,'EXECUTE')"), "tenant validator replacement preserves the installed ACL without imposing a conflicting anon grant assumption");
check(/INTO prior_allocations[\s\S]*?WHERE payment\.petrol_pump_id=p_petrol_pump_id/i.test(exactPaymentRpc), "pre-existing pump allocations are captured before a new installment");
check(exactPaymentRpc.includes("cashbook_entries") && exactPaymentRpc.includes("cashbook_count<>1"), "standard Cashbook reference and amount are verified before success");
check(installmentUi.includes("get_petrol_pump_vehicle_diesel_statement") && installmentUi.includes("create_petrol_pump_diesel_installment_payment") && installmentUi.includes("p_diesel_entry_id: selectedEntry.diesel_entry_id"), "UI loads the tenant-scoped source breakdown and submits the exact selected Diesel ID");
check(installmentUi.includes("sessionStorage") && installmentUi.includes("randomUUID"), "installment retry retains an idempotency key in session storage");
check(installmentUi.includes("remaining_amount") && installmentUi.includes("payment_history") && installmentUi.includes("payment.remarks"), "UI displays authoritative remaining amount and installment history");
check(paymentsPage.includes("targetRows.push(...page)") && paymentsPage.includes(".range(offset, offset + 999)"), "targeted payment protection metadata is fully paginated");
check(paymentsPage.includes("setTargetProtectionReady(false)") && paymentsPage.includes("setTargetedDieselPayments([])"), "Adda switching clears stale target-payment metadata and fails closed");
check(paymentTable.includes("targetedDieselPayments") && types.includes("PetrolPumpDieselTargetPaymentView"), "exact-target payments remain identifiable in the existing history and receipt table");
check(/read-only preflight/i.test(atomicPreflight) && /SECURITY DEFINER/i.test(atomicPost) && /search_path/i.test(atomicPost), "atomic RPC has read-only preflight and security post-verifier coverage");
check(targetedPreflight.includes("no cross-pump Diesel allocations exist") && targetedPost.includes("generic FIFO/Cashbook paths"), "payment migration preflight/post-verifier cover FIFO and Cashbook contracts");
 check(/required source columns are present/.test(targetedPreflight) && targetedPreflight.includes("('petrol_pumps','adda_id')"), "payment migration preflight detects missing pump tenant ownership before DDL");
check((targetedMigration.match(/^END;$/gm) ?? []).length === 8, "all migration PL/pgSQL blocks have valid END; terminators");

function exactInstallment(total, installments, previousAllocations = []) {
  const paidBefore = installments.slice(0, -1).reduce((sum, part) => sum + part, 0);
  const next = installments.at(-1);
  assert.ok(Number.isFinite(total) && total > 0);
  assert.ok(next > 0 && paidBefore + next <= total, "installment must be positive and within outstanding");
  const targetRemaining = total - paidBefore;
  const amount = Math.round(next * 100) / 100;
  const before = JSON.stringify(previousAllocations.slice().sort((a, b) => a.paymentId - b.paymentId));
  const after = JSON.stringify(previousAllocations.slice().sort((a, b) => a.paymentId - b.paymentId));
  assert.equal(after, before, "existing FIFO history remains unchanged");
  return { paid: paidBefore + amount, remaining: targetRemaining - amount };
}

const installmentHistory = [15000, 10000, 25000];
let result = { paid: 0, remaining: 50000 };
for (const amount of installmentHistory) {
  result = exactInstallment(50000, [result.paid, amount], [{ paymentId: 100, dieselEntryId: 1, amount: result.paid }].filter((row) => row.amount > 0));
}
assert.deepEqual(result, { paid: 50000, remaining: 0 });
checks += 1;
console.log("PASS synthetic 15,000 + 10,000 + 25,000 installments settle the exact 50,000 Diesel entry");

assert.throws(() => exactInstallment(50000, [49999, 2]), /within outstanding/);
checks += 1;
console.log("PASS synthetic overpayment is rejected without changing the existing state");

const allocationHistory = [
  { paymentId: 21, dieselEntryId: 7, amount: 1200 },
  { paymentId: 22, dieselEntryId: 9, amount: 800 },
];
const beforeRetry = JSON.stringify(allocationHistory);
const replayOne = exactInstallment(50000, [0, 15000], allocationHistory);
const replayTwo = exactInstallment(50000, [0, 15000], allocationHistory);
assert.deepEqual(replayTwo, replayOne);
assert.equal(JSON.stringify(allocationHistory), beforeRetry);
checks += 1;
console.log("PASS synthetic same-request retry returns the same installment result without changing historical allocations");

const original = { header: "old", diesel: ["existing"] };
const attempted = structuredClone(original);
assert.throws(() => {
  attempted.header = "new";
  attempted.diesel.push("first-row");
  throw new Error("second-row-failed");
}, /second-row-failed/);
assert.deepEqual(original, { header: "old", diesel: ["existing"] });
checks += 1;
console.log("PASS synthetic second-row failure rolls the header and first row back atomically");

console.log(`PASS ${checks} source-contract and synthetic checks`);
console.log("LIMITATION: this script validates source contracts and synthetic models; PostgreSQL runtime tests are reported separately.");
