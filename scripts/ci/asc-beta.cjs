#!/usr/bin/env node
// The TestFlight public beta of Lidarka, from the repository into App Store Connect
// (docs/release/testflight-beta.md).
//   node scripts/ci/asc-beta.cjs check        the beta texts alone, against App Store Connect's limits
//                       and the listing's rules; no network
//   node scripts/ci/asc-beta.cjs plan         what differs between the repository and App Store
//                       Connect's TestFlight pages; reads only (GET), changes nothing
//   node scripts/ci/asc-beta.cjs apply        makes them match; run again, it changes nothing
//   node scripts/ci/asc-beta.cjs candidate <build> [--yes-this-is-an-appstore-build]
//                       whether build <build> is an App Store candidate (below); no network
//   node scripts/ci/asc-beta.cjs submit <build> [--dry-run] [--yes-this-is-an-appstore-build]
//                       submits that one build for Beta App Review; --dry-run only reads
// - The beta: config/app-store/testflight.json and the text files beside it (config/app-store/
//   testflight/). Its `variant` must be the code's (ReleaseScope.current.aiProcessing), as the listing's.
// - plan / apply set: Test Information per locale (beta app localizations: description, feedback
//   email, marketing and privacy policy URLs; created when missing); Beta App Review information (the
//   notes, sign-in required: no, and the contact: first and last name, phone and email COPIED from
//   the editable App Store version's App Review Information whenever the beta's differ or are empty;
//   printed masked, never stored here); the external group "Public beta" (created when missing:
//   feedback on, then the public link, its limit on and the limit). A public link App Store Connect
//   refuses (HTTP 409 / 422, possibly until a first build is approved) is reported, not a failure; apply or
//   submit sets it later. They never submit, never touch a build, never delete anything.
// - submit <build>: the separate, explicit step (the owner's OK first). It refuses, changing nothing:
//   a build that is not an App Store candidate; a build not found, not VALID or expired; a build
//   already submitted, in review, approved or rejected for the beta; Test Information or Beta App
//   Review information not as plan / apply leave them, or no group. Then: the build's What to Test
//   per locale (`whatsNew`), the build into "Public beta", and the Beta App Review submission. It
//   prints the public link at the end.
// - An App Store candidate is a build made by `run testflight --appstore` (without the internal tools;
//   docs/dev/releasing.md). App Store Connect cannot tell; the repository can: the tag build/<N> says
//   "App Store <version> (<N>)", or a dispatcher log build/remote/*-appstore.log (this checkout's or
//   the main worktree's) holds `testflight: OK: build <N>`. A tag that says "TestFlight …" (a build
//   with the internal tools) is refused even with the flag; with no tag and no log at all
//   --yes-this-is-an-appstore-build is needed. The remote dispatcher runs `candidate` on the dev host
//   and passes the flag to the build Mac, whose clone has neither tags nor logs.
// - Key: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH in the environment (scripts/ci/beta.sh loads and
//   masks them). Retries as asc-listing.cjs (its Connect): HTTP 429, 5xx and network errors, 6 times;
//   a POST only after a 429.
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { Connect, EDITABLE_VERSION, FORBIDDEN, PLACEHOLDER, bundleId, chars, defaultVariant, same, show, versionState } = require("./asc-listing.cjs");

const ROOT = path.resolve(__dirname, "../..");
const DIR = path.join(ROOT, "config/app-store");
const NAME = "asc-beta";
const YES = "--yes-this-is-an-appstore-build";
const say = (line) => process.stdout.write(`${NAME}: ${line}\n`);

// ---------------------------------------------------------------------------------------------------
// The beta (no network; the tests use these).

/** A field's text; a *.txt value is read from config/app-store/, without its final newline. */
function text(value) {
  if (typeof value === "string" && /^[\w/-]+\.txt$/.test(value)) return fs.readFileSync(path.join(DIR, value), "utf8").replace(/\s+$/, "");
  return value;
}

