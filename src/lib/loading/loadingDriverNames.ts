export type LoadingDriverSelectionName = {
  driver_id: string;
  position: number;
  drivers?: { name: string | null } | Array<{ name: string | null }> | null;
};

function firstDriverName(
  relation: LoadingDriverSelectionName["drivers"]
): string | null {
  const driver = Array.isArray(relation) ? relation[0] : relation;
  const name = driver?.name?.trim();
  return name || null;
}

export function getLoadingDriverNames(input: {
  selections?: readonly LoadingDriverSelectionName[] | null;
  legacyDriverName?: string | null;
}): string[] {
  const selections = input.selections ?? [];
  if (selections.length > 0) {
    const ordered = [...selections].sort((left, right) => left.position - right.position);
    const seenDriverIds = new Set<string>();
    const names: string[] = [];

    for (const selection of ordered) {
      if (!selection.driver_id || seenDriverIds.has(selection.driver_id)) continue;
      seenDriverIds.add(selection.driver_id);
      const name = firstDriverName(selection.drivers);
      if (name) names.push(name);
    }

    return names;
  }

  const legacyName = input.legacyDriverName?.trim();
  return legacyName ? [legacyName] : [];
}
