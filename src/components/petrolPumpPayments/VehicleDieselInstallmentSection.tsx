"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import type { FormEvent } from "react";
import { useLanguage } from "@/contexts/LanguageContext";
import { supabase } from "@/lib/supabase/client";
import { usePrintAddaName } from "@/lib/print/usePrintAddaName";
import {
  resolveInstallmentReceiptActorName,
  type InstallmentReceiptActorProfile,
} from "@/lib/print/installmentReceiptIdentity";

type PumpOption = { id: string; pumpName: string };
type PaymentHistoryItem = {
  payment_id: number;
  adda_id: string;
  petrol_pump_id: string;
  vehicle_id: string;
  vehicle_no: string;
  voucher_id: number;
  voucher_no: string | null;
  diesel_entry_id: number;
  payment_date: string;
  amount: number | string;
  payment_method: string;
  reference_no: string | null;
  remarks: string | null;
  created_by: string | null;
  created_by_name?: string | null;
  created_at: string | null;
};
type DieselEntryOption = {
  diesel_entry_id: number;
  petrol_pump_id: string;
  vehicle_id: string;
  vehicle_no: string;
  voucher_id: number;
  voucher_no: string | null;
  diesel_reference: string;
  entry_date: string;
  total_amount: number | string;
  legacy_paid_amount: number | string;
  allocated_paid_amount: number | string;
  effective_paid_amount: number | string;
  remaining_amount: number | string;
  payment_status: string;
  last_payment_date: string | null;
  payment_history: PaymentHistoryItem[] | null;
};

type Props = {
  addaId: string | null;
  pumps: PumpOption[];
  onSaved: () => Promise<void>;
};

async function fetchDieselOutstanding(
  pumpId: string,
  addaId: string,
  actorFallback: string,
): Promise<DieselEntryOption[]> {
  const loaded: DieselEntryOption[] = [];
  for (let offset = 0; ; offset += 1000) {
    const { data, error } = await supabase.rpc("get_petrol_pump_vehicle_diesel_statement", {
      p_petrol_pump_id: pumpId,
      p_adda_id: addaId,
    }).range(offset, offset + 999);
    if (error) throw error;
    const page = (data ?? []) as unknown as DieselEntryOption[];
    loaded.push(...page);
    if (page.length < 1000) break;
  }

  const actorIds = [...new Set(loaded.flatMap((entry) =>
    (entry.payment_history ?? []).map((payment) => payment.created_by).filter((id): id is string => Boolean(id))
  ))];
  const profileById = new Map<string, InstallmentReceiptActorProfile>();
  if (actorIds.length > 0) {
    // The authenticated client and existing profiles RLS policies decide which
    // creator names are visible; the client never supplies a display name.
    const { data: profiles, error } = await supabase
      .from("profiles")
      .select("id,full_name,role,adda_id")
      .in("id", actorIds);
    if (!error) {
      for (const profile of (profiles ?? []) as InstallmentReceiptActorProfile[]) {
        profileById.set(profile.id, profile);
      }
    }
  }

  return loaded.map((entry) => ({
    ...entry,
    payment_history: (entry.payment_history ?? []).map((payment) => ({
      ...payment,
      created_by_name: resolveInstallmentReceiptActorName(
        payment.created_by,
        addaId,
        payment.created_by ? profileById.get(payment.created_by) : null,
        actorFallback,
      ),
    })),
  }));
}

function numeric(value: number | string | null | undefined) {
  const parsed = Number(value ?? 0);
  return Number.isFinite(parsed) ? parsed : 0;
}

