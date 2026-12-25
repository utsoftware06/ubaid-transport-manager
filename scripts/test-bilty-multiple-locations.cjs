const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const ts = require("typescript");

const root = path.resolve(__dirname, "..");
const helperPath = path.join(root, "src/components/bilty/locationStops.ts");
const helperSource = fs.readFileSync(helperPath, "utf8");
const compiled = ts.transpileModule(helperSource, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
}).outputText;
const helperModule = { exports: {} };
new Function("exports", "require", "module", compiled)(helperModule.exports, require, helperModule);
const {
  addBiltyLocationDraft,
  biltyLocationIds,
  biltyLocationNames,
  formatBiltyLocationNames,
  removeBiltyLocationDraft,
  restoreBiltyLocationDrafts,
  validateBiltyLocationDrafts,
} = helperModule.exports;

function location(clientId, id, name = id) {
  return { clientId, locationId: id, search: name };
}

function pass(name, callback) {
  callback();
  console.log(`PASS ${name}`);
}

pass("one location per side validates and retains first-location compatibility order", () => {
  const from = [location("from-1", "F1", "Lahore")];
  const to = [location("to-1", "T1", "Karachi")];
  assert.equal(validateBiltyLocationDrafts(from), null);
  assert.equal(validateBiltyLocationDrafts(to), null);
  assert.deepEqual(biltyLocationIds(from), ["F1"]);
  assert.deepEqual(biltyLocationIds(to), ["T1"]);
});

pass("repeated add supports 2, 3 and larger ordered location lists independently", () => {
  let from = [location("from-1", "F1", "Lahore")];
  let to = [location("to-1", "T1", "Karachi")];
  from = addBiltyLocationDraft(from, "from", "2");
  from[1] = location("from-2", "F2", "Multan");
  to = addBiltyLocationDraft(to, "to", "2");
  to[1] = location("to-2", "T2", "Hyderabad");
  from = addBiltyLocationDraft(from, "from", "3");
  from[2] = location("from-3", "F3", "Sukkur");
  to = addBiltyLocationDraft(to, "to", "3");
  to[2] = location("to-3", "T3", "Quetta");
  from = addBiltyLocationDraft(from, "from", "4");
  from[3] = location("from-4", "F4", "Peshawar");
  assert.deepEqual(biltyLocationIds(from), ["F1", "F2", "F3", "F4"]);
  assert.deepEqual(biltyLocationIds(to), ["T1", "T2", "T3"]);
  assert.equal(validateBiltyLocationDrafts(from), null);
  assert.equal(validateBiltyLocationDrafts(to), null);
});

pass("removing an additional row preserves order and never removes the final row", () => {
  const rows = [location("a", "F1"), location("b", "F2"), location("c", "F3")];
  assert.deepEqual(biltyLocationIds(removeBiltyLocationDraft(rows, "b")), ["F1", "F3"]);
  assert.deepEqual(removeBiltyLocationDraft([rows[0]], "a"), [rows[0]]);
});

pass("empty rows and duplicate IDs are rejected before RPC persistence", () => {
  assert.equal(validateBiltyLocationDrafts([]), "required");
  assert.equal(validateBiltyLocationDrafts([location("a", "F1"), { clientId: "b", locationId: "", search: "" }]), "empty-row");
  assert.equal(validateBiltyLocationDrafts([location("a", "F1"), location("b", "F1")]), "duplicate");
});

pass("editing restores all persisted rows sorted by saved sequence", () => {
  const bilty = {
    id: "B1",
    from_location_id: "F1",
    to_location_id: "T1",
    from_city: "Legacy From",
    to_city: "Legacy To",
    location_stops: [
      { location_side: "from", sequence_no: 3, location_id: "F3", location: { name: "Sukkur" } },
      { location_side: "from", sequence_no: 1, location_id: "F1", location: { name: "Lahore" } },
      { location_side: "from", sequence_no: 2, location_id: "F2", location: { name: "Multan" } },
    ],
  };
  assert.deepEqual(biltyLocationIds(restoreBiltyLocationDrafts(bilty, "from")), ["F1", "F2", "F3"]);
  assert.deepEqual(restoreBiltyLocationDrafts(bilty, "to").map((row) => row.search), ["Legacy To"]);
});

pass("legacy single-location records remain readable and editable", () => {
  const oldBilty = {
    id: "OLD",
    from_location_id: "F1",
    to_location_id: "T1",
    from_city: "Lahore",
    to_city: "Karachi",
    from_location: { id: "F1", name: "Lahore" },
    to_location: { id: "T1", name: "Karachi" },
  };
  assert.deepEqual(restoreBiltyLocationDrafts(oldBilty, "from").map((row) => row.locationId), ["F1"]);
  assert.deepEqual(restoreBiltyLocationDrafts(oldBilty, "to").map((row) => row.locationId), ["T1"]);
  assert.deepEqual(biltyLocationNames(oldBilty, "from"), ["Lahore"]);
  assert.deepEqual(biltyLocationNames(oldBilty, "to"), ["Karachi"]);
});

pass("location summaries keep entered order for lists, details and print output", () => {
  const bilty = {
    id: "B2",
    from_city: "Lahore → Multan",
    to_city: "Quetta",
    location_stops: [
      { location_side: "from", sequence_no: 1, location_id: "F1", location: { name: "Lahore" } },
      { location_side: "from", sequence_no: 2, location_id: "F2", location: { name: "Multan" } },
    ],
  };
  assert.equal(formatBiltyLocationNames(biltyLocationNames(bilty, "from")), "Lahore → Multan");
  assert.equal(formatBiltyLocationNames(biltyLocationNames(bilty, "to")), "Quetta");
});

