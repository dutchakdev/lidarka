// node --test scripts/ci/*.test.cjs
// The App Store listing (config/app-store/) against App Store Connect's limits and the listing's own
// rules, and scripts/ci/asc-listing.cjs's plan and apply against a fake App Store Connect.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const zlib = require("node:zlib");
const { Connect, LIMITS, TIERS, defaultVariant, loadListing, problems, readScreens, sync } = require("./asc-listing.cjs");

const ROOT = path.resolve(__dirname, "../..");
const chars = (s) => [...s].length;

test("both variants are within App Store Connect's limits and the listing's rules", () => {
  for (const variant of ["ai", "noai"]) {
    const l = loadListing(variant);
    assert.deepEqual(problems(l), [], variant);
    for (const x of l.locales) {
      assert.ok(chars(x.name) <= 30 && chars(x.subtitle) <= 30, `${variant} ${x.locale} name, subtitle`);
      assert.ok(chars(x.promotionalText) <= 170, `${variant} ${x.locale} promotional text`);
      assert.ok(Buffer.byteLength(x.keywords) <= 100, `${variant} ${x.locale} keywords: ${Buffer.byteLength(x.keywords)} bytes`);
      assert.ok(chars(x.description) <= 4000, `${variant} ${x.locale} description`);
      for (const url of [x.privacyPolicyUrl, x.supportUrl, x.marketingUrl]) assert.match(url, /^https:\/\//);
    }
    assert.ok(chars(l.review.notes) <= 4000);
    for (const iap of l.iaps) for (const x of iap.localizations) assert.ok(chars(x.name) <= 30 && chars(x.description) <= 45, `${variant} ${iap.tier} ${x.locale} purchase`);
  }
  assert.deepEqual(LIMITS, { name: 30, subtitle: 30, promotionalText: 170, keywordsBytes: 100, description: 4000, notes: 4000, iapName: 30, iapDescription: 45, iapReviewNote: 4000 });
});

test("problems: each limit and rule is caught", () => {
  const l = loadListing("ai");
  const bad = structuredClone(l);
  bad.locales[0].name = "x".repeat(31);
  bad.locales[0].subtitle = "Open source scanner";
  bad.locales[0].promotionalText = "y".repeat(171);
  bad.locales[1].keywords = "сканування,".repeat(6);
  bad.locales[1].description = "z".repeat(4001);
  bad.locales[1].supportUrl = "http://example.com/";
  bad.review.notes = "then <where the AI action is>.";
  bad.iaps[0].localizations[0].name = "Support Lidarka, all features!";
  bad.iaps[1].localizations[1].description = "д".repeat(46);
  bad.iaps[2].productId = "com.dutchakdev.lidarka.premium";
  bad.iaps[3].price.customerPrice = "9.99";
  const found = problems(bad).join("\n");
  for (const want of [
    /en-US name: 31 characters, the limit is 30/,
    /en-US subtitle: says "Open source"/,
    /en-US promotional text: 171 characters/,
    /uk keywords: \d+ bytes, the limit is 100/,
    /uk description: 4001 characters/,
    /uk supportUrl: not an https URL/,
    /review notes: a placeholder is left: <where the AI action is>/,
    /in-app purchase patron en-US display name: says "all features"/,
    /in-app purchase supporter uk description: 46 characters, the limit is 45/,
    /in-app purchase hero: product id com\.dutchakdev\.lidarka\.premium is not <bundle id>\.hero/,
    /in-app purchase magnate: price 9\.99 is not above hero's/,
  ]) {
    assert.match(found, want);
  }
});

test("the default variant is the code's: ReleaseScope.current.aiProcessing", () => {
  const swift = fs.readFileSync(path.join(ROOT, "Packages/LidarkaCore/Sources/ScanCore/ReleaseScope.swift"), "utf8");
  const ai = /static let current = ReleaseScope\([^)]*aiProcessing:\s*true/.test(swift);
  assert.equal(defaultVariant(), ai ? "ai" : "noai");
  assert.equal(defaultVariant("public static let current = ReleaseScope(roomMode: false, macApp: false, aiProcessing: false)"), "noai");
  assert.equal(defaultVariant("public static let current = ReleaseScope(roomMode: false, macApp: false, aiProcessing: true)\n.x"), "ai");
  assert.throws(() => defaultVariant("nothing here"), /pass --variant/);
});

test("the four tiers, cheapest first, are App/Lidarka.storekit's, with the texts of the code's variant", () => {
  const store = JSON.parse(fs.readFileSync(path.join(ROOT, "App/Lidarka.storekit"), "utf8"));
  const l = loadListing(defaultVariant());
  assert.deepEqual(TIERS, ["patron", "supporter", "hero", "magnate"]);
  assert.deepEqual(l.iaps.map((x) => x.tier), TIERS);
  assert.deepEqual(l.iaps.map((x) => x.productId), TIERS.map((t) => `com.dutchakdev.lidarka.${t}`));
  assert.equal(store.products.length, l.iaps.length);
  for (const [i, iap] of l.iaps.entries()) {
    const product = store.products[i];
    assert.equal(product.productID, iap.productId);
    assert.equal(product.referenceName, iap.referenceName);
    assert.equal(product.type, "NonConsumable");
    assert.equal(iap.type, "NON_CONSUMABLE");
    assert.equal(product.familyShareable, iap.familySharable);
    assert.equal(iap.familySharable, false);
    assert.equal(Number(product.displayPrice), Number(iap.price.customerPrice), iap.tier);
    assert.equal(iap.price.territory, "USA");
    const byLocale = Object.fromEntries(product.localizations.map((x) => [x.locale.replace("_", "-"), x]));
    for (const x of iap.localizations) {
      assert.equal(byLocale[x.locale]?.displayName, x.name, `${iap.tier} ${x.locale}`);
      assert.equal(byLocale[x.locale]?.description, x.description, `${iap.tier} ${x.locale}`);
    }
  }
  // The first tier is the product already in App Store Connect.
  assert.equal(l.iaps[1].productId, "com.dutchakdev.lidarka.supporter");
  assert.equal(l.iaps[1].referenceName, "Supporter (lifetime)");
});

test("the doc points to the listing instead of copying its texts", () => {
  const doc = fs.readFileSync(path.join(ROOT, "docs/release/app-store.md"), "utf8");
  assert.match(doc, /config\/app-store\/listing\.json/);
  const l = loadListing("ai");
  for (const x of l.locales) assert.ok(!doc.includes(x.description.split("\n")[0]), `${x.locale}: the description's first line is copied in the doc`);
  assert.ok(!doc.includes(l.review.notes.split("\n")[0]), "the review notes are copied in the doc");
});

// A PNG of the given size (one grey row repeated), enough for the header check and an MD5.
function png(width, height, seed) {
  const crcTable = Array.from({ length: 256 }, (_, n) => {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    return c >>> 0;
  });
  const crc = (buf) => {
    let c = 0xffffffff;
    for (const b of buf) c = crcTable[(c ^ b) & 0xff] ^ (c >>> 8);
    return (c ^ 0xffffffff) >>> 0;
  };
  const chunk = (type, data) => {
    const len = Buffer.alloc(4);
    len.writeUInt32BE(data.length);
    const body = Buffer.concat([Buffer.from(type), data]);
    const sum = Buffer.alloc(4);
    sum.writeUInt32BE(crc(body));
    return Buffer.concat([len, body, sum]);
  };
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8;
  ihdr[9] = 0;
  const row = Buffer.alloc(width + 1, seed % 256);
  row[0] = 0;
  const raw = Buffer.concat(Array.from({ length: height }, () => row));
  return Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), chunk("IHDR", ihdr), chunk("IDAT", zlib.deflateSync(raw)), chunk("IEND", Buffer.alloc(0))]);
}

