#!/usr/bin/env node
// The remote Xcode dispatcher's choice (remote-xcode.sh): which Mac, if any, takes a job. The exports
// are pure: they read their arguments only. The command line below is remote-xcode.sh's, and reads
// only the files its arguments name (and the settings below). Node, no dependencies.
//
// SETTINGS (from the environment, as remote-xcode.sh passes it; when LK_REMOTE_HOSTS or
// LK_REMOTE_LAPTOPS is unset, the command line falls back to this clone's git config
// lidarka.remote.hosts / lidarka.remote.laptops, as remote-xcode.sh does):
//   LK_REMOTE_HOSTS    the Macs, space-separated SSH aliases, in tie order; required (no default:
//                      the hosts are per clone, never in the repository). A name that is not
//                      [A-Za-z0-9][A-Za-z0-9.-]* or a repeated one is a usage error that never prints
//                      the value
//   LK_REMOTE_LAPTOPS  the hosts on battery, same form; optional (unset or empty: none)
//   LK_XCODE_PIN       the pinned Xcode ("27.2"); remote-xcode.sh `run` sets it from the commit it
//                      builds. Unset: this checkout's config/xcode-version
//
// THE PROBE. A Mac's entry answers `probe` with one line of JSON, an object with these fields (any
// other field is dropped; a field of the wrong type is dropped too):
//   xcode        string   the version `xcodebuild -version` prints on its first line, without
//                         "Xcode " ("27.2"): `^\d+(\.\d+){0,2}$`; any other string is dropped
//   xcodegen, node, bun   boolean  each tool is on the Mac's build PATH (/opt/homebrew/bin first)
//   freeGiB      number   free space on the volume that holds ~/lk-build, in GiB (2^30 bytes)
//   locked       boolean  true while a build holds the Mac's build lock (~/lk-build/lock), a fresh
//                         run is queued, or the Mac's runner has blocked it (~/lk-build/blocked)
//   load1        number   the 1-minute load average, required
//   cores        integer  logical CPUs, at least 1, required
//   memPressure  string   "normal" | "warn" | "critical", required
//   onAC         boolean  on AC power (pmset -g batt)
//   lowPower     boolean  Low Power Mode on (pmset -g: lowpowermode 1)
// The dispatcher sets `host` and `reachable` itself (a Mac never sends them: they are dropped). A
// timeout, an ssh failure, an answer with no JSON object line, or one without valid load1, cores and
// memPressure gives `{ host, reachable: false }` alone.
//
// ELIGIBILITY, `eligible(probe, cfg)`: the first failing check gives the reason; a missing field
// fails its check (closed):
//   unreachable      reachable is not true, or load1, cores or memPressure is missing or invalid
//   xcode-mismatch   xcode is not cfg.xcode
//   toolchain        xcodegen, node or bun is not reported present
//   disk             freeGiB < cfg.gateGiB + cfg.marginGiB (20 + 3: 23 GiB at least)
//   locked           locked is not false
//   battery          a laptop (cfg.laptops) whose onAC is not true; any Mac that
//                    reports onAC false
//   low-power        a laptop whose lowPower is not false; any Mac that reports lowPower true
//
// THE CHOICE, `choose(probes, history, { job, override? }, cfg)`: every host in cfg.hosts is judged
// (a host with no probe is unreachable).
// - Expected seconds of an eligible host: the median of its history rows for the job × max(1, load1
//   / cores) × (memPressure "critical" ? 1.5 : 1).
// - The lowest expected seconds win. A tie, or any eligible host without history for the job, goes
//   to the first eligible host in cfg.hosts (list a desktop Mac first: it keeps a laptop free).
// - `override` skips the choice, not the checks: an ineligible override is an error with its reason.
// - No eligible host: `{ error, reasons }`. An unknown job or override never repeats the value.
// - History rows are `host\tjob\tseconds` (~/.lk-build/history.tsv); any other row is skipped.
//
// COMMAND LINE (remote-xcode.sh):
//   probe-line <host> <answer file>   one probe line from a Mac's answer (stdout of ssh)
//   check <job> [--host <host>]       the arguments alone: exit 0, or exit 2 with the usage
//   choose <probes file> <history file> <job> [--host <host>]
//                                     prints the chosen host; exit 1 when none is eligible (one
//                                     reason per host on stderr), exit 2 on a usage error
//   verdicts <probes file>            `  <host>: eligible` or `  <host>: <reason>`, one per host
// Each file is opened non-blocking and read only when fstat says it is a regular file: a missing one,
// a directory, a FIFO or a device is empty (for the history: no history).
"use strict";
const { closeSync, constants, fstatSync, openSync, readFileSync } = require("node:fs");
const { join } = require("node:path");
const { execFileSync } = require("node:child_process");

