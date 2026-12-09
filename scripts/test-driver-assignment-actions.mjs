import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  availableDriverAssignmentActions,
  canManageDriverAvailability,
  isMissingDriverClosureMetadataError,
  validateDriverAssignmentAction,
} from "../src/components/drivers/assignmentActions.ts";

const base = {
  driverSelected: true,
  effectiveDate: "2026-12-04",
  assignmentStartDate: "2026-12-03",
  isOnLeave: false,
  leaveFeatureReady: true,
};

assert.deepEqual(availableDriverAssignmentActions(true, false, true), ["transfer", "remove", "leave"]);
assert.deepEqual(availableDriverAssignmentActions(false, false, true), ["transfer"]);
assert.deepEqual(availableDriverAssignmentActions(false, true, true), ["available"]);
assert.deepEqual(availableDriverAssignmentActions(false, false, false), ["transfer"]);
assert.equal(validateDriverAssignmentAction({ ...base, action: "transfer", selectedVehicleId: "vehicle-2" }), null);
assert.equal(validateDriverAssignmentAction({ ...base, action: "transfer", isOnLeave: true, selectedVehicleId: "vehicle-2" }), "driverOnLeave");
assert.equal(validateDriverAssignmentAction({ ...base, action: "transfer", selectedVehicleId: "vehicle-1", currentVehicleId: "vehicle-1" }), "sameVehicle");
assert.equal(validateDriverAssignmentAction({ ...base, action: "remove", currentVehicleId: "vehicle-1", reason: "Relieved", remarks: "Returned keys" }), null);
assert.equal(validateDriverAssignmentAction({ ...base, action: "leave", currentVehicleId: "vehicle-1", reason: "Personal", remarks: "Back on 10 Dec" }), null);
assert.equal(validateDriverAssignmentAction({ ...base, action: "leave", currentVehicleId: "vehicle-1", reason: "  ", remarks: "Details" }), "reasonRequired");
assert.equal(validateDriverAssignmentAction({ ...base, action: "leave", currentVehicleId: "vehicle-1", reason: "Personal", remarks: "  " }), "reasonRequired");
assert.equal(validateDriverAssignmentAction({ ...base, action: "remove", currentVehicleId: null, reason: "Relieved", remarks: "Returned keys" }), "currentAssignmentRequired");
assert.equal(validateDriverAssignmentAction({ ...base, action: "leave", currentVehicleId: "vehicle-1", reason: "Personal", remarks: "Details", effectiveDate: "2026-12-03" }), "invalidDate");
assert.equal(validateDriverAssignmentAction({ ...base, action: "available", isOnLeave: true }), null);
assert.equal(validateDriverAssignmentAction({ ...base, action: "available", isOnLeave: false }), "driverNotOnLeave");
assert.equal(validateDriverAssignmentAction({ ...base, action: "available", isOnLeave: true, effectiveDate: "" }), "returnDateRequired");
assert.equal(validateDriverAssignmentAction({ ...base, action: "available", isOnLeave: true, leaveStartDate: "2026-12-04", effectiveDate: "2026-12-03" }), "invalidLeaveReturnDate");
assert.equal(isMissingDriverClosureMetadataError({ code: "42703", message: "column driver_vehicle_assignments.closure_action does not exist" }), true);
assert.equal(isMissingDriverClosureMetadataError({ code: "PGRST204", message: "column not found", details: "closure_effective_date" }), true);
assert.equal(isMissingDriverClosureMetadataError({ code: "42703", message: "column drivers.name does not exist" }), false);
assert.equal(isMissingDriverClosureMetadataError({ code: "42501", message: "closure_action access denied" }), false);

const repositoryRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const migration = readFileSync(resolve(repositoryRoot, "supabase/migrations/202612030002_driver_assignment_remove_leave.sql"), "utf8");
const rpcMatch = migration.match(/create function public\.manage_driver_assignment_action\([\s\S]*?\n\$\$;/i);
assert.ok(rpcMatch, "The protected assignment action RPC must be present in the migration");
const rpcSource = rpcMatch[0];
const roleMatch = rpcSource.match(/v_role is null or v_role not in\s*\(([^)]+)\)/i);
assert.ok(roleMatch, "The RPC must have a server-side role allow-list");
const allowedRpcRoles = [...roleMatch[1].matchAll(/'([^']+)'/g)].map((match) => match[1]).sort();
assert.deepEqual(allowedRpcRoles, ["adda_admin", "super_admin"]);
assert.match(
  rpcSource,
  /if not public\.is_super_admin\(\)\s+and v_driver\.adda_id is distinct from public\.current_user_adda_id\(\)\s+then\s+raise exception using errcode = '42501'/i,
  "The RPC must reject Adda Admin access to a Driver owned by another Adda",
);
const serverGuardModel = (role, driverAdda, currentAdda, isSuperAdmin) =>
  allowedRpcRoles.includes(role) && (isSuperAdmin || driverAdda === currentAdda);
