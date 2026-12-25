"use client";

import { useEffect, useRef, useState } from "react";
import { useLanguage } from "@/contexts/LanguageContext";
import VoiceTypingField from "@/components/shared/VoiceTypingField";
import {
  correctOtherAddaBiltyDueDate,
  listOtherAddaBiltyDueDateCorrections,
  mapOtherAddaError,
} from "./api";
import type {
  CorrectOtherAddaBiltyDueDateInput,
  OtherAddaBiltyDueDateCorrection,
} from "./types";

type Props = {
  addaId: string;
  bookingId: string;
  bookingNo: string;
  otherAddaId: string;
  otherAddaName: string;
  obligationTransactionId: string;
  transactionDate: string;
  currentDueDate: string | null;
  onClose: () => void;
  onSaved: (dueDate: string) => Promise<void>;
};
type Attempt = { payload: CorrectOtherAddaBiltyDueDateInput; unresolved: boolean };

const input = "mt-2 w-full rounded-lg border border-slate-300 bg-white px-4 py-3 font-medium text-slate-950 focus:border-blue-600 focus:outline-none focus:ring-2 focus:ring-blue-100 disabled:bg-slate-100";
const secondary = "rounded-lg border border-blue-200 bg-white px-4 py-2.5 font-bold text-blue-800 hover:bg-blue-50 disabled:cursor-not-allowed disabled:opacity-50";
const pageSize = 25;

function displayDate(value: string | null): string {
  if (!value) return "No due date recorded";
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  if (!match) return value;
  return new Date(Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3])))
    .toLocaleDateString("en-PK", { day: "2-digit", month: "short", year: "numeric", timeZone: "UTC" });
}

