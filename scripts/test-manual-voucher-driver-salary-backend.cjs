/* eslint-disable @typescript-eslint/no-require-imports */
// Offline source-contract checks. These do not execute SQL or prove database behavior.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const read = (relativePath) => fs.readFileSync(path.join(root, relativePath), 'utf8');
const migrationPath = 'supabase/migrations/202612110001_manual_voucher_driver_salary_support.sql';
const migration = read(migrationPath);
const runtimeFix = read('supabase/migrations/202612120001_manual_voucher_driver_salary_runtime_fixes.sql');

function functionBody(sql, qualifiedName) {
  const escaped = qualifiedName.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const start = sql.search(new RegExp(`CREATE OR REPLACE FUNCTION\\s+${escaped}\\s*\\(`, 'i'));
  assert.notEqual(start, -1, `function ${qualifiedName} is defined`);
  const bodyMatch = /AS\s+\$function\$/i.exec(sql.slice(start));
  const bodyStart = bodyMatch ? start + bodyMatch.index : -1;
  assert.notEqual(bodyStart, -1, `function ${qualifiedName} has a function body`);
  const bodyEnd = sql.indexOf('$function$;', bodyStart + 'AS $function$'.length);
  assert.notEqual(bodyEnd, -1, `function ${qualifiedName} body terminates`);
  return sql.slice(start, bodyEnd + '$function$;'.length);
}

const integrity = functionBody(migration, 'public.ut_manual_voucher_source_items_assert');
const salarySync = functionBody(migration, 'public.sync_voucher_driver_earnings');
const draftDelete = functionBody(migration, 'public.delete_manual_voucher_draft');
const latestExpenseSave = read('supabase/migrations/202610110001_manual_voucher_source_item_edit_preservation.sql');
const sourceSync = read('supabase/migrations/202610110003_manual_voucher_source_link_rpc_capability_fix.sql');
const finalizer = read('supabase/migrations/202610140001_manual_voucher_finalization_expense_total.sql');
const priorBiltySync = read('supabase/migrations/202609060001_direct_movement_group_voucher.sql');
const voucherPage = read('src/app/(dashboard)/expenses/page.tsx');
const selector = read('src/components/expenses/VoucherDriverEarningSelector.tsx');
const composer = read('src/components/expenses/ManualVoucherDriverSalaryComposer.tsx');
const translations = read('src/i18n/translations.ts');
const checks = [];

function check(name, fn) {
  fn();
  checks.push(name);
}

check('Migration transaction and function security metadata', () => {
  assert.match(migration, /(^|\r?\n)BEGIN;/);
  assert.match(migration, /COMMIT;\s*$/);
  for (const body of [integrity, salarySync, draftDelete]) {
    assert.match(body, /SECURITY DEFINER/i);
    assert.match(body, /SET search_path=''/i);
  }
  assert.match(migration, /proowner IS DISTINCT FROM before_row\.proowner/);
  assert.match(migration, /proacl IS DISTINCT FROM before_row\.proacl/);
  assert.match(migration, /proconfig IS DISTINCT FROM before_row\.proconfig/);
});

check('Salary source ownership and exact gross item reconciliation', () => {
  assert.match(integrity, /link\.adda_id IS DISTINCT FROM p_adda_id/);
  assert.match(integrity, /source\.adda_id IS DISTINCT FROM p_adda_id/);
  assert.match(integrity, /source\.vehicle_id IS DISTINCT FROM p_vehicle_id/);
  assert.match(integrity, /driver\.id=source\.driver_id AND driver\.adda_id=p_adda_id/);
  assert.match(integrity, /source\.gross_expense/);
  assert.match(integrity, /salary_item_count<>1 OR salary_item_total IS DISTINCT FROM salary_total/);
  assert.match(integrity, /expense_class='vehicle_periodic' AND item\.expense_type='Driver Salary'/);
});

