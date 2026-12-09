"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { escapeHtml } from "@/lib/print/escapeHtml";
import { PRINT_ADDA_NAME_TOKEN, writeAddaBrandedPrintDocument } from "@/lib/print/legacyPrintBranding";
import { supabase } from "@/lib/supabase/client";
import { useModuleTransportPrint } from "@/components/print/ModuleTransportPrintButton";
import { printLabel, printValue, type ModulePrintPresentation } from "@/lib/print/modulePresentation";
import VoiceTypingField from "@/components/shared/VoiceTypingField";

type Translate = (key: string) => string;
type Driver = { id: string; adda_id: string; name: string; opening_balance?: number | string | null; monthly_salary?: number | string | null };
type Adda = { id: string; name: string };
type Profile = { adda_id: string | null; role: string };
type Vehicle = { id: string; adda_id: string; vehicle_no: string };
type Assignment = { id: string; driver_id: string; vehicle_id: string; start_date: string; end_date: string | null };

type Earning = {
  id: string; driver_id: string; vehicle_id: string; driver_vehicle_assignment_id: string;
  salary_date: string; salary_month: string; period_start: string | null; period_end: string | null; earning_type: string;
  basic_salary: number | string; trip_pay: number | string; bonus_allowance: number | string;
  other_earnings: number | string; deduction_fine: number | string; gross_expense: number | string;
  advance_adjusted: number | string; net_payable: number | string; paid_amount: number | string;
  remaining_amount: number | string; payment_status: string; remarks: string | null; created_at: string;
  salary_run_id: string | null; salary_allocation_weight: number | string | null;
};
type SalaryRun = { id: string; adda_id: string; driver_id: string; salary_month: string; period_start: string; period_end: string; monthly_salary_rate: number | string; duty_days: number; paid_leave_days: number; paid_personal_leave_days: number; paid_adda_leave_days: number; unpaid_leave_days: number; auto_payable_days: number; payable_days: number; basic_salary: number | string; trip_pay: number | string; bonus_allowance: number | string; other_earnings: number | string; deduction_fine: number | string; advance_adjusted: number | string; gross_expense: number | string; net_payable: number | string; created_at: string };
type RunVehicle = { salary_run_id: string; vehicle_id: string; duty_day_weight: number | string; paid_leave_day_weight: number | string };
type SalaryLeave = { id: string; driver_id: string; adda_id: string; vehicle_id: string | null; vehicle_assigned_by: string | null; vehicle_assigned_at: string | null; leave_type: "personal" | "adda"; start_date: string; end_date: string; approval_status: "pending" | "approved" | "rejected"; reason: string; remarks: string | null; created_by: string; reviewed_by: string | null; reviewed_at: string | null };
type SalaryDayAudit = { id: string; salary_run_id: string; previous_days: number; updated_days: number; reason: string; actor_id: string; created_at: string };
type SalaryPreview = { adda_id: string; driver_id: string; salary_month: string; period_start: string; period_end: string; monthly_rate: number | null; duty_days: number; paid_leave_days: number; paid_personal_leave_days: number; paid_adda_leave_days: number; unpaid_leave_days: number; auto_payable_days: number; prorated_basic: number | null; duty_dates: string[]; paid_leave_dates: string[]; vehicle_allocations: { vehicle_id: string; duty_day_weight: number; paid_leave_day_weight: number; weight: number }[]; unresolved_paid_leave_dates: { leave_id: string; leave_date: string; leave_type: "personal" | "adda" }[]; existing_run_id: string | null; existing_payable_days: number | null; existing_basic_salary: number | null; existing_net_payable: number | null };
type SalaryPreviewState = { scope: string; data?: SalaryPreview; error?: string };
type Payment = {
  id: number; driver_id: string; payment_date: string; amount: number | string; advance_used: number | string;
  payment_now: number | string; remaining_payable: number | string; remaining_advance: number | string;
  available_advance_before: number | string; current_payable_before: number | string; settlement_status: string;
  payment_method: string | null; reference_no: string | null; remarks: string | null; created_at: string;
};
type Allocation = { id: string; payment_id: number; driver_earning_id: string; amount: number | string };
type VoucherLink = { driver_earning_id: string; voucher_id: number };
type Voucher = { id: number; expense_no: string | null; expense_date: string | null };
type LedgerRow = { key: string; date: string; type: "earning" | "payment"; earning: number; payment: number; adjustment: number; vehicle: string; description: string; effect: number; status: string; running: number };

const fieldClass = "w-full rounded-lg border border-slate-300 bg-white px-3 py-2.5 font-semibold text-slate-900 outline-none focus:border-blue-500 focus:ring-2 focus:ring-blue-100 disabled:bg-slate-100";
const Card = ({ children }: { children: React.ReactNode }) => <section className="rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">{children}</section>;
const today = () => {
  const parts = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Karachi", year: "numeric", month: "2-digit", day: "2-digit" }).formatToParts(new Date());
  const value = (type: string) => parts.find((part) => part.type === type)?.value ?? "";
  return `${value("year")}-${value("month")}-${value("day")}`;
};
const monthNow = () => today().slice(0, 7);
const numberValue = (value: number | string | null | undefined) => { const parsed = Number(value ?? 0); return Number.isFinite(parsed) ? parsed : 0; };
const money = (value: number) => `Rs. ${value.toLocaleString("en-PK", { maximumFractionDigits: 2 })}`;
const statusLabel = (status: string, t: Translate) => t(`drivers.account.statuses.${status}`);

function rpcMessage(error: { code?: string | null; message?: string | null }, t: Translate) {
  const message = (error.message ?? "").toLowerCase();
  if (message.includes("exactly one driver assignment")) return t("drivers.account.errors.assignmentMissing");
  if (message.includes("deduction cannot exceed")) return t("drivers.account.errors.deductionTooHigh");
  if (message.includes("another adda") || message.includes("unauthorized")) return t("drivers.account.errors.permission");
  if (message.includes("not found") || error.code === "P0002") return t("drivers.account.errors.notFound");
  if (message.includes("settlement") || message.includes("finite positive")) return t("drivers.account.errors.invalidPayment");
  return t("drivers.account.errors.saveFailed");
}

function monthlySalaryError(error: { code?: string | null; message?: string | null }, t: Translate) {
  const message = (error.message ?? "").toLowerCase();
  if (message.includes("rate not configured")) return t("drivers.account.errors.monthlyRateRequired");
  if (message.includes("no_vehicle_allocation") || message.includes("no vehicle duty")) return t("drivers.account.noVehicleDuty");
  if (message.includes("already generated") || message.includes("period already generated")) return t("drivers.account.periodAlreadyGenerated");
  if (message.includes("unauthorized") || message.includes("forbidden")) return t("drivers.account.errors.permission");
  if (message.includes("deduction exceeds")) return t("drivers.account.errors.deductionTooHigh");
  return t("drivers.account.errors.monthlySalaryUnavailable");
}

function salaryLeaveError(error: { code?: string | null; message?: string | null }, t: Translate) {
  const message = (error.message ?? "").toLowerCase();
  if (message.includes("vehicle_selection_required")) return t("drivers.account.errors.leaveVehicleSelectionRequired");
  if (message.includes("vehicle_adda_forbidden")) return t("drivers.account.errors.permission");
  if (message.includes("vehicle_already_assigned")) return t("drivers.account.leaveVehicleAlreadyAssigned");
  if (message.includes("overlaps_generated_payroll")) return t("drivers.account.errors.leaveOverlapsGeneratedPayroll");
  return t("drivers.account.errors.leaveSaveFailed");
}