pass("multiple Bilties in one Movement Group retain separate route sequences", () => {
  const group = [
    { id: "OUT", from_city: "Lahore → Multan", to_city: "Karachi", location_stops: [
      { location_side: "from", sequence_no: 1, location_id: "F1", location: { name: "Lahore" } },
      { location_side: "from", sequence_no: 2, location_id: "F2", location: { name: "Multan" } },
    ] },
    { id: "RET", from_city: "Karachi", to_city: "Sukkur → Lahore", location_stops: [
      { location_side: "to", sequence_no: 1, location_id: "T1", location: { name: "Sukkur" } },
      { location_side: "to", sequence_no: 2, location_id: "T2", location: { name: "Lahore" } },
    ] },
  ];
  assert.equal(formatBiltyLocationNames(biltyLocationNames(group[0], "from")), "Lahore → Multan");
  assert.equal(formatBiltyLocationNames(biltyLocationNames(group[1], "to")), "Sukkur → Lahore");
});

const read = (relative) => fs.readFileSync(path.join(root, relative), "utf8");
const manager = read("src/components/bilty/BiltyManager.tsx");
const migration = read("supabase/migrations/202612230001_bilty_multiple_ordered_locations.sql");
const preflight = read("supabase/preflight/20261223_bilty_multiple_ordered_locations_preflight.sql");
const verifier = read("supabase/preflight/20261223_bilty_multiple_ordered_locations_post_verify.sql");
const atomicMigration = read("supabase/migrations/202612230002_bilty_atomic_ordered_location_save.sql");
const atomicPreflight = read("supabase/preflight/20261223_bilty_atomic_ordered_location_save_preflight.sql");
const atomicVerifier = read("supabase/preflight/20261223_bilty_atomic_ordered_location_save_post_verify.sql");

pass("Bilty create/edit uses ordered From and To rows in one protected RPC", () => {
  assert.match(manager, /LocationSearchField[\s\S]*?form\[key\]/);
  assert.match(manager, /rpc\("save_bilty_with_ordered_locations"/);
  assert.doesNotMatch(manager, /rpc\("save_bilty_location_stops"/);
  assert.match(manager, /p_from_location_ids:\s*biltyLocationIds\(form\.fromLocations\)/);
  assert.match(manager, /p_to_location_ids:\s*biltyLocationIds\(form\.toLocations\)/);
  assert.match(manager, /p_bilty_header:\s*\{[\s\S]*p_from_location_id:\s*form\.fromLocations\[0\]/);
  assert.match(manager, /bilty_location_stops/);
  assert.match(manager, /restoreBiltyLocationDrafts\(bilty, "from"\)/);
  assert.match(manager, /restoreBiltyLocationDrafts\(bilty, "to"\)/);
});

pass("atomic wrapper runs header before locations and propagates location failures", () => {
  const functionStart = atomicMigration.indexOf("AS $function$");
  const headerCall = atomicMigration.indexOf("public.save_bilty_with_items_v2(", functionStart);
  const locationCall = atomicMigration.indexOf("public.save_bilty_location_stops(", functionStart);
  assert.ok(headerCall >= 0 && locationCall > headerCall);
  assert.match(atomicMigration, /SECURITY INVOKER/);
  assert.match(atomicMigration, /SET search_path=''/);
  assert.doesNotMatch(atomicMigration.slice(atomicMigration.indexOf("AS $function$"), atomicMigration.indexOf("$function$;", atomicMigration.indexOf("AS $function$"))), /EXCEPTION\s+WHEN/i);
  assert.match(atomicMigration, /RAISE EXCEPTION 'BILTY_ATOMIC_LOCATION_POSTCONDITION_FAILED'/);
});

pass("migration protects tenant reads, prevents direct writes, and preserves old scalar fields", () => {
  assert.match(migration, /ENABLE ROW LEVEL SECURITY/);
  assert.match(migration, /FORCE ROW LEVEL SECURITY/);
  assert.match(migration, /bilty_location_stops_same_adda_read/);
  assert.match(migration, /FROM PUBLIC, anon, authenticated/);
  assert.match(migration, /GRANT SELECT ON TABLE public\.bilty_location_stops TO authenticated/);
  assert.match(migration, /ut_other_adda_authorize/);
  assert.match(migration, /SET from_location_id=p_from_location_ids\[1\]/);
  assert.match(migration, /SET route=v_from_city/);
  assert.match(migration, /INSERT INTO public\.bilty_location_stops/);
});

pass("migration has separate read-only preflight and post-verifier sources", () => {
  assert.match(preflight, /SELECT check_name, passed, evidence/);
  assert.match(preflight, /to_regprocedure/);
  assert.match(verifier, /SELECT check_name, passed, evidence/);
  assert.match(verifier, /has_function_privilege/);
  assert.match(verifier, /RLS is enabled and forced/);
});

pass("atomic migration has dependency preflight and security post-verification", () => {
  assert.match(atomicPreflight, /save_bilty_with_items_v2/);
  assert.match(atomicPreflight, /save_bilty_location_stops/);
  assert.match(atomicPreflight, /save_bilty_with_ordered_locations/);
  assert.match(atomicVerifier, /authenticated-only/);
  assert.match(atomicVerifier, /existing writers retain their original authorization contracts/);
  assert.match(atomicVerifier, /ordered locations remain tenant-scoped/);
});

console.log("Bilty multiple location checks: 13/13 PASS");
