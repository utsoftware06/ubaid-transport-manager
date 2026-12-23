/* eslint-disable @typescript-eslint/no-require-imports */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const ts = require("typescript");

const root = path.resolve(__dirname, "..");
const helperPath = path.join(root, "src/lib/print/installmentReceiptIdentity.ts");
const componentPath = path.join(root, "src/components/petrolPumpPayments/VehicleDieselInstallmentSection.tsx");
const translationsPath = path.join(root, "src/i18n/translations.ts");
const source = fs.readFileSync(helperPath, "utf8");
const component = fs.readFileSync(componentPath, "utf8");
const translations = fs.readFileSync(translationsPath, "utf8");
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
}).outputText;
const helperModule = { exports: {} };
new Function("module", "exports", compiled)(helperModule, helperModule.exports);
const { resolveInstallmentReceiptActorName } = helperModule.exports;

const addaId = "adda-a";
const actorId = "user-a";
const fallback = "Authorized User";

assert.equal(resolveInstallmentReceiptActorName(actorId, addaId, {
  id: actorId,
  full_name: "Amina Admin",
  role: "adda_admin",
  adda_id: addaId,
}, fallback), "Amina Admin", "Adda Admin creator name resolves");
assert.equal(resolveInstallmentReceiptActorName(actorId, addaId, {
  id: actorId,
  full_name: "Bilal Operator",
  role: "operator",
  adda_id: addaId,
}, fallback), "Bilal Operator", "Operator/Employee creator name resolves");
assert.equal(resolveInstallmentReceiptActorName(actorId, addaId, null, fallback), fallback,
  "missing or RLS-hidden profile uses a clean fallback");
assert.equal(resolveInstallmentReceiptActorName(actorId, addaId, {
  id: actorId,
  full_name: "   ",
  role: "operator",
  adda_id: addaId,
}, fallback), fallback, "blank profile name uses a clean fallback");
assert.equal(resolveInstallmentReceiptActorName(actorId, addaId, {
  id: actorId,
  full_name: "Other Adda User",
  role: "adda_admin",
  adda_id: "adda-b",
}, fallback), fallback, "cross-Adda profile name is rejected");
assert.equal(resolveInstallmentReceiptActorName(actorId, addaId, {
  id: "different-user",
  full_name: "Wrong User",
  role: "operator",
  adda_id: addaId,
}, fallback), fallback, "mismatched profile ID is rejected");
assert.equal(resolveInstallmentReceiptActorName(actorId, addaId, {
  id: actorId,
  full_name: "Super Admin",
  role: "super_admin",
  adda_id: null,
}, fallback), "Super Admin", "authorized Super Admin creator resolves for selected Adda");

assert.match(component, /usePrintAddaName\(addaId,\s*language\)/,
  "Powered by name comes from the existing RLS-backed active-Adda print resolver");
assert.match(component, /\.from\("profiles"\)\s*\.select\("id,full_name,role,adda_id"\)\s*\.in\("id",\s*actorIds\)/,
  "creator profiles are read using the authenticated client and scoped to creator IDs returned for this Adda");
assert.match(component, /created_by_name:\s*resolveInstallmentReceiptActorName/,
  "creator name is projected only after Adda/profile identity checks");
assert.match(component, /payment\.created_by_name\s*\|\|\s*t\("petrolPumpPayments\.vehicleDiesel\.authorizedUser"\)/,
  "receipt history never falls back to the raw creator UUID");
assert.match(component, /\[t\("petrolPumpPayments\.vehicleDiesel\.poweredBy"\),\s*activeAddaName\]/,
  "printed receipt footer uses the active Adda name");
assert.doesNotMatch(component, /payment\.created_by\s*\?\?\s*["']—["']/,
  "raw UUID is not rendered as the creator label");
assert.match(translations, /authorizedUser:\s*"Authorized User"[\s\S]*?poweredBy:\s*"Powered by"/,
  "English identity and branding labels are present");
assert.match(translations, /authorizedUser:\s*"مجاز صارف"[\s\S]*?poweredBy:\s*"بذریعہ"/,
  "Urdu identity and branding labels are present");

console.log("PASS 15/15 Petrol Pump installment receipt identity checks");
