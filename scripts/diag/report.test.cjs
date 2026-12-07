// node --test scripts/diag/report.test.cjs  (no dependencies)
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const zlib = require('node:zlib');
const { spawnSync } = require('node:child_process');

const tool = require('./report.cjs');
const SCRIPT = path.join(__dirname, 'report.cjs');

function tempDir() {
  return fs.mkdtempSync(path.join(os.tmpdir(), 'lidarka-report-'));
}

// A ZIP like ZipFileWriter's (stored), or deflated per entry (`deflate: true`, as Finder makes them).
function zip(entries) {
  const locals = [];
  const central = [];
  let offset = 0;
  for (const { name, data, deflate, crc } of entries) {
    const nameBytes = Buffer.from(name, 'utf8');
    const body = deflate ? zlib.deflateRawSync(data) : data;
    const sum = crc === undefined ? tool.crc32(data) : crc;
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(20, 4);
    local.writeUInt16LE(deflate ? 8 : 0, 8);
    local.writeUInt32LE(sum, 14);
    local.writeUInt32LE(body.length, 18);
    local.writeUInt32LE(data.length, 22);
    local.writeUInt16LE(nameBytes.length, 26);
    locals.push(local, nameBytes, body);
    const entry = Buffer.alloc(46);
    entry.writeUInt32LE(0x02014b50, 0);
    entry.writeUInt16LE(20, 4);
    entry.writeUInt16LE(20, 6);
    entry.writeUInt16LE(deflate ? 8 : 0, 10);
    entry.writeUInt32LE(sum, 16);
    entry.writeUInt32LE(body.length, 20);
    entry.writeUInt32LE(data.length, 24);
    entry.writeUInt16LE(nameBytes.length, 28);
    entry.writeUInt32LE(offset, 42);
    central.push(entry, nameBytes);
    offset += 30 + nameBytes.length + body.length;
  }
  const directory = Buffer.concat(central);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0);
  end.writeUInt16LE(entries.length, 8);
  end.writeUInt16LE(entries.length, 10);
  end.writeUInt32LE(directory.length, 12);
  end.writeUInt32LE(offset, 16);
  return Buffer.concat([...locals, directory, end]);
}

const header = {
  app_version: '0.7.0', build: '202612061200', commit: 'abc1234', internal: true, ios: '26.2.0',
  device: 'iPhone18,2', locale: 'uk_UA', low_power: false, thermal: 'nominal',
  free_disk_bytes: 120000000000, memory_bytes: 12000000000, session: 'S1', launch: 7,
};

function line(time, uptime, level, category, event, fields, message) {
  const record = { time, uptime, level, category, event };
  if (message) record.message = message;
  if (fields) record.fields = fields;
  return JSON.stringify(record);
}

function tick(t, extra = {}) {
  return line(`2026-12-06T14:12:${String(10 + t).padStart(2, '0')}.000Z`, 20 + t, 'info', 'quickLidar', 'ql_tick', {
    t, tracking: 'normal', fuse_hz: 30, preview_hz: 10, blocks: 1000 * t, block_cap: 40000, dropped: 0,
    frames: 60 * t, keyframes: t, jumps: 0, thermal: 'nominal', tri: 50000 * t, tri_cap: 200000, mem_mb: 2500,
    dist_m: 1.5, ...extra,
  });
}

const journal = [
  line('2026-12-06T14:11:50.000Z', 0.01, 'notice', 'app', 'session_start', header),
  line('2026-12-06T14:12:09.000Z', 19, 'info', 'quickLidar', 'ql_record_start', { detail: 'standard', voxel_mm: 10 }),
  tick(1),
  tick(2, { tracking: 'limited', reason: 'excessive_motion' }),
  line('2026-12-06T14:12:12.500Z', 22.5, 'warning', 'quickLidar', 'ql_pose_jump', {
    t: 2.5, translation_m: 0.42, rotation_deg: 3, dt_ms: 33, tracking: 'limited',
  }),
  tick(3, { tri: 198000, thermal: 'serious', mem_mb: 350, dropped: 12 }),
  tick(4, { tri: 199000, tri_wanted: 260000, tri_stride: 2 }),
  line('2026-12-06T14:12:15.000Z', 25, 'error', 'fusion', 'ql_raw_write_failed', { error: 'NSCocoaErrorDomain 640' }),
  line('2026-12-06T14:12:16.000Z', 26, 'notice', 'quickLidar', 'ql_summary', { outcome: 'saved', seconds: 6 }),
  line('2026-12-06T14:12:20.000Z', 30, 'notice', 'quickLidar', 'ql_finalize', {
    final_tri: 180000, model_tri: 180000, total_s: 3.2, mirrors: 1, mirror_removed_tri: 41230, mirror_s: 0.21,
    keyframes: 78, capture_kf: 78, kf_dropped: 0, texture_kf: 70, kf_chosen: 70, kf_budget_hit: false,
    textured_tri: 150000, fallback_tri: 10000, diffused_tri: 19990, neutral_tri: 10, unseen_tri: 20000, unseen_share: 0.111,
    miss_outside_tri: 12000, miss_partial_tri: 1000, miss_oblique_tri: 9000, miss_occluded_tri: 8000, miss_budget_tri: 0,
    accuracy_mm: 6.2, accuracy_px: 400000, accuracy_frames: 12,
  }),
  line('2026-12-06T14:13:05.000Z', 75, 'notice', 'processing', 'lidar_replay_finalize', {
    final_tri: 150000, mirrors: 0, mirror_removed_tri: 0, mirror_s: 0.19, keyframes: 40, unseen_tri: 45000,
  }),
  'not json',
].join('\n') + '\n';

