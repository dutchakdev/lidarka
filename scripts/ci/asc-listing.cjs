#!/usr/bin/env node
// The App Store listing of Lidarka, from the repository into App Store Connect (docs/release/app-store.md).
//   node scripts/ci/asc-listing.cjs check [--variant ai|noai] [--screens <dir>]  the listing and the
//                       screenshots alone, against App Store Connect's limits; no network
//   node scripts/ci/asc-listing.cjs plan  [--variant ai|noai] [--screens <dir>]  what differs between
//                       the repository and App Store Connect; reads only (GET), changes nothing
//   node scripts/ci/asc-listing.cjs apply [--variant ai|noai] [--screens <dir>]  makes App Store Connect
//                       match; run again, it changes nothing
// - The listing: config/app-store/listing.json and the text files beside it; one variant for every
//   field: `ai` (1.0 with AI cleanup) or `noai`. Default: the code's, ReleaseScope.current.aiProcessing
//   (Packages/LidarkaCore/Sources/ScanCore/ReleaseScope.swift).
// - --screens: a `screens` run's folder (docs/dev/screenshots.md): the store screenshots and the
//   purchase's review screenshot. Without it the screenshots are left as they are (and said so).
// - What it sets: the app's content rights; App Information (categories, name, subtitle and privacy
//   policy URL per locale, the age rating answers); the editable App Store version (created when there
//   is none: platform IOS, the listing's version string, manual release) with its copyright,
//   description, keywords, promotional text, support and marketing URLs, the App Review notes and
//   "no sign-in"; pricing (free) and availability (every territory) only when none is set; the four
//   support tiers, each a non-consumable created when missing (reference name, review note, Family
//   Sharing off, display name and description per locale, the USD price point with the listing's
//   customer price, every territory, the review screenshot); the
//   iPhone 6.9" and iPad 13" screenshot sets per locale, in the listing's order. A set is changed only
//   when its pictures differ (MD5 of each file against App Store Connect's sourceFileChecksum):
//   pictures already there are kept, others go, the missing ones are uploaded (reserve, PUT the parts,
//   commit with the MD5) and waited for until COMPLETE, then the set is put in order.
// - What it never does: submit anything for review, release, attach a build, touch TestFlight, delete
//   the app, a version, a build, a locale or a purchase, or fill in the App Review contact (name,
//   phone, email): those are reported as the owner's to do, with what only the web UI can do.
// - Key: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH in the environment (scripts/ci/listing.sh loads and
//   masks them); no value of the key is printed. HTTP 429, 5xx and network errors are tried again
//   (6 times, up to a minute apart); a POST only after a 429, so nothing is made twice.
"use strict";
const { createHash } = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");

const ROOT = path.resolve(__dirname, "../..");
const DIR = path.join(ROOT, "config/app-store");
const RELEASE_SCOPE = path.join(ROOT, "Packages/LidarkaCore/Sources/ScanCore/ReleaseScope.swift");
const VARIANTS = ["noai", "ai"];
const API = "https://api.appstoreconnect.apple.com";

// ---------------------------------------------------------------------------------------------------
// The listing (no network; the tests use these).

const isVariants = (value) => value !== null && typeof value === "object" && !Array.isArray(value) && VARIANTS.every((v) => v in value);
const pick = (value, variant) => (isVariants(value) ? value[variant] : value);
/** A field's text for the variant; a *.txt value is read from config/app-store/, without its final newline. */
function text(value, variant) {
  const v = pick(value, variant);
  if (typeof v === "string" && /^[\w/-]+\.txt$/.test(v)) return fs.readFileSync(path.join(DIR, v), "utf8").replace(/\s+$/, "");
  return v;
}

/** The bundle id: LK_BUNDLE_ID, else config/app-ids.conf. */
function bundleId() {
  if (process.env.LK_BUNDLE_ID) return process.env.LK_BUNDLE_ID;
  const found = /^LK_BUNDLE_ID=(\S+)$/m.exec(fs.readFileSync(path.join(ROOT, "config/app-ids.conf"), "utf8"));
  if (!found) throw new Error("config/app-ids.conf names no LK_BUNDLE_ID");
  return found[1];
}

/** The variant the code ships: `ai` while ReleaseScope.current has aiProcessing: true. */
function defaultVariant(source = fs.readFileSync(RELEASE_SCOPE, "utf8")) {
  const found = /static let current = ReleaseScope\([^)]*\baiProcessing:\s*(true|false)\s*\)/.exec(source);
  if (!found) throw new Error("ReleaseScope.current names no aiProcessing: pass --variant");
  return found[1] === "true" ? "ai" : "noai";
}

/** The listing as App Store Connect gets it, for one variant. */
function loadListing(variant) {
  if (!VARIANTS.includes(variant)) throw new Error(`variant: not one of ${VARIANTS.join(", ")}`);
  const raw = JSON.parse(fs.readFileSync(path.join(DIR, "listing.json"), "utf8"));
  const locales = Object.entries(raw.locales).map(([locale, l]) => ({
    locale,
    screens: l.screens,
    name: text(l.name, variant),
    subtitle: text(l.subtitle, variant),
    promotionalText: text(l.promotionalText, variant),
    keywords: text(l.keywords, variant),
    description: text(l.description, variant),
    privacyPolicyUrl: l.privacyPolicyUrl,
    supportUrl: l.supportUrl,
    marketingUrl: l.marketingUrl,
  }));
  const shots = raw.screenshots.shots[variant];
  const screenshots = [];
  for (const l of locales) {
    for (const [device, d] of Object.entries(raw.screenshots.devices)) {
      screenshots.push({
        locale: l.locale,
        device,
        width: d.width,
        height: d.height,
        displayTypes: d.displayTypes,
        files: shots.map((shot) => `${device}-${l.screens}-light-${shot}.png`),
      });
    }
  }
  const iaps = raw.inAppPurchases;
  return {
    variant,
    bundleId: bundleId(),
    version: raw.version,
    releaseType: raw.releaseType,
    copyright: raw.copyright,
    contentRightsDeclaration: raw.contentRightsDeclaration,
    categories: raw.categories,
    pricing: raw.pricing,
    ageRating: raw.ageRating,
    review: { demoAccountRequired: raw.review.demoAccountRequired, notes: text(raw.review.notes, variant) },
    locales,
    screenshots,
    iaps: iaps.products.map((p) => ({
      tier: p.tier,
      productId: p.productId,
      type: iaps.type,
      referenceName: p.referenceName,
      familySharable: iaps.familySharable,
      price: { territory: iaps.priceTerritory, customerPrice: p.customerPrice },
      allTerritories: iaps.allTerritories,
      reviewScreenshot: pick(iaps.reviewScreenshot, variant),
      reviewNote: text(iaps.reviewNote, variant),
      localizations: Object.entries(p.name).map(([locale, name]) => ({
        locale,
        name: text(name, variant),
        description: text(iaps.description[locale], variant),
      })),
    })),
  };
}

