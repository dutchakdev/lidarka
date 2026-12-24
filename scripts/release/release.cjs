#!/usr/bin/env node
// Lidarka's release helper, run by scripts/release/release.sh (docs/dev/releasing.md): the next
// semantic version from the conventional commits since the last release tag, and its CHANGELOG.md
// section. Node, no dependencies. The exports are pure (release.test.cjs tests them); the command
// line below reads git and the checkout it runs in.
//   node release.cjs plan <auto|major|minor|patch> <YYYY-MM-DD> <section-file>
//       prints one line `<last-tag> <current> <next|-> <level> <auto-level> <commits>`, and writes the
//       CHANGELOG.md section of <next> to <section-file>. Exit 1 (with a reason) when VERSION is not a
//       version, no v* tag is reachable from HEAD, or VERSION differs from that tag.
//   node release.cjs write <version> <section-file>
//       writes <version> to VERSION and puts the section on top of CHANGELOG.md's releases.
//
// POLICY. A commit is `type(scope)!: description`; `!` or a `BREAKING CHANGE:` (or
// `BREAKING-CHANGE:`) line in its body marks it breaking. Before 1.0.0: feat → minor, fix and perf →
// patch, breaking → minor. From 1.0.0: breaking → major, the rest as before. Any other type (docs,
// test, chore, ci, refactor, build, style…) calls for no release; a forced level releases anyway.
"use strict";
const { execFileSync } = require("node:child_process");
const { existsSync, readFileSync, renameSync, writeFileSync } = require("node:fs");

const LEVELS = ["none", "patch", "minor", "major"];
const FORCED = ["major", "minor", "patch"];
const VERSION = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;
const TAG = /^v((0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*))$/;
const HEADER = /^([A-Za-z]+)(?:\(([^()\r\n]*)\))?(!)?: *(\S.*)$/;
const BREAKING_NOTE = /^BREAKING[ -]CHANGE: *(.*)$/m;
const DATE = /^\d{4}-\d{2}-\d{2}$/;

const CHANGELOG_TITLE = `# Changelog

All notable changes to Lidarka. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html) under the policy in
[docs/dev/releasing.md](docs/dev/releasing.md). \`scripts/release/release.sh\` writes each section from the
conventional commits since the previous release; the TestFlight builds of a version are the git tags
\`build/<N>\` on its commits.
`;

/** "1.2.3" → { major: 1, minor: 2, patch: 3 }; anything else throws. */
function parseVersion(text) {
  const m = VERSION.exec(String(text));
  if (!m) throw new Error(`not a MAJOR.MINOR.PATCH version: ${JSON.stringify(String(text))}`);
  return { major: Number(m[1]), minor: Number(m[2]), patch: Number(m[3]) };
}

const formatVersion = (v) => `${v.major}.${v.minor}.${v.patch}`;

/** Orders two versions: negative, 0 or positive. */
function compareVersions(a, b) {
  const x = parseVersion(a);
  const y = parseVersion(b);
  return x.major - y.major || x.minor - y.minor || x.patch - y.patch;
}

/** The version after `version` at `level` (major, minor or patch); "none" keeps it. */
function bump(version, level) {
  const v = parseVersion(version);
  switch (level) {
    case "major":
      return formatVersion({ major: v.major + 1, minor: 0, patch: 0 });
    case "minor":
      return formatVersion({ major: v.major, minor: v.minor + 1, patch: 0 });
    case "patch":
      return formatVersion({ major: v.major, minor: v.minor, patch: v.patch + 1 });
    case "none":
      return formatVersion(v);
    default:
      throw new Error(`not a level: ${level}`);
  }
}

/**
 * A commit, { hash, subject, body }, read as a conventional commit: { hash, type, scope,
 * description, breaking, note }, or with `conventional: false` when its subject has no `type: `.
 */
function parseCommit({ hash = "", subject = "", body = "" }) {
  const m = HEADER.exec(subject.trim());
  if (!m) return { hash, subject, conventional: false };
  const note = BREAKING_NOTE.exec(body);
  return {
    hash,
    subject,
    conventional: true,
    type: m[1].toLowerCase(),
    scope: (m[2] ?? "").trim(),
    description: m[4].trim(),
    breaking: Boolean(m[3]) || Boolean(note),
    note: note ? note[1].trim() : "",
  };
}

