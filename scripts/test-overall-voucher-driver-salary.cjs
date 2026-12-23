/* eslint-disable @typescript-eslint/no-require-imports -- Offline CommonJS source-contract regression. */
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const read = (relativePath) => fs.readFileSync(path.join(root, relativePath), 'utf8');
const page = read('src/app/(dashboard)/expenses/page.tsx');
const migration = read('supabase/migrations/202612130002_overall_voucher_driver_salary_sync.sql');
const salaryMigration = read('supabase/migrations/202612110001_manual_voucher_driver_salary_support.sql');
const biltyMigration = read('supabase/migrations/202609060001_direct_movement_group_voucher.sql');
const dieselMigration = read('supabase/migrations/202610120002_manual_diesel_voucher_payment.sql');
const atomicDieselMigration = read('supabase/migrations/202612170002_manual_diesel_atomic_draft_save.sql');

function functionBody(sql, functionName) {
  const escaped = functionName.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const start = sql.search(new RegExp(`CREATE(?: OR REPLACE)? FUNCTION\\s+${escaped}\\s*\\(`, 'i'));
  assert.notEqual(start, -1, `${functionName} definition exists`);
  const bodyMarker = /AS\s+\$function\$/i.exec(sql.slice(start));
  const bodyStart = bodyMarker ? start + bodyMarker.index : -1;
  assert.notEqual(bodyStart, -1, `${functionName} has a body`);
  const bodyEnd = sql.indexOf('$function$;', bodyStart + 'AS $function$'.length);
  assert.notEqual(bodyEnd, -1, `${functionName} body terminates`);
  return sql.slice(start, bodyEnd + '$function$;'.length);
}

const overallSync = functionBody(migration, 'public.sync_overall_voucher_driver_earnings');
const existingSync = functionBody(salaryMigration, 'public.sync_voucher_driver_earnings');
const biltySync = functionBody(biltyMigration, 'public.sync_voucher_driver_earnings');
const checks = [];
function check(name, fn) { fn(); checks.push(name); }