const chars = (s) => [...(s ?? "")].length;
/** The support tiers, cheapest first: SupportTier in Packages/LidarkaCore/Sources/ScanCore/Premium.swift. */
const TIERS = Object.freeze(["patron", "supporter", "hero", "magnate"]);
const LIMITS = Object.freeze({ name: 30, subtitle: 30, promotionalText: 170, keywordsBytes: 100, description: 4000, notes: 4000, iapName: 30, iapDescription: 45, iapReviewNote: 4000 });
/** Words the listing never uses (docs/release/app-store.md: «код на GitHub», not «open source»; «усі основні функції», not «усе»). */
const FORBIDDEN = /open[\s-]?source|apache|all features|відкритий код/i;
/** A placeholder left in a text: `<…>`. */
const PLACEHOLDER = /<[^<>\n]{1,80}>/;

/** Everything in the listing App Store Connect would refuse, or the listing's own rules forbid. */
function problems(l) {
  const out = [];
  const limit = (what, value, max) => {
    if (typeof value !== "string" || value.trim() === "") out.push(`${what}: empty`);
    else if (chars(value) > max) out.push(`${what}: ${chars(value)} characters, the limit is ${max}`);
  };
  const words = (what, value) => {
    if (typeof value !== "string") return;
    if (FORBIDDEN.test(value)) out.push(`${what}: says "${FORBIDDEN.exec(value)[0]}"`);
    if (PLACEHOLDER.test(value)) out.push(`${what}: a placeholder is left: ${PLACEHOLDER.exec(value)[0]}`);
  };
  const https = (what, value) => {
    let ok = false;
    try {
      ok = new URL(value).protocol === "https:";
    } catch {}
    if (!ok) out.push(`${what}: not an https URL`);
  };
  if (!/^\d+\.\d+\.\d+$/.test(l.version ?? "")) out.push("version: not MAJOR.MINOR.PATCH");
  if (!["MANUAL", "AFTER_APPROVAL", "SCHEDULED"].includes(l.releaseType)) out.push("releaseType: not MANUAL, AFTER_APPROVAL or SCHEDULED");
  if (!l.copyright) out.push("copyright: empty");
  if (l.locales.length === 0) out.push("locales: none");
  for (const x of l.locales) {
    const at = `${x.locale}`;
    limit(`${at} name`, x.name, LIMITS.name);
    limit(`${at} subtitle`, x.subtitle, LIMITS.subtitle);
    limit(`${at} promotional text`, x.promotionalText, LIMITS.promotionalText);
    limit(`${at} description`, x.description, LIMITS.description);
    if (typeof x.keywords !== "string" || x.keywords === "") out.push(`${at} keywords: empty`);
    else if (Buffer.byteLength(x.keywords, "utf8") > LIMITS.keywordsBytes) out.push(`${at} keywords: ${Buffer.byteLength(x.keywords, "utf8")} bytes, the limit is ${LIMITS.keywordsBytes}`);
    for (const field of ["name", "subtitle", "promotionalText", "keywords", "description"]) words(`${at} ${field}`, x[field]);
    for (const field of ["privacyPolicyUrl", "supportUrl", "marketingUrl"]) https(`${at} ${field}`, x[field]);
    if (!/^[a-z]{2}$/.test(x.screens ?? "")) out.push(`${at} screens: not a screens locale (en, uk)`);
  }
  limit("review notes", l.review.notes, LIMITS.notes);
  words("review notes", l.review.notes);
  const locales = l.locales.map((x) => x.locale).sort().join(",");
  if (l.iaps.length !== TIERS.length) out.push(`in-app purchases: ${l.iaps.length}, the tiers are ${TIERS.join(", ")}`);
  l.iaps.forEach((iap, i) => {
    const at = `in-app purchase ${iap.tier}`;
    if (iap.tier !== TIERS[i]) out.push(`${at}: not the tier ${TIERS[i]} (the tiers in order: ${TIERS.join(", ")})`);
    if (iap.productId !== `${l.bundleId}.${iap.tier}`) out.push(`${at}: product id ${iap.productId} is not <bundle id>.${iap.tier}`);
    if (!["CONSUMABLE", "NON_CONSUMABLE", "NON_RENEWING_SUBSCRIPTION"].includes(iap.type)) out.push(`${at}: unknown type`);
    if (!/^\d+(\.\d{1,2})?$/.test(iap.price?.customerPrice ?? "")) out.push(`${at}: price is not a decimal customer price`);
    else if (i > 0 && Number(iap.price.customerPrice) <= Number(l.iaps[i - 1].price?.customerPrice)) out.push(`${at}: price ${iap.price.customerPrice} is not above ${l.iaps[i - 1].tier}'s`);
    limit(`${at} reference name`, iap.referenceName, 64);
    limit(`${at} review note`, iap.reviewNote, LIMITS.iapReviewNote);
    words(`${at} review note`, iap.reviewNote);
    for (const x of iap.localizations) {
      limit(`${at} ${x.locale} display name`, x.name, LIMITS.iapName);
      limit(`${at} ${x.locale} description`, x.description, LIMITS.iapDescription);
      words(`${at} ${x.locale} display name`, x.name);
      words(`${at} ${x.locale} description`, x.description);
    }
    if (iap.localizations.map((x) => x.locale).sort().join(",") !== locales) out.push(`${at}: its locales are not the listing's`);
  });
  for (const field of ["productId", "referenceName"]) {
    const values = l.iaps.map((x) => x[field]);
    if (new Set(values).size !== values.length) out.push(`in-app purchases: two have the same ${field}`);
  }
  for (const s of l.screenshots) {
    if (s.files.length < 1 || s.files.length > 10) out.push(`screenshots ${s.locale} ${s.device}: ${s.files.length}, App Store Connect takes 1 to 10`);
  }
  return out;
}

/** A PNG's width and height from its header, or null. */
function pngSize(bytes) {
  if (bytes.length < 24 || bytes.readUInt32BE(0) !== 0x89504e47 || bytes.toString("latin1", 12, 16) !== "IHDR") return null;
  return { width: bytes.readUInt32BE(16), height: bytes.readUInt32BE(20) };
}

const md5 = (bytes) => createHash("md5").update(bytes).digest("hex");

