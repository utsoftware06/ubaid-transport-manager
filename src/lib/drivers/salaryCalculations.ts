export type DriverDutySource = {
  date: string;
  vehicleId: string;
  source: "loading" | "manual_voucher";
  finalized?: boolean;
};

export type DriverLeavePeriod = {
  id?: string;
  startDate: string;
  endDate: string;
  type: "personal" | "adda";
  status: "pending" | "approved" | "rejected";
  vehicleId?: string | null;
  createdAt?: string;
  reviewedAt?: string | null;
};

export type VehicleDutyWeight = { vehicleId: string; weight: number };
export type DriverVehicleAssignmentPeriod = { vehicleId: string; startDate: string; endDate: string | null };

function parseDateOnly(value: string): number {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  if (!match) throw new Error("Invalid calendar date");
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const epoch = Date.UTC(year, month - 1, day);
  const date = new Date(epoch);
  if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) {
    throw new Error("Invalid calendar date");
  }
  return Math.floor(epoch / 86_400_000);
}

export function enumerateDateOnlyRange(startDate: string, endDate: string): string[] {
  const start = parseDateOnly(startDate);
  const end = parseDateOnly(endDate);
  if (end < start) throw new Error("Date range is reversed");
  const output: string[] = [];
  for (let day = start; day <= end; day += 1) {
    output.push(new Date(day * 86_400_000).toISOString().slice(0, 10));
  }
  return output;
}

export function fixedThirtyDayBasic(monthlyRate: number, payableDays: number): number {
  if (!Number.isFinite(monthlyRate) || monthlyRate < 0 || !Number.isInteger(payableDays) || payableDays < 0) {
    throw new Error("Salary inputs must be finite and non-negative");
  }
  return Math.round(((monthlyRate / 30) * payableDays + Number.EPSILON) * 100) / 100;
}

export function calculateNetSalary(input: {
  proratedBasic: number;
  tripPay: number;
  bonusAllowance: number;
  otherEarnings: number;
  deductionFine: number;
  advanceAdjusted: number;
}): { earnedBeforeDeductions: number; grossExpense: number; netPayable: number } {
  const values = Object.values(input);
  if (values.some((value) => !Number.isFinite(value) || value < 0)) throw new Error("Salary components must be finite and non-negative");
  const earnedBeforeDeductions = input.proratedBasic + input.tripPay + input.bonusAllowance + input.otherEarnings;
  if (input.deductionFine > earnedBeforeDeductions) throw new Error("Deduction cannot exceed earnings");
  const grossExpense = earnedBeforeDeductions - input.deductionFine;
  return { earnedBeforeDeductions, grossExpense, netPayable: grossExpense - input.advanceAdjusted };
}