const JOBS = Object.freeze(["build", "test", "test-full", "screens", "testflight", "appstore", "appstore-check", "listing-plan", "listing-apply", "beta-plan", "beta-apply", "beta-submit", "beta-submit-dry"]);
/** The disk gate with its margin. */
const DISK = Object.freeze({ gateGiB: 20, marginGiB: 3 });
const TOOLS = Object.freeze(["xcodegen", "node", "bun"]);
const PRESSURES = Object.freeze(["normal", "warn", "critical"]);
/** An Xcode version as `xcodebuild -version` prints it: 27, 27.2 or 27.2.1. */
const XCODE_VERSION = /^\d+(\.\d+){0,2}$/;
const HOST_NAME = /^[A-Za-z0-9][A-Za-z0-9.-]{0,62}$/;

const isNumber = (value) => typeof value === "number" && Number.isFinite(value);
/** The load metrics the score needs: load1 ≥ 0, cores an integer ≥ 1, a known memPressure. */
const scorable = (p) => isNumber(p.load1) && p.load1 >= 0 && Number.isInteger(p.cores) && p.cores >= 1 && PRESSURES.includes(p.memPressure);

/** @returns {{ ok: true } | { ok: false, reason: string, detail?: string }} */
function eligible(probe, cfg) {
  const p = probe && typeof probe === "object" ? probe : {};
  if (p.reachable !== true || !scorable(p)) return { ok: false, reason: "unreachable" };
  if (typeof p.xcode !== "string" || p.xcode !== cfg.xcode) return { ok: false, reason: "xcode-mismatch" };
  const missing = TOOLS.filter((tool) => p[tool] !== true);
  if (missing.length > 0) return { ok: false, reason: "toolchain", detail: `missing: ${missing.join(", ")}` };
  if (!isNumber(p.freeGiB) || p.freeGiB < cfg.gateGiB + cfg.marginGiB) return { ok: false, reason: "disk" };
  if (p.locked !== false) return { ok: false, reason: "locked" };
  const laptop = cfg.laptops.includes(p.host);
  if ((laptop && p.onAC !== true) || p.onAC === false) return { ok: false, reason: "battery" };
  if ((laptop && p.lowPower !== false) || p.lowPower === true) return { ok: false, reason: "low-power" };
  return { ok: true };
}

/** The seconds of each valid `host\tjob\tseconds` row for (host, job); anything else is skipped. */
function durations(history, host, job) {
  const out = [];
  for (const row of Array.isArray(history) ? history : []) {
    if (typeof row !== "string") continue;
    const fields = row.replace(/\r$/, "").split("\t");
    if (fields.length !== 3 || fields[0] !== host || fields[1] !== job) continue;
    if (!/^\d+(\.\d+)?$/.test(fields[2])) continue;
    const seconds = Number(fields[2]);
    if (seconds > 0 && Number.isFinite(seconds)) out.push(seconds);
  }
  return out;
}

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
}

/** Expected seconds of `job` on an eligible (so scorable) probe's host, or null without history. */
function expectedSeconds(probe, history, job) {
  const seconds = durations(history, probe.host, job);
  if (seconds.length === 0) return null;
  const memory = probe.memPressure === "critical" ? 1.5 : 1;
  return median(seconds) * Math.max(1, probe.load1 / probe.cores) * memory;
}

/** @returns {{ host: string } | { error: string, reasons: Record<string, string> }} */
function choose(probes, history, opts, cfg) {
  const { job, override } = opts || {};
  if (!JOBS.includes(job)) return { error: "unknown job", reasons: {} };
  if (override !== undefined && !cfg.hosts.includes(override)) return { error: "unknown host", reasons: {} };
  const byHost = new Map();
  for (const probe of Array.isArray(probes) ? probes : []) {
    if (probe && typeof probe === "object" && cfg.hosts.includes(probe.host) && !byHost.has(probe.host)) byHost.set(probe.host, probe);
  }
  const reasons = {};
  const candidates = [];
  for (const host of override === undefined ? cfg.hosts : [override]) {
    const probe = byHost.get(host) || { host, reachable: false };
    const verdict = eligible(probe, cfg);
    if (verdict.ok) candidates.push(probe);
    else reasons[host] = verdict.detail ? `${verdict.reason} (${verdict.detail})` : verdict.reason;
  }
  if (candidates.length === 0) return { error: override === undefined ? "no eligible Mac" : `${override} is not eligible`, reasons };
  if (override !== undefined) return { host: override };
  const timed = candidates.map((probe) => ({ host: probe.host, seconds: expectedSeconds(probe, history, job) }));
  if (timed.some((t) => t.seconds === null)) return { host: timed[0].host };
  let best = timed[0];
  for (const t of timed.slice(1)) if (t.seconds < best.seconds) best = t;
  return { host: best.host };
}

