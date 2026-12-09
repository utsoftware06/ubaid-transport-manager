export type OilRole = "super_admin" | "adda_admin" | "operator";
export type OwnedOilStoreState = "missing" | "active" | "inactive" | "duplicate";

export type OwnedOilStoreRow = {
  id: string;
  addaId: string;
  shopType: string;
  isActive: boolean;
};

export function resolveOilTargetAddaId(
  role: string | null | undefined,
  profileAddaId: string | null | undefined,
  selectedAddaId: string | null | undefined
): string {
  if (role === "super_admin") return selectedAddaId?.trim() ?? "";
  if (role === "adda_admin") return profileAddaId?.trim() ?? "";
  return "";
}

export function resolveOwnedOilStore<T extends OwnedOilStoreRow>(
  rows: T[],
  targetAddaId: string
): { state: OwnedOilStoreState; store: T | null } {
  if (!targetAddaId) return { state: "missing", store: null };

  const ownedRows = rows.filter(
    (row) => row.addaId === targetAddaId && row.shopType === "adda_owned"
  );

  if (ownedRows.length > 1) return { state: "duplicate", store: null };
  if (ownedRows.length === 0) return { state: "missing", store: null };

  const store = ownedRows[0];
  return { state: store.isActive ? "active" : "inactive", store };
}
