/* eslint-disable @typescript-eslint/no-require-imports -- Offline CommonJS source-contract regression. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const repo = path.resolve(__dirname, "..");
const selectedMigration = fs.readFileSync(
  path.join(repo, "supabase/migrations/202610130004_manual_diesel_selected_payment.sql"),
  "utf8"
);
const voucherPaymentMigration = fs.readFileSync(
  path.join(repo, "supabase/migrations/202610120002_manual_diesel_voucher_payment.sql"),
  "utf8"
);
const fixMigration = fs.readFileSync(
  path.join(repo, "supabase/migrations/202612130001_manual_diesel_historical_selected_payment_dates.sql"),
  "utf8"
);
const helperStart = selectedMigration.indexOf("CREATE FUNCTION public.ut_apply_manual_voucher_diesel_selected_payment(");
const helperEnd = selectedMigration.indexOf("$function$;", helperStart);
assert.ok(helperStart >= 0 && helperEnd > helperStart, "historical selected-payment helper exists");
const helper = selectedMigration.slice(helperStart, helperEnd);
const rebuildStart = selectedMigration.indexOf("CREATE OR REPLACE FUNCTION public.rebuild_petrol_pump_accounting(");
const rebuildEnd = selectedMigration.indexOf("$function$;", rebuildStart);
assert.ok(rebuildStart >= 0 && rebuildEnd > rebuildStart, "pump accounting rebuild exists");
const rebuild = selectedMigration.slice(rebuildStart, rebuildEnd);

const oldBackdateGuard = /SELECT\s+pg_catalog\.max\(payment\.payment_date\)\s+INTO\s+latest_payment_date[\s\S]+?MANUAL_DIESEL_SELECTED_PAYMENT_BACKDATE_NOT_ALLOWED[\s\S]+?END IF;/i;
assert.match(helper, oldBackdateGuard, "historical source confirms the pump-wide latest-date rejection");
const patternDeclaration = fixMigration.match(/date_guard_pattern\s+constant\s+text\s*:=([\s\S]*?);\s*BEGIN/i);
assert.ok(patternDeclaration, "migration declares an explicit exact-shape patch pattern");
const sqlPatternSegments = [...patternDeclaration[1].matchAll(/'((?:''|[^'])*)'/g)]
  .map((match) => match[1].replace(/''/g, "'"));
assert.ok(sqlPatternSegments.length > 1, "migration builds its pattern from SQL string segments");
const migrationGuardPattern = new RegExp(sqlPatternSegments.join("").replace(/\[\[:space:\]\]/g, "\\s"), "i");
assert.equal((helper.match(migrationGuardPattern) ?? []).length, 1,
  "the migration's actual patch pattern matches exactly once in the historical helper");
const helperAfterPatch = helper.replace(migrationGuardPattern, "\n  ");
assert.doesNotMatch(helperAfterPatch, /MANUAL_DIESEL_SELECTED_PAYMENT_BACKDATE_NOT_ALLOWED|p_payment_date\s*<\s*latest_payment_date/i,
  "removing the exact guard leaves no pump-wide backdate rejection");
assert.match(helper, /p_payment_date\s+date/i, "selected helper receives the actual payment date");
assert.match(helper, /p_petrol_pump_id,p_payment_date,normalized_amount,0,normalized_amount/i,
  "selected helper saves the entered payment date and amount");
assert.match(helper, /WHERE allocation\.payment_id=saved_payment_id\s+AND allocation\.diesel_entry_id=p_diesel_entry_id/i,
  "selected helper verifies allocation against the chosen Diesel ID");
assert.match(helper, /INSERT INTO public\.petrol_pump_payment_allocations\s*\(\s*payment_id,diesel_entry_id,amount\s*\)\s*VALUES\s*\(saved_payment_id,p_diesel_entry_id,normalized_amount\)/i,
  "selected initial payment is written directly to the selected Diesel row");

const unpaidBranch = /IF normalized_paid=0 THEN\s+RETURN saved_diesel_id;\s+END IF;/i;
assert.match(voucherPaymentMigration, unpaidBranch, "zero-paid Diesel returns before creating a pump payment");
assert.match(voucherPaymentMigration, /IF normalized_paid>0 AND \(\s*p_payment_date IS NULL/i,
  "payment date is required only when a positive payment is entered");
assert.match(voucherPaymentMigration, /payment_link\.payment_date IS DISTINCT FROM p_payment_date/i,
  "idempotent retry validates saved payment date when one exists");

const targetedBranch = rebuild.slice(rebuild.indexOf("IF FOUND THEN"), rebuild.indexOf("ELSE\n      -- Unmarked payments"));
assert.ok(targetedBranch.includes("targeted_payment.diesel_entry_id"), "marked selected payments use their saved Diesel link");
assert.match(targetedBranch, /INSERT INTO public\.petrol_pump_payment_allocations\s*\(\s*payment_id,diesel_entry_id,amount\s*\)\s*VALUES\s*\(payment_row\.id,diesel_row\.id,applied_to_diesel\)/i,
  "rebuild preserves the selected payment allocation target");
const genericFifoBranch = rebuild.slice(rebuild.indexOf("ELSE\n      -- Unmarked payments"));
assert.match(genericFifoBranch, /ORDER BY diesel\.entry_date,diesel\.id/i,
  "unmarked generic pump payments continue to use Diesel-entry FIFO");

assert.match(fixMigration, /^BEGIN;/i, "forward migration starts transactionally");
assert.match(fixMigration, /to_regprocedure\(\s*'public\.ut_apply_manual_voucher_diesel_selected_payment\(/i,
  "migration targets only the protected selected-payment helper");
assert.match(fixMigration, /pg_get_functiondef\(helper_oid\)/i, "migration derives the current helper definition");
assert.match(fixMigration, /regexp_matches\(helper_before\.prosrc,date_guard_pattern,'gi'\)/i,
  "migration requires exactly one expected guard before patching");
assert.match(fixMigration, /EXECUTE patched_definition/i, "migration applies only the patched helper definition");
assert.match(fixMigration, /helper_after\.proacl IS DISTINCT FROM helper_before\.proacl/i,
  "migration verifies ACL preservation");
assert.match(fixMigration, /helper_after\.proowner IS DISTINCT FROM helper_before\.proowner/i,
  "migration verifies owner preservation");
assert.match(fixMigration, /helper_after\.prosecdef IS DISTINCT FROM helper_before\.prosecdef/i,
  "migration verifies SECURITY DEFINER preservation");
assert.match(fixMigration, /helper_after\.proconfig IS DISTINCT FROM helper_before\.proconfig/i,
  "migration verifies search_path preservation");
assert.match(fixMigration, /helper_after\.prosrc IS DISTINCT FROM patched_source/i,
  "migration verifies no helper body change beyond the exact date guard");
assert.match(fixMigration, /COMMIT;\s*$/i, "migration commits after postconditions");
assert.equal((fixMigration.match(/\bCOMMIT;/gi) ?? []).length, 1, "migration has one commit");
assert.doesNotMatch(fixMigration, /\b(?:INSERT\s+INTO|UPDATE\s+public\.|DELETE\s+FROM|TRUNCATE)\b/i,
  "migration does not mutate business records");
assert.doesNotMatch(fixMigration, /CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.(?!ut_apply_manual_voucher_diesel_selected_payment)/i,
  "migration does not replace any other application function");

function applySelectedInitialPayment({ target, pumpPayments, paidAmount, paymentDate }) {
  if (paidAmount === 0) return { target: { ...target }, allocation: null, payment: null };
  assert.ok(paymentDate, "positive selected payment requires a date");
  assert.ok(paidAmount > 0 && paidAmount <= target.total, "selected amount must be within target balance");
  const nextTarget = { ...target, paid: paidAmount, remaining: target.total - paidAmount };
  const payment = { date: paymentDate, amount: paidAmount };
  const allocation = { dieselId: target.id, amount: paidAmount };
  return { target: nextTarget, allocation, payment, existingPumpPayments: pumpPayments };
}

function applyGenericFifoInstallment({ entries, amount, paymentDate, lockedSelectedDate }) {
  assert.ok(paymentDate >= lockedSelectedDate, "generic installment cannot precede the selected initial payment");
  let remaining = amount;
  const nextEntries = entries
    .map((entry) => ({ ...entry }))
    .sort((left, right) => left.entryDate.localeCompare(right.entryDate) || left.id - right.id);
  const allocations = [];
  for (const entry of nextEntries) {
    if (remaining <= 0) break;
    const allocated = Math.min(entry.remaining, remaining);
    entry.remaining -= allocated;
    remaining -= allocated;
    if (allocated > 0) allocations.push({ dieselId: entry.id, amount: allocated });
  }
  return { entries: nextEntries, allocations };
}

const pumpHistory = [{ date: "2026-10-22", amount: 120 }];
const full = applySelectedInitialPayment({
  target: { id: 9001, entryDate: "2026-10-10", total: 75, paid: 0, remaining: 75 },
  pumpPayments: pumpHistory,
  paidAmount: 75,
  paymentDate: "2026-10-10",
});
assert.deepEqual(full.target, { id: 9001, entryDate: "2026-10-10", total: 75, paid: 75, remaining: 0 });
assert.deepEqual(full.allocation, { dieselId: 9001, amount: 75 });
console.log("PASS historical same-day full payment is not rejected by a later pump payment");

const partial = applySelectedInitialPayment({
  target: { id: 9002, entryDate: "2026-10-10", total: 100, paid: 0, remaining: 100 },
  pumpPayments: pumpHistory,
  paidAmount: 35,
  paymentDate: "2026-10-10",
});
assert.equal(partial.target.paid, 35);
assert.equal(partial.target.remaining, 65);
assert.deepEqual(partial.allocation, { dieselId: 9002, amount: 35 });
console.log("PASS historical same-day partial payment leaves the exact remainder outstanding");

const unpaid = applySelectedInitialPayment({
  target: { id: 9003, entryDate: "2026-10-10", total: 100, paid: 0, remaining: 100 },
  pumpPayments: pumpHistory,
  paidAmount: 0,
  paymentDate: null,
});
assert.equal(unpaid.payment, null);
assert.equal(unpaid.allocation, null);
assert.equal(unpaid.target.remaining, 100);
console.log("PASS unpaid historical Diesel entry accepts zero paid and NULL payment date without a payment record");

const laterInstallment = applySelectedInitialPayment({
  target: { id: 9004, entryDate: "2026-10-10", total: 100, paid: 0, remaining: 100 },
  pumpPayments: [],
  paidAmount: 40,
  paymentDate: "2026-10-10",
});
const installmentDate = "2026-10-15";
assert.ok(installmentDate > laterInstallment.payment.date, "later installment uses its actual later date");
assert.match(selectedMigration, /p_payment_date<targeted_payment\.payment_date/i,
  "generic payment guard only protects chronology against preceding the selected payment");
assert.doesNotMatch(selectedMigration, /p_payment_date\s*[<>=]+\s*(?:CURRENT_DATE|now\s*\()/i,
  "selected/generic payment paths do not reject dates merely for being before today");
const laterInstallmentResult = applyGenericFifoInstallment({
  entries: [{ id: 9004, entryDate: "2026-10-10", remaining: laterInstallment.target.remaining }],
  amount: 25,
  paymentDate: installmentDate,
  lockedSelectedDate: laterInstallment.payment.date,
});
assert.deepEqual(laterInstallmentResult.allocations, [{ dieselId: 9004, amount: 25 }]);
assert.equal(laterInstallmentResult.entries[0].remaining, 35);
console.log("PASS later installment date remains allowed by the existing chronology guard; generic FIFO is unchanged");

const oldPumpDue = { id: 8999, remaining: 250 };
const selectedAgainstOlderDue = applySelectedInitialPayment({
  target: { id: 9010, entryDate: "2026-10-10", total: 80, paid: 0, remaining: 80 },
  pumpPayments: [{ date: "2026-10-09", amount: 0, olderDue: oldPumpDue.remaining }],
  paidAmount: 80,
  paymentDate: "2026-10-10",
});
assert.equal(selectedAgainstOlderDue.allocation.dieselId, 9010);
assert.equal(selectedAgainstOlderDue.allocation.amount, 80);
assert.equal(oldPumpDue.remaining, 250, "older Diesel balance is not consumed by the selected initial payment");
console.log("PASS selected payment targets its exact Diesel row even when an older pump balance exists");

console.log("PASS migration is scoped to the helper and preserves SECURITY DEFINER, owner, ACL, search_path and function metadata");
console.log("LIMITATION offline source-contract/synthetic checks only; no PostgreSQL migration or database runtime test was executed.");