check('Manual link sync is draft-only, tenant-scoped, unique, and atomic with the item', () => {
  assert.match(salarySync, /manual_detail\.status IS DISTINCT FROM 'draft'/);
  assert.match(salarySync, /manual_detail\.adda_id IS DISTINCT FROM voucher_context\.context_adda_id/);
  assert.match(salarySync, /manual_detail\.vehicle_id IS DISTINCT FROM voucher_context\.context_vehicle_id/);
  assert.match(salarySync, /requested_count<>coalesce/);
  assert.match(salarySync, /existing_link\.voucher_id<>p_voucher_id/);
  assert.match(salarySync, /source\.adda_id=manual_detail\.adda_id/);
  assert.match(salarySync, /source\.vehicle_id=manual_detail\.vehicle_id/);
  assert.match(salarySync, /source\.gross_expense>0/);
  assert.match(salarySync, /UPDATE public\.expense_items item SET amount=requested_total/);
  assert.match(salarySync, /INSERT INTO public\.expense_items/);
  assert.match(salarySync, /DELETE FROM public\.voucher_driver_earnings/);
  assert.match(salarySync, /PERFORM public\.ut_manual_voucher_source_items_assert/);
});

// These small synthetic model cases check the rejection matrix only; the SQL
// implementation still requires a disposable PostgreSQL integration run.
const attachmentAllowed = ({ status = 'draft', addaMatches = true, vehicleMatches = true,
  linkedElsewhere = false, duplicateIds = false, existingItemMatches = true }) =>
  status === 'draft' && addaMatches && vehicleMatches && !linkedElsewhere
    && !duplicateIds && existingItemMatches;

check('Synthetic valid attachment is accepted', () => assert.equal(attachmentAllowed({}), true));
check('Synthetic wrong Adda is rejected', () => assert.equal(attachmentAllowed({ addaMatches: false }), false));
check('Synthetic wrong vehicle is rejected', () => assert.equal(attachmentAllowed({ vehicleMatches: false }), false));
check('Synthetic earning linked to a different Voucher is rejected', () => assert.equal(attachmentAllowed({ linkedElsewhere: true }), false));
check('Synthetic duplicate earning IDs are rejected', () => assert.equal(attachmentAllowed({ duplicateIds: true }), false));
check('Synthetic mismatched persisted item amount is rejected', () => assert.equal(attachmentAllowed({ existingItemMatches: false }), false));
check('Synthetic finalized Voucher rejects link mutation', () => assert.equal(attachmentAllowed({ status: 'finalized' }), false));

