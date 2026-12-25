import type { BiltyLocationDraft, BiltyLocationSide, BiltyRow } from "./types";

function relation<T>(value: T | T[] | null | undefined): T | null {
  return Array.isArray(value) ? value[0] ?? null : value ?? null;
}

function savedStops(bilty: BiltyRow, side: BiltyLocationSide) {
  return (bilty.location_stops ?? [])
    .filter((stop) => stop.location_side === side)
    .sort((left, right) => left.sequence_no - right.sequence_no);
}

export function restoreBiltyLocationDrafts(
  bilty: BiltyRow,
  side: BiltyLocationSide,
): BiltyLocationDraft[] {
  const persisted = savedStops(bilty, side);
  if (persisted.length > 0) {
    return persisted.map((stop) => {
      const location = relation(stop.location);
      return {
        clientId: `${side}-${stop.sequence_no}-${stop.location_id}`,
        locationId: stop.location_id,
        search: location?.name ?? "",
      };
    });
  }

  const legacyLocation = relation(side === "from" ? bilty.from_location : bilty.to_location);
  const legacyId = side === "from" ? bilty.from_location_id : bilty.to_location_id;
  const legacyName = side === "from" ? bilty.from_city : bilty.to_city;
  return [{
    clientId: `${side}-legacy-${bilty.id}`,
    locationId: legacyId ?? "",
    search: legacyLocation?.name ?? legacyName ?? "",
  }];
}

export function biltyLocationNames(
  bilty: BiltyRow,
  side: BiltyLocationSide,
): string[] {
  const persistedNames = savedStops(bilty, side)
    .map((stop) => relation(stop.location)?.name?.trim() ?? "")
    .filter(Boolean);
  if (persistedNames.length > 0) return persistedNames;

  const legacyLocation = relation(side === "from" ? bilty.from_location : bilty.to_location);
  const legacyName = legacyLocation?.name?.trim()
    || (side === "from" ? bilty.from_city : bilty.to_city)?.trim()
    || "";
  return legacyName ? [legacyName] : [];
}

export function formatBiltyLocationNames(names: readonly string[]): string {
  return names.map((name) => name.trim()).filter(Boolean).join(" → ");
}

export type BiltyLocationValidation = "required" | "empty-row" | "duplicate" | null;

export function validateBiltyLocationDrafts(
  locations: readonly BiltyLocationDraft[],
): BiltyLocationValidation {
  if (locations.length === 0) return "required";
  if (locations.some((location) => !location.locationId || !location.search.trim())) return "empty-row";
  const ids = locations.map((location) => location.locationId);
  return new Set(ids).size === ids.length ? null : "duplicate";
}

export function biltyLocationIds(locations: readonly BiltyLocationDraft[]): string[] {
  return locations.map((location) => location.locationId);
}

export function addBiltyLocationDraft(
  locations: readonly BiltyLocationDraft[],
  side: BiltyLocationSide,
  clientId: string,
): BiltyLocationDraft[] {
  return [...locations, { clientId: `${side}-${clientId}`, locationId: "", search: "" }];
}

export function removeBiltyLocationDraft(
  locations: readonly BiltyLocationDraft[],
  clientId: string,
): BiltyLocationDraft[] {
  if (locations.length <= 1) return [...locations];
  return locations.filter((location) => location.clientId !== clientId);
}