/**
 * The pictures the listing needs from a screens run: { files: name → { path, bytes, md5 }, problems }.
 * Each must be there, a PNG of its device's size, and (when the run wrote sizes.tsv) checked `yes` there.
 */
function readScreens(dir, l) {
  const files = new Map();
  const out = [];
  let checked = null;
  const tsv = path.join(dir, "sizes.tsv");
  if (fs.existsSync(tsv)) {
    checked = new Map(
      fs.readFileSync(tsv, "utf8").split("\n").slice(1).filter(Boolean).map((row) => {
        const [name, , , ok] = row.split("\t");
        return [name, ok === "yes"];
      }),
    );
  }
  const iphone = l.screenshots.find((s) => s.device === "iphone69");
  const wanted = l.screenshots.flatMap((s) => s.files.map((name) => [name, s.width, s.height]));
  for (const iap of l.iaps) wanted.push([iap.reviewScreenshot, iphone.width, iphone.height]);
  for (const [name, width, height] of wanted) {
    if (files.has(name)) continue;
    const file = path.join(dir, name);
    if (!fs.existsSync(file)) {
      out.push(`${name}: not in ${dir}`);
      continue;
    }
    const bytes = fs.readFileSync(file);
    const size = pngSize(bytes);
    if (!size) out.push(`${name}: not a PNG`);
    else if (size.width !== width || size.height !== height) out.push(`${name}: ${size.width}×${size.height}, not ${width}×${height}`);
    else if (checked && checked.get(name) !== true) out.push(`${name}: not checked "yes" in sizes.tsv`);
    else files.set(name, { path: file, bytes, md5: md5(bytes) });
  }
  return { files, problems: out };
}

// ---------------------------------------------------------------------------------------------------
// App Store Connect.

const say = (line) => process.stdout.write(`asc-listing: ${line}\n`);
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const RETRIES = 6;
const backoff = (attempt) => Math.min(60, 5 * 2 ** (attempt - 1)) * 1000;
const norm = (v) => (typeof v === "string" ? v.replace(/\r\n/g, "\n").replace(/\s+$/, "") : v ?? null);
const same = (a, b) => norm(a) === norm(b);
function show(v) {
  if (v === null || v === undefined || v === "") return "<empty>";
  if (typeof v !== "string") return JSON.stringify(v);
  const flat = v.replace(/\n/g, "⏎");
  return chars(v) <= 60 ? JSON.stringify(flat) : `${JSON.stringify([...flat].slice(0, 40).join("") + "…")} (${chars(v)} characters)`;
}

class Connect {
  /**
   * `asc`: the API client (scripts/ci/asc.cjs; the tests pass a fake one). `name`: the prefix of every
   * line it prints (scripts/ci/asc-beta.cjs passes its own).
   */
  constructor(apply, asc = require("./asc.cjs"), name = "asc-listing") {
    this.apply = apply;
    this.changes = 0;
    this.todo = [];
    this.asc = asc;
    this.say = (line) => process.stdout.write(`${name}: ${line}\n`);
  }

  async api(method, p, body) {
    if (!this.apply && method !== "GET") throw new Error(`plan: refused ${method} ${p.split("?")[0]} (a plan only reads)`);
    for (let attempt = 1; ; attempt++) {
      try {
        return await this.asc.request(method, p, body);
      } catch (error) {
        const again = method === "POST" ? error.status === 429 : this.asc.transient(error);
        if (!again || attempt > RETRIES) throw error;
        this.say(`${error.message}; trying again in ${backoff(attempt) / 1000} s (${attempt}/${RETRIES})`);
        await sleep(backoff(attempt));
      }
    }
  }

  /** A GET whose resource may not exist: its data, or null (HTTP 404, or `data: null`). */
  async maybe(p) {
    try {
      const r = await this.api("GET", p);
      return r?.data ?? null;
    } catch (error) {
      if (error.status === 404) return null;
      throw error;
    }
  }

  /** `all`, or null when App Store Connect answers 404 (a resource that is not set yet). */
  async allOrNull(p) {
    try {
      return await this.all(p);
    } catch (error) {
      if (error.status === 404) return null;
      throw error;
    }
  }

  /** Every page of a list: { data, included }. */
  async all(p) {
    const data = [];
    const included = [];
    let next = p;
    while (next) {
      const r = await this.api("GET", next);
      data.push(...(r.data ?? []));
      included.push(...(r.included ?? []));
      next = r.links?.next ? r.links.next.replace(API, "") : null;
    }
    return { data, included };
  }

  same(label, detail = "") {
    this.say(`  = ${label}${detail ? `: ${detail}` : ""}`);
  }

  /** One change: printed always, made only by apply. */
  async change(label, detail, fn) {
    this.changes += 1;
    this.say(`  ${this.apply ? "~ " : "~ would "}${label}${detail ? `: ${detail}` : ""}`);
    if (this.apply) return fn();
    return undefined;
  }

  /** The attributes of `want` that `have` does not hold: "key: old → new" for each. */
  static diff(have, want) {
    const keys = Object.keys(want).filter((k) => !same(have?.[k], want[k]));
    return { keys, text: keys.map((k) => `${k} ${show(have?.[k])} → ${show(want[k])}`).join("; ") };
  }

  /** Uploads one asset (reserve, PUT each part, commit with its MD5) and returns its id; not waited for. */
  async upload(kind, relationships, name, file) {
    const created = await this.api("POST", `/v1/${kind}`, {
      data: { type: kind, attributes: { fileName: name, fileSize: file.bytes.length }, relationships },
    });
    const id = created.data.id;
    const ops = created.data.attributes.uploadOperations ?? [];
    for (const [i, op] of ops.entries()) {
      const headers = Object.fromEntries((op.requestHeaders ?? []).map((h) => [h.name, h.value]));
      const part = file.bytes.subarray(op.offset, op.offset + op.length);
      for (let attempt = 1; ; attempt++) {
        let failure = null;
        try {
          const response = await (this.asc.upload ?? fetch)(op.url, { method: op.method, headers, body: part });
          if (!response.ok) failure = Object.assign(new Error(`${op.method} part ${i + 1}/${ops.length} of ${name} → HTTP ${response.status}`), { status: response.status });
        } catch (error) {
          failure = new Error(`${op.method} part ${i + 1}/${ops.length} of ${name}: ${error.message}`);
        }
        if (!failure) break;
        const again = failure.status === undefined || failure.status === 429 || failure.status >= 500;
        if (!again || attempt > RETRIES) throw failure;
        this.say(`${failure.message}; trying again in ${backoff(attempt) / 1000} s (${attempt}/${RETRIES})`);
        await sleep(backoff(attempt));
      }
    }
    await this.api("PATCH", `/v1/${kind}/${id}`, { data: { type: kind, id, attributes: { uploaded: true, sourceFileChecksum: file.md5 } } });
    this.say(`    uploaded ${name} (${Math.round(file.bytes.length / 1024)} KiB, MD5 ${file.md5})`);
    return id;
  }