export function buildMonthlyDutySnapshot(input: {
  periodStart: string;
  periodEnd: string;
  sources: DriverDutySource[];
  leaves: DriverLeavePeriod[];
  assignments?: DriverVehicleAssignmentPeriod[];
}) {
  // Salary months use a fixed 30-date window (days 1–30). The 31st is
  // deliberately excluded; a vehicle assignment beginning on day 31 belongs
  // to the next salary month for payroll allocation purposes.
  const periodStartDay = parseDateOnly(input.periodStart);
  const periodEndDay = parseDateOnly(input.periodEnd);
  const salaryWindowEnd = new Date(Math.min(periodEndDay, periodStartDay + 29) * 86_400_000)
    .toISOString().slice(0, 10);
  const allowedDates = new Set(enumerateDateOnlyRange(input.periodStart, salaryWindowEnd));
  const vehicleDays = new Map<string, Set<string>>();
  const assignedDates = new Set<string>();
  const dutyDates = new Set<string>();

  if (input.assignments !== undefined) {
    for (const assignment of input.assignments) {
      if (!assignment.vehicleId) continue;
      const first = assignment.startDate < input.periodStart ? input.periodStart : assignment.startDate;
      const lastValue = assignment.endDate ?? salaryWindowEnd;
      const last = lastValue > salaryWindowEnd ? salaryWindowEnd : lastValue;
      if (last < first) continue;
      for (const date of enumerateDateOnlyRange(first, last)) {
        if (!allowedDates.has(date)) continue;
        assignedDates.add(date);
        const dates = vehicleDays.get(assignment.vehicleId) ?? new Set<string>();
        dates.add(date);
        vehicleDays.set(assignment.vehicleId, dates);
      }
    }
    for (const date of assignedDates) dutyDates.add(date);
  } else {
    for (const source of input.sources) {
      if (!allowedDates.has(source.date) || !source.vehicleId) continue;
      if (source.source === "manual_voucher" && source.finalized !== true) continue;
      parseDateOnly(source.date);
      dutyDates.add(source.date);
      const dates = vehicleDays.get(source.vehicleId) ?? new Set<string>();
      dates.add(source.date);
      vehicleDays.set(source.vehicleId, dates);
    }
  }

  const approvedLeaveByDate = new Map<string, DriverLeavePeriod & { order: number }>();
  const unpaidLeaveDates = new Set<string>();
  for (const [order, leave] of input.leaves.entries()) {
    const first = leave.startDate < input.periodStart ? input.periodStart : leave.startDate;
    const last = leave.endDate > salaryWindowEnd ? salaryWindowEnd : leave.endDate;
    if (last < first) continue;
    for (const date of enumerateDateOnlyRange(first, last)) {
      if (leave.status === "approved") {
        const current = approvedLeaveByDate.get(date);
        const candidateKey = `${leave.reviewedAt ?? ""}|${leave.createdAt ?? ""}|${leave.id ?? String(order).padStart(8, "0")}`;
        const currentKey = current ? `${current.reviewedAt ?? ""}|${current.createdAt ?? ""}|${current.id ?? String(current.order).padStart(8, "0")}` : "";
        if (!current || candidateKey > currentKey) approvedLeaveByDate.set(date, { ...leave, order });
      } else unpaidLeaveDates.add(date);
    }
  }

  const paidLeaveDates = [...approvedLeaveByDate.keys()]
    .filter((date) => input.assignments !== undefined ? (assignedDates.has(date) || !!approvedLeaveByDate.get(date)?.vehicleId) : !dutyDates.has(date))
    .sort();
  const unpaidAbsenceDates = new Set([...unpaidLeaveDates].filter((date) =>
    (input.assignments !== undefined ? assignedDates.has(date) : dutyDates.has(date)) && !approvedLeaveByDate.has(date)));
  if (input.assignments !== undefined) {
    for (const date of unpaidAbsenceDates) dutyDates.delete(date);
    for (const date of paidLeaveDates) dutyDates.delete(date);
  }

  const unresolvedPaidLeaveDates: Array<{ date: string; leaveType: "personal" | "adda"; leaveId?: string }> = [];
  const paidLeaveVehicleByDate = new Map<string, string>();
  for (const date of paidLeaveDates) {
    const leave = approvedLeaveByDate.get(date)!;
    const assignmentVehicles = new Set((input.assignments ?? [])
      .filter((assignment) => assignment.startDate <= date && (!assignment.endDate || assignment.endDate >= date))
      .map((assignment) => assignment.vehicleId));
    const vehicleId = leave.vehicleId || (assignmentVehicles.size === 1 ? [...assignmentVehicles][0] : null);
    if (!vehicleId) {
      unresolvedPaidLeaveDates.push({ date, leaveType: leave.type, ...(leave.id ? { leaveId: leave.id } : {}) });
      continue;
    }
    paidLeaveVehicleByDate.set(date, vehicleId);
  }

  const calendarDays = allowedDates.size;
  const fullMonthAssigned = input.assignments !== undefined && assignedDates.size === calendarDays;
  const actualDutyDays = dutyDates.size;
  const actualPaidLeaveDays = paidLeaveVehicleByDate.size;
  const payableDays = fullMonthAssigned
    ? Math.max(30 - unpaidAbsenceDates.size, 0)
    : Math.min(30, actualDutyDays + actualPaidLeaveDays);
  const dutyDays = Math.max(payableDays - actualPaidLeaveDays, 0);
  const weights = new Map<string, { dutyDayWeight: number; paidLeaveDayWeight: number }>();
  const sourcesPerDate = new Map<string, Set<string>>();
  for (const [vehicleId, dates] of vehicleDays) {
    for (const date of dates) {
      if (!dutyDates.has(date)) continue;
      const vehicles = sourcesPerDate.get(date) ?? new Set<string>();
      vehicles.add(vehicleId);
      sourcesPerDate.set(date, vehicles);
    }
  }
  for (const vehicles of sourcesPerDate.values()) {
    const share = 1 / vehicles.size;
    for (const vehicleId of vehicles) {
      const current = weights.get(vehicleId) ?? { dutyDayWeight: 0, paidLeaveDayWeight: 0 };
      current.dutyDayWeight += share;
      weights.set(vehicleId, current);
    }
  }
  for (const [date, vehicleId] of paidLeaveVehicleByDate) {
    const current = weights.get(vehicleId) ?? { dutyDayWeight: 0, paidLeaveDayWeight: 0 };
    current.paidLeaveDayWeight += 1;
    weights.set(vehicleId, current);
    void date;
  }
  const dutyScale = actualDutyDays > 0 ? dutyDays / actualDutyDays : 0;
  const leaveScale = actualPaidLeaveDays > 0 ? Math.min(payableDays, actualPaidLeaveDays) / actualPaidLeaveDays : 0;
  const allocations = [...weights.entries()].map(([vehicleId, dayWeights]) => ({
    vehicleId,
    dutyDayWeight: dayWeights.dutyDayWeight * dutyScale,
    paidLeaveDayWeight: dayWeights.paidLeaveDayWeight * leaveScale,
    weight: dayWeights.dutyDayWeight * dutyScale + dayWeights.paidLeaveDayWeight * leaveScale,
  })).filter((row) => row.weight > 0).sort((left, right) => left.vehicleId.localeCompare(right.vehicleId));
  const paidLeaveRecords = paidLeaveDates.map((date) => approvedLeaveByDate.get(date)!);

  return {
    dutyDays,
    paidLeaveDays: actualPaidLeaveDays,
    paidPersonalLeaveDays: paidLeaveRecords.filter((leave) => leave.type === "personal").length,
    paidAddaLeaveDays: paidLeaveRecords.filter((leave) => leave.type === "adda").length,
    unpaidLeaveDays: unpaidAbsenceDates.size,
    payableDays,
    dutyDates: [...dutyDates].sort(),
    paidLeaveDates,
    unresolvedPaidLeaveDates,
    allocations,
  };
}

