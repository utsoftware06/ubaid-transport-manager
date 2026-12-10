export type PetrolPumpRole = "super_admin" | "adda_admin" | "operator" | string;

export type PetrolPumpTenantContext = {
  profileReady: boolean;
  profileActive: boolean;
  role: PetrolPumpRole | null;
  ownAddaId: string | null;
  selectedAddaId: string | null;
};

export type PetrolPumpTenantScope = {
  allowed: boolean;
  role: PetrolPumpRole | null;
  filterAddaId: string | null;
  canManage: boolean;
  requiresAddaSelectionForChanges: boolean;
};

export function resolvePetrolPumpTenantScope(
  context: PetrolPumpTenantContext
): PetrolPumpTenantScope {
  if (!context.profileReady || !context.profileActive) {
    return {
      allowed: false,
      role: context.role,
      filterAddaId: null,
      canManage: false,
      requiresAddaSelectionForChanges: true,
    };
  }

  if (context.role === "super_admin") {
    return {
      allowed: true,
      role: context.role,
      filterAddaId: context.selectedAddaId,
      canManage: true,
      requiresAddaSelectionForChanges: context.selectedAddaId === null,
    };
  }

  if (
    (context.role === "adda_admin" || context.role === "operator") &&
    context.ownAddaId
  ) {
    return {
      allowed: true,
      role: context.role,
      filterAddaId: context.ownAddaId,
      canManage: context.role === "adda_admin",
      requiresAddaSelectionForChanges: false,
    };
  }

  return {
    allowed: false,
    role: context.role,
    filterAddaId: null,
    canManage: false,
    requiresAddaSelectionForChanges: true,
  };
}

export function canManagePetrolPumpForAdda(
  scope: PetrolPumpTenantScope,
  pumpAddaId: string | null
): boolean {
  if (!scope.allowed || !scope.canManage || !pumpAddaId) return false;
  if (scope.role === "super_admin") {
    return scope.filterAddaId !== null && scope.filterAddaId === pumpAddaId;
  }
  return scope.role === "adda_admin" && scope.filterAddaId === pumpAddaId;
}

export function isCurrentPetrolPumpRequest(
  requestId: number,
  currentRequestId: number
): boolean {
  return requestId === currentRequestId;
}
