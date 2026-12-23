"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import VoiceTypingField from "@/components/shared/VoiceTypingField";
import { useLanguage } from "@/contexts/LanguageContext";
import { supabase } from "@/lib/supabase/client";
import type { VoucherDriverEarningOption } from "@/components/expenses/VoucherDriverEarningSelector";

type DriverOption = { id: string; adda_id: string; name: string };
type MonthlyPreview = {
  adda_id: string;
  driver_id: string;
  salary_month: string;
  period_start: string;
  period_end: string;
  monthly_rate: number | null;
  duty_days: number;
  paid_leave_days: number;
  paid_personal_leave_days: number;
  paid_adda_leave_days: number;
  unpaid_leave_days: number;
  auto_payable_days: number;
  prorated_basic: number | null;
  vehicle_allocations: Array<{ vehicle_id: string; duty_day_weight: number; paid_leave_day_weight: number; weight: number }>;
  unresolved_paid_leave_dates: Array<{ leave_id: string; leave_date: string; leave_type: "personal" | "adda" }>;
  existing_run_id: string | null;
};

type Props = {
  addaId: string | null;
  vehicleId: string | null;
  vehicleNo: string;
  voucherDate: string;
  drivers: DriverOption[];
  defaultDriverId: string;
  eligibleEarnings: VoucherDriverEarningOption[];
  selectedIds: string[];
  onSelectIds: (ids: string[]) => void;
  onCreated: (ids: string[]) => Promise<void>;
  disabled?: boolean;
};

function karachiToday() {
  return new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Karachi" }).format(new Date());
}

function monthOf(value: string) {
  return /^\d{4}-\d{2}/.exec(value)?.[0] ?? new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Karachi", year: "numeric", month: "2-digit" }).format(new Date());
}

function amount(value: string) {
  if (!value.trim()) return 0;
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : Number.NaN;
}