export function allocateMoneyByWeight(amount: number, allocations: VehicleDutyWeight[]): Array<{ vehicleId: string; amount: number }> {
  if (!Number.isFinite(amount) || amount < 0) throw new Error("Allocation amount must be finite and non-negative");
  const totalWeight = allocations.reduce((sum, allocation) => sum + allocation.weight, 0);
  if (!allocations.length || allocations.some((allocation) => !Number.isFinite(allocation.weight) || allocation.weight <= 0) || totalWeight <= 0) {
    throw new Error("At least one positive vehicle duty weight is required");
  }
  let allocated = 0;
  return allocations.map((allocation, index) => {
    const remaining = Math.max(Math.round((amount - allocated + Number.EPSILON) * 100) / 100, 0);
    const proportional = Math.round(((amount * allocation.weight) / totalWeight + Number.EPSILON) * 100) / 100;
    const value = index === allocations.length - 1 ? remaining : Math.min(proportional, remaining);
    allocated = Math.round((allocated + value + Number.EPSILON) * 100) / 100;
    return { vehicleId: allocation.vehicleId, amount: value };
  });
}

export type SalaryVehicleDayWeights = {
  vehicleId: string;
  dutyDayWeight: number;
  paidLeaveDayWeight: number;
};

export type SalaryVehicleAmounts = {
  vehicleId: string;
  basicSalary: number;
  tripPay: number;
  bonusAllowance: number;
  otherEarnings: number;
  deductionFine: number;
  advanceAdjusted: number;
  earnedBeforeDeductions: number;
  grossExpense: number;
  netPayable: number;
};

/** Mirrors the payroll writer: earnings use their own duty/paid-leave weights;
 * deductions are then applied to the resulting earned amounts. */
