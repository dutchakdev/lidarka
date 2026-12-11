// Tests of the dispatcher's choice: node --test scripts/remote-xcode/remote-xcode-choose.test.cjs
// The hosts here are made-up SSH aliases: the real ones live in each clone's git config.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const { mkdtempSync, rmSync, writeFileSync } = require("node:fs");
const { tmpdir } = require("node:os");
const { join } = require("node:path");
const { JOBS, choose, config, eligible, probeFromAnswer } = require("./remote-xcode-choose.cjs");

const CLI = join(__dirname, "remote-xcode-choose.cjs");
const cfgOf = (env) => config({ LK_XCODE_PIN: "27.2", ...env });
const cfg = cfgOf({ LK_REMOTE_HOSTS: "desk lap", LK_REMOTE_LAPTOPS: "lap" });
const ready = (host, extra = {}) => ({
  host,
  reachable: true,
  xcode: "27.2",
  xcodegen: true,
  node: true,
  bun: true,
  freeGiB: 100,
  locked: false,
  load1: 1,
  cores: 8,
  memPressure: "normal",
  onAC: true,
  lowPower: false,
  ...extra,
});

test("config: the hosts are required and have no default", () => {
  assert.throws(() => config({ LK_XCODE_PIN: "27.2" }), /git config lidarka\.remote\.hosts/);
  assert.throws(() => cfgOf({ LK_REMOTE_HOSTS: "" }), /LK_REMOTE_HOSTS: empty/);
  assert.throws(() => cfgOf({ LK_REMOTE_HOSTS: "  " }), /LK_REMOTE_HOSTS: empty/);
});

test("config: hosts in tie order, laptops optional", () => {
  assert.deepEqual(cfg.hosts, ["desk", "lap"]);
  assert.deepEqual(cfg.laptops, ["lap"]);
  assert.equal(cfg.xcode, "27.2");
  assert.deepEqual(cfgOf({ LK_REMOTE_HOSTS: " b  a " }).hosts, ["b", "a"]);
  assert.deepEqual(cfgOf({ LK_REMOTE_HOSTS: "a" }).laptops, []);
  assert.deepEqual(cfgOf({ LK_REMOTE_HOSTS: "a", LK_REMOTE_LAPTOPS: "" }).laptops, []);
  assert.ok(Object.isFrozen(cfg) && Object.isFrozen(cfg.hosts) && Object.isFrozen(cfg.laptops));
});

test("config: a bad or repeated alias is refused without quoting it", () => {
  for (const bad of ["a a", "-a", "a;b", "a/b", "$(x)", "x".repeat(64)]) {
    assert.throws(
      () => cfgOf({ LK_REMOTE_HOSTS: bad }),
      (error) => /^LK_REMOTE_HOSTS: not a space-separated list/.test(error.message) && !error.message.includes(bad),
      bad,
    );
    assert.throws(() => cfgOf({ LK_REMOTE_HOSTS: "a", LK_REMOTE_LAPTOPS: bad }), /LK_REMOTE_LAPTOPS: not a space-separated list/, bad);
  }
  assert.throws(() => cfgOf({ LK_REMOTE_HOSTS: "a", LK_XCODE_PIN: "latest" }), /Xcode pin/);
});

test("eligible: each check in order, closed on a missing field", () => {
  assert.deepEqual(eligible(ready("desk"), cfg), { ok: true });
  assert.equal(eligible({ host: "desk", reachable: false }, cfg).reason, "unreachable");
  assert.equal(eligible(ready("desk", { cores: 0 }), cfg).reason, "unreachable");
  assert.equal(eligible(ready("desk", { xcode: "27.1" }), cfg).reason, "xcode-mismatch");
  assert.deepEqual(eligible(ready("desk", { bun: false, node: undefined }), cfg), { ok: false, reason: "toolchain", detail: "missing: node, bun" });
  assert.equal(eligible(ready("desk", { freeGiB: 22.9 }), cfg).reason, "disk");
  assert.equal(eligible(ready("desk", { locked: true }), cfg).reason, "locked");
});

test("eligible: laptops must report AC and Low Power off; any Mac that reports otherwise is refused", () => {
  assert.equal(eligible(ready("lap", { onAC: undefined }), cfg).reason, "battery");
  assert.equal(eligible(ready("lap", { lowPower: undefined }), cfg).reason, "low-power");
  assert.deepEqual(eligible(ready("desk", { onAC: undefined, lowPower: undefined }), cfg), { ok: true });
  assert.equal(eligible(ready("desk", { onAC: false }), cfg).reason, "battery");
  assert.equal(eligible(ready("desk", { lowPower: true }), cfg).reason, "low-power");
  const noLaptops = cfgOf({ LK_REMOTE_HOSTS: "desk lap" });
  assert.deepEqual(eligible(ready("lap", { onAC: undefined, lowPower: undefined }), noLaptops), { ok: true });
});

