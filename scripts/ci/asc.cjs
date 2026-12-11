#!/usr/bin/env node
// A minimal App Store Connect API client for the TestFlight, listing and beta jobs.
//   node scripts/ci/asc.cjs app-id <bundle-id>           the record's Apple ID; exit 3 when there is none
//   node scripts/ci/asc.cjs wait <app-id> <build> [<s>]  waits until the build is VALID (exit 0),
//                                                        INVALID/FAILED (1) or the time is up (3)
// As a module (scripts/ci/asc-listing.cjs, asc-beta.cjs): request(method, path, body) and transient(error).
// The key comes from the environment only: ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH (the .p8
// file). The token is an ES256 JWT valid for 15 minutes, made per request. No value of the key is
// ever printed; errors name the method, the path without its query, Apple's status and messages.
"use strict";
const { createPrivateKey, sign } = require("node:crypto");
const { readFileSync } = require("node:fs");

const API = "https://api.appstoreconnect.apple.com";
const BUNDLE_ID = /^[A-Za-z0-9.-]{1,155}$/;
const DIGITS = /^\d{1,20}$/;

function usage() {
  process.stderr.write("usage: asc.cjs app-id <bundle-id> | wait <app-id> <build> [<seconds>]\n");
  process.exit(2);
}

function env(name) {
  const value = process.env[name];
  if (!value) {
    process.stderr.write(`asc: ${name} is not set (source the App Store Connect env file first)\n`);
    process.exit(2);
  }
  return value;
}

const b64url = (data) => Buffer.from(data).toString("base64url");

let key;
function token() {
  key ??= createPrivateKey(readFileSync(env("ASC_KEY_PATH")));
  const now = Math.floor(Date.now() / 1000);
  const head = b64url(JSON.stringify({ alg: "ES256", kid: env("ASC_KEY_ID"), typ: "JWT" }));
  const body = b64url(JSON.stringify({ iss: env("ASC_ISSUER_ID"), iat: now, exp: now + 900, aud: "appstoreconnect-v1" }));
  const signature = sign("sha256", Buffer.from(`${head}.${body}`), { key, dsaEncoding: "ieee-p1363" });
  return `${head}.${body}.${b64url(signature)}`;
}

// One API call: a JSON body in and out (none for a 204). An error names the method, the path without
// its query, Apple's status (also as error.status) and messages; never the token.
async function request(method, path, body) {
  const headers = { Authorization: `Bearer ${token()}` };
  if (body !== undefined) headers["Content-Type"] = "application/json";
  const response = await fetch(`${API}${path}`, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
  const text = await response.text();
  if (!response.ok) {
    let detail = text.slice(0, 500);
    try {
      detail = JSON.parse(text)
        .errors.map((e) => `${e.code}: ${e.title}${e.detail ? ` (${e.detail})` : ""}`)
        .join("; ");
    } catch {}
    const error = new Error(`${method} ${path.split("?")[0]} → HTTP ${response.status}: ${detail}`);
    error.status = response.status;
    throw error;
  }
  return text ? JSON.parse(text) : null;
}

const get = (path) => request("GET", path);

async function appId(bundleId) {
  const found = await get(`/v1/apps?filter[bundleId]=${encodeURIComponent(bundleId)}&fields[apps]=bundleId,name`);
  const app = found.data.find((a) => a.attributes.bundleId === bundleId);
  if (!app) {
    process.stderr.write(`asc: no App Store Connect record has the bundle id ${bundleId}\n`);
    return 3;
  }
  console.log(app.id);
  return 0;
}

// A network error (fetch throws a TypeError, "fetch failed") or HTTP 429 / 5xx: worth another try.
// Anything else (401, 403, a bad request) is not going to get better by waiting.
function transient(error) {
  return error instanceof TypeError || /→ HTTP (429|5\d\d):/.test(error.message);
}

const RETRIES = 10;

async function wait(app, build, timeout) {
  const deadline = Date.now() + timeout * 1000;
  let last = "";
  let failures = 0;
  for (;;) {
    let found;
    try {
      found = await get(
        `/v1/builds?filter[app]=${app}&filter[version]=${build}&fields[builds]=version,processingState&limit=5`,
      );
      failures = 0;
    } catch (error) {
      if (!transient(error) || ++failures > RETRIES || Date.now() > deadline) throw error;
      process.stderr.write(`asc: ${error.message}; trying again in 30 s (${failures}/${RETRIES})\n`);
      await new Promise((resolve) => setTimeout(resolve, 30_000));
      continue;
    }
    const b = found.data[0];
    const now = b ? b.attributes.processingState : "NOT_FOUND";
    if (now !== last) {
      console.log(`${new Date().toISOString()} build ${build}: ${now}`);
      last = now;
    }
    if (now === "VALID") return 0;
    if (now === "INVALID" || now === "FAILED") return 1;
    if (Date.now() > deadline) {
      process.stderr.write(`asc: build ${build} is still ${now} after ${timeout} s\n`);
      return 3;
    }
    await new Promise((resolve) => setTimeout(resolve, 30_000));
  }
}

async function main([command, a, b, c]) {
  if (command === "app-id" && BUNDLE_ID.test(a ?? "")) return appId(a);
  if (command === "wait" && DIGITS.test(a ?? "") && DIGITS.test(b ?? "") && (c === undefined || DIGITS.test(c))) {
    return wait(a, b, Number(c ?? 3600));
  }
  usage();
}

module.exports = { request, transient };

if (require.main === module) {
  main(process.argv.slice(2)).then(
    (code) => process.exit(code ?? 0),
    (error) => {
      process.stderr.write(`asc: ${error.message}\n`);
      process.exit(1);
    },
  );
}