const crash = {
  crashDiagnostics: [{
    diagnosticMetaData: { appVersion: '0.7.0', appBuildVersion: '202612061200', osVersion: 'iPhone OS 26.2', exceptionType: 1, signal: 11 },
    callStackTree: {
      callStacks: [
        { threadAttributed: false, callStackRootFrames: [{ binaryName: 'libsystem_kernel.dylib', offsetIntoBinaryTextSegment: 1 }] },
        {
          threadAttributed: true,
          callStackRootFrames: [{
            binaryName: 'Lidarka', offsetIntoBinaryTextSegment: 4096,
            subFrames: [{ binaryName: 'Lidarka', offsetIntoBinaryTextSegment: 8192, subFrames: [{ binaryName: 'UIKitCore', offsetIntoBinaryTextSegment: 77 }] }],
          }],
        },
      ],
    },
  }],
  hangDiagnostics: [{ diagnosticMetaData: { hangDuration: '3.2 sec', appVersion: '0.7.0' }, callStackTree: { callStacks: [] } }],
};

function reportZip({ withScan = false } = {}) {
  const entries = [
    { name: 'report.json', data: Buffer.from(JSON.stringify({ format: 1, created: '2026-12-06T14:20:00.000Z', header, skipped: [] })) },
    { name: 'journal/session-20261206T141150Z-0a1b2c3d.jsonl', data: Buffer.from(journal), deflate: true },
    { name: 'metrickit/diagnostic-20261206T000000Z-1.json', data: Buffer.from(JSON.stringify(crash)) },
    { name: 'metrickit/metric-20261206T000000Z-2.json', data: Buffer.from('{}') },
  ];
  if (withScan) {
    entries.push({ name: 'scan/scan.json', data: Buffer.from(JSON.stringify({ id: 'D0A1B2C3-0000-4000-8000-000000000001', mode: 'quickLidar', name: 'Scan' })) });
    entries.push({ name: 'scan/capture/lidar/session.json', data: Buffer.from('{}') });
  }
  return zip(entries);
}

test('crc32 matches the known check value and runs in pieces', () => {
  assert.equal(tool.crc32(Buffer.from('123456789')), 0xcbf43926);
  assert.equal(tool.crc32(Buffer.from('6789'), tool.crc32(Buffer.from('12345'))), 0xcbf43926);
});

test('names that leave the folder are refused', () => {
  for (const name of ['../evil', 'a/../../b', '/etc/passwd', 'a\\b', 'C:/x', '']) assert.equal(tool.safeName(name), false, name);
  for (const name of ['report.json', 'scan/capture/lidar/depth.bin', 'journal/a..b.jsonl']) assert.equal(tool.safeName(name), true, name);
});