/** The beta as App Store Connect gets it. */
function loadBeta(file = path.join(DIR, "testflight.json")) {
  const raw = JSON.parse(fs.readFileSync(file, "utf8"));
  return {
    variant: raw.variant,
    bundleId: bundleId(),
    locales: Object.entries(raw.locales).map(([locale, l]) => ({
      locale,
      description: text(l.description),
      feedbackEmail: l.feedbackEmail,
      marketingUrl: l.marketingUrl,
      privacyPolicyUrl: l.privacyPolicyUrl,
      whatsNew: text(l.whatsNew),
    })),
    review: { demoAccountRequired: raw.review.demoAccountRequired, notes: text(raw.review.notes) },
    group: { ...raw.group },
  };
}

/** The listing's locales (config/app-store/listing.json): the beta has the same ones. */
const listingLocales = () => Object.keys(JSON.parse(fs.readFileSync(path.join(DIR, "listing.json"), "utf8")).locales);

const LIMITS = Object.freeze({ description: 4000, whatsNew: 4000, notes: 4000, publicLinkLimit: 10000 });
/**
 * What the beta never says, beyond the listing's words (FORBIDDEN): an accuracy in millimetres, Room
 * mode and a Mac companion are not in 1.0 (docs/release/app-store.md).
 */
const BETA_FORBIDDEN = /±|\b\d+(\.\d+)?\s?mm\b|\d\s?мм|\bmillimet|room mode|режим кімнати|\bmac(os)?\b|\bмак\b/i;
const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

/** Everything in the beta App Store Connect would refuse, or the listing's and the beta's rules forbid. */
function problems(b, { variant = defaultVariant(), locales = listingLocales() } = {}) {
  const out = [];
  const limit = (what, value, max) => {
    if (typeof value !== "string" || value.trim() === "") out.push(`${what}: empty`);
    else if (chars(value) > max) out.push(`${what}: ${chars(value)} characters, the limit is ${max}`);
  };
  const words = (what, value) => {
    if (typeof value !== "string") return;
    for (const re of [FORBIDDEN, BETA_FORBIDDEN]) if (re.test(value)) out.push(`${what}: says "${re.exec(value)[0]}"`);
    if (PLACEHOLDER.test(value)) out.push(`${what}: a placeholder is left: ${PLACEHOLDER.exec(value)[0]}`);
  };
  const https = (what, value) => {
    let ok = false;
    try {
      ok = new URL(value).protocol === "https:";
    } catch {}
    if (!ok) out.push(`${what}: not an https URL`);
  };
  if (b.variant !== variant) out.push(`variant: the beta texts are written for "${b.variant}", the code ships "${variant}" (ReleaseScope.current.aiProcessing): rewrite them`);
  const have = b.locales.map((x) => x.locale).sort().join(",");
  if (have !== [...locales].sort().join(",")) out.push(`locales: ${have}, the listing's are ${[...locales].sort().join(",")}`);
  for (const x of b.locales) {
    limit(`${x.locale} description`, x.description, LIMITS.description);
    limit(`${x.locale} what to test`, x.whatsNew, LIMITS.whatsNew);
    words(`${x.locale} description`, x.description);
    words(`${x.locale} what to test`, x.whatsNew);
    if (!EMAIL.test(x.feedbackEmail ?? "")) out.push(`${x.locale} feedbackEmail: not an email address`);
    https(`${x.locale} marketingUrl`, x.marketingUrl);
    https(`${x.locale} privacyPolicyUrl`, x.privacyPolicyUrl);
  }
  limit("beta review notes", b.review.notes, LIMITS.notes);
  words("beta review notes", b.review.notes);
  if (b.review.demoAccountRequired !== false) out.push("review.demoAccountRequired: not false (Lidarka has no sign-in)");
  const g = b.group;
  if (typeof g.name !== "string" || g.name.trim() === "") out.push("group name: empty");
  for (const k of ["publicLinkEnabled", "publicLinkLimitEnabled", "feedbackEnabled"]) if (typeof g[k] !== "boolean") out.push(`group ${k}: not true or false`);
  if (!Number.isInteger(g.publicLinkLimit) || g.publicLinkLimit < 1 || g.publicLinkLimit > LIMITS.publicLinkLimit) out.push(`group publicLinkLimit: not a whole number from 1 to ${LIMITS.publicLinkLimit}`);
  return out;
}