/** The level one parsed commit calls for, given the current version (0.x: breaking is minor). */
function commitLevel(commit, version) {
  if (!commit.conventional) return "none";
  if (commit.breaking) return parseVersion(version).major === 0 ? "minor" : "major";
  if (commit.type === "feat") return "minor";
  if (commit.type === "fix" || commit.type === "perf") return "patch";
  return "none";
}

/** The highest level the parsed commits call for. */
function releaseLevel(commits, version) {
  let best = 0;
  for (const commit of commits) best = Math.max(best, LEVELS.indexOf(commitLevel(commit, version)));
  return LEVELS[best];
}

/**
 * The release plan: { auto, level, next } for the parsed commits since `current`. `requested` is
 * "auto" or a forced level; next is null when there is nothing to release.
 */
function plan(current, commits, requested) {
  parseVersion(current);
  const auto = releaseLevel(commits, current);
  if (requested !== "auto" && !FORCED.includes(requested)) throw new Error(`not a level: ${requested}`);
  const level = requested === "auto" ? auto : requested;
  if (commits.length === 0 || level === "none") return { auto, level: "none", next: null };
  return { auto, level, next: bump(current, level) };
}

/** The highest vMAJOR.MINOR.PATCH tag among `tags` (other names are ignored), or null. */
function latestTag(tags) {
  let best = null;
  for (const tag of tags) {
    const m = TAG.exec(tag.trim());
    if (m && (best === null || compareVersions(m[1], best.slice(1)) > 0)) best = `v${m[1]}`;
  }
  return best;
}

/** A changelog line: `- **scope:** description (hash)`, breaking ones marked. */
function entry(commit) {
  const scope = commit.scope ? `**${commit.scope}:** ` : "";
  const hash = commit.hash ? ` (${commit.hash.slice(0, 7)})` : "";
  const mark = commit.breaking ? "**Breaking:** " : "";
  const note = commit.breaking && commit.note ? ` — ${commit.note}` : "";
  return `- ${mark}${scope}${commit.description}${hash}${note}`;
}

/**
 * The CHANGELOG.md section of `version`, released on `date` (YYYY-MM-DD), from the parsed commits in
 * order: Added (feat), Changed (breaking first, then refactor), Fixed (fix), Performance (perf).
 * Other types and non-conventional commits are left out.
 */
function changelogSection(version, date, commits) {
  parseVersion(version);
  if (!DATE.test(date)) throw new Error(`not a YYYY-MM-DD date: ${date}`);
  const groups = { Added: [], Changed: [], Fixed: [], Performance: [] };
  const breaking = commits.filter((c) => c.conventional && c.breaking);
  groups.Changed.push(...breaking.map(entry));
  for (const commit of commits) {
    if (!commit.conventional || commit.breaking) continue;
    if (commit.type === "feat") groups.Added.push(entry(commit));
    else if (commit.type === "refactor") groups.Changed.push(entry(commit));
    else if (commit.type === "fix") groups.Fixed.push(entry(commit));
    else if (commit.type === "perf") groups.Performance.push(entry(commit));
  }
  const parts = [`## [${version}] - ${date}`];
  for (const [name, lines] of Object.entries(groups)) {
    if (lines.length > 0) parts.push(`### ${name}\n\n${lines.join("\n")}`);
  }
  if (parts.length === 1) parts.push("Maintenance release: no user-facing changes.");
  return `${parts.join("\n\n")}\n`;
}

/**
 * The changelog with `section` above its newest release (its first `## ` heading); a missing or
 * empty changelog gets the title first. A section for a version already there throws.
 */
