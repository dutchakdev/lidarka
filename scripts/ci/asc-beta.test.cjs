// node --test scripts/ci/*.test.cjs
// The TestFlight public beta (config/app-store/testflight.json) against App Store Connect's limits and
// the beta's rules, and scripts/ci/asc-beta.cjs's plan, apply, candidate and submit against a fake
// App Store Connect.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { Connect, defaultVariant } = require("./asc-listing.cjs");
const { LIMITS, YES, candidate, loadBeta, maskContact, maskEmail, maskPhone, problems, submit, sync } = require("./asc-beta.cjs");

const ROOT = path.resolve(__dirname, "../..");
const BASE = "https://dutchakdev.github.io/lidarka";
const chars = (s) => [...s].length;

test("the beta is within App Store Connect's limits, the listing's rules and the code's variant", () => {
  const b = loadBeta();
  assert.deepEqual(problems(b), []);
  assert.equal(b.variant, defaultVariant());
  assert.deepEqual(b.locales.map((x) => x.locale).sort(), ["en-US", "uk"]);
  for (const x of b.locales) {
    assert.ok(chars(x.description) <= 4000, `${x.locale} description`);
    assert.ok(chars(x.whatsNew) <= 4000, `${x.locale} what to test`);
    assert.equal(x.feedbackEmail, "lidarka@aws.ci");
    const prefix = x.locale === "uk" ? `${BASE}/uk` : BASE;
    assert.equal(x.marketingUrl, `${prefix}/`);
    assert.equal(x.privacyPolicyUrl, `${prefix}/privacy/`);
    // Honest about TestFlight purchases, and a beta of 1.0.
    assert.match(x.description, x.locale === "uk" ? /гроші не списуються/ : /not charged/);
    assert.match(x.description, x.locale === "uk" ? /публічна бета Lidarka 1\.0/ : /public beta of Lidarka 1\.0/);
  }
  assert.ok(chars(b.review.notes) <= 4000);
  assert.equal(b.review.demoAccountRequired, false);
  assert.match(b.review.notes, /Try the viewer/);
  assert.match(b.review.notes, /sandbox/);
  assert.deepEqual(b.group, { name: "Public beta", publicLinkEnabled: true, publicLinkLimitEnabled: true, publicLinkLimit: 10000, feedbackEnabled: true });
  assert.deepEqual(LIMITS, { description: 4000, whatsNew: 4000, notes: 4000, publicLinkLimit: 10000 });
});