export default function DriverSalaryAccount({ drivers, vehicles, assignments, addas, profile, t, dir, language }: {
  drivers: Driver[]; vehicles: Vehicle[]; assignments: Assignment[]; addas: Adda[]; profile: Profile | null; t: Translate; dir: string; language: string;
}) {
  const [driverId, setDriverId] = useState("");
  const [selectedAddaId, setSelectedAddaId] = useState(profile?.role === "super_admin" ? "" : profile?.adda_id ?? "");
  const [earnings, setEarnings] = useState<Earning[]>([]);
  const [payments, setPayments] = useState<Payment[]>([]);
  const [allocations, setAllocations] = useState<Allocation[]>([]);
  const [links, setLinks] = useState<VoucherLink[]>([]);
  const [vouchers, setVouchers] = useState<Voucher[]>([]);
  const [salaryRuns, setSalaryRuns] = useState<SalaryRun[]>([]);
  const [runVehicles, setRunVehicles] = useState<RunVehicle[]>([]);
  const [salaryLeaves, setSalaryLeaves] = useState<SalaryLeave[]>([]);
  const [dayAudits, setDayAudits] = useState<SalaryDayAudit[]>([]);
  const [salaryPreviewState, setSalaryPreviewState] = useState<SalaryPreviewState | null>(null);
  const [salaryPreviewRefresh, setSalaryPreviewRefresh] = useState(0);
  const [salaryRunsAvailable, setSalaryRunsAvailable] = useState(false);
  const [salaryRegisterAvailable, setSalaryRegisterAvailable] = useState(false);
  const [salaryReadError, setSalaryReadError] = useState("");
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [fromDate, setFromDate] = useState("");
  const [toDate, setToDate] = useState("");
  const modulePrint = useModuleTransportPrint("driver_ledger", drivers.find((driver) => driver.id === driverId)?.adda_id ?? null, language === "ur" ? "ur" : "en");
  const [salaryDate, setSalaryDate] = useState(today());
  const [salaryMonth, setSalaryMonth] = useState(monthNow());
  const [periodStart, setPeriodStart] = useState("");
  const [periodEnd, setPeriodEnd] = useState("");
  const [earningType, setEarningType] = useState("monthly_salary");
  const [basicSalary, setBasicSalary] = useState("");
  const [tripPay, setTripPay] = useState("");
  const [bonus, setBonus] = useState("");
  const [otherEarnings, setOtherEarnings] = useState("");
  const [deduction, setDeduction] = useState("");
  const [earningAdvance, setEarningAdvance] = useState("");
  const [earningRemarks, setEarningRemarks] = useState("");
  const [paymentId, setPaymentId] = useState<number | null>(null);
  const [paymentDate, setPaymentDate] = useState(today());
  const [advanceUsed, setAdvanceUsed] = useState("");
  const [paymentNow, setPaymentNow] = useState("");
  const [paymentMethod, setPaymentMethod] = useState("Cash");
  const [referenceNo, setReferenceNo] = useState("");
  const [paymentRemarks, setPaymentRemarks] = useState("");
  const [editRunId, setEditRunId] = useState<string | null>(null);
  const [editRunDays, setEditRunDays] = useState("");
  const [editRunReason, setEditRunReason] = useState("");
  const [leaveType, setLeaveType] = useState<"personal" | "adda">("personal");
  const [leaveVehicleId, setLeaveVehicleId] = useState("");
  const [leaveVehicleSelections, setLeaveVehicleSelections] = useState<Record<string, string>>({});
  const [leaveStartDate, setLeaveStartDate] = useState(today());
  const [leaveEndDate, setLeaveEndDate] = useState(today());
  const [leaveApprovalStatus, setLeaveApprovalStatus] = useState<"pending" | "approved" | "rejected">("pending");
  const [leaveReason, setLeaveReason] = useState("");
  const [leaveRemarks, setLeaveRemarks] = useState("");
  const paymentRequestRef = useRef<{ payload: string; id: string } | null>(null);
  const loadSequence = useRef(0);

  const load = useCallback(async () => {
    const request = ++loadSequence.current;
    setLoading(true); setError("");
    if (!selectedAddaId) {
      setEarnings([]); setPayments([]); setAllocations([]); setLinks([]); setVouchers([]);
      setSalaryRuns([]); setRunVehicles([]); setSalaryLeaves([]); setDayAudits([]);
      setSalaryRunsAvailable(false); setSalaryRegisterAvailable(false); setSalaryReadError(""); setLoading(false); return;
    }
    const [earningResult, paymentResult, allocationResult, linkResult, runsResult, runVehiclesResult, leaveResult, auditResult] = await Promise.all([
      supabase.from("driver_earnings").select("id,driver_id,vehicle_id,driver_vehicle_assignment_id,salary_date,salary_month,period_start,period_end,earning_type,basic_salary,trip_pay,bonus_allowance,other_earnings,deduction_fine,gross_expense,advance_adjusted,net_payable,paid_amount,remaining_amount,payment_status,remarks,created_at,salary_run_id,salary_allocation_weight").eq("adda_id", selectedAddaId).order("salary_date", { ascending: false }),
      supabase.from("driver_payments").select("id,driver_id,payment_date,amount,advance_used,payment_now,available_advance_before,current_payable_before,remaining_payable,remaining_advance,settlement_status,payment_method,reference_no,remarks,created_at").eq("adda_id", selectedAddaId).order("payment_date", { ascending: false }).order("id", { ascending: false }),
      supabase.from("driver_payment_allocations").select("id,payment_id,driver_earning_id,amount").eq("adda_id", selectedAddaId),
      supabase.from("voucher_driver_earnings").select("driver_earning_id,voucher_id").eq("adda_id", selectedAddaId),
      supabase.from("driver_salary_runs").select("id,adda_id,driver_id,salary_month,period_start,period_end,monthly_salary_rate,duty_days,paid_leave_days,paid_personal_leave_days,paid_adda_leave_days,unpaid_leave_days,auto_payable_days,payable_days,basic_salary,trip_pay,bonus_allowance,other_earnings,deduction_fine,advance_adjusted,gross_expense,net_payable,created_at").eq("adda_id", selectedAddaId).order("salary_month", { ascending: false }),
      supabase.from("driver_salary_run_vehicles").select("salary_run_id,vehicle_id,duty_day_weight,paid_leave_day_weight").eq("adda_id", selectedAddaId),
      supabase.from("driver_salary_leave_periods").select("id,driver_id,adda_id,vehicle_id,vehicle_assigned_by,vehicle_assigned_at,leave_type,start_date,end_date,approval_status,reason,remarks,created_by,reviewed_by,reviewed_at").eq("adda_id", selectedAddaId).order("start_date", { ascending: false }),
      supabase.from("driver_salary_day_audits").select("id,salary_run_id,previous_days,updated_days,reason,actor_id,created_at").eq("adda_id", selectedAddaId).order("created_at", { ascending: false }),
    ]);
    if (request !== loadSequence.current) return;
    const queryError = earningResult.error ?? paymentResult.error ?? allocationResult.error ?? linkResult.error;
    if (queryError) {
      console.error("Driver account load failed", { code: queryError.code, message: queryError.message, details: queryError.details, hint: queryError.hint });
      setError(t("drivers.account.errors.loadFailed")); setLoading(false); return;
    }
    const runsAvailable = !runsResult.error && !runVehiclesResult.error && !auditResult.error;
    const registerAvailable = !leaveResult.error;
    setSalaryRunsAvailable(runsAvailable); setSalaryRegisterAvailable(registerAvailable);
    setSalaryReadError(runsAvailable && registerAvailable ? "" : [runsResult.error, runVehiclesResult.error, auditResult.error, leaveResult.error]
      .filter(Boolean).some((queryError) => ["PGRST205", "PGRST204", "42P01", "42703", "PGRST202"].includes(queryError?.code ?? ""))
      ? t("drivers.account.errors.monthlyPayrollUnavailable")
      : t("drivers.account.errors.monthlyPayrollReadFailed"));
    if (runsResult.error || runVehiclesResult.error || auditResult.error || leaveResult.error) {
      console.error("Driver monthly payroll records are unavailable", runsResult.error ?? runVehiclesResult.error ?? auditResult.error ?? leaveResult.error);
    }
    const linkRows = (linkResult.data ?? []) as VoucherLink[];
    const voucherIds = [...new Set(linkRows.map((row) => row.voucher_id))];
    const voucherResult = voucherIds.length
      ? await supabase.from("expenses").select("id,expense_no,expense_date").in("id", voucherIds)
      : { data: [] as Voucher[], error: null };
    if (request !== loadSequence.current) return;
    if (voucherResult.error) {
      console.error("Driver Voucher metadata load failed", voucherResult.error);
      setError(t("drivers.account.errors.loadFailed")); setLoading(false); return;
    }
    setEarnings((earningResult.data ?? []) as Earning[]);
    setPayments((paymentResult.data ?? []) as Payment[]);
    setAllocations((allocationResult.data ?? []) as Allocation[]);
    setLinks(linkRows); setVouchers((voucherResult.data ?? []) as Voucher[]);
    setSalaryRuns((runsResult.data ?? []) as SalaryRun[]); setRunVehicles((runVehiclesResult.data ?? []) as RunVehicle[]);
    setSalaryLeaves((leaveResult.data ?? []) as SalaryLeave[]); setDayAudits((auditResult.data ?? []) as SalaryDayAudit[]); setLoading(false);
  }, [selectedAddaId, t]);

  useEffect(() => { const timer = window.setTimeout(() => void load(), 0); return () => window.clearTimeout(timer); }, [load]);
  const scopedDrivers = useMemo(() => drivers.filter((driver) => driver.adda_id === selectedAddaId), [drivers, selectedAddaId]);
  useEffect(() => { const timer = window.setTimeout(() => { if (!scopedDrivers.some((driver) => driver.id === driverId)) setDriverId(scopedDrivers[0]?.id ?? ""); }, 0); return () => window.clearTimeout(timer); }, [driverId, scopedDrivers]);

  const selectedDriver = drivers.find((driver) => driver.id === driverId) ?? null;
  const canManagePayroll = profile?.role === "super_admin" || profile?.role === "adda_admin";
  const monthlyPayrollReady = salaryRunsAvailable && salaryRegisterAvailable;
  const salaryPreviewScope = `${selectedAddaId}:${driverId}:${salaryMonth}`;
  const salaryPreview = salaryPreviewState?.scope === salaryPreviewScope ? salaryPreviewState.data ?? null : null;
  const previewError = salaryPreviewState?.scope === salaryPreviewScope ? salaryPreviewState.error ?? "" : "";
  const previewSequence = useRef(0);
  useEffect(() => {
    const request = ++previewSequence.current;
    if (!salaryRunsAvailable || !salaryRegisterAvailable || !selectedAddaId || !driverId || !salaryMonth) return;
    const scope = `${selectedAddaId}:${driverId}:${salaryMonth}`;
    void supabase.rpc("get_driver_monthly_salary_preview", {
      p_adda_id: selectedAddaId, p_driver_id: driverId, p_salary_month: `${salaryMonth}-01`,
    }).then(({ data, error: previewQueryError }) => {
      if (request !== previewSequence.current) return;
      if (previewQueryError || !data) {
        console.error("Driver monthly salary preview failed", { code: previewQueryError?.code, message: previewQueryError?.message });
        setSalaryPreviewState({ scope, error: t("drivers.account.errors.monthlyPreviewFailed") }); return;
      }
      setSalaryPreviewState({ scope, data: data as SalaryPreview });
    });
    return () => { if (request === previewSequence.current) previewSequence.current += 1; };
  }, [driverId, salaryMonth, selectedAddaId, salaryRunsAvailable, salaryRegisterAvailable, salaryPreviewRefresh, t]);
  const scopedVehicles = useMemo(() => vehicles.filter((vehicle) => vehicle.adda_id === selectedAddaId), [vehicles, selectedAddaId]);
  const vehicleMap = useMemo(() => new Map(scopedVehicles.map((vehicle) => [vehicle.id, vehicle.vehicle_no])), [scopedVehicles]);
  const currentAssignment = assignments.find((assignment) => assignment.driver_id === driverId && assignment.end_date === null) ?? null;
  const datedAssignments = assignments.filter((assignment) => assignment.driver_id === driverId && assignment.start_date <= salaryDate && (!assignment.end_date || assignment.end_date >= salaryDate));
  const resolvedAssignment = datedAssignments.length === 1 ? datedAssignments[0] : null;
  const driverEarnings = earnings.filter((earning) => earning.driver_id === driverId);
  const driverPayments = payments.filter((payment) => payment.driver_id === driverId);
  const filteredEarnings = driverEarnings.filter((earning) => (!fromDate || earning.salary_date >= fromDate) && (!toDate || earning.salary_date <= toDate));
  const filteredPayments = driverPayments.filter((payment) => (!fromDate || payment.payment_date >= fromDate) && (!toDate || payment.payment_date <= toDate));
  const linkMap = useMemo(() => new Map(links.map((link) => [link.driver_earning_id, link.voucher_id])), [links]);
  const voucherMap = useMemo(() => new Map(vouchers.map((voucher) => [voucher.id, voucher])), [vouchers]);
  const basic = earningType === "monthly_salary" ? numberValue(salaryPreview?.prorated_basic) : numberValue(basicSalary), trip = numberValue(tripPay), bonusAmount = numberValue(bonus), other = numberValue(otherEarnings), fine = numberValue(deduction), adjusted = numberValue(earningAdvance);
  const earnedBefore = basic + trip + bonusAmount + other;
  const gross = Math.max(earnedBefore - fine, 0);
  const net = gross - adjusted;

  const lastPayment = [...driverPayments].sort((a, b) => a.payment_date.localeCompare(b.payment_date) || a.created_at.localeCompare(b.created_at) || a.id - b.id).at(-1);
  const opening = numberValue(selectedDriver?.opening_balance);
  const payable = lastPayment ? numberValue(lastPayment.remaining_payable) : Math.max(opening, 0) + driverEarnings.reduce((sum, earning) => sum + numberValue(earning.remaining_amount), 0);
  const recoverable = lastPayment ? numberValue(lastPayment.remaining_advance) : Math.max(-opening, 0) + driverEarnings.reduce((sum, earning) => sum + Math.max(-numberValue(earning.net_payable), 0), 0);
  const totalGross = driverEarnings.reduce((sum, earning) => sum + numberValue(earning.gross_expense), 0);
  const totalSettled = driverEarnings.reduce((sum, earning) => sum + numberValue(earning.advance_adjusted) + numberValue(earning.paid_amount), 0);
  const selectedRuns = salaryRuns.filter((run) => run.driver_id === driverId);
  const selectedLeaves = salaryLeaves.filter((leave) => leave.driver_id === driverId);
  const unresolvedLeaveGroups = useMemo(() => {
    const groups = new Map<string, string[]>();
    for (const item of salaryPreview?.unresolved_paid_leave_dates ?? []) {
      const dates = groups.get(item.leave_id) ?? [];
      dates.push(item.leave_date);
      groups.set(item.leave_id, dates);
    }
    return groups;
  }, [salaryPreview]);
  const unresolvedLeaveRecords = selectedLeaves.filter((leave) => unresolvedLeaveGroups.has(leave.id));
  const selectedRunIds = new Set(selectedRuns.map((run) => run.id));
  const selectedDayAudits = dayAudits.filter((audit) => selectedRunIds.has(audit.salary_run_id));

  const ledgerEvents: Omit<LedgerRow, "running">[] = [
      ...driverEarnings.map((earning) => ({ key: `e-${earning.id}`, date: earning.salary_date, type: "earning" as const, earning: numberValue(earning.gross_expense), payment: 0, adjustment: numberValue(earning.advance_adjusted), vehicle: vehicleMap.get(earning.vehicle_id) ?? "-", description: `${t(`drivers.account.earningTypes.${earning.earning_type}`)}${earning.remarks ? ` - ${earning.remarks}` : ""}`, effect: numberValue(earning.net_payable), status: earning.payment_status })),
      ...driverPayments.map((payment) => ({ key: `p-${payment.id}`, date: payment.payment_date, type: "payment" as const, earning: 0, payment: numberValue(payment.payment_now), adjustment: numberValue(payment.advance_used), vehicle: "-", description: `${payment.payment_method ?? "-"}${payment.reference_no ? ` - ${payment.reference_no}` : ""}${payment.remarks ? ` - ${payment.remarks}` : ""}`, effect: -numberValue(payment.payment_now), status: payment.settlement_status })),
    ].sort((a, b) => a.date.localeCompare(b.date) || a.key.localeCompare(b.key));
  const allLedger = ledgerEvents.reduce<{ running: number; rows: LedgerRow[] }>((result, event) => {
    const running = result.running + event.effect;
    return { running, rows: [...result.rows, { ...event, running }] };
  }, { running: opening, rows: [] });
  const ledger = allLedger.rows.filter((event) => (!fromDate || event.date >= fromDate) && (!toDate || event.date <= toDate));
  const statementOpening = opening + ledgerEvents.filter((event) => fromDate && event.date < fromDate).reduce((sum, event) => sum + event.effect, 0);
  const statementClosing = ledger.at(-1)?.running ?? statementOpening;

  async function saveEarning() {
    if (!driverId || !selectedAddaId || !salaryMonth || !earningType) { alert(t("drivers.account.errors.permission")); return; }
    const values = [basic, trip, bonusAmount, other, fine, adjusted];
    if (values.some((value) => !Number.isFinite(value) || value < 0) || fine > earnedBefore) { alert(t("drivers.account.errors.invalidAmounts")); return; }
    setBusy(true);
    if (earningType === "monthly_salary") {
      if (!monthlyPayrollReady) { alert(salaryReadError || t("drivers.account.errors.monthlyPayrollUnavailable")); setBusy(false); return; }
      if (!salaryPreview || salaryPreview.existing_run_id || salaryPreview.unresolved_paid_leave_dates.length > 0 || !salaryPreview.vehicle_allocations.length || salaryPreview.monthly_rate === null) {
        alert(salaryPreview?.monthly_rate === null ? t("drivers.account.errors.monthlyRateRequired") : salaryPreview?.existing_run_id ? t("drivers.account.periodAlreadyGenerated") : salaryPreview?.unresolved_paid_leave_dates.length ? t("drivers.account.errors.leaveVehicleSelectionRequired") : salaryPreview && salaryPreview.vehicle_allocations.length === 0 ? "No valid vehicle assignment was found for this salary period." : t("drivers.account.errors.monthlyPreviewFailed"));
        setBusy(false); return;
      }
      const result = await supabase.rpc("generate_driver_monthly_salary", {
        p_adda_id: selectedAddaId, p_driver_id: driverId, p_salary_month: `${salaryMonth}-01`,
        p_trip_pay: trip, p_bonus_allowance: bonusAmount, p_other_earnings: other,
        p_deduction_fine: fine, p_advance_adjusted: adjusted, p_remarks: earningRemarks.trim() || null,
      });
      if (result.error) {
        console.error("generate_driver_monthly_salary failed", { code: result.error.code, message: result.error.message });
        alert(monthlySalaryError(result.error, t));
      } else {
        alert(t("drivers.account.messages.earningSaved"));
        setTripPay(""); setBonus(""); setOtherEarnings(""); setDeduction(""); setEarningAdvance(""); setEarningRemarks("");
        setSalaryPreviewState(null); setSalaryPreviewRefresh((current) => current + 1); await load();
      }
      setBusy(false); return;
    }
    if (!salaryDate || !resolvedAssignment) { alert(t("drivers.account.errors.assignmentMissing")); setBusy(false); return; }
    const result = await supabase.rpc("save_driver_earning", {
      p_earning_id: null, p_driver_id: driverId, p_salary_date: salaryDate, p_salary_month: `${salaryMonth}-01`,
      p_period_start: periodStart || null, p_period_end: periodEnd || null, p_earning_type: earningType,
      p_basic_salary: basic, p_trip_pay: trip, p_bonus_allowance: bonusAmount, p_other_earnings: other,
      p_deduction_fine: fine, p_advance_adjusted: adjusted, p_remarks: earningRemarks.trim() || null,
    });
    if (result.error) {
      console.error("save_driver_earning failed", { code: result.error.code, message: result.error.message, details: result.error.details, hint: result.error.hint });
      alert(rpcMessage(result.error, t));
    } else {
      alert(t("drivers.account.messages.earningSaved"));
      setBasicSalary(""); setTripPay(""); setBonus(""); setOtherEarnings(""); setDeduction(""); setEarningAdvance(""); setEarningRemarks(""); await load();
    }
    setBusy(false);
  }

  function resetPayment() { paymentRequestRef.current = null; setPaymentId(null); setPaymentDate(today()); setAdvanceUsed(""); setPaymentNow(""); setPaymentMethod("Cash"); setReferenceNo(""); setPaymentRemarks(""); }
  async function savePayment() {
    const advance = numberValue(advanceUsed), cash = numberValue(paymentNow);
    if (!driverId || !paymentDate || advance < 0 || cash < 0 || advance + cash <= 0 || !Number.isFinite(advance + cash)) { alert(t("drivers.account.errors.invalidPayment")); return; }
    const editablePayment = paymentId ? driverPayments.find((payment) => payment.id === paymentId) : null;
    const availableForPayment = editablePayment ? numberValue(editablePayment.available_advance_before) : recoverable;
    if (advance > availableForPayment) { alert(t("drivers.account.errors.advanceExceeded")); return; }
    setBusy(true);
    const payload = { p_payment_id: paymentId, p_driver_id: driverId, p_payment_date: paymentDate, p_advance_used: advance, p_payment_now: cash, p_payment_method: paymentMethod, p_reference_no: referenceNo.trim() || null, p_remarks: paymentRemarks.trim() || null };
    const payloadKey = JSON.stringify(payload);
    if (paymentRequestRef.current?.payload !== payloadKey) {
      const requestId = globalThis.crypto?.randomUUID?.();
      if (!requestId) { alert(t("drivers.account.errors.saveFailed")); setBusy(false); return; }
      paymentRequestRef.current = { payload: payloadKey, id: requestId };
    }
    const result = await supabase.rpc("save_driver_payment_idempotent", { p_request_id: paymentRequestRef.current.id, ...payload });
    if (result.error) {
      console.error("save_driver_payment_idempotent failed", { code: result.error.code, message: result.error.message, details: result.error.details, hint: result.error.hint });
      alert(rpcMessage(result.error, t));
    } else { alert(t("drivers.account.messages.paymentSaved")); resetPayment(); await load(); }
    setBusy(false);
  }

  function editPayment(payment: Payment) { paymentRequestRef.current = null; setPaymentId(payment.id); setPaymentDate(payment.payment_date); setAdvanceUsed(String(payment.advance_used)); setPaymentNow(String(payment.payment_now)); setPaymentMethod(payment.payment_method ?? "Cash"); setReferenceNo(payment.reference_no ?? ""); setPaymentRemarks(payment.remarks ?? ""); }
  async function deletePayment(payment: Payment) {
    if (!window.confirm(t("drivers.account.messages.deletePaymentConfirm"))) return;
    setBusy(true); const result = await supabase.rpc("delete_driver_payment", { p_payment_id: payment.id });
    if (result.error) { console.error("delete_driver_payment failed", result.error); alert(rpcMessage(result.error, t)); }
    else { if (paymentId === payment.id) resetPayment(); await load(); }
    setBusy(false);
  }

  async function saveEditedDays(run: SalaryRun) {
    const days = Number(editRunDays);
    if (!Number.isInteger(days) || days < 0 || !editRunReason.trim()) { alert(t("drivers.account.errors.invalidAmounts")); return; }
    setBusy(true);
    const result = await supabase.rpc("update_driver_salary_payable_days", {
      p_adda_id: selectedAddaId, p_salary_run_id: run.id, p_payable_days: days, p_reason: editRunReason.trim(),
    });
    if (result.error) {
      console.error("update_driver_salary_payable_days failed", { code: result.error.code, message: result.error.message });
      alert(t("drivers.account.errors.salaryDayEditFailed"));
    } else {
      setEditRunId(null); setEditRunDays(""); setEditRunReason(""); await load();
    }
    setBusy(false);
  }

  async function saveLeavePeriod() {
    if (!driverId || !selectedAddaId || !leaveStartDate || !leaveEndDate || leaveEndDate < leaveStartDate || !leaveReason.trim()) {
      alert(t("drivers.account.errors.invalidAmounts")); return;
    }
    setBusy(true);
    const result = await supabase.rpc("save_driver_salary_leave_period", {
      p_adda_id: selectedAddaId, p_driver_id: driverId, p_leave_type: leaveType,
      p_start_date: leaveStartDate, p_end_date: leaveEndDate, p_approval_status: leaveApprovalStatus,
      p_reason: leaveReason.trim(), p_remarks: leaveRemarks.trim() || null, p_vehicle_id: leaveVehicleId || null,
    });
    if (result.error) {
      console.error("save_driver_salary_leave_period failed", { code: result.error.code, message: result.error.message });
      alert(salaryLeaveError(result.error, t));
    } else {
      setLeaveReason(""); setLeaveRemarks(""); setLeaveVehicleId(""); setLeaveStartDate(today()); setLeaveEndDate(today()); await load();
      setSalaryPreviewState(null); setSalaryPreviewRefresh((current) => current + 1);
    }
    setBusy(false);
  }

  async function reviewLeave(leave: SalaryLeave, decision: "approved" | "rejected") {
    setBusy(true);
    const result = await supabase.rpc("review_driver_salary_leave", {
      p_adda_id: selectedAddaId, p_leave_id: leave.id, p_decision: decision,
      p_vehicle_id: decision === "approved" ? leaveVehicleSelections[leave.id] || leave.vehicle_id || null : null,
    });
    if (result.error) {
      console.error("review_driver_salary_leave failed", { code: result.error.code, message: result.error.message });
      alert(salaryLeaveError(result.error, t));
    } else { setLeaveVehicleSelections((current) => { const next = { ...current }; delete next[leave.id]; return next; }); setSalaryPreviewState(null); setSalaryPreviewRefresh((current) => current + 1); await load(); }
    setBusy(false);
  }

  async function assignLeaveVehicle(leave: SalaryLeave) {
    const vehicleId = leaveVehicleSelections[leave.id] || leave.vehicle_id;
    if (!selectedAddaId || !vehicleId) { alert(t("drivers.account.errors.leaveVehicleSelectionRequired")); return; }
    setBusy(true);
    const result = await supabase.rpc("assign_driver_salary_leave_vehicle", {
      p_adda_id: selectedAddaId, p_leave_id: leave.id, p_vehicle_id: vehicleId,
    });
    if (result.error) {
      console.error("assign_driver_salary_leave_vehicle failed", { code: result.error.code, message: result.error.message });
      alert(salaryLeaveError(result.error, t));
    } else { setLeaveVehicleSelections((current) => { const next = { ...current }; delete next[leave.id]; return next; }); setSalaryPreviewState(null); setSalaryPreviewRefresh((current) => current + 1); await load(); }
    setBusy(false);
  }

  function printStatementLegacy() {
    if (!selectedDriver) return;
    const popup = window.open("", "_blank", "width=1150,height=850");
    if (!popup) { alert(t("reports.messages.allowPopups")); return; }
    const rows = ledger.map((row) => `<tr><td>${escapeHtml(row.date)}</td><td>${escapeHtml(t(`drivers.account.types.${row.type}`))}</td><td>${escapeHtml(row.vehicle)}</td><td>${escapeHtml(row.description)}</td><td>${escapeHtml(money(row.earning))}</td><td>${escapeHtml(money(row.payment))}</td><td>${escapeHtml(money(row.adjustment))}</td><td>${escapeHtml(money(row.running))}</td><td>${escapeHtml(statusLabel(row.status,t))}</td></tr>`).join("");
    void writeAddaBrandedPrintDocument(popup, `<!doctype html><html lang="${escapeHtml(language)}" dir="${escapeHtml(dir)}"><head><meta charset="utf-8"><title>${escapeHtml(t("drivers.account.printTitle"))}</title><style>@page{size:A4 landscape;margin:10mm}body{font-family:Arial;color:#0f172a}h1{border-bottom:3px solid #2563eb;padding-bottom:8px}.meta{display:grid;grid-template-columns:repeat(3,1fr);gap:8px;margin:12px 0}.box{border:1px solid #94a3b8;padding:8px}table{width:100%;border-collapse:collapse;font-size:11px}th,td{border:1px solid #94a3b8;padding:6px;text-align:start}th{background:#2563eb;color:white}.summary{margin-top:12px;font-weight:bold}</style></head><body><h1>${PRINT_ADDA_NAME_TOKEN}</h1><p>${escapeHtml(selectedDriver.name)}</p><div class="meta"><div class="box"><b>${escapeHtml(t("drivers.account.driver"))}:</b> ${escapeHtml(selectedDriver.name)}</div><div class="box"><b>${escapeHtml(t("drivers.account.dateRange"))}:</b> ${escapeHtml(fromDate || "-")} — ${escapeHtml(toDate || "-")}</div><div class="box"><b>${escapeHtml(t("drivers.account.openingBalance"))}:</b> ${escapeHtml(money(statementOpening))}</div></div><table><thead><tr>${["date","type","vehicle","description","earning","paymentNow","advanceUsed","runningBalance","status"].map((key) => `<th>${escapeHtml(t(`drivers.account.${key}`))}</th>`).join("")}</tr></thead><tbody>${rows}</tbody></table><div class="summary">${escapeHtml(t("drivers.account.closingBalance"))}: ${escapeHtml(money(statementClosing))} — ${escapeHtml(t(statementClosing > 0 ? "drivers.account.payable" : statementClosing < 0 ? "drivers.account.recoverable" : "drivers.account.settled"))}</div><script>window.onload=()=>{window.onafterprint=()=>window.close();window.print()}</script></body></html>`, selectedDriver.adda_id, language === "ur" ? "ur" : "en");
  }

  function printStatement() {
    if (!selectedDriver) return;
    const presentation: ModulePrintPresentation = {
      documentType: "driver_ledger",
      title: printLabel("drivers.account.printTitle"),
      documentDate: printValue(fromDate || toDate ? `${fromDate || "—"} — ${toDate || "—"}` : null),
      fields: [
        { label: printLabel("drivers.account.driver"), value: printValue(selectedDriver.name) },
        { label: printLabel("drivers.account.dateRange"), value: printValue(fromDate || toDate ? `${fromDate || "—"} — ${toDate || "—"}` : null) },
      ],
      totals: [
        { label: printLabel("drivers.account.openingBalance"), value: printValue(money(statementOpening)) },
        { label: printLabel("drivers.account.closingBalance"), value: printValue(money(statementClosing)) },
      ],
      tables: [{
        columns: ["drivers.account.date", "drivers.account.type", "drivers.account.vehicle", "drivers.account.description", "drivers.account.earning", "drivers.account.paymentNow", "drivers.account.advanceUsed", "drivers.account.runningBalance", "drivers.account.status"].map(printLabel),
        rows: ledger.map((row) => [printValue(row.date), printLabel(`drivers.account.types.${row.type}`), printValue(row.vehicle), printValue(row.description), printValue(money(row.earning)), printValue(money(row.payment)), printValue(money(row.adjustment)), printValue(money(row.running)), printLabel(`drivers.account.statuses.${row.status}`)]),
      }],
    };
    modulePrint.openPresentation(presentation, printStatementLegacy, selectedDriver.adda_id);
  }

  function printPaymentReceipt(payment: Payment) {
    if (!selectedDriver) return;
    const presentation: ModulePrintPresentation = {
      documentType: "driver_ledger",
      title: printLabel("drivers.account.paymentReceiptTitle"),
      documentNo: printValue(payment.reference_no ?? payment.id),
      documentDate: printValue(payment.payment_date),
      fields: [
        { label: printLabel("drivers.account.driver"), value: printValue(selectedDriver.name) },
        { label: printLabel("drivers.account.paymentMethod"), value: payment.payment_method ? printLabel(`drivers.account.paymentMethods.${payment.payment_method}`) : null },
        { label: printLabel("drivers.account.referenceNo"), value: printValue(payment.reference_no) },
        { label: printLabel("drivers.account.paymentNow"), value: printValue(money(numberValue(payment.payment_now))) },
        { label: printLabel("drivers.account.advanceUsed"), value: printValue(money(numberValue(payment.advance_used))) },
        { label: printLabel("drivers.account.remainingPayable"), value: printValue(money(numberValue(payment.remaining_payable))) },
        { label: printLabel("drivers.account.remainingAdvance"), value: printValue(money(numberValue(payment.remaining_advance))) },
        { label: printLabel("drivers.account.status"), value: printLabel(`drivers.account.statuses.${payment.settlement_status}`) },
      ],
      remarks: printValue(payment.remarks),
    };
    const legacyReceipt = () => {
      const popup = window.open("", "_blank", "width=760,height=700");
      if (!popup) { alert(t("reports.messages.allowPopups")); return; }
      void writeAddaBrandedPrintDocument(popup, `<!doctype html><html lang="${escapeHtml(language)}" dir="${escapeHtml(dir)}"><head><meta charset="utf-8"><title>${escapeHtml(t("drivers.account.paymentReceiptTitle"))}</title><style>@page{size:A5 portrait;margin:12mm}body{font-family:Arial,sans-serif;color:#111827}.receipt{border:1px solid #94a3b8;padding:18px}.row{padding:8px;border-bottom:1px solid #cbd5e1}.sign{margin-top:46px;border-top:1px solid #111827;padding-top:6px;text-align:center}</style></head><body><h1>${PRINT_ADDA_NAME_TOKEN}</h1><div class="receipt"><h2>${escapeHtml(t("drivers.account.paymentReceiptTitle"))}</h2>${[[t("drivers.account.driver"),selectedDriver.name],[t("drivers.account.paymentDate"),payment.payment_date],[t("drivers.account.paymentNow"),money(numberValue(payment.payment_now))],[t("drivers.account.advanceUsed"),money(numberValue(payment.advance_used))],[t("drivers.account.paymentMethod"),payment.payment_method??"—"],[t("drivers.account.referenceNo"),payment.reference_no??"—"],[t("drivers.account.remarks"),payment.remarks??"—"]].map(([label,value])=>`<div class="row"><b>${escapeHtml(label)}:</b> ${escapeHtml(value)}</div>`).join("")}<div class="sign">${escapeHtml(t("drivers.account.driver"))} / Receiver signature</div></div><script>window.onload=()=>{window.focus();window.print()}</script></body></html>`, selectedDriver.adda_id, language === "ur" ? "ur" : "en");
    };
    modulePrint.openPresentation(presentation, legacyReceipt, selectedDriver.adda_id);
  }

  const editingRun = selectedRuns.find((run) => run.id === editRunId) ?? null;
  const handleSaveEditedDays = () => {
    if (editingRun) void saveEditedDays(editingRun);
  };

  function changeAddaContext(nextAddaId: string) {
    setLoading(true);
    setSelectedAddaId(nextAddaId);
    setDriverId("");
    setSalaryPreviewState(null);
    setLeaveVehicleId("");
    setLeaveVehicleSelections({});
    setEditRunId(null);
    setEarnings([]); setPayments([]); setAllocations([]); setLinks([]); setVouchers([]);
    setSalaryRuns([]); setRunVehicles([]); setSalaryLeaves([]); setDayAudits([]);
    setSalaryRunsAvailable(false); setSalaryRegisterAvailable(false); setSalaryReadError("");
    resetPayment();
  }

  function changeDriver(nextDriverId: string) {
    setDriverId(nextDriverId);
    setSalaryPreviewState(null);
    setLeaveVehicleId("");
    setLeaveVehicleSelections({});
    setEditRunId(null);
    resetPayment();
  }

  if (loading) return <Card><p className="text-center font-bold">{t("common.loading")}</p></Card>;
  if (error) return <div className="rounded-xl border border-red-200 bg-red-50 p-5 font-bold text-red-700">{error}</div>;

  return <div className="space-y-5">
    <Card><div className="grid gap-4 lg:grid-cols-[1fr_1fr_2fr]">{profile?.role === "super_admin" ? <Label text={t("drivers.account.addaContext")}><select className={`${fieldClass} mt-1`} value={selectedAddaId} onChange={(event) => changeAddaContext(event.target.value)}><option value="">{t("drivers.selectAdda")}</option>{addas.map((adda) => <option key={adda.id} value={adda.id}>{adda.name}</option>)}</select></Label> : <Info label={t("drivers.account.addaContext")} value={addas.find((adda) => adda.id === selectedAddaId)?.name ?? "-"}/>}<Label text={t("drivers.account.selectDriver")}><select className={`${fieldClass} mt-1`} value={driverId} onChange={(event) => changeDriver(event.target.value)}><option value="">{t("drivers.assignment.selectDriver")}</option>{scopedDrivers.map((driver) => <option key={driver.id} value={driver.id}>{driver.name}</option>)}</select></Label><div className="grid gap-3 sm:grid-cols-3"><Info label={t("drivers.account.driver")} value={selectedDriver?.name ?? "-"}/><Info label={t("drivers.assignment.currentVehicle")} value={vehicleMap.get(currentAssignment?.vehicle_id ?? "") ?? t("drivers.assignment.unassigned")}/><Info label={t("drivers.account.accountStatus")} value={t(payable > 0 ? "drivers.account.payable" : recoverable > 0 ? "drivers.account.recoverable" : "drivers.account.settled")}/></div></div></Card>
    <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-5"><Summary label={t("drivers.account.totalEarnings")} value={totalGross}/><Summary label={t("drivers.account.totalSettled")} value={totalSettled}/><Summary label={t("drivers.account.currentPayable")} value={payable} tone="red"/><Summary label={t("drivers.account.driverRecoverable")} value={recoverable} tone="green"/><Summary label={t("drivers.account.availableAdvance")} value={recoverable} tone="green"/></div>
    <div className="grid gap-5 xl:grid-cols-2"><Card><h2 className="text-xl font-black">{t("drivers.account.addEarning")}</h2><div className="mt-4 grid gap-3 sm:grid-cols-2">
    {earningType !== "monthly_salary" && <Label text={t("drivers.account.salaryDate")}><VoiceTypingField fieldLabel={t("drivers.account.salaryDate")} mode="date"><input className={fieldClass} type="date" value={salaryDate} onChange={(event) => setSalaryDate(event.target.value)}/></VoiceTypingField></Label>}
    <Label text={t("drivers.account.salaryMonth")}><VoiceTypingField fieldLabel={t("drivers.account.salaryMonth")} mode="date"><input className={fieldClass} type="month" value={salaryMonth} onChange={(event) => setSalaryMonth(event.target.value)}/></VoiceTypingField></Label>
    {earningType !== "monthly_salary" && <><Label text={t("drivers.account.periodStart")}><VoiceTypingField fieldLabel={t("drivers.account.periodStart")} mode="date"><input className={fieldClass} type="date" value={periodStart} onChange={(event) => setPeriodStart(event.target.value)}/></VoiceTypingField></Label><Label text={t("drivers.account.periodEnd")}><VoiceTypingField fieldLabel={t("drivers.account.periodEnd")} mode="date"><input className={fieldClass} type="date" value={periodEnd} onChange={(event) => setPeriodEnd(event.target.value)}/></VoiceTypingField></Label></>}
    <Label text={t("drivers.account.earningType")}><select className={fieldClass} value={earningType} onChange={(event) => setEarningType(event.target.value)}>{["monthly_salary","trip_pay","bonus_allowance","other"].map((type) => <option key={type} value={type}>{t(`drivers.account.earningTypes.${type}`)}</option>)}</select></Label>
    {earningType !== "monthly_salary" && <Info label={t("drivers.account.resolvedVehicle")} value={resolvedAssignment ? vehicleMap.get(resolvedAssignment.vehicle_id) ?? "-" : t("drivers.account.noAssignment")}/>}
    {earningType === "monthly_salary" && <div className="col-span-full rounded-xl border border-blue-200 bg-blue-50 p-4"><h3 className="font-black">{t("drivers.account.monthlyPayrollPreview")}</h3><p className="mt-1 text-sm font-semibold">{t("drivers.account.prorationBasis")}</p>
      {previewError ? <p role="alert" className="mt-3 font-bold text-red-700">{previewError}</p> : salaryPreview ? <><div className="mt-3 grid gap-2 sm:grid-cols-2 lg:grid-cols-4">
        <Info label={t("drivers.account.monthlySalaryRate")} value={salaryPreview.monthly_rate === null ? t("drivers.account.noMonthlyRate") : money(numberValue(salaryPreview.monthly_rate))}/>
        <Info label="Assigned Salary Days" value={String(salaryPreview.duty_days)}/>
        <Info label={t("drivers.account.paidPersonalLeaveDays")} value={String(salaryPreview.paid_personal_leave_days)}/>
        <Info label={t("drivers.account.paidAddaLeaveDays")} value={String(salaryPreview.paid_adda_leave_days)}/>
        <Info label={t("drivers.account.unpaidLeaveDays")} value={String(salaryPreview.unpaid_leave_days)}/>
        <Info label={t("drivers.account.payableDays")} value={String(salaryPreview.auto_payable_days)}/>
        <Info label={t("drivers.account.basicSalary")} value={salaryPreview.prorated_basic === null ? "—" : money(salaryPreview.prorated_basic)}/>
      </div>
      <div className="mt-3 space-y-3">
        <p className="font-bold">{t("drivers.account.vehicleAllocation")}</p>
        {salaryPreview.vehicle_allocations.length ? <ul className="grid gap-2 sm:grid-cols-2">{salaryPreview.vehicle_allocations.map((allocation) => <li key={allocation.vehicle_id} className="rounded-lg border border-blue-100 bg-white p-3">
          <p className="font-bold">{vehicleMap.get(allocation.vehicle_id) ?? "—"}</p>
          <p className="text-sm">Assigned Day Weight: {allocation.duty_day_weight.toFixed(2)}</p>
          <p className="text-sm">{t("drivers.account.paidLeaveDayWeight")}: {allocation.paid_leave_day_weight.toFixed(2)}</p>
        </li>)}</ul> : <p role="status" className="font-semibold text-amber-800">{salaryPreview.paid_leave_days > 0 ? t("drivers.account.errors.leaveVehicleSelectionRequired") : "No valid vehicle assignment was found for this salary period."}</p>}
        {salaryPreview.duty_days === 0 && salaryPreview.paid_leave_days > 0 && salaryPreview.vehicle_allocations.length > 0 && <p className="rounded-lg bg-green-50 p-3 text-sm font-semibold text-green-900">{t("drivers.account.leaveOnlyVehicleExpenseAllocation")}</p>}
        {unresolvedLeaveRecords.length > 0 && <section className="rounded-xl border border-amber-300 bg-amber-50 p-3" aria-label={t("drivers.account.unresolvedLeaveVehicles")}>
          <h4 className="font-black text-amber-950">{t("drivers.account.unresolvedLeaveVehicles")}</h4>
          <p className="mt-1 text-sm text-amber-900">{t("drivers.account.unresolvedLeaveVehiclesHelp")}</p>
          <div className="mt-3 space-y-2">{unresolvedLeaveRecords.map((leave) => <div key={leave.id} className="grid gap-2 rounded-lg bg-white p-3 sm:grid-cols-[1fr_1fr_auto] sm:items-center">
            <div><p className="font-bold">{t(leave.leave_type === "personal" ? "drivers.account.personalLeave" : "drivers.account.addaLeave")}</p><p className="text-sm">{(unresolvedLeaveGroups.get(leave.id) ?? []).join(", ")}</p></div>
            <select className={fieldClass} aria-label={t("drivers.account.selectLeaveVehicle")} value={leaveVehicleSelections[leave.id] ?? ""} onChange={(event) => setLeaveVehicleSelections((current) => ({ ...current, [leave.id]: event.target.value }))}>
              <option value="">{t("drivers.account.selectLeaveVehicle")}</option>{scopedVehicles.map((vehicle) => <option key={vehicle.id} value={vehicle.id}>{vehicle.vehicle_no}</option>)}
            </select>
            <button type="button" disabled={busy || !leaveVehicleSelections[leave.id]} onClick={() => void assignLeaveVehicle(leave)} className="rounded-lg bg-amber-700 px-3 py-2 font-bold text-white disabled:opacity-50">{t("drivers.account.saveLeaveVehicle")}</button>
          </div>)}</div>
        </section>}
      </div>
      <p className="mt-3 text-sm font-semibold">{t("drivers.account.period")}: {salaryPreview.period_start} — {salaryPreview.period_end}</p>
      {salaryPreview.duty_dates.length > 0 && <p className="mt-1 text-sm"><span className="font-bold">Assigned Dates:</span> {salaryPreview.duty_dates.join(", ")}</p>}
      {salaryPreview.paid_leave_dates.length > 0 && <p className="mt-1 text-sm"><span className="font-bold">{t("drivers.account.paidLeaveDates")}:</span> {salaryPreview.paid_leave_dates.join(", ")}</p>}
      {salaryPreview.existing_run_id && <p className="mt-3 font-bold text-amber-800">{t("drivers.account.periodAlreadyGenerated")}</p>}</> : <p className="mt-3 font-semibold">{t("common.loading")}</p>}
      {salaryReadError && <p role="alert" className="mt-3 font-bold text-amber-800">{salaryReadError}</p>}
    </div>}
    {earningType === "monthly_salary" ? <Info label={t("drivers.account.basicSalary")} value={salaryPreview?.prorated_basic === null || salaryPreview?.prorated_basic === undefined ? "—" : money(basic)}/> : <Label text={t("drivers.account.basicSalary")}><VoiceTypingField fieldLabel={t("drivers.account.basicSalary")} mode="amount"><input className={fieldClass} type="number" min="0" step="0.01" value={basicSalary} onChange={(event) => setBasicSalary(event.target.value)}/></VoiceTypingField></Label>}
    {([[t("drivers.account.tripPay"),tripPay,setTripPay],[t("drivers.account.bonusAllowance"),bonus,setBonus],[t("drivers.account.otherEarnings"),otherEarnings,setOtherEarnings],[t("drivers.account.deductionFine"),deduction,setDeduction],[t("drivers.account.advanceAdjusted"),earningAdvance,setEarningAdvance]] as [string,string,(value:string)=>void][]).map(([label,value,setter]) => <Label key={label} text={label}><VoiceTypingField fieldLabel={label} mode="amount"><input className={fieldClass} type="number" min="0" step="0.01" value={value} onChange={(event) => setter(event.target.value)}/></VoiceTypingField></Label>)}
    </div><Label text={t("drivers.account.remarks")}><VoiceTypingField fieldLabel={t("drivers.account.remarks")} value={earningRemarks} onValueChange={setEarningRemarks} contextKey={`${driverId}:earning`}><textarea className={`${fieldClass} mt-3`} value={earningRemarks} onChange={(event) => setEarningRemarks(event.target.value)}/></VoiceTypingField></Label><div className="mt-4 grid grid-cols-3 gap-2 rounded-xl bg-blue-50 p-3 text-sm font-bold"><span>{t("drivers.account.earnedBefore")}: {money(earnedBefore)}</span><span>{t("drivers.account.grossExpense")}: {money(gross)}</span><span>{t("drivers.account.netPayable")}: {money(net)}</span></div>{earningType === "monthly_salary" && <p className="mt-3 text-sm font-semibold text-slate-600">{t("drivers.account.advanceAdjustmentNotice")}</p>}<button disabled={busy || !driverId || (earningType === "monthly_salary" && (!monthlyPayrollReady || !salaryPreview || !!salaryPreview.existing_run_id || salaryPreview.monthly_rate === null || !!salaryPreview.unresolved_paid_leave_dates.length || !salaryPreview.vehicle_allocations.length)) || (earningType !== "monthly_salary" && !resolvedAssignment)} onClick={() => void saveEarning()} className="mt-4 rounded-lg bg-blue-600 px-5 py-2.5 font-black text-white disabled:opacity-50">{earningType === "monthly_salary" ? t("drivers.account.generateMonthlySalary") : t("drivers.account.saveEarning")}</button></Card>
    <Card><h2 className="text-xl font-black">{t(paymentId ? "drivers.account.editPayment" : "drivers.account.addPayment")}</h2><div className="mt-4 grid gap-3 sm:grid-cols-2">
    <Label text={t("drivers.account.paymentDate")}><VoiceTypingField fieldLabel={t("drivers.account.paymentDate")} mode="date"><input className={fieldClass} type="date" value={paymentDate} onChange={(event) => setPaymentDate(event.target.value)}/></VoiceTypingField></Label>

    <Label text={t("drivers.account.advanceUsed")}><VoiceTypingField fieldLabel={t("drivers.account.advanceUsed")} mode="amount"><input className={fieldClass} type="number" min="0" step="0.01" value={advanceUsed} onChange={(event) => setAdvanceUsed(event.target.value)}/></VoiceTypingField></Label>

    <Label text={t("drivers.account.paymentNow")}><VoiceTypingField fieldLabel={t("drivers.account.paymentNow")} mode="amount"><input className={fieldClass} type="number" min="0" step="0.01" value={paymentNow} onChange={(event) => setPaymentNow(event.target.value)}/></VoiceTypingField></Label>
    <Label text={t("drivers.account.paymentMethod")}><select className={fieldClass} value={paymentMethod} onChange={(event) => setPaymentMethod(event.target.value)}>{["Cash","Bank Transfer","Cheque","Online"].map((method) => <option key={method} value={method}>{t(`drivers.account.paymentMethods.${method}`)}</option>)}</select></Label>
    <Label text={t("drivers.account.referenceNo")}><VoiceTypingField fieldLabel={t("drivers.account.referenceNo")} mode="identifier"><input className={fieldClass} value={referenceNo} onChange={(event) => setReferenceNo(event.target.value)}/></VoiceTypingField></Label>
    <Label text={t("drivers.account.remarks")}><VoiceTypingField fieldLabel={t("drivers.account.remarks")} value={paymentRemarks} onValueChange={setPaymentRemarks} contextKey={`${driverId}:payment:${paymentId ?? "new"}`}><textarea className={fieldClass} value={paymentRemarks} onChange={(event) => setPaymentRemarks(event.target.value)}/></VoiceTypingField></Label></div><div className="mt-4 rounded-xl border border-blue-200 bg-blue-50 p-3 font-semibold">{t("drivers.account.cashbookNotice")}</div><div className="mt-4 flex gap-2"><button disabled={busy || !driverId} onClick={() => void savePayment()} className="rounded-lg bg-blue-600 px-5 py-2.5 font-black text-white disabled:opacity-50">{t(paymentId ? "drivers.account.updatePayment" : "drivers.account.savePayment")}</button>{paymentId && <button onClick={resetPayment} className="rounded-lg border px-5 font-bold">{t("common.actions.cancel")}</button>}</div></Card></div>
    <Card>
      <h2 className="text-xl font-black">{t("drivers.account.salaryRuns")}</h2>
      {salaryReadError && <p role="alert" className="mt-3 rounded-lg bg-amber-50 p-3 font-semibold text-amber-900">{salaryReadError}</p>}
      {salaryRunsAvailable && selectedRuns.length === 0 && selectedDriver && <p className="mt-3 text-sm font-semibold text-slate-600">{t("drivers.account.noSalaryRuns")}</p>}
      {salaryRunsAvailable && selectedRuns.length > 0 && <Table headers={["salaryMonth", "monthlySalaryRate", "dutyDays", "paidPersonalLeaveDays", "paidAddaLeaveDays", "unpaidLeaveDays", "payableDays", "vehicleAllocation", "netPayable", "paidAmount", "remainingAmount", "status", "actions"].map((key) => t(`drivers.account.${key}`))} rows={selectedRuns.map((run) => {
        const runEarnings = driverEarnings.filter((earning) => earning.salary_run_id === run.id);
        const paidAmount = runEarnings.reduce((sum, earning) => sum + numberValue(earning.paid_amount), 0);
        const remainingAmount = runEarnings.reduce((sum, earning) => sum + numberValue(earning.remaining_amount), 0);
        const runAllocations = runVehicles.filter((allocation) => allocation.salary_run_id === run.id);
        const allocationText = runAllocations.map((allocation) => `${vehicleMap.get(allocation.vehicle_id) ?? "—"}: ${t("drivers.account.dutyDayWeight")} ${numberValue(allocation.duty_day_weight).toFixed(2)}, ${t("drivers.account.paidLeaveDayWeight")} ${numberValue(allocation.paid_leave_day_weight).toFixed(2)}`).join(" · ") || "—";
        const linkedToVoucher = runEarnings.some((earning) => linkMap.has(earning.id));
        const runStatus = numberValue(run.net_payable) < 0 ? "recoverable" : remainingAmount === 0 ? "paid" : paidAmount > 0 ? "partial" : "unpaid";
        return [run.salary_month.slice(0, 7), money(numberValue(run.monthly_salary_rate)), `${run.duty_days} / ${run.auto_payable_days}`, String(run.paid_personal_leave_days), String(run.paid_adda_leave_days), String(run.unpaid_leave_days), String(run.payable_days), allocationText, money(numberValue(run.net_payable)), money(paidAmount), money(remainingAmount), statusLabel(runStatus, t), canManagePayroll ? <button key={run.id} disabled={busy || linkedToVoucher} title={linkedToVoucher ? t("drivers.account.errors.salaryDayEditFailed") : undefined} onClick={() => { setEditRunId(run.id); setEditRunDays(String(run.payable_days)); setEditRunReason(""); }} className="font-bold text-blue-700 disabled:opacity-40">{t("drivers.account.editDays")}</button> : "—"];
      })}/>}
      {editRunId && canManagePayroll && editingRun && <div className="mt-4 grid gap-3 rounded-xl border border-blue-200 bg-blue-50 p-4 sm:grid-cols-3">
        <Label text={t("drivers.account.payableDays")}><VoiceTypingField fieldLabel={t("drivers.account.payableDays")} mode="amount"><input className={fieldClass} type="number" min="0" step="1" value={editRunDays} onChange={(event) => setEditRunDays(event.target.value)}/></VoiceTypingField></Label>
        <Label text={t("drivers.account.dayEditReason")}><VoiceTypingField fieldLabel={t("drivers.account.dayEditReason")} value={editRunReason} onValueChange={setEditRunReason} contextKey={`${editingRun.id}:day-edit`}><input className={fieldClass} value={editRunReason} onChange={(event) => setEditRunReason(event.target.value)}/></VoiceTypingField></Label>
        <div className="flex items-end gap-2"><button disabled={busy || !editRunReason.trim()} onClick={handleSaveEditedDays} className="rounded-lg bg-blue-600 px-4 py-2.5 font-bold text-white disabled:opacity-50">{t("drivers.account.saveDays")}</button><button disabled={busy} onClick={() => setEditRunId(null)} className="rounded-lg border px-4 py-2.5 font-bold">{t("common.actions.cancel")}</button></div>
      </div>}
    </Card>
    {canManagePayroll && <Card><h2 className="text-xl font-black">{t("drivers.account.dayAuditTitle")}</h2>
      {salaryRunsAvailable && selectedDayAudits.length === 0 && <p className="mt-3 text-sm font-semibold text-slate-600">{t("drivers.account.noDayAudits")}</p>}
      {salaryRunsAvailable && selectedDayAudits.length > 0 && <Table headers={["salaryMonth", "previousDays", "updatedDays", "dayEditReason", "changedBy", "createdAt"].map((key) => t(`drivers.account.${key}`))} rows={selectedDayAudits.map((audit) => [selectedRuns.find((run) => run.id === audit.salary_run_id)?.salary_month.slice(0, 7) ?? "—", String(audit.previous_days), String(audit.updated_days), audit.reason, audit.actor_id, new Date(audit.created_at).toLocaleString(language === "ur" ? "ur-PK" : "en-PK")])}/>}
    </Card>}
    {canManagePayroll && <Card><h2 className="text-xl font-black">{t("drivers.account.leaveRegister")}</h2>
      {!salaryRegisterAvailable && <p role="alert" className="mt-3 font-semibold text-amber-900">{salaryReadError || t("drivers.account.errors.monthlyPayrollUnavailable")}</p>}
      {salaryRegisterAvailable && selectedDriver && <div className="mt-4 grid gap-3 rounded-xl border border-slate-200 p-4 sm:grid-cols-2 lg:grid-cols-4">
        <Label text={t("drivers.account.leaveType")}><select className={fieldClass} value={leaveType} onChange={(event) => setLeaveType(event.target.value as "personal" | "adda")}><option value="personal">{t("drivers.account.personalLeave")}</option><option value="adda">{t("drivers.account.addaLeave")}</option></select></Label>
        <Label text={t("drivers.account.leaveStartDate")}><VoiceTypingField fieldLabel={t("drivers.account.leaveStartDate")} mode="date"><input className={fieldClass} type="date" value={leaveStartDate} onChange={(event) => setLeaveStartDate(event.target.value)}/></VoiceTypingField></Label>
        <Label text={t("drivers.account.leaveEndDate")}><VoiceTypingField fieldLabel={t("drivers.account.leaveEndDate")} mode="date"><input className={fieldClass} type="date" value={leaveEndDate} onChange={(event) => setLeaveEndDate(event.target.value)}/></VoiceTypingField></Label>
        <Label text={t("drivers.account.leaveVehicle")}><select className={fieldClass} value={leaveVehicleId} onChange={(event) => setLeaveVehicleId(event.target.value)}><option value="">{t("drivers.account.vehicleFromAssignmentHistory")}</option>{scopedVehicles.map((vehicle) => <option key={vehicle.id} value={vehicle.id}>{vehicle.vehicle_no}</option>)}</select></Label>
        <Label text={t("drivers.account.approvalStatus")}><select className={fieldClass} value={leaveApprovalStatus} onChange={(event) => setLeaveApprovalStatus(event.target.value as "pending" | "approved" | "rejected")}><option value="pending">{t("drivers.account.statusesLeave.pending")}</option><option value="approved">{t("drivers.account.statusesLeave.approved")}</option><option value="rejected">{t("drivers.account.statusesLeave.rejected")}</option></select></Label>
        <Label text={t("drivers.account.leaveReason")}><VoiceTypingField fieldLabel={t("drivers.account.leaveReason")} value={leaveReason} onValueChange={setLeaveReason} contextKey={`${driverId}:salary-leave-reason`}><input className={fieldClass} value={leaveReason} onChange={(event) => setLeaveReason(event.target.value)}/></VoiceTypingField></Label>
        <Label text={t("drivers.account.leaveRemarks")}><VoiceTypingField fieldLabel={t("drivers.account.leaveRemarks")} value={leaveRemarks} onValueChange={setLeaveRemarks} contextKey={`${driverId}:salary-leave-remarks`}><input className={fieldClass} value={leaveRemarks} onChange={(event) => setLeaveRemarks(event.target.value)}/></VoiceTypingField></Label>
        <div className="flex items-end"><button disabled={busy || !leaveReason.trim() || leaveEndDate < leaveStartDate} onClick={() => void saveLeavePeriod()} className="rounded-lg bg-blue-600 px-4 py-2.5 font-bold text-white disabled:opacity-50">{t("drivers.account.saveLeave")}</button></div>
      </div>}
      {salaryRegisterAvailable && selectedDriver && (selectedLeaves.length > 0 ? <Table
        headers={["leaveType", "leaveStartDate", "leaveEndDate", "leaveVehicle", "approvalStatus", "leaveReason", "leaveRemarks", "reviewedBy", "reviewedAt", "vehicleAssignedBy", "vehicleAssignedAt", "actions"].map((key) => t(`drivers.account.${key}`))}
        rows={selectedLeaves.map((leave) => [
          t(leave.leave_type === "personal" ? "drivers.account.personalLeave" : "drivers.account.addaLeave"),
          leave.start_date,
          leave.end_date,
          leave.vehicle_id ? vehicleMap.get(leave.vehicle_id) ?? "—" : t("drivers.account.vehicleFromAssignmentHistory"),
          t(`drivers.account.statusesLeave.${leave.approval_status}`),
          leave.reason,
          leave.remarks ?? "—",
          leave.reviewed_by ?? "—",
          leave.reviewed_at ? new Date(leave.reviewed_at).toLocaleString(language === "ur" ? "ur-PK" : "en-PK") : "—",
          leave.vehicle_assigned_by ?? "—",
          leave.vehicle_assigned_at ? new Date(leave.vehicle_assigned_at).toLocaleString(language === "ur" ? "ur-PK" : "en-PK") : "—",
          leave.approval_status === "pending" ? <div key={leave.id} className="grid gap-2">
            <select className={fieldClass} aria-label={t("drivers.account.selectLeaveVehicle")} value={leaveVehicleSelections[leave.id] ?? leave.vehicle_id ?? ""} onChange={(event) => setLeaveVehicleSelections((current) => ({ ...current, [leave.id]: event.target.value }))}>
              <option value="">{t("drivers.account.vehicleFromAssignmentHistory")}</option>{scopedVehicles.map((vehicle) => <option key={vehicle.id} value={vehicle.id}>{vehicle.vehicle_no}</option>)}
            </select>
            <div className="flex gap-2"><button type="button" disabled={busy} onClick={() => void reviewLeave(leave, "approved")} className="font-bold text-green-700">{t("drivers.account.approveLeave")}</button><button type="button" disabled={busy} onClick={() => void reviewLeave(leave, "rejected")} className="font-bold text-red-700">{t("drivers.account.rejectLeave")}</button></div>
          </div> : "—",
        ])}
      /> : <p className="mt-3 text-sm font-semibold text-slate-600">{t("drivers.account.leaveHistoryEmpty")}</p>)}
    </Card>}
    <Card><div className="flex flex-wrap items-end justify-between gap-3"><div><h2 className="text-xl font-black">{t("drivers.account.ledgerTitle")}</h2><p className="font-semibold text-slate-600">{t("drivers.account.ledgerDescription")}</p></div>

    <div className="flex flex-wrap gap-2"><VoiceTypingField fieldLabel={t("common.fromDate")} mode="date"><input className={fieldClass} type="date" value={fromDate} onChange={(event) => setFromDate(event.target.value)}/></VoiceTypingField><VoiceTypingField fieldLabel={t("common.toDate")} mode="date"><input className={fieldClass} type="date" value={toDate} onChange={(event) => setToDate(event.target.value)}/></VoiceTypingField><button onClick={() => { setFromDate(""); setToDate(""); }} className="rounded-lg border px-4 font-bold">{t("common.actions.reset")}</button><button onClick={printStatement} className="rounded-lg bg-blue-600 px-4 font-
    bold text-white">{t("common.actions.print")}</button></div>
    </div><Table headers={["date","type","earning","paymentNow","advanceUsed","vehicle","description","runningBalance","status"].map((key) => t(`drivers.account.${key}`))} rows={ledger.map((row) => [row.date,t(`drivers.account.types.${row.type}`),money(row.earning),money(row.payment),money(row.adjustment),row.vehicle,row.description,money(row.running),statusLabel(row.status,t)])}/></Card>
    <Card><h2 className="text-xl font-black">{t("drivers.account.earningHistory")}</h2><Table headers={["salaryDate","salaryMonth","vehicle","grossExpense","totalSettled","remaining","status","voucherStatus"].map((key) => t(`drivers.account.${key}`))} rows={filteredEarnings.map((earning) => { const voucherId = linkMap.get(earning.id), voucher = voucherId ? voucherMap.get(voucherId) : null; return [earning.salary_date,earning.salary_month.slice(0,7),vehicleMap.get(earning.vehicle_id) ?? "-",money(numberValue(earning.gross_expense)),money(numberValue(earning.advance_adjusted)+numberValue(earning.paid_amount)),money(numberValue(earning.remaining_amount)),statusLabel(earning.payment_status,t),voucher ? `${t("drivers.account.attached")} — ${voucher.expense_no ?? voucher.id} (${voucher.expense_date ?? "-"})` : t("drivers.account.notAttached")]; })}/></Card>
    <Card><h2 className="text-xl font-black">{t("drivers.account.paymentHistory")}</h2><Table headers={["paymentDate","paymentNow","advanceUsed","paymentMethod","referenceNo","remarks","status","actions"].map((key) => t(`drivers.account.${key}`))} rows={filteredPayments.map((payment) => [payment.payment_date,money(numberValue(payment.payment_now)),money(numberValue(payment.advance_used)),t(`drivers.account.paymentMethods.${payment.payment_method ?? "Cash"}`),payment.reference_no ?? "-",payment.remarks ?? "-",statusLabel(payment.settlement_status,t),<div key={payment.id} className="flex gap-3"><button onClick={() => printPaymentReceipt(payment)} className="font-bold text-slate-700">{t("common.actions.print")}</button><button onClick={() => editPayment(payment)} className="font-bold text-blue-700">{t("common.actions.edit")}</button><button disabled={busy} onClick={() => void deletePayment(payment)} className="font-bold text-red-700">{t("common.actions.delete")}</button></div>])}/><p className="mt-3 text-xs font-semibold text-slate-500">{t("drivers.account.allocationsInfo")}: {allocations.filter((allocation) => driverEarnings.some((earning) => earning.id === allocation.driver_earning_id)).length}</p></Card>
  </div>;
}