function prependSection(changelog, section) {
  const heading = /^## \[([^\]]+)\]/.exec(section);
  if (!heading) throw new Error("the section does not start with `## [<version>]`");
  const text = changelog && changelog.trim() ? changelog.replace(/\s*$/, "\n") : CHANGELOG_TITLE;
  const escaped = heading[1].replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  if (new RegExp(`^## \\[${escaped}\\]`, "m").test(text)) {
    throw new Error(`CHANGELOG.md already has a section for ${heading[1]}`);
  }
  const block = section.replace(/\s*$/, "\n");
  const at = text.search(/^## /m);
  if (at < 0) return `${text}\n${block}`;
  return `${text.slice(0, at)}${block}\n${text.slice(at)}`;
}

// ---- The command line (git and files) ----

function git(args) {
  return execFileSync("git", args, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
}

/** The non-merge commits in `range`, oldest first, parsed. */
function readCommits(range) {
  const raw = git(["log", "--no-merges", "--reverse", "--format=%H%x1f%s%x1f%b%x1e", range]);
  return raw
    .split("\x1e")
    .map((record) => record.replace(/^\n/, ""))
    .filter((record) => record.trim() !== "")
    .map((record) => {
      const [hash, subject, body = ""] = record.split("\x1f");
      return parseCommit({ hash, subject, body });
    });
}

function fail(message) {
  process.stderr.write(`release: ${message}\n`);
  process.exit(1);
}

function writeAtomically(path, text) {
  writeFileSync(`${path}.tmp`, text);
  renameSync(`${path}.tmp`, path);
}

function cliPlan(requested, date, sectionFile) {
  if (requested !== "auto" && !FORCED.includes(requested)) fail(`not a level: ${requested}`);
  if (!DATE.test(date)) fail(`not a YYYY-MM-DD date: ${date}`);
  if (!existsSync("VERSION")) fail("VERSION is missing");
  const current = readFileSync("VERSION", "utf8").replace(/\n$/, "");
  if (!VERSION.test(current)) fail(`VERSION does not hold MAJOR.MINOR.PATCH (digits only, one line): ${JSON.stringify(current)}`);
  const last = latestTag(git(["tag", "--list", "v*", "--merged", "HEAD"]).split("\n"));
  if (!last) fail("no vMAJOR.MINOR.PATCH tag is reachable from HEAD: tag the last release first (docs/dev/releasing.md)");
  if (last.slice(1) !== current) {
    fail(`VERSION says ${current}, the last release tag is ${last}: VERSION changes only in release commits (release.sh)`);
  }
  const commits = readCommits(`${last}..HEAD`);
  for (const c of commits.filter((c) => !c.conventional)) {
    process.stderr.write(`release: not a conventional commit, left out: ${c.hash.slice(0, 7)} ${c.subject}\n`);
  }
  const result = plan(current, commits, requested);
  writeFileSync(sectionFile, result.next ? changelogSection(result.next, date, commits) : "");
  process.stdout.write(`${last} ${current} ${result.next ?? "-"} ${result.level} ${result.auto} ${commits.length}\n`);
}

/** Whether `sha` is a release or adds nothing to one: a build for TestFlight carries a version of its own. */
function cliReleased(sha) {
  if (!/^[0-9a-f]{40}$/.test(sha)) fail("not a full commit id");
  const current = git(["show", `${sha}:VERSION`]).replace(/\n$/, "");
  const last = latestTag(git(["tag", "--list", "v*", "--merged", sha]).split("\n"));
  if (!last || last.slice(1) !== current) fail(`VERSION says ${JSON.stringify(current)}, the last release tag is ${last ?? "missing"}`);
  const commits = readCommits(`${last}..${sha}`);
  const { next } = plan(current, commits, "auto");
  if (next) {
    fail(`${sha.slice(0, 7)} has changes that ${last} doesn't: they call for ${next}. Cut the release first: bash scripts/release/release.sh`);
  }
  process.stdout.write(`release: ${sha.slice(0, 7)} is version ${current}\n`);
}

function cliWrite(version, sectionFile) {
  if (!VERSION.test(version)) fail(`not a MAJOR.MINOR.PATCH version: ${version}`);
  const section = readFileSync(sectionFile, "utf8");
  const changelog = existsSync("CHANGELOG.md") ? readFileSync("CHANGELOG.md", "utf8") : "";
  let next;
  try {
    next = prependSection(changelog, section);
  } catch (error) {
    fail(error.message);
  }
  writeAtomically("VERSION", `${version}\n`);
  writeAtomically("CHANGELOG.md", next);
}

if (require.main === module) {
  const [command, ...args] = process.argv.slice(2);
  try {
    if (command === "plan" && args.length === 3) cliPlan(...args);
    else if (command === "write" && args.length === 2) cliWrite(...args);
    else if (command === "released" && args.length === 1) cliReleased(...args);
    else {
      process.stderr.write("usage: release.cjs plan <auto|major|minor|patch> <YYYY-MM-DD> <section-file> | write <version> <section-file> | released <commit>\n");
      process.exit(2);
    }
  } catch (error) {
    fail(String(error.stderr || error.message).trim());
  }
}

module.exports = {
  bump,
  changelogSection,
  commitLevel,
  compareVersions,
  latestTag,
  parseCommit,
  parseVersion,
  plan,
  prependSection,
  releaseLevel,
};
