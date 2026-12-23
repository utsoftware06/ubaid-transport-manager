export function uniqueDriverIds(driverIds: readonly string[]): string[] {
  const seen = new Set<string>();
  const result: string[] = [];
  for (const driverId of driverIds) {
    if (driverId && !seen.has(driverId)) {
      seen.add(driverId);
      result.push(driverId);
    }
  }
  return result;
}

export function initialVehicleDriverIds(input: {
  isEditing: boolean;
  assignedDriverIds: readonly string[];
  savedDriverIds?: readonly string[];
  legacyDriverId?: string | null;
}): string[] {
  if (!input.isEditing) return uniqueDriverIds(input.assignedDriverIds);
  const saved = uniqueDriverIds(input.savedDriverIds ?? []);
  return saved.length > 0
    ? saved
    : input.legacyDriverId
      ? [input.legacyDriverId]
      : [];
}

export function updateDriverSelection(
  currentIds: readonly string[],
  driverId: string,
  selected: boolean,
): string[] {
  const normalized = uniqueDriverIds(currentIds);
  if (selected) return uniqueDriverIds([...normalized, driverId]);
  return normalized.filter((currentId) => currentId !== driverId);
}