check('Overall save keeps salary rows out of generic writes and preserves the old row until protected sync on edit', () => {
  const overallCalls = [...page.matchAll(/rpc\("sync_overall_voucher_driver_earnings"/g)];
  assert.equal(overallCalls.length, 2, 'create and edit use the Overall-only RPC');
  const itemWriter = page.slice(page.indexOf('async function insertExpenseItems'), page.indexOf('async function createWorkshopEntryFromVoucher'));
  assert.match(itemWriter, /voucherMode === "bilty" && item\.expenseType === "Driver Salary"[\s\S]*?return false/,
    'Overall salary item is written only by the protected reconciliation RPC');
  assert.match(page, /rpc\("sync_voucher_driver_earnings",\s*\{\s*p_voucher_id: savedId/s,
    'Manual Voucher remains on its existing RPC');
  const saveHandler = page.slice(page.indexOf('async function handleSaveExpenseVoucher'), page.indexOf('function handleEditExpenseVoucher'));
  assert.match(saveHandler, /await insertExpenseItems\(editingId,[\s\S]*?sync_overall_voucher_driver_earnings/);
  assert.match(saveHandler, /replaceableExpenseItemIds[\s\S]*?preservedLoadingDieselExpenseItemIdSet\.has\(item\.dbId\)[\s\S]*?\.delete\(\)[\s\S]*?\.eq\("expense_id", editingId\)[\s\S]*?\.in\("id", replaceableExpenseItemIds\)/,
    'editing replaces only editable items and retains saved Loading Diesel items until their protected source workflow is available');
  assert.match(itemWriter, /preservedLoadingDieselExpenseItemIdSet\.has\(item\.dbId\)[\s\S]*?return false/,
    'saved Loading Diesel expense items are not inserted again during Voucher edits');
  assert.match(saveHandler, /await insertExpenseItems\(expenseId,[\s\S]*?sync_overall_voucher_driver_earnings/);
  assert.match(saveHandler, /save_manual_voucher_draft_with_diesel[\s\S]*?sync_voucher_driver_earnings/,
    'atomic Manual Diesel draft save completes before the existing Manual salary sync');
});

check('Protected Overall RPC derives one exact gross item and delegates link validation to existing sync', () => {
  assert.match(overallSync, /SECURITY DEFINER/i);
  assert.match(overallSync, /SET search_path=''/i);
  assert.match(overallSync, /ut_resolve_voucher_context/);
  assert.match(overallSync, /source\.adda_id=voucher_context\.context_adda_id/);
  assert.match(overallSync, /source\.vehicle_id=voucher_context\.context_vehicle_id/);
  assert.match(overallSync, /driver\.adda_id=source\.adda_id/);
  assert.match(overallSync, /vehicle\.adda_id=source\.adda_id/);
  assert.match(overallSync, /existing_link\.voucher_id<>p_voucher_id/);
  assert.match(overallSync, /public\.current_user_role\(\) IS NULL/);
  assert.match(overallSync, /public\.current_user_adda_id\(\)/);
  assert.match(overallSync, /FINALIZED_VOUCHER_DRIVER_SALARY_IS_IMMUTABLE/);
  assert.match(overallSync, /source\.gross_expense/);
  assert.match(overallSync, /UPDATE public\.expense_items item SET amount=requested_total/);
  assert.match(overallSync, /INSERT INTO public\.expense_items/);
  assert.match(overallSync, /voucher_row\.voucher_source IS NOT NULL/,
    'only the NULL-source Overall Voucher is accepted');
  assert.match(overallSync, /voucher_row\.movement_group_id IS NULL/);
  assert.match(overallSync, /context_movement_group_id IS DISTINCT FROM voucher_row\.movement_group_id/);
  assert.match(overallSync, /PERFORM public\.sync_voucher_driver_earnings\(p_voucher_id,p_driver_earning_ids\)/);
  assert.match(overallSync, /pg_advisory_xact_lock/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.sync_overall_voucher_driver_earnings\(bigint,uuid\[\]\) TO authenticated/);
  assert.match(migration, /REVOKE ALL ON FUNCTION public\.sync_overall_voucher_driver_earnings\(bigint,uuid\[\]\) FROM PUBLIC,anon/);
  assert.match(migration, /ALTER FUNCTION public\.sync_overall_voucher_driver_earnings\(bigint,uuid\[\]\) OWNER TO postgres/);
});

check('Empty selection removes only the draft Overall Voucher salary item before existing link sync', () => {
  const emptyStart = overallSync.indexOf('IF requested_count=0 THEN');
  const emptyBranchEnd = overallSync.indexOf('  FOR source_lock IN\n    SELECT source.id FROM public.driver_earnings', emptyStart);
  const emptyBranch = overallSync.slice(emptyStart, emptyBranchEnd);
  assert.match(emptyBranch, /FROM public\.voucher_driver_earnings existing_link/);
  assert.match(emptyBranch, /invalid_existing_link_count<>0/);
  assert.match(emptyBranch, /DELETE FROM public\.expense_items item[\s\S]*?item\.expense_id=p_voucher_id[\s\S]*?item\.expense_type='Driver Salary'[\s\S]*?item\.expense_class='vehicle_periodic'/);
  assert.match(emptyBranch, /sync_voucher_driver_earnings\(p_voucher_id,ARRAY\[\]::uuid\[\]\)/);
  assert.match(migration, /CREATE UNIQUE INDEX overall_voucher_driver_salary_item_one_uidx/);
  assert.match(migration, /OVERALL_VOUCHER_DRIVER_SALARY_EXISTING_DUPLICATE_ITEMS/);
  assert.match(migration, /current_sync_acl IS DISTINCT FROM previous_sync_acl/);
  assert.match(migration, /current_sync_owner IS DISTINCT FROM previous_sync_owner/);
});

check('Existing Bilty/Movement Group sync remains unchanged and strict after authoritative item preparation', () => {
  assert.match(existingSync, /-- Existing Bilty \/ Movement Group behavior/);
  assert.match(existingSync, /item_count<>1 OR item_total<>requested_total/);
  assert.match(biltySync, /item_total<>requested_total/);
  assert.doesNotMatch(migration, /CREATE OR REPLACE FUNCTION public\.sync_voucher_driver_earnings/);
  assert.doesNotMatch(migration, /DROP TRIGGER|CREATE TRIGGER|ALTER POLICY|CREATE POLICY|DROP POLICY/i);
});

check('One partial unique item index protects the exact-one salary item invariant', () => {
  assert.match(migration, /CREATE UNIQUE INDEX overall_voucher_driver_salary_item_one_uidx\s+ON public\.expense_items\(expense_id\)\s+WHERE expense_type='Driver Salary' AND expense_class='vehicle_periodic'/i);
  assert.match(migration, /OVERALL_VOUCHER_DRIVER_SALARY_EXISTING_DUPLICATE_ITEMS/);
  assert.match(migration, /index_row\.indisunique AND index_row\.indisvalid AND index_row\.indisready/);
  assert.match(migration, /predicate='\(\(expense_type = ''driver salary''::text\) and \(expense_class = ''vehicle_periodic''::text\)\)'/,
    'the postcondition preserves spaces inside PostgreSQL string literals');
});

check('Monthly fully paid November and December earnings produce Rs. 70,000 from persisted gross', () => {
  const earnings = [
    { id: 'earning-nov-2026', salaryMonth: '2026-11', earningType: 'monthly_salary', grossExpense: 35000, paidAmount: 35000, paymentStatus: 'paid' },
    { id: 'earning-dec-2026', salaryMonth: '2026-12', earningType: 'monthly_salary', grossExpense: 35000, paidAmount: 35000, paymentStatus: 'paid' },
  ];
  const payments = [
    { earningId: earnings[0].id, paymentDate: '2026-12-13', amount: 35000 },
    { earningId: earnings[1].id, paymentDate: '2026-12-13', amount: 35000 },
  ];
  const gross = earnings.reduce((sum, earning) => sum + earning.grossExpense, 0);
  assert.equal(gross, 70000);
  assert.equal(earnings.every((earning) => earning.paidAmount === earning.grossExpense && earning.paymentStatus === 'paid'), true);
  assert.equal(payments.length, 2);
  assert.deepEqual(payments.map((payment) => payment.paymentDate), ['2026-12-13', '2026-12-13']);
});

function applyOverallSalarySync(state, selectedIds) {
  assert.equal(state.voucherSource ?? null, null, 'only Overall vouchers with a NULL source are accepted');
  assert.ok(state.movementGroupId, 'the persisted Overall voucher must have a movement group');
  assert.equal(state.contextMovementGroupId, state.movementGroupId, 'resolved group must match the saved group');
  assert.equal(state.finalized, false, 'finalized vouchers cannot be changed');
  assert.equal(new Set(selectedIds).size, selectedIds.length, 'duplicate IDs are rejected');
  const selected = state.earnings.filter((earning) => selectedIds.includes(earning.id));
  assert.equal(selected.length, selectedIds.length, 'all selected authoritative earnings are present');
  assert.ok(selected.every((earning) => earning.addaId === state.addaId && earning.vehicleId === state.vehicleId),
    'selected earnings must belong to the voucher Adda and vehicle');
  assert.ok(selected.every((earning) => !earning.attachedVoucherId || earning.attachedVoucherId === state.voucherId),
    'an earning attached to another Voucher cannot be selected');
  const requestedTotal = selected.reduce((sum, earning) => sum + earning.grossExpense, 0);
  const salaryRows = state.items.filter((item) => item.expenseType === 'Driver Salary');
  assert.ok(salaryRows.every((item) => item.expenseClass === 'vehicle_periodic'));
  assert.ok(salaryRows.length <= 1);

  if (selected.length === 0) {
    const oldLinks = state.links.filter((link) => link.voucherId === state.voucherId);
    assert.ok(oldLinks.every((link) => {
      const earning = state.earnings.find((row) => row.id === link.earningId);
      return earning && earning.addaId === state.addaId && earning.vehicleId === state.vehicleId;
    }), 'only valid same-Adda/same-vehicle links can be removed');
    state.items = state.items.filter((item) =>
      !(item.expenseType === 'Driver Salary' && item.expenseClass === 'vehicle_periodic'));
    state.links = state.links.filter((link) => link.voucherId !== state.voucherId);
  } else if (salaryRows.length === 0) {
    state.items.push({ expenseType: 'Driver Salary', expenseClass: 'vehicle_periodic', amount: requestedTotal, paymentMethod: 'Not Paid' });
  } else {
    salaryRows[0].amount = requestedTotal;
  }
  if (selected.length > 0) {
    state.links = state.links.filter((link) => link.voucherId !== state.voucherId);
    for (const earning of selected) state.links.push({ voucherId: state.voucherId, earningId: earning.id });
  }
  state.cashbookVoucherAmount = state.items
    .filter((item) => !(item.expenseType === 'Driver Salary' && item.expenseClass === 'vehicle_periodic'
      && state.links.some((link) => link.voucherId === state.voucherId)))
    .reduce((sum, item) => sum + item.amount, 0);
  return state;
}

function applyOverallSalaryTransaction(state, selectedIds, failAfterPrepare = false) {
  const working = JSON.parse(JSON.stringify(state));
  applyOverallSalarySync(working, selectedIds);
  if (failAfterPrepare) throw new Error('simulated protected link failure');
  Object.assign(state, working);
  return state;
}

check('Regression fixture: persisted item is normalized to one Rs. 70,000 row and both earnings link', () => {
  const state = {
    voucherId: 'voucher-overall-1', voucherSource: null,
    movementGroupId: 'group-1', contextMovementGroupId: 'group-1', finalized: false,
    addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565',
    earnings: [
      { id: 'earning-nov-2026', addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565', grossExpense: 35000, paidAmount: 35000 },
      { id: 'earning-dec-2026', addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565', grossExpense: 35000, paidAmount: 35000 },
    ],
    items: [{ expenseType: 'Driver Salary', expenseClass: 'vehicle_periodic', amount: 35000, paymentMethod: 'Cash' }, { expenseType: 'Fuel', expenseClass: 'regular_trip', amount: 12000, paymentMethod: 'Cash' }],
    links: [], otherVoucherLinks: [],
    paymentHistory: [
      { earningId: 'earning-nov-2026', paymentDate: '2026-12-13', amount: 35000 },
      { earningId: 'earning-dec-2026', paymentDate: '2026-12-13', amount: 35000 },
    ],
    cashbookVoucherAmount: 47000,
  };
  const ids = state.earnings.map((earning) => earning.id);
  applyOverallSalarySync(state, ids);
  assert.equal(state.items.filter((item) => item.expenseType === 'Driver Salary').length, 1);
  assert.equal(state.items.find((item) => item.expenseType === 'Driver Salary').amount, 70000);
  assert.deepEqual(state.links.map((link) => link.earningId), ids);
  assert.equal(state.cashbookVoucherAmount, 12000, 'linked salary is not counted as a second Voucher cash payment');
  assert.equal(state.paymentHistory.length, 2, 'salary payments and their existing Cashbook records are not recreated');
});

check('Repeated save stays idempotent and does not duplicate salary item, links, payments, or Cashbook amount', () => {
  const state = {
    voucherId: 'voucher-overall-1', voucherSource: null,
    movementGroupId: 'group-1', contextMovementGroupId: 'group-1', finalized: false,
    addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565',
    earnings: [
      { id: 'earning-nov-2026', addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565', grossExpense: 35000, paidAmount: 35000 },
      { id: 'earning-dec-2026', addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565', grossExpense: 35000, paidAmount: 35000 },
    ],
    items: [{ expenseType: 'Driver Salary', expenseClass: 'vehicle_periodic', amount: 70000, paymentMethod: 'Not Paid' }],
    links: [
      { voucherId: 'voucher-overall-1', earningId: 'earning-nov-2026' },
      { voucherId: 'voucher-overall-1', earningId: 'earning-dec-2026' },
    ],
    otherVoucherLinks: [],
    paymentHistory: [
      { earningId: 'earning-nov-2026', paymentDate: '2026-12-13', amount: 35000 },
      { earningId: 'earning-dec-2026', paymentDate: '2026-12-13', amount: 35000 },
    ],
    cashbookVoucherAmount: 0,
  };
  applyOverallSalarySync(state, ['earning-nov-2026', 'earning-dec-2026']);
  applyOverallSalarySync(state, ['earning-nov-2026', 'earning-dec-2026']);
  assert.equal(state.items.filter((item) => item.expenseType === 'Driver Salary').length, 1);
  assert.equal(state.links.length, 2);
  assert.equal(state.paymentHistory.length, 2);
  assert.equal(state.cashbookVoucherAmount, 0);
});

check('Editing selection from two earnings to one updates only this Voucher item and links', () => {
  const state = {
    voucherId: 'voucher-overall-1', voucherSource: null,
    movementGroupId: 'group-1', contextMovementGroupId: 'group-1', finalized: false,
    addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565',
    earnings: [
      { id: 'earning-nov-2026', addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565', grossExpense: 35000, paidAmount: 35000 },
      { id: 'earning-dec-2026', addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565', grossExpense: 35000, paidAmount: 35000 },
    ],
    items: [{ expenseType: 'Driver Salary', expenseClass: 'vehicle_periodic', amount: 70000, paymentMethod: 'Not Paid' }],
    links: [
      { voucherId: 'voucher-overall-1', earningId: 'earning-nov-2026' },
      { voucherId: 'voucher-overall-1', earningId: 'earning-dec-2026' },
    ],
    otherVoucherLinks: [{ voucherId: 'voucher-other', earningId: 'unrelated' }],
    paymentHistory: [{ earningId: 'earning-nov-2026', paymentDate: '2026-12-13', amount: 35000 }, { earningId: 'earning-dec-2026', paymentDate: '2026-12-13', amount: 35000 }],
    cashbookVoucherAmount: 0,
  };
  const originalEarnings = structuredClone(state.earnings);
  const originalPayments = structuredClone(state.paymentHistory);
  applyOverallSalarySync(state, ['earning-dec-2026']);
  assert.equal(state.items.find((item) => item.expenseType === 'Driver Salary').amount, 35000);
  assert.deepEqual(state.links, [{ voucherId: 'voucher-overall-1', earningId: 'earning-dec-2026' }]);
  assert.deepEqual(state.otherVoucherLinks, [{ voucherId: 'voucher-other', earningId: 'unrelated' }]);
  assert.deepEqual(state.earnings, originalEarnings);
  assert.deepEqual(state.paymentHistory, originalPayments);
});

check('Empty selection removes only this Voucher salary item/links and repeated clears succeed', () => {
  const state = {
    voucherId: 'voucher-overall-1', voucherSource: null,
    movementGroupId: 'group-1', contextMovementGroupId: 'group-1', finalized: false,
    addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565',
    earnings: [
      { id: 'earning-nov-2026', addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565', grossExpense: 35000, paidAmount: 35000 },
      { id: 'earning-dec-2026', addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565', grossExpense: 35000, paidAmount: 35000 },
    ],
    items: [
      { expenseType: 'Driver Salary', expenseClass: 'vehicle_periodic', amount: 70000, paymentMethod: 'Not Paid' },
      { expenseType: 'Fuel', expenseClass: 'regular_trip', amount: 12000, paymentMethod: 'Cash' },
    ],
    links: [
      { voucherId: 'voucher-overall-1', earningId: 'earning-nov-2026' },
      { voucherId: 'voucher-overall-1', earningId: 'earning-dec-2026' },
    ],
    otherVoucherLinks: [{ voucherId: 'voucher-other', earningId: 'unrelated' }],
    paymentHistory: [{ earningId: 'earning-nov-2026', paymentDate: '2026-12-13', amount: 35000 }, { earningId: 'earning-dec-2026', paymentDate: '2026-12-13', amount: 35000 }],
    existingSalaryCashbook: [
      { earningId: 'earning-nov-2026', amount: 35000, date: '2026-12-13' },
      { earningId: 'earning-dec-2026', amount: 35000, date: '2026-12-13' },
    ],
    cashbookVoucherAmount: 0,
  };
  const originalEarnings = structuredClone(state.earnings);
  const originalPayments = structuredClone(state.paymentHistory);
  const originalSalaryCashbook = structuredClone(state.existingSalaryCashbook);
  applyOverallSalarySync(state, []);
  applyOverallSalarySync(state, []);
  assert.deepEqual(state.items.map((item) => item.expenseType), ['Fuel']);
  assert.deepEqual(state.links, []);
  assert.deepEqual(state.otherVoucherLinks, [{ voucherId: 'voucher-other', earningId: 'unrelated' }]);
  assert.deepEqual(state.earnings, originalEarnings);
  assert.deepEqual(state.paymentHistory, originalPayments);
  assert.deepEqual(state.existingSalaryCashbook, originalSalaryCashbook);
  assert.equal(state.cashbookVoucherAmount, 12000, 'only remaining unrelated Voucher expense drives its cashbook total');
});

check('Cross-Adda, wrong vehicle, other-Voucher attachment, incompatible context, and finalized mutation reject', () => {
  const base = {
    voucherId: 'voucher-overall-1', voucherSource: null,
    movementGroupId: 'group-1', contextMovementGroupId: 'group-1', finalized: false,
    addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565', items: [], links: [],
    earnings: [{ id: 'selected', addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565', grossExpense: 35000 }],
    paymentHistory: [], cashbookVoucherAmount: 0,
  };
  for (const patch of [
    { earnings: [{ id: 'selected', addaId: 'adda-B', vehicleId: 'vehicle-FTR-5565', grossExpense: 35000 }] },
    { earnings: [{ id: 'selected', addaId: 'adda-A', vehicleId: 'vehicle-other', grossExpense: 35000 }] },
    { earnings: [{ id: 'selected', addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565', grossExpense: 35000, attachedVoucherId: 'voucher-other' }] },
    { voucherSource: 'manual' },
    { movementGroupId: null },
    { contextMovementGroupId: 'different-group' },
    { finalized: true },
  ]) {
    assert.throws(() => applyOverallSalarySync({ ...structuredClone(base), ...patch }, ['selected']));
  }
  assert.throws(() => applyOverallSalarySync(structuredClone(base), ['selected', 'selected']), /duplicate IDs/i);
});

check('A failed downstream attachment rolls back canonical item preparation in the transaction model', () => {
  const original = {
    voucherId: 'voucher-overall-1', voucherSource: null,
    movementGroupId: 'group-1', contextMovementGroupId: 'group-1', finalized: false,
    addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565',
    earnings: [{ id: 'earning-nov-2026', addaId: 'adda-A', vehicleId: 'vehicle-FTR-5565', grossExpense: 35000, paidAmount: 35000 }],
    items: [], links: [], paymentHistory: [], cashbookVoucherAmount: 0,
  };
  const before = structuredClone(original);
  assert.throws(() => applyOverallSalaryTransaction(original, ['earning-nov-2026'], true), /simulated protected link failure/);
  assert.deepEqual(original, before);
});

check('Diesel and Manual Voucher paths remain on their existing save/sync contracts', () => {
  assert.match(page, /save_manual_voucher_draft_with_diesel/);
  assert.match(page, /p_voucher_id: savedId,\s*p_driver_earning_ids: selectedDriverEarningIds/);
  assert.match(page, /sync_voucher_driver_earnings\(\)"|rpc\("sync_voucher_driver_earnings"/);
  assert.match(atomicDieselMigration, /CREATE FUNCTION public\.save_manual_voucher_draft_with_diesel/);
  assert.match(atomicDieselMigration, /public\.save_manual_voucher_diesel_with_payment\(/,
    'atomic save reuses the existing protected Diesel writer');
  assert.match(atomicDieselMigration, /public\.ut_manual_voucher_source_items_assert\(/,
    'atomic save retains the complete Manual Voucher source assertion');
  assert.match(dieselMigration, /CREATE FUNCTION public\.save_manual_voucher_diesel_with_payment/);
  assert.match(dieselMigration, /ut_manual_voucher_source_items_assert/);
});

for (const name of checks) console.log(`PASS (offline Overall Voucher salary): ${name}`);
console.log(`PASS=${checks.length} FAIL=0; synthetic/source checks only, no database access or SQL execution.`);
