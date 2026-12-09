"use client";

import { useMemo, useState } from "react";
import { useLanguage } from "@/contexts/LanguageContext";
import VoiceTypingField from "@/components/shared/VoiceTypingField";
import { supabase } from "@/lib/supabase/client";
import {
  availableDriverAssignmentActions,
  canManageDriverAvailability,
  validateDriverAssignmentAction,
  type DriverAssignmentAction,
  type DriverAssignmentRole,
} from "./assignmentActions";

type T = (key: string) => string;
type Driver = { id: string; adda_id: string; name: string };
type Vehicle = { id: string; adda_id: string; vehicle_no: string };
type Assignment = { driver_id: string; vehicle_id: string; start_date: string };
type LeaveStatus = { driver_id: string; on_leave_since: string; reason: string; remarks: string | null };
type Props = {
  drivers: Driver[];
  vehicles: Vehicle[];
  current: Map<string, Assignment>;
  leaveStatuses: LeaveStatus[];
  leaveFeatureAvailable: boolean;
  leaveStatusError: boolean;
  role: DriverAssignmentRole;
  selected: string;
  setSelected: (value: string) => void;
  busy: boolean;
  setBusy: (value: boolean) => void;
  reload: () => Promise<void>;
};

const input = "w-full rounded-lg border border-slate-300 bg-white px-3 py-2.5 font-semibold text-slate-900 outline-none focus:border-blue-500 focus:ring-2 focus:ring-blue-100 disabled:bg-slate-100";
const today = () => new Date().toISOString().slice(0, 10);