test('unpack writes stored and deflated entries and refuses a bad ZIP', () => {
  const dir = tempDir();
  const file = path.join(dir, 'Lidarka-report-20261206-1420.zip');
  fs.writeFileSync(file, reportZip());
  const names = tool.unpack(file, path.join(dir, 'out'));
  assert.deepEqual(names.sort(), [
    'journal/session-20261206T141150Z-0a1b2c3d.jsonl', 'metrickit/diagnostic-20261206T000000Z-1.json',
    'metrickit/metric-20261206T000000Z-2.json', 'report.json',
  ]);
  assert.equal(fs.readFileSync(path.join(dir, 'out', names.find((n) => n.startsWith('journal/'))), 'utf8'), journal);

  const evil = path.join(dir, 'evil.zip');
  fs.writeFileSync(evil, zip([{ name: '../escape.txt', data: Buffer.from('x') }]));
  assert.throws(() => tool.unpack(evil, path.join(dir, 'evil')), /unsafe name/);
  assert.equal(fs.existsSync(path.join(dir, 'escape.txt')), false);

  const damaged = path.join(dir, 'damaged.zip');
  fs.writeFileSync(damaged, zip([{ name: 'report.json', data: Buffer.from('{}'), crc: 1 }]));
  assert.throws(() => tool.unpack(damaged, path.join(dir, 'damaged')), /CRC mismatch/);

  const notZip = path.join(dir, 'note.zip');
  fs.writeFileSync(notZip, 'hello');
  assert.throws(() => tool.unpack(notZip, path.join(dir, 'note')), /not a ZIP/);
});

test('captures group the telemetry from record start to summary, and anomalies name what went wrong', () => {
  const { records, bad } = tool.parseLines(journal);
  assert.equal(bad, 1);
  const report = { sessions: [{ name: 's.jsonl', records, bad }], metricKit: [] };
  const recordings = tool.captures(report.sessions);
  assert.equal(recordings.length, 1);
  assert.equal(recordings[0].ticks.length, 4);
  assert.equal(recordings[0].jumps.length, 1);
  assert.equal(recordings[0].summary.fields.outcome, 'saved');
  assert.equal(recordings[0].finalize.fields.final_tri, 180000);
  assert.equal(tool.mirrorsText(recordings[0].finalize.fields), 'mirrors: 1 found · 41230 triangle(s) of reflections removed · 0.21 s');
  // A finalize from before the mirror filter says nothing about mirrors.
  assert.equal(tool.mirrorsText({ final_tri: 1 }), null);
  const found = tool.anomalies(report, recordings).join('\n');
  assert.match(found, /1 pose jump\(s\); largest 0\.42 m/);
  assert.match(found, /preview at capacity for 2 s \(from t=3 s, 198000\/200000 triangles; up to 61000 left out\)/);
  assert.match(found, /thermal serious for 1 s/);
  assert.match(found, /under 400 MB for 1 s \(min 350 MB\)/);
  assert.match(found, /12 block\(s\) dropped/);
  assert.match(found, /tracking not normal for 1 s \(excessive_motion 1\)/);
  assert.match(found, /1 raw write failure/);
  assert.match(found, /1 unreadable line/);
  // The capture's texture is fine (11 %); the reprocess left 30 % untextured.
  assert.doesNotMatch(found, /capture 1: .*untextured/);
  assert.match(found, /reprocess 1: 30\.0 % of the model untextured \(45000 triangle\(s\) no keyframe pictured\)/);
  assert.doesNotMatch(found, /keyframe budget/);
});

