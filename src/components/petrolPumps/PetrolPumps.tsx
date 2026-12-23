"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import PetrolPumpForm from "@/components/petrolPumps/PetrolPumpForm";
import PetrolPumpCards from "@/components/petrolPumps/PetrolPumpCards";
import PetrolPumpTable from "@/components/petrolPumps/PetrolPumpTable";
import { supabase } from "@/lib/supabase/client";
import { useLanguage } from "@/contexts/LanguageContext";
import ModulePageHeading from "@/components/shared/ModulePageHeading";
import { subscribeToManualDieselPaymentCorrections } from "@/lib/expenses/manualDieselPaymentCorrectionEvents";
import {
  canManagePetrolPumpForAdda,
  isCurrentPetrolPumpRequest,
  resolvePetrolPumpTenantScope,
} from "@/components/petrolPumps/tenantScope";

export type PetrolPumpDieselEntry = {
  id: number;
  petrolPumpId: string;
  entryDate: string;
  vehicleNo: string;
  loadingNo: string;
  slipNo: string;
  liters: number;
  rate: number;
  totalAmount: number;
  paidAmount: number;
  remainingAmount: number;
  paymentStatus: string;
};

export type PetrolPumpRow = {
  id: string;
  addaId: string | null;
  addaName: string;
  pumpName: string;
  ownerName: string;
  phone: string;
  address: string;
  openingBalance: number;
  totalDiesel: number;
  totalPaid: number;
  currentBalance: number;
  createdAt: string;
  dieselEntries: PetrolPumpDieselEntry[];
};

export type PetrolPumpSummary = {
  totalPumps: number;
  totalOpeningBalance: number;
  totalDiesel: number;
  totalPaid: number;
  totalOutstanding: number;
};

export type PetrolPumpFilterValues = {
  search: string;
};

type PetrolPumpDatabaseRow = {
  id: string;
  adda_id: string | null;
  pump_name: string | null;
  owner_name: string | null;
  phone: string | null;
  address: string | null;
  opening_balance: number | string | null;
  created_at: string | null;
};

type AddaOption = { id: string; name: string };
type ProfileContext = {
  role: string;
  adda_id: string | null;
  is_active: boolean;
};

type PetrolPumpPaymentDatabaseRow = {
  id: number;
  petrol_pump_id: string | null;
  amount: number | string | null;
};

type VehicleRelation = {
  vehicle_no: string | null;
};

type LoadingRelation = {
  loading_no: string | null;
};

type RelatedRecord<T> = T | T[] | null;

type DieselEntryDatabaseRow = {
  id: number;
  petrol_pump_id: string | null;
  entry_date: string | null;
  vehicle_id: string | null;
  loading_id: number | null;
  slip_no: string | null;
  liters: number | string | null;
  rate: number | string | null;
  total_amount: number | string | null;
  paid_amount: number | string | null;
  remaining_amount: number | string | null;
  payment_status: string | null;
  vehicles?: RelatedRecord<VehicleRelation>;
  loadings?: RelatedRecord<LoadingRelation>;
};

const defaultSearch = "";

export function formatAmount(value: number) {
  return `Rs. ${Number(value || 0).toLocaleString("en-PK", {
    maximumFractionDigits: 0,
  })}`;
}

function toNumber(value: number | string | null | undefined) {
  const numericValue = Number(value ?? 0);
  return Number.isFinite(numericValue) ? numericValue : 0;
}

function getSingleRelation<T>(relation: RelatedRecord<T>): T | null {
  if (Array.isArray(relation)) return relation[0] ?? null;
  return relation ?? null;
}