test("problems: each limit, forbidden word and rule is caught", () => {
  const bad = structuredClone(loadBeta());
  bad.locales[0].description = "An open-source scanner, accurate to ±2 mm.";
  bad.locales[0].whatsNew = "x".repeat(4001);
  bad.locales[1].description = "Режим кімнати й застосунок для Mac.";
  bad.locales[1].feedbackEmail = "lidarka";
  bad.locales[1].privacyPolicyUrl = "http://example.com/";
  bad.review.notes = "Then <where the AI action is>.";
  bad.review.demoAccountRequired = true;
  bad.group.publicLinkLimit = 20000;
  bad.variant = "noai";
  const found = problems(bad, { variant: "ai", locales: ["en-US", "uk"] }).join("\n");
  for (const want of [
    /variant: the beta texts are written for "noai", the code ships "ai"/,
    /en-US description: says "open-source"/,
    /en-US description: says "±"/,
    /en-US what to test: 4001 characters, the limit is 4000/,
    /uk description: says "Режим кімнати"/,
    /uk feedbackEmail: not an email address/,
    /uk privacyPolicyUrl: not an https URL/,
    /beta review notes: a placeholder is left/,
    /review\.demoAccountRequired: not false/,
    /group publicLinkLimit: not a whole number from 1 to 10000/,
  ]) {
    assert.match(found, want);
  }
  assert.match(problems({ ...bad, locales: bad.locales.slice(0, 1) }, { variant: "noai", locales: ["en-US", "uk"] }).join("\n"), /locales: en-US, the listing's are en-US,uk/);
  for (const s of ["Room mode", "a Mac companion", "within 4mm", "±4 мм", "macOS"]) {
    const one = structuredClone(loadBeta());
    one.locales[0].whatsNew = s;
    assert.notDeepEqual(problems(one), [], s);
  }
});

test("the contact is masked: never a whole phone, email or name", () => {
  assert.equal(maskPhone("+380 67 123 4047"), "+380…047");
  assert.equal(maskPhone("+380671234047"), "+380…047");
  assert.equal(maskPhone("12345"), "…");
  assert.equal(maskEmail("someone@example.com"), "…@example.com");
  const shown = maskContact({ contactFirstName: "Roman", contactLastName: "Dutchak", contactPhone: "+380671234047", contactEmail: "someone@example.com" });
  assert.equal(shown, "R… D…, phone +380…047, email …@example.com");
  for (const secret of ["Roman", "Dutchak", "671234", "someone"]) assert.ok(!shown.includes(secret), secret);
});

test("the doc points to the beta's config instead of copying its texts", () => {
  const doc = fs.readFileSync(path.join(ROOT, "docs/release/testflight-beta.md"), "utf8");
  assert.match(doc, /config\/app-store\/testflight\.json/);
  const b = loadBeta();
  for (const x of b.locales) assert.ok(!doc.includes(x.description.split("\n")[0]), `${x.locale}: the description's first line is copied in the doc`);
  assert.ok(!doc.includes(b.review.notes.split("\n")[0]), "the review notes are copied in the doc");
});

// ---------------------------------------------------------------------------------------------------
// An App Store candidate: tags and the dispatcher's logs.

test("candidate: an App Store tag or appstore log; a TestFlight tag never; nothing needs the flag", () => {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "lk-beta-git-"));
  try {
    const g = (...args) => execFileSync("git", ["-C", repo, ...args], { stdio: "ignore", env: { ...process.env, GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t" } });
    g("init", "-q");
    g("commit", "-q", "--allow-empty", "-m", "c");
    g("tag", "-a", "-m", "App Store 1.0.0 (202612120900)", "build/202612120900");
    g("tag", "-a", "-m", "TestFlight 0.15.0 (202612072134)", "build/202612072134");
    const logs = path.join(repo, "build/remote");
    fs.mkdirSync(logs, { recursive: true });
    fs.writeFileSync(path.join(logs, "20261211T154650Z-appstore.log"), `remote-xcode: appstore at ${"a".repeat(40)} (log: …)\ntestflight: OK: build 202612111547\n`);
    fs.writeFileSync(path.join(logs, "20261211T100000Z-testflight.log"), `remote-xcode: testflight at ${"b".repeat(40)} (log: …)\ntestflight: OK: build 202612111000\n`);
    const at = { root: repo, dirs: [logs] };
    assert.equal(candidate("202612120900", at).ok, true);
    assert.match(candidate("202612120900", at).how, /tag build\/202612120900: "App Store 1\.0\.0/);
    assert.match(candidate("202612111547", at).how, /20261211T154650Z-appstore\.log/);
    for (const yes of [false, true]) {
      const r = candidate("202612072134", { ...at, yes });
      assert.equal(r.ok, false, "a TestFlight build, even with the flag");
      assert.match(r.why, /says "TestFlight 0\.15\.0/);
    }
    assert.equal(candidate("202612111000", at).ok, false, "a testflight job's log is no evidence");
    assert.match(candidate("202612111000", at).why, new RegExp(YES));
    assert.equal(candidate("202612111000", { ...at, yes: true }).ok, true);
    assert.equal(candidate("12a", at).ok, false);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

// ---------------------------------------------------------------------------------------------------
// A fake App Store Connect: the TestFlight resources, as the app record had them (2026-12-11).

const CONTACT = { contactFirstName: "Roman", contactLastName: "Dutchak", contactPhone: "+380671234047", contactEmail: "someone@example.com" };

function fakeConnect(bundleId, { refuseLinkUntilApproved = false } = {}) {
  let next = 1;
  const newId = () => `id${next++}`;
  const db = {
    app: { id: "app", attributes: { bundleId, name: "Lidarka", primaryLocale: "en-US" } },
    locs: [],
    review: { id: "brd", attributes: { contactFirstName: null, contactLastName: null, contactPhone: null, contactEmail: null, demoAccountName: null, demoAccountPassword: null, demoAccountRequired: false, notes: null } },
    versions: [{ id: "v", attributes: { platform: "IOS", versionString: "1.0.0", appStoreState: "PREPARE_FOR_SUBMISSION" } }],
    storeReview: { id: "rd", attributes: { ...CONTACT, notes: "store notes", demoAccountRequired: false } },
    groups: [{ id: "main", attributes: { name: "main", isInternalGroup: true, feedbackEnabled: true, publicLinkEnabled: null, publicLinkLimitEnabled: null, publicLinkLimit: null, publicLink: null } }],
    members: new Map(),
    builds: [
      { id: "b15", attributes: { version: "202612072134", processingState: "VALID", expired: false }, pre: "0.15.0", external: "READY_FOR_BETA_SUBMISSION" },
      { id: "b16", attributes: { version: "202612111547", processingState: "VALID", expired: false }, pre: "0.16.0", external: "READY_FOR_BETA_SUBMISSION" },
      { id: "bproc", attributes: { version: "202612111600", processingState: "PROCESSING", expired: false }, pre: "0.16.0", external: "PROCESSING" },
      { id: "bold", attributes: { version: "202611010000", processingState: "VALID", expired: true }, pre: "0.1.0", external: "EXPIRED" },
    ],
    buildLocs: [],
    submissions: [],
  };
  const calls = [];
  const ok = (data, extra = {}) => ({ data, links: {}, ...extra });
  const notFound = () => Object.assign(new Error("→ HTTP 404: NOT_FOUND"), { status: 404 });
  const group = (id) => db.groups.find((g) => g.id === id);
  const build = (id) => db.builds.find((b) => b.id === id);
  const approved = () => db.builds.some((b) => b.external === "BETA_APPROVED");
  const routes = [
    ["GET", /^\/v1\/apps\?filter\[bundleId\]=/, () => ok([db.app])],
    ["GET", /^\/v1\/apps\/app\/betaAppLocalizations/, () => ok(db.locs)],
    ["POST", /^\/v1\/betaAppLocalizations$/, (b) => { const x = { id: newId(), attributes: { ...b.data.attributes } }; db.locs.push(x); return ok(x); }],
    ["PATCH", /^\/v1\/betaAppLocalizations\/(\w+)$/, (b, m) => { const x = db.locs.find((i) => i.id === m[1]); Object.assign(x.attributes, b.data.attributes); return ok(x); }],
    ["GET", /^\/v1\/apps\/app\/betaAppReviewDetail$/, () => ok(db.review)],
    // As App Store Connect: a PATCH without the whole contact is HTTP 409.
    ["PATCH", /^\/v1\/betaAppReviewDetails\/brd$/, (b) => {
      const a = b.data.attributes;
      if (!["contactFirstName", "contactLastName", "contactPhone", "contactEmail"].every((k) => a[k])) throw Object.assign(new Error("PATCH /v1/betaAppReviewDetails/brd → HTTP 409: ENTITY_ERROR.ATTRIBUTE.REQUIRED"), { status: 409 });
      return (Object.assign(db.review.attributes, a), ok(db.review));
    }],
    ["GET", /^\/v1\/apps\/app\/appStoreVersions/, () => ok(db.versions)],
    ["GET", /^\/v1\/appStoreVersions\/v\/appStoreReviewDetail$/, () => { if (!db.storeReview) throw notFound(); return ok(db.storeReview); }],
    ["GET", /^\/v1\/apps\/app\/betaGroups/, () => ok(db.groups)],
    ["POST", /^\/v1\/betaGroups$/, (b) => {
      assert.equal(b.data.relationships.app.data.id, "app");
      const g = { id: newId(), attributes: { isInternalGroup: false, publicLinkEnabled: false, publicLinkLimitEnabled: false, publicLinkLimit: null, publicLink: null, ...b.data.attributes } };
      db.groups.push(g);
      return ok(g);
    }],
    ["PATCH", /^\/v1\/betaGroups\/(\w+)$/, (b, m) => {
      const g = group(m[1]);
      if (refuseLinkUntilApproved && b.data.attributes.publicLinkEnabled && !approved()) throw Object.assign(new Error("PATCH /v1/betaGroups → HTTP 409: STATE_ERROR"), { status: 409 });
      Object.assign(g.attributes, b.data.attributes);
      if (g.attributes.publicLinkEnabled) g.attributes.publicLink = `https://testflight.apple.com/join/${g.id}`;
      return ok(g);
    }],
    ["GET", /^\/v1\/betaGroups\/(\w+)$/, (b, m) => ok(group(m[1]))],
    ["GET", /^\/v1\/betaGroups\/(\w+)\/builds/, (b, m) => ok([...(db.members.get(m[1]) ?? [])].map((id) => ({ id, attributes: { version: build(id).attributes.version } })))],
    ["POST", /^\/v1\/betaGroups\/(\w+)\/relationships\/builds$/, (b, m) => {
      const set = db.members.get(m[1]) ?? new Set();
      for (const d of b.data) set.add(d.id);
      db.members.set(m[1], set);
      return null;
    }],
    ["GET", /^\/v1\/builds\?filter\[app\]=app&filter\[version\]=(\d+)&/, (b, m) => {
      const found = db.builds.filter((x) => x.attributes.version === m[1]);
      return ok(
        found.map((x) => ({ id: x.id, attributes: x.attributes, relationships: { preReleaseVersion: { data: { type: "preReleaseVersions", id: `pre-${x.id}` } } } })),
        { included: found.map((x) => ({ type: "preReleaseVersions", id: `pre-${x.id}`, attributes: { version: x.pre } })) },
      );
    }],
    ["GET", /^\/v1\/builds\/(\w+)\/buildBetaDetail$/, (b, m) => ok({ id: `d-${m[1]}`, attributes: { externalBuildState: build(m[1]).external } })],
    ["GET", /^\/v1\/builds\/(\w+)\/betaAppReviewSubmission$/, (b, m) => { const s = db.submissions.find((x) => x.build === m[1]); if (!s) throw notFound(); return ok(s); }],
    ["GET", /^\/v1\/builds\/(\w+)\/betaBuildLocalizations/, (b, m) => ok(db.buildLocs.filter((x) => x.build === m[1]))],
    ["POST", /^\/v1\/betaBuildLocalizations$/, (b) => { const x = { id: newId(), build: b.data.relationships.build.data.id, attributes: { ...b.data.attributes } }; db.buildLocs.push(x); return ok(x); }],
    ["PATCH", /^\/v1\/betaBuildLocalizations\/(\w+)$/, (b, m) => { const x = db.buildLocs.find((i) => i.id === m[1]); Object.assign(x.attributes, b.data.attributes); return ok(x); }],
    // As App Store Connect: a build's betaGroups relationship is CREATE and DELETE only.
    ["GET", /^\/v1\/builds\/(\w+)\/betaGroups/, () => { throw Object.assign(new Error("GET /v1/builds/…/betaGroups → HTTP 403: FORBIDDEN_ERROR"), { status: 403 }); }],
    ["POST", /^\/v1\/betaAppReviewSubmissions$/, (b) => {
      const id = b.data.relationships.build.data.id;
      const s = { id: newId(), build: id, attributes: { betaReviewState: "WAITING_FOR_REVIEW" } };
      db.submissions.push(s);
      build(id).external = "WAITING_FOR_BETA_REVIEW";
      return ok(s);
    }],
  ];
  const asc = {
    transient: () => false,
    async request(method, p, body) {
      calls.push(`${method} ${p.split("?")[0]}`);
      for (const [m, re, fn] of routes) {
        const match = re.exec(p);
        if (m === method && match) return structuredClone(fn(body, match));
      }
      throw new Error(`fake App Store Connect: no route for ${method} ${p}`);
    },
  };
  return { asc, db, calls };
}

async function quiet(fn) {
  const lines = [];
  const write = process.stdout.write;
  process.stdout.write = (s) => (lines.push(String(s)), true);
  try {
    const value = await fn();
    return { value, out: lines.join("") };
  } catch (error) {
    error.out = lines.join("");
    throw error;
  } finally {
    process.stdout.write = write;
  }
}

async function run(apply, b, fake) {
  const c = new Connect(apply, fake.asc, "asc-beta");
  const { out } = await quiet(() => sync(c, b));
  return { c, out };
}

async function submitRun(apply, b, fake, number) {
  const c = new Connect(apply, fake.asc, "asc-beta");
  const { out } = await quiet(() => submit(c, b, number, "a test"));
  return { c, out };
}

const writes = (calls) => calls.filter((call) => !call.startsWith("GET "));
const secrets = (out) => ["Roman", "Dutchak", "671234", "someone"].filter((s) => out.includes(s));

test("plan reads only; apply makes App Store Connect match; then plan finds nothing to change", async () => {
  const b = loadBeta();
  const fake = fakeConnect(b.bundleId);
  let r = await run(false, b, fake);
  assert.deepEqual(writes(fake.calls), [], "a plan only reads");
  assert.ok(r.c.changes >= 5, r.out);
  assert.match(r.out, /~ would en-US: add the locale/);
  assert.match(r.out, /~ would uk: add the locale/);
  assert.match(r.out, /~ would notes, sign-in and contact: notes <empty> → .*; contact <empty> <empty>, phone <empty>, email <empty> → R… D…, phone \+380…047, email …@example\.com \(from the App Store version 1\.0\.0\)/);
  assert.match(r.out, /~ would create the group "Public beta"/);
  assert.deepEqual(secrets(r.out), [], "the contact is never printed whole");

  fake.calls.length = 0;
  r = await run(true, b, fake);
  const { db } = fake;
  assert.ok(!writes(fake.calls).some((call) => /betaAppReviewSubmissions|betaBuildLocalizations|relationships\/builds|DELETE/.test(call)), "apply never submits, touches a build or deletes");
  assert.deepEqual(db.locs.map((x) => x.attributes.locale).sort(), ["en-US", "uk"]);
  const uk = db.locs.find((x) => x.attributes.locale === "uk").attributes;
  assert.equal(uk.privacyPolicyUrl, `${BASE}/uk/privacy/`);
  assert.equal(uk.marketingUrl, `${BASE}/uk/`);
  assert.equal(uk.feedbackEmail, "lidarka@aws.ci");
  assert.equal(uk.description, b.locales.find((x) => x.locale === "uk").description);
  assert.equal(db.review.attributes.notes, b.review.notes);
  assert.equal(db.review.attributes.demoAccountRequired, false);
  for (const k of Object.keys(CONTACT)) assert.equal(db.review.attributes[k], CONTACT[k], k);
  const pub = db.groups.find((g) => g.attributes.name === "Public beta");
  assert.equal(pub.attributes.isInternalGroup, false);
  assert.deepEqual(
    { e: pub.attributes.publicLinkEnabled, le: pub.attributes.publicLinkLimitEnabled, l: pub.attributes.publicLinkLimit, f: pub.attributes.feedbackEnabled },
    { e: true, le: true, l: 10000, f: true },
  );
  assert.match(r.out, /= public link: https:\/\/testflight\.apple\.com\/join\//);
  assert.deepEqual(secrets(r.out), []);
  assert.ok(db.groups.find((g) => g.id === "main").attributes.isInternalGroup, "the internal group is left as it is");

  fake.calls.length = 0;
  r = await run(false, b, fake);
  assert.equal(r.c.changes, 0, r.out);
  assert.deepEqual(writes(fake.calls), []);
  r = await run(true, b, fake);
  assert.equal(r.c.changes, 0, "apply again changes nothing");

  // A contact changed on the App Store version is copied again.
  fake.db.storeReview.attributes.contactPhone = "+380509990001";
  r = await run(false, b, fake);
  assert.equal(r.c.changes, 1, r.out);
  assert.match(r.out, /phone \+380…047, email …@example\.com → R… D…, phone \+380…001/);
});

test("apply: a public link App Store Connect refuses is reported, then set once a build is approved", async () => {
  const b = loadBeta();
  const fake = fakeConnect(b.bundleId, { refuseLinkUntilApproved: true });
  let r = await run(true, b, fake);
  assert.ok(r.c.todo.some((t) => /public link: App Store Connect refused it/.test(t)), r.out);
  assert.match(r.out, /= public link: none yet/);
  fake.db.builds[1].external = "BETA_APPROVED";
  r = await run(true, b, fake);
  assert.equal(r.c.changes, 1, r.out);
  assert.match(r.out, /= public link: https:\/\/testflight\.apple\.com\/join\//);
  r = await run(false, b, fake);
  assert.equal(r.c.changes, 0, r.out);
});

test("apply without a contact on the App Store version: reported, never invented", async () => {
  const b = loadBeta();
  const fake = fakeConnect(b.bundleId);
  fake.db.storeReview.attributes.contactPhone = null;
  const r = await run(true, b, fake);
  assert.ok(r.c.todo.some((t) => /beta contact: empty/.test(t)), r.out);
  assert.equal(fake.db.review.attributes.contactFirstName, null);
});

test("submit: refused before any change when apply has not run, or the build is not ready", async () => {
  const b = loadBeta();
  const fake = fakeConnect(b.bundleId);
  await assert.rejects(submitRun(true, b, fake, "202612111547"), /refused: test information of en-US, uk is not the repository's: run beta apply first/);
  assert.deepEqual(writes(fake.calls), []);

  await run(true, b, fake);
  fake.calls.length = 0;
  for (const [number, why] of [
    ["202612119999", /has no build 202612119999/],
    ["202612111600", /is PROCESSING, not VALID/],
    ["202611010000", /has expired/],
  ]) {
    await assert.rejects(submitRun(true, b, fake, number), why, number);
  }
  fake.db.builds[1].external = "BETA_APPROVED";
  await assert.rejects(submitRun(true, b, fake, "202612111547"), /BETA_APPROVED: approved already/);
  fake.db.builds[1].external = "BETA_REJECTED";
  await assert.rejects(submitRun(true, b, fake, "202612111547"), /BETA_REJECTED, not READY_FOR_BETA_SUBMISSION \(rejected/);
  fake.db.builds[1].external = "READY_FOR_BETA_SUBMISSION";
  fake.db.review.attributes.contactPhone = null;
  await assert.rejects(submitRun(true, b, fake, "202612111547"), /contact has contactPhone empty/);
  assert.deepEqual(writes(fake.calls), [], "a refusal changes nothing");
});

test("submit: What to Test, the group, the submission, the public link; dry-run only reads; never twice", async () => {
  const b = loadBeta();
  const fake = fakeConnect(b.bundleId);
  await run(true, b, fake);
  fake.calls.length = 0;

  let r = await submitRun(false, b, fake, "202612111547");
  assert.deepEqual(writes(fake.calls), [], "--dry-run only reads");
  assert.equal(r.c.changes, 4, r.out);
  assert.match(r.out, /~ would submit build 0\.16\.0 \(202612111547\) for Beta App Review/);

  r = await submitRun(true, b, fake, "202612111547");
  const { db } = fake;
  assert.deepEqual(
    db.buildLocs.filter((x) => x.build === "b16").map((x) => [x.attributes.locale, x.attributes.whatsNew]).sort(),
    b.locales.map((x) => [x.locale, x.whatsNew]).sort(),
  );
  const pub = db.groups.find((g) => g.attributes.name === "Public beta");
  assert.ok(db.members.get(pub.id).has("b16"));
  assert.deepEqual(db.submissions.map((s) => s.build), ["b16"]);
  assert.equal(db.builds[0].external, "READY_FOR_BETA_SUBMISSION", "no other build is touched");
  assert.match(r.out, /public link: https:\/\/testflight\.apple\.com\/join\//);
  assert.ok(!fake.calls.some((call) => /DELETE|PATCH \/v1\/builds/.test(call)));

  fake.calls.length = 0;
  await assert.rejects(submitRun(true, b, fake, "202612111547"), /submitted for Beta App Review already \(WAITING_FOR_REVIEW\)/);
  assert.deepEqual(writes(fake.calls), []);
});