  /** Waits until each asset is COMPLETE (10 minutes at most); FAILED or the time up throws. */
  async complete(kind, ids) {
    const deadline = Date.now() + 10 * 60_000;
    const left = new Set(ids);
    while (left.size > 0) {
      for (const id of [...left]) {
        const r = await this.api("GET", `/v1/${kind}/${id}`);
        const state = r.data.attributes.assetDeliveryState?.state;
        if (state === "COMPLETE") left.delete(id);
        else if (state === "FAILED") {
          const errors = (r.data.attributes.assetDeliveryState.errors ?? []).map((e) => `${e.code}: ${e.description ?? ""}`).join("; ");
          throw new Error(`${kind} ${r.data.attributes.fileName}: FAILED (${errors})`);
        }
      }
      if (left.size === 0) break;
      if (Date.now() > deadline) throw new Error(`${kind}: ${left.size} not COMPLETE after 10 minutes`);
      await sleep(this.asc.poll ?? 3000);
    }
    if (ids.length) this.say(`    ${ids.length} COMPLETE`);
  }
}

const EDITABLE_VERSION = ["PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"];
const LIVE_INFO = ["READY_FOR_DISTRIBUTION", "READY_FOR_SALE", "REPLACED_WITH_NEW_INFO"];
/** Age rating attributes that are not None/No questions: never set here. */
const AGE_OTHER = ["kidsAgeBand", "ageRatingOverride", "ageRatingOverrideV2", "koreaAgeRatingOverride", "developerAgeRatingInfoUrl", "socialMediaAgeRestricted", "gamblingAndContests", "seventeenPlus", "gracRatingClassificationNumber"];
const versionState = (v) => v.attributes.appVersionState ?? v.attributes.appStoreState;
const infoState = (i) => i.attributes.state ?? i.attributes.appStoreState;