/**
 * A probe from a Mac's answer: its last line that is a JSON object, field by field (allowlist).
 * @returns {{ probe: object } | { problem: string }} the problem never quotes the answer
 */
function probeFromAnswer(host, text) {
  const lines = String(text).split("\n").map((line) => line.trim()).filter(Boolean).reverse();
  for (const line of lines) {
    let value;
    try {
      value = JSON.parse(line);
    } catch {
      continue;
    }
    if (!value || typeof value !== "object" || Array.isArray(value)) continue;
    const probe = { host, reachable: true };
    if (typeof value.xcode === "string" && XCODE_VERSION.test(value.xcode)) probe.xcode = value.xcode;
    for (const tool of TOOLS) if (typeof value[tool] === "boolean") probe[tool] = value[tool];
    if (isNumber(value.freeGiB) && value.freeGiB >= 0) probe.freeGiB = value.freeGiB;
    if (typeof value.locked === "boolean") probe.locked = value.locked;
    if (isNumber(value.load1) && value.load1 >= 0) probe.load1 = value.load1;
    if (Number.isInteger(value.cores) && value.cores >= 1) probe.cores = value.cores;
    if (PRESSURES.includes(value.memPressure)) probe.memPressure = value.memPressure;
    if (typeof value.onAC === "boolean") probe.onAC = value.onAC;
    if (typeof value.lowPower === "boolean") probe.lowPower = value.lowPower;
    if (!scorable(probe)) return { problem: "no valid load1, cores and memPressure" };
    return { probe };
  }
  return { problem: "no JSON object line" };
}

/**
 * A regular file's text, else "": missing, unreadable, a directory, a FIFO, a device. The open is
 * non-blocking and nothing that is not a regular file is read.
 */
function readRegular(path) {
  let fd;
  try {
    fd = openSync(path, constants.O_RDONLY | constants.O_NONBLOCK);
    return fstatSync(fd).isFile() ? readFileSync(fd, "utf8") : "";
  } catch {
    return "";
  } finally {
    if (fd !== undefined) closeSync(fd);
  }
}

/** How to name the Macs, for the error when none are named. */
const NO_HOSTS =
  'no build Macs configured: git config lidarka.remote.hosts "<ssh alias> …" (and, for laptops, ' +
  'git config lidarka.remote.laptops "<ssh alias> …"), or LK_REMOTE_HOSTS; see docs/dev/remote-builds.md';

/** Space-separated distinct SSH aliases, or a thrown message that names `what` and quotes no value. */
function aliases(text, what) {
  const names = String(text).split(/\s+/).filter(Boolean);
  if (!names.every((h) => HOST_NAME.test(h)) || new Set(names).size !== names.length) {
    throw new Error(`${what}: not a space-separated list of distinct SSH aliases ([A-Za-z0-9][A-Za-z0-9.-]*)`);
  }
  return names;
}

/**
 * The configuration from `env` (LK_REMOTE_HOSTS, LK_REMOTE_LAPTOPS, LK_XCODE_PIN) and, without
 * LK_XCODE_PIN, this checkout's config/xcode-version; throws a message that quotes no value.
 */
function config(env) {
  if (env.LK_REMOTE_HOSTS === undefined) throw new Error(NO_HOSTS);
  const hosts = aliases(env.LK_REMOTE_HOSTS, "LK_REMOTE_HOSTS");
  if (hosts.length === 0) throw new Error("LK_REMOTE_HOSTS: empty; " + NO_HOSTS);
  const laptops = env.LK_REMOTE_LAPTOPS === undefined ? [] : aliases(env.LK_REMOTE_LAPTOPS, "LK_REMOTE_LAPTOPS");
  let xcode = env.LK_XCODE_PIN;
  if (xcode === undefined) xcode = readRegular(join(__dirname, "..", "..", "config", "xcode-version")).trim();
  if (!XCODE_VERSION.test(xcode)) throw new Error("the Xcode pin (LK_XCODE_PIN or config/xcode-version) is not a version");
  return Object.freeze({ hosts: Object.freeze(hosts), laptops: Object.freeze(laptops), xcode, ...DISK });
}

/** This clone's git config value for `key`, or undefined (unset, no git, not a clone). */
function gitSetting(key) {
  try {
    return execFileSync("git", ["-C", join(__dirname, "..", ".."), "config", "--get", key], {
      encoding: "utf8",
      stdio: ["ignore", "pipe", "ignore"],
    }).replace(/\n$/, "");
  } catch {
    return undefined;
  }
}

