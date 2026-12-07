// node --test scripts/release/internal-scan.test.cjs  (no dependencies)
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const scan = require('./internal-scan.cjs');
const SCRIPT = path.join(__dirname, 'internal-scan.cjs');
const ROOT = path.join(__dirname, '..', '..');

function tempDir() {
  return fs.mkdtempSync(path.join(os.tmpdir(), 'lidarka-internal-'));
}

// Bytes like a Mach-O's: noise around C strings, as Swift's metadata keeps type names.
function binary(...strings) {
  const parts = [Buffer.from([0xcf, 0xfa, 0xed, 0xfe, 0, 0, 0, 1])];
  for (const text of strings) parts.push(Buffer.from(`\0\0${text}\0`, 'utf8'), Buffer.alloc(13, 0x90));
  return Buffer.concat(parts);
}

function run(...args) {
  return spawnSync(process.execPath, [SCRIPT, ...args], { encoding: 'utf8' });
}

test('an App Store binary carries none of the markers; a TestFlight one is named by what it carries', () => {
  const dir = tempDir();
  const clean = path.join(dir, 'clean');
  fs.writeFileSync(clean, binary('LibraryScreen', 'Object Capture lab', 'Components', 'Developer report'));
  const ok = run(clean);
  assert.equal(ok.status, 0, ok.stderr);
  assert.equal(ok.stdout, `internal tools in clean: none (0 of ${scan.MARKERS.length} markers)\n`);

  const internal = path.join(dir, 'internal');
  fs.writeFileSync(internal, binary('LibraryScreen', '22ObjectCleanupLabScreenV', 'FixtureLibrary', 'AI space lab'));
  const found = run(internal);
  assert.equal(found.status, 1);
  assert.equal(found.stdout, `internal tools in internal: ObjectCleanupLabScreen, FixtureLibrary, AI space lab (3 of ${scan.MARKERS.length} markers)\n`);
});

test('a menu line counts as a whole string only: a longer production string that holds it is no menu', () => {
  const dir = tempDir();
  // FusionCore (linked into every build) writes this into a lab run's PLY header.
  const store = path.join(dir, 'store');
  fs.writeFileSync(store, binary('LibraryScreen', 'Lidarka AI cleanup lab', 'Lidarka AI space lab', 'Internal tools are off'));
  const ok = run(store);
  assert.equal(ok.status, 0, ok.stdout);
  assert.equal(ok.stdout, `internal tools in store: none (0 of ${scan.MARKERS.length} markers)\n`);
  // The menu's own line, as a C string of its own, is still found.
  assert.deepEqual(scan.found([binary('AI cleanup lab', 'Internal tools')]), ['AI cleanup lab', 'Internal tools']);
  // A type name is found inside its mangled symbol, as before.
  assert.deepEqual(scan.found([Buffer.from('$s7Lidarka22ObjectCleanupLabScreenVMn')]), ['ObjectCleanupLabScreen']);
});

test('an app bundle is its executable and, in Debug, the debug dylib beside it', () => {
  const dir = tempDir();
  const app = path.join(dir, 'Lidarka.app');
  fs.mkdirSync(app);
  fs.writeFileSync(path.join(app, 'Lidarka'), binary('stub'));
  fs.writeFileSync(path.join(app, 'Info.plist'), 'ScreenshotFixture');  // not code: never read
  assert.equal(run(app).status, 0);
  fs.writeFileSync(path.join(app, 'Lidarka.debug.dylib'), binary('ScreenshotFixture'));
  const debug = run(app);
  assert.equal(debug.status, 1);
  assert.match(debug.stdout, /^internal tools in Lidarka \+ Lidarka\.debug\.dylib: ScreenshotFixture \(1 of \d+ markers\)$/m);
  assert.deepEqual(scan.codeFiles(app).map((f) => path.basename(f)), ['Lidarka', 'Lidarka.debug.dylib']);
});

test('an unreadable app or a wrong call is exit 2, never a pass', () => {
  assert.equal(run(path.join(tempDir(), 'missing.app')).status, 2);
  assert.equal(run().status, 2);
  assert.equal(run('--spec').status, 2);
  assert.equal(run('--bogus').status, 2);
});

test('the spec takes the flag from the environment only; comments may name it', () => {
  const good = [
    '        # Internal tools: LK_INTERNAL_CONDITION=LIDARKA_INTERNAL for TestFlight builds',
    '        SWIFT_ACTIVE_COMPILATION_CONDITIONS: "$(inherited) ${LK_INTERNAL_CONDITION}"',
  ].join('\n');
  assert.deepEqual(scan.specLines(good), []);
  const bad = `${good}\n    settings:\n        SWIFT_ACTIVE_COMPILATION_CONDITIONS: "$(inherited) LIDARKA_INTERNAL" # TestFlight\n`;
  assert.deepEqual(scan.specLines(bad), ['4: SWIFT_ACTIVE_COMPILATION_CONDITIONS: "$(inherited) LIDARKA_INTERNAL" # TestFlight']);
  assert.deepEqual(scan.specLines('OTHER_SWIFT_FLAGS: -DLIDARKA_INTERNAL'), ['1: OTHER_SWIFT_FLAGS: -DLIDARKA_INTERNAL']);

  // The repository's own spec, and the same through stdin as remote-xcode.sh pipes it.
  const own = run('--spec', path.join(ROOT, 'project.yml'));
  assert.equal(own.status, 0, own.stdout);
  const piped = spawnSync(process.execPath, [SCRIPT, '--spec', '-'], { input: bad, encoding: 'utf8' });
  assert.equal(piped.status, 1);
  assert.match(piped.stdout, /^ {2}4: SWIFT_ACTIVE_COMPILATION_CONDITIONS/m);
});