export default function DriverShiftPanel({
  drivers,
  vehicles,
  current,
  leaveStatuses,
  leaveFeatureAvailable,
  leaveStatusError,
  role,
  selected,
  setSelected,
  busy,
  setBusy,
  reload,
}: Props) {
  const { t } = useLanguage();
  const [vehicle, setVehicle] = useState("");
  const [date, setDate] = useState(today());
  const [reason, setReason] = useState("");
  const [remarks, setRemarks] = useState("");
  const [action, setAction] = useState<DriverAssignmentAction>("transfer");
  const driver = drivers.find((item) => item.id === selected);
  const active = current.get(selected);
  const activeVehicle = vehicles.find((item) => item.id === active?.vehicle_id);
  const leaveStatus = leaveStatuses.find((item) => item.driver_id === selected);
  const isOnLeave = Boolean(leaveStatus);
  const canManageAvailability = canManageDriverAvailability(role);
  const choices = vehicles.filter((item) => !driver || item.adda_id === driver.adda_id);
  const actions = useMemo(() => {
    if (leaveStatusError) return [];
    return availableDriverAssignmentActions(Boolean(active), isOnLeave, leaveFeatureAvailable, canManageAvailability);
  }, [active, canManageAvailability, isOnLeave, leaveFeatureAvailable, leaveStatusError]);
  const effectiveAction = actions.includes(action) ? action : actions[0] ?? "transfer";

  const save = async () => {
    const validation = validateDriverAssignmentAction({
      action: effectiveAction,
      driverSelected: Boolean(selected),
      currentVehicleId: active?.vehicle_id,
      selectedVehicleId: vehicle,
      effectiveDate: date,
      assignmentStartDate: active?.start_date,
      leaveStartDate: leaveStatus?.on_leave_since,
      reason,
      remarks,
      isOnLeave,
      leaveFeatureReady: leaveFeatureAvailable,
    });
    if (leaveStatusError) {
      alert(t("drivers.assignment.errors.statusUnavailable"));
      return;
    }
    if (effectiveAction !== "transfer" && !canManageAvailability) {
      alert(t("drivers.assignment.errors.permission"));
      return;
    }
    if (validation) {
      alert(t(`drivers.assignment.errors.${validation}`));
      return;
    }

    setBusy(true);
    try {
      if (effectiveAction === "transfer") {
        const result = await supabase.rpc("shift_driver_vehicle", {
          p_driver_id: selected,
          p_vehicle_id: vehicle,
          p_shift_date: date,
          p_shift_reason: reason.trim() || null,
          p_remarks: remarks.trim() || null,
        });
        if (result.error) {
          console.error("shift_driver_vehicle failed", { code: result.error.code, message: result.error.message });
          alert(rpcError(result.error, t));
          return;
        }
        alert(t(active ? "drivers.assignment.messages.shifted" : "drivers.assignment.messages.assigned"));
      } else {
        const rpcAction = effectiveAction === "remove" ? "remove" : effectiveAction === "leave" ? "on_leave" : "mark_available";
        const result = await supabase.rpc("manage_driver_assignment_action", {
          p_driver_id: selected,
          p_action: rpcAction,
          p_effective_date: date,
          p_reason: effectiveAction === "available" ? null : reason.trim(),
          p_remarks: effectiveAction === "available" ? null : remarks.trim() || null,
        });
        if (result.error) {
          console.error("manage_driver_assignment_action failed", { code: result.error.code, message: result.error.message });
          alert(rpcError(result.error, t));
          return;
        }
        alert(t(`drivers.assignment.messages.${effectiveAction === "remove" ? "removed" : effectiveAction === "leave" ? "onLeave" : "available"}`));
      }
      setVehicle("");
      setReason("");
      setRemarks("");
      await reload();
    } finally {
      setBusy(false);
    }
  };

  const actionLabel = (value: DriverAssignmentAction) =>
    t(`drivers.assignment.actions.${value === "transfer" ? "transfer" : value === "remove" ? "remove" : value === "leave" ? "leave" : "available"}`);

  return (
    <section className="rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
      <h2 className="text-xl font-black">{t(`drivers.assignment.actions.${effectiveAction}`)}</h2>
      {leaveStatusError && <p role="alert" className="mt-3 rounded-lg bg-red-50 p-3 font-semibold text-red-800">{t("drivers.assignment.errors.statusUnavailable")}</p>}
      {!leaveFeatureAvailable && !leaveStatusError && <p role="status" className="mt-3 rounded-lg bg-amber-50 p-3 font-semibold text-amber-900">{t("drivers.assignment.featureUnavailable")}</p>}
      <div className="mt-4 grid gap-4 md:grid-cols-2 xl:grid-cols-3">
        <label className="font-bold">
          {t("drivers.assignment.driver")}
          <select className={`${input} mt-1`} value={selected} disabled={busy} onChange={(event) => { setSelected(event.target.value); setAction("transfer"); setVehicle(""); setDate(today()); setReason(""); setRemarks(""); }}>
            <option value="">{t("drivers.assignment.selectDriver")}</option>
            {drivers.map((item) => (
              <option key={item.id} value={item.id}>
                {item.name}{leaveStatuses.some((status) => status.driver_id === item.id) ? ` — ${t("drivers.assignment.onLeave")}` : ""}
              </option>
            ))}
          </select>
        </label>
        <div className="rounded-lg border bg-blue-50 p-3">
          <p className="font-bold">{t("drivers.assignment.currentVehicle")}</p>
          <p className="text-lg font-black">{activeVehicle?.vehicle_no ?? t("drivers.assignment.unassigned")}</p>
          {active && <p>{t("drivers.assignment.startDate")}: <span dir="ltr">{active.start_date}</span></p>}
          {leaveStatus && <p className="mt-1 font-bold text-amber-900">{t("drivers.assignment.onLeaveSince")}: <span dir="ltr">{leaveStatus.on_leave_since}</span></p>}
        </div>
        {leaveFeatureAvailable && !leaveStatusError && (
          <label className="font-bold">
            {t("drivers.assignment.action")}
            <select className={`${input} mt-1`} value={effectiveAction} disabled={busy || !selected} onChange={(event) => setAction(event.target.value as DriverAssignmentAction)}>
              {actions.map((item) => <option key={item} value={item}>{actionLabel(item)}</option>)}
            </select>
          </label>
        )}
        {effectiveAction === "transfer" && (
          <label className="font-bold">
            {t(active ? "drivers.assignment.newVehicle" : "drivers.assignment.vehicle")}
            <select className={`${input} mt-1`} value={vehicle} disabled={busy || !selected || isOnLeave || leaveStatusError} onChange={(event) => setVehicle(event.target.value)}>
              <option value="">{t("drivers.assignment.selectVehicle")}</option>
              {choices.map((item) => <option key={item.id} value={item.id} disabled={item.id === active?.vehicle_id}>{item.vehicle_no}</option>)}
            </select>
          </label>
        )}
        {(effectiveAction === "transfer" || effectiveAction === "remove" || effectiveAction === "leave" || effectiveAction === "available") && (
          <VoiceTypingField fieldLabel={t(effectiveAction === "transfer" ? (active ? "drivers.assignment.shiftDate" : "drivers.assignment.effectiveDate") : effectiveAction === "available" ? "drivers.assignment.returnDate" : "drivers.assignment.actionDate")} mode="date">
            <label className="font-bold">
              {t(effectiveAction === "transfer" ? (active ? "drivers.assignment.shiftDate" : "drivers.assignment.effectiveDate") : effectiveAction === "available" ? "drivers.assignment.returnDate" : "drivers.assignment.actionDate")}
              <input className={`${input} mt-1`} type="date" value={date} disabled={busy} onChange={(event) => setDate(event.target.value)} />
            </label>
          </VoiceTypingField>
        )}
        {(effectiveAction === "transfer" || effectiveAction === "remove" || effectiveAction === "leave") && (
          <>
            <label className="font-bold">
              {t("drivers.assignment.reason")}{effectiveAction !== "transfer" ? " *" : ""}
              <VoiceTypingField fieldLabel={t("drivers.assignment.reason")} value={reason} onValueChange={setReason} contextKey={selected}>
                <input className={`${input} mt-1`} value={reason} disabled={busy} required={effectiveAction !== "transfer"} onChange={(event) => setReason(event.target.value)} />
              </VoiceTypingField>
            </label>
            <label className="font-bold">
              {t("drivers.assignment.remarks")}{effectiveAction !== "transfer" ? " *" : ""}
              <VoiceTypingField fieldLabel={t("drivers.assignment.remarks")} value={remarks} onValueChange={setRemarks} contextKey={selected}>
                <textarea className={`${input} mt-1`} value={remarks} disabled={busy} required={effectiveAction !== "transfer"} onChange={(event) => setRemarks(event.target.value)} />
              </VoiceTypingField>
            </label>
          </>
        )}
        {effectiveAction === "available" && leaveStatus && (
          <div className="rounded-lg border border-amber-200 bg-amber-50 p-3 font-semibold text-amber-950">
            {t("drivers.assignment.availableExplanation")}
          </div>
        )}
      </div>
      <button
        type="button"
        disabled={busy || !selected || leaveStatusError || actions.length === 0}
        onClick={() => void save()}
        className="mt-4 rounded-lg bg-blue-600 px-6 py-3 font-black text-white disabled:opacity-50"
      >
        {busy ? t("common.states.saving") : actionLabel(effectiveAction)}
      </button>
    </section>
  );
}

