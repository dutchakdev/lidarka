// Tests of the release helper's pure parts: node --test scripts/release/release.test.cjs
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const {
  bump,
  changelogSection,
  commitLevel,
  latestTag,
  parseCommit,
  parseVersion,
  plan,
  prependSection,
  releaseLevel,
} = require("./release.cjs");

let n = 0;
const commit = (subject, body = "") => parseCommit({ hash: `${(++n).toString(16).padStart(7, "0")}abcdef`, subject, body });

test("versions: digits only, no leading zeros, no pre-release suffix", () => {
  assert.deepEqual(parseVersion("0.1.0"), { major: 0, minor: 1, patch: 0 });
  assert.deepEqual(parseVersion("10.20.30"), { major: 10, minor: 20, patch: 30 });
  for (const bad of ["1.0", "1.0.0-beta.1", "01.0.0", "1.0.0\n", " 1.0.0", "v1.0.0", "1.0.0.0", ""]) {
    assert.throws(() => parseVersion(bad), /MAJOR\.MINOR\.PATCH/, bad);
  }
});

test("bump resets the lower parts", () => {
  assert.equal(bump("0.3.4", "patch"), "0.3.5");
  assert.equal(bump("0.3.4", "minor"), "0.4.0");
  assert.equal(bump("0.3.4", "major"), "1.0.0");
  assert.equal(bump("1.9.9", "minor"), "1.10.0");
  assert.equal(bump("1.2.3", "none"), "1.2.3");
  assert.throws(() => bump("1.2.3", "huge"));
});

test("conventional headers: type, scope, breaking marker", () => {
  const c = commit("feat(scancore)!: new bundle layout");
  assert.equal(c.conventional, true);
  assert.equal(c.type, "feat");
  assert.equal(c.scope, "scancore");
  assert.equal(c.description, "new bundle layout");
  assert.equal(c.breaking, true);
  assert.equal(commit("Fix(ui): Upper-case type").type, "fix");
  assert.equal(commit("docs: no scope").scope, "");
  assert.equal(commit("Merge feat/design-system: tokens").conventional, false);
  assert.equal(commit("just words").conventional, false);
});

test("BREAKING CHANGE and BREAKING-CHANGE footers mark a commit breaking, with their note", () => {
  const a = commit("refactor(core): rename the bundle", "Some text.\n\nBREAKING CHANGE: old bundles are not read\n");
  assert.equal(a.breaking, true);
  assert.equal(a.note, "old bundles are not read");
  assert.equal(commit("fix: x", "BREAKING-CHANGE: y").breaking, true);
  assert.equal(commit("fix: x", "mentions a breaking change in passing").breaking, false);
  assert.equal(commit("fix: x", "breaking change: lower case is no footer").breaking, false);
});

test("levels before 1.0: feat → minor, fix/perf → patch, breaking → minor", () => {
  assert.equal(commitLevel(commit("feat: a"), "0.4.2"), "minor");
  assert.equal(commitLevel(commit("fix: a"), "0.4.2"), "patch");
  assert.equal(commitLevel(commit("perf(mesh): a"), "0.4.2"), "patch");
  assert.equal(commitLevel(commit("feat!: a"), "0.4.2"), "minor");
  assert.equal(commitLevel(commit("fix: a", "BREAKING CHANGE: b"), "0.4.2"), "minor");
  assert.equal(plan("0.4.2", [commit("fix: a"), commit("feat!: b")], "auto").next, "0.5.0");
});

test("levels from 1.0: breaking → major, feat → minor, fix/perf → patch", () => {
  assert.equal(commitLevel(commit("feat!: a"), "1.0.0"), "major");
  assert.equal(commitLevel(commit("chore!: drop iOS 26"), "1.2.0"), "major");
  assert.equal(commitLevel(commit("feat: a"), "1.2.0"), "minor");
  assert.equal(commitLevel(commit("perf: a"), "1.2.0"), "patch");
  assert.equal(plan("1.2.3", [commit("fix: a")], "auto").next, "1.2.4");
  assert.equal(plan("1.2.3", [commit("fix: a"), commit("feat: b")], "auto").next, "1.3.0");
  assert.equal(plan("1.2.3", [commit("feat: b"), commit("docs: c", "BREAKING CHANGE: d")], "auto").next, "2.0.0");
});

