# Driver Monthly Salary: isolated staging test plan

This plan is for a disposable staging/local database populated only with synthetic Addas, users, Drivers, Vehicles, Loadings, Manual Vouchers, and payments. Do not use production rows or credentials. The migration and SQL verifiers prepared for the feature are not executed by the application regression script.

## Deployment and schema checks

1. Run `supabase/preflight/20261208_driver_monthly_salary_preflight.sql`; require every row to PASS before applying `supabase/migrations/202612080001_driver_monthly_salary_payroll.sql` in the isolated target.
2. Run `supabase/preflight/20261208_driver_monthly_salary_post_verify.sql` and `supabase/preflight/20261208_driver_monthly_salary_summary_verify.sql`; require all checks and OVERALL to PASS.
3. Confirm the original `save_driver_earning`, `save_driver_payment`, `delete_driver_payment`, `rebuild_driver_accounting`, and `sync_voucher_driver_earnings` signatures and their existing ownership/ACLs remain unchanged.
4. RPC ACL contract: the seven new user-facing payroll/payment RPCs are callable by `authenticated` only. `PUBLIC`, `anon`, and `service_role` have no direct EXECUTE grant. The browser uses the signed-in user session so `auth.uid()`, active-profile and tenant checks apply; background/service-role code must not invoke these RPCs directly or impersonate an actor.

## Synthetic fixture and expected calculations

Create two Addas, an active Adda Admin and Operator for each, an active Super Admin, one inactive profile, one Driver and two Vehicles per Adda. Set Driver monthly rate to Rs. 90,000. Synthetic duty dates should include:

- Duplicate Loading rows and a finalized Manual Voucher on the same Driver/vehicle/date: count that date once.
- One date with duty on both vehicles: still one payable day; split that date's allocation equally between the two vehicles.
- A second date on only one vehicle: that date's weight belongs to that Vehicle.
- A non-finalized Manual Voucher: excluded.
- A finalized Manual Voucher with both saved departure/arrival dates: count its inclusive dates. With both dates NULL, use its saved voucher date. A partial pair or wrong-Adda source must fail closed.
- A leap-day/month/year boundary: date-only sources stay in their saved calendar dates.

Add approved Personal Leave, approved Adda Leave, pending and rejected leave, including overlaps. Approved dates are paid once; unapproved dates are unpaid once; duty suppresses leave-day duplication and an approved overlap takes precedence over pending/rejected records. If approved records overlap on one non-duty date, the latest review timestamp, then creation timestamp, then leave UUID determines the single category and mapping. For each preview verify `basic = round(90,000 / 30 * payable_days, 2)`.

Every paid leave date must map to an actual same-Adda Vehicle. An explicitly saved Admin Vehicle selection is authoritative and is never overwritten by assignment history. Only when that saved mapping is absent may exactly one same-Adda assignment covering the date be used as a fallback. Missing or ambiguous fallback history without an explicit mapping appears in the preview and blocks generation. The saved Vehicle is validated against the leave's Adda by the composite foreign key and protected RPC checks. Admin-created or approved mappings record the acting Admin and timestamp. No duty row is fabricated. Test a saved Vehicle that differs from assignment history, and an unassigned leave date with zero or multiple historical Vehicles.

For salary components, verify `net = basic + trip pay + bonus/allowance + other earnings - deduction/fine - advance adjusted`. Split the basic amount between duty-day and approved paid-leave-day shares, allocate duty-based basic/trip/bonus/other earnings using only actual duty-day weights, allocate paid-leave basic using only approved leave-day Vehicle weights, then combine both parts per Vehicle. Verify every recorded component sums exactly to the run total with cents preserved. Trip pay, bonus, or other earnings with no actual duty dates must block posting; they must not be assigned to a leave-only Vehicle. Fine is applied against actual allocated earnings, and the existing advance adjustment keeps its combined day-weight allocation. A leave-only salary containing only its prorated basic pay remains vehicle-linked without fake duty. Confirm salary never posts to Adda Account.

### Approved-leave-only salary and expense allocation