export default function OtherAddaBiltyDueDateCorrectionModal({
  addaId, bookingId, bookingNo, otherAddaId, otherAddaName, obligationTransactionId,
  transactionDate, currentDueDate, onClose, onSaved,
}: Props) {
  const { dir } = useLanguage();
  const [newDate, setNewDate] = useState(currentDueDate ?? "");
  const [reason, setReason] = useState("");
  const [reviewing, setReviewing] = useState(false);
  const [attempt, setAttempt] = useState<Attempt | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [history, setHistory] = useState<OtherAddaBiltyDueDateCorrection[]>([]);
  const [historyOffset, setHistoryOffset] = useState(0);
  const [historyHasMore, setHistoryHasMore] = useState(false);
  const [historyLoading, setHistoryLoading] = useState(true);
  const [historyError, setHistoryError] = useState("");
  const requestRef = useRef(0);
  const submittingRef = useRef(false);
  const locked = attempt?.unresolved === true;

  async function loadHistory(offset: number, append: boolean) {
    const request = ++requestRef.current;
    setHistoryLoading(true);
    setHistoryError("");
    try {
      const rows = await listOtherAddaBiltyDueDateCorrections({
        adda_id: addaId,
        obligation_transaction_ids: [obligationTransactionId],
        offset,
        limit: pageSize,
      });
      if (request !== requestRef.current) return;
      if (rows.some((row) => row.adda_id !== addaId || row.booking_id !== bookingId
        || row.other_adda_id !== otherAddaId || row.obligation_transaction_id !== obligationTransactionId)) {
        throw new Error("Due-date correction history scope mismatch.");
      }
      setHistory((current) => append ? [...current, ...rows] : rows);
      setHistoryOffset(offset + rows.length);
      setHistoryHasMore(rows.length === pageSize);
    } catch (failure) {
      if (request === requestRef.current) setHistoryError(mapOtherAddaError(failure).message);
    } finally {
      if (request === requestRef.current) setHistoryLoading(false);
    }
  }

  useEffect(() => {
    const timer = window.setTimeout(() => { void loadHistory(0, false); }, 0);
    return () => { window.clearTimeout(timer); requestRef.current += 1; };
    // Target identity is fixed for this keyed modal instance.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [addaId, bookingId, obligationTransactionId, otherAddaId]);

  function review() {
    setError("");
    if (!newDate) { setError("Corrected due date is required."); return; }
    if (newDate < transactionDate) { setError("Corrected due date cannot be earlier than the obligation date."); return; }
    if (newDate === currentDueDate) { setError("Choose a due date that differs from the current due date."); return; }
    if (!reason.trim()) { setError("Correction reason is required."); return; }
    if (reason.trim().length > 2000) { setError("Correction reason must be 2,000 characters or fewer."); return; }
    setReviewing(true);
  }

  async function submit() {
    if (submittingRef.current) return;
    submittingRef.current = true;
    setBusy(true);
    setError("");
    let current = attempt;
    try {
      if (!current) {
        current = {
          payload: {
            booking_id: bookingId,
            new_due_date: newDate,
            reason: reason.trim(),
            request_id: globalThis.crypto.randomUUID(),
          },
          unresolved: false,
        };
        setAttempt(current);
      }
      await correctOtherAddaBiltyDueDate(current.payload);
      await onSaved(current.payload.new_due_date);
      onClose();
    } catch (failure) {
      const mapped = mapOtherAddaError(failure);
      if (mapped.reason === "unknown" || mapped.reason === "invalid_response") {
        if (current) setAttempt({ ...current, unresolved: true });
        setError("The correction result is uncertain. Keep these details unchanged and retry the same correction; the request ID is retained safely.");
      } else {
        setAttempt(null);
        setError(mapped.message);
      }
    } finally {
      submittingRef.current = false;
      setBusy(false);
    }
  }

  return <div dir={dir} className="fixed inset-0 z-[80] flex items-center justify-center p-3 sm:p-5">
    <button type="button" aria-label="Close due date correction" disabled={busy || locked}
      onClick={onClose} className="absolute inset-0 bg-slate-950/55 disabled:cursor-not-allowed" />
    <section role="dialog" aria-modal="true" aria-labelledby="other-adda-due-correction-title"
      className="relative max-h-[94vh] w-full max-w-2xl overflow-y-auto rounded-2xl border border-blue-100 bg-white p-5 text-slate-950 shadow-2xl sm:p-7">
      <div className="flex items-start justify-between gap-4">
        <div><h2 id="other-adda-due-correction-title" className="text-2xl font-extrabold">Correct Due Date</h2>
          <p className="mt-2 font-medium text-slate-700">This records an auditable due-date correction. It does not change the obligation identity, amount, payments, allocations, or Cashbook.</p></div>
        <button type="button" disabled={busy || locked} onClick={onClose} aria-label="Close" className={secondary}>×</button>
      </div>

      <dl className="mt-5 grid gap-3 rounded-xl border border-blue-100 bg-blue-50/60 p-4 sm:grid-cols-2">
        <div><dt className="font-bold text-blue-900">Bilty</dt><dd className="mt-1 font-extrabold">{bookingNo}</dd></div>
        <div><dt className="font-bold text-blue-900">Other Adda obligation</dt><dd className="mt-1 font-extrabold">{otherAddaName}</dd></div>
        <div><dt className="font-bold text-blue-900">Current due date</dt><dd dir="ltr" className="mt-1 font-extrabold">{displayDate(currentDueDate)}</dd></div>
        <div><dt className="font-bold text-blue-900">Obligation reference</dt><dd dir="ltr" className="mt-1 break-all text-sm">{obligationTransactionId}</dd></div>
      </dl>

      {error && <p role="alert" className="mt-4 rounded-xl border border-red-200 bg-red-50 p-4 font-semibold text-red-800">{error}</p>}
      {locked && <p role="status" className="mt-4 rounded-xl border border-amber-300 bg-amber-50 p-4 font-semibold text-amber-950">The request outcome is uncertain. Retry uses the same correction request.</p>}

      {!reviewing ? <form onSubmit={(event) => { event.preventDefault(); review(); }} className="mt-5 space-y-4">
        <VoiceTypingField fieldLabel="Corrected Due Date *" mode="date"><label className="block font-bold">Corrected Due Date *
          <input type="date" required min={transactionDate} value={newDate} disabled={busy || locked}
            onChange={(event) => setNewDate(event.target.value)} className={input} /></label></VoiceTypingField>
        <label className="block font-bold">Correction reason *
          <VoiceTypingField fieldLabel="Correction reason" value={reason} onValueChange={setReason} contextKey={bookingId}>
            <textarea required maxLength={2000} rows={4} value={reason} disabled={busy || locked}
              onChange={(event) => setReason(event.target.value)} placeholder="Explain why the due date was entered incorrectly."
              className={input} />
          </VoiceTypingField>
        </label>
        <div className="flex justify-end"><button type="submit" disabled={busy || locked} className="rounded-lg bg-blue-700 px-5 py-2.5 font-bold text-white hover:bg-blue-800 disabled:cursor-not-allowed disabled:opacity-60">Review Correction</button></div>
      </form> : <section aria-label="Correction confirmation" className="mt-5 rounded-xl border border-amber-200 bg-amber-50 p-4">
        <h3 className="text-lg font-extrabold text-amber-950">Confirm due-date correction</h3>
        <p className="mt-2 font-semibold">Bilty {bookingNo} · {otherAddaName}</p>
        <p dir="ltr" className="mt-2 font-bold">{displayDate(currentDueDate)} → {displayDate(newDate)}</p>
        <p className="mt-2 whitespace-pre-wrap"><span className="font-bold">Reason: </span>{reason.trim()}</p>
        <p className="mt-3 text-sm font-semibold text-amber-950">Only the effective due-date metadata and its audit record will change. The financial identity and all payment history remain unchanged.</p>
        <div className="mt-4 flex flex-wrap justify-end gap-3">
          <button type="button" disabled={busy || locked} onClick={() => setReviewing(false)} className={secondary}>Back</button>
          <button type="button" disabled={busy} onClick={() => void submit()} className="rounded-lg bg-blue-700 px-5 py-2.5 font-bold text-white hover:bg-blue-800 disabled:cursor-not-allowed disabled:opacity-60">{busy ? "Saving…" : locked ? "Retry Same Correction" : "Confirm & Save Correction"}</button>
        </div>
      </section>}

      <section className="mt-7 border-t border-slate-200 pt-5" aria-label="Due date correction history">
        <h3 className="text-lg font-extrabold">Correction history</h3>
        {historyLoading && <p role="status" className="mt-3 font-semibold text-slate-600">Loading correction history…</p>}
        {historyError && <div role="alert" className="mt-3 rounded-lg border border-red-200 bg-red-50 p-3 font-semibold text-red-800">{historyError}<button type="button" className={`${secondary} ms-3`} onClick={() => void loadHistory(0, false)}>Retry</button></div>}
        {!historyLoading && !historyError && history.length === 0 && <p className="mt-3 text-sm font-medium text-slate-600">No previous due-date corrections.</p>}
        {history.length > 0 && <ol className="mt-3 space-y-3">{history.map((row) => <li key={row.id} className="rounded-lg border border-slate-200 bg-slate-50 p-3">
          <p dir="ltr" className="font-bold">{displayDate(row.previous_due_date)} → {displayDate(row.new_due_date)}</p>
          <p className="mt-1 whitespace-pre-wrap"><span className="font-bold">Reason: </span>{row.reason}</p>
          <p className="mt-1 text-xs font-medium text-slate-600">Corrected by account {row.corrected_by} · {new Date(row.corrected_at).toLocaleString("en-PK")}</p>
        </li>)}</ol>}
        {historyHasMore && <button type="button" disabled={historyLoading} onClick={() => void loadHistory(historyOffset, true)} className={`${secondary} mt-3`}>Load older corrections</button>}
      </section>
    </section>
  </div>;
}