function Label({ text, children }: { text: string; children: React.ReactNode }) { return <label className="font-bold"><span className="mb-1 block">{text}</span>{children}</label>; }
function Info({ label, value }: { label: string; value: string }) { return <div className="rounded-xl border border-blue-100 bg-blue-50 p-3"><p className="text-xs font-bold text-slate-600">{label}</p><p className="mt-1 font-black">{value}</p></div>; }
function Summary({ label, value, tone = "blue" }: { label: string; value: number; tone?: "blue" | "red" | "green" }) { const colors = tone === "red" ? "text-red-700" : tone === "green" ? "text-green-700" : "text-blue-700"; return <Card><p className="font-bold text-slate-600">{label}</p><p className={`mt-2 text-2xl font-black ${colors}`}>{money(value)}</p></Card>; }
function Table({ headers, rows }: { headers: string[]; rows: React.ReactNode[][] }) { return <div className="mt-4 overflow-x-auto"><table className="w-full min-w-[950px] text-sm"><thead className="bg-blue-600 text-white"><tr>{headers.map((header) => <th key={header} className="p-3 text-start">{header}</th>)}</tr></thead><tbody>{rows.map((row, rowIndex) => <tr key={rowIndex} className="border-b border-slate-200">{row.map((cell, cellIndex) => <td key={cellIndex} className="p-3">{cell}</td>)}</tr>)}</tbody></table></div>; }