function money(value: number) {
  return `Rs. ${value.toLocaleString("en-PK", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
}

function karachiToday() {
  return new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Karachi" }).format(new Date());
}

function escapeHtml(value: unknown) {
  const entities: Record<string, string> = {
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  };
  return String(value ?? "").replace(/[&<>"']/g, (character) => entities[character] ?? character);
}

function printRows(title: string, rows: Array<[string, string]>, footer?: [string, string]) {
  const printWindow = window.open("", "_blank", "width=900,height=700");
  if (!printWindow) return false;
  const body = rows.map(([label, value]) =>
    `<tr><th>${escapeHtml(label)}</th><td>${escapeHtml(value)}</td></tr>`
  ).join("");
  const footerHtml = footer
    ? `<footer><span>${escapeHtml(footer[0])}</span> <strong>${escapeHtml(footer[1])}</strong></footer>`
    : "";
  printWindow.document.write(`<!doctype html><html><head><title>${escapeHtml(title)}</title><style>
    body{font:14px Arial,sans-serif;margin:32px;color:#111827}h1{font-size:22px}table{border-collapse:collapse;width:100%}th,td{border:1px solid #cbd5e1;padding:9px;text-align:start}th{width:32%;background:#f1f5f9}footer{margin-top:28px;padding-top:12px;border-top:1px solid #cbd5e1;text-align:center;color:#475569;font-size:12px}@media print{body{margin:16mm}}
  </style></head><body><h1>${escapeHtml(title)}</h1><table>${body}</table>${footerHtml}<script>window.onload=()=>window.print()</script></body></html>`);
  printWindow.document.close();
  return true;
}

export default function VehicleDieselInstallmentSection({ addaId, pumps, onSaved }: Props) {
  const { t, dir, language } = useLanguage();
  const activeAddaName = usePrintAddaName(addaId, language);
  const [pumpId, setPumpId] = useState("");
  const [vehicleId, setVehicleId] = useState("");
  const [entryId, setEntryId] = useState("");
  const [entries, setEntries] = useState<DieselEntryOption[]>([]);
  const [entriesScope, setEntriesScope] = useState("");
  const [completedScope, setCompletedScope] = useState("");
  const [loadError, setLoadError] = useState("");
  const [loadErrorScope, setLoadErrorScope] = useState("");
  const [paymentDate, setPaymentDate] = useState(karachiToday);
  const [dateFrom, setDateFrom] = useState("");
  const [dateTo, setDateTo] = useState("");
  const [amount, setAmount] = useState("");
  const [method, setMethod] = useState("Cash");
  const [reference, setReference] = useState("");
  const [remarks, setRemarks] = useState("");
  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState("");
  const [retryConflict, setRetryConflict] = useState(false);
  const requestSequence = useRef(0);
  const requestIdRef = useRef<string | null>(null);
  const saveInProgress = useRef(false);

  const loadEntries = async (requestedPumpId: string, requestedAddaId: string): Promise<boolean> => {
    const requestId = ++requestSequence.current;
    const requestedScope = `${requestedAddaId}:${requestedPumpId}`;
    try {
      const loaded = await fetchDieselOutstanding(
        requestedPumpId,
        requestedAddaId,
        t("petrolPumpPayments.vehicleDiesel.authorizedUser"),
      );
      if (requestSequence.current !== requestId) return false;
      setEntries(loaded);
      setEntriesScope(requestedScope);
      setLoadError("");
      setLoadErrorScope("");
      setCompletedScope(requestedScope);
    } catch {
      if (requestSequence.current === requestId) {
        setEntries([]);
        setLoadError(t("petrolPumpPayments.vehicleDiesel.loadFailed"));
        setLoadErrorScope(requestedScope);
        setCompletedScope(requestedScope);
      }
      return false;
    }
    return requestSequence.current === requestId;
  };

  useEffect(() => {
    const requestId = ++requestSequence.current;
    requestIdRef.current = null;
    if (!pumpId || !addaId) return () => { requestSequence.current += 1; };
    const requestedScope = `${addaId}:${pumpId}`;
    let active = true;
    void fetchDieselOutstanding(pumpId, addaId, t("petrolPumpPayments.vehicleDiesel.authorizedUser")).then((loaded) => {
      if (!active || requestSequence.current !== requestId) return;
      setEntries(loaded);
      setEntriesScope(requestedScope);
      setLoadError("");
      setLoadErrorScope("");
      setCompletedScope(requestedScope);
    }).catch(() => {
      if (!active || requestSequence.current !== requestId) return;
      setEntries([]);
      setLoadError(t("petrolPumpPayments.vehicleDiesel.loadFailed"));
      setLoadErrorScope(requestedScope);
      setCompletedScope(requestedScope);
    });
    return () => {
      active = false;
      requestSequence.current += 1;
    };
    // The request is scoped to this tenant/pump and stale responses are discarded.
  }, [addaId, pumpId, t]);

  const activeScope = addaId && pumpId ? `${addaId}:${pumpId}` : "";
  const activeEntries = useMemo(
    () => entriesScope === activeScope ? entries : [],
    [activeScope, entries, entriesScope]
  );
  const isLoading = Boolean(activeScope) && completedScope !== activeScope;
  const outstandingEntries = useMemo(
    () => activeEntries.filter((entry) => numeric(entry.remaining_amount) > 0),
    [activeEntries]
  );
  const vehicleOptions = useMemo(() => {
    const totals = new Map<string, {
      vehicleNo: string;
      total: number;
      paid: number;
      remaining: number;
      outstandingEntries: number;
      lastPaymentDate: string | null;
    }>();
    for (const entry of activeEntries) {
      const current = totals.get(entry.vehicle_id) ?? {
        vehicleNo: entry.vehicle_no,
        total: 0,
        paid: 0,
        remaining: 0,
        outstandingEntries: 0,
        lastPaymentDate: null,
      };
      current.total += numeric(entry.total_amount);
      current.paid += numeric(entry.effective_paid_amount);
      current.remaining += numeric(entry.remaining_amount);
      if (numeric(entry.remaining_amount) > 0) current.outstandingEntries += 1;
      if (entry.last_payment_date && (!current.lastPaymentDate || entry.last_payment_date > current.lastPaymentDate)) {
        current.lastPaymentDate = entry.last_payment_date;
      }
      totals.set(entry.vehicle_id, current);
    }
    return [...totals.entries()].map(([id, value]) => ({ id, ...value }))
      .sort((left, right) => left.vehicleNo.localeCompare(right.vehicleNo));
  }, [activeEntries]);
  const vehicleEntries = useMemo(
    () => activeEntries.filter((entry) => entry.vehicle_id === vehicleId),
    [activeEntries, vehicleId]
  );
  const selectedEntry = vehicleEntries.find((entry) => String(entry.diesel_entry_id) === entryId) ?? null;
  const statementEntries = useMemo(() => vehicleEntries.filter((entry) =>
    (!dateFrom || entry.entry_date >= dateFrom) && (!dateTo || entry.entry_date <= dateTo)
  ), [dateFrom, dateTo, vehicleEntries]);
  const selectedHistory = useMemo(() => (selectedEntry?.payment_history ?? []).filter((payment) =>
    (!dateFrom || payment.payment_date >= dateFrom) && (!dateTo || payment.payment_date <= dateTo)
  ), [dateFrom, dateTo, selectedEntry]);
  const pumpOutstanding = outstandingEntries.reduce((sum, entry) => sum + numeric(entry.remaining_amount), 0);
  const dateRangeInvalid = Boolean(dateFrom && dateTo && dateFrom > dateTo);
  const enteredAmount = amount.trim() ? Number(amount) : 0;
  const amountValid = Number.isFinite(enteredAmount)
    && enteredAmount > 0
    && Math.abs(enteredAmount * 100 - Math.round(enteredAmount * 100)) < 0.000001
    && Boolean(selectedEntry)
    && enteredAmount <= numeric(selectedEntry?.remaining_amount);

  async function handleSave(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (saveInProgress.current || !addaId || !pumpId || !selectedEntry || !amountValid || !paymentDate) return;
    saveInProgress.current = true;
    setSaving(true);
    setSaveError("");
    setRetryConflict(false);
    const requestStorageKey = `ut.petrol-pump-diesel-installment.${addaId}.${selectedEntry.diesel_entry_id}`;
    if (!requestIdRef.current) {
      try { requestIdRef.current = window.sessionStorage.getItem(requestStorageKey); } catch { requestIdRef.current = null; }
      requestIdRef.current ??= window.crypto.randomUUID();
      try { window.sessionStorage.setItem(requestStorageKey, requestIdRef.current); } catch { /* keep in-memory retry key */ }
    }
    try {
      const { data, error } = await supabase.rpc("create_petrol_pump_diesel_installment_payment", {
        p_request_id: requestIdRef.current,
        p_petrol_pump_id: pumpId,
        p_adda_id: addaId,
        p_diesel_entry_id: selectedEntry.diesel_entry_id,
        p_payment_date: paymentDate,
        p_amount: enteredAmount,
        p_payment_method: method,
        p_reference_no: reference.trim() || null,
        p_remarks: remarks.trim() || null,
      });
      if (error) {
        const message = error.message ?? "";
        const key = message.includes("EXCEEDS_OUTSTANDING") ? "exceedsOutstanding"
          : message.includes("ALLOCATION_STATE_DRIFT") ? "allocationDrift"
            : message.includes("WOULD_REASSIGN_HISTORICAL_FIFO") ? "historicalFifoProtected"
            : message.includes("ADDA_MISMATCH") || error.code === "42501" ? "accessDenied"
              : message.includes("REQUEST_REUSED") ? "retryConflict"
                : "saveFailed";
        throw new Error(t(`petrolPumpPayments.vehicleDiesel.errors.${key}`));
      }
      const savedResult = data as { payment_id?: number | string; diesel_entry_id?: number | string } | null;
      if (!savedResult || Number(savedResult.diesel_entry_id) !== selectedEntry.diesel_entry_id
        || !Number.isSafeInteger(Number(savedResult.payment_id)) || Number(savedResult.payment_id) <= 0) {
        throw new Error(t("petrolPumpPayments.vehicleDiesel.errors.saveFailed"));
      }
      requestIdRef.current = null;
      try { window.sessionStorage.removeItem(requestStorageKey); } catch { /* server confirmed the request */ }
      setAmount("");
      setReference("");
      setRemarks("");
      await Promise.all([loadEntries(pumpId, addaId), onSaved()]);
    } catch (error) {
      const message = error instanceof Error ? error.message : t("petrolPumpPayments.vehicleDiesel.errors.saveFailed");
      setSaveError(message);
      setRetryConflict(message === t("petrolPumpPayments.vehicleDiesel.errors.retryConflict"));
    } finally {
      saveInProgress.current = false;
      setSaving(false);
    }
  }

  return (
    <section dir={dir} className="rounded-2xl border border-emerald-200 bg-white p-4 shadow-sm sm:p-6">
      <div>
        <h2 className="text-xl font-black text-slate-950">{t("petrolPumpPayments.vehicleDiesel.title")}</h2>
        <p className="mt-1 text-sm text-slate-600">{t("petrolPumpPayments.vehicleDiesel.description")}</p>
      </div>

      <div className="mt-4 grid gap-4 md:grid-cols-3">
        <label className="text-sm font-bold text-slate-800">
          {t("petrolPumpPayments.fields.pump")}
          <select value={pumpId} onChange={(event) => { setPumpId(event.target.value); setVehicleId(""); setEntryId(""); setAmount(""); requestIdRef.current = null; }} className="mt-1 w-full rounded-lg border border-slate-300 bg-white p-3">
            <option value="">{t("petrolPumpPayments.vehicleDiesel.selectPump")}</option>
            {pumps.map((pump) => <option key={pump.id} value={pump.id}>{pump.pumpName}</option>)}
          </select>
        </label>
        <label className="text-sm font-bold text-slate-800">
          {t("petrolPumpPayments.vehicleDiesel.vehicle")}
          <select value={vehicleId} onChange={(event) => { setVehicleId(event.target.value); setEntryId(""); setAmount(""); }} disabled={isLoading || vehicleOptions.length === 0} className="mt-1 w-full rounded-lg border border-slate-300 bg-white p-3 disabled:bg-slate-100">
            <option value="">{t("petrolPumpPayments.vehicleDiesel.selectVehicle")}</option>
            {vehicleOptions.map((vehicle) => <option key={vehicle.id} value={vehicle.id}>{vehicle.vehicleNo} · {money(vehicle.remaining)} · {vehicle.outstandingEntries}</option>)}
          </select>
        </label>
        <label className="text-sm font-bold text-slate-800">
          {t("petrolPumpPayments.vehicleDiesel.entry")}
          <select value={entryId} onChange={(event) => { setEntryId(event.target.value); setAmount(""); requestIdRef.current = null; }} disabled={!vehicleId || isLoading} className="mt-1 w-full rounded-lg border border-slate-300 bg-white p-3 disabled:bg-slate-100">
            <option value="">{t("petrolPumpPayments.vehicleDiesel.selectEntry")}</option>
            {vehicleEntries.filter((entry) => numeric(entry.remaining_amount) > 0).map((entry) => (
              <option key={entry.diesel_entry_id} value={String(entry.diesel_entry_id)}>
                {`${entry.vehicle_no} · ${t("petrolPumpPayments.vehicleDiesel.voucher")}: ${entry.voucher_no ?? "—"} · ${entry.diesel_reference} · ${entry.entry_date} · ${t("petrolPumpPayments.vehicleDiesel.total")}: ${money(numeric(entry.total_amount))} · ${t("petrolPumpPayments.vehicleDiesel.paid")}: ${money(numeric(entry.effective_paid_amount))} · ${t("petrolPumpPayments.vehicleDiesel.remaining")}: ${money(numeric(entry.remaining_amount))}`}
              </option>
            ))}
          </select>
        </label>
      </div>

      {pumpId && !isLoading && !loadError && (
        <p className="mt-3 rounded-lg bg-emerald-50 p-3 text-sm font-bold text-emerald-900">
          {t("petrolPumpPayments.vehicleDiesel.pumpOutstanding")}: {money(pumpOutstanding)}
        </p>
      )}
      {isLoading && <p className="mt-3 text-sm font-semibold text-slate-600">{t("petrolPumpPayments.vehicleDiesel.loading")}</p>}
      {loadError && loadErrorScope === activeScope && !isLoading && <p role="alert" className="mt-3 rounded-lg bg-red-50 p-3 text-sm font-bold text-red-800">{loadError}</p>}
      {pumpId && !isLoading && !loadError && vehicleOptions.length === 0 && (
        <p className="mt-3 rounded-lg bg-slate-50 p-3 text-sm font-semibold text-slate-600">{t("petrolPumpPayments.vehicleDiesel.noOutstanding")}</p>
      )}

      {pumpId && !isLoading && !loadError && vehicleOptions.length > 0 && (
        <div className="mt-5 overflow-x-auto">
          <div className="mb-2 flex flex-wrap items-center justify-between gap-2">
            <h3 className="font-black text-slate-900">{t("petrolPumpPayments.vehicleDiesel.dashboard")}</h3>
            <p className="text-sm font-bold text-emerald-900">{t("petrolPumpPayments.vehicleDiesel.pumpOutstanding")}: {money(pumpOutstanding)}</p>
          </div>
          <table className="w-full min-w-[850px] border-collapse text-sm">
            <thead><tr className="bg-slate-100 text-left">
              <th className="p-2">{t("petrolPumpPayments.vehicleDiesel.vehicle")}</th>
              <th className="p-2">{t("petrolPumpPayments.vehicleDiesel.total")}</th>
              <th className="p-2">{t("petrolPumpPayments.vehicleDiesel.paid")}</th>
              <th className="p-2">{t("petrolPumpPayments.vehicleDiesel.remaining")}</th>
              <th className="p-2">{t("petrolPumpPayments.vehicleDiesel.outstandingEntryCount")}</th>
              <th className="p-2">{t("petrolPumpPayments.vehicleDiesel.lastPaymentDate")}</th>
            </tr></thead>
            <tbody>
              {vehicleOptions.map((vehicle) => (
                <tr key={vehicle.id} className="border-b border-slate-200">
                  <td className="p-2"><button type="button" onClick={() => { setVehicleId(vehicle.id); setEntryId(""); setAmount(""); requestIdRef.current = null; }} className="font-black text-emerald-800 underline-offset-2 hover:underline">{vehicle.vehicleNo}</button></td>
                  <td className="p-2">{money(vehicle.total)}</td>
                  <td className="p-2">{money(vehicle.paid)}</td>
                  <td className="p-2 font-black">{money(vehicle.remaining)}</td>
                  <td className="p-2">{vehicle.outstandingEntries}</td>
                  <td className="p-2" dir="ltr">{vehicle.lastPaymentDate ?? "—"}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {vehicleId && !isLoading && !loadError && (
        <div className="mt-5 flex flex-wrap items-end gap-3 rounded-xl bg-slate-50 p-3">
          <div className="min-w-[190px] flex-1">
            <h3 className="font-black text-slate-900">{t("petrolPumpPayments.vehicleDiesel.statement")}: {vehicleOptions.find((vehicle) => vehicle.id === vehicleId)?.vehicleNo}</h3>
            <p className="text-xs text-slate-600">{t("petrolPumpPayments.vehicleDiesel.dateFilterHelp")}</p>
          </div>
          <label className="text-xs font-bold text-slate-700">{t("petrolPumpPayments.vehicleDiesel.dateFrom")}
            <input type="date" value={dateFrom} onChange={(event) => setDateFrom(event.target.value)} className="mt-1 block rounded-lg border border-slate-300 bg-white p-2" />
          </label>
          <label className="text-xs font-bold text-slate-700">{t("petrolPumpPayments.vehicleDiesel.dateTo")}
            <input type="date" value={dateTo} onChange={(event) => setDateTo(event.target.value)} className="mt-1 block rounded-lg border border-slate-300 bg-white p-2" />
          </label>
          <button type="button" disabled={dateRangeInvalid} onClick={() => {
            const vehicle = vehicleOptions.find((item) => item.id === vehicleId);
            if (!vehicle) return;
            const rows: Array<[string, string]> = [
              [t("petrolPumpPayments.vehicleDiesel.pump"), pumps.find((pump) => pump.id === pumpId)?.pumpName ?? "—"],
              [t("petrolPumpPayments.vehicleDiesel.vehicle"), vehicle.vehicleNo],
              [t("petrolPumpPayments.vehicleDiesel.dateFrom"), dateFrom || "—"],
              [t("petrolPumpPayments.vehicleDiesel.dateTo"), dateTo || "—"],
              ...statementEntries.flatMap((entry) => [
                [`${t("petrolPumpPayments.vehicleDiesel.voucher")} ${entry.voucher_no ?? "—"} · ${entry.diesel_reference}`, `${entry.entry_date} | ${t("petrolPumpPayments.vehicleDiesel.total")}: ${money(numeric(entry.total_amount))} | ${t("petrolPumpPayments.vehicleDiesel.legacyPaid")}: ${money(numeric(entry.legacy_paid_amount))} | ${t("petrolPumpPayments.vehicleDiesel.allocatedPaid")}: ${money(numeric(entry.allocated_paid_amount))} | ${t("petrolPumpPayments.vehicleDiesel.remaining")}: ${money(numeric(entry.remaining_amount))}`],
                ...((entry.payment_history ?? []).filter((payment) => (!dateFrom || payment.payment_date >= dateFrom) && (!dateTo || payment.payment_date <= dateTo)).map((payment) => [
                  `${t("petrolPumpPayments.vehicleDiesel.installment")} ${payment.payment_id} · ${payment.payment_date}`,
                  `${money(numeric(payment.amount))} · ${payment.payment_method} · ${payment.reference_no ?? "—"}`,
                ] as [string, string])),
              ] as [string, string][]),
            ];
            printRows(t("petrolPumpPayments.vehicleDiesel.statement"), rows);
          }} className="rounded-lg border border-emerald-700 px-4 py-2 text-sm font-bold text-emerald-900 disabled:opacity-50">{t("petrolPumpPayments.vehicleDiesel.printStatement")}</button>
          {dateRangeInvalid && <p role="alert" className="basis-full text-sm font-bold text-red-700">{t("petrolPumpPayments.vehicleDiesel.invalidDateRange")}</p>}
        </div>
      )}

      {vehicleId && !isLoading && !loadError && (
        <div className="mt-4 overflow-x-auto">
          <h3 className="mb-2 font-black text-slate-900">{t("petrolPumpPayments.vehicleDiesel.entries")}</h3>
          <table className="w-full min-w-[900px] border-collapse text-sm">
            <thead><tr className="bg-slate-100 text-left">
              <th className="p-2">{t("petrolPumpPayments.vehicleDiesel.voucher")}</th>
              <th className="p-2">{t("petrolPumpPayments.vehicleDiesel.reference")}</th>
              <th className="p-2">{t("petrolPumpPayments.vehicleDiesel.date")}</th>
              <th className="p-2">{t("petrolPumpPayments.vehicleDiesel.total")}</th>
              <th className="p-2">{t("petrolPumpPayments.vehicleDiesel.legacyPaid")}</th>
              <th className="p-2">{t("petrolPumpPayments.vehicleDiesel.allocatedPaid")}</th>
              <th className="p-2">{t("petrolPumpPayments.vehicleDiesel.remaining")}</th>
            </tr></thead>
            <tbody>
              {statementEntries.map((entry) => (
                <tr key={entry.diesel_entry_id} className="border-b border-slate-200">
                  <td className="p-2">{entry.voucher_no ?? "—"}</td><td className="p-2">{entry.diesel_reference}</td><td className="p-2" dir="ltr">{entry.entry_date}</td>
                  <td className="p-2">{money(numeric(entry.total_amount))}</td><td className="p-2">{money(numeric(entry.legacy_paid_amount))}</td>
                  <td className="p-2">{money(numeric(entry.allocated_paid_amount))}</td><td className="p-2 font-black">{money(numeric(entry.remaining_amount))}</td>
                  <td className="p-2"><button type="button" onClick={() => { setEntryId(String(entry.diesel_entry_id)); setAmount(""); requestIdRef.current = null; }} className="font-bold text-emerald-800 underline">{t("petrolPumpPayments.vehicleDiesel.viewEntry")}</button></td>
                </tr>
              ))}
              {statementEntries.length === 0 && <tr><td colSpan={8} className="p-3 text-center text-slate-500">{t("petrolPumpPayments.vehicleDiesel.noEntriesInRange")}</td></tr>}
            </tbody>
          </table>
        </div>
      )}

      {selectedEntry && (
        <>
          <dl className="mt-4 grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
            {[
              [t("petrolPumpPayments.vehicleDiesel.voucher"), selectedEntry.voucher_no ?? "—"],
              [t("petrolPumpPayments.vehicleDiesel.vehicle"), selectedEntry.vehicle_no],
              [t("petrolPumpPayments.vehicleDiesel.reference"), selectedEntry.diesel_reference],
              [t("petrolPumpPayments.vehicleDiesel.total"), money(numeric(selectedEntry.total_amount))],
              [t("petrolPumpPayments.vehicleDiesel.legacyPaid"), money(numeric(selectedEntry.legacy_paid_amount))],
              [t("petrolPumpPayments.vehicleDiesel.allocatedPaid"), money(numeric(selectedEntry.allocated_paid_amount))],
              [t("petrolPumpPayments.vehicleDiesel.paid"), money(numeric(selectedEntry.effective_paid_amount))],
              [t("petrolPumpPayments.vehicleDiesel.remaining"), money(numeric(selectedEntry.remaining_amount))],
              [t("petrolPumpPayments.vehicleDiesel.date"), selectedEntry.entry_date],
              [t("petrolPumpPayments.vehicleDiesel.lastPaymentDate"), selectedEntry.last_payment_date ?? "—"],
            ].map(([label, value]) => (
              <div key={label} className="rounded-lg border border-slate-200 bg-slate-50 p-3">
                <dt className="text-xs font-bold text-slate-600">{label}</dt>
                <dd className="mt-1 font-black text-slate-950">{value}</dd>
              </div>
            ))}
          </dl>

          {numeric(selectedEntry.remaining_amount) > 0 ? <form onSubmit={(event) => void handleSave(event)} className="mt-5 grid gap-4 sm:grid-cols-2 xl:grid-cols-3">
            <label className="text-sm font-bold text-slate-800">
              {t("petrolPumpPayments.vehicleDiesel.amount")}
              <input type="number" min="0.01" max={numeric(selectedEntry.remaining_amount)} step="0.01" value={amount} onChange={(event) => setAmount(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 p-3" />
            </label>
            <label className="text-sm font-bold text-slate-800">
              {t("petrolPumpPayments.fields.paymentDate")}
              <input type="date" value={paymentDate} onChange={(event) => setPaymentDate(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 p-3" />
            </label>
            <label className="text-sm font-bold text-slate-800">
              {t("petrolPumpPayments.fields.paymentMethod")}
              <select value={method} onChange={(event) => setMethod(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 bg-white p-3">
                <option value="Cash">{t("petrolPumpPayments.paymentMethods.cash")}</option>
                <option value="Bank">{t("petrolPumpPayments.paymentMethods.bank")}</option>
                <option value="Cheque">{t("petrolPumpPayments.paymentMethods.cheque")}</option>
                <option value="Online Transfer">{t("petrolPumpPayments.paymentMethods.onlineTransfer")}</option>
              </select>
            </label>
            <label className="text-sm font-bold text-slate-800">
              {t("petrolPumpPayments.fields.reference")}
              <input value={reference} onChange={(event) => setReference(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 p-3" />
            </label>
            <label className="text-sm font-bold text-slate-800 sm:col-span-2">
              {t("petrolPumpPayments.fields.remarks")}
              <input value={remarks} onChange={(event) => setRemarks(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 p-3" />
            </label>
            {saveError && <p role="alert" className="sm:col-span-2 xl:col-span-3 rounded-lg bg-red-50 p-3 text-sm font-bold text-red-800">{saveError}</p>}
            {retryConflict && <button type="button" disabled={isLoading || saving} onClick={async () => {
              if (!window.confirm(t("petrolPumpPayments.vehicleDiesel.confirmRefreshRetry"))) return;
              const refreshed = await loadEntries(pumpId, addaId!);
              if (!refreshed) return;
              try { window.sessionStorage.removeItem(`ut.petrol-pump-diesel-installment.${addaId}.${selectedEntry.diesel_entry_id}`); } catch { /* keep UI usable if storage is unavailable */ }
              requestIdRef.current = null;
              setRetryConflict(false);
              setSaveError("");
              setAmount("");
            }} className="rounded-lg border border-amber-700 px-4 py-3 text-sm font-bold text-amber-900 disabled:opacity-50">
              {t("petrolPumpPayments.vehicleDiesel.refreshHistoryForRetry")}
            </button>}
            <button type="submit" disabled={saving || isLoading || !amountValid || !paymentDate} className="rounded-lg bg-emerald-700 px-5 py-3 font-black text-white hover:bg-emerald-800 disabled:cursor-not-allowed disabled:opacity-60">
              {saving ? t("petrolPumpPayments.vehicleDiesel.saving") : t("petrolPumpPayments.vehicleDiesel.save")}
            </button>
          </form> : <p className="mt-4 rounded-lg bg-emerald-50 p-3 text-sm font-black text-emerald-900">{t("petrolPumpPayments.vehicleDiesel.fullyPaid")}</p>}

          <div className="mt-6 overflow-x-auto">
            <h3 className="mb-2 font-black text-slate-900">{t("petrolPumpPayments.vehicleDiesel.history")}</h3>
            <table className="w-full min-w-[760px] border-collapse text-sm">
              <thead><tr className="bg-slate-100 text-left"><th className="p-2">{t("petrolPumpPayments.fields.paymentDate")}</th><th className="p-2">{t("petrolPumpPayments.vehicleDiesel.amount")}</th><th className="p-2">{t("petrolPumpPayments.fields.paymentMethod")}</th><th className="p-2">{t("petrolPumpPayments.fields.reference")}</th><th className="p-2">{t("petrolPumpPayments.fields.remarks")}</th><th className="p-2">{t("petrolPumpPayments.vehicleDiesel.actor")}</th><th className="p-2">{t("petrolPumpPayments.vehicleDiesel.createdAt")}</th><th className="p-2">{t("petrolPumpPayments.vehicleDiesel.receipt")}</th></tr></thead>
              <tbody>
                {selectedHistory.map((payment) => (
                  <tr key={payment.payment_id} className="border-b border-slate-200"><td className="p-2" dir="ltr">{payment.payment_date}</td><td className="p-2 font-bold">{money(numeric(payment.amount))}</td><td className="p-2">{payment.payment_method}</td><td className="p-2">{payment.reference_no || "—"}</td><td className="p-2">{payment.remarks || "—"}</td><td className="p-2">{payment.created_by_name || t("petrolPumpPayments.vehicleDiesel.authorizedUser")}</td><td className="p-2" dir="ltr">{payment.created_at ?? "—"}</td><td className="p-2"><button type="button" onClick={() => printRows(t("petrolPumpPayments.vehicleDiesel.receiptTitle"), [
                    [t("petrolPumpPayments.vehicleDiesel.pump"), pumps.find((pump) => pump.id === pumpId)?.pumpName ?? "—"],
                    [t("petrolPumpPayments.vehicleDiesel.vehicle"), payment.vehicle_no],
                    [t("petrolPumpPayments.vehicleDiesel.voucher"), payment.voucher_no ?? "—"],
                    [t("petrolPumpPayments.vehicleDiesel.entry"), `#${payment.diesel_entry_id}`],
                    [t("petrolPumpPayments.vehicleDiesel.reference"), selectedEntry.diesel_reference],
                    [t("petrolPumpPayments.vehicleDiesel.date"), selectedEntry.entry_date],
                    [t("petrolPumpPayments.vehicleDiesel.total"), money(numeric(selectedEntry.total_amount))],
                    [t("petrolPumpPayments.vehicleDiesel.legacyPaid"), money(numeric(selectedEntry.legacy_paid_amount))],
                    [t("petrolPumpPayments.vehicleDiesel.allocatedPaid"), money(numeric(selectedEntry.allocated_paid_amount))],
                    [t("petrolPumpPayments.vehicleDiesel.remaining"), money(numeric(selectedEntry.remaining_amount))],
                    [t("petrolPumpPayments.fields.paymentDate"), payment.payment_date],
                    [t("petrolPumpPayments.vehicleDiesel.amount"), money(numeric(payment.amount))],
                    [t("petrolPumpPayments.fields.paymentMethod"), payment.payment_method],
                    [t("petrolPumpPayments.fields.reference"), payment.reference_no ?? "—"],
                    [t("petrolPumpPayments.fields.remarks"), payment.remarks ?? "—"],
                    [t("petrolPumpPayments.vehicleDiesel.actor"), payment.created_by_name || t("petrolPumpPayments.vehicleDiesel.authorizedUser")],
                    [t("petrolPumpPayments.vehicleDiesel.createdAt"), payment.created_at ?? "—"],
                  ], [t("petrolPumpPayments.vehicleDiesel.poweredBy"), activeAddaName])} className="font-bold text-emerald-800 underline">{t("petrolPumpPayments.vehicleDiesel.printReceipt")}</button></td></tr>
                ))}
                {selectedHistory.length === 0 && <tr><td colSpan={8} className="p-3 text-center text-slate-500">{t("petrolPumpPayments.vehicleDiesel.noHistory")}</td></tr>}
              </tbody>
            </table>
            {selectedHistory.length > 0 && <p className="mt-2 text-xs text-slate-600">{t("petrolPumpPayments.vehicleDiesel.receiptNote")}</p>}
          </div>
        </>
      )}
    </section>
  );
}