test("choose: tie order without history, the fastest with it, an override keeps the checks", () => {
  const probes = [ready("lap"), ready("desk")];
  assert.deepEqual(choose(probes, [], { job: "build" }, cfg), { host: "desk" });
  const history = ["desk\tbuild\t300", "desk\tbuild\t320", "lap\tbuild\t200", "junk", "lap\tbuild\t-1"];
  assert.deepEqual(choose(probes, history, { job: "build" }, cfg), { host: "lap" });
  const busy = [ready("lap", { load1: 16 }), ready("desk")];
  assert.deepEqual(choose(busy, history, { job: "build" }, cfg), { host: "desk" });
  assert.deepEqual(choose(probes, history, { job: "build", override: "desk" }, cfg), { host: "desk" });
  const r = choose([ready("lap", { onAC: false })], [], { job: "test", override: "lap" }, cfg);
  assert.equal(r.error, "lap is not eligible");
  assert.equal(r.reasons.lap, "battery");
  assert.deepEqual(choose(probes, [], { job: "deploy" }, cfg), { error: "unknown job", reasons: {} });
  assert.deepEqual(choose(probes, [], { job: "build", override: "other" }, cfg), { error: "unknown host", reasons: {} });
  const none = choose([], [], { job: "build" }, cfg);
  assert.equal(none.error, "no eligible Mac");
  assert.deepEqual(none.reasons, { desk: "unreachable", lap: "unreachable" });
  assert.deepEqual(JOBS, ["build", "test", "test-full", "screens", "testflight", "appstore", "appstore-check", "listing-plan", "listing-apply", "beta-plan", "beta-apply", "beta-submit", "beta-submit-dry"]);
  // A variant times apart from its job: the full test run takes longer than the default one.
  const timed = [ready("lap"), ready("desk")];
  const rows = ["lap\ttest\t900", "desk\ttest\t1800", "lap\ttest-full\t3000", "desk\ttest-full\t2000"];
  assert.deepEqual(choose(timed, rows, { job: "test" }, cfg), { host: "lap" });
  assert.deepEqual(choose(timed, rows, { job: "test-full" }, cfg), { host: "desk" });
});

test("probeFromAnswer: the last JSON object line, field by field", () => {
  const answer = `noise\n${JSON.stringify({ ...ready("x"), host: "spoof", reachable: false, extra: 1 })}\n`;
  const { probe } = probeFromAnswer("desk", answer);
  assert.equal(probe.host, "desk");
  assert.equal(probe.reachable, true);
  assert.equal(probe.extra, undefined);
  assert.equal(probeFromAnswer("desk", '{"load1":1}').problem, "no valid load1, cores and memPressure");
  assert.equal(probeFromAnswer("desk", "not json").problem, "no JSON object line");
});

// The command line, as remote-xcode.sh runs it: the environment first, then git config.
function cli(args, env) {
  const base = { PATH: process.env.PATH, HOME: process.env.HOME, GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null" };
  return spawnSync(process.execPath, [CLI, ...args], { env: { ...base, LK_XCODE_PIN: "27.2", ...env }, encoding: "utf8" });
}

test("command line: hosts from the environment win over git config", () => {
  const dir = mkdtempSync(join(tmpdir(), "lk-choose-"));
  try {
    const probes = join(dir, "probes.jsonl");
    writeFileSync(probes, "");
    const gitHosts = { GIT_CONFIG_COUNT: "2", GIT_CONFIG_KEY_0: "lidarka.remote.hosts", GIT_CONFIG_VALUE_0: "from-git", GIT_CONFIG_KEY_1: "lidarka.remote.laptops", GIT_CONFIG_VALUE_1: "from-git" };
    let r = cli(["verdicts", probes], gitHosts);
    assert.equal(r.status, 0, r.stderr);
    assert.equal(r.stdout, "  from-git: unreachable\n");
    r = cli(["verdicts", probes], { ...gitHosts, LK_REMOTE_HOSTS: "env-a env-b" });
    assert.equal(r.status, 0, r.stderr);
    assert.equal(r.stdout, "  env-a: unreachable\n  env-b: unreachable\n");
    r = cli(["check", "build", "--host", "from-git"], { ...gitHosts, LK_REMOTE_HOSTS: "env-a" });
    assert.equal(r.status, 2);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("screens: a job of its own, timed by its own history; the usage names fetch", () => {
  const probes = [ready("lap"), ready("desk")];
  const history = ["desk\tbuild\t100", "lap\tbuild\t900", "desk\tscreens\t1800", "lap\tscreens\t1200"];
  assert.deepEqual(choose(probes, history, { job: "screens" }, cfg), { host: "lap" });
  const hosts = { LK_REMOTE_HOSTS: "desk" };
  let r = cli(["check", "screens"], hosts);
  assert.equal(r.status, 0, r.stderr);
  r = cli(["check", "screens", "--host", "desk"], hosts);
  assert.equal(r.status, 0, r.stderr);
  r = cli(["fetch"], hosts);
  assert.equal(r.status, 2);
  assert.match(r.stderr, /\| stop <host> <run-id> \| fetch <host> <run-id>$/m);
});

test("command line: no hosts anywhere is a usage error that says how to set them", () => {
  const r = cli(["check", "build"], { GIT_DIR: join(tmpdir(), "lk-no-such-git-dir") });
  assert.equal(r.status, 2);
  assert.match(r.stderr, /no build Macs configured: git config lidarka\.remote\.hosts/);
});