export function allocateSalaryComponentsByDayType(input: {
  basicSalary: number;
  dutyDays: number;
  paidLeaveDays: number;
  tripPay: number;
  bonusAllowance: number;
  otherEarnings: number;
  deductionFine: number;
  advanceAdjusted: number;
  vehicles: SalaryVehicleDayWeights[];
}): SalaryVehicleAmounts[] {
  const moneyValues = [input.basicSalary, input.tripPay, input.bonusAllowance, input.otherEarnings, input.deductionFine, input.advanceAdjusted];
  if (moneyValues.some((value) => !Number.isFinite(value) || value < 0)
    || !Number.isInteger(input.dutyDays) || input.dutyDays < 0
    || !Number.isInteger(input.paidLeaveDays) || input.paidLeaveDays < 0
    || input.vehicles.some((row) => !row.vehicleId || !Number.isFinite(row.dutyDayWeight) || row.dutyDayWeight < 0
      || !Number.isFinite(row.paidLeaveDayWeight) || row.paidLeaveDayWeight < 0)
    || new Set(input.vehicles.map((row) => row.vehicleId)).size !== input.vehicles.length) {
    throw new Error("Salary allocation inputs must be valid and non-negative");
  }
  const vehicles = [...input.vehicles].sort((left, right) => left.vehicleId.localeCompare(right.vehicleId));
  if (!vehicles.length || vehicles.every((row) => row.dutyDayWeight + row.paidLeaveDayWeight <= 0)) {
    throw new Error("At least one Vehicle allocation is required");
  }
  const totalDutyWeight = vehicles.reduce((sum, row) => sum + row.dutyDayWeight, 0);
  const totalLeaveWeight = vehicles.reduce((sum, row) => sum + row.paidLeaveDayWeight, 0);
  const sourceDayCount = input.dutyDays + input.paidLeaveDays;
  if (sourceDayCount <= 0) throw new Error("Salary allocation requires payable source days");
  if (Math.abs(totalDutyWeight - input.dutyDays) > 0.005 || Math.abs(totalLeaveWeight - input.paidLeaveDays) > 0.005) {
    throw new Error("Vehicle day weights do not match the salary source days");
  }
  if (input.tripPay + input.bonusAllowance + input.otherEarnings > 0 && totalDutyWeight <= 0) {
    throw new Error("Duty-based salary components require actual Vehicle duty");
  }
  if (input.deductionFine > input.basicSalary + input.tripPay + input.bonusAllowance + input.otherEarnings) {
    throw new Error("Deduction cannot exceed earnings");
  }
  if (input.basicSalary > 0 && sourceDayCount <= 0) throw new Error("Basic salary requires payable source days");

  const roundMoney = (value: number) => Math.round((value + Number.EPSILON) * 100) / 100;
  const dutyBasicTotal = sourceDayCount > 0 ? roundMoney(input.basicSalary * input.dutyDays / sourceDayCount) : 0;
  const leaveBasicTotal = roundMoney(input.basicSalary - dutyBasicTotal);
  const distribute = (amount: number, weightKey: "dutyDayWeight" | "paidLeaveDayWeight" | "combined") => {
    const active = vehicles.filter((row) => (weightKey === "combined"
      ? row.dutyDayWeight + row.paidLeaveDayWeight
      : row[weightKey]) > 0);
    if (amount === 0) return new Map(vehicles.map((row) => [row.vehicleId, 0]));
    const weights = active.map((row) => ({
      vehicleId: row.vehicleId,
      weight: weightKey === "combined" ? row.dutyDayWeight + row.paidLeaveDayWeight : row[weightKey],
    }));
    const result = allocateMoneyByWeight(amount, weights);
    return new Map([...vehicles.map((row) => [row.vehicleId, 0] as const), ...result.map((row) => [row.vehicleId, row.amount] as const)]);
  };

  const dutyBasic = distribute(dutyBasicTotal, "dutyDayWeight");
  const leaveBasic = distribute(leaveBasicTotal, "paidLeaveDayWeight");
  const tripPay = distribute(input.tripPay, "dutyDayWeight");
  const bonusAllowance = distribute(input.bonusAllowance, "dutyDayWeight");
  const otherEarnings = distribute(input.otherEarnings, "dutyDayWeight");
  const basic = new Map(vehicles.map((row) => [row.vehicleId, roundMoney((dutyBasic.get(row.vehicleId) ?? 0) + (leaveBasic.get(row.vehicleId) ?? 0))]));
  const earned = vehicles.map((row) => ({
    vehicleId: row.vehicleId,
    earned: roundMoney((basic.get(row.vehicleId) ?? 0) + (tripPay.get(row.vehicleId) ?? 0)
      + (bonusAllowance.get(row.vehicleId) ?? 0) + (otherEarnings.get(row.vehicleId) ?? 0)),
    dutyWeight: row.dutyDayWeight,
  }));
  const fine = allocateDeductionWithinEarnings(input.deductionFine, earned);
  const fineByVehicle = new Map(fine.map((row) => [row.vehicleId, row.amount]));
  const advances = distribute(input.advanceAdjusted, "combined");

  return vehicles.map((row) => {
    const rowBasic = basic.get(row.vehicleId) ?? 0;
    const rowTrip = tripPay.get(row.vehicleId) ?? 0;
    const rowBonus = bonusAllowance.get(row.vehicleId) ?? 0;
    const rowOther = otherEarnings.get(row.vehicleId) ?? 0;
    const rowEarned = earned.find((earning) => earning.vehicleId === row.vehicleId)?.earned ?? 0;
    const rowFine = fineByVehicle.get(row.vehicleId) ?? 0;
    const rowAdvance = advances.get(row.vehicleId) ?? 0;
    return {
      vehicleId: row.vehicleId,
      basicSalary: rowBasic,
      tripPay: rowTrip,
      bonusAllowance: rowBonus,
      otherEarnings: rowOther,
      deductionFine: rowFine,
      advanceAdjusted: rowAdvance,
      earnedBeforeDeductions: rowEarned,
      grossExpense: roundMoney(rowEarned - rowFine),
      netPayable: roundMoney(rowEarned - rowFine - rowAdvance),
    };
  });
}