/** A screens run's folder with every picture the listing needs (seed changes their bytes). */
function screensDir(l, seed = 1) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "lk-listing-"));
  let n = seed;
  for (const s of l.screenshots) for (const name of s.files) fs.writeFileSync(path.join(dir, name), png(s.width, s.height, n++));
  for (const iap of l.iaps) if (!fs.existsSync(path.join(dir, iap.reviewScreenshot))) fs.writeFileSync(path.join(dir, iap.reviewScreenshot), png(1320, 2868, n++));
  return dir;
}

test("readScreens: every picture there, a PNG of its device's size, checked in sizes.tsv", () => {
  const l = loadListing("noai");
  const dir = screensDir(l);
  try {
    let r = readScreens(dir, l);
    assert.deepEqual(r.problems, []);
    assert.equal(r.files.size, 21);
    fs.writeFileSync(path.join(dir, "ipad13-uk-light-viewer-noai.png"), png(1320, 2868, 9));
    fs.rmSync(path.join(dir, "iphone69-en-light-export-noai.png"));
    fs.writeFileSync(path.join(dir, "sizes.tsv"), "name\twidth\theight\tok\niphone69-uk-light-library-noai.png\t1320\t2868\tNO\n");
    r = readScreens(dir, l);
    const found = r.problems.join("\n");
    assert.match(found, /ipad13-uk-light-viewer-noai\.png: 1320×2868, not 2064×2752/);
    assert.match(found, /iphone69-en-light-export-noai\.png: not in/);
    assert.match(found, /iphone69-uk-light-library-noai\.png: not checked "yes" in sizes\.tsv/);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

// ---------------------------------------------------------------------------------------------------
// A fake App Store Connect: the resources the listing touches, as a new app record has them.

function fakeConnect(bundleId) {
  let next = 1;
  const newId = () => String(next++);
  const db = {
    app: { id: "app", attributes: { bundleId, name: "Lidarka", primaryLocale: "en-US", contentRightsDeclaration: null } },
    info: { id: "info", attributes: { state: "PREPARE_FOR_SUBMISSION" }, primary: null, secondary: null },
    infoLocs: [{ id: "il", attributes: { locale: "en-US", name: "Lidarka", subtitle: null, privacyPolicyUrl: null } }],
    age: { id: "age", attributes: { alcoholTobaccoOrDrugUseOrReferences: null, gambling: null, unrestrictedWebAccess: null, violenceRealistic: "INFREQUENT_OR_MILD", kidsAgeBand: null, lootBox: null, brandNewQuestion: null } },
    versions: [{ id: "v", attributes: { platform: "IOS", versionString: "1.0", appStoreState: "PREPARE_FOR_SUBMISSION", releaseType: "AFTER_APPROVAL", copyright: null } }],
    versionLocs: [{ id: "vl", attributes: { locale: "en-US", description: null, keywords: null, promotionalText: null, supportUrl: null, marketingUrl: null } }],
    review: null,
    priceSchedule: null,
    availability: null,
    iaps: [],
    iapLocs: [],
    iapPrice: new Map(),
    iapAvailability: new Map(),
    iapShot: new Map(),
    sets: [],
    shots: [],
    assets: new Map(),
  };
  const calls = [];
  const territories = ["USA", "UKR", "GBR"];
  const ok = (data, extra = {}) => ({ data, links: {}, ...extra });
  const notFound = () => Object.assign(new Error("→ HTTP 404: NOT_FOUND"), { status: 404 });
  const asset = (kind, attrs, rel) => {
    const id = newId();
    const a = { id, type: kind, attributes: { ...attrs, sourceFileChecksum: null, assetDeliveryState: { state: "AWAITING_UPLOAD" }, uploadOperations: [{ method: "PUT", url: `fake://upload/${id}`, offset: 0, length: attrs.fileSize, requestHeaders: [{ name: "Content-Type", value: "image/png" }] }] }, rel, received: 0 };
    db.assets.set(id, a);
    return a;
  };
  const view = (a) => ({ id: a.id, type: a.type, attributes: { ...a.attributes, uploadOperations: a.attributes.assetDeliveryState.state === "AWAITING_UPLOAD" ? a.attributes.uploadOperations : null } });
  const routes = [
    ["GET", /^\/v1\/apps\?filter\[bundleId\]=/, () => ok([db.app])],
    ["PATCH", /^\/v1\/apps\/app$/, (b) => (Object.assign(db.app.attributes, b.data.attributes), ok(db.app))],
    ["GET", /^\/v1\/apps\/app\/appInfos/, () => ok([db.info])],
    ["GET", /^\/v1\/appInfos\/info\?include/, () => ok({ ...db.info, relationships: { primaryCategory: { data: db.info.primary && { type: "appCategories", id: db.info.primary } }, secondaryCategory: { data: db.info.secondary && { type: "appCategories", id: db.info.secondary } } } })],
    ["PATCH", /^\/v1\/appInfos\/info$/, (b) => ((db.info.primary = b.data.relationships.primaryCategory.data.id), (db.info.secondary = b.data.relationships.secondaryCategory.data.id), ok(db.info))],
    ["GET", /^\/v1\/appInfos\/info\/appInfoLocalizations/, () => ok(db.infoLocs)],
    ["POST", /^\/v1\/appInfoLocalizations$/, (b) => { const x = { id: newId(), attributes: { ...b.data.attributes } }; db.infoLocs.push(x); return ok(x); }],
    ["PATCH", /^\/v1\/appInfoLocalizations\/(\w+)$/, (b, m) => { const x = db.infoLocs.find((i) => i.id === m[1]); Object.assign(x.attributes, b.data.attributes); return ok(x); }],
    ["GET", /^\/v1\/appInfos\/info\/ageRatingDeclaration$/, () => ok(db.age)],
    ["PATCH", /^\/v1\/ageRatingDeclarations\/age$/, (b) => (Object.assign(db.age.attributes, b.data.attributes), ok(db.age))],
    ["GET", /^\/v1\/apps\/app\/appStoreVersions/, () => ok(db.versions)],
    ["PATCH", /^\/v1\/appStoreVersions\/v$/, (b) => (Object.assign(db.versions[0].attributes, b.data.attributes), ok(db.versions[0]))],
    ["GET", /^\/v1\/appStoreVersions\/v\/appStoreVersionLocalizations/, () => ok(db.versionLocs)],
    ["POST", /^\/v1\/appStoreVersionLocalizations$/, (b) => { const x = { id: newId(), attributes: { ...b.data.attributes } }; db.versionLocs.push(x); return ok(x); }],
    ["PATCH", /^\/v1\/appStoreVersionLocalizations\/(\w+)$/, (b, m) => { const x = db.versionLocs.find((i) => i.id === m[1]); Object.assign(x.attributes, b.data.attributes); return ok(x); }],
    ["GET", /^\/v1\/appStoreVersions\/v\/appStoreReviewDetail$/, () => { if (!db.review) throw notFound(); return ok(db.review); }],
    ["POST", /^\/v1\/appStoreReviewDetails$/, (b) => ((db.review = { id: "rd", attributes: { contactEmail: null, ...b.data.attributes } }), ok(db.review))],
    ["PATCH", /^\/v1\/appStoreReviewDetails\/rd$/, (b) => (Object.assign(db.review.attributes, b.data.attributes), ok(db.review))],
    ["GET", /^\/v1\/appStoreVersions\/v\/build$/, () => ok(null)],
    ["GET", /^\/v1\/builds\?/, () => ok([], { meta: { paging: { total: 0 } } })],
    ["GET", /^\/v1\/apps\/app\/appPriceSchedule$/, () => ok({ id: "app" })],
    ["GET", /^\/v1\/appPriceSchedules\/app\/manualPrices/, () => { if (!db.priceSchedule) throw notFound(); return ok([{ id: "p", type: "appPrices" }], { included: [{ type: "appPricePoints", id: db.priceSchedule, attributes: { customerPrice: "0.0" } }] }); }],
    ["GET", /^\/v1\/apps\/app\/appPricePoints\?filter\[territory\]=USA/, () => ok([{ id: "pp-099", attributes: { customerPrice: "0.99" } }, { id: "pp-0", attributes: { customerPrice: "0.0" } }])],
    ["POST", /^\/v1\/appPriceSchedules$/, (b) => ((db.priceSchedule = b.included[0].relationships.appPricePoint.data.id), ok({ id: "app" }))],
    ["GET", /^\/v1\/territories/, () => ok(territories.map((id) => ({ id, type: "territories" })))],
    ["GET", /^\/v1\/apps\/app\/appAvailabilityV2$/, () => { if (!db.availability) throw notFound(); return ok(db.availability); }],
    ["POST", /^\/v2\/appAvailabilities$/, (b) => ((db.availability = { id: "av", attributes: b.data.attributes, n: b.included.length }), ok(db.availability))],
    ["GET", /^\/v1\/apps\/app\/inAppPurchasesV2\?filter\[productId\]=([^&]+)/, (b, m) => ok(db.iaps.filter((x) => x.attributes.productId === decodeURIComponent(m[1])))],
    ["POST", /^\/v2\/inAppPurchases$/, (b) => { const x = { id: `iap${newId()}`, attributes: { state: "MISSING_METADATA", ...b.data.attributes } }; db.iaps.push(x); return ok(x); }],
    ["PATCH", /^\/v2\/inAppPurchases\/(\w+)$/, (b, m) => { const x = db.iaps.find((i) => i.id === m[1]); Object.assign(x.attributes, b.data.attributes); return ok(x); }],
    ["GET", /^\/v2\/inAppPurchases\/(\w+)\/inAppPurchaseLocalizations/, (b, m) => ok(db.iapLocs.filter((x) => x.iap === m[1]).map(({ id, attributes }) => ({ id, attributes })))],
    ["POST", /^\/v1\/inAppPurchaseLocalizations$/, (b) => { const x = { id: newId(), iap: b.data.relationships.inAppPurchaseV2.data.id, attributes: { ...b.data.attributes } }; db.iapLocs.push(x); return ok(x); }],
    ["PATCH", /^\/v1\/inAppPurchaseLocalizations\/(\w+)$/, (b, m) => { const x = db.iapLocs.find((i) => i.id === m[1]); Object.assign(x.attributes, b.data.attributes); return ok(x); }],
    ["GET", /^\/v2\/inAppPurchases\/(\w+)\/iapPriceSchedule$/, (b, m) => { if (!db.iapPrice.has(m[1])) throw notFound(); return ok({ id: m[1] }); }],
    ["GET", /^\/v1\/inAppPurchasePriceSchedules\/(\w+)\/manualPrices/, (b, m) => { const point = db.iapPrice.get(m[1]); return ok([{ id: "ip", attributes: { startDate: null }, relationships: { territory: { data: { id: "USA" } }, inAppPurchasePricePoint: { data: { id: point } } } }], { included: [{ type: "inAppPurchasePricePoints", id: point, attributes: { customerPrice: point.split("-").at(-1) } }] }); }],
    ["GET", /^\/v2\/inAppPurchases\/(\w+)\/pricePoints\?filter\[territory\]=USA/, (b, m) => ok(["0.99", "3.99", "4.99", "9.99", "98.99", "99.0", "99.99"].map((price) => ({ id: `ipp-${m[1]}-${price}`, attributes: { customerPrice: price } })))],
    ["POST", /^\/v1\/inAppPurchasePriceSchedules$/, (b) => { const point = b.included[0].relationships.inAppPurchasePricePoint.data.id; assert.ok(point.startsWith(`ipp-${b.data.relationships.inAppPurchase.data.id}-`), "the purchase's own price point"); db.iapPrice.set(b.data.relationships.inAppPurchase.data.id, point); return ok({ id: b.data.relationships.inAppPurchase.data.id }); }],
    ["GET", /^\/v2\/inAppPurchases\/(\w+)\/inAppPurchaseAvailability$/, (b, m) => { if (!db.iapAvailability.has(m[1])) throw notFound(); return ok(db.iapAvailability.get(m[1])); }],
    ["POST", /^\/v1\/inAppPurchaseAvailabilities$/, (b) => { const x = { id: newId(), attributes: b.data.attributes }; db.iapAvailability.set(b.data.relationships.inAppPurchase.data.id, x); return ok(x); }],
    ["GET", /^\/v2\/inAppPurchases\/(\w+)\/appStoreReviewScreenshot$/, (b, m) => ok(db.iapShot.has(m[1]) ? view(db.assets.get(db.iapShot.get(m[1]))) : null)],
    ["POST", /^\/v1\/inAppPurchaseAppStoreReviewScreenshots$/, (b) => { const a = asset("inAppPurchaseAppStoreReviewScreenshots", b.data.attributes); db.iapShot.set(b.data.relationships.inAppPurchaseV2.data.id, a.id); return ok(view(a)); }],
    ["DELETE", /^\/v1\/inAppPurchaseAppStoreReviewScreenshots\/(\w+)$/, (b, m) => { db.assets.delete(m[1]); for (const [k, v] of db.iapShot) if (v === m[1]) db.iapShot.delete(k); return null; }],
    ["GET", /^\/v1\/appStoreVersionLocalizations\/(\w+)\/appScreenshotSets/, (b, m) => ok(db.sets.filter((s) => s.loc === m[1]).map(({ id, attributes }) => ({ id, attributes })))],
    ["POST", /^\/v1\/appScreenshotSets$/, (b) => {
      const type = b.data.attributes.screenshotDisplayType;
      if (type === "APP_IPHONE_69") throw Object.assign(new Error("POST /v1/appScreenshotSets → HTTP 409: ENTITY_ERROR.ATTRIBUTE.INVALID"), { status: 409 });
      const s = { id: newId(), attributes: { screenshotDisplayType: type }, loc: b.data.relationships.appStoreVersionLocalization.data.id, order: [] };
      db.sets.push(s);
      return ok({ id: s.id, attributes: s.attributes });
    }],
    ["GET", /^\/v1\/appScreenshotSets\/(\w+)\/appScreenshots/, (b, m) => ok(db.sets.find((s) => s.id === m[1]).order.map((id) => view(db.assets.get(id))))],
    ["POST", /^\/v1\/appScreenshots$/, (b) => { const a = asset("appScreenshots", b.data.attributes); const s = db.sets.find((x) => x.id === b.data.relationships.appScreenshotSet.data.id); s.order.push(a.id); return ok(view(a)); }],
    ["DELETE", /^\/v1\/appScreenshots\/(\w+)$/, (b, m) => { for (const s of db.sets) s.order = s.order.filter((id) => id !== m[1]); db.assets.delete(m[1]); return null; }],
    ["PATCH", /^\/v1\/appScreenshotSets\/(\w+)\/relationships\/appScreenshots$/, (b, m) => { const s = db.sets.find((x) => x.id === m[1]); assert.deepEqual([...b.data.map((d) => d.id)].sort(), [...s.order].sort()); s.order = b.data.map((d) => d.id); return null; }],
    ["PATCH", /^\/v1\/(appScreenshots|inAppPurchaseAppStoreReviewScreenshots)\/(\w+)$/, (b, m) => {
      const a = db.assets.get(m[2]);
      assert.equal(a.received, a.attributes.fileSize, "every byte uploaded before the commit");
      a.attributes.sourceFileChecksum = b.data.attributes.sourceFileChecksum;
      a.attributes.assetDeliveryState = { state: "UPLOAD_COMPLETE" };
      return ok(view(a));
    }],
    ["GET", /^\/v1\/(appScreenshots|inAppPurchaseAppStoreReviewScreenshots)\/(\w+)$/, (b, m) => {
      const a = db.assets.get(m[2]);
      if (a.attributes.assetDeliveryState.state === "UPLOAD_COMPLETE") a.attributes.assetDeliveryState = { state: "COMPLETE" };
      return ok(view(a));
    }],
  ];
  const asc = {
    poll: 0,
    transient: () => false,
    async request(method, p, body) {
      calls.push(`${method} ${p.split("?")[0]}`);
      for (const [m, re, fn] of routes) {
        const match = re.exec(p);
        if (m === method && match) return structuredClone(fn(body, match));
      }
      throw new Error(`fake App Store Connect: no route for ${method} ${p}`);
    },
    async upload(url, { method, body }) {
      assert.equal(method, "PUT");
      const a = db.assets.get(/^fake:\/\/upload\/(\w+)$/.exec(url)[1]);
      a.received += body.length;
      return { ok: true, status: 200 };
    },
  };
  return { asc, db, calls };
}

async function run(apply, l, screens, fake) {
  const lines = [];
  const write = process.stdout.write;
  process.stdout.write = (s) => (lines.push(String(s)), true);
  const c = new Connect(apply, fake.asc);
  try {
    await sync(c, l, screens);
  } finally {
    process.stdout.write = write;
  }
  return { c, out: lines.join("") };
}

test("plan reads only; apply makes App Store Connect match; then plan finds nothing to change", async () => {
  const l = loadListing("ai");
  const dir = screensDir(l);
  try {
    const screens = readScreens(dir, l).files;
    const fake = fakeConnect(l.bundleId);
    let r = await run(false, l, screens, fake);
    assert.ok(fake.calls.every((call) => call.startsWith("GET ")), "a plan only reads");
    assert.ok(r.c.changes > 0);
    assert.match(r.out, /~ would version \(PREPARE_FOR_SUBMISSION\): versionString "1\.0" → "1\.0\.0"/);
    assert.match(r.out, /~ would uk: add the locale/);
    assert.match(r.out, /~ would create the purchase/);

    r = await run(true, l, screens, fake);
    assert.ok(!fake.calls.some((call) => /reviewSubmission|appStoreVersionSubmission|DELETE \/v1\/(apps|appStoreVersions|builds|inAppPurchases)\b/.test(call)), "never submits or deletes the app, a version or a purchase");
    const { db } = fake;
    assert.equal(db.app.attributes.contentRightsDeclaration, "DOES_NOT_USE_THIRD_PARTY_CONTENT");
    assert.deepEqual([db.info.primary, db.info.secondary], ["GRAPHICS_AND_DESIGN", "UTILITIES"]);
    assert.deepEqual(db.infoLocs.map((x) => x.attributes.locale).sort(), ["en-US", "uk"]);
    assert.equal(db.infoLocs.find((x) => x.attributes.locale === "uk").attributes.privacyPolicyUrl, "https://dutchakdev.github.io/lidarka/uk/privacy/");
    assert.deepEqual(db.age.attributes, { alcoholTobaccoOrDrugUseOrReferences: "NONE", gambling: false, unrestrictedWebAccess: false, violenceRealistic: "NONE", kidsAgeBand: null, lootBox: false, brandNewQuestion: null });
    assert.deepEqual(db.versions[0].attributes, { platform: "IOS", versionString: "1.0.0", appStoreState: "PREPARE_FOR_SUBMISSION", releaseType: "MANUAL", copyright: "2026 Roman Dutchak" });
    assert.equal(db.versionLocs.find((x) => x.attributes.locale === "uk").attributes.description, l.locales[1].description);
    assert.deepEqual(db.review.attributes, { contactEmail: null, notes: l.review.notes, demoAccountRequired: false });
    assert.equal(db.priceSchedule, "pp-0");
    assert.equal(db.availability.n, 3);
    assert.deepEqual(db.iaps.map((x) => x.attributes.productId), l.iaps.map((x) => x.productId));
    for (const [i, iap] of l.iaps.entries()) {
      const x = db.iaps[i];
      assert.equal(x.attributes.inAppPurchaseType, "NON_CONSUMABLE");
      assert.equal(x.attributes.familySharable, false);
      assert.equal(x.attributes.name, iap.referenceName);
      assert.equal(x.attributes.reviewNote, iap.reviewNote);
      assert.equal(Number(db.iapPrice.get(x.id).split("-").at(-1)), Number(iap.price.customerPrice), iap.tier);
      assert.ok(db.iapAvailability.has(x.id), `${iap.tier} available`);
      assert.ok(db.iapShot.has(x.id), `${iap.tier} review screenshot`);
      const locs = db.iapLocs.filter((y) => y.iap === x.id);
      assert.deepEqual(locs.map((y) => y.attributes.name).sort(), iap.localizations.map((y) => y.name).sort());
      assert.deepEqual(locs.map((y) => y.attributes.description).sort(), iap.localizations.map((y) => y.description).sort());
    }
    assert.equal(db.sets.length, 4);
    assert.ok(db.sets.every((s) => ["APP_IPHONE_67", "APP_IPAD_PRO_3GEN_129"].includes(s.attributes.screenshotDisplayType)), "the next display type when one is refused");
    for (const s of l.screenshots) {
      const loc = db.versionLocs.find((x) => x.attributes.locale === s.locale).id;
      const set = db.sets.find((x) => x.loc === loc && s.displayTypes.includes(x.attributes.screenshotDisplayType));
      assert.deepEqual(set.order.map((id) => db.assets.get(id).attributes.fileName), s.files);
    }
    assert.ok(r.c.todo.some((t) => /"brandNewQuestion" is not answered/.test(t)), "an unknown age rating question is reported, not guessed");
    assert.ok(r.c.todo.some((t) => /App Review contact: contactFirstName, contactLastName, contactPhone, contactEmail empty/.test(t)));

    fake.calls.length = 0;
    r = await run(false, l, screens, fake);
    assert.equal(r.c.changes, 0, r.out);
    assert.ok(fake.calls.every((call) => call.startsWith("GET ")));

    // One picture changed: only it is uploaded, the rest of its set stays, in order.
    const changed = l.screenshots[0].files[2];
    fs.writeFileSync(path.join(dir, changed), png(1320, 2868, 999));
    const again = readScreens(dir, l).files;
    const before = db.assets.size;
    r = await run(true, l, again, fake);
    assert.equal(r.c.changes, 1, r.out);
    assert.equal(db.assets.size, before);
    assert.match(r.out, /en-US iphone69: 7 → 7 \(6 kept, 1 to delete, 1 to upload, then in order\)/);
    r = await run(false, l, again, fake);
    assert.equal(r.c.changes, 0, r.out);

    // The other variant replaces the sets and the texts that differ, and nothing else.
    const noai = loadListing("noai");
    const dir2 = screensDir(noai, 500);
    try {
      const screens2 = readScreens(dir2, noai).files;
      r = await run(true, noai, screens2, fake);
      assert.ok(r.c.changes > 0);
      r = await run(false, noai, screens2, fake);
      assert.equal(r.c.changes, 0, r.out);
    } finally {
      fs.rmSync(dir2, { recursive: true, force: true });
    }
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("a plan for the tiers still to create checks their prices through the one that exists", async () => {
  const l = loadListing("ai");
  const fake = fakeConnect(l.bundleId);
  // The supporter purchase as App Store Connect has it: Ready to Submit, at 4.99.
  fake.db.iaps.push({ id: "iapS", attributes: { productId: "com.dutchakdev.lidarka.supporter", inAppPurchaseType: "NON_CONSUMABLE", state: "READY_TO_SUBMIT", name: "Supporter (lifetime)", reviewNote: "old", familySharable: false } });
  fake.db.iapPrice.set("iapS", "ipp-iapS-4.99");
  let r = await run(false, l, null, fake);
  assert.ok(fake.calls.every((call) => call.startsWith("GET ")), "a plan only reads");
  assert.equal((r.out.match(/~ would create the purchase/g) ?? []).length, 3, r.out);
  assert.match(r.out, /in-app purchase com\.dutchakdev\.lidarka\.magnate \(magnate\)[\s\S]*~ would purchase price: <empty> → 99\.00 \(USA price point 99\.0;/);
  assert.match(r.out, /in-app purchase com\.dutchakdev\.lidarka\.supporter \(supporter\)[\s\S]*= purchase price: 4\.99/);
  assert.match(r.out, /~ would purchase \(READY_TO_SUBMIT\): reviewNote "old" →/);
  assert.ok(fake.calls.includes("GET /v2/inAppPurchases/iapS/pricePoints"));

  // A price App Store Connect has no point for: the plan stops and names the nearest.
  const odd = structuredClone(l);
  odd.iaps[3].price.customerPrice = "99.50";
  await assert.rejects(run(false, odd, null, fake), /no USA price point of 99\.50 for com\.dutchakdev\.lidarka\.magnate \(the nearest: 98\.99, 99\.0, 99\.99\)/);
});
