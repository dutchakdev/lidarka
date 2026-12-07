#!/usr/bin/env node
// Whether a built app carries the internal tools (App/Internal, compiled in with `LIDARKA_INTERNAL`):
// an App Store build must carry none of them (docs/dev/releasing.md, «Збірка для App Store»).
//   node scripts/release/internal-scan.cjs <Lidarka.app | executable>
//   node scripts/release/internal-scan.cjs --spec <project.yml | ->
// - An app: looks for MARKERS in its own code, the executable and Xcode's `<name>.debug.dylib` beside
//   it when there is one (Debug builds). Prints one line, `internal tools in <name>: …`.
// - --spec: an XcodeGen spec (`-`: stdin) must name LIDARKA_INTERNAL nowhere outside comments: the
//   flag comes from ${LK_INTERNAL_CONDITION} only (scripts/ci/common.sh), so an App Store build can
//   leave it out. Prints the offending lines.
// Exit 0: none found; 1: some found (named); 2: a usage error or a file that cannot be read.
'use strict';

const fs = require('node:fs');
const path = require('node:path');

// Swift keeps every type's name in its metadata, in any build that compiles the type: these are the
// reliable markers, found anywhere (mangled names wrap them: `22ObjectCleanupLabScreenV`). The menu's
// lines are a second check; a literal of 15 bytes or less may be stored inside the code rather than
// as text, so their absence alone proves nothing.
const MARKERS = Object.freeze([
  'ObjectCleanupLabScreen',
  'SpaceCleanupLabScreen',
  'ScreenshotFixture',
  'FixtureLibrary',
  'QuickLidarDiagnosticsView',
  'AI cleanup lab',
  'AI space lab',
  'Internal tools',
]);
// The menu's lines count only as whole C strings (a NUL before and after): FusionCore, which every
// build links, writes "Lidarka AI cleanup lab" into a lab run's PLY header, and that is no menu.
const WHOLE_STRINGS = Object.freeze(new Set(['AI cleanup lab', 'AI space lab', 'Internal tools']));

function needle(marker) {
  return Buffer.from(WHOLE_STRINGS.has(marker) ? `\0${marker}\0` : marker, 'utf8');
}

// The files of an app bundle that hold its own code; a file stands for itself.
function codeFiles(target) {
  const stat = fs.statSync(target);
  if (!stat.isDirectory()) return [target];
  const name = path.basename(target).replace(/\.app$/, '');
  const files = [path.join(target, name)];
  const debug = path.join(target, `${name}.debug.dylib`);
  if (fs.existsSync(debug)) files.push(debug);
  return files;
}

// The markers found in `buffers`, in MARKERS' order.
function found(buffers, markers = MARKERS) {
  return markers.filter((marker) => {
    const bytes = needle(marker);
    return buffers.some((buffer) => buffer.indexOf(bytes) !== -1);
  });
}

// The lines of a YAML spec that name the flag outside a comment, as `<line number>: <line>`.
function specLines(text) {
  const hits = [];
  text.split('\n').forEach((line, index) => {
    // A comment starts at a `#` at the line's start or after a space (none of the spec's values
    // holds such a `#`).
    const code = line.replace(/(^|\s)#.*$/, '');
    if (code.includes('LIDARKA_INTERNAL')) hits.push(`${index + 1}: ${line.trim()}`);
  });
  return hits;
}

function spec(file) {
  let text;
  try {
    text = fs.readFileSync(file === '-' ? 0 : file, 'utf8');
  } catch (error) {
    console.error(`internal-scan: cannot read ${file}: ${error.code || error.message}`);
    return 2;
  }
  const hits = specLines(text);
  if (hits.length === 0) {
    console.log('project.yml: LIDARKA_INTERNAL only through ${LK_INTERNAL_CONDITION}');
    return 0;
  }
  console.log(`project.yml names LIDARKA_INTERNAL itself, so every build would carry the internal tools:\n${hits.map((h) => `  ${h}`).join('\n')}`);
  return 1;
}

function main(argv) {
  const args = argv.slice(2);
  if (args.length === 2 && args[0] === '--spec') return spec(args[1]);
  if (args.length !== 1 || args[0].startsWith('--')) {
    console.error('usage: internal-scan.cjs <Lidarka.app | executable> | --spec <project.yml | ->');
    return 2;
  }
  let buffers;
  let name;
  try {
    const files = codeFiles(args[0]);
    buffers = files.map((file) => fs.readFileSync(file));
    name = files.map((file) => path.basename(file)).join(' + ');
  } catch (error) {
    console.error(`internal-scan: cannot read ${args[0]}: ${error.code || error.message}`);
    return 2;
  }
  const hits = found(buffers);
  if (hits.length === 0) {
    console.log(`internal tools in ${name}: none (0 of ${MARKERS.length} markers)`);
    return 0;
  }
  console.log(`internal tools in ${name}: ${hits.join(', ')} (${hits.length} of ${MARKERS.length} markers)`);
  return 1;
}

if (require.main === module) process.exitCode = main(process.argv);

module.exports = { MARKERS, WHOLE_STRINGS, codeFiles, found, specLines, main };
