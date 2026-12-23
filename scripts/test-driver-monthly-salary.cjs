/* eslint-disable @typescript-eslint/no-require-imports -- This regression harness intentionally runs as CommonJS. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const ts = require("typescript");

const sourcePath = path.join(__dirname, "..", "src", "lib", "drivers", "salaryCalculations.ts");
const source = fs.readFileSync(sourcePath, "utf8");
const compiled = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText;
const compiledSalaryModule = { exports: {} };
new Function("module", "exports", "require", compiled)(compiledSalaryModule, compiledSalaryModule.exports, require);
const { allocateDeductionWithinEarnings, allocateMoneyByWeight, allocateSalaryComponentsByDayType, buildMonthlyDutySnapshot, calculateNetSalary, enumerateDateOnlyRange, fixedThirtyDayBasic } = compiledSalaryModule.exports;
const translationsSource = fs.readFileSync(path.join(__dirname, "..", "src", "i18n", "translations.ts"), "utf8");
const compiledTranslations = ts.transpileModule(translationsSource, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText;
const compiledTranslationsModule = { exports: {} };
new Function("module", "exports", compiledTranslations)(compiledTranslationsModule, compiledTranslationsModule.exports);
const salaryUiSource = fs.readFileSync(path.join(__dirname, "..", "src", "components", "drivers", "DriverSalaryAccount.tsx"), "utf8");
const manualVoucherSalaryUiSource = fs.readFileSync(path.join(__dirname, "..", "src", "components", "expenses", "ManualVoucherDriverSalaryComposer.tsx"), "utf8");
const salaryTranslationKeys = new Set([
  ...[...salaryUiSource.matchAll(/t\(["'](drivers\.account\.[^"']+)["']/g)].map((match) => match[1]),
  ...[...manualVoucherSalaryUiSource.matchAll(/t\(["']((?:drivers\.account|expenses\.manual\.driverSalary|expenses\.driverLink)\.[^"']+)["']/g)].map((match) => match[1]),
  "common.paymentStatus.paid", "common.paymentStatus.partial", "common.paymentStatus.unpaid",
]);
const hasTranslation = (value, key) => key.split(".").every((part) => { value = value?.[part]; return value !== undefined; });
const missingSalaryTranslations = [...salaryTranslationKeys].flatMap((key) => ["en", "ur"].filter((language) => !hasTranslation(compiledTranslationsModule.exports.translations[language], key)).map((language) => `${language}:${key}`));
assert.deepEqual(missingSalaryTranslations, [], "static Driver Salary labels exist in both languages");

assert.equal(fixedThirtyDayBasic(90000, 1), 3000);
assert.equal(fixedThirtyDayBasic(90000, 31), 93000);
assert.deepEqual(enumerateDateOnlyRange("2024-02-28", "2024-03-01"), ["2024-02-28", "2024-02-29", "2024-03-01"]);
assert.deepEqual(enumerateDateOnlyRange("2026-12-31", "2027-01-01"), ["2026-12-31", "2027-01-01"]);
assert.throws(() => enumerateDateOnlyRange("2026-02-30", "2026-03-01"), /Invalid calendar date/);
assert.throws(() => enumerateDateOnlyRange("2026-03-02", "2026-03-01"), /reversed/);

const report = buildMonthlyDutySnapshot({
  periodStart: "2026-10-01",
  periodEnd: "2026-10-31",
  sources: [
    { date: "2026-10-01", vehicleId: "truck-a", source: "loading" },
    { date: "2026-10-01", vehicleId: "truck-a", source: "loading" },
    { date: "2026-10-01", vehicleId: "truck-b", source: "manual_voucher", finalized: true },
    { date: "2026-10-02", vehicleId: "truck-b", source: "manual_voucher", finalized: false },
    { date: "2026-10-03", vehicleId: "truck-b", source: "manual_voucher", finalized: true },
  ],
  leaves: [
    { startDate: "2026-10-01", endDate: "2026-10-02", type: "personal", status: "approved", vehicleId: "truck-b" },
    { startDate: "2026-10-04", endDate: "2026-10-04", type: "adda", status: "pending" },
  ],
});
assert.equal(report.dutyDays, 2, "same date across sources and vehicles counts once");
assert.equal(report.paidLeaveDays, 1, "approved leave overlapping duty does not double count");
assert.equal(report.unpaidLeaveDays, 1, "unapproved leave without duty is unpaid");
assert.equal(report.payableDays, 3);
assert.deepEqual(report.dutyDates, ["2026-10-01", "2026-10-03"]);
assert.deepEqual(report.paidLeaveDates, ["2026-10-02"]);
assert.deepEqual(report.allocations, [
  { vehicleId: "truck-a", dutyDayWeight: 0.5, paidLeaveDayWeight: 0, weight: 0.5 },
  { vehicleId: "truck-b", dutyDayWeight: 1.5, paidLeaveDayWeight: 1, weight: 2.5 },
]);
assert.equal(report.allocations.reduce((sum, row) => sum + row.weight, 0), report.payableDays, "resolved vehicle weights equal payable calendar days");

const unpaidLeaveAndDuty = buildMonthlyDutySnapshot({
  periodStart: "2026-10-01",
  periodEnd: "2026-10-31",
  sources: [{ date: "2026-10-05", vehicleId: "truck-a", source: "loading" }],
  leaves: [
    { startDate: "2026-10-05", endDate: "2026-10-05", type: "personal", status: "rejected" },
    { startDate: "2026-10-06", endDate: "2026-10-06", type: "adda", status: "pending" },
  ],
});
assert.equal(unpaidLeaveAndDuty.unpaidLeaveDays, 1, "unapproved leave overlapping recorded duty is not counted as an unpaid absence; no-duty leave is");
assert.equal(unpaidLeaveAndDuty.payableDays, 1, "unpaid leave summary does not alter duty-based payable days");

const overlappingLeaves = buildMonthlyDutySnapshot({
  periodStart: "2026-10-01",
  periodEnd: "2026-10-31",
  sources: [],
  leaves: [
    { startDate: "2026-10-05", endDate: "2026-10-07", type: "personal", status: "pending" },
    { startDate: "2026-10-06", endDate: "2026-10-08", type: "adda", status: "rejected" },
    { startDate: "2026-10-07", endDate: "2026-10-09", type: "personal", status: "approved", vehicleId: "truck-a" },
  ],
});
assert.equal(overlappingLeaves.paidLeaveDays, 3, "approved leave dates are paid and counted once");
assert.equal(overlappingLeaves.unpaidLeaveDays, 2, "overlapping unpaid leave dates are counted once and approved dates take precedence");
assert.equal(overlappingLeaves.paidPersonalLeaveDays, 3);
assert.equal(overlappingLeaves.paidAddaLeaveDays, 0);
assert.deepEqual(overlappingLeaves.paidLeaveDates, ["2026-10-07", "2026-10-08", "2026-10-09"]);
assert.deepEqual(overlappingLeaves.allocations, [{ vehicleId: "truck-a", dutyDayWeight: 0, paidLeaveDayWeight: 3, weight: 3 }]);

const approvedLeaveOnly = buildMonthlyDutySnapshot({
  periodStart: "2026-10-01",
  periodEnd: "2026-10-31",
  sources: [],
  leaves: [{ startDate: "2026-10-11", endDate: "2026-10-15", type: "personal", status: "approved", vehicleId: "truck-leave-only" }],
});
assert.equal(approvedLeaveOnly.dutyDays, 0, "leave-only period does not invent vehicle duty");
assert.equal(approvedLeaveOnly.paidLeaveDays, 5, "approved leave-only period retains paid days");
assert.equal(approvedLeaveOnly.payableDays, 5, "approved leave-only days remain payable in preview");
assert.deepEqual(approvedLeaveOnly.allocations, [{ vehicleId: "truck-leave-only", dutyDayWeight: 0, paidLeaveDayWeight: 5, weight: 5 }], "approved leave-only period allocates to the saved real Vehicle without inventing duty");
assert.deepEqual(approvedLeaveOnly.unresolvedPaidLeaveDates, []);
assert.equal(approvedLeaveOnly.allocations.reduce((sum, row) => sum + row.weight, 0), approvedLeaveOnly.payableDays);
assert.equal(fixedThirtyDayBasic(90000, approvedLeaveOnly.payableDays), 15000, "leave-only preview uses the approved fixed-30-day salary amount");

const leaveOnlyFromAssignment = buildMonthlyDutySnapshot({
  periodStart: "2026-10-01", periodEnd: "2026-10-31", sources: [],
  assignments: [{ vehicleId: "truck-history", startDate: "2026-10-01", endDate: null }],
  leaves: [{ startDate: "2026-10-20", endDate: "2026-10-21", type: "adda", status: "approved", id: "history-leave" }],
});
assert.equal(leaveOnlyFromAssignment.dutyDays, 0);
assert.equal(leaveOnlyFromAssignment.paidAddaLeaveDays, 2);
assert.deepEqual(leaveOnlyFromAssignment.allocations, [{ vehicleId: "truck-history", dutyDayWeight: 0, paidLeaveDayWeight: 2, weight: 2 }]);

const unresolvedLeaveOnly = buildMonthlyDutySnapshot({
  periodStart: "2026-10-01", periodEnd: "2026-10-31", sources: [],
  leaves: [{ startDate: "2026-10-22", endDate: "2026-10-22", type: "personal", status: "approved", id: "unmapped-leave" }],
});
assert.equal(unresolvedLeaveOnly.paidLeaveDays, 1, "unresolved approved leave remains payable in preview");
assert.deepEqual(unresolvedLeaveOnly.allocations, [], "unresolved leave never creates a fake Vehicle allocation");
assert.deepEqual(unresolvedLeaveOnly.unresolvedPaidLeaveDates, [{ date: "2026-10-22", leaveType: "personal", leaveId: "unmapped-leave" }]);

const mixedHistoryResolution = buildMonthlyDutySnapshot({
  periodStart: "2026-10-01", periodEnd: "2026-10-31", sources: [],
  assignments: [
    { vehicleId: "truck-b", startDate: "2026-10-23", endDate: "2026-10-23" },
    { vehicleId: "truck-a", startDate: "2026-10-24", endDate: "2026-10-24" },
    { vehicleId: "truck-b", startDate: "2026-10-24", endDate: "2026-10-24" },
  ],
  leaves: [{ startDate: "2026-10-23", endDate: "2026-10-24", type: "personal", status: "approved", id: "mixed-leave", vehicleId: "truck-a" }],
});
assert.deepEqual(mixedHistoryResolution.allocations, [
  { vehicleId: "truck-a", dutyDayWeight: 0, paidLeaveDayWeight: 2, weight: 2 },
], "an explicit saved leave Vehicle wins over conflicting assignment history");
const ambiguousAssignmentWithoutMapping = buildMonthlyDutySnapshot({
  periodStart: "2026-10-01", periodEnd: "2026-10-31", sources: [],
  assignments: [
    { vehicleId: "truck-a", startDate: "2026-10-24", endDate: "2026-10-24" },
    { vehicleId: "truck-b", startDate: "2026-10-24", endDate: "2026-10-24" },
  ],
  leaves: [{ startDate: "2026-10-24", endDate: "2026-10-24", type: "adda", status: "approved", id: "ambiguous-unmapped" }],
});
assert.deepEqual(ambiguousAssignmentWithoutMapping.allocations, [], "ambiguous assignment history never fabricates a leave allocation");
assert.deepEqual(ambiguousAssignmentWithoutMapping.unresolvedPaidLeaveDates, [{ date: "2026-10-24", leaveType: "adda", leaveId: "ambiguous-unmapped" }]);

const approvedTypeOverlap = buildMonthlyDutySnapshot({
  periodStart: "2026-10-01", periodEnd: "2026-10-31", sources: [],
  leaves: [
    { id: "older", startDate: "2026-10-25", endDate: "2026-10-25", type: "personal", status: "approved", createdAt: "2026-10-01T00:00:00Z", reviewedAt: "2026-10-01T01:00:00Z", vehicleId: "truck-a" },
    { id: "newer", startDate: "2026-10-25", endDate: "2026-10-25", type: "adda", status: "approved", createdAt: "2026-10-02T00:00:00Z", reviewedAt: "2026-10-02T01:00:00Z", vehicleId: "truck-b" },
  ],
});
assert.equal(approvedTypeOverlap.paidLeaveDays, 1, "overlapping paid leave records never double count one date");
assert.equal(approvedTypeOverlap.paidAddaLeaveDays, 1, "the latest approved record supplies the leave category");
assert.equal(approvedTypeOverlap.paidPersonalLeaveDays, 0);
assert.deepEqual(approvedTypeOverlap.allocations, [{ vehicleId: "truck-b", dutyDayWeight: 0, paidLeaveDayWeight: 1, weight: 1 }]);

const migrationPath = path.join(__dirname, "..", "supabase", "migrations", "202612080001_driver_monthly_salary_payroll.sql");
const migration = fs.readFileSync(migrationPath, "utf8");
assert.match(migration, /UNIQUE\(driver_id,salary_month\)/, "one salary run per Driver/month");
assert.match(migration, /public\.rebuild_driver_accounting\(p_driver_id\)/, "salary rows reuse the existing payable/payment rebuild");
assert.match(migration, /public\.save_driver_payment\(p_payment_id,p_driver_id,p_payment_date,p_advance_used,p_payment_now,p_payment_method,p_reference_no,p_remarks\)/, "payment wrapper preserves the existing payment RPC");
assert.match(migration, /public\.voucher_driver_earnings/, "existing Salary Voucher links remain authoritative");
assert.match(migration, /DRIVER_MONTHLY_SALARY_DRIVER_TENANT_KEY_MISSING/, "migration preconditions require the Driver tenant key");
assert.match(migration, /SET search_path=''/, "new protected database functions pin an empty search path");
assert.match(migration, /PRIMARY KEY\(adda_id,request_id\)/, "payment request keys are unique per Adda/request");
assert.match(migration, /pg_advisory_xact_lock\(pg_catalog\.hashtextextended\(driver_row\.adda_id::text\|\|':'\|\|p_request_id::text/, "payment retries serialize by tenant/request key");
assert.match(migration, /REVOKE ALL ON public\.driver_salary_runs,[\s\S]*?FROM PUBLIC,anon,authenticated/, "direct salary table writes are denied to clients");
assert.match(migration, /CREATE POLICY driver_salary_runs_tenant_select ON public\.driver_salary_runs FOR SELECT TO authenticated\s+USING\(public\.is_super_admin\(\) OR adda_id=public\.current_user_adda_id\(\)\)/, "salary read policy is tenant-scoped and active-profile helpers gate the context");
assert.match(migration, /FOREIGN KEY\(vehicle_id,adda_id\)\s+REFERENCES public\.vehicles\(id,adda_id\)/, "leave vehicle and salary allocations are bound to the exact Adda");
assert.match(migration, /vehicle_assigned_by uuid REFERENCES public\.profiles\(id\), vehicle_assigned_at timestamptz/);
assert.match(migration, /vehicle_assigned_by=actor_id,\s+vehicle_assigned_at=pg_catalog\.now\(\)/, "manual leave-to-vehicle mapping records Admin and time");
assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.get_driver_monthly_salary_preview\([\s\S]*?TO authenticated;/, "new user-facing salary RPCs are granted only to authenticated");
const generationRpc = migration.slice(migration.indexOf("CREATE FUNCTION public.generate_driver_monthly_salary("), migration.indexOf("CREATE FUNCTION public.update_driver_salary_payable_days("));
const allocationWriter = migration.slice(migration.indexOf("CREATE FUNCTION public.ut_write_driver_salary_allocations("), migration.indexOf("CREATE FUNCTION public.generate_driver_monthly_salary("));
assert.match(allocationWriter, /INSERT INTO public\.driver_earnings\([\s\S]*?vehicle_id[\s\S]*?salary_run_id,salary_allocation_weight/, "salary is recorded once as vehicle-linked Driver earnings");
assert.doesNotMatch(generationRpc, /INSERT INTO public\.(?:expenses|cashbook_entries)/, "salary generation does not create a duplicate Voucher expense or Cashbook event");
const legacyAccountingPath = fs.readFileSync(path.join(__dirname, "..", "supabase", "migrations", "202609250002_cashbook_driver_owner_tenant_hardening.sql"), "utf8");
const rebuildFunction = legacyAccountingPath.slice(legacyAccountingPath.indexOf("CREATE OR REPLACE FUNCTION public.rebuild_driver_accounting("), legacyAccountingPath.indexOf("CREATE OR REPLACE FUNCTION public.delete_driver_payment("));
assert.match(rebuildFunction, /INSERT INTO public\.driver_payment_allocations/);
assert.match(rebuildFunction, /IF coalesce\(payment_row\.payment_now,0\)>0/);
assert.match(rebuildFunction, /ON CONFLICT\(reference_type,reference_id\)/, "the existing payment rebuild retains FIFO allocation and one Cashbook Out per payment");
const voucherIntegration = fs.readFileSync(path.join(__dirname, "..", "supabase", "migrations", "202609010001_driver_salary_accounting_voucher.sql"), "utf8");
assert.match(voucherIntegration, /public\.sync_voucher_driver_earnings/);
assert.match(voucherIntegration, /Driver Salary Voucher item must exactly match selected persisted gross expense totals/);
assert.match(voucherIntegration, /vehicle_id uuid not null[\s\S]*?driver_earnings_vehicle_adda_fkey[\s\S]*?references public\.vehicles\(id,adda_id\)/i, "existing Driver Salary expense rows require an actual tenant Vehicle");
assert.match(voucherIntegration, /requested_total[\s\S]*?item_total[\s\S]*?item_count<>1[\s\S]*?item_total<>requested_total/i, "Voucher linkage requires one existing expense item equal to authoritative earning totals");
assert.match(voucherIntegration, /Reference-only Voucher linkage; never an independent Driver expense or payment/);
const voucherPageSource = fs.readFileSync(path.join(__dirname, "..", "src", "app", "(dashboard)", "expenses", "page.tsx"), "utf8");
assert.match(voucherPageSource, /p_voucher_id:\s*(?:editingId|expenseId)[\s\S]{0,120}p_driver_earning_ids:\s*selectedDriverEarningIds/, "the existing Voucher editor explicitly links salary earnings to a saved Voucher");
assert.doesNotMatch(salaryUiSource, /sync_voucher_driver_earnings|INSERT INTO public\.expenses|create.*voucher/i, "the Driver Salary screen does not auto-create a Voucher or duplicate expense");
const generateRpc = migration.slice(migration.indexOf("CREATE FUNCTION public.generate_driver_monthly_salary("), migration.indexOf("CREATE FUNCTION public.update_driver_salary_payable_days("));
assert.match(generateRpc, /p_adda_id IS DISTINCT FROM public\.current_user_adda_id\(\)/, "salary generation checks selected Adda before returning an existing run");
assert.ok(generateRpc.indexOf("DRIVER_MONTHLY_SALARY_ADDA_FORBIDDEN") < generateRpc.indexOf("SELECT r.id,r.request_hash"), "cross-tenant replay is rejected before idempotent lookup");
assert.match(migration, /CONSTRAINT driver_salary_runs_month_key UNIQUE\(driver_id,salary_month\)/, "a Driver can have only one monthly salary run per month");
assert.ok(generateRpc.indexOf("pg_advisory_xact_lock") < generateRpc.indexOf("SELECT r.id,r.request_hash"), "concurrent monthly generation retries serialize before checking the existing run");
assert.match(generateRpc, /IF existing_request_hash IS DISTINCT FROM request_hash THEN[\s\S]*?DRIVER_MONTHLY_SALARY_PERIOD_ALREADY_GENERATED_DIFFERENT_REQUEST[\s\S]*?RETURN run_id;/, "an identical retry reuses its run and a changed request cannot create a second run");
assert.match(generateRpc, /DRIVER_MONTHLY_SALARY_LEAVE_VEHICLE_UNRESOLVED/, "salary generation rejects any unmapped approved leave date");
assert.match(generateRpc, /IF pg_catalog\.jsonb_array_length\(allocation\)=0 THEN[\s\S]*?DRIVER_MONTHLY_SALARY_NO_VEHICLE_ALLOCATION/, "generation requires a real Vehicle allocation when no duty or mapped leave exists");
assert.doesNotMatch(generateRpc, /INSERT INTO public\.(?:vouchers|voucher_driver_earnings|expenses|cashbook_entries)/i, "salary generation does not invent a Voucher, duplicate expense, or Cashbook event");
assert.match(salaryUiSource, /salaryPreview\.duty_days === 0 && salaryPreview\.paid_leave_days > 0 && salaryPreview\.vehicle_allocations\.length > 0/, "leave-only preview identifies the Vehicle expense allocation");
assert.match(salaryUiSource, /salaryPreview\.unresolved_paid_leave_dates\.length > 0/, "UI blocks generation until approved leave Vehicle mappings are resolved");
assert.match(salaryUiSource, /assign_driver_salary_leave_vehicle/, "authorized UI can save a same-Adda Vehicle mapping for an approved leave record");
assert.match(salaryUiSource, /leaveVehicleSelections\[leave\.id\]/, "leave review and unresolved-mapping controls carry explicit selection");
assert.match(manualVoucherSalaryUiSource, /setPreviewState\(\{ scope: previewScope, data: \{ \.\.\.preview, existing_run_id: runId \} \}\)/, "successful monthly generation marks the preview as an existing run before allocation lookup or Voucher attachment");
assert.match(manualVoucherSalaryUiSource, /disabled=\{disabled \|\| busy \|\| !preview \|\| !!previewError \|\| !!preview\.existing_run_id/, "the Manual Voucher composer cannot generate again after receiving a run ID");
const manualSaveFlow = voucherPageSource.slice(voucherPageSource.indexOf('if (voucherMode === "manual")'), voucherPageSource.indexOf("let effectiveLoadings = selectedLoadings"));
assert.ok(manualSaveFlow.indexOf("setEditingId(savedId)") < manualSaveFlow.indexOf('"sync_voucher_driver_earnings"')
  && manualSaveFlow.indexOf('"sync_voucher_driver_earnings"') < manualSaveFlow.indexOf("resetForm()"), "a failed salary attachment keeps the saved draft Voucher ID and selection available for retry");
const sourceFiles = (directory) => fs.readdirSync(directory, { withFileTypes: true }).flatMap((entry) => {
  const resolved = path.join(directory, entry.name);
  return entry.isDirectory() ? sourceFiles(resolved) : /\.(?:ts|tsx|js|jsx)$/.test(entry.name) ? [resolved] : [];
});
const saveDriverEarningCallers = sourceFiles(path.join(__dirname, "..", "src"))
  .filter((file) => fs.readFileSync(file, "utf8").includes('.rpc("save_driver_earning"'))
  .map((file) => path.relative(path.join(__dirname, ".."), file).replaceAll(path.sep, "/"));
assert.deepEqual(saveDriverEarningCallers, [
  "src/components/drivers/DriverSalaryAccount.tsx",
  "src/components/expenses/ManualVoucherDriverSalaryComposer.tsx",
], "the existing Salary Account and Manual Voucher composer are the only generic earning RPC callers");
const monthlyGenerateAt = salaryUiSource.indexOf('.rpc("generate_driver_monthly_salary"');
const genericEarningAt = salaryUiSource.indexOf('.rpc("save_driver_earning"');
assert.ok(monthlyGenerateAt >= 0 && genericEarningAt > monthlyGenerateAt
  && salaryUiSource.slice(monthlyGenerateAt, genericEarningAt).includes("setBusy(false); return;"),
"monthly salary exits through its protected generator before the generic legacy earning RPC");

const split = allocateMoneyByWeight(100.01, report.allocations);
assert.equal(split.reduce((sum, row) => sum + row.amount, 0), 100.01, "vehicle allocation preserves cents");
assert.deepEqual(allocateMoneyByWeight(90, [{ vehicleId: "a", weight: 1 }, { vehicleId: "b", weight: 1 }]), [
  { vehicleId: "a", amount: 45 }, { vehicleId: "b", amount: 45 },
]);
assert.deepEqual(allocateMoneyByWeight(10, [{ vehicleId: "a", weight: 1 }, { vehicleId: "b", weight: 1 }, { vehicleId: "c", weight: 1 }]), [
  { vehicleId: "a", amount: 3.33 }, { vehicleId: "b", amount: 3.33 }, { vehicleId: "c", amount: 3.34 },
]);
const tinySplit = allocateMoneyByWeight(0.02, ["a", "b", "c", "d"].map((vehicleId) => ({ vehicleId, weight: 1 })));
assert.equal(tinySplit.reduce((sum, row) => sum + row.amount, 0), 0.02, "small totals retain exact cents across many vehicles");
assert.ok(tinySplit.every((row) => row.amount >= 0), "rounding cannot make a vehicle allocation negative");
const componentAllocations = allocateSalaryComponentsByDayType({
  basicSalary: 100.01, dutyDays: 2, paidLeaveDays: 2, tripPay: 40.01, bonusAllowance: 1, otherEarnings: 2,
  deductionFine: 0.02, advanceAdjusted: 3.33,
  vehicles: [
    { vehicleId: "duty-a", dutyDayWeight: 1, paidLeaveDayWeight: 0 },
    { vehicleId: "duty-b", dutyDayWeight: 1, paidLeaveDayWeight: 0 },
    { vehicleId: "leave-a", dutyDayWeight: 0, paidLeaveDayWeight: 1 },
    { vehicleId: "leave-b", dutyDayWeight: 0, paidLeaveDayWeight: 1 },
  ],
});
const sumComponent = (key) => Math.round(componentAllocations.reduce((sum, row) => sum + row[key], 0) * 100) / 100;
assert.equal(sumComponent("basicSalary"), 100.01, "duty and paid-leave basic shares preserve the run total");
assert.equal(sumComponent("tripPay"), 40.01);
assert.equal(sumComponent("bonusAllowance"), 1);
assert.equal(sumComponent("otherEarnings"), 2);
assert.equal(sumComponent("deductionFine"), 0.02);
assert.equal(sumComponent("advanceAdjusted"), 3.33);
assert.deepEqual(componentAllocations.filter((row) => row.vehicleId.startsWith("leave")).map((row) => [row.tripPay, row.bonusAllowance, row.otherEarnings]), [[0, 0, 0], [0, 0, 0]], "duty-based components never flow onto leave-only Vehicles");
assert.ok(componentAllocations.find((row) => row.vehicleId === "leave-a").basicSalary > 0, "approved paid leave receives its mapped Vehicle share of basic salary");
assert.equal(sumComponent("netPayable"), 100.01 + 40.01 + 1 + 2 - 0.02 - 3.33, "combined per-Vehicle amounts preserve net salary exactly");
assert.throws(() => allocateSalaryComponentsByDayType({
  basicSalary: 30, dutyDays: 0, paidLeaveDays: 1, tripPay: 5, bonusAllowance: 0, otherEarnings: 0,
  deductionFine: 0, advanceAdjusted: 0, vehicles: [{ vehicleId: "leave-only", dutyDayWeight: 0, paidLeaveDayWeight: 1 }],
}), /actual Vehicle duty/, "leave-only generation cannot allocate duty-based components to a leave Vehicle");
assert.throws(() => allocateSalaryComponentsByDayType({
  basicSalary: 30, dutyDays: 1, paidLeaveDays: 0, tripPay: 0, bonusAllowance: 0, otherEarnings: 0,
  deductionFine: 0, advanceAdjusted: 0, vehicles: [{ vehicleId: "wrong-weight", dutyDayWeight: 0, paidLeaveDayWeight: 1 }],
}), /weights do not match/, "inconsistent duty/leave allocation weights fail closed");
const payrollWriter = migration.slice(migration.indexOf("CREATE FUNCTION public.ut_write_driver_salary_allocations("), migration.indexOf("CREATE FUNCTION public.generate_driver_monthly_salary("));
assert.match(payrollWriter, /total_duty_weight/);
assert.match(payrollWriter, /total_paid_leave_weight/);
assert.match(payrollWriter, /duty_basic_total[\s\S]*?paid_leave_basic_total/);
assert.match(payrollWriter, /row_trip:=LEAST\(pg_catalog\.round\(run_row\.trip_pay\*vehicle_row\.duty_day_weight\/total_duty_weight,2\)/, "trip pay is allocated by actual duty weights only");
assert.match(payrollWriter, /row_paid_leave_basic:=LEAST\(pg_catalog\.round\(paid_leave_basic_total\*vehicle_row\.paid_leave_day_weight\/total_paid_leave_weight,2\)/, "paid-leave basic is allocated by approved leave weights only");
assert.match(payrollWriter, /DRIVER_SALARY_DUTY_COMPONENTS_REQUIRE_DUTY/);
assert.doesNotMatch(payrollWriter, /INSERT INTO public\.(?:adda_account|cashbook_entries|expenses)/i, "vehicle Driver earnings do not create Adda Account or duplicate Cashbook/expense postings");
assert.doesNotMatch(migration, /pg_catalog\.(?:least|greatest)\s*\(/i, "LEAST/GREATEST remain PostgreSQL special expressions, not schema-qualified functions");
const tinyEarnings = Array.from({ length: 100 }, (_, index) => ({ vehicleId: `vehicle-${String(index).padStart(3, "0")}`, earned: 0.01, dutyWeight: 1 }));
const tinyDeductions = allocateDeductionWithinEarnings(0.49, tinyEarnings);
assert.equal(tinyDeductions.reduce((sum, row) => sum + Math.round(row.amount * 100), 0), 49, "deduction allocation preserves the exact total in cents after penny residuals");
assert.ok(tinyDeductions.every((row) => Math.round(row.amount * 100) >= 0 && Math.round(row.amount * 100) <= Math.round(0.01 * 100)), "deduction never exceeds an allocated vehicle earning");
assert.match(migration, /row_fine:=CASE WHEN run_row\.earned_before_deductions<=0 THEN 0 ELSE[\s\S]*?remaining_fine,row_earned/, "deduction is capped by each vehicle's allocated earning");
assert.match(migration, /DRIVER_SALARY_DEDUCTION_ALLOCATION_FAILED/, "database posting fails closed if deduction cannot be allocated without negative expense");
assert.match(migration, /COALESCE\(leave\.saved_vehicle_id,\s*CASE WHEN assignment\.vehicle_count=1 THEN assignment\.vehicle_id ELSE NULL END\)/, "an explicit saved same-Adda leave Vehicle takes precedence over assignment history");
assert.match(migration, /IF p_vehicle_id IS NOT NULL AND NOT EXISTS\(SELECT 1 FROM public\.vehicles v WHERE v\.id=p_vehicle_id AND v\.adda_id=p_adda_id\)/, "leave creation rejects a Vehicle from another Adda");
assert.match(migration, /selected_vehicle_id IS NOT NULL AND NOT EXISTS\([\s\S]*?v\.id=selected_vehicle_id AND v\.adda_id=p_adda_id/, "leave approval validates the explicitly selected Vehicle tenant");
assert.match(migration, /v\.id=p_vehicle_id AND v\.adda_id=p_adda_id/, "leave mapping RPC validates exact Vehicle/Adda ownership");
assert.match(migration, /REVOKE ALL ON FUNCTION public\.generate_driver_monthly_salary\([\s\S]*?FROM PUBLIC,anon,service_role/);
assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.get_driver_monthly_salary_preview\([\s\S]*?TO authenticated;/, "user-facing RPCs are explicitly authenticated-only");
assert.match(migration, /service_role has no direct invocation contract/);
assert.match(migration, /DRIVER_MONTHLY_SALARY_CONFLICTING_PARTIAL_DEPLOYMENT/);
const earningGuard = migration.slice(migration.indexOf("CREATE FUNCTION public.ut_protect_driver_salary_earning_rows()"), migration.indexOf("CREATE TRIGGER driver_earnings_monthly_salary_guard"));
assert.match(earningGuard, /ut\.driver_accounting_sync/);
assert.match(earningGuard, /NEW\.salary_allocation_weight IS NOT DISTINCT FROM OLD\.salary_allocation_weight/);
assert.match(earningGuard, /MONTHLY_DRIVER_SALARY_REQUIRES_PROTECTED_RUN/, "existing protected payment rebuild may update settlement state without changing salary source fields");
assert.deepEqual(calculateNetSalary({ proratedBasic: 3000, tripPay: 500, bonusAllowance: 100, otherEarnings: 200, deductionFine: 300, advanceAdjusted: 400 }), {
  earnedBeforeDeductions: 3800, grossExpense: 3500, netPayable: 3100,
});
assert.throws(() => calculateNetSalary({ proratedBasic: 100, tripPay: 0, bonusAllowance: 0, otherEarnings: 0, deductionFine: 0, advanceAdjusted: -1 }), /non-negative/);
assert.throws(() => calculateNetSalary({ proratedBasic: 100, tripPay: 0, bonusAllowance: 0, otherEarnings: 0, deductionFine: 101, advanceAdjusted: 0 }), /Deduction cannot exceed/);

const preflight = fs.readFileSync(path.join(__dirname, "..", "supabase", "preflight", "20261208_driver_monthly_salary_preflight.sql"), "utf8");
for (const sourceColumn of ["paid_amount", "payment_status", "updated_at"]) {
  assert.match(preflight, new RegExp(`'driver_earnings','${sourceColumn}'`), `preflight checks ${sourceColumn}`);
}
assert.match(preflight, /attname IN \('salary_run_id','salary_allocation_weight'\)/, "preflight detects partially present payroll columns");
for (const conflictKind of ["NO_TARGET_FUNCTION_NAME_CONFLICTS", "NO_TARGET_TRIGGER_NAME_CONFLICTS", "NO_TARGET_CONSTRAINT_NAME_CONFLICTS", "NO_TARGET_INDEX_NAME_CONFLICTS"]) {
  assert.match(preflight, new RegExp(conflictKind), `preflight detects ${conflictKind.toLowerCase()}`);
}
assert.match(preflight, /NO_PARTIAL_COLUMNS_OR_TARGET_RELATIONS/);
assert.match(preflight, /service_role call contract/);
const postVerify = fs.readFileSync(path.join(__dirname, "..", "supabase", "preflight", "20261208_driver_monthly_salary_post_verify.sql"), "utf8");
const summaryVerify = fs.readFileSync(path.join(__dirname, "..", "supabase", "preflight", "20261208_driver_monthly_salary_summary_verify.sql"), "utf8");
assert.match(postVerify, /driver_salary_runs','driver_salary_runs_leave_days_check/);
assert.match(postVerify, /pg_catalog\.count\(\*\)=6 FROM pg_catalog\.pg_trigger/);
assert.match(postVerify, /i\.indrelid=pg_catalog\.to_regclass\('public\.driver_earnings'\)/);
assert.match(postVerify, /ARRAY\['salary_run_id','vehicle_id'\]::name\[\]/);
assert.match(postVerify, /salary_run_idisnotnull/);
assert.match(postVerify, /service_role_execute/);
assert.match(summaryVerify, /SALARY_TRIGGER_CONTRACT/);
assert.match(summaryVerify, /driver_salary_runs_leave_days_check/);
assert.match(summaryVerify, /service_role_execute/);

const activityDateMigration = fs.readFileSync(path.join(__dirname, "..", "supabase", "migrations", "202612120002_driver_monthly_salary_activity_dates.sql"), "utf8");
const activitySnapshotStart = activityDateMigration.indexOf("CREATE OR REPLACE FUNCTION public.ut_driver_monthly_salary_snapshot(");
const activitySnapshotEnd = activityDateMigration.indexOf("$function$;", activitySnapshotStart);
assert.ok(activitySnapshotStart >= 0 && activitySnapshotEnd > activitySnapshotStart, "activity-date migration defines a complete snapshot function");
const activitySnapshotFunction = activityDateMigration.slice(activitySnapshotStart, activitySnapshotEnd + "$function$;".length);
const activityPreflight = activityDateMigration.slice(0, activityDateMigration.indexOf('CREATE TEMP TABLE pg_temp.driver_monthly_activity_snapshot'));
for (const relation of [
  'profiles', 'addas', 'drivers', 'loadings', 'vehicles', 'bookings', 'manual_voucher_details',
  'expenses', 'driver_salary_leave_periods', 'driver_vehicle_assignments', 'driver_salary_runs',
]) {
  assert.ok(activityPreflight.includes(`to_regclass('public.${relation}')`),
    `activity-date preflight checks relation public.${relation}`);
}
const activityDependencies = [
  "('profiles','id','uuid')", "('profiles','is_active','bool')", "('addas','id','uuid')",
  "('drivers','id','uuid')", "('drivers','adda_id','uuid')", "('drivers','monthly_salary','numeric')",
  "('loadings','driver_id','uuid')", "('loadings','loading_date','date')", "('loadings','vehicle_id','uuid')", "('loadings','booking_id','uuid')",
  "('vehicles','id','uuid')", "('vehicles','adda_id','uuid')", "('bookings','id','uuid')", "('bookings','adda_id','uuid')",
  "('manual_voucher_details','voucher_id','int8')", "('manual_voucher_details','adda_id','uuid')",
  "('manual_voucher_details','driver_id','uuid')", "('manual_voucher_details','vehicle_id','uuid')",
  "('manual_voucher_details','voucher_date','date')", "('manual_voucher_details','departure_date','date')",
  "('manual_voucher_details','arrival_date','date')", "('manual_voucher_details','status','text')",
  "('expenses','id','int8')", "('expenses','voucher_source','text')", "('expenses','archived_at','timestamptz')",
  "('driver_salary_leave_periods','id','uuid')", "('driver_salary_leave_periods','leave_type','text')",
  "('driver_salary_leave_periods','approval_status','text')", "('driver_salary_leave_periods','vehicle_id','uuid')",
  "('driver_salary_leave_periods','reviewed_at','timestamptz')", "('driver_salary_leave_periods','created_at','timestamptz')",
  "('driver_salary_leave_periods','start_date','date')", "('driver_salary_leave_periods','end_date','date')",
  "('driver_salary_leave_periods','driver_id','uuid')", "('driver_salary_leave_periods','adda_id','uuid')",
  "('driver_vehicle_assignments','adda_id','uuid')", "('driver_vehicle_assignments','driver_id','uuid')",
  "('driver_vehicle_assignments','vehicle_id','uuid')", "('driver_vehicle_assignments','start_date','date')",
  "('driver_vehicle_assignments','end_date','date')", "('driver_salary_runs','id','uuid')",
  "('driver_salary_runs','driver_id','uuid')", "('driver_salary_runs','salary_month','date')",
  "('driver_salary_runs','payable_days','int4')", "('driver_salary_runs','basic_salary','numeric')",
  "('driver_salary_runs','net_payable','numeric')",
];
for (const dependency of activityDependencies) {
  assert.ok(activityPreflight.includes(dependency), `activity-date preflight checks ${dependency}`);
}
for (const helper of ['auth.uid()', 'public.current_user_role()', 'public.is_super_admin()', 'public.current_user_adda_id()']) {
  const qualifiedHelper = helper.replace('.', '\\.');
  assert.match(activityPreflight, new RegExp(`to_regprocedure\\('${qualifiedHelper.replace('()', '\\(\\)')}'\\)`),
    `activity-date preflight checks helper ${helper}`);
}
assert.match(activityDateMigration, /One-shot migration by design:[\s\S]*?apply exactly once through the Supabase migration/);
assert.match(activityPreflight, /DRIVER_MONTHLY_ACTIVITY_DUTY_DATES_ALREADY_APPLIED_USE_MIGRATION_LEDGER/,
  'direct replay after replacement fails closed and points to migration-ledger tracking');
assert.match(activityDateMigration, /loading_row\.loading_date BETWEEN month_start AND salary_window_end/, "Loading duty uses its saved date within the fixed 30-day window");
assert.match(activityDateMigration, /detail_row\.status='finalized'/, "only finalized Manual Vouchers supply duty dates");
assert.match(activityDateMigration, /pg_catalog\.generate_series\([\s\S]*?detail_row\.departure_date[\s\S]*?detail_row\.arrival_date[\s\S]*?INTERVAL '1 day'/, "Manual Voucher date ranges contribute inclusive calendar dates");
assert.match(activityDateMigration, /SELECT DISTINCT duty_date,vehicle_id FROM duty_source/, "duplicate Loading/Voucher rows on a vehicle-date do not duplicate its allocation weight");
assert.match(activityDateMigration, /SELECT DISTINCT duty_date FROM vehicle_days/, "one calendar date counts once even when multiple Vehicles were worked");
assert.match(activityDateMigration, /salary_window_end:=LEAST\(month_end,\(month_start\+29\)\)/, "the existing fixed-30-day payroll window remains bounded");
assert.match(activityDateMigration, /COALESCE\(leave_row\.saved_vehicle_id,[\s\S]*?assignment_row\.vehicle_count=1/, "saved approved-leave Vehicle mapping remains authoritative; assignment history is only an unambiguous fallback");
assert.match(activityDateMigration, /DRIVER_MONTHLY_SALARY_SOURCE_TENANT_INTEGRITY_FAILED/);
assert.match(activityDateMigration, /actor_id uuid:=auth\.uid\(\)/, "snapshot retains the authenticated actor check");
assert.match(activityDateMigration, /role_name text:=public\.current_user_role\(\)/, "snapshot retains the existing role helper");
assert.match(activityDateMigration, /profile_row\.id=actor_id AND profile_row\.is_active=true/, "snapshot retains active-profile validation");
assert.match(activityDateMigration, /p_adda_id IS DISTINCT FROM public\.current_user_adda_id\(\)/, "snapshot retains Adda tenant isolation");
assert.match(activityDateMigration, /CREATE OR REPLACE FUNCTION public\.ut_driver_monthly_salary_snapshot/);
assert.match(activityDateMigration, /preview_source_hash[\s\S]*?generate_source_hash/);
assert.match(activityDateMigration, /proowner,procedure_row\.proacl[\s\S]*?proconfig,procedure_row\.prosecdef/);
assert.match(activityDateMigration, /before_row\.proowner[\s\S]*?before_row\.proacl[\s\S]*?before_row\.proconfig[\s\S]*?before_row\.prosecdef/,
  "activity-date migration verifies owner, grants, search_path, and SECURITY DEFINER remain unchanged");
assert.match(activityDateMigration, /DRIVER_MONTHLY_ACTIVITY_DUTY_DATES_RPC_SECURITY_CONTRACT_MISMATCH/);
assert.match(activityDateMigration, /DRIVER_MONTHLY_ACTIVITY_DUTY_DATES_SNAPSHOT_CALL_CHAIN_MISMATCH/);
assert.match(activityDateMigration, /(^|\r?\n)BEGIN;[\s\S]*?COMMIT;\s*$/);
assert.doesNotMatch(activitySnapshotFunction, /assignment_vehicle_days/, "assignment intervals do not create salary duty dates");

const activityFixture = buildMonthlyDutySnapshot({
  periodStart: "2026-10-01",
  periodEnd: "2026-10-31",
  sources: [
    { date: "2026-10-04", vehicleId: "truck-a", source: "loading" },
    { date: "2026-10-04", vehicleId: "truck-a", source: "loading" },
    { date: "2026-10-04", vehicleId: "truck-b", source: "manual_voucher", finalized: true },
    { date: "2026-10-05", vehicleId: "truck-b", source: "manual_voucher", finalized: false },
    { date: "2026-10-06", vehicleId: "truck-b", source: "manual_voucher", finalized: true },
  ],
  leaves: [],
});
assert.equal(activityFixture.dutyDays, 2, "actual Loading/Manual Voucher source dates deduplicate across sources and Vehicles");
assert.deepEqual(activityFixture.dutyDates, ["2026-10-04", "2026-10-06"], "non-finalized Vouchers do not contribute duty dates");
assert.deepEqual(activityFixture.allocations, [
  { vehicleId: "truck-a", dutyDayWeight: 0.5, paidLeaveDayWeight: 0, weight: 0.5 },
  { vehicleId: "truck-b", dutyDayWeight: 1.5, paidLeaveDayWeight: 0, weight: 1.5 },
], "a date worked on two Vehicles splits its weight without creating a second payable date");

console.log("PASS: fixed-30 proration; date-only boundaries; source-date dedupe; explicit leave-Vehicle precedence and ambiguous fallback rejection; per-type salary allocation and exact-cent totals; activity-date migration contract; verifier/preflight/ACL contract markers; English/Urdu labels. Database authorization/accounting behavior remains untested.");
