/* eslint-disable @typescript-eslint/no-require-imports */
const fs = require("node:fs");
const path = require("node:path");
const assert = require("node:assert/strict");
const vm = require("node:vm");
const ts = require("typescript");

const root = path.resolve(__dirname, "..");
const read = (relative) => fs.readFileSync(path.join(root, relative), "utf8");
const migration = read("supabase/migrations/202612240001_other_adda_bilty_due_date_correction.sql");
const preflight = read("supabase/preflight/20261224_other_adda_bilty_due_date_correction_preflight.sql");
const verifier = read("supabase/preflight/20261224_other_adda_bilty_due_date_correction_post_verify.sql");
const api = read("src/components/other-addas/api.ts");
const modal = read("src/components/other-addas/OtherAddaBiltyDueDateCorrectionModal.tsx");
const manager = read("src/components/bilty/BiltyManager.tsx");
const account = read("src/components/other-addas/OtherAddaAccount.tsx");

const checks = [
  ["forward migration is transaction-bounded", () => assert.match(migration, /^BEGIN;[\s\S]*COMMIT;\s*$/)],
  ["dedicated correction ledger stores all required audit identity and dates", () => {
    for (const field of ["adda_id", "other_adda_id", "booking_id", "obligation_transaction_id", "previous_due_date", "new_due_date", "reason", "request_id", "corrected_by", "corrected_at"]) assert.match(migration, new RegExp(`\\b${field}\\b`));
  }],
  ["correction ledger has tenant-scoped relational identity and idempotency key", () => {
    assert.match(migration, /FOREIGN KEY \(adda_id,booking_id\)/);
    assert.match(migration, /FOREIGN KEY \(adda_id,other_adda_id,obligation_transaction_id\)/);
    assert.match(migration, /UNIQUE \(adda_id,request_id\)/);
  }],
  ["correction RPC derives booking tenant and requires administrative authorization", () => {
    assert.match(migration, /public\.ut_other_adda_authorize\(v_booking\.adda_id,true\)/);
    assert.match(migration, /v_adda_id IS DISTINCT FROM v_booking\.adda_id/);
  }],
  ["correction RPC locks the Bilty, linked obligation and link", () => {
    assert.match(migration, /FROM public\.bookings booking[\s\S]*?FOR UPDATE/);
    assert.match(migration, /FROM public\.other_adda_bilty_obligation_links link[\s\S]*?FOR UPDATE/);
    assert.match(migration, /FROM public\.other_adda_transactions obligation[\s\S]*?FOR UPDATE/);
  }],
  ["correction RPC validates Other Adda identity, receivable side and amount", () => {
    assert.match(migration, /freight_receivable_from IS DISTINCT FROM 'other_adda'/);
    assert.match(migration, /v_link\.other_adda_id IS DISTINCT FROM v_booking\.freight_receivable_other_adda_id/);
    assert.match(migration, /v_obligation\.side IS DISTINCT FROM 'receivable'/);
    assert.match(migration, /v_obligation\.amount IS DISTINCT FROM v_booking\.freight/);
  }],
  ["reversed obligations and dates before entry are rejected", () => {
    assert.match(migration, /other_adda_bilty_obligation_reversed/);
    assert.match(migration, /p_new_due_date<v_obligation\.transaction_date/);
  }],
  ["reason is required and bounded", () => {
    assert.match(migration, /pg_catalog\.btrim\(p_reason\)=''/);
    assert.match(migration, /pg_catalog\.length\(pg_catalog\.btrim\(p_reason\)\)>2000/);
  }],
  ["correction retries are idempotent and payload-bound", () => {
    assert.match(migration, /pg_advisory_xact_lock/);
    assert.match(migration, /correction\.request_id=p_request_id/);
    assert.match(migration, /other_adda_bilty_due_date_idempotency_mismatch/);
  }],
  ["paid or partially paid records are not blocked or altered by settlement state", () => {
    assert.doesNotMatch(migration, /UPDATE\s+public\.other_adda_(?:transactions|payments|payment_allocations)|DELETE\s+FROM\s+public\.other_adda_(?:transactions|payments|payment_allocations)/i);
    assert.doesNotMatch(migration, /other_adda_payment_allocations[\s\S]{0,220}(?:INSERT|UPDATE|DELETE)/i);
  }],
  ["ledger is forced RLS with authenticated tenant read only", () => {
    assert.match(migration, /ENABLE ROW LEVEL SECURITY/);
    assert.match(migration, /FORCE ROW LEVEL SECURITY/);
    assert.match(migration, /FOR SELECT TO authenticated/);
    assert.match(migration, /current_user_adda_id\(\)[\s\S]*?is_super_admin/);
    assert.match(migration, /REVOKE ALL ON public\.other_adda_bilty_due_date_corrections[\s\S]*?GRANT SELECT ON public\.other_adda_bilty_due_date_corrections TO authenticated/);
  }],
  ["correction RPC is postgres-owned SECURITY DEFINER with empty search_path", () => {
    assert.match(migration, /LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=''/);
    assert.match(migration, /ALTER FUNCTION public\.correct_other_adda_bilty_due_date\(uuid,date,text,uuid\) OWNER TO postgres/);
  }],
  ["only authenticated and service_role execute the correction RPC", () => {
    assert.match(migration, /REVOKE ALL ON FUNCTION public\.correct_other_adda_bilty_due_date\(uuid,date,text,uuid\)[\s\S]*?FROM PUBLIC,anon,authenticated,service_role/);
    assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.correct_other_adda_bilty_due_date\(uuid,date,text,uuid\)[\s\S]*?TO authenticated,service_role/);
  }],
  ["append-only triggers block correction history mutation", () => {
    assert.match(migration, /BEFORE UPDATE OR DELETE ON public\.other_adda_bilty_due_date_corrections/);
    assert.match(migration, /BEFORE TRUNCATE ON public\.other_adda_bilty_due_date_corrections/);
  }],
  ["reminders use effective corrected date and retain allocation math", () => {
    assert.match(migration, /ORDER BY correction\.corrected_at DESC,correction\.id DESC/);
    assert.match(migration, /coalesce\(latest_correction\.due_date,obligation\.due_date\)/);
    assert.match(migration, /other_adda_payment_allocations allocation/);
    assert.match(migration, /obligation\.amount-coalesce\(allocation_state\.net_allocated,0\)>0/);
  }],
  ["API reads correction history through tenant-filtered RLS and calls protected RPC", () => {
    assert.match(api, /from\("other_adda_bilty_due_date_corrections"\)/);
    assert.match(api, /\.eq\("adda_id"/);
    assert.match(api, /supabase\.rpc\("correct_other_adda_bilty_due_date"/);
  }],
  ["Bilty effective-date lookup ignores unrelated malformed audit dates but keeps the new date strict", () => {
    const validatorSource = api.match(/const dateText: Validator = \(v\) => \{[\s\S]*?\n\};/);
    assert.ok(validatorSource, "dateText validator source was not found");
    const compiledValidator = ts.transpile(`type Validator = (value: unknown) => boolean;\n${validatorSource[0]}\nglobalThis.dateText = dateText;`);
    const context = {};
    vm.runInNewContext(compiledValidator, context);
    assert.equal(context.dateText("20276-01-07"), false, "malformed previous_due_date should remain invalid under the full-history contract");
    assert.equal(context.dateText("2027-01-07"), true, "the valid corrected date should pass");
    assert.match(api, /const dueDateCorrectionShape = \{[\s\S]*?previous_due_date: nullableDate, new_due_date: dateText/);
    assert.match(api, /const latestDueDateShape = \{\s*obligation_transaction_id: id, new_due_date: dateText,/);
    assert.match(api, /\.select\("obligation_transaction_id,new_due_date"\)[\s\S]*?\.eq\("adda_id"[\s\S]*?\.in\("obligation_transaction_id", ids\)/);
    assert.match(api, /getLatestOtherAddaBiltyDueDates[\s\S]*?latestDueDateShape/);
  }],
  ["Bilty manager overlays correction and exposes action only to active admins", () => {
    assert.match(manager, /getLatestOtherAddaBiltyDueDates/);
    assert.match(manager, /profile\?\.is_active === true[\s\S]*?USER_ROLES\.addaAdmin/);
    assert.match(manager, /Correct Due Date/);
    assert.match(manager, /OtherAddaBiltyDueDateCorrectionModal/);
  }],
  ["modal requires reason and review confirmation before submission", () => {
    assert.match(modal, /Correction reason \*/);
    assert.match(modal, /Review Correction/);
    assert.match(modal, /Confirm & Save Correction/);
    assert.match(modal, /previous_due_date/);
    assert.match(modal, /corrected_by/);
  }],
  ["Other Adda history displays the effective corrected date", () => {
    assert.match(account, /getLatestOtherAddaBiltyDueDates/);
    assert.match(account, /effectiveDueDatesByTransactionId\[row\.id\]/);
    assert.match(account, /canCorrectDueDate && dueDateCorrectionAvailable \? <button/);
    assert.match(account, /: "Correct Due Date"/);
    assert.match(account, /dueDateCorrectionTarget && canCorrectDueDate && <OtherAddaBiltyDueDateCorrectionModal/);
  }],
  ["preflight and post-verifier are read-only source", () => {
    for (const file of [preflight, verifier]) {
      assert.doesNotMatch(file, /^\s*(?:BEGIN|COMMIT|CREATE|ALTER|INSERT|UPDATE|DELETE|DROP|TRUNCATE|GRANT|REVOKE)\b/im);
    }
    assert.match(preflight, /to_regclass\('public\.other_adda_bilty_due_date_corrections'\) IS NULL/);
    assert.match(verifier, /relforcerowsecurity/);
    assert.match(verifier, /pg_get_functiondef/);
  }],
];

for (const [name, test] of checks) {
  try {
    test();
    process.stdout.write(`PASS ${name}\n`);
  } catch (error) {
    process.stderr.write(`FAIL ${name}: ${error.message}\n`);
    process.exitCode = 1;
  }
}
process.stdout.write(`${checks.length} source-contract checks completed.\n`);