An approved Personal/Adda Leave-only month with zero Loading/finalized Manual Voucher duty dates is postable only when every approved paid leave date maps to a real same-Adda Vehicle. Existing assignment history is preferred per date; an explicitly saved leave Vehicle fills ambiguous or missing history. Salary weights retain separate `duty_day_weight` and `paid_leave_day_weight`; leave weight adds expense allocation without inventing any duty dates. The run generates the normal vehicle-linked `driver_earnings` and payable rows, which the existing Driver Payment workflow consumes. No Adda-level Driver salary expense or separate salary payable table is introduced. If any paid leave date remains unmapped, generation must fail before creating the run, earning, Voucher, expense or Cashbook rows.

## Writes, approvals, and duplicate protection

- Generate a Driver/month run twice with the same values: same run/earning IDs and no duplicate vehicle earnings. Retry with changed components or remarks: reject. Concurrent requests for the same Driver/month must leave one run.
- Save a pending leave; verify creator and status. Approve/reject as active Adda Admin and active Super Admin; verify reviewer and timestamp. Operator, inactive user, anonymous user, and another Adda Admin must be denied by the RPC. A leave overlapping any already-generated payroll month must be rejected both on create and review.
- Edit payable days with a nonblank reason as Adda Admin/Super Admin. Verify previous/new values, actor, timestamp, prorated basic and vehicle rows; reject blank reason, invalid days, Operator, inactive/cross-Adda requests. Voucher-linked earning rows must stay locked so existing Voucher amounts cannot drift.
- Review the established Salary Voucher flow: salary generation must not auto-create a Voucher. Create or select the saved vehicle Voucher through the existing Expense/Voucher editor, then explicitly attach eligible salary earning IDs to that Voucher. Verify the exact selected earning links and the one recorded `Driver Salary` / `vehicle_periodic` expense item equal the persisted gross totals; verify the Voucher number/link is retained and no duplicate salary expense, Voucher or payment is created by salary generation. Attempt to change days after linking and confirm the existing lock. Leave-only salary allocations are eligible vehicle-linked earning rows after all paid leave dates have a real Vehicle mapping; no duty record is required.

## Payment, Cashbook, and rollback

- After generation, confirm its vehicle-wise `driver_earnings` automatically appear in the existing Driver Salary Account/payment workflow and Driver Ledger. Do not insert a second payable table.
- Confirm the existing `rebuild_driver_accounting` path can recalculate paid/remaining/status on monthly rows while salary source fields remain unchanged; repeat through the legacy `save_driver_payment` signature as well as the new idempotent UI wrapper.
- Apply one partial and then one final payment through `save_driver_payment_idempotent`; verify existing FIFO allocations, paid/remaining/status and exactly one Cashbook Out for actual `payment_now`. Advance-only allocation must not create a Cashbook movement.
- Retry the same request ID and identical payload: no duplicate payment or Cashbook row. Reuse it with a different payload: reject. Update a payment with a new request ID and verify the existing payment row is updated, not duplicated. Delete using the existing protected delete RPC and verify Cashbook and FIFO allocations rebuild once.
- Force a failure after salary-run/earnings writes but before completion in a disposable transaction; verify the salary run, all vehicle rows, audit/leave changes (where tested), payment/allocation/Cashbook effects roll back together.

## Tenant and compatibility matrix

With `authenticated` JWT contexts, verify Adda Admin/Operator can preview/generate/pay only in their own Adda; Adda Admin/Super Admin alone can edit days and manage/review salary leave; Super Admin must explicitly select the target Adda; cross-Adda and inactive profiles are denied. Anonymous cannot execute any salary RPC. Verify RLS permits active tenant reads only and no direct authenticated/anon write is possible on payroll tables or the payment idempotency table.

Finally replay the legacy generic earning, payment, payment deletion, Voucher-link, Cashbook, Driver Ledger and report flows on unrelated synthetic records. The only in-repository `save_driver_earning` caller is the non-monthly branch in `src/components/drivers/DriverSalaryAccount.tsx`; monthly salary exits through `generate_driver_monthly_salary`. The database trigger rejects any legacy `save_driver_earning(..., 'monthly_salary', ...)` call, including stale clients. Confirm existing RPC signatures are unchanged and no old generic payment caller is forced to provide an idempotency key.

Record each database/RPC/API result separately from the JavaScript-only regression checks. No static test or catalog verifier substitutes for these runtime cases.