function money(value: number) {
  return value.toLocaleString("en-PK", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
}

function salaryRpcError(error: { code?: string | null; message?: string | null }, monthly: boolean, t: (key: string) => string) {
  const message = (error.message ?? "").toLowerCase();
  if (message.includes("unauthorized") || message.includes("forbidden") || message.includes("another adda")) return t("drivers.account.errors.permission");
  if (message.includes("deduction") && message.includes("exceed")) return t("drivers.account.errors.deductionTooHigh");
  if (message.includes("already generated") || message.includes("period_already_generated")) return t("drivers.account.periodAlreadyGenerated");
  if (message.includes("rate_not_configured")) return t("drivers.account.errors.monthlyRateRequired");
  if (message.includes("leave_vehicle_unresolved") || message.includes("leave_vehicle_selection_required")) return t("drivers.account.errors.leaveVehicleSelectionRequired");
  if (message.includes("no_vehicle_allocation") || message.includes("no vehicle allocation")) return t("expenses.manual.driverSalary.vehicleAllocationMissing");
  if (message.includes("assignment") || error.code === "P0002") return t("drivers.account.errors.assignmentMissing");
  if (message.includes("invalid") || message.includes("finite") || message.includes("amount")) return t("drivers.account.errors.invalidAmounts");
  return monthly ? t("drivers.account.errors.monthlySalaryUnavailable") : t("drivers.account.errors.saveFailed");
}

export default function ManualVoucherDriverSalaryComposer({
  addaId, vehicleId, vehicleNo, voucherDate, drivers, defaultDriverId,
  eligibleEarnings, selectedIds, onSelectIds, onCreated, disabled = false,
}: Props) {
  const { t, dir } = useLanguage();
  const scopedDrivers = useMemo(() => drivers.filter((driver) => driver.adda_id === addaId), [addaId, drivers]);
  const [driverId, setDriverId] = useState("");
  const [mode, setMode] = useState<"earning" | "monthly">("earning");
  const [earningType, setEarningType] = useState<"trip_pay" | "bonus_allowance" | "other">("trip_pay");
  const [salaryDate, setSalaryDate] = useState("");
  const [salaryMonth, setSalaryMonth] = useState("");
  const [periodStart, setPeriodStart] = useState("");
  const [periodEnd, setPeriodEnd] = useState("");
  const [basicSalary, setBasicSalary] = useState("");
  const [tripPay, setTripPay] = useState("");
  const [bonus, setBonus] = useState("");
  const [otherEarnings, setOtherEarnings] = useState("");
  const [deduction, setDeduction] = useState("");
  const [advanceAdjusted, setAdvanceAdjusted] = useState("");
  const [remarks, setRemarks] = useState("");
  const [previewState, setPreviewState] = useState<{ scope: string; data?: MonthlyPreview; error?: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [pendingSavedEarning, setPendingSavedEarning] = useState<{ id: string; addaId: string; vehicleId: string } | null>(null);
  const previewSequence = useRef(0);
  const actionInFlight = useRef(false);

  const selectedDriverId = scopedDrivers.some((driver) => driver.id === driverId)
    ? driverId
    : scopedDrivers.some((driver) => driver.id === defaultDriverId) ? defaultDriverId : scopedDrivers[0]?.id ?? "";
  const salaryDateValue = salaryDate || voucherDate || karachiToday();
  const salaryMonthValue = salaryMonth || monthOf(voucherDate || salaryDateValue);
  const previewScope = `${addaId ?? ""}:${vehicleId ?? ""}:${selectedDriverId}:${salaryMonthValue}`;
  const preview = previewState?.scope === previewScope ? previewState.data ?? null : null;
  const previewError = previewState?.scope === previewScope ? previewState.error ?? "" : "";

  useEffect(() => {
    const request = ++previewSequence.current;
    if (!addaId || !vehicleId || !selectedDriverId || !/^\d{4}-\d{2}$/.test(salaryMonthValue)) return;
    const scope = `${addaId}:${vehicleId}:${selectedDriverId}:${salaryMonthValue}`;
    void supabase.rpc("get_driver_monthly_salary_preview", {
      p_adda_id: addaId,
      p_driver_id: selectedDriverId,
      p_salary_month: `${salaryMonthValue}-01`,
    }).then(({ data, error: queryError }) => {
      if (request !== previewSequence.current) return;
      if (queryError || !data) {
        console.error("Manual Voucher monthly salary preview failed", { code: queryError?.code, message: queryError?.message });
        setPreviewState({ scope, error: t("expenses.manual.driverSalary.monthlyPreviewFailed") });
        return;
      }
      setPreviewState({ scope, data: data as unknown as MonthlyPreview });
    });
    return () => {
      if (request === previewSequence.current) previewSequence.current += 1;
    };
  }, [addaId, selectedDriverId, salaryMonthValue, t, vehicleId]);

  const matchingVehicleAllocation = preview?.vehicle_allocations.some((allocation) => allocation.vehicle_id === vehicleId) ?? false;
  const existingRunEarnings = preview?.existing_run_id
    ? eligibleEarnings.filter((entry) => entry.salaryRunId === preview.existing_run_id && entry.vehicleId === vehicleId)
    : [];
  const parsed = [amount(basicSalary), amount(tripPay), amount(bonus), amount(otherEarnings), amount(deduction), amount(advanceAdjusted)];
  const [basic, trip, bonusAmount, other, fine, advance] = parsed;
  const earnedBefore = basic + trip + bonusAmount + other;
  const gross = earnedBefore - fine;
  const hasInvalidAmounts = parsed.some((value) => !Number.isFinite(value) || value < 0)
    || fine > earnedBefore
    || parsed.some((value) => Number.isFinite(value) && Math.abs(value * 100 - Math.round(value * 100)) > 0.000001);

  function addEarningIds(ids: string[]) {
    onSelectIds(Array.from(new Set([...selectedIds, ...ids])));
  }

  async function generateMonthly() {
    if (actionInFlight.current) return;
    setError("");
    setNotice("");
    if (!addaId || !vehicleId || !scopedDrivers.some((driver) => driver.id === selectedDriverId)) {
      setError(t("expenses.manual.driverSalary.contextRequired"));
      return;
    }
    if (!preview || previewError || preview.monthly_rate === null || preview.existing_run_id
      || preview.unresolved_paid_leave_dates.length > 0 || preview.vehicle_allocations.length === 0 || !matchingVehicleAllocation) {
      setError(preview?.existing_run_id ? t("drivers.account.periodAlreadyGenerated")
        : preview?.monthly_rate === null ? t("drivers.account.errors.monthlyRateRequired")
          : preview?.unresolved_paid_leave_dates.length ? t("drivers.account.errors.leaveVehicleSelectionRequired")
            : preview && !matchingVehicleAllocation ? t("expenses.manual.driverSalary.vehicleAllocationMissing")
              : t("expenses.manual.driverSalary.monthlyPreviewFailed"));
      return;
    }
    if (hasInvalidAmounts) {
      setError(t("drivers.account.errors.invalidAmounts"));
      return;
    }
    actionInFlight.current = true;
    setBusy(true);
    try {
      const { data: runId, error: rpcError } = await supabase.rpc("generate_driver_monthly_salary", {
        p_adda_id: addaId,
        p_driver_id: selectedDriverId,
        p_salary_month: `${salaryMonthValue}-01`,
        p_trip_pay: trip,
        p_bonus_allowance: bonusAmount,
        p_other_earnings: other,
        p_deduction_fine: fine,
        p_advance_adjusted: advance,
        p_remarks: remarks.trim() || null,
      });
      if (rpcError) {
        console.error("Manual Voucher monthly salary generation failed", { code: rpcError.code, message: rpcError.message });
        setError(salaryRpcError(rpcError, true, t));
        return;
      }
      if (typeof runId !== "string" || !runId) {
        setError(t("expenses.manual.driverSalary.generatedAllocationUnavailable"));
        return;
      }
      setPreviewState({ scope: previewScope, data: { ...preview, existing_run_id: runId } });
      const { data: allocations, error: allocationError } = await supabase
        .from("driver_earnings")
        .select("id, adda_id, driver_id, vehicle_id, salary_run_id")
        .eq("adda_id", addaId)
        .eq("driver_id", selectedDriverId)
        .eq("salary_run_id", runId)
        .eq("vehicle_id", vehicleId);
      if (allocationError || !allocations || allocations.length !== 1) {
        if (allocationError) console.error("Generated Manual Voucher salary allocation lookup failed", { code: allocationError.code, message: allocationError.message });
        await onCreated([]);
        setNotice(t("expenses.manual.driverSalary.generatedAllocationUnavailable"));
        return;
      }
      await onCreated([allocations[0].id]);
      setNotice(t("expenses.manual.driverSalary.generatedSelected"));
      setTripPay(""); setBonus(""); setOtherEarnings(""); setDeduction(""); setAdvanceAdjusted(""); setRemarks("");
    } catch (caught) {
      console.error("Generated monthly salary could not be selected for the Manual Voucher", caught);
      setNotice(t("expenses.manual.driverSalary.generatedAllocationUnavailable"));
    } finally {
      actionInFlight.current = false;
      setBusy(false);
    }
  }

  async function saveNonMonthly() {
    if (actionInFlight.current) return;
    setError("");
    setNotice("");
    if (pendingSavedEarning) {
      if (pendingSavedEarning.addaId !== addaId || pendingSavedEarning.vehicleId !== vehicleId) {
        setError(t("expenses.manual.driverSalary.selectionUnavailable"));
        return;
      }
      actionInFlight.current = true;
      setBusy(true);
      try {
        await onCreated([pendingSavedEarning.id]);
        setPendingSavedEarning(null);
        setNotice(t("expenses.manual.driverSalary.createdSelected"));
      } catch {
        setNotice(t("expenses.manual.driverSalary.createdSelectFailed"));
      } finally {
        actionInFlight.current = false;
        setBusy(false);
      }
      return;
    }
    if (!addaId || !vehicleId || !selectedDriverId || !salaryDateValue || !/^\d{4}-\d{2}$/.test(salaryMonthValue)
      || !scopedDrivers.some((driver) => driver.id === selectedDriverId)) {
      setError(t("expenses.manual.driverSalary.contextRequired"));
      return;
    }
    if (hasInvalidAmounts || gross <= 0) {
      setError(t("drivers.account.errors.invalidAmounts"));
      return;
    }
    if (periodStart && periodEnd && periodStart > periodEnd) {
      setError(t("expenses.manual.driverSalary.periodInvalid"));
      return;
    }
    actionInFlight.current = true;
    setBusy(true);
    try {
      const { data: assignmentRows, error: assignmentError } = await supabase
        .from("driver_vehicle_assignments")
        .select("vehicle_id, adda_id, start_date, end_date")
        .eq("adda_id", addaId)
        .eq("driver_id", selectedDriverId)
        .lte("start_date", salaryDateValue);
      if (assignmentError) {
        console.error("Manual Voucher driver assignment check failed", { code: assignmentError.code, message: assignmentError.message });
        setError(t("drivers.account.errors.assignmentMissing"));
        return;
      }
      const covering = (assignmentRows ?? []).filter((assignment) => !assignment.end_date || assignment.end_date >= salaryDateValue);
      if (covering.length !== 1 || covering[0].vehicle_id !== vehicleId || covering[0].adda_id !== addaId) {
        setError(t("expenses.manual.driverSalary.assignmentVehicleMismatch"));
        return;
      }
      const { data: earningId, error: rpcError } = await supabase.rpc("save_driver_earning", {
        p_earning_id: null,
        p_driver_id: selectedDriverId,
        p_salary_date: salaryDateValue,
        p_salary_month: `${salaryMonthValue}-01`,
        p_period_start: periodStart || null,
        p_period_end: periodEnd || null,
        p_earning_type: earningType,
        p_basic_salary: basic,
        p_trip_pay: trip,
        p_bonus_allowance: bonusAmount,
        p_other_earnings: other,
        p_deduction_fine: fine,
        p_advance_adjusted: advance,
        p_remarks: remarks.trim() || null,
      });
      if (rpcError) {
        console.error("Manual Voucher save_driver_earning failed", { code: rpcError.code, message: rpcError.message });
        setError(salaryRpcError(rpcError, false, t));
        return;
      }
      if (typeof earningId !== "string" || !earningId) {
        setError(t("expenses.manual.driverSalary.createFailed"));
        return;
      }
      setPendingSavedEarning({ id: earningId, addaId, vehicleId });
      try {
        await onCreated([earningId]);
      } catch {
        setNotice(t("expenses.manual.driverSalary.createdSelectFailed"));
        return;
      }
      setPendingSavedEarning(null);
      setNotice(t("expenses.manual.driverSalary.createdSelected"));
      setBasicSalary(""); setTripPay(""); setBonus(""); setOtherEarnings(""); setDeduction(""); setAdvanceAdjusted(""); setRemarks("");
    } catch (caught) {
      console.error("Manual Voucher save_driver_earning request failed", caught);
      setError(t("expenses.manual.driverSalary.createFailed"));
    } finally {
      actionInFlight.current = false;
      setBusy(false);
    }
  }

  return (
    <section dir={dir} className="rounded-xl border border-indigo-200 bg-indigo-50 p-4">
      <header>
        <h3 className="text-xl font-black text-indigo-950">{t("expenses.manual.driverSalary.title")}</h3>
        <p className="mt-1 text-sm font-semibold text-indigo-900">{t("expenses.manual.driverSalary.description")}</p>
        <p className="mt-1 text-sm font-bold text-indigo-900">{vehicleNo || t("common.vehicle")}: {t("expenses.manual.driverSalary.vehicleScope")}</p>
      </header>
      <div className="mt-4 grid gap-3 sm:grid-cols-2">
        <label className="font-bold text-slate-900">{t("expenses.manual.driverSalary.driver")}
          <select value={selectedDriverId} onChange={(event) => { setDriverId(event.target.value); setError(""); setNotice(""); }} disabled={disabled || busy || !addaId || !vehicleId} className="mt-1 w-full rounded-lg border border-slate-300 bg-white p-3">
            <option value="">{t("expenses.manual.driverSalary.selectDriver")}</option>
            {scopedDrivers.map((driver) => <option key={driver.id} value={driver.id}>{driver.name}</option>)}
          </select>
        </label>
        <label className="font-bold text-slate-900">{t("expenses.manual.driverSalary.creationMode")}
          <select value={mode} onChange={(event) => { setMode(event.target.value as "earning" | "monthly"); setError(""); setNotice(""); }} disabled={disabled || busy} className="mt-1 w-full rounded-lg border border-slate-300 bg-white p-3">
            <option value="earning">{t("expenses.manual.driverSalary.nonMonthly")}</option>
            <option value="monthly">{t("drivers.account.generateMonthlySalary")}</option>
          </select>
        </label>
      </div>

      {mode === "earning" ? (
        <div className="mt-4 space-y-3 rounded-lg border border-indigo-200 bg-white p-4">
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
            <label className="font-bold">{t("drivers.account.earningType")}
              <select value={earningType} onChange={(event) => setEarningType(event.target.value as typeof earningType)} disabled={disabled || busy} className="mt-1 w-full rounded-lg border border-slate-300 bg-white p-3">
                <option value="trip_pay">{t("drivers.account.earningTypes.trip_pay")}</option>
                <option value="bonus_allowance">{t("drivers.account.earningTypes.bonus_allowance")}</option>
                <option value="other">{t("drivers.account.earningTypes.other")}</option>
              </select>
            </label>
            <VoiceTypingField fieldLabel={t("drivers.account.salaryDate")} mode="date"><label className="font-bold">{t("drivers.account.salaryDate")}<input type="date" value={salaryDateValue} onChange={(event) => setSalaryDate(event.target.value)} disabled={disabled || busy} className="mt-1 w-full rounded-lg border border-slate-300 p-3" /></label></VoiceTypingField>
            <label className="font-bold">{t("drivers.account.salaryMonth")}<input type="month" value={salaryMonthValue} onChange={(event) => setSalaryMonth(event.target.value)} disabled={disabled || busy} className="mt-1 w-full rounded-lg border border-slate-300 p-3" /></label>
            <VoiceTypingField fieldLabel={t("drivers.account.periodStart")} mode="date"><label className="font-bold">{t("drivers.account.periodStart")}<input type="date" value={periodStart} onChange={(event) => setPeriodStart(event.target.value)} disabled={disabled || busy} className="mt-1 w-full rounded-lg border border-slate-300 p-3" /></label></VoiceTypingField>
            <VoiceTypingField fieldLabel={t("drivers.account.periodEnd")} mode="date"><label className="font-bold">{t("drivers.account.periodEnd")}<input type="date" value={periodEnd} onChange={(event) => setPeriodEnd(event.target.value)} disabled={disabled || busy} className="mt-1 w-full rounded-lg border border-slate-300 p-3" /></label></VoiceTypingField>
          </div>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
            {[["basic", t("drivers.account.basicSalary"), basicSalary, setBasicSalary], ["trip", t("drivers.account.tripPay"), tripPay, setTripPay], ["bonus", t("drivers.account.bonusAllowance"), bonus, setBonus], ["other", t("drivers.account.otherEarnings"), otherEarnings, setOtherEarnings], ["deduction", t("drivers.account.deductionFine"), deduction, setDeduction], ["advance", t("drivers.account.advanceAdjusted"), advanceAdjusted, setAdvanceAdjusted]].map(([key, label, value, setter]) => (
              <VoiceTypingField key={String(key)} fieldLabel={String(label)} mode="amount"><label className="font-bold">{String(label)}<input type="number" min="0" step="0.01" value={String(value)} onChange={(event) => (setter as (next: string) => void)(event.target.value)} disabled={disabled || busy} className="mt-1 w-full rounded-lg border border-slate-300 p-3" /></label></VoiceTypingField>
            ))}
          </div>
          <VoiceTypingField fieldLabel={t("drivers.account.remarks")} value={remarks} onValueChange={setRemarks} contextKey={`${selectedDriverId}:manual-voucher-salary`}><label className="block font-bold">{t("drivers.account.remarks")}<textarea value={remarks} onChange={(event) => setRemarks(event.target.value)} disabled={disabled || busy} rows={2} className="mt-1 w-full rounded-lg border border-slate-300 p-3" /></label></VoiceTypingField>
          <p className="rounded-lg bg-indigo-50 p-3 text-sm font-bold">{t("drivers.account.grossExpense")}: Rs. {Number.isFinite(gross) ? money(gross) : "—"}</p>
          <button type="button" onClick={() => void saveNonMonthly()} disabled={disabled || busy || !addaId || !vehicleId || !selectedDriverId} className="rounded-lg bg-indigo-700 px-4 py-2.5 font-black text-white disabled:opacity-50">{busy ? t("common.loading") : pendingSavedEarning ? t("expenses.manual.driverSalary.retrySelectSaved") : t("expenses.manual.driverSalary.createAndSelect")}</button>
        </div>
      ) : (
        <div className="mt-4 space-y-3 rounded-lg border border-indigo-200 bg-white p-4">
          <label className="block max-w-sm font-bold">{t("drivers.account.salaryMonth")}<input type="month" value={salaryMonthValue} onChange={(event) => setSalaryMonth(event.target.value)} disabled={disabled || busy} className="mt-1 w-full rounded-lg border border-slate-300 p-3" /></label>
          {previewError ? <p role="alert" className="font-bold text-red-700">{previewError}</p> : preview ? <>
            <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-4">
              <Info label={t("drivers.account.monthlySalaryRate")} value={preview.monthly_rate === null ? "—" : money(preview.monthly_rate)} />
              <Info label={t("drivers.account.dutyDays")} value={String(preview.duty_days)} />
              <Info label={t("drivers.account.paidLeaveDays")} value={String(preview.paid_leave_days)} />
              <Info label={t("drivers.account.payableDays")} value={String(preview.auto_payable_days)} />
              <Info label={t("drivers.account.basicSalary")} value={preview.prorated_basic === null ? "—" : money(preview.prorated_basic)} />
            </div>
            <p className="text-sm font-semibold">{t("drivers.account.period")}: {preview.period_start} — {preview.period_end}</p>
            {preview.existing_run_id ? <div className="space-y-2 rounded-lg bg-amber-50 p-3">
              <p className="font-bold text-amber-900">{t("drivers.account.periodAlreadyGenerated")}</p>
              {existingRunEarnings.length > 0 ? <button type="button" onClick={() => addEarningIds(existingRunEarnings.map((entry) => entry.id))} disabled={disabled || busy} className="rounded-lg bg-amber-700 px-4 py-2 font-bold text-white">{t("expenses.manual.driverSalary.selectExistingRun")}</button>
                : <p className="text-sm font-semibold text-amber-900">{t("expenses.manual.driverSalary.noEligibleRunEarning")}</p>}
            </div> : null}
            {preview.unresolved_paid_leave_dates.length > 0 ? <p role="alert" className="font-bold text-red-700">{t("drivers.account.errors.leaveVehicleSelectionRequired")}</p> : null}
            {!matchingVehicleAllocation && !preview.existing_run_id ? <p role="alert" className="font-bold text-amber-800">{t("expenses.manual.driverSalary.vehicleAllocationMissing")}</p> : null}
          </> : <p role="status" className="font-semibold">{t("common.loading")}</p>}
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
            {[["trip", t("drivers.account.tripPay"), tripPay, setTripPay], ["bonus", t("drivers.account.bonusAllowance"), bonus, setBonus], ["other", t("drivers.account.otherEarnings"), otherEarnings, setOtherEarnings], ["deduction", t("drivers.account.deductionFine"), deduction, setDeduction], ["advance", t("drivers.account.advanceAdjusted"), advanceAdjusted, setAdvanceAdjusted]].map(([key, label, value, setter]) => (
              <VoiceTypingField key={String(key)} fieldLabel={String(label)} mode="amount"><label className="font-bold">{String(label)}<input type="number" min="0" step="0.01" value={String(value)} onChange={(event) => (setter as (next: string) => void)(event.target.value)} disabled={disabled || busy} className="mt-1 w-full rounded-lg border border-slate-300 p-3" /></label></VoiceTypingField>
            ))}
          </div>
          <VoiceTypingField fieldLabel={t("drivers.account.remarks")} value={remarks} onValueChange={setRemarks} contextKey={`${selectedDriverId}:manual-voucher-monthly-salary`}><label className="block font-bold">{t("drivers.account.remarks")}<textarea value={remarks} onChange={(event) => setRemarks(event.target.value)} disabled={disabled || busy} rows={2} className="mt-1 w-full rounded-lg border border-slate-300 p-3" /></label></VoiceTypingField>
          <button type="button" onClick={() => void generateMonthly()} disabled={disabled || busy || !preview || !!previewError || !!preview.existing_run_id || preview.monthly_rate === null || preview.unresolved_paid_leave_dates.length > 0 || !matchingVehicleAllocation} className="rounded-lg bg-indigo-700 px-4 py-2.5 font-black text-white disabled:opacity-50">{busy ? t("common.loading") : t("drivers.account.generateMonthlySalary")}</button>
        </div>
      )}
      {error ? <p role="alert" className="mt-3 rounded-lg bg-red-50 p-3 font-bold text-red-800">{error}</p> : null}
      {notice ? <p role="status" className="mt-3 rounded-lg bg-green-50 p-3 font-bold text-green-800">{notice}</p> : null}
      {!addaId || !vehicleId ? <p role="status" className="mt-3 font-semibold text-amber-800">{t("expenses.manual.driverSalary.contextRequired")}</p> : null}
    </section>
  );
}

function Info({ label, value }: { label: string; value: string }) {
  return <div className="rounded-lg bg-slate-50 p-3"><span className="block text-xs font-bold text-slate-600">{label}</span><strong className="mt-1 block">{value}</strong></div>;
}