async function sync(c, l, screens) {
  // The app.
  const apps = await c.api("GET", `/v1/apps?filter[bundleId]=${encodeURIComponent(l.bundleId)}&fields[apps]=bundleId,name,primaryLocale,contentRightsDeclaration`);
  const app = apps.data.find((a) => a.attributes.bundleId === l.bundleId);
  if (!app) throw new Error(`no App Store Connect record has the bundle id ${l.bundleId}`);
  say(`app ${app.id} (${app.attributes.name}), primary locale ${app.attributes.primaryLocale}, variant ${l.variant}, version ${l.version}`);
  if (!l.locales.some((x) => x.locale === app.attributes.primaryLocale)) c.todo.push(`the app's primary locale ${app.attributes.primaryLocale} is not in the listing`);

  say("app");
  if (same(app.attributes.contentRightsDeclaration, l.contentRightsDeclaration)) c.same("content rights", l.contentRightsDeclaration);
  else {
    await c.change("content rights", `${show(app.attributes.contentRightsDeclaration)} → ${l.contentRightsDeclaration}`, () =>
      c.api("PATCH", `/v1/apps/${app.id}`, { data: { type: "apps", id: app.id, attributes: { contentRightsDeclaration: l.contentRightsDeclaration } } }),
    );
  }

  // App Information.
  say("app information");
  const infos = (await c.all(`/v1/apps/${app.id}/appInfos?limit=10`)).data;
  const info = infos.find((i) => !LIVE_INFO.includes(infoState(i)));
  if (!info) throw new Error(`no editable app information (states: ${infos.map(infoState).join(", ")})`);
  const withCategories = await c.api("GET", `/v1/appInfos/${info.id}?include=primaryCategory,secondaryCategory`);
  const primary = withCategories.data.relationships?.primaryCategory?.data?.id ?? null;
  const secondary = withCategories.data.relationships?.secondaryCategory?.data?.id ?? null;
  if (primary === l.categories.primary && secondary === l.categories.secondary) c.same("categories", `${primary}, ${secondary}`);
  else {
    await c.change("categories", `${show(primary)}, ${show(secondary)} → ${l.categories.primary}, ${l.categories.secondary}`, () =>
      c.api("PATCH", `/v1/appInfos/${info.id}`, {
        data: {
          type: "appInfos",
          id: info.id,
          relationships: {
            primaryCategory: { data: { type: "appCategories", id: l.categories.primary } },
            secondaryCategory: { data: { type: "appCategories", id: l.categories.secondary } },
          },
        },
      }),
    );
  }
  const infoLocs = (await c.all(`/v1/appInfos/${info.id}/appInfoLocalizations?limit=50`)).data;
  for (const x of l.locales) {
    const want = { name: x.name, subtitle: x.subtitle, privacyPolicyUrl: x.privacyPolicyUrl };
    const have = infoLocs.find((h) => h.attributes.locale === x.locale);
    if (!have) {
      await c.change(`${x.locale}: add the locale`, `name ${show(x.name)}, subtitle ${show(x.subtitle)}, privacy policy ${x.privacyPolicyUrl}`, () =>
        c.api("POST", "/v1/appInfoLocalizations", {
          data: { type: "appInfoLocalizations", attributes: { locale: x.locale, ...want }, relationships: { appInfo: { data: { type: "appInfos", id: info.id } } } },
        }),
      );
      continue;
    }
    const d = Connect.diff(have.attributes, want);
    if (d.keys.length === 0) c.same(`${x.locale}: name, subtitle, privacy policy URL`, `${show(x.name)}, ${show(x.subtitle)}, ${x.privacyPolicyUrl}`);
    else {
      const attributes = Object.fromEntries(d.keys.map((k) => [k, want[k]]));
      await c.change(`${x.locale}`, d.text, () => c.api("PATCH", `/v1/appInfoLocalizations/${have.id}`, { data: { type: "appInfoLocalizations", id: have.id, attributes } }));
    }
  }
  for (const h of infoLocs) if (!l.locales.some((x) => x.locale === h.attributes.locale)) c.todo.push(`app information has a locale the listing has not: ${h.attributes.locale} (left as it is)`);

  const age = await c.maybe(`/v1/appInfos/${info.id}/ageRatingDeclaration`);
  if (!age) c.todo.push("age rating: App Store Connect gave no declaration to answer");
  else {
    const have = age.attributes ?? {};
    const want = {};
    for (const k of l.ageRating.none) if (k in have) want[k] = "NONE";
    for (const k of l.ageRating.no) if (k in have) want[k] = false;
    const unknown = Object.keys(have).filter((k) => have[k] === null && !(k in want) && !AGE_OTHER.includes(k));
    for (const k of unknown) c.todo.push(`age rating: "${k}" is not answered and the listing has no answer for it`);
    const keys = Object.keys(want).filter((k) => have[k] !== want[k]);
    if (keys.length === 0) c.same("age rating", `${Object.keys(want).length} answers None / No`);
    else {
      await c.change("age rating", keys.map((k) => `${k} ${show(have[k])} → ${show(want[k])}`).join("; "), () =>
        c.api("PATCH", `/v1/ageRatingDeclarations/${age.id}`, { data: { type: "ageRatingDeclarations", id: age.id, attributes: Object.fromEntries(keys.map((k) => [k, want[k]])) } }),
      );
    }
  }

  // The App Store version.
  say(`App Store version ${l.version}`);
  const versions = (await c.all(`/v1/apps/${app.id}/appStoreVersions?filter[platform]=IOS&limit=50`)).data;
  let version = versions.find((v) => EDITABLE_VERSION.includes(versionState(v)));
  const wantVersion = { versionString: l.version, releaseType: l.releaseType, copyright: l.copyright };
  if (!version) {
    const taken = versions.find((v) => v.attributes.versionString === l.version);
    if (taken) throw new Error(`version ${l.version} is ${versionState(taken)}: not editable; nothing more was changed`);
    const created = await c.change(`create version ${l.version}`, "platform IOS, manual release", () =>
      c.api("POST", "/v1/appStoreVersions", {
        data: { type: "appStoreVersions", attributes: { platform: "IOS", ...wantVersion }, relationships: { app: { data: { type: "apps", id: app.id } } } },
      }),
    );
    version = created?.data ?? null;
  } else {
    const d = Connect.diff(version.attributes, wantVersion);
    if (d.keys.length === 0) c.same(`version ${version.attributes.versionString} (${versionState(version)})`, `manual release, © ${l.copyright}`);
    else {
      const attributes = Object.fromEntries(d.keys.map((k) => [k, wantVersion[k]]));
      await c.change(`version (${versionState(version)})`, d.text, () =>
        c.api("PATCH", `/v1/appStoreVersions/${version.id}`, { data: { type: "appStoreVersions", id: version.id, attributes } }),
      );
    }
  }

  const versionLocs = version ? (await c.all(`/v1/appStoreVersions/${version.id}/appStoreVersionLocalizations?limit=50`)).data : [];
  const locIds = new Map(versionLocs.map((h) => [h.attributes.locale, h.id]));
  for (const x of l.locales) {
    const want = { description: x.description, keywords: x.keywords, promotionalText: x.promotionalText, supportUrl: x.supportUrl, marketingUrl: x.marketingUrl };
    const have = versionLocs.find((h) => h.attributes.locale === x.locale);
    if (!have) {
      const created = await c.change(`${x.locale}: add the locale to the version`, `description (${chars(x.description)} characters), keywords, promotional text, support and marketing URLs`, () =>
        c.api("POST", "/v1/appStoreVersionLocalizations", {
          data: { type: "appStoreVersionLocalizations", attributes: { locale: x.locale, ...want }, relationships: { appStoreVersion: { data: { type: "appStoreVersions", id: version.id } } } },
        }),
      );
      if (created) locIds.set(x.locale, created.data.id);
      continue;
    }
    const d = Connect.diff(have.attributes, want);
    if (d.keys.length === 0) c.same(`${x.locale}: description, keywords, promotional text, support and marketing URLs`);
    else {
      const attributes = Object.fromEntries(d.keys.map((k) => [k, want[k]]));
      await c.change(`${x.locale}`, d.text, () => c.api("PATCH", `/v1/appStoreVersionLocalizations/${have.id}`, { data: { type: "appStoreVersionLocalizations", id: have.id, attributes } }));
    }
  }

  // App Review information.
  const wantReview = { notes: l.review.notes, demoAccountRequired: l.review.demoAccountRequired };
  const review = version ? await c.maybe(`/v1/appStoreVersions/${version.id}/appStoreReviewDetail`) : null;
  if (!review) {
    await c.change("App Review information", `notes (${chars(l.review.notes)} characters), sign-in required: no`, () =>
      c.api("POST", "/v1/appStoreReviewDetails", {
        data: { type: "appStoreReviewDetails", attributes: wantReview, relationships: { appStoreVersion: { data: { type: "appStoreVersions", id: version.id } } } },
      }),
    );
  } else {
    const d = Connect.diff(review.attributes, wantReview);
    if (d.keys.length === 0) c.same("App Review information", `notes (${chars(l.review.notes)} characters), sign-in required: no`);
    else {
      const attributes = Object.fromEntries(d.keys.map((k) => [k, wantReview[k]]));
      await c.change("App Review information", d.text, () => c.api("PATCH", `/v1/appStoreReviewDetails/${review.id}`, { data: { type: "appStoreReviewDetails", id: review.id, attributes } }));
    }
  }
  const contact = ["contactFirstName", "contactLastName", "contactPhone", "contactEmail"].filter((k) => !review?.attributes?.[k]);
  if (contact.length) c.todo.push(`App Review contact: ${contact.join(", ")} empty (ASC › version › App Review Information; the listing never holds personal data)`);

  if (version) {
    const build = await c.maybe(`/v1/appStoreVersions/${version.id}/build`);
    const builds = await c.api("GET", `/v1/builds?filter[app]=${app.id}&filter[preReleaseVersion.version]=${encodeURIComponent(l.version)}&limit=1&fields[builds]=version`);
    const count = builds.meta?.paging?.total ?? builds.data.length;
    if (build) say(`  = build ${build.attributes?.version ?? build.id} attached (left as it is)`);
    else say(`  = no build attached: ${count} build(s) of ${l.version} in App Store Connect; the review build comes from release.sh major --appstore and is chosen in ASC`);
    if (!build) c.todo.push(`build: attach the App Store build of ${l.version} (release.sh major --appstore, tag build/<N>) to the version`);
  }

  // Pricing and availability (only when none is set).
  say("pricing and availability");
  // A schedule without manual prices (404) is no price: App Store Connect answers the schedule itself
  // for every app.
  const schedule = await c.maybe(`/v1/apps/${app.id}/appPriceSchedule`);
  const prices = schedule ? await c.allOrNull(`/v1/appPriceSchedules/${schedule.id}/manualPrices?include=appPricePoint&fields[appPricePoints]=customerPrice&limit=200`) : null;
  if (prices && prices.data.length > 0) {
    const amounts = [...new Set(prices.included.filter((i) => i.type === "appPricePoints").map((i) => i.attributes.customerPrice))];
    if (amounts.length && amounts.every((a) => Number(a) === Number(l.pricing.customerPrice))) c.same("price", "free");
    else c.todo.push(`price: App Store Connect has a price schedule (${amounts.join(", ") || "no manual prices"}), not free: left as it is`);
  } else {
    const points = await c.all(`/v1/apps/${app.id}/appPricePoints?filter[territory]=${l.pricing.baseTerritory}&fields[appPricePoints]=customerPrice&limit=200`);
    const free = points.data.find((p) => Number(p.attributes.customerPrice) === Number(l.pricing.customerPrice));
    if (!free) throw new Error(`no ${l.pricing.baseTerritory} app price point of ${l.pricing.customerPrice}`);
    await c.change("price", `none → free (base territory ${l.pricing.baseTerritory})`, () =>
      c.api("POST", "/v1/appPriceSchedules", {
        data: {
          type: "appPriceSchedules",
          relationships: {
            app: { data: { type: "apps", id: app.id } },
            baseTerritory: { data: { type: "territories", id: l.pricing.baseTerritory } },
            manualPrices: { data: [{ type: "appPrices", id: "${free}" }] },
          },
        },
        included: [{ type: "appPrices", id: "${free}", attributes: { startDate: null }, relationships: { appPricePoint: { data: { type: "appPricePoints", id: free.id } } } }],
      }),
    );
  }
  let territories = null;
  const allTerritories = async () => (territories ??= (await c.all("/v1/territories?limit=200&fields[territories]=currency")).data.map((t) => t.id));
  const availability = await c.maybe(`/v1/apps/${app.id}/appAvailabilityV2`);
  if (availability) c.same("availability", `set (new territories: ${availability.attributes?.availableInNewTerritories ? "yes" : "no"}): left as it is`);
  else {
    const ids = await allTerritories();
    await c.change("availability", `none → all ${ids.length} territories, and new ones`, () =>
      c.api("POST", "/v2/appAvailabilities", {
        data: {
          type: "appAvailabilities",
          attributes: { availableInNewTerritories: true },
          relationships: {
            app: { data: { type: "apps", id: app.id } },
            territoryAvailabilities: { data: ids.map((t) => ({ type: "territoryAvailabilities", id: `\${${t}}` })) },
          },
        },
        included: ids.map((t) => ({ type: "territoryAvailabilities", id: `\${${t}}`, attributes: { available: true }, relationships: { territory: { data: { type: "territories", id: t } } } })),
      }),
    );
  }

  // The support tiers. A tier's price points can only be read once it exists: a plan for a tier still
  // to create reads them through a tier that exists (every non-consumable has the same price points).
  const products = [];
  for (const iap of l.iaps) {
    const found = (await c.all(`/v1/apps/${app.id}/inAppPurchasesV2?filter[productId]=${encodeURIComponent(iap.productId)}&limit=50`)).data;
    products.push(found.find((p) => p.attributes.productId === iap.productId) ?? null);
  }
  const reference = products.find(Boolean)?.id ?? null;
  for (const [i, iap] of l.iaps.entries()) await syncPurchase(c, app, iap, products[i], reference, screens, allTerritories);

  // Screenshots.
  say("screenshots");
  if (!screens) {
    say("  = not checked (no --screens)");
    return;
  }
  // The display type App Store Connect took for a device: the next locale's set gets it first.
  const accepted = new Map();
  for (const s of l.screenshots) {
    const label = `${s.locale} ${s.device}`;
    const locId = locIds.get(s.locale) ?? null;
    const sets = locId ? (await c.all(`/v1/appStoreVersionLocalizations/${locId}/appScreenshotSets?limit=50`)).data : [];
    let set = null;
    for (const type of s.displayTypes) set ??= sets.find((x) => x.attributes.screenshotDisplayType === type) ?? null;
    const have = set ? (await c.all(`/v1/appScreenshotSets/${set.id}/appScreenshots?limit=50`)).data : [];
    const want = s.files.map((name) => ({ name, file: screens.get(name) }));
    const ok = (h) => h.attributes.assetDeliveryState?.state === "COMPLETE";
    const inOrder = have.length === want.length && want.every((w, i) => have[i].attributes.sourceFileChecksum === w.file.md5 && ok(have[i]));
    if (set) accepted.set(s.device, set.attributes.screenshotDisplayType);
    if (inOrder) {
      c.same(`${label}`, `${want.length} in order (${set.attributes.screenshotDisplayType})`);
      continue;
    }
    // What stays: one COMPLETE picture per wanted checksum; the rest goes.
    const keep = new Map();
    for (const h of have) if (ok(h) && want.some((w) => w.file.md5 === h.attributes.sourceFileChecksum) && !keep.has(h.attributes.sourceFileChecksum)) keep.set(h.attributes.sourceFileChecksum, h.id);
    const drop = have.filter((h) => ![...keep.values()].includes(h.id));
    const missing = want.filter((w) => !keep.has(w.file.md5));
    await c.change(`${label}`, `${have.length} → ${want.length} (${keep.size} kept, ${drop.length} to delete, ${missing.length} to upload, then in order)`, async () => {
      if (!set) {
        const types = accepted.has(s.device) ? [accepted.get(s.device)] : s.displayTypes;
        for (const type of types) {
          try {
            set = (
              await c.api("POST", "/v1/appScreenshotSets", {
                data: { type: "appScreenshotSets", attributes: { screenshotDisplayType: type }, relationships: { appStoreVersionLocalization: { data: { type: "appStoreVersionLocalizations", id: locId } } } },
              })
            ).data;
            say(`    set ${type} created`);
            accepted.set(s.device, type);
            break;
          } catch (error) {
            if (error.status !== 409 || type === types.at(-1)) throw error;
            say(`    ${type} refused (${error.message}); trying the next display type`);
          }
        }
      }
      for (const h of drop) await c.api("DELETE", `/v1/appScreenshots/${h.id}`);
      if (drop.length) say(`    deleted ${drop.length}`);
      const uploaded = new Map();
      for (const w of missing) {
        uploaded.set(w.file.md5, await c.upload("appScreenshots", { appScreenshotSet: { data: { type: "appScreenshotSets", id: set.id } } }, w.name, w.file));
      }
      await c.complete("appScreenshots", [...uploaded.values()]);
      const order = want.map((w) => keep.get(w.file.md5) ?? uploaded.get(w.file.md5));
      await c.api("PATCH", `/v1/appScreenshotSets/${set.id}/relationships/appScreenshots`, { data: order.map((id) => ({ type: "appScreenshots", id })) });
      say(`    in order: ${want.map((w) => w.name.replace(/^[a-z0-9]+-[a-z]+-light-|\.png$/g, "")).join(", ")}`);
    });
    const others = sets.filter((x) => x.id !== set?.id && !s.displayTypes.includes(x.attributes.screenshotDisplayType));
    if (s.device === "iphone69") for (const o of others) c.todo.push(`${s.locale}: a screenshot set ${o.attributes.screenshotDisplayType} the listing does not make (left as it is)`);
  }
}