assert.equal(serverGuardModel("adda_admin", "adda-a", "adda-a", false), true, "Adda Admin may act within their Adda");
assert.equal(serverGuardModel("super_admin", "adda-b", null, true), true, "Super Admin may act across Addas");
assert.equal(serverGuardModel("operator", "adda-a", "adda-a", false), false, "Operator is rejected even for their own Adda");
assert.equal(serverGuardModel("adda_admin", "adda-b", "adda-a", false), false, "Adda Admin is rejected for another Adda");

assert.equal(canManageDriverAvailability("adda_admin"), true);
assert.equal(canManageDriverAvailability("super_admin"), true);
assert.equal(canManageDriverAvailability("operator"), false);
assert.deepEqual(availableDriverAssignmentActions(true, false, true, canManageDriverAvailability("adda_admin")), ["transfer", "remove", "leave"]);
assert.deepEqual(availableDriverAssignmentActions(true, false, true, canManageDriverAvailability("super_admin")), ["transfer", "remove", "leave"]);
assert.deepEqual(availableDriverAssignmentActions(true, false, true, canManageDriverAvailability("operator")), ["transfer"]);
assert.deepEqual(availableDriverAssignmentActions(false, true, true, canManageDriverAvailability("operator")), []);

const leaveTableMatch = migration.match(/create table public\.driver_leave_history \(([\s\S]*?)\n\);/i);
assert.ok(leaveTableMatch, "Migration must create the durable Driver leave-history table");
const leaveTableSource = leaveTableMatch[1];
for (const column of ["driver_id", "adda_id", "source_assignment_id", "on_leave_since", "reason", "remarks", "created_by", "available_on", "available_by"]) {
  assert.match(leaveTableSource, new RegExp(`\\b${column}\\b`, "i"), `Leave history must retain ${column}`);
}
assert.match(migration, /create unique index driver_leave_history_one_active_uidx[\s\S]*?where available_on is null/i, "Only one active leave period per Driver is permitted while closed periods remain");
assert.match(migration, /alter table public\.driver_leave_history enable row level security/i, "Leave history must use RLS");
assert.match(migration, /create policy driver_leave_history_select[\s\S]*?is_super_admin\(\)[\s\S]*?current_user_adda_id\(\)/i, "Leave history reads must be tenant-scoped with Super Admin access");
const availableBranch = rpcSource.match(/if p_action = 'mark_available' then([\s\S]*?)\n  end if;/i)?.[1];
assert.ok(availableBranch, "The protected RPC must have a Mark Available branch");
assert.match(availableBranch, /available_on = p_effective_date[\s\S]*?available_by = auth\.uid\(\)/i, "Return date and acting Admin must be saved on the existing history row");
assert.doesNotMatch(availableBranch, /delete\s+from\s+public\.driver_leave_history/i, "Mark Available must preserve the leave-history row");
assert.match(rpcSource, /insert into public\.driver_leave_history[\s\S]*?created_by\)\s+values[\s\S]*?auth\.uid\(\)/i, "Mark On Leave must save the acting Admin");
assert.match(migration, /driver_leave_history_driver_adda_fkey[\s\S]*?foreign key \(driver_id, adda_id\) references public\.drivers\(id, adda_id\)/i, "History rows must be bound to the Driver's Adda");
assert.match(migration, /new\.start_date <= coalesce\(leave_history\.available_on, 'infinity'::date\)/i, "Assignment overlap must include returned dates and ongoing leave");
assert.match(migration, /leave_history\.on_leave_since <= coalesce\(new\.end_date, 'infinity'::date\)/i, "Assignment overlap must include finite and ongoing assignment ends");
assert.doesNotMatch(migration.match(/create function public\.ut_prevent_driver_assignment_while_on_leave\(\)([\s\S]*?)\n\$\$;/i)?.[1] ?? "", /new\.end_date is null/i, "The leave guard must also check finite/backdated assignment periods");
assert.match(migration, /Assignment period overlaps a Driver leave period/i, "The trigger must return a distinguishable leave-overlap error");