test("other types alone call for no release, unless forced", () => {
  const others = ["docs: a", "test: a", "chore: a", "ci: a", "refactor: a", "build: a", "style: a", "revert: a", "words"].map((s) => commit(s));
  assert.equal(releaseLevel(others, "0.1.0"), "none");
  assert.deepEqual(plan("0.1.0", others, "auto"), { auto: "none", level: "none", next: null });
  assert.deepEqual(plan("0.1.0", others, "patch"), { auto: "none", level: "patch", next: "0.1.1" });
  assert.deepEqual(plan("0.9.3", others, "major"), { auto: "none", level: "major", next: "1.0.0" });
  assert.deepEqual(plan("0.1.0", [], "minor"), { auto: "none", level: "none", next: null });
  assert.equal(plan("0.1.0", [commit("feat: a")], "patch").next, "0.1.1");
  assert.throws(() => plan("0.1.0", others, "huge"));
});

test("latest tag: the highest strict vX.Y.Z, other names ignored", () => {
  assert.equal(latestTag(["v0.1.0", "v0.10.0", "v0.9.0", "build/202612051437", "v1.0.0-rc.1", "vx", ""]), "v0.10.0");
  assert.equal(latestTag(["build/1", "release"]), null);
});

test("changelog section: groups, scopes, order, breaking first in Changed", () => {
  const commits = [
    commit("feat(scancore): scan bundle layout"),
    commit("fix(lab): count interrupted images"),
    commit("docs: a guide"),
    commit("refactor(ui): split the gallery"),
    commit("perf(mesh): faster decimation"),
    commit("feat: settings keys"),
    commit("chore(release): v0.1.0"),
    commit("feat(core)!: bundle v2", "BREAKING CHANGE: v1 bundles are not read"),
    commit("Merge branch x"),
  ];
  const section = changelogSection("0.2.0", "2026-12-06", commits);
  const h = (i) => commits[i].hash.slice(0, 7);
  assert.equal(
    section,
    [
      "## [0.2.0] - 2026-12-06",
      "",
      "### Added",
      "",
      `- **scancore:** scan bundle layout (${h(0)})`,
      `- settings keys (${h(5)})`,
      "",
      "### Changed",
      "",
      `- **Breaking:** **core:** bundle v2 (${h(7)}) — v1 bundles are not read`,
      `- **ui:** split the gallery (${h(3)})`,
      "",
      "### Fixed",
      "",
      `- **lab:** count interrupted images (${h(1)})`,
      "",
      "### Performance",
      "",
      `- **mesh:** faster decimation (${h(4)})`,
      "",
    ].join("\n"),
  );
});

test("changelog section: a forced release of no listed changes says so", () => {
  const section = changelogSection("0.1.1", "2026-12-06", [commit("docs: a"), commit("ci: b")]);
  assert.equal(section, "## [0.1.1] - 2026-12-06\n\nMaintenance release: no user-facing changes.\n");
  assert.throws(() => changelogSection("0.1.1", "6.12.2026", []), /date/);
});

test("prepend: above the newest release, title for a new file, no duplicate version", () => {
  const fresh = prependSection("", "## [0.1.0] - 2026-12-05\n\n### Added\n\n- a\n");
  assert.match(fresh, /^# Changelog\n/);
  assert.match(fresh, /\n## \[0\.1\.0\] - 2026-12-05\n/);
  const next = prependSection(fresh, "## [0.2.0] - 2026-12-06\n\n### Fixed\n\n- b\n");
  assert.ok(next.indexOf("## [0.2.0]") < next.indexOf("## [0.1.0]"));
  assert.ok(next.indexOf("# Changelog") < next.indexOf("## [0.2.0]"));
  assert.match(next, /- b\n\n## \[0\.1\.0\]/);
  assert.equal(next.endsWith("- a\n"), true);
  assert.throws(() => prependSection(next, "## [0.2.0] - 2026-12-07\n"), /already has a section for 0\.2\.0/);
  assert.throws(() => prependSection(next, "no heading"), /does not start/);
});