/**
 * One support tier: the purchase (created when `found` is null), its localizations, price, availability
 * and review screenshot. `reference`: the id of a purchase that exists, for a plan's price check.
 */
async function syncPurchase(c, app, iap, found, reference, screens, allTerritories) {
  say(`in-app purchase ${iap.productId} (${iap.tier})`);
  let product = found;
  const wantIap = { name: iap.referenceName, reviewNote: iap.reviewNote, familySharable: iap.familySharable };
  if (!product) {
    const created = await c.change("create the purchase", `${iap.type}, reference name ${show(iap.referenceName)}, Family Sharing ${iap.familySharable ? "on" : "off"}`, () =>
      c.api("POST", "/v2/inAppPurchases", {
        data: { type: "inAppPurchases", attributes: { productId: iap.productId, inAppPurchaseType: iap.type, ...wantIap }, relationships: { app: { data: { type: "apps", id: app.id } } } },
      }),
    );
    product = created?.data ?? null;
  } else {
    if (product.attributes.inAppPurchaseType !== iap.type) throw new Error(`the purchase is ${product.attributes.inAppPurchaseType}, the listing says ${iap.type}`);
    const d = Connect.diff(product.attributes, wantIap);
    if (product.attributes.familySharable === true && !iap.familySharable) {
      c.todo.push("purchase: Family Sharing is on in App Store Connect and cannot be turned off again; the listing says off");
      d.keys = d.keys.filter((k) => k !== "familySharable");
    }
    if (d.keys.length === 0) c.same(`purchase (${product.attributes.state})`, `${show(iap.referenceName)}, review note, Family Sharing ${iap.familySharable ? "on" : "off"}`);
    else {
      const attributes = Object.fromEntries(d.keys.map((k) => [k, wantIap[k]]));
      await c.change(`purchase (${product.attributes.state})`, d.keys.map((k) => `${k} ${show(product.attributes[k])} → ${show(wantIap[k])}`).join("; "), () =>
        c.api("PATCH", `/v2/inAppPurchases/${product.id}`, { data: { type: "inAppPurchases", id: product.id, attributes } }),
      );
    }
  }
  const pid = product?.id ?? null;
  const iapLocs = pid ? (await c.all(`/v2/inAppPurchases/${pid}/inAppPurchaseLocalizations?limit=50`)).data : [];
  for (const x of iap.localizations) {
    const want = { name: x.name, description: x.description };
    const have = iapLocs.find((h) => h.attributes.locale === x.locale);
    if (!have) {
      await c.change(`purchase ${x.locale}`, `add ${show(x.name)}, ${show(x.description)}`, () =>
        c.api("POST", "/v1/inAppPurchaseLocalizations", {
          data: { type: "inAppPurchaseLocalizations", attributes: { locale: x.locale, ...want }, relationships: { inAppPurchaseV2: { data: { type: "inAppPurchases", id: pid } } } },
        }),
      );
      continue;
    }
    const d = Connect.diff(have.attributes, want);
    if (d.keys.length === 0) c.same(`purchase ${x.locale}`, `${show(x.name)}, ${show(x.description)}`);
    else {
      const attributes = Object.fromEntries(d.keys.map((k) => [k, want[k]]));
      // App Store Connect may refuse a new name for a purchase in its current state (HTTP 409,
      // UNMODIFIABLE): then the description still goes, and the name is the owner's to change in the web UI.
      await c.change(`purchase ${x.locale}`, d.text, async () => {
        try {
          return await c.api("PATCH", `/v1/inAppPurchaseLocalizations/${have.id}`, { data: { type: "inAppPurchaseLocalizations", id: have.id, attributes } });
        } catch (error) {
          if (error.status !== 409 || !/UNMODIFIABLE/.test(error.message) || !("name" in attributes)) throw error;
          const rest = Object.fromEntries(Object.entries(attributes).filter(([k]) => k !== "name"));
          if (Object.keys(rest).length) await c.api("PATCH", `/v1/inAppPurchaseLocalizations/${have.id}`, { data: { type: "inAppPurchaseLocalizations", id: have.id, attributes: rest } });
          c.todo.push(`purchase ${iap.productId} ${x.locale}: App Store Connect does not let the API rename it now: rename ${show(have.attributes.name)} → ${show(want.name)} in the web UI (In-App Purchases › the purchase › Localization)`);
          return undefined;
        }
      });
    }
  }

  const iapSchedule = pid ? await c.maybe(`/v2/inAppPurchases/${pid}/iapPriceSchedule`) : null;
  let current = null;
  const iapPrices = iapSchedule ? await c.allOrNull(`/v1/inAppPurchasePriceSchedules/${iapSchedule.id}/manualPrices?include=inAppPurchasePricePoint,territory&limit=200`) : null;
  if (iapPrices) {
    const prices = iapPrices;
    const now = prices.data.find((p) => p.relationships?.territory?.data?.id === iap.price.territory && !p.attributes?.startDate);
    const pointId = now?.relationships?.inAppPurchasePricePoint?.data?.id;
    current = prices.included.find((i) => i.type === "inAppPurchasePricePoints" && i.id === pointId)?.attributes?.customerPrice ?? null;
  }
  if (current !== null && Number(current) === Number(iap.price.customerPrice)) c.same("purchase price", `${iap.price.customerPrice} (${iap.price.territory}; other territories: Apple's equalization)`);
  else {
    // The price points of this purchase, or (a plan for a purchase still to create) of another one.
    const via = pid ?? reference;
    let point = null;
    if (via) {
      const points = await c.all(`/v2/inAppPurchases/${via}/pricePoints?filter[territory]=${iap.price.territory}&fields[inAppPurchasePricePoints]=customerPrice&limit=200`);
      point = points.data.find((p) => Number(p.attributes.customerPrice) === Number(iap.price.customerPrice));
      if (!point) {
        const near = points.data.map((p) => p.attributes.customerPrice).sort((a, b) => Math.abs(a - iap.price.customerPrice) - Math.abs(b - iap.price.customerPrice)).slice(0, 3).sort((a, b) => a - b);
        throw new Error(`no ${iap.price.territory} price point of ${iap.price.customerPrice} for ${iap.productId} (the nearest: ${near.join(", ")})`);
      }
    }
    const checked = via ? `${iap.price.territory} price point ${point.attributes.customerPrice}` : `${iap.price.territory}; the price point is checked when the purchase exists`;
    await c.change("purchase price", `${show(current)} → ${iap.price.customerPrice} (${checked}; other territories: Apple's equalization)`, () =>
      c.api("POST", "/v1/inAppPurchasePriceSchedules", {
        data: {
          type: "inAppPurchasePriceSchedules",
          relationships: {
            inAppPurchase: { data: { type: "inAppPurchases", id: pid } },
            baseTerritory: { data: { type: "territories", id: iap.price.territory } },
            manualPrices: { data: [{ type: "inAppPurchasePrices", id: "${price}" }] },
          },
        },
        included: [
          {
            type: "inAppPurchasePrices",
            id: "${price}",
            attributes: { startDate: null },
            relationships: { inAppPurchasePricePoint: { data: { type: "inAppPurchasePricePoints", id: point.id } } },
          },
        ],
      }),
    );
  }
  const iapAvailability = pid ? await c.maybe(`/v2/inAppPurchases/${pid}/inAppPurchaseAvailability`) : null;
  if (iapAvailability) c.same("purchase availability", `set (new territories: ${iapAvailability.attributes?.availableInNewTerritories ? "yes" : "no"}): left as it is`);
  else if (iap.allTerritories) {
    const ids = await allTerritories();
    await c.change("purchase availability", `none → all ${ids.length} territories, and new ones`, () =>
      c.api("POST", "/v1/inAppPurchaseAvailabilities", {
        data: {
          type: "inAppPurchaseAvailabilities",
          attributes: { availableInNewTerritories: true },
          relationships: {
            inAppPurchase: { data: { type: "inAppPurchases", id: pid } },
            availableTerritories: { data: ids.map((t) => ({ type: "territories", id: t })) },
          },
        },
      }),
    );
  }

  if (!screens) say("  = purchase review screenshot: not checked (no --screens)");
  else {
    const file = screens.get(iap.reviewScreenshot);
    const have = pid ? await c.maybe(`/v2/inAppPurchases/${pid}/appStoreReviewScreenshot`) : null;
    const state = have?.attributes?.assetDeliveryState?.state;
    if (have && have.attributes.sourceFileChecksum === file.md5 && state === "COMPLETE") c.same("purchase review screenshot", iap.reviewScreenshot);
    else {
      await c.change("purchase review screenshot", `${have ? `${show(have.attributes.fileName)} (${state})` : "<none>"} → ${iap.reviewScreenshot}`, async () => {
        if (have) {
          try {
            await c.api("DELETE", `/v1/inAppPurchaseAppStoreReviewScreenshots/${have.id}`);
          } catch (error) {
            // A purchase's review screenshot can be locked in its state (HTTP 409, MEDIA_ASSET_DELETE_NOT_ALLOWED).
            if (error.status !== 409 || !/DELETE_NOT_ALLOWED/.test(error.message)) throw error;
            c.todo.push(`purchase ${iap.productId}: App Store Connect does not let the API replace its review screenshot now: upload ${iap.reviewScreenshot} (from the screens run) in the web UI (In-App Purchases › the purchase › Review Information)`);
            return;
          }
        }
        const id = await c.upload("inAppPurchaseAppStoreReviewScreenshots", { inAppPurchaseV2: { data: { type: "inAppPurchases", id: pid } } }, iap.reviewScreenshot, file);
        await c.complete("inAppPurchaseAppStoreReviewScreenshots", [id]);
      });
    }
  }
}