test('texture lines and anomalies: the untextured share and the keyframe budgets, new fields and old journals', () => {
  const fields = {
    final_tri: 1000, model_tri: 1000, keyframes: 160, capture_kf: 120, kf_dropped: 37, texture_kf: 118, kf_chosen: 120, kf_budget_hit: true,
    textured_tri: 700, fallback_tri: 50, diffused_tri: 240, neutral_tri: 10, unseen_tri: 250, unseen_share: 0.25,
    miss_outside_tri: 150, miss_partial_tri: 20, miss_oblique_tri: 60, miss_occluded_tri: 50, miss_budget_tri: 20,
    accuracy_mm: 4.3, accuracy_px: 350000, accuracy_frames: 12,
  };
  assert.deepEqual(tool.textureText(fields), [
    'texture: 118 keyframes used · 120 chosen of 160 scored (120 in the capture, 37 replaced) · BUDGET HIT',
    '  pictured 700 · fallback 50 · diffused 240 · neutral 10 · untextured 250 (25.0 %)',
    '  strict pass missed: outside every frame 150 · cut by the frame 20 · too oblique 60 · occluded 50 · keyframe not chosen 20',
    'accuracy: median |model − LiDAR| 4.3 mm over 350000 pixels of 12 depth frames',
  ]);
  // The colour step's fields: one more line before the accuracy.
  const colour = {
    ...fields, gain_kf: 96, gain_min: 0.912, gain_max: 1.13, gain_clamped: 0, colour_samples: 9800, colour_outliers: 412,
    overlap_err_before: 18.3, overlap_err_after: 13.2, seam_edges: 21000, seam_err_before: 21, seam_err_gains: 16.7, seam_err_after: 7.2,
  };
  assert.deepEqual(tool.textureText(colour).slice(3), [
    'colour: gains 0.912…1.130 for 96 keyframes (0 clamped) from 9800 samples, 412 outliers · overlap |Δ| 18.3 → 13.2'
      + ' · seams (21000 edges) |Δ| 21 → gains 16.7 → levelled 7.2',
    'accuracy: median |model − LiDAR| 4.3 mm over 350000 pixels of 12 depth frames',
  ]);
  // A build before the coverage plan: the keyframes scored and the grey triangles only.
  const old = { keyframes: 48, unseen_tri: 82402, model_tri: 149982, final_tri: 149982 };
  assert.deepEqual(tool.textureText(old), ['texture: 48 keyframes · untextured 82402 triangle(s) (54.9 %)']);
  assert.equal(tool.textureText({ final_tri: 1 }), null);
  assert.equal(tool.unseenShare({ unseen_tri: 10, final_tri: 100 }), 0.1);
  assert.equal(tool.unseenShare({ final_tri: 100 }), null);

  const tickAt = (t, keyframes) => ({ event: 'ql_tick', fields: { t, tracking: 'normal', keyframes } });
  const session = (records) => ({ name: 's.jsonl', records, bad: 0 });
  // New build: keyframes replaced while recording, the texture's budget hit, a quarter untextured.
  let report = { sessions: [session([tickAt(1, 60), tickAt(2, 120), { event: 'ql_summary', fields: {} }, { event: 'ql_finalize', fields }])] };
  let found = tool.anomalies(report, tool.captures(report.sessions)).join('\n');
  assert.match(found, /capture 1: 25\.0 % of the model untextured \(250 triangle\(s\)/);
  assert.match(found, /capture 1: keyframe budget reached while recording \(120 kept, 37 replaced/);
  assert.match(found, /capture 1: texture keyframe budget reached \(120 of 160 chosen/);
  assert.doesNotMatch(found, /this build took none after it/);
  // Old build: the ticks stop at 120 keyframes and the finalize knows nothing of replacements.
  report = { sessions: [session([tickAt(1, 60), tickAt(2, 119), tickAt(3, 120), tickAt(4, 120), { event: 'ql_summary', fields: {} }, { event: 'ql_finalize', fields: old }])] };
  found = tool.anomalies(report, tool.captures(report.sessions)).join('\n');
  assert.match(found, /capture 1: keyframe budget reached at t=3 s \(120 keyframes; this build took none after it\)/);
  assert.match(found, /capture 1: 54\.9 % of the model untextured/);
  // Under the threshold, a budget with room: nothing.
  const fine = { ...fields, kf_dropped: 0, kf_budget_hit: false, unseen_share: 0.2 };
  report = { sessions: [session([tickAt(1, 120), { event: 'ql_summary', fields: {} }, { event: 'ql_finalize', fields: fine }])] };
  assert.deepEqual(tool.anomalies(report, tool.captures(report.sessions)), []);
});

test('MetricKit crashes name the exception, signal and the crashed thread top frames', () => {
  const summary = tool.metricKitSummary([
    { name: 'diagnostic-1.json', payload: crash },
    { name: 'metric-1.json', payload: {} },
  ]);
  assert.equal(summary.metrics, 1);
  assert.equal(summary.crashes.length, 1);
  assert.equal(summary.crashes[0].exception, 'EXC_BAD_ACCESS');
  assert.equal(summary.crashes[0].signal, 'SIGSEGV');
  assert.deepEqual(summary.crashes[0].frames, ['Lidarka +4096', 'Lidarka +8192', 'UIKitCore +77']);
  assert.equal(summary.hangs[0].duration, '3.2 sec');
  assert.equal(tool.exceptionName(99), 'exception 99');
  assert.equal(tool.signalName(undefined), null);
});

test('the CLI unpacks into <out>/<name>/ and prints every section', () => {
  const dir = tempDir();
  const file = path.join(dir, 'Lidarka-report-20261206-1420.zip');
  fs.writeFileSync(file, reportZip({ withScan: true }));
  const run = spawnSync(process.execPath, [SCRIPT, file, '--out', path.join(dir, 'reports')], { encoding: 'utf8' });
  assert.equal(run.status, 0, run.stderr);
  const target = path.join(dir, 'reports', 'Lidarka-report-20261206-1420');
  assert.ok(fs.existsSync(path.join(target, 'report.json')));
  const out = run.stdout;
  assert.match(out, /unpacked 6 file\(s\)/);
  assert.match(out, /app 0\.7\.0 \(202612061200\) · commit abc1234/);
  assert.match(out, /device iPhone18,2 · iOS 26\.2\.0/);
  assert.match(out, /== Sessions \(1\) ==/);
  assert.match(out, /14:12:12\.500 \+22\.5s WARNING quickLidar\/ql_pose_jump/);
  assert.match(out, /ERROR {3}fusion\/ql_raw_write_failed/);
  assert.match(out, /== Quick LiDAR captures \(1\) ==/);
  assert.match(out, /^t +track +fuse +prev +blocks/m);
  assert.match(out, /limited\/excessive_motion/);
  assert.match(out, /198000\/200000 +99 /);
  // The live mesh's stride, where the tick has it ('-' in older journals).
  assert.match(out, /^t +track .* want +step +frames/m);
  assert.match(out, /260000 +2 +240 /);
  assert.match(out, /198000\/200000 +99 +- +- +180 /);
  assert.match(out, /^mirrors: 1 found · 41230 triangle\(s\) of reflections removed · 0\.21 s$/m);
  assert.match(out, /^texture: 70 keyframes used · 70 chosen of 78 scored \(78 in the capture, 0 replaced\)$/m);
  assert.match(out, /^ {2}pictured 150000 · fallback 10000 · diffused 19990 · neutral 10 · untextured 20000 \(11\.1 %\)$/m);
  assert.match(out, /^accuracy: median \|model − LiDAR\| 6\.2 mm over 400000 pixels of 12 depth frames$/m);
  assert.match(out, /^texture: 40 keyframes · untextured 45000 triangle\(s\) \(30\.0 %\)$/m);
  assert.match(out, /== LiDAR reprocess \(1\) ==/);
  assert.match(out, /^14:13:05\.000 finalize: .*mirror_removed_tri=0/m);
  assert.match(out, /^mirrors: 0 found · 0 triangle\(s\) of reflections removed · 0\.19 s$/m);
  assert.match(out, /crash \(diagnostic-20261206T000000Z-1\.json\): EXC_BAD_ACCESS \/ SIGSEGV/);
  assert.match(out, /hang \(diagnostic-20261206T000000Z-1\.json\): 3\.2 sec/);
  assert.match(out, /== Raw scan ==/);
  assert.match(out, /scripts\/diag\/replay\.sh /);

  // The unpacked folder reads the same, in place.
  const again = spawnSync(process.execPath, [SCRIPT, target], { encoding: 'utf8' });
  assert.equal(again.status, 0, again.stderr);
  assert.doesNotMatch(again.stdout, /unpacked/);
  assert.match(again.stdout, /== Anomalies ==/);
});

test('a folder with the report one level down (a zipped folder) is found; a wrong folder is an error', () => {
  const dir = tempDir();
  const nested = path.join(dir, 'outer', 'Lidarka-report');
  fs.mkdirSync(path.join(nested, 'journal'), { recursive: true });
  fs.writeFileSync(path.join(nested, 'journal', 'session-a.jsonl'), journal);
  assert.equal(tool.reportRoot(path.join(dir, 'outer')), nested);
  const run = spawnSync(process.execPath, [SCRIPT, path.join(dir, 'outer')], { encoding: 'utf8' });
  assert.equal(run.status, 0, run.stderr);
  assert.match(run.stdout, /commit abc1234/);
  const wrong = spawnSync(process.execPath, [SCRIPT, dir], { encoding: 'utf8' });
  assert.equal(wrong.status, 1);
  assert.match(wrong.stderr, /no report\.json/);
  assert.equal(spawnSync(process.execPath, [SCRIPT], { encoding: 'utf8' }).status, 2);
});

test('the AI cleanup lab: journal events, the runs saved with the raw scan, their replay command', () => {
  const run = {
    format: 1, created: '2026-12-06T14:30:00Z', keyframes: 78, depth_agreement: 0.0061,
    build: { version: '0.9.1', build: '202612061300', commit: 'def5678', device: 'iPhone18,2', system: '26.2.0' },
    vision: { empty_keyframes: 47 },
    views: Array.from({ length: 78 }, (_, index) => ({ index, keyframe: `images/kf-${String(index + 1).padStart(6, '0')}.jpg` })),
    report: {
      outcome: 'no_single_subject', triangles: 149999, kept_triangles: 0, views_with_instances: 31,
      focus_source: 'camera_rays', focus_views_used: 0, subject_views_needed: 39,
      focus_skips: { no_instance: 47, no_focus: 0, focus_outside_image: 12, no_instance_near_focus: 19, seed_not_seen: 0, seed_not_labelled: 0 },
      consensus: { accepted: false, seed_triangles: 5210, candidates: 7, coverage: 0.31 },
      target_source: 'none', views_used: 0,
      skips: { no_instance: 47, no_focus: 0, focus_outside_image: 12, no_instance_near_focus: 19, seed_not_seen: 0, seed_not_labelled: 0 },
    },
  };
  const event = line('2026-12-06T14:30:01.000Z', 120, 'info', 'ai', 'ai_lab_run', { outcome: 'no_single_subject', kept_tri: 0, bundle: '20261206T143000Z' });
  const dir = tempDir();
  const root = path.join(dir, 'Lidarka-report-20261206-1431');
  for (const sub of ['journal', 'scan/capture/lidar', 'scan/capture/ai-lab/20261206T143000Z', 'scan/capture/ai-lab/20261206T150000Z']) {
    fs.mkdirSync(path.join(root, sub), { recursive: true });
  }
  fs.writeFileSync(path.join(root, 'report.json'), JSON.stringify({ format: 1, created: '2026-12-06T14:31:00.000Z', header, skipped: [] }));
  fs.writeFileSync(path.join(root, 'journal', 'session-20261206T141150Z-0a1b2c3d.jsonl'), `${journal}${event}\n`);
  fs.writeFileSync(path.join(root, 'scan', 'scan.json'), JSON.stringify({ id: 'D0A1B2C3-0000-4000-8000-000000000001', mode: 'quickLidar' }));
  fs.writeFileSync(path.join(root, 'scan', 'capture', 'ai-lab', '20261206T143000Z', 'run.json'), JSON.stringify(run));

  const loaded = tool.load(root);
  assert.deepEqual(loaded.aiLab.map((r) => r.name), ['20261206T143000Z', '20261206T150000Z']);
  assert.equal(loaded.aiLab[1].run, null);
  const out = tool.format(loaded);
  assert.match(out, /== AI cleanup lab \(2 run\(s\) saved, 1 journal event\(s\)\) ==/);
  assert.match(out, /^14:30:01\.000 ai_lab_run: .*outcome=no_single_subject/m);
  assert.match(out, /^20261206T143000Z: 2026-12-06T14:30:00Z · iPhone18,2 iOS 26\.2\.0 · app 0\.9\.1 \(202612061300\) def5678$/m);
  assert.match(out, /outcome no_single_subject · kept 0 \/ 149999 triangles · 78 of 78 keyframes, 31 with an instance \(Vision empty 47\)/);
  assert.match(out, /focus camera_rays: found in 0 \(needs 39\); skipped no_instance 47 · focus_outside_image 12 · no_instance_near_focus 19/);
  assert.match(out, /consensus: no subject · 5210 seed triangles, 7 piece\(s\), best in 31 % of keyframes/);
  assert.match(out, /target none · votes: none \(no subject\) · model vs LiDAR 6\.1 mm/);
  assert.match(out, /^20261206T150000Z: no readable run\.json$/m);
  assert.match(out, /^replay on Linux: scripts\/diag\/ai-lab\.sh .*Lidarka-report-20261206-1431 20261206T150000Z$/m);
});

test('the AI space lab: a space run in a few lines, the scene mesh and the camera rate with the capture', () => {
  const run = {
    tool: 'space', format: 1, created: '2026-12-06T19:38:32Z', keyframes: 96, depth_agreement: 0.0042, cleanup_seconds: 0.71,
    total_seconds: 38.4, saved: 'models/model-2-ondevice.usdz',
    build: { version: '0.10.0', build: '202612061900', commit: 'abc9999', device: 'iPhone18,2', system: '26.2.0' },
    labels: { source: 'arkit', scene_mesh: true, anchors: 64, faces: 180000, read_seconds: 0.05 },
    vision: { request: 'Vision person segmentation (balanced, 1024 px)', keyframes_with_people: 21, failed_keyframes: 0 },
    views: Array.from({ length: 96 }, (_, index) => ({ index, keyframe: `images/kf-${String(index + 1).padStart(6, '0')}.jpg`, people: true })),
    report: {
      outcome: 'cleaned', triangles: 150000, snapped_vertices: 41000, person_triangles: 5200, transient_triangles: 800,
      grown_triangles: 300, floater_triangles: 120, floaters: 4, holes_filled: 3, loops: 9,
      hole_skips: { too_large: 2, outer_border: 3, window_or_door: 1, not_planar: 0 },
      planes: [
        { kind: 'floor', area: 10, rms_before: 0.005, rms_after: 0.001 },
        { kind: 'wall', area: 10, rms_before: 0.005, rms_after: 0.001 },
      ],
    },
  };
  const lines = tool.aiLabText('20261206T193832Z-space', run).join('\n');
  assert.match(lines, /^20261206T193832Z-space: 2026-12-06T19:38:32Z · iPhone18,2 iOS 26\.2\.0 · app 0\.10\.0 \(202612061900\) abc9999$/m);
  assert.match(lines, /space: outcome cleaned · labels arkit \(ARKit mesh 64 anchors, 180000 faces\) · 96 of 96 keyframes, 21 with people/);
  assert.match(lines, /planes 2 \(floor, wall\) · RMS 5\.0 → 1\.0 mm · snapped 41000 vertices/);
  assert.match(lines, /removed: person 5200, moved 800, grown 300, debris 120 \(4 piece\(s\)\) of 150000 triangles · holes filled 3 of 9 loop\(s\), skipped too_large 2 · outer_border 3 · window_or_door 1$/m);
  assert.match(lines, /model vs LiDAR 4\.2 mm · cleanup 0\.71 s · total 38\.4 s · saved models\/model-2-ondevice\.usdz/);

  const withMesh = [
    line('2026-12-06T14:12:09.000Z', 19, 'notice', 'quickLidar', 'ql_record_start', { detail: 'standard', scene_mesh: true }),
    tick(1, { ar_hz: 60, skipped: 3, mesh_anchors: 12, mesh_retired: 0, mesh_faces: 41000 }),
    line('2026-12-06T14:12:12.000Z', 22, 'notice', 'quickLidar', 'ql_scene_mesh', { anchors: 14, faces: 52000, size_mb: 1.2 }),
    line('2026-12-06T14:12:13.000Z', 23, 'notice', 'quickLidar', 'ql_summary', { outcome: 'saved', ar_hz_avg: 59.8, scene_mesh: true }),
  ].join('\n') + '\n';
  const { records } = tool.parseLines(withMesh);
  const sessions = [{ name: 's.jsonl', records, bad: 0 }];
  const [capture] = tool.captures(sessions);
  assert.equal(capture.sceneMesh.fields.faces, 52000);
  const out = tool.format({ root: '/tmp/r', document: null, sessions, metricKit: [], hasCapture: false, aiLab: [] });
  assert.match(out, /^t +track +fuse +prev .* dist +ar +skip +mesh$/m);
  assert.match(out, /^1 +ok +30 .* 1\.5 +60 +3 +41000$/m);
  assert.match(out, /^scene mesh: anchors=14 faces=52000 size_mb=1\.2000$/m);
});

test("the person's own Object Capture cancel is info, older journals included; real failures stay errors", () => {
  const dir = tempDir();
  fs.mkdirSync(path.join(dir, 'journal'));
  fs.writeFileSync(path.join(dir, 'journal', 'session-a.jsonl'), [
    line('2026-12-06T14:11:50.000Z', 0.01, 'notice', 'app', 'session_start', header),
    // An older build: the cancel as an error.
    line('2026-12-06T14:12:00.000Z', 10, 'error', 'objectCapture', 'oc_failed', { failure: 'cancelled' }, 'cancelled'),
    // A newer build writes it as info.
    line('2026-12-06T14:12:30.000Z', 40, 'info', 'objectCapture', 'oc_cancelled', { failure: 'cancelled' }),
    line('2026-12-06T14:13:00.000Z', 70, 'error', 'objectCapture', 'oc_failed', { failure: 'tracking_failed' }, 'trackingFailed'),
  ].join('\n') + '\n');

  const report = tool.load(dir);
  const events = report.sessions[0].records.map((r) => `${r.level} ${r.event}`);
  assert.deepEqual(events, ['notice session_start', 'info oc_cancelled', 'info oc_cancelled', 'error oc_failed']);
  assert.equal(report.sessions[0].records[1].message, undefined);
  assert.equal(tool.normalize({ category: 'capture', event: 'oc_failed', level: 'error', fields: { failure: 'cancelled' } }).level, 'error');

  const out = tool.format(report);
  assert.match(out, /warnings 0 {2}errors 1 {2}faults 0/);
  assert.match(out, /ERROR {3}objectCapture\/oc_failed trackingFailed failure=tracking_failed/);
  assert.doesNotMatch(out, /oc_failed.*failure=cancelled/);
});

test('pose-jump holds, a stop for memory and the final surface extraction are reported', () => {
  const journalLines = [
    line('2026-12-06T14:12:09.000Z', 19, 'notice', 'quickLidar', 'ql_record_start', { detail: 'standard', block_cap: 196608 }),
    tick(1),
    line('2026-12-06T14:12:11.600Z', 21.6, 'warning', 'quickLidar', 'ql_pose_jump', {
      t: 1.6, translation_m: 0.12, rotation_deg: 0, dt_ms: 17, tracking: 'normal', n: 1, holds: 1,
    }),
    tick(2, { jumps: 2, holds: 1, hold_s: 0.4, holding: true }),
    tick(3, { jumps: 2, holds: 1, hold_s: 0.8, mem_mb: 280 }),
    line('2026-12-06T14:12:13.500Z', 23.5, 'error', 'quickLidar', 'ql_memory_stop', {
      reason: 'threshold', recording: true, mem_mb: 280, blocks: 39000, frames: 120,
    }),
    line('2026-12-06T14:12:14.000Z', 24, 'warning', 'quickLidar', 'ql_summary', {
      outcome: 'saved', jumps: 2, jump_holds: 1, jump_hold_s: 0.8, memory_stop: 'threshold',
    }),
    line('2026-12-06T14:12:20.000Z', 30, 'notice', 'quickLidar', 'ql_finalize', {
      extracted_tri: 2980000, final_tri: 150000, extract_stride: 2, extract_predicted_tri: 3047424,
      extract_predicted_full_tri: 12189696, extract_budget_mb: 805, extract_predicted_mb: 609, extract_peak_mb: 160,
      extract_attempts: 1,
    }),
    line('2026-12-06T14:13:05.000Z', 75, 'notice', 'processing', 'lidar_replay_finalize', {
      extracted_tri: 2990000, final_tri: 150000, extract_stride: 2, extract_predicted_tri: 3047424,
      extract_predicted_full_tri: 12189696, extract_budget_mb: 805, extract_predicted_mb: 609, extract_peak_mb: 158,
      extract_attempts: 1, held_frames: 7,
    }),
  ].join('\n') + '\n';
  const { records } = tool.parseLines(journalLines);
  const sessions = [{ name: 's.jsonl', records, bad: 0 }];
  const report = { root: '/tmp/r', document: null, sessions, metricKit: [], hasCapture: false, aiLab: [] };
  const [capture] = tool.captures(sessions);
  assert.equal(capture.memoryStop.fields.reason, 'threshold');

  const found = tool.anomalies(report, [capture]).join('\n');
  assert.match(found, /capture 1: 1 pose jump\(s\); largest 0\.12 m/);
  assert.match(found, /capture 1: fusion held 1 time\(s\) after pose jumps, 0\.8 s in all/);
  assert.match(found, /capture 1: recording stopped for memory \(threshold, 280 MB left\)/);
  assert.match(found, /capture 1: final surface at stride 2 for the memory budget/);

  assert.equal(
    tool.extractionText(capture.finalize.fields),
    'extraction: stride 2 · predicted 3047424 → actual 2980000 triangles (12189696 at stride 1) · budget 805 MB, predicted 609 MB · extractor peak 160 MB',
  );
  // A finalize from before the budget says nothing; a surface cut short says so.
  assert.equal(tool.extractionText({ final_tri: 1 }), null);
  assert.match(
    tool.extractionText({ extract_stride: 4, extracted_tri: 4100000, extract_predicted_tri: 900000, extract_attempts: 3, extract_truncated: true }),
    / · 3 attempts · TRUNCATED$/,
  );
  const cut = tool.anomalies({ sessions: [] }, [{ ...capture, memoryStop: null, summary: null, finalize: { fields: { extract_stride: 4, extract_truncated: true } } }]);
  assert.ok(cut.some((text) => /final surface cut short at the memory budget \(stride 4\)/.test(text)));

  const out = tool.format(report);
  assert.match(out, /^t +track .* jumps +hold +therm/m);
  assert.match(out, / 2 +1\/0\.4s\* +nominal /);
  assert.match(out, / 0 +- +nominal /);
  assert.match(out, /^memory stop: blocks=39000 frames=120 mem_mb=280 reason=threshold recording=true$/m);
  assert.match(out, /^extraction: stride 2 · predicted 3047424 → actual 2980000 triangles .* extractor peak 160 MB$/m);
  assert.match(out, /^extraction: stride 2 · predicted 3047424 → actual 2990000 triangles .* extractor peak 158 MB$/m);
  assert.match(out, /^held after pose jumps: 7 recorded frame\(s\) left out$/m);
  assert.match(out, /^- capture 1: recording stopped for memory/m);
});