function rpcError(error: { code?: string | null; message?: string | null }, t: T): string {
  const message = (error.message ?? "").toLowerCase();
  if (message.includes("assignment period overlaps a driver leave period")) return t("drivers.assignment.errors.leavePeriodOverlap");
  if (message.includes("not on leave")) return t("drivers.assignment.errors.driverNotOnLeave");
  if (message.includes("on leave")) return t("drivers.assignment.errors.driverOnLeave");
  if (message.includes("return date is required")) return t("drivers.assignment.errors.returnDateRequired");
  if (message.includes("return date cannot be before")) return t("drivers.assignment.errors.invalidLeaveReturnDate");
  if (message.includes("no current vehicle assignment")) return t("drivers.assignment.errors.currentAssignmentRequired");
  if (message.includes("effective date, reason and remarks") || message.includes("reason and remarks are required")) return t("drivers.assignment.errors.reasonRequired");
  if (message.includes("action date") || message.includes("shift date") || error.code === "22007") return t("drivers.assignment.errors.invalidDate");
  if (error.code === "42501" || message.includes("role") || message.includes("authentication")) return t("drivers.assignment.errors.permission");
  if (error.code === "P0002" || message.includes("not found")) return t("drivers.assignment.errors.notFound");
  return t("drivers.assignment.errors.generic");
}