export function allocateDeductionWithinEarnings(
  amount: number,
  earnings: Array<{ vehicleId: string; earned: number; dutyWeight: number }>,
): Array<{ vehicleId: string; amount: number }> {
  if (!Number.isFinite(amount) || amount < 0 || earnings.some((row) =>
    !Number.isFinite(row.earned) || row.earned < 0 || !Number.isFinite(row.dutyWeight) || row.dutyWeight < 0,
  )) throw new Error("Deduction allocations must be finite and non-negative");
  const ordered = [...earnings].sort((left, right) => left.vehicleId.localeCompare(right.vehicleId));
  const totalEarned = ordered.reduce((sum, row) => sum + row.earned, 0);
  if (amount > totalEarned) throw new Error("Deduction cannot exceed allocated earnings");
  let remaining = Math.round(amount * 100) / 100;
  const assigned = new Map<string, number>();
  for (const row of ordered) {
    const proportional = totalEarned === 0 ? 0 : Math.round((amount * row.earned / totalEarned + Number.EPSILON) * 100) / 100;
    const value = Math.min(proportional, remaining, row.earned);
    assigned.set(row.vehicleId, value);
    remaining = Math.round((remaining - value + Number.EPSILON) * 100) / 100;
  }
  for (const row of [...ordered].sort((left, right) => right.dutyWeight - left.dutyWeight || left.vehicleId.localeCompare(right.vehicleId))) {
    if (remaining <= 0) break;
    const current = assigned.get(row.vehicleId) ?? 0;
    const extra = Math.min(remaining, Math.max(row.earned - current, 0));
    assigned.set(row.vehicleId, current + extra);
    remaining = Math.round((remaining - extra + Number.EPSILON) * 100) / 100;
  }
  if (remaining > 0) throw new Error("Deduction allocation exceeds vehicle earnings capacity");
  return ordered.map((row) => ({ vehicleId: row.vehicleId, amount: assigned.get(row.vehicleId) ?? 0 }));
}