/** The environment with the host settings filled from git config where it does not set them. */
function settings(env) {
  const out = { ...env };
  if (out.LK_REMOTE_HOSTS === undefined) out.LK_REMOTE_HOSTS = gitSetting("lidarka.remote.hosts");
  if (out.LK_REMOTE_LAPTOPS === undefined) out.LK_REMOTE_LAPTOPS = gitSetting("lidarka.remote.laptops");
  for (const name of ["LK_REMOTE_HOSTS", "LK_REMOTE_LAPTOPS"]) if (out[name] === undefined) delete out[name];
  return out;
}

/** The usage, with this configuration's hosts. */
const usageLine = (hosts) => {
  const h = hosts.join("|");
  return `usage: remote-xcode.sh probe | choose <job> [--host ${h}] | run <job> [--full | --appstore [--check]] [--sha <sha>] [--host ${h}] | run listing [plan | apply] [--variant ai|noai] [--screens <run-id>] [--sha <sha>] [--host ${h}] | run beta [plan | apply | submit <build> [--dry-run] [--yes-this-is-an-appstore-build]] [--sha <sha>] [--host ${h}] | stop <host> <run-id> | fetch <host> <run-id>`;
};

/** `<job> [--host <host>]`: { job, override? }, or a usage error (exit 2). */
function parseChoice(args, hosts) {
  const [job, ...rest] = args;
  const usage = usageLine(hosts);
  if (!job) throw new Error(usage);
  if (!JOBS.includes(job)) throw new Error(`job: not one of ${JOBS.join(", ")}\n${usage}`);
  if (rest.length === 0) return { job };
  if (rest.length !== 2 || rest[0] !== "--host") throw new Error(usage);
  if (!hosts.includes(rest[1])) throw new Error(`--host: not one of ${hosts.join(", ")}\n${usage}`);
  return { job, override: rest[1] };
}

/** The probe lines of a probes file; a line that is not JSON is no probe. */
function readProbes(path) {
  const probes = [];
  for (const line of readRegular(path).split("\n")) {
    try {
      if (line.trim()) probes.push(JSON.parse(line));
    } catch {
      // Not JSON: no probe.
    }
  }
  return probes;
}

function main(argv) {
  const [command, ...args] = argv;
  const usage = (message) => {
    process.stderr.write(`remote-xcode: ${message}\n`);
    return 2;
  };
  let cfg;
  try {
    cfg = config(settings(process.env));
  } catch (error) {
    return usage(error.message);
  }
  if (command === "probe-line") {
    const [host, file] = args;
    if (!cfg.hosts.includes(host) || !file || args.length !== 2) return usage("probe-line <host> <answer file>");
    const answer = probeFromAnswer(host, readRegular(file));
    if ("problem" in answer) process.stderr.write(`remote-xcode: ${host}: the answer to probe is not a probe (${answer.problem})\n`);
    process.stdout.write(`${JSON.stringify("probe" in answer ? answer.probe : { host, reachable: false })}\n`);
    return 0;
  }
  if (command === "check" || command === "choose") {
    const files = command === "choose" ? args.slice(0, 2) : [];
    if (command === "choose" && files.length !== 2) return usage("choose <probes file> <history file> <job> [--host <host>]");
    let opts;
    try {
      opts = parseChoice(args.slice(files.length), cfg.hosts);
    } catch (error) {
      return usage(error.message);
    }
    if (command === "check") return 0;
    const result = choose(readProbes(files[0]), readRegular(files[1]).split("\n"), opts, cfg);
    if ("host" in result) {
      process.stdout.write(`${result.host}\n`);
      return 0;
    }
    const lines = Object.entries(result.reasons).map(([host, reason]) => `  ${host}: ${reason}\n`);
    process.stderr.write(`remote-xcode: ${result.error} for ${opts.job}:\n${lines.join("")}`);
    return 1;
  }
  if (command === "verdicts") {
    if (args.length !== 1 || !args[0]) return usage("verdicts <probes file>");
    const probes = readProbes(args[0]);
    for (const host of cfg.hosts) {
      const probe = probes.find((p) => p && typeof p === "object" && p.host === host) || { host, reachable: false };
      const verdict = eligible(probe, cfg);
      const text = verdict.ok ? "eligible" : verdict.detail ? `${verdict.reason} (${verdict.detail})` : verdict.reason;
      process.stdout.write(`  ${host}: ${text}\n`);
    }
    return 0;
  }
  return usage(usageLine(cfg.hosts));
}

module.exports = { JOBS, choose, config, eligible, probeFromAnswer };

if (require.main === module) process.exitCode = main(process.argv.slice(2));
