export type DriverAssignmentAction = "transfer" | "remove" | "leave" | "available";
export type DriverAssignmentRole = string | null | undefined;

export function canManageDriverAvailability(role: DriverAssignmentRole): boolean {
  return role === "super_admin" || role === "adda_admin";
}

export type DriverAssignmentActionError =
  | "required"
  | "sameVehicle"
  | "invalidDate"
  | "currentAssignmentRequired"
  | "reasonRequired"
  | "driverOnLeave"
  | "driverNotOnLeave"
  | "returnDateRequired"
  | "invalidLeaveReturnDate"
  | "featureUnavailable";

export type DriverAssignmentActionContext = {
  action: DriverAssignmentAction;
  driverSelected: boolean;
  currentVehicleId?: string | null;
  selectedVehicleId?: string | null;
  effectiveDate?: string | null;
  assignmentStartDate?: string | null;
  leaveStartDate?: string | null;
  reason?: string | null;
  remarks?: string | null;
  isOnLeave: boolean;
  leaveFeatureReady: boolean;
};

export function isMissingDriverClosureMetadataError(error: {
  code?: string | null;
  message?: string | null;
  details?: string | null;
}): boolean {
  const code = error.code ?? "";
  const text = `${error.message ?? ""} ${error.details ?? ""}`.toLowerCase();
  const isExpectedDatabaseError = code === "42703" || code === "PGRST204";
  const namesNewMetadata = ["closure_action", "closure_effective_date", "closure_actor_id"].some((name) => text.includes(name));
  return isExpectedDatabaseError && namesNewMetadata;
}

export function availableDriverAssignmentActions(
  isAssigned: boolean,
  isOnLeave: boolean,
  leaveFeatureReady: boolean,
  canManageAvailability = true,
): DriverAssignmentAction[] {
  if (!leaveFeatureReady) return isOnLeave ? [] : ["transfer"];
  if (isOnLeave) return canManageAvailability ? ["available"] : [];
  return ["transfer", ...(isAssigned && canManageAvailability ? (["remove", "leave"] as const) : [])];
}

export function validateDriverAssignmentAction(
  context: DriverAssignmentActionContext,
): DriverAssignmentActionError | null {
  if (!context.driverSelected) return "required";

  if (context.action === "transfer") {
    if (context.isOnLeave) return "driverOnLeave";
    if (context.currentVehicleId && context.currentVehicleId === context.selectedVehicleId) return "sameVehicle";
    if (!context.selectedVehicleId || !context.effectiveDate) return "required";
    if (context.assignmentStartDate && context.effectiveDate <= context.assignmentStartDate) return "invalidDate";
    return null;
  }

  if (!context.leaveFeatureReady) return "featureUnavailable";
  if (context.action === "available") {
    if (!context.isOnLeave) return "driverNotOnLeave";
    if (!context.effectiveDate) return "returnDateRequired";
    if (context.leaveStartDate && context.effectiveDate < context.leaveStartDate) return "invalidLeaveReturnDate";
    return null;
  }
  if (!context.currentVehicleId) return "currentAssignmentRequired";
  if (!context.effectiveDate || !context.reason?.trim() || !context.remarks?.trim()) return "reasonRequired";
  if (context.assignmentStartDate && context.effectiveDate <= context.assignmentStartDate) return "invalidDate";
  return null;
}