// ---------------------------------------------------------------------------------------------------

function usage() {
  process.stderr.write("usage: asc-listing.cjs check|plan|apply [--variant ai|noai] [--screens <dir>]\n");
  return 2;
}

async function main(argv) {
  const [command, ...rest] = argv;
  if (!["check", "plan", "apply"].includes(command)) return usage();
  let variant = null;
  let screensDir = null;
  for (let i = 0; i < rest.length; i += 2) {
    if (rest[i] === "--variant" && VARIANTS.includes(rest[i + 1])) variant = rest[i + 1];
    else if (rest[i] === "--screens" && rest[i + 1]) screensDir = rest[i + 1];
    else return usage();
  }
  const from = variant ? "--variant" : "ReleaseScope.current.aiProcessing";
  variant ??= defaultVariant();
  say(`${command}: variant ${variant} (from ${from})`);
  const listing = loadListing(variant);
  const found = problems(listing);
  let screens = null;
  if (screensDir) {
    const read = readScreens(screensDir, listing);
    found.push(...read.problems);
    screens = read.files;
    say(`screens: ${screens.size} pictures from ${path.basename(path.resolve(screensDir))}`);
  }
  if (found.length) {
    for (const p of found) say(`problem: ${p}`);
    say(`${found.length} problem(s) in the listing: nothing sent to App Store Connect`);
    return 1;
  }
  if (command === "check") {
    say(`OK: the listing (${listing.locales.map((x) => x.locale).join(", ")}) is within App Store Connect's limits`);
    return 0;
  }
  const c = new Connect(command === "apply");
  await sync(c, listing, screens);
  for (const t of c.todo) say(`owner: ${t}`);
  say(`owner: App Privacy (Data Not Collected → Publish), the Paid Applications Agreement, bank and tax, the purchases on the version page, Submit for Review: in the ASC web UI only`);
  if (command === "plan") say(`OK: plan, variant ${variant}: ${c.changes} change(s) to make`);
  else say(`OK: apply, variant ${variant}: ${c.changes} change(s) made; nothing submitted`);
  return 0;
}

module.exports = { LIMITS, TIERS, FORBIDDEN, PLACEHOLDER, EDITABLE_VERSION, Connect, bundleId, chars, defaultVariant, loadListing, problems, pngSize, readScreens, same, show, sync, versionState };

if (require.main === module) {
  main(process.argv.slice(2)).then(
    (code) => process.exit(code),
    (error) => {
      process.stderr.write(`asc-listing: ${error.message}\n`);
      process.exit(1);
    },
  );
}