check('Draft replacement/removal changes link references and item only', () => {
  assert.match(salarySync, /IF requested_count=0 THEN[\s\S]*?DELETE FROM public\.voucher_driver_earnings[\s\S]*?DELETE FROM public\.expense_items/);
  assert.match(salarySync, /DELETE FROM public\.voucher_driver_earnings link[\s\S]*?NOT \(link\.driver_earning_id=ANY/);
  assert.doesNotMatch(salarySync, /(?:INSERT\s+INTO|UPDATE|DELETE\s+FROM)\s+public\.driver_(?:earnings|payments|payment_allocations)/i);
});

check('Draft deletion unlinks salary references and retains earning/payment rows', () => {
  assert.match(draftDelete, /detail_row\.status<>'draft'/);
  assert.match(draftDelete, /PERFORM public\.ut_manual_voucher_source_items_assert/);
  assert.match(draftDelete, /DELETE FROM public\.voucher_driver_earnings[\s\S]*?DELETE FROM public\.expense_items/);
  assert.doesNotMatch(draftDelete, /DELETE\s+FROM\s+public\.driver_(?:earnings|payments|payment_allocations)/i);
  assert.match(draftDelete, /ut\.voucher_delete_sync/);
  assert.match(draftDelete, /ut\.manual_voucher_expense_sync/);
});

check('Existing Manual save, source-sync and finalization callers still use the shared assertion', () => {
  assert.match(latestExpenseSave, /PERFORM public\.ut_manual_voucher_source_items_assert/);
  assert.match(sourceSync, /PERFORM public\.ut_manual_voucher_source_items_assert/);
  assert.match(finalizer, /PERFORM public\.ut_manual_voucher_source_items_assert/);
  assert.match(finalizer, /sum\(item\.amount\)/i);
});

check('Bilty salary linking keeps its existing item-first and gross reconciliation contract', () => {
  const biltySync = functionBody(priorBiltySync, 'public.sync_voucher_driver_earnings');
  assert.match(biltySync, /source\.adda_id=voucher_context\.context_adda_id/);
  assert.match(biltySync, /source\.vehicle_id=voucher_context\.context_vehicle_id/);
  assert.match(biltySync, /item_total<>requested_total/);
  assert.match(biltySync, /delete from public\.voucher_driver_earnings/);
  assert.match(salarySync, /Driver Salary Voucher item must exactly match selected persisted gross expense totals/);
});

check('Migration leaves RLS, trigger, table/index/constraint, and salary financial rows unchanged', () => {
  assert.doesNotMatch(migration, /\b(?:CREATE|ALTER|DROP)\s+(?:POLICY|TRIGGER|TABLE|INDEX|CONSTRAINT)\b/i);
  assert.doesNotMatch(salarySync, /(?:INSERT\s+INTO|UPDATE|DELETE\s+FROM)\s+public\.driver_(?:earnings|payments|payment_allocations)/i);
  assert.doesNotMatch(draftDelete, /DELETE\s+FROM\s+public\.driver_(?:earnings|payments|payment_allocations)/i);
  assert.match(migration, /voucher_driver_earnings_earning_key/);
  assert.match(migration, /voucher_driver_earnings_pair_key/);
  assert.match(migration, /voucher_driver_earnings_sync_cashbook/);
});

check('Preflight verifies the existing tenant-composite foreign key structurally', () => {
  const preflight = migration.slice(0, migration.indexOf('CREATE TEMP TABLE'));
  assert.match(preflight, /constraint_row\.confrelid='public\.driver_earnings'::regclass/);
  assert.match(preflight, /array_agg\(attribute_row\.attname ORDER BY key_column\.ordinality\)/);
  assert.match(preflight, /ARRAY\['driver_earning_id','adda_id'\]::name\[\]/);
  assert.match(preflight, /ARRAY\['id','adda_id'\]::name\[\]/);
  assert.doesNotMatch(preflight, /pg_get_constraintdef\(constraint_row\.oid\)\s*ILIKE\s*'FOREIGN KEY/);
});

check('Manual Voucher selection is scoped to the active Adda, selected vehicle, and current editing Voucher', () => {
  assert.match(voucherPage, /entry\.addaId === activeVoucherAddaId[\s\S]*?entry\.vehicleId === activeVoucherVehicleId[\s\S]*?entry\.attachedVoucherId === null \|\| entry\.attachedVoucherId === editingId/);
  assert.match(voucherPage, /setSelectedDriverEarningIds\(\(voucher\.voucher_driver_earnings \?\? \[\]\)\.map/);
  assert.match(selector, /loading\?: boolean/);
  assert.match(selector, /error\?: string/);
});

check('New non-monthly and monthly salaries reuse the protected Driver Salary RPC contracts', () => {
  assert.match(composer, /rpc\("save_driver_earning"/);
  assert.match(composer, /actionInFlight\.current/);
  assert.match(composer, /pendingSavedEarning/);
  assert.match(composer, /retrySelectSaved/);
  for (const argument of ['p_earning_id: null', 'p_driver_id: selectedDriverId', 'p_salary_date: salaryDateValue', 'p_earning_type: earningType', 'p_advance_adjusted: advance']) {
    assert.ok(composer.includes(argument), `existing save_driver_earning argument is retained: ${argument}`);
  }
  assert.match(composer, /rpc\("get_driver_monthly_salary_preview"/);
  assert.match(composer, /rpc\("generate_driver_monthly_salary"/);
  assert.match(composer, /preview\.existing_run_id/);
  assert.match(composer, /preview\.unresolved_paid_leave_dates\.length/);
  assert.match(composer, /preview\.vehicle_allocations\.length/);
  assert.match(composer, /salary_run_id", runId/);
  assert.match(composer, /\.eq\("vehicle_id", vehicleId\)/);
  assert.doesNotMatch(composer, /\.from\("driver_earnings"\)\.(?:insert|upsert|update)/);
});

check('Manual Voucher saves attach, replace, and remove links through the protected sync RPC', () => {
  const manualBranchStart = voucherPage.indexOf('if (voucherMode === "manual") {', voucherPage.indexOf('async function handleSaveExpenseVoucher'));
  const manualBranchEnd = voucherPage.indexOf('let effectiveLoadings = selectedLoadings', manualBranchStart);
  const manualBranch = voucherPage.slice(manualBranchStart, manualBranchEnd);
  assert.match(manualBranch, /sync_manual_voucher_source_entries/);
  assert.match(manualBranch, /sync_voucher_driver_earnings[\s\S]*?p_voucher_id: savedId[\s\S]*?p_driver_earning_ids: selectedDriverEarningIds/);
  assert.match(manualBranch, /driverLinkSyncFailed = true/);
  assert.match(voucherPage, /manualDriverSalaryTotal/);
  const manualExpenseTypes = voucherPage.match(/const MANUAL_EXPENSE_TYPES = \[([\s\S]*?)\] as const/)?.[1] ?? '';
  assert.doesNotMatch(manualExpenseTypes, /Driver Salary/);
  assert.match(voucherPage, /plainExpenses \+ workshopTotal \+ oilTotal \+ tyreTotal \+ dieselTotal \+ \(voucherMode === "manual" \? manualDriverSalaryTotal : 0\)/);
});

check('Salary selector data failures block silent empty-list behavior and both languages are present', () => {
  assert.match(voucherPage, /setDriverEarningsLoadError\(t\("expenses\.driverLink\.loadFailed"\)\)/);
  assert.match(voucherPage, /isLoadingDriverEarnings \|\| driverEarningsLoadError/);
  assert.match(translations, /loadFailed: "Driver Salary records or their Voucher links could not be verified/);
  assert.match(translations, /loadFailed: "ڈرائیور تنخواہ ریکارڈ یا ان کے واؤچر روابط کی تصدیق/);
  assert.match(translations, /driverSalary: \{[\s\S]*?createAndSelect:/);
  assert.match(translations, /driverSalary: \{[\s\S]*?آمدنی محفوظ اور منتخب کریں/);
});

const eligibleForVoucher = (rows, addaId, vehicleId, editingVoucherId) => rows.filter((row) =>
  row.addaId === addaId && row.vehicleId === vehicleId
  && (row.attachedVoucherId === null || row.attachedVoucherId === editingVoucherId));
const allocatedForVehicle = (rows, runId, vehicleId) => rows.filter((row) => row.salaryRunId === runId && row.vehicleId === vehicleId);

check('Synthetic same-Adda/same-vehicle eligibility permits only unattached or current-Voucher rows', () => {
  const rows = [
    { id: 'free', addaId: 'A', vehicleId: 'V1', attachedVoucherId: null },
    { id: 'current', addaId: 'A', vehicleId: 'V1', attachedVoucherId: 41 },
    { id: 'other-voucher', addaId: 'A', vehicleId: 'V1', attachedVoucherId: 42 },
    { id: 'other-vehicle', addaId: 'A', vehicleId: 'V2', attachedVoucherId: null },
    { id: 'other-adda', addaId: 'B', vehicleId: 'V1', attachedVoucherId: null },
  ];
  assert.deepEqual(eligibleForVoucher(rows, 'A', 'V1', 41).map((row) => row.id), ['free', 'current']);
});

check('Synthetic multi-vehicle payroll run selects only the earning for this Voucher vehicle', () => {
  const rows = [
    { id: 'vehicle-1', salaryRunId: 'run-1', vehicleId: 'V1' },
    { id: 'vehicle-2', salaryRunId: 'run-1', vehicleId: 'V2' },
    { id: 'other-run', salaryRunId: 'run-2', vehicleId: 'V1' },
  ];
  assert.deepEqual(allocatedForVehicle(rows, 'run-1', 'V1').map((row) => row.id), ['vehicle-1']);
});

check('Synthetic selection reconciles gross once; empty selection clears draft links only', () => {
  assert.equal([{ gross: 125.25 }, { gross: 74.75 }].reduce((sum, row) => sum + row.gross, 0), 200);
  assert.match(salarySync, /IF requested_count=0 THEN[\s\S]*?DELETE FROM public\.voucher_driver_earnings link[\s\S]*?DELETE FROM public\.expense_items item/);
});

check('Forward runtime fix enables both protected accounting guards without changing their trigger contracts', () => {
  assert.match(runtimeFix, /set_config\(''ut\.driver_salary_sync'',''on'',true\)/);
  assert.match(runtimeFix, /set_config\(''ut\.driver_accounting_sync'',''on'',true\)/);
  assert.match(runtimeFix, /salary_sync_position>=first_write_position/,
    'preflight rejects the salary sync flag when it occurs at or after the first protected allocation write');
  assert.match(runtimeFix, /accounting_sync_position>=first_write_position/,
    'postcondition requires the accounting sync flag before the first protected allocation write');
  assert.match(runtimeFix, /salary_sync_position>=accounting_sync_position/,
    'postcondition verifies both flags are set in order before allocation writes');
  assert.match(runtimeFix, /insert into public\.driver_earnings/);
  assert.match(runtimeFix, /update public\.driver_earnings/);
  assert.match(runtimeFix, /driver_earnings_protect/);
  assert.match(runtimeFix, /ut_protect_driver_accounting\(\)/);
  assert.match(runtimeFix, /driver_earnings_monthly_salary_guard/);
  assert.match(runtimeFix, /ut_protect_driver_salary_earning_rows\(\)/);
  assert.equal((runtimeFix.match(/trigger_row\.tgtype=31/g) || []).length, 4,
    'preflight and postcondition check exact BEFORE INSERT/UPDATE/DELETE row trigger events');
  assert.equal((runtimeFix.match(/trigger_row\.tgenabled='O'/g) || []).length, 4,
    'preflight and postcondition require normal enabled state');
  assert.equal((runtimeFix.match(/COALESCE\(pg_catalog\.array_length\(trigger_row\.tgattr::smallint\[\],1\),0\)=0/g) || []).length, 4,
    'preflight and postcondition reject narrowed UPDATE OF trigger definitions');
  assert.equal((runtimeFix.match(/trigger_row\.tgqual IS NULL/g) || []).length, 4,
    'preflight and postcondition require unconditional trigger definitions');
  assert.match(runtimeFix, /fixed_sync_definition:=pg_catalog\.replace\(sync_definition,manual_source,fixed_manual_source\)/,
    'only the Manual Voucher function branch text is replaced');
  assert.match(runtimeFix, /bilty_branch_hash/);
  assert.match(runtimeFix, /proowner IS NOT DISTINCT FROM before_row\.proowner[\s\S]*?proacl IS NOT DISTINCT FROM before_row\.proacl[\s\S]*?proconfig IS NOT DISTINCT FROM before_row\.proconfig[\s\S]*?prosecdef IS NOT DISTINCT FROM before_row\.prosecdef/,
    'function owner, ACL, search_path config, and SECURITY DEFINER metadata are checked unchanged');
  assert.doesNotMatch(runtimeFix, /\b(?:GRANT|REVOKE)\b/i, 'the correction does not change execute or table grants');
});

check('Forward runtime fix permits Manual Voucher remove-all only after old links/item validation and retains assertion', () => {
  assert.match(runtimeFix, /IF requested_count>0 AND item_count>1 THEN/);
  assert.match(runtimeFix, /requested_count=0 AND item_count<>0/,
    'precondition recognizes the exact deployed guard that is being narrowed');
  assert.match(salarySync, /ut_manual_voucher_source_items_assert\(\s*p_voucher_id,manual_detail\.adda_id,manual_detail\.vehicle_id\)[\s\S]*?DELETE FROM public\.voucher_driver_earnings link[\s\S]*?DELETE FROM public\.expense_items item[\s\S]*?ut_manual_voucher_source_items_assert\(/,
    'the unchanged Manual branch validates existing state first, clears links/item for empty selection, then asserts final state');
  assert.match(salarySync, /-- Existing Bilty \/ Movement Group behavior[\s\S]*?IF \(requested_count=0 AND item_count<>0\)/,
    'the existing Bilty branch retains its original empty-selection rule');
});

for (const name of checks) console.log(`PASS (offline source-contract): ${name}`);
console.log(`PASS=${checks.length} FAIL=0; no database connection or SQL execution performed.`);