// Synthetic lifecycle model: exercise the intended DB contract without claiming a database run.
const state = { leaves: [], assignments: [{ id: "assignment-1", driver: "driver-1", adda: "adda-a", vehicle: "vehicle-1", active: true }] };
const markLeave = (role, driverAdda, currentAdda, isSuperAdmin, date, actor) => {
  if (!allowedRpcRoles.includes(role) || (!isSuperAdmin && driverAdda !== currentAdda)) return false;
  const assignment = state.assignments.find((row) => row.driver === "driver-1" && row.active);
  if (!assignment) return false;
  assignment.active = false;
  state.leaves.push({ id: `leave-${state.leaves.length + 1}`, driver: assignment.driver, adda: assignment.adda, source: assignment.id, start: date, createdBy: actor, availableOn: null, availableBy: null });
  return true;
};
const markAvailable = (role, driverAdda, currentAdda, isSuperAdmin, date, actor) => {
  if (!allowedRpcRoles.includes(role) || (!isSuperAdmin && driverAdda !== currentAdda)) return false;
  const activeLeave = state.leaves.find((row) => row.driver === "driver-1" && row.availableOn === null);
  if (!activeLeave || date < activeLeave.start) return false;
  activeLeave.availableOn = date;
  activeLeave.availableBy = actor;
  return true;
};
const leavePeriodsOverlap = (assignment, leave) =>
  assignment.start <= (leave.availableOn ?? "9999-12-31") && leave.start <= (assignment.end ?? "9999-12-31");
const assignVehicle = (vehicle, start, end = null, leavePeriods = state.leaves) => {
  const candidate = { start, end };
  if (leavePeriods.some((leave) => leavePeriodsOverlap(candidate, leave))) return false;
  state.assignments.push({ id: `assignment-${state.assignments.length + 1}`, driver: "driver-1", adda: "adda-a", vehicle, active: end === null, start, end });
  return true;
};
assert.equal(markLeave("adda_admin", "adda-a", "adda-a", false, "2026-12-04", "admin-a"), true, "Adda Admin can create an own-Adda leave period");
assert.equal(assignVehicle("vehicle-2", "2026-12-05"), false, "An assignment starting during an active leave is rejected");
assert.equal(markAvailable("operator", "adda-a", "adda-a", false, "2026-12-06", "operator-a"), false, "Operator cannot mark a Driver available");
assert.equal(markAvailable("adda_admin", "adda-b", "adda-a", false, "2026-12-06", "admin-a"), false, "Adda Admin cannot close another Adda's leave");
assert.equal(markAvailable("adda_admin", "adda-a", "adda-a", false, "2026-12-06", "admin-a"), true, "Adda Admin can close an own-Adda leave period");
assert.equal(state.leaves.length, 1, "Mark Available preserves the original leave record");
assert.equal(state.leaves[0].availableOn, "2026-12-06");
assert.equal(state.leaves[0].availableBy, "admin-a");
assert.equal(assignVehicle("vehicle-2", "2026-12-07"), true, "A returned Driver can be assigned after the leave period");
const returnedPeriod = [{ start: "2026-12-04", availableOn: "2026-12-06" }];
assert.equal(assignVehicle("vehicle-before", "2026-12-02", "2026-12-03", returnedPeriod), true, "A finite assignment before leave start remains valid");
assert.equal(assignVehicle("vehicle-backdated", "2026-12-05", "2026-12-05", returnedPeriod), false, "A backdated assignment inside a returned leave period is rejected");
assert.equal(assignVehicle("vehicle-after", "2026-12-07", null, returnedPeriod), true, "An assignment after the return date is allowed");
const historicalPeriods = [
  { start: "2026-12-01", availableOn: "2026-12-03" },
  { start: "2026-12-08", availableOn: "2026-12-10" },
];
assert.equal(assignVehicle("vehicle-between", "2026-12-04", "2026-12-07", historicalPeriods), true, "An assignment in the gap between historical leave periods is allowed");
assert.equal(assignVehicle("vehicle-crossing", "2026-12-02", "2026-12-09", historicalPeriods), false, "An assignment overlapping any of multiple leave periods is rejected");
assert.equal(assignVehicle("vehicle-start-boundary", "2026-12-01", "2026-12-01", historicalPeriods), false, "Assignment ending on leave start overlaps under inclusive boundaries");
assert.equal(assignVehicle("vehicle-return-boundary", "2026-12-03", "2026-12-03", historicalPeriods), false, "Assignment starting on the recorded return date overlaps under inclusive boundaries");
assert.equal(assignVehicle("vehicle-day-before", "2026-11-30", "2026-11-30", historicalPeriods), true, "Assignment ending before leave start remains valid");
assert.equal(assignVehicle("vehicle-day-after", "2026-12-04", "2026-12-04", historicalPeriods), true, "Assignment starting after return remains valid");
assert.equal(markLeave("super_admin", "adda-a", null, true, "2026-12-10", "super-admin"), true, "Super Admin can create another leave period");
assert.equal(state.leaves.length, 2, "Repeated leave periods append instead of replacing history");
assert.equal(state.leaves[0].availableBy, "admin-a", "The first return actor remains preserved");
assert.equal(state.leaves[1].createdBy, "super-admin");

console.log("Driver assignment regression checks passed: admin roles, tenant denial, leave retention, return date/actor, active and historical date-range blocking, multiple leave periods, inclusive boundaries, and assignments outside leave ranges. Lifecycle assertions are synthetic; no database was executed.");
