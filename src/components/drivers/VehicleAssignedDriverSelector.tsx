"use client";

import { useLanguage } from "@/contexts/LanguageContext";

type DriverOption = { id: string; name: string };

type VehicleAssignedDriverSelectorProps = {
  drivers: DriverOption[];
  selectedIds: string[];
  assignedIds: string[];
  onChange: (driverIds: string[]) => void;
  disabled?: boolean;
  loading?: boolean;
  error?: string;
  required?: boolean;
};

export default function VehicleAssignedDriverSelector({
  drivers,
  selectedIds,
  assignedIds,
  onChange,
  disabled = false,
  loading = false,
  error = "",
  required = false,
}: VehicleAssignedDriverSelectorProps) {
  const { t, dir } = useLanguage();
  const selected = new Set(selectedIds);
  const assigned = new Set(assignedIds);

  return (
    <fieldset dir={dir} disabled={disabled || loading} className="rounded-lg border border-slate-300 bg-white p-3 disabled:opacity-70">
      <legend className="px-1 text-sm font-bold text-slate-900">
        {t("drivers.assignment.vehicleDriverSelection")}
        {required ? " *" : ""}
      </legend>
      <p className="mb-3 text-xs font-medium text-slate-600">
        {t("drivers.assignment.vehicleDriverSelectionHelp")}
      </p>
      {loading ? (
        <p className="text-sm font-semibold text-slate-600">{t("common.loading")}</p>
      ) : null}
      {error ? <p role="alert" className="mb-2 text-sm font-bold text-red-700">{error}</p> : null}
      {!loading && drivers.length === 0 ? (
        <p className="text-sm font-semibold text-slate-600">{t("drivers.assignment.noSameAddaDrivers")}</p>
      ) : null}
      {!loading && assigned.size === 0 && drivers.length > 0 ? (
        <p className="mb-2 text-sm font-semibold text-amber-800">{t("drivers.assignment.noCurrentVehicleDrivers")}</p>
      ) : null}
      {drivers.length > 0 ? (
        <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
          {drivers.map((driver) => {
            const checked = selected.has(driver.id);
            const currentAssignment = assigned.has(driver.id);
            return (
              <label key={driver.id} className={`flex min-h-11 cursor-pointer items-center gap-2 rounded-md border px-3 py-2 text-sm font-semibold ${checked ? "border-blue-500 bg-blue-50 text-blue-950" : "border-slate-200 text-slate-800"}`}>
                <input
                  type="checkbox"
                  checked={checked}
                  onChange={(event) => {
                    const next = event.currentTarget.checked
                      ? [...selectedIds, driver.id]
                      : selectedIds.filter((id) => id !== driver.id);
                    onChange(Array.from(new Set(next)));
                  }}
                  className="h-4 w-4 accent-blue-700"
                />
                <span className="min-w-0 flex-1">{driver.name}</span>
                {currentAssignment ? (
                  <span className="rounded-full bg-emerald-100 px-2 py-0.5 text-[10px] font-bold text-emerald-800">
                    {t("drivers.assignment.currentVehicleAssignment")}
                  </span>
                ) : null}
              </label>
            );
          })}
        </div>
      ) : null}
      {selectedIds.length > 0 ? (
        <p className="mt-3 text-sm font-bold text-slate-800">
          {t("drivers.assignment.selectedDrivers")}: {drivers.filter((driver) => selected.has(driver.id)).map((driver) => driver.name).join(", ")}
        </p>
      ) : null}
      {required && selectedIds.length === 0 ? (
        <p className="mt-2 text-xs font-semibold text-amber-800">{t("drivers.assignment.selectAtLeastOneDriver")}</p>
      ) : null}
    </fieldset>
  );
}