// ---------------------------------------------------------------------------------------------------
// The App Review contact, masked: never printed whole.

const CONTACT = ["contactFirstName", "contactLastName", "contactPhone", "contactEmail"];
const maskName = (v) => (v ? `${[...v][0]}…` : "<empty>");
function maskPhone(v) {
  if (!v) return "<empty>";
  const s = v.replace(/[\s().-]/g, "");
  return s.length < 8 ? "…" : `${s.slice(0, 4)}…${s.slice(-3)}`;
}
const maskEmail = (v) => (!v ? "<empty>" : v.includes("@") ? `…@${v.split("@").pop()}` : "…");
const maskContact = (a = {}) => `${maskName(a.contactFirstName)} ${maskName(a.contactLastName)}, phone ${maskPhone(a.contactPhone)}, email ${maskEmail(a.contactEmail)}`;

// ---------------------------------------------------------------------------------------------------
// An App Store candidate (no network).

function git(root, args) {
  try {
    return execFileSync("git", ["-C", root, ...args], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim();
  } catch {
    return "";
  }
}

/** The dispatcher's log folders: this checkout's build/remote/, and the main worktree's. */
function logDirs(root = ROOT) {
  const dirs = [path.join(root, "build/remote")];
  const common = git(root, ["rev-parse", "--path-format=absolute", "--git-common-dir"]);
  if (common && path.basename(common) === ".git") dirs.push(path.join(path.dirname(common), "build/remote"));
  return [...new Set(dirs.map((d) => path.resolve(d)))];
}

/**
 * Whether build <number> is an App Store candidate: { ok, how } or { ok: false, why } (the header).
 * `root`: the checkout whose tags are read; `dirs`: the dispatcher log folders.
 */
function candidate(number, { yes = false, root = ROOT, dirs = logDirs(root) } = {}) {
  if (!/^\d{1,18}$/.test(String(number))) return { ok: false, why: "the build number is not digits" };
  const tag = `build/${number}`;
  const subject = git(root, ["tag", "-l", "--format=%(contents:subject)", tag]);
  if (subject.startsWith("App Store ")) return { ok: true, how: `tag ${tag}: "${subject}"` };
  for (const dir of dirs) {
    let names = [];
    try {
      names = fs.readdirSync(dir).filter((n) => /-appstore\.log$/.test(n)).sort();
    } catch {
      continue;
    }
    for (const name of names) {
      const lines = fs.readFileSync(path.join(dir, name), "utf8").split("\n");
      if (/^remote-xcode: appstore at [0-9a-f]{40}\b/.test(lines[0] ?? "") && lines.includes(`testflight: OK: build ${number}`)) {
        return { ok: true, how: `the dispatcher's log ${name}: an appstore job, build ${number} VALID` };
      }
    }
  }
  if (subject) return { ok: false, why: `tag ${tag} says "${subject}": a TestFlight build, with the internal tools; only an App Store candidate (run testflight --appstore) goes to the public beta` };
  if (yes) return { ok: true, how: `${YES} (no tag ${tag} and no appstore log here to tell)` };
  return { ok: false, why: `nothing here says build ${number} is an App Store candidate (no tag ${tag}, no build/remote/*-appstore.log with it): pass ${YES} only for a build made by run testflight --appstore` };
}

// ---------------------------------------------------------------------------------------------------
// App Store Connect.

async function findApp(c, b) {
  const apps = await c.api("GET", `/v1/apps?filter[bundleId]=${encodeURIComponent(b.bundleId)}&fields[apps]=bundleId,name,primaryLocale`);
  const app = apps.data.find((a) => a.attributes.bundleId === b.bundleId);
  if (!app) throw new Error(`no App Store Connect record has the bundle id ${b.bundleId}`);
  c.say(`app ${app.id} (${app.attributes.name}), primary locale ${app.attributes.primaryLocale}, variant ${b.variant}`);
  return app;
}

/** The external group by name, or null; an internal group of that name is an error. */
async function findGroup(c, app, b) {
  const groups = (await c.all(`/v1/apps/${app.id}/betaGroups?limit=200`)).data;
  const group = groups.find((g) => g.attributes.name === b.group.name) ?? null;
  if (group?.attributes?.isInternalGroup) throw new Error(`the group "${b.group.name}" is an internal group: rename it in App Store Connect`);
  return { group, groups };
}

/** The group's public link settings; a refusal (409 / 422) is reported for later, not a failure. */
async function groupLink(c, b, group) {
  const want = { publicLinkEnabled: b.group.publicLinkEnabled, publicLinkLimitEnabled: b.group.publicLinkLimitEnabled, publicLinkLimit: b.group.publicLinkLimit };
  const d = Connect.diff(group?.attributes ?? {}, want);
  if (d.keys.length === 0) {
    c.same(`group "${b.group.name}" public link`, `on, limit ${b.group.publicLinkLimit}`);
    return group;
  }
  const attributes = Object.fromEntries(d.keys.map((k) => [k, want[k]]));
  const patched = await c.change(`group "${b.group.name}" public link`, d.text, async () => {
    try {
      return await c.api("PATCH", `/v1/betaGroups/${group.id}`, { data: { type: "betaGroups", id: group.id, attributes } });
    } catch (error) {
      if (error.status !== 409 && error.status !== 422) throw error;
      c.say(`    refused: ${error.message}`);
      c.todo.push(`public link: App Store Connect refused it for now (possibly until a first build is approved): run beta apply again once a build is approved`);
      return null;
    }
  });
  return patched?.data ?? group;
}

async function sync(c, b) {
  const app = await findApp(c, b);

  // Test Information.
  say("test information");
  const locs = (await c.all(`/v1/apps/${app.id}/betaAppLocalizations?limit=50`)).data;
  for (const x of b.locales) {
    const want = { description: x.description, feedbackEmail: x.feedbackEmail, marketingUrl: x.marketingUrl, privacyPolicyUrl: x.privacyPolicyUrl };
    const have = locs.find((h) => h.attributes.locale === x.locale);
    if (!have) {
      await c.change(`${x.locale}: add the locale`, `description (${chars(x.description)} characters), feedback email, marketing and privacy policy URLs`, () =>
        c.api("POST", "/v1/betaAppLocalizations", {
          data: { type: "betaAppLocalizations", attributes: { locale: x.locale, ...want }, relationships: { app: { data: { type: "apps", id: app.id } } } },
        }),
      );
      continue;
    }
    const d = Connect.diff(have.attributes, want);
    if (d.keys.length === 0) c.same(`${x.locale}: description, feedback email, marketing and privacy policy URLs`);
    else {
      const attributes = Object.fromEntries(d.keys.map((k) => [k, want[k]]));
      await c.change(`${x.locale}`, d.text, () => c.api("PATCH", `/v1/betaAppLocalizations/${have.id}`, { data: { type: "betaAppLocalizations", id: have.id, attributes } }));
    }
  }
  for (const h of locs) if (!b.locales.some((x) => x.locale === h.attributes.locale)) c.todo.push(`test information has a locale the beta has not: ${h.attributes.locale} (left as it is)`);

  // Beta App Review information.
  say("beta app review information");
  const review = await c.maybe(`/v1/apps/${app.id}/betaAppReviewDetail`);
  if (!review) throw new Error("App Store Connect gave no Beta App Review information for the app");
  const wantReview = { notes: b.review.notes, demoAccountRequired: b.review.demoAccountRequired };
  const d = Connect.diff(review.attributes, wantReview);
  // The contact: the App Store version's, never the repository's. App Store Connect takes a PATCH of
  // this resource only with the whole contact in it, so notes and contact go in one request.
  const versions = (await c.all(`/v1/apps/${app.id}/appStoreVersions?filter[platform]=IOS&limit=50`)).data;
  const version = versions.find((v) => EDITABLE_VERSION.includes(versionState(v))) ?? null;
  const source = version ? await c.maybe(`/v1/appStoreVersions/${version.id}/appStoreReviewDetail`) : null;
  const from = source?.attributes ?? {};
  const have = review.attributes ?? {};
  const complete = (a) => CONTACT.every((k) => typeof a[k] === "string" && a[k].trim() !== "");
  const contactOf = (a) => Object.fromEntries(CONTACT.map((k) => [k, a[k]]));
  const contact = complete(from) ? contactOf(from) : complete(have) ? contactOf(have) : null;
  const contactChanges = complete(from) && !CONTACT.every((k) => same(have[k], from[k]));
  if (!contact) {
    c.todo.push("beta contact: empty, and no editable App Store version has its App Review contact filled in: fill it in there (ASC › version › App Review Information), then run beta apply");
    if (d.keys.length) c.todo.push(`beta notes and sign-in: not sent (App Store Connect needs the contact in the same request): ${d.text}`);
  } else if (d.keys.length === 0 && !contactChanges) {
    c.same("notes and sign-in", `notes (${chars(b.review.notes)} characters), sign-in required: no`);
    c.same("contact", `${maskContact(have)}${complete(from) ? ` (as the App Store version ${version.attributes.versionString})` : " (kept: no complete App Review contact on an editable App Store version to copy)"}`);
  } else {
    const attributes = { ...Object.fromEntries(d.keys.map((k) => [k, wantReview[k]])), ...contact };
    const parts = [];
    if (d.keys.length) parts.push(d.text);
    if (contactChanges) parts.push(`contact ${maskContact(have)} → ${maskContact(from)} (from the App Store version ${version.attributes.versionString})`);
    else parts.push(`contact ${maskContact(have)} (unchanged)`);
    await c.change("notes, sign-in and contact", parts.join("; "), () =>
      c.api("PATCH", `/v1/betaAppReviewDetails/${review.id}`, { data: { type: "betaAppReviewDetails", id: review.id, attributes } }),
    );
  }

  // The external group.
  say(`group "${b.group.name}"`);
  let { group } = await findGroup(c, app, b);
  if (!group) {
    const created = await c.change(`create the group "${b.group.name}"`, `external, feedback ${b.group.feedbackEnabled ? "on" : "off"}`, () =>
      c.api("POST", "/v1/betaGroups", {
        data: { type: "betaGroups", attributes: { name: b.group.name, feedbackEnabled: b.group.feedbackEnabled }, relationships: { app: { data: { type: "apps", id: app.id } } } },
      }),
    );
    group = created?.data ?? null;
  } else if (same(group.attributes.feedbackEnabled, b.group.feedbackEnabled)) c.same(`group "${b.group.name}" feedback`, b.group.feedbackEnabled ? "on" : "off");
  else {
    await c.change(`group "${b.group.name}" feedback`, `${show(group.attributes.feedbackEnabled)} → ${show(b.group.feedbackEnabled)}`, () =>
      c.api("PATCH", `/v1/betaGroups/${group.id}`, { data: { type: "betaGroups", id: group.id, attributes: { feedbackEnabled: b.group.feedbackEnabled } } }),
    );
  }
  group = await groupLink(c, b, group);
  if (group?.id) {
    const builds = await c.api("GET", `/v1/betaGroups/${group.id}/builds?fields[builds]=version&limit=50`);
    say(`  = builds in the group: ${builds.data.length ? builds.data.map((x) => x.attributes.version).join(", ") : "none (beta submit <build> adds one)"}`);
  }
  say(`  = public link: ${group?.attributes?.publicLink ?? "none yet"}`);
  return { app, group };
}

const SUBMITTED = ["WAITING_FOR_BETA_REVIEW", "IN_BETA_REVIEW"];
const APPROVED = ["BETA_APPROVED", "READY_FOR_BETA_TESTING", "IN_BETA_TESTING"];
const refuse = (why) => Object.assign(new Error(`refused: ${why}: nothing was changed`), { refused: true });

/** submit <number>: the header. `how`: why the build is an App Store candidate (candidate()). */
async function submit(c, b, number, how) {
  const app = await findApp(c, b);
  say(`build ${number}: App Store candidate (${how})`);

  // Everything is read and checked before the first change.
  const locs = (await c.all(`/v1/apps/${app.id}/betaAppLocalizations?limit=50`)).data;
  const stale = b.locales.filter((x) => {
    const h = locs.find((l) => l.attributes.locale === x.locale)?.attributes;
    return !h || !same(h.description, x.description) || !same(h.feedbackEmail, x.feedbackEmail) || !same(h.privacyPolicyUrl, x.privacyPolicyUrl);
  });
  if (stale.length) throw refuse(`test information of ${stale.map((x) => x.locale).join(", ")} is not the repository's: run beta apply first`);
  const review = await c.maybe(`/v1/apps/${app.id}/betaAppReviewDetail`);
  const r = review?.attributes ?? {};
  if (!same(r.notes, b.review.notes) || r.demoAccountRequired !== b.review.demoAccountRequired) throw refuse("the Beta App Review notes are not the repository's: run beta apply first");
  const missing = CONTACT.filter((k) => !r[k]);
  if (missing.length) throw refuse(`the Beta App Review contact has ${missing.join(", ")} empty: run beta apply first`);
  const { group: found } = await findGroup(c, app, b);
  if (!found) throw refuse(`no group "${b.group.name}": run beta apply first`);
  let group = found;

  const builds = await c.api("GET", `/v1/builds?filter[app]=${app.id}&filter[version]=${number}&include=preReleaseVersion&fields[builds]=version,processingState,expired,uploadedDate,preReleaseVersion&limit=5`);
  const build = builds.data.find((x) => x.attributes.version === String(number));
  if (!build) throw refuse(`App Store Connect has no build ${number} of the app`);
  const pre = (builds.included ?? []).find((i) => i.type === "preReleaseVersions" && i.id === build.relationships?.preReleaseVersion?.data?.id);
  const label = `build ${pre?.attributes?.version ?? "?"} (${number})`;
  if (build.attributes.processingState !== "VALID") throw refuse(`${label} is ${build.attributes.processingState}, not VALID`);
  if (build.attributes.expired) throw refuse(`${label} has expired`);
  const detail = await c.maybe(`/v1/builds/${build.id}/buildBetaDetail`);
  const state = detail?.attributes?.externalBuildState ?? null;
  const submission = await c.maybe(`/v1/builds/${build.id}/betaAppReviewSubmission`);
  if (submission) throw refuse(`${label} was submitted for Beta App Review already (${submission.attributes?.betaReviewState ?? "state unknown"})`);
  if (SUBMITTED.includes(state)) throw refuse(`${label} is ${state}: submitted already`);
  if (APPROVED.includes(state)) throw refuse(`${label} is ${state}: approved already`);
  if (state !== "READY_FOR_BETA_SUBMISSION") throw refuse(`${label} is ${state ?? "in no external state"}, not READY_FOR_BETA_SUBMISSION${state === "BETA_REJECTED" ? " (rejected: upload a new App Store candidate)" : ""}`);
  say(`${label}: VALID, not expired, ${state}`);

  // What to Test.
  say("what to test");
  const notes = (await c.all(`/v1/builds/${build.id}/betaBuildLocalizations?limit=50`)).data;
  for (const x of b.locales) {
    const have = notes.find((h) => h.attributes.locale === x.locale);
    if (!have) {
      await c.change(`${x.locale}: what to test`, `add (${chars(x.whatsNew)} characters)`, () =>
        c.api("POST", "/v1/betaBuildLocalizations", {
          data: { type: "betaBuildLocalizations", attributes: { locale: x.locale, whatsNew: x.whatsNew }, relationships: { build: { data: { type: "builds", id: build.id } } } },
        }),
      );
    } else if (same(have.attributes.whatsNew, x.whatsNew)) c.same(`${x.locale}: what to test`);
    else {
      await c.change(`${x.locale}: what to test`, `${show(have.attributes.whatsNew)} → ${show(x.whatsNew)}`, () =>
        c.api("PATCH", `/v1/betaBuildLocalizations/${have.id}`, { data: { type: "betaBuildLocalizations", id: have.id, attributes: { whatsNew: x.whatsNew } } }),
      );
    }
  }

  // The group, then the submission.
  say(`group "${b.group.name}"`);
  // A build's betaGroups can't be read (HTTP 403, CREATE and DELETE only): the group's builds can.
  const member = (await c.all(`/v1/betaGroups/${group.id}/builds?fields[builds]=version&limit=200`)).data.some((x) => x.id === build.id);
  if (member) c.same(`${label} in "${b.group.name}"`);
  else {
    await c.change(`add ${label} to "${b.group.name}"`, "", () => c.api("POST", `/v1/betaGroups/${group.id}/relationships/builds`, { data: [{ type: "builds", id: build.id }] }));
  }
  const made = await c.change(`submit ${label} for Beta App Review`, "", () =>
    c.api("POST", "/v1/betaAppReviewSubmissions", { data: { type: "betaAppReviewSubmissions", relationships: { build: { data: { type: "builds", id: build.id } } } } }),
  );
  if (made) say(`    ${made.data?.attributes?.betaReviewState ?? "submitted"}`);
  group = await groupLink(c, b, group);
  const now = c.apply ? await c.maybe(`/v1/betaGroups/${group.id}`) : group;
  say(`public link: ${now?.attributes?.publicLink ?? "none yet (it comes with the group's public link: run beta apply again once the build is approved)"}`);
  return { build, group: now };
}

// ---------------------------------------------------------------------------------------------------

function usage() {
  process.stderr.write(`usage: asc-beta.cjs check | plan | apply | candidate <build> [${YES}] | submit <build> [--dry-run] [${YES}]\n`);
  return 2;
}

async function main(argv) {
  const [command, ...rest] = argv;
  let number = null;
  let yes = false;
  let dry = false;
  if (["check", "plan", "apply"].includes(command)) {
    if (rest.length) return usage();
  } else if (["candidate", "submit"].includes(command)) {
    for (const a of rest) {
      if (a === YES) yes = true;
      else if (a === "--dry-run" && command === "submit") dry = true;
      else if (/^\d{1,18}$/.test(a) && number === null) number = a;
      else return usage();
    }
    if (number === null) return usage();
  } else return usage();

  if (command === "candidate") {
    const r = candidate(number, { yes });
    if (!r.ok) {
      say(`refused: build ${number}: ${r.why}`);
      return 1;
    }
    say(`OK: build ${number} is an App Store candidate (${r.how})`);
    return 0;
  }
  const variant = defaultVariant();
  const beta = loadBeta();
  const found = problems(beta, { variant });
  if (found.length) {
    for (const p of found) say(`problem: ${p}`);
    say(`${found.length} problem(s) in the beta: nothing sent to App Store Connect`);
    return 1;
  }
  if (command === "check") {
    say(`OK: the beta (${beta.locales.map((x) => x.locale).join(", ")}, variant ${variant}) is within App Store Connect's limits`);
    return 0;
  }
  if (command === "submit") {
    const r = candidate(number, { yes });
    if (!r.ok) {
      say(`refused: build ${number}: ${r.why}: nothing was sent to App Store Connect`);
      return 1;
    }
    const c = new Connect(!dry, undefined, NAME);
    try {
      await submit(c, beta, number, r.how);
    } catch (error) {
      if (!error.refused) throw error;
      say(error.message);
      return 1;
    }
    for (const t of c.todo) say(`owner: ${t}`);
    if (dry) say(`OK: submit --dry-run, build ${number}: ${c.changes} change(s) to make; nothing changed`);
    else say(`OK: submit, build ${number}: ${c.changes} change(s) made; submitted for Beta App Review`);
    return 0;
  }
  const c = new Connect(command === "apply", undefined, NAME);
  await sync(c, beta);
  for (const t of c.todo) say(`owner: ${t}`);
  if (command === "plan") say(`OK: plan: ${c.changes} change(s) to make`);
  else say(`OK: apply: ${c.changes} change(s) made; nothing submitted`);
  return 0;
}

module.exports = { BETA_FORBIDDEN, LIMITS, YES, candidate, loadBeta, logDirs, maskContact, maskEmail, maskPhone, problems, submit, sync };

if (require.main === module) {
  main(process.argv.slice(2)).then(
    (code) => process.exit(code),
    (error) => {
      process.stderr.write(`${NAME}: ${error.message}\n`);
      process.exit(1);
    },
  );
}