export default function PetrolPumps() {
  const { t, dir } = useLanguage();
  const [profileRole, setProfileRole] = useState<string | null>(null);
  const [ownAddaId, setOwnAddaId] = useState<string | null>(null);
  const [selectedAddaId, setSelectedAddaId] = useState<string | null>(null);
  const [addas, setAddas] = useState<AddaOption[]>([]);
  const [profileReady, setProfileReady] = useState(false);
  const [profileActive, setProfileActive] = useState(false);
  const [pumpName, setPumpName] = useState("");
  const [ownerName, setOwnerName] = useState("");
  const [phone, setPhone] = useState("");
  const [address, setAddress] = useState("");
  const [openingBalance, setOpeningBalance] = useState("");

  const [pumps, setPumps] = useState<PetrolPumpDatabaseRow[]>([]);
  const [dieselEntries, setDieselEntries] = useState<
    PetrolPumpDieselEntry[]
  >([]);
  const [payments, setPayments] = useState<PetrolPumpPaymentDatabaseRow[]>([]);
  const [search, setSearch] = useState(defaultSearch);
  const [editingId, setEditingId] = useState<string | null>(null);
  const [isLoading, setIsLoading] = useState(true);
  const [isSaving, setIsSaving] = useState(false);
  const [isDeleting, setIsDeleting] = useState(false);
  const [errorMessage, setErrorMessage] = useState("");
  const saveInProgressRef = useRef(false);
  const deleteInProgressRef = useRef(false);
  const dataRequestRef = useRef(0);

  const scope = useMemo(
    () => resolvePetrolPumpTenantScope({
      profileReady,
      profileActive,
      role: profileRole,
      ownAddaId,
      selectedAddaId,
    }),
    [ownAddaId, profileActive, profileReady, profileRole, selectedAddaId]
  );
  const canManageCurrentAdda = scope.canManage && Boolean(scope.filterAddaId);

  useEffect(() => {
    let active = true;
    void (async () => {
      dataRequestRef.current += 1;
      setProfileReady(false);
      setProfileActive(false);
      setProfileRole(null);
      setOwnAddaId(null);
      setSelectedAddaId(null);
      setAddas([]);
      setErrorMessage("");
      setPumps([]);
      setDieselEntries([]);
      setPayments([]);
      setIsLoading(true);
      const { data: authData, error: authError } = await supabase.auth.getUser();
      if (authError || !authData.user) {
        if (active) {
          setErrorMessage(t("petrolPumps.messages.loadFailed"));
          setProfileReady(true);
        }
        return;
      }

      const { data: profile, error: profileError } = await supabase
        .from("profiles")
        .select("role,adda_id,is_active")
        .eq("id", authData.user.id)
        .maybeSingle();
      if (!active) return;
      if (profileError || !profile?.is_active) {
        setErrorMessage(t("petrolPumps.messages.loadFailed"));
        setProfileReady(true);
        return;
      }

      const profileContext = profile as ProfileContext;
      setProfileRole(profileContext.role);
      setProfileActive(true);
      setOwnAddaId(profileContext.adda_id ? String(profileContext.adda_id) : null);

      if (profileContext.role === "super_admin") {
        const { data: addaRows, error: addaError } = await supabase
          .from("addas")
          .select("id,name")
          .order("name", { ascending: true });
        if (!active) return;
        if (addaError) {
          setErrorMessage(t("petrolPumps.messages.loadFailed"));
        } else {
          setAddas((addaRows ?? []).map((row) => ({
            id: String(row.id),
            name: row.name ?? String(row.id),
          })));
        }
      } else {
        setAddas([]);
      }
      setProfileReady(true);
    })();
    return () => { active = false; };
  }, [t]);

  const loadPetrolPumps = useCallback(async () => {
    const requestId = ++dataRequestRef.current;
    setIsLoading(true);
    setErrorMessage("");
    setPumps([]);
    setDieselEntries([]);
    setPayments([]);

    if (!scope.allowed) {
      setErrorMessage(t("petrolPumps.messages.loadFailed"));
      setIsLoading(false);
      return;
    }

    let pumpQuery = supabase
      .from("petrol_pumps")
      .select(
        "id, adda_id, pump_name, owner_name, phone, address, opening_balance, created_at"
      );
    if (scope.filterAddaId) pumpQuery = pumpQuery.eq("adda_id", scope.filterAddaId);
    const { data, error } = await pumpQuery.order("pump_name", { ascending: true });

    if (error) {
      console.error("Failed to load petrol pumps:", error);
      if (isCurrentPetrolPumpRequest(requestId, dataRequestRef.current)) {
        setErrorMessage(t("petrolPumps.messages.loadFailed"));
        setIsLoading(false);
      }
      return;
    }

    const pumpRows = (data ?? []) as PetrolPumpDatabaseRow[];
    const pumpIds = pumpRows.map((pump) => pump.id);
    const dieselRows: DieselEntryDatabaseRow[] = [];
    const paymentRows: PetrolPumpPaymentDatabaseRow[] = [];

    if (pumpIds.length > 0) {
      for (let offset = 0; ; offset += 1000) {
        const dieselResult = await supabase
          .from("diesel_entries")
          .select(`
        id,
        petrol_pump_id,
        entry_date,
        vehicle_id,
        loading_id,
        slip_no,
        liters,
        rate,
        total_amount,
        paid_amount,
        remaining_amount,
        payment_status,
        vehicles(vehicle_no),
        loadings(loading_no)
          `)
          .in("petrol_pump_id", pumpIds)
          .order("entry_date", { ascending: false })
          .order("id", { ascending: false })
          .range(offset, offset + 999);
        if (dieselResult.error) {
          console.error("Failed to load petrol pump diesel entries:", dieselResult.error);
          if (isCurrentPetrolPumpRequest(requestId, dataRequestRef.current)) {
            setErrorMessage(t("petrolPumps.messages.loadFailed"));
            setIsLoading(false);
          }
          return;
        }
        const page = (dieselResult.data ?? []) as DieselEntryDatabaseRow[];
        dieselRows.push(...page);
        if (page.length < 1000) break;
      }

      for (let offset = 0; ; offset += 1000) {
        const paymentResult = await supabase
          .from("petrol_pump_payments")
          .select("id, petrol_pump_id, amount")
          .in("petrol_pump_id", pumpIds)
          .order("id", { ascending: true })
          .range(offset, offset + 999);
        if (paymentResult.error) {
          console.error("Failed to load petrol pump payments:", paymentResult.error);
          if (isCurrentPetrolPumpRequest(requestId, dataRequestRef.current)) {
            setErrorMessage(t("petrolPumps.messages.loadFailed"));
            setIsLoading(false);
          }
          return;
        }
        const page = (paymentResult.data ?? []) as PetrolPumpPaymentDatabaseRow[];
        paymentRows.push(...page);
        if (page.length < 1000) break;
      }
    }

    if (!isCurrentPetrolPumpRequest(requestId, dataRequestRef.current)) return;
    setPumps(pumpRows);
    setDieselEntries(
      dieselRows.map((entry) => {
        const vehicle = getSingleRelation(entry.vehicles ?? null);
        const loading = getSingleRelation(entry.loadings ?? null);

        return {
          id: entry.id,
          petrolPumpId: entry.petrol_pump_id ?? "",
          entryDate: entry.entry_date ?? "",
          vehicleNo: vehicle?.vehicle_no ?? "-",
          loadingNo: loading?.loading_no ?? "-",
          slipNo: entry.slip_no ?? "-",
          liters: toNumber(entry.liters),
          rate: toNumber(entry.rate),
          totalAmount: toNumber(entry.total_amount),
          paidAmount: toNumber(entry.paid_amount),
          remainingAmount: toNumber(entry.remaining_amount),
          paymentStatus: entry.payment_status ?? "Unpaid",
        };
      })
    );
    setPayments(paymentRows);
    setIsLoading(false);
  }, [scope, t]);

  useEffect(() => {
    // Initial loading intentionally clears old rows and refreshes the remote
    // tenant-scoped data after the Adda context changes.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    void loadPetrolPumps();
    return () => { dataRequestRef.current += 1; };
  }, [loadPetrolPumps]);

  useEffect(() => subscribeToManualDieselPaymentCorrections(() => {
    void loadPetrolPumps();
  }), [loadPetrolPumps]);

  function resetForm() {
    setPumpName("");
    setOwnerName("");
    setPhone("");
    setAddress("");
    setOpeningBalance("");
    setEditingId(null);
  }

  function validateForm() {
    if (!canManageCurrentAdda || !scope.filterAddaId) {
      alert(t("petrolPumps.tenant.selectAddaPrompt"));
      return false;
    }
    if (!pumpName.trim()) {
      alert(t("petrolPumps.validation.pumpRequired"));
      return false;
    }

    const openingValue = Number(openingBalance || 0);
    if (!Number.isFinite(openingValue) || openingValue < 0) {
      alert(t("petrolPumps.validation.openingNonNegative"));
      return false;
    }

    return true;
  }

  async function handleSave() {
    if (saveInProgressRef.current) return;
    if (!validateForm()) return;

    saveInProgressRef.current = true;
    setIsSaving(true);

    const payload = {
      pump_name: pumpName.trim(),
      owner_name: ownerName.trim(),
      phone: phone.trim(),
      address: address.trim(),
      opening_balance: Number(openingBalance || 0),
    };

    try {
      // Diagnostic only: verify the live authenticated session against the same
      // database permission function used by the petrol_pumps INSERT policy.
      const { data: authData, error: authError } = await supabase.auth.getUser();
      const actorId = authData.user?.id ?? null;

      const { data: permission, error: permissionError } = await supabase.rpc(
        "ut_can_manage_petrol_pump_adda",
        { p_adda_id: scope.filterAddaId }
      );

      let liveProfile: ProfileContext | null = null;
      let liveProfileError: string | null = null;
      if (actorId) {
        const { data: profile, error } = await supabase
          .from("profiles")
          .select("role,adda_id,is_active")
          .eq("id", actorId)
          .maybeSingle();
        liveProfile = profile as ProfileContext | null;
        liveProfileError = error?.message ?? null;
      }

      console.info("PETROL PUMP SAVE DIAGNOSTIC", {
        actorId,
        authError: authError?.message ?? null,
        profile: liveProfile,
        profileError: liveProfileError,
        scopeRole: scope.role,
        scopeAddaId: scope.filterAddaId,
        permission,
        permissionError: permissionError?.message ?? null,
        editingId,
      });

      if (authError || !actorId || permissionError || permission !== true) {
        console.error("Petrol pump permission precheck failed", {
          authError,
          actorId,
          permission,
          permissionError,
          scopeAddaId: scope.filterAddaId,
        });
        alert("Petrol Pump permission check failed. Please share the Console error with support.");
        return;
      }

      // INSERT intentionally does not request a returned row. The INSERT
      // policy authorizes creation; asking PostgREST to return the new row
      // also invokes the separate SELECT policy and can reject the response.
      const result = editingId
        ? await supabase
            .from("petrol_pumps")
            .update(payload)
            .eq("id", editingId)
            .eq("adda_id", scope.filterAddaId)
            .select("id")
            .maybeSingle()
        : await supabase
            .from("petrol_pumps")
            .insert({ ...payload, adda_id: scope.filterAddaId });

      if (result.error || (Boolean(editingId) && !result.data)) {
        console.error("Failed to save petrol pump:", result.error);
        alert(t("petrolPumps.messages.saveFailed"));
        return;
      }

      alert(
        editingId
          ? t("petrolPumps.messages.updated")
          : t("petrolPumps.messages.saved")
      );

      resetForm();
      await loadPetrolPumps();
    } catch (error) {
      console.error("Failed to save petrol pump:", error);
      alert(t("petrolPumps.messages.saveFailed"));
    } finally {
      saveInProgressRef.current = false;
      setIsSaving(false);
    }
  }

  function handleEdit(row: PetrolPumpRow) {
    if (!canManagePetrolPumpForAdda(scope, row.addaId)) return;
    setEditingId(row.id);
    setPumpName(row.pumpName);
    setOwnerName(row.ownerName === "-" ? "" : row.ownerName);
    setPhone(row.phone === "-" ? "" : row.phone);
    setAddress(row.address === "-" ? "" : row.address);
    setOpeningBalance(String(row.openingBalance));
  }

  async function handleDelete(row: PetrolPumpRow) {
    if (!canManagePetrolPumpForAdda(scope, row.addaId)) return;
    if (deleteInProgressRef.current) return;

    if (row.dieselEntries.length > 0) {
      alert(
        t("petrolPumps.messages.deleteLinked")
      );
      return;
    }

    if (payments.some((payment) => payment.petrol_pump_id === row.id)) {
      alert(t("petrolPumps.messages.deletePaymentLinked"));
      return;
    }

    const confirmed = window.confirm(`${t("petrolPumps.messages.deleteConfirm")} ${row.pumpName}?`);

    if (!confirmed) return;

    deleteInProgressRef.current = true;
    setIsDeleting(true);

    try {
      const { data, error } = await supabase
        .from("petrol_pumps")
        .delete()
        .eq("id", row.id)
        .eq("adda_id", row.addaId)
        .select("id")
        .maybeSingle();

      if (error || !data) {
        console.error("Failed to delete petrol pump:", error);
        alert(t("petrolPumps.messages.deleteFailed"));
        return;
      }

      if (editingId === row.id) resetForm();

      alert(t("petrolPumps.messages.deleted"));
      await loadPetrolPumps();
    } catch (error) {
      console.error("Failed to delete petrol pump:", error);
      alert(t("petrolPumps.messages.deleteFailed"));
    } finally {
      deleteInProgressRef.current = false;
      setIsDeleting(false);
    }
  }

  const rows = useMemo<PetrolPumpRow[]>(() => {
    const addaNames = new Map(addas.map((adda) => [adda.id, adda.name]));
    return pumps.map((pump) => {
      const linkedDiesel = dieselEntries.filter(
        (entry) => entry.petrolPumpId === pump.id
      );
      const linkedPayments = payments.filter(
        (payment) => payment.petrol_pump_id === pump.id
      );

      const opening = toNumber(pump.opening_balance);
      const totalDiesel = linkedDiesel.reduce(
        (total, entry) => total + entry.totalAmount,
        0
      );
      const manualPayments = linkedPayments.reduce(
        (total, payment) => total + toNumber(payment.amount),
        0
      );
      const currentBalance = opening + totalDiesel - manualPayments;

      return {
        id: pump.id,
        addaId: pump.adda_id,
        addaName: pump.adda_id ? addaNames.get(pump.adda_id) ?? pump.adda_id : t("petrolPumps.tenant.unassigned"),
        pumpName: pump.pump_name ?? "-",
        ownerName: pump.owner_name ?? "-",
        phone: pump.phone ?? "-",
        address: pump.address ?? "-",
        openingBalance: opening,
        totalDiesel,
        totalPaid: manualPayments,
        currentBalance,
        createdAt: pump.created_at ?? "",
        dieselEntries: linkedDiesel,
      };
    });
  }, [addas, dieselEntries, payments, pumps, t]);

  const filteredRows = useMemo(() => {
    const keyword = search.trim().toLowerCase();

    if (!keyword) return rows;

    return rows.filter((row) =>
      [row.pumpName, row.ownerName, row.phone, row.address]
        .join(" ")
        .toLowerCase()
        .includes(keyword)
    );
  }, [rows, search]);

  const summary = useMemo<PetrolPumpSummary>(() => {
    return filteredRows.reduce(
      (total, row) => ({
        totalPumps: total.totalPumps + 1,
        totalOpeningBalance:
          total.totalOpeningBalance + row.openingBalance,
        totalDiesel: total.totalDiesel + row.totalDiesel,
        totalPaid: total.totalPaid + row.totalPaid,
        totalOutstanding: total.totalOutstanding + row.currentBalance,
      }),
      {
        totalPumps: 0,
        totalOpeningBalance: 0,
        totalDiesel: 0,
        totalPaid: 0,
        totalOutstanding: 0,
      }
    );
  }, [filteredRows]);

  function selectAdda(nextAddaId: string) {
    dataRequestRef.current += 1;
    resetForm();
    setPumps([]);
    setDieselEntries([]);
    setPayments([]);
    setErrorMessage("");
    setIsLoading(true);
    setSelectedAddaId(nextAddaId || null);
  }

  return (
    <div dir={dir} className="ut-module-page space-y-6">
      <header className="rounded-2xl border border-slate-200 bg-white p-4 shadow-sm sm:p-5">
        <ModulePageHeading icon="diesel" accent="green" title={t("petrolPumps.title")} description={t("petrolPumps.description")} />
        {profileRole === "super_admin" && (
          <label className="mt-4 block max-w-xl text-sm font-bold text-slate-800">
            {t("petrolPumps.tenant.selectAdda")}
            <select
              value={selectedAddaId ?? ""}
              onChange={(event) => selectAdda(event.target.value)}
              className="mt-1 w-full rounded-lg border border-slate-300 bg-white p-3"
            >
              <option value="">{t("petrolPumps.tenant.allAddas")}</option>
              {addas.map((adda) => (
                <option key={adda.id} value={adda.id}>{adda.name}</option>
              ))}
            </select>
          </label>
        )}
        {profileRole === "super_admin" && !selectedAddaId && (
          <p className="mt-2 text-sm font-semibold text-slate-600">
            {t("petrolPumps.tenant.selectAddaPrompt")}
          </p>
        )}
      </header>

      {!isLoading && !errorMessage && scope.allowed && (
        <PetrolPumpCards summary={summary} />
      )}

      {canManageCurrentAdda && <PetrolPumpForm
        pumpName={pumpName}
        setPumpName={setPumpName}
        ownerName={ownerName}
        setOwnerName={setOwnerName}
        phone={phone}
        setPhone={setPhone}
        address={address}
        setAddress={setAddress}
        openingBalance={openingBalance}
        setOpeningBalance={setOpeningBalance}
        onSave={handleSave}
        isSaving={isSaving}
        isEditing={Boolean(editingId)}
        onCancelEdit={resetForm}
      />}

      <PetrolPumpTable
        rows={filteredRows}
        addaId={scope.filterAddaId}
        selectedAddaId={scope.filterAddaId}
        profileRole={profileRole}
        search={search}
        setSearch={setSearch}
        onEdit={handleEdit}
        onDelete={handleDelete}
        isDeleting={isDeleting}
        isLoading={isLoading}
        errorMessage={errorMessage}
      />
    </div>
  );
}
