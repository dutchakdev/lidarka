// release.sh's command line in a throwaway repository: node --test scripts/release/release-sh.test.cjs
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

// Nothing of this machine's git setup (hooks, signing, identity) reaches the throwaway repository.
const env = {
  ...process.env,
  GIT_CONFIG_GLOBAL: "/dev/null",
  GIT_CONFIG_NOSYSTEM: "1",
  GIT_AUTHOR_NAME: "Test",
  GIT_AUTHOR_EMAIL: "test@example.invalid",
  GIT_COMMITTER_NAME: "Test",
  GIT_COMMITTER_EMAIL: "test@example.invalid",
};

function repo() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "lidarka-release-"));
  const git = (...args) => {
    const r = spawnSync("git", args, { cwd: dir, env, encoding: "utf8" });
    assert.equal(r.status, 0, r.stderr);
  };
  fs.mkdirSync(path.join(dir, "scripts", "release"), { recursive: true });
  for (const name of ["release.sh", "release.cjs"]) {
    fs.copyFileSync(path.join(__dirname, name), path.join(dir, "scripts", "release", name));
  }
  fs.writeFileSync(path.join(dir, "VERSION"), "0.1.0\n");
  fs.writeFileSync(path.join(dir, "CHANGELOG.md"), "# Changelog\n");
  git("init", "--quiet", "--initial-branch=main");
  git("add", ".");
  git("commit", "--quiet", "-m", "chore: start");
  git("tag", "-a", "-m", "Lidarka 0.1.0", "v0.1.0");
  fs.writeFileSync(path.join(dir, "feature.txt"), "x\n");
  git("add", "feature.txt");
  git("commit", "--quiet", "-m", "feat: a thing");
  return dir;
}

function release(dir, ...args) {
  return spawnSync("bash", [path.join(dir, "scripts", "release", "release.sh"), ...args], { cwd: dir, env, encoding: "utf8" });
}

test("--testflight and --appstore name the build that follows the release; one of them only", () => {
  const dir = repo();
  const tf = release(dir, "--dry-run", "--testflight");
  assert.equal(tf.status, 0, tf.stderr);
  assert.match(tf.stdout, /release: the commits call for a minor release: 0\.1\.0 → 0\.2\.0/);
  assert.match(tf.stdout, /would then run: bash scripts\/remote-xcode\/remote-xcode\.sh run testflight$/m);

  const store = release(dir, "--dry-run", "--appstore");
  assert.equal(store.status, 0, store.stderr);
  assert.match(store.stdout, /would then run: bash scripts\/remote-xcode\/remote-xcode\.sh run appstore$/m);
  assert.match(store.stdout, /dry run: nothing changed/);

  const both = release(dir, "--dry-run", "--testflight", "--appstore");
  assert.equal(both.status, 2);
  assert.match(both.stderr, /one build only/);
  assert.equal(release(dir, "--dry-run").stdout.includes("would then run"), false);
  assert.equal(fs.readFileSync(path.join(dir, "VERSION"), "utf8"), "0.1.0\n");
});

test("a build for TestFlight needs a release: unreleased changes are refused, docs after it are not", () => {
  const dir = repo();
  const run = (file, ...args) => spawnSync(file, args, { cwd: dir, env, encoding: "utf8" });
  const head = () => run("git", "rev-parse", "HEAD").stdout.trim();
  const released = (sha) => run("node", "scripts/release/release.cjs", "released", sha);

  const early = released(head());
  assert.equal(early.status, 1);
  assert.match(early.stderr, /has changes that v0\.1\.0 doesn't: they call for 0\.2\.0\. Cut the release first/);

  assert.equal(release(dir).status, 0);
  const version = released(head());
  assert.equal(version.status, 0, version.stderr);
  assert.match(version.stdout, /is version 0\.2\.0/);

  fs.writeFileSync(path.join(dir, "notes.txt"), "x\n");
  run("git", "add", "notes.txt");
  run("git", "commit", "--quiet", "-m", "docs: notes");
  assert.equal(released(head()).status, 0);
  assert.equal(released("HEAD").status, 1, "a full id only");
});
