#!/usr/bin/env node
// Lidarka developer report reader (docs/dev/diagnostics.md). Node only, no dependencies.
//
//   node scripts/diag/report.cjs <Lidarka-report-….zip | folder> [--out <dir>] [--all]
//       A ZIP is unpacked into reports/<name>/ (git-ignored; --out picks another parent folder), a
//       folder is read in place. Prints the device and build, the journal's sessions, the warnings and
//       errors in time order, each Quick LiDAR capture's 1 Hz telemetry as a table, the anomalies
//       (pose jumps and the fusion held after them, preview at capacity, heat, low memory and a stop
//       for it, dropped blocks, limited tracking, a final surface coarsened for memory) and
//       MetricKit's crashes and hangs. When the report carries a scan's raw capture it prints the
//       replay command (scripts/diag/replay.sh); with the AI cleanup lab's runs in it (capture/ai-lab/),
//       a summary of each and their replay command (scripts/diag/ai-lab.sh). --all prints every
//       timeline line (default: 200).
//
// The format is written by App/Diagnostics and Packages/LidarkaCore/Sources/ScanCore/Diagnostics*.swift.
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');

const REPO = path.resolve(__dirname, '..', '..');
const TIMELINE_LIMIT = 200;
const LOW_MEMORY_MB = 400;
const PREVIEW_FULL = 0.98;
// The capture keeps this many keyframes at most (KeyframeSelector.Rules.maxKeyframes); builds before
// the spatial budget stopped taking keyframes there.
const KEYFRAME_BUDGET = 120;
// A model with more of its triangles untextured than this is an anomaly.
const UNSEEN_SHARE = 0.2;
const LEVELS = ['debug', 'info', 'notice', 'warning', 'error', 'fault'];

// MARK: - ZIP

let crcTable;
function crc32(buffer, crc = 0) {
  if (typeof zlib.crc32 === 'function') return zlib.crc32(buffer, crc);
  if (!crcTable) {
    crcTable = new Uint32Array(256);
    for (let n = 0; n < 256; n += 1) {
      let c = n;
      for (let k = 0; k < 8; k += 1) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
      crcTable[n] = c >>> 0;
    }
  }
  let c = (crc ^ 0xffffffff) >>> 0;
  for (let i = 0; i < buffer.length; i += 1) c = crcTable[(c ^ buffer[i]) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function readAt(fd, position, length) {
  const buffer = Buffer.alloc(length);
  let done = 0;
  while (done < length) {
    const read = fs.readSync(fd, buffer, done, length - done, position + done);
    if (read === 0) throw new Error('the ZIP ends early');
    done += read;
  }
  return buffer;
}

// A name that stays inside the target folder: relative, no `..`, no backslash, no NUL.
function safeName(name) {
  if (!name || name.includes('\\') || name.includes('\0') || name.startsWith('/') || /^[A-Za-z]:/.test(name)) return false;
  return name.split('/').every((part) => part !== '..');
}

// The central directory: [{ name, method, crc, compressedSize, size, offset }]. No ZIP64.
function zipEntries(fd, fileSize) {
  const tail = Math.min(fileSize, 22 + 0xffff);
  const end = readAt(fd, fileSize - tail, tail);
  let at = -1;
  for (let i = end.length - 22; i >= 0; i -= 1) {
    if (end.readUInt32LE(i) === 0x06054b50) {
      at = i;
      break;
    }
  }
  if (at < 0) throw new Error('not a ZIP (no end of central directory)');
  const count = end.readUInt16LE(at + 10);
  const size = end.readUInt32LE(at + 12);
  const offset = end.readUInt32LE(at + 16);
  if (count === 0xffff || offset === 0xffffffff) throw new Error('ZIP64 is not supported: unzip it, then pass the folder');
  const directory = readAt(fd, offset, size);
  const entries = [];
  let p = 0;
  for (let i = 0; i < count; i += 1) {
    if (directory.readUInt32LE(p) !== 0x02014b50) throw new Error('a damaged central directory');
    const nameLength = directory.readUInt16LE(p + 28);
    const extraLength = directory.readUInt16LE(p + 30);
    const commentLength = directory.readUInt16LE(p + 32);
    entries.push({
      name: directory.toString('utf8', p + 46, p + 46 + nameLength),
      method: directory.readUInt16LE(p + 10),
      crc: directory.readUInt32LE(p + 16),
      compressedSize: directory.readUInt32LE(p + 20),
      size: directory.readUInt32LE(p + 24),
      offset: directory.readUInt32LE(p + 42),
    });
    p += 46 + nameLength + extraLength + commentLength;
  }
  return entries;
}

function dataStart(fd, entry) {
  const header = readAt(fd, entry.offset, 30);
  if (header.readUInt32LE(0) !== 0x04034b50) throw new Error(`${entry.name}: no local header`);
  return entry.offset + 30 + header.readUInt16LE(26) + header.readUInt16LE(28);
}

// Unpacks `zipPath` into `target` (created). Stored entries are copied a chunk at a time (raw scans
// run to gigabytes); deflated ones (a ZIP made again by Finder) are inflated whole. Every CRC is
// checked. Returns the names written.
function unpack(zipPath, target) {
  const fd = fs.openSync(zipPath, 'r');
  const written = [];
  try {
    const entries = zipEntries(fd, fs.fstatSync(fd).size);
    for (const entry of entries) {
      if (!safeName(entry.name)) throw new Error(`refused an unsafe name in the ZIP: ${JSON.stringify(entry.name)}`);
    }
    fs.mkdirSync(target, { recursive: true });
    for (const entry of entries) {
      if (entry.name.endsWith('/') || entry.name.startsWith('__MACOSX/')) continue;
      const destination = path.join(target, entry.name);
      fs.mkdirSync(path.dirname(destination), { recursive: true });
      const start = dataStart(fd, entry);
      let crc = 0;
      if (entry.method === 0) {
        const out = fs.openSync(destination, 'w');
        try {
          const chunk = 1 << 20;
          for (let done = 0; done < entry.size; done += chunk) {
            const piece = readAt(fd, start + done, Math.min(chunk, entry.size - done));
            crc = crc32(piece, crc);
            fs.writeSync(out, piece);
          }
        } finally {
          fs.closeSync(out);
        }
      } else if (entry.method === 8) {
        const data = zlib.inflateRawSync(readAt(fd, start, entry.compressedSize));
        if (data.length !== entry.size) throw new Error(`${entry.name}: ${data.length} bytes, the ZIP says ${entry.size}`);
        crc = crc32(data);
        fs.writeFileSync(destination, data);
      } else {
        throw new Error(`${entry.name}: compression method ${entry.method} is not supported`);
      }
      if (crc >>> 0 !== entry.crc >>> 0) throw new Error(`${entry.name}: CRC mismatch (damaged ZIP)`);
      written.push(entry.name);
    }
  } finally {
    fs.closeSync(fd);
  }
  return written;
}

// The folder holding report.json or journal/: the folder itself or its only subfolder (a ZIP of the
// folder, or a folder unzipped by Finder).
function reportRoot(folder) {
  const looksLikeReport = (dir) => fs.existsSync(path.join(dir, 'report.json')) || fs.existsSync(path.join(dir, 'journal'));
  if (looksLikeReport(folder)) return folder;
  const children = fs.readdirSync(folder, { withFileTypes: true }).filter((d) => d.isDirectory() && d.name !== '__MACOSX');
  if (children.length === 1 && looksLikeReport(path.join(folder, children[0].name))) return path.join(folder, children[0].name);
  throw new Error(`${folder} holds no report.json and no journal/ folder`);
}

// MARK: - Reading

function parseLines(text) {
  const records = [];
  let bad = 0;
  for (const line of text.split('\n')) {
    if (!line.trim()) continue;
    try {
      const record = JSON.parse(line);
      if (record && typeof record.event === 'string') records.push(record);
      else bad += 1;
    } catch {
      bad += 1;
    }
  }
  return { records, bad };
}

function listFiles(dir, extension) {
  if (!fs.existsSync(dir)) return [];
  return fs
    .readdirSync(dir)
    .filter((name) => name.endsWith(extension))
    .sort();
}

function readJSON(file) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch {
    return null;
  }
}

// Older builds wrote the person's own cancel of an Object Capture session as an error
// (`oc_failed`, failure=cancelled). It reads as the newer builds write it, `oc_cancelled` at info,
// so it doesn't bury real failures among the errors.
function normalize(record) {
  if (record.category === 'objectCapture' && record.event === 'oc_failed' &&
      record.fields && record.fields.failure === 'cancelled') {
    const { message, ...rest } = record;
    return { ...rest, level: 'info', event: 'oc_cancelled' };
  }
  return record;
}

function load(root) {
  const document = readJSON(path.join(root, 'report.json'));
  const sessions = listFiles(path.join(root, 'journal'), '.jsonl').map((name) => {
    const { records, bad } = parseLines(fs.readFileSync(path.join(root, 'journal', name), 'utf8'));
    return { name, records: records.map(normalize), bad };
  });
  const metricKit = listFiles(path.join(root, 'metrickit'), '.json').map((name) => ({
    name,
    payload: readJSON(path.join(root, 'metrickit', name)),
  }));
  const capture = path.join(root, 'scan', 'capture');
  return { root, document, sessions, metricKit, hasCapture: fs.existsSync(capture), aiLab: aiLabRuns(capture) };
}

// The AI cleanup lab's runs saved in the scan's raw data (capture/ai-lab/<run>/run.json, written by
// ObjectCleanupLabRun in FusionCore), oldest first.
function aiLabRuns(capture) {
  const dir = path.join(capture, 'ai-lab');
  if (!fs.existsSync(dir)) return [];
  return fs
    .readdirSync(dir, { withFileTypes: true })
    .filter((entry) => entry.isDirectory())
    .map((entry) => entry.name)
    .sort()
    .map((name) => ({ name, run: readJSON(path.join(dir, name, 'run.json')) }));
}

// One lab run in a few lines: device, outcome, where the target came from, why keyframes were skipped.
function aiLabText(name, run) {
  if (!run) return [`${name}: no readable run.json`];
  if (run.tool === 'space') return spaceLabText(name, run);
  const report = run.report || {};
  const build = run.build || {};
  const counts = (skips) => Object.entries(skips || {}).filter(([, n]) => n > 0).map(([reason, n]) => `${reason} ${n}`).join(' · ') || 'none';
  const lines = [
    `${name}: ${run.created || '?'} · ${build.device || '?'} iOS ${build.system || '?'} · app ${build.version || '?'} (${build.build || '?'}) ${build.commit || ''}`.trimEnd(),
    `  outcome ${report.outcome || '?'} · kept ${fmt(report.kept_triangles, 0)} / ${fmt(report.triangles, 0)} triangles · ${fmt((run.views || []).length, 0)} of ${fmt(run.keyframes, 0)} keyframes, ${fmt(report.views_with_instances, 0)} with an instance (Vision empty ${fmt((run.vision || {}).empty_keyframes, 0)})`,
    `  focus ${report.focus_source || '?'}: found in ${fmt(report.focus_views_used, 0)} (needs ${fmt(report.subject_views_needed, 0)}); skipped ${counts(report.focus_skips)}`,
  ];
  if (report.consensus) {
    const c = report.consensus;
    lines.push(`  consensus: ${c.accepted ? 'subject' : 'no subject'} · ${fmt(c.seed_triangles, 0)} seed triangles, ${fmt(c.candidates, 0)} piece(s), best in ${fmt((c.coverage || 0) * 100, 0)} % of keyframes`);
  }
  // Without a subject nothing voted (views_used then repeats the focus pass's count).
  const votes = report.outcome === 'no_single_subject' ? 'none (no subject)' : `used ${fmt(report.views_used, 0)}, skipped ${counts(report.skips)}`;
  lines.push(`  target ${report.target_source || '?'} · votes: ${votes} · model vs LiDAR ${run.depth_agreement === undefined || run.depth_agreement === null ? '?' : fmt(run.depth_agreement * 1000, 1)} mm`);
  return lines;
}

// A run of the AI space lab (spike S-AI-3, SpaceCleanupLabRun): the labels' source, the planes'
// flatness, what went and what was filled.
function spaceLabText(name, run) {
  const report = run.report || {};
  const build = run.build || {};
  const labels = run.labels || {};
  const vision = run.vision || {};
  const planes = report.planes || [];
  const area = planes.reduce((sum, p) => sum + (p.area || 0), 0);
  const rms = (key) => (area > 0 ? (Math.sqrt(planes.reduce((sum, p) => sum + (p.area || 0) * (p[key] || 0) ** 2, 0) / area) * 1000).toFixed(1) : '?');
  const skips = Object.entries(report.hole_skips || {}).filter(([, n]) => n > 0).map(([reason, n]) => `${reason} ${n}`).join(' · ') || 'none';
  const arkit = labels.scene_mesh ? `ARKit mesh ${fmt(labels.anchors, 0)} anchors, ${fmt(labels.faces, 0)} faces` : 'no ARKit mesh';
  const agreement = run.depth_agreement === undefined || run.depth_agreement === null ? '?' : fmt(run.depth_agreement * 1000, 1);
  return [
    `${name}: ${run.created || '?'} · ${build.device || '?'} iOS ${build.system || '?'} · app ${build.version || '?'} (${build.build || '?'}) ${build.commit || ''}`.trimEnd(),
    `  space: outcome ${report.outcome || '?'} · labels ${labels.source || '?'} (${arkit}) · ${fmt((run.views || []).length, 0)} of ${fmt(run.keyframes, 0)} keyframes, ${fmt(vision.keyframes_with_people, 0)} with people (${vision.request || '?'})`,
    `  planes ${planes.length} (${planes.map((p) => p.kind).join(', ') || 'none'}) · RMS ${rms('rms_before')} → ${rms('rms_after')} mm · snapped ${fmt(report.snapped_vertices, 0)} vertices`,
    `  removed: person ${fmt(report.person_triangles, 0)}, moved ${fmt(report.transient_triangles, 0)}, grown ${fmt(report.grown_triangles, 0)}, debris ${fmt(report.floater_triangles, 0)} (${fmt(report.floaters, 0)} piece(s)) of ${fmt(report.triangles, 0)} triangles · holes filled ${fmt(report.holes_filled, 0)} of ${fmt(report.loops, 0)} loop(s), skipped ${skips}`,
    `  model vs LiDAR ${agreement} mm · cleanup ${fmt(run.cleanup_seconds, 2)} s · total ${fmt(run.total_seconds, 1)} s${run.saved ? ` · saved ${run.saved}` : ' · not saved'}`,
  ];
}

// MARK: - Analysis

const EXCEPTIONS = {
  1: 'EXC_BAD_ACCESS', 2: 'EXC_BAD_INSTRUCTION', 3: 'EXC_ARITHMETIC', 4: 'EXC_EMULATION', 5: 'EXC_SOFTWARE',
  6: 'EXC_BREAKPOINT', 10: 'EXC_CRASH', 11: 'EXC_RESOURCE', 12: 'EXC_GUARD', 13: 'EXC_CORPSE_NOTIFY',
};
const SIGNALS = {
  4: 'SIGILL', 5: 'SIGTRAP', 6: 'SIGABRT', 7: 'SIGEMT', 8: 'SIGFPE', 9: 'SIGKILL', 10: 'SIGBUS', 11: 'SIGSEGV',
  12: 'SIGSYS', 13: 'SIGPIPE', 15: 'SIGTERM',
};
const exceptionName = (code) => (code === undefined || code === null ? null : EXCEPTIONS[code] || `exception ${code}`);
const signalName = (code) => (code === undefined || code === null ? null : SIGNALS[code] || `signal ${code}`);

// The attributed thread's frames, innermost first: `binary +offset`.
function topFrames(callStackTree, limit = 8) {
  const stacks = (callStackTree && callStackTree.callStacks) || [];
  const stack = stacks.find((s) => s.threadAttributed) || stacks[0];
  const frames = [];
  let frame = stack && stack.callStackRootFrames && stack.callStackRootFrames[0];
  while (frame && frames.length < limit) {
    const offset = frame.offsetIntoBinaryTextSegment;
    frames.push(`${frame.binaryName || '?'} +${offset === undefined ? '?' : offset}`);
    frame = frame.subFrames && frame.subFrames[0];
  }
  return frames;
}

function metricKitSummary(files) {
  const crashes = [];
  const hangs = [];
  const other = [];
  let metrics = 0;
  for (const { name, payload } of files) {
    if (name.startsWith('metric-')) {
      metrics += 1;
      continue;
    }
    if (!payload) {
      other.push(`${name}: unreadable`);
      continue;
    }
    for (const crash of payload.crashDiagnostics || []) {
      const meta = crash.diagnosticMetaData || {};
      crashes.push({
        file: name,
        app: [meta.appVersion, meta.appBuildVersion].filter(Boolean).join(' '),
        os: meta.osVersion,
        exception: exceptionName(meta.exceptionType),
        signal: signalName(meta.signal),
        reason: meta.terminationReason,
        frames: topFrames(crash.callStackTree),
      });
    }
    for (const hang of payload.hangDiagnostics || []) {
      const meta = hang.diagnosticMetaData || {};
      hangs.push({ file: name, duration: meta.hangDuration, app: meta.appVersion, frames: topFrames(hang.callStackTree) });
    }
    const cpu = (payload.cpuExceptionDiagnostics || []).length;
    const disk = (payload.diskWriteExceptionDiagnostics || []).length;
    if (cpu) other.push(`${name}: ${cpu} CPU exception(s)`);
    if (disk) other.push(`${name}: ${disk} disk-write exception(s)`);
  }
  return { crashes, hangs, other, metrics };
}

// Quick LiDAR captures: from each ql_record_start (or the first tick) to its ql_summary.
function captures(sessions) {
  const found = [];
  for (const session of sessions) {
    let current = null;
    const close = () => {
      if (current) found.push(current);
      current = null;
    };
    for (const record of session.records) {
      if (record.event === 'ql_record_start') {
        close();
        current = { session: session.name, start: record, ticks: [], jumps: [], summary: null, finalize: null };
      } else if (record.event === 'ql_scene_mesh' || record.event === 'ql_scene_mesh_failed') {
        if (current) current.sceneMesh = record;
      } else if (record.event === 'ql_tick') {
        if (!current) current = { session: session.name, start: null, ticks: [], jumps: [], summary: null, finalize: null };
        current.ticks.push(record);
      } else if (record.event === 'ql_pose_jump' && current) {
        current.jumps.push(record);
      } else if (record.event === 'ql_memory_stop' && current) {
        current.memoryStop = record;
      } else if (record.event === 'ql_finalize') {
        if (current) current.finalize = record;
        else if (found.length) found[found.length - 1].finalize = record;
      } else if (record.event === 'ql_summary') {
        if (!current) current = { session: session.name, start: null, ticks: [], jumps: [], summary: null, finalize: null };
        current.summary = record;
        close();
      }
    }
    close();
  }
  return found;
}

function anomalies(report, recordings) {
  const out = [];
  const all = report.sessions.flatMap((s) => s.records);
  recordings.forEach((capture, index) => {
    const label = `capture ${index + 1}`;
    const ticks = capture.ticks.map((t) => t.fields || {});
    if (capture.jumps.length) {
      const worst = capture.jumps
        .map((j) => j.fields || {})
        .sort((a, b) => (b.translation_m || 0) - (a.translation_m || 0))[0];
      out.push(`${label}: ${capture.jumps.length} pose jump(s); largest ${fmt(worst.translation_m)} m, ${fmt(worst.rotation_deg)}° at t=${fmt(worst.t)} s (${worst.tracking || '?'})`);
    }
    // Full: triangles left out (tri_wanted > tri), or at least 98 % of the buffer in use.
    const full = ticks.filter((f) => f.tri_wanted > f.tri || (f.tri_cap > 0 && f.tri >= PREVIEW_FULL * f.tri_cap));
    if (full.length) {
      const leftOut = Math.max(0, ...full.map((f) => (f.tri_wanted || 0) - (f.tri || 0)));
      out.push(`${label}: preview at capacity for ${full.length} s (from t=${fmt(full[0].t)} s, ${full[0].tri}/${full[0].tri_cap} triangles${leftOut ? `; up to ${leftOut} left out` : ''})`);
    }
    const hot = ticks.filter((f) => f.thermal === 'serious' || f.thermal === 'critical');
    if (hot.length) out.push(`${label}: thermal ${hot.some((f) => f.thermal === 'critical') ? 'critical' : 'serious'} for ${hot.length} s`);
    const low = ticks.filter((f) => typeof f.mem_mb === 'number' && f.mem_mb < LOW_MEMORY_MB);
    if (low.length) out.push(`${label}: available memory under ${LOW_MEMORY_MB} MB for ${low.length} s (min ${Math.min(...low.map((f) => f.mem_mb))} MB)`);
    const dropped = Math.max(0, ...ticks.map((f) => f.dropped || 0));
    if (dropped > 0) out.push(`${label}: ${dropped} block(s) dropped (pool full)`);
    const limited = ticks.filter((f) => f.tracking && f.tracking !== 'normal');
    if (limited.length) {
      const reasons = {};
      for (const f of limited) reasons[f.reason || f.tracking] = (reasons[f.reason || f.tracking] || 0) + 1;
      out.push(`${label}: tracking not normal for ${limited.length} s (${Object.entries(reasons).map(([k, v]) => `${k} ${v}`).join(', ')})`);
    }
    if (ticks.some((f) => f.raw_write_failed)) out.push(`${label}: raw data writes failed`);
    // Fusion held after pose jumps (PoseJumpGate): the summary's totals, else the last tick's.
    const summary = (capture.summary && capture.summary.fields) || {};
    const lastTick = ticks.length ? ticks[ticks.length - 1] : {};
    const holds = summary.jump_holds !== undefined ? summary.jump_holds : lastTick.holds;
    const heldSeconds = summary.jump_hold_s !== undefined ? summary.jump_hold_s : lastTick.hold_s;
    if (holds > 0) out.push(`${label}: fusion held ${holds} time(s) after pose jumps, ${fmt(heldSeconds, 1)} s in all`);
    const stop = capture.memoryStop ? capture.memoryStop.fields || {} : null;
    if (stop || summary.memory_stop) {
      const reason = (stop && stop.reason) || summary.memory_stop;
      const left = stop && typeof stop.mem_mb === 'number' ? `, ${stop.mem_mb} MB left` : '';
      out.push(`${label}: recording stopped for memory (${reason}${left})`);
    }
    const finalize = (capture.finalize && capture.finalize.fields) || {};
    if (finalize.extract_truncated) out.push(`${label}: final surface cut short at the memory budget (stride ${fmt(finalize.extract_stride)})`);
    else if (finalize.extract_stride > 1) out.push(`${label}: final surface at stride ${fmt(finalize.extract_stride)} for the memory budget`);
    out.push(...textureAnomalies(label, finalize, ticks));
  });
  report.sessions
    .flatMap((s) => s.records.filter((r) => r.event === 'lidar_replay_finalize'))
    .forEach((record, index) => out.push(...textureAnomalies(`reprocess ${index + 1}`, record.fields || {}, [])));
  const count = (event) => all.filter((r) => r.event === event).length;
  for (const [event, text] of [
    ['memory_warning', 'memory warning(s)'],
    ['ql_memory_warning', 'Quick LiDAR memory warning(s) before recording'],
    ['journal_full', 'journal session(s) hit the size cap'],
    ['ql_raw_write_failed', 'raw write failure(s)'],
  ]) {
    const n = count(event);
    if (n) out.push(`${n} ${text}`);
  }
  const hotEvents = all.filter((r) => r.event === 'thermal_state' && ['serious', 'critical'].includes((r.fields || {}).thermal));
  if (hotEvents.length) out.push(`${hotEvents.length} thermal change(s) to serious/critical`);
  for (const session of report.sessions) if (session.bad) out.push(`${session.name}: ${session.bad} unreadable line(s)`);
  return out;
}

// The model's untextured share (0…1) from a finalize's fields; null when it was not logged.
function unseenShare(fields) {
  if (!fields) return null;
  if (typeof fields.unseen_share === 'number') return fields.unseen_share;
  const triangles = fields.model_tri || fields.final_tri;
  return typeof fields.unseen_tri === 'number' && triangles > 0 ? fields.unseen_tri / triangles : null;
}

// The texture's anomalies of one finalize: too much of the model untextured, a keyframe budget
// reached (the capture's: keyframes replaced, or in older builds none after the 120th; the
// texture's: the plan stopped choosing while more keyframes would have added surface).
function textureAnomalies(label, fields, ticks) {
  const out = [];
  const share = unseenShare(fields);
  if (share !== null && share > UNSEEN_SHARE) {
    out.push(`${label}: ${(share * 100).toFixed(1)} % of the model untextured (${fmt(fields.unseen_tri)} triangle(s) no keyframe pictured)`);
  }
  if (fields && typeof fields.kf_dropped === 'number') {
    if (fields.kf_dropped > 0) {
      out.push(`${label}: keyframe budget reached while recording (${fmt(fields.capture_kf)} kept, ${fmt(fields.kf_dropped)} replaced to spread them over the scan)`);
    }
  } else {
    const full = ticks.find((f) => typeof f.keyframes === 'number' && f.keyframes >= KEYFRAME_BUDGET);
    if (full) {
      out.push(`${label}: keyframe budget reached at t=${fmt(full.t)} s (${KEYFRAME_BUDGET} keyframes; this build took none after it)`);
    }
  }
  if (fields && fields.kf_budget_hit === true) {
    out.push(`${label}: texture keyframe budget reached (${fmt(fields.kf_chosen)} of ${fmt(fields.keyframes)} chosen; others would still add surface)`);
  }
  return out;
}

// MARK: - Printing

function fmt(value, digits = 2) {
  if (typeof value !== 'number') return value === undefined || value === null ? '-' : String(value);
  return Number.isInteger(value) ? String(value) : value.toFixed(digits);
}

function clock(iso) {
  return typeof iso === 'string' && iso.length >= 23 ? iso.slice(11, 23) : String(iso);
}

function fieldsText(fields) {
  if (!fields) return '';
  return Object.keys(fields)
    .sort()
    .map((key) => `${key}=${fmt(fields[key], 4)}`)
    .join(' ');
}

// The final surface's extraction (ql_finalize, lidar_replay_finalize): its stride, the triangles
// predicted against those extracted, the memory budget; null when it was not logged.
function extractionText(fields) {
  if (!fields || fields.extract_stride === undefined) return null;
  let text = `extraction: stride ${fmt(fields.extract_stride)}`;
  if (fields.extract_predicted_tri !== undefined) {
    text += ` · predicted ${fmt(fields.extract_predicted_tri)} → actual ${fmt(fields.extracted_tri)} triangles`;
    text += ` (${fmt(fields.extract_predicted_full_tri)} at stride 1)`;
    text += ` · budget ${fmt(fields.extract_budget_mb)} MB, predicted ${fmt(fields.extract_predicted_mb)} MB`;
  } else {
    text += ` · ${fmt(fields.extracted_tri)} triangles, no budget`;
  }
  text += ` · extractor peak ${fmt(fields.extract_peak_mb)} MB`;
  if (fields.extract_attempts > 1) text += ` · ${fmt(fields.extract_attempts)} attempts`;
  if (fields.extract_truncated) text += ' · TRUNCATED';
  return text;
}

// The finalize's mirror filter (ql_finalize, lidar_replay_finalize); null when it was not logged.
function mirrorsText(fields) {
  if (!fields || fields.mirrors === undefined) return null;
  return `mirrors: ${fmt(fields.mirrors)} found · ${fmt(fields.mirror_removed_tri || 0)} triangle(s) of reflections removed · ${fmt(fields.mirror_s)} s`;
}

// The finalize's texture and accuracy (ql_finalize, lidar_replay_finalize): keyframes, what has a
// picture and why the rest has none; null when the texture was not logged.
function textureText(fields) {
  if (!fields || (fields.unseen_tri === undefined && fields.texture_kf === undefined)) return null;
  const lines = [];
  const share = unseenShare(fields);
  const shareText = share === null ? '' : ` (${(share * 100).toFixed(1)} %)`;
  if (fields.texture_kf === undefined) {
    // Builds before the coverage plan: only the keyframes scored and the triangles left grey.
    lines.push(`texture: ${fmt(fields.keyframes)} keyframes · untextured ${fmt(fields.unseen_tri)} triangle(s)${shareText}`);
  } else {
    lines.push(`texture: ${fmt(fields.texture_kf)} keyframes used · ${fmt(fields.kf_chosen)} chosen of ${fmt(fields.keyframes)} scored`
      + ` (${fmt(fields.capture_kf)} in the capture, ${fmt(fields.kf_dropped)} replaced)${fields.kf_budget_hit ? ' · BUDGET HIT' : ''}`);
    lines.push(`  pictured ${fmt(fields.textured_tri)} · fallback ${fmt(fields.fallback_tri)} · diffused ${fmt(fields.diffused_tri)} · neutral ${fmt(fields.neutral_tri)}`
      + ` · untextured ${fmt(fields.unseen_tri)}${shareText}`);
    lines.push(`  strict pass missed: outside every frame ${fmt(fields.miss_outside_tri)} · cut by the frame ${fmt(fields.miss_partial_tri)}`
      + ` · too oblique ${fmt(fields.miss_oblique_tri)} · occluded ${fmt(fields.miss_occluded_tri)} · keyframe not chosen ${fmt(fields.miss_budget_tri)}`);
  }
  if (fields.seam_err_before !== undefined) {
    // The colour step (0.15+): the keyframes' gains, then the colour steps across overlaps and seams.
    lines.push(`colour: gains ${fmt(fields.gain_min, 3)}…${fmt(fields.gain_max, 3)} for ${fmt(fields.gain_kf)} keyframes`
      + ` (${fmt(fields.gain_clamped)} clamped) from ${fmt(fields.colour_samples)} samples, ${fmt(fields.colour_outliers)} outliers`
      + ` · overlap |Δ| ${fmt(fields.overlap_err_before, 1)} → ${fmt(fields.overlap_err_after, 1)}`
      + ` · seams (${fmt(fields.seam_edges)} edges) |Δ| ${fmt(fields.seam_err_before, 1)} → gains ${fmt(fields.seam_err_gains, 1)}`
      + ` → levelled ${fmt(fields.seam_err_after, 1)}`);
  }
  if (fields.accuracy_mm !== undefined) {
    lines.push(`accuracy: median |model − LiDAR| ${fmt(fields.accuracy_mm, 1)} mm over ${fmt(fields.accuracy_px)} pixels of ${fmt(fields.accuracy_frames)} depth frames`);
  }
  return lines;
}

function table(rows, columns) {
  const widths = columns.map(([title, get]) => Math.max(title.length, ...rows.map((r) => String(get(r)).length)));
  const line = (cells) => cells.map((cell, i) => String(cell).padStart(widths[i])).join('  ').trimEnd();
  return [line(columns.map(([title]) => title)), ...rows.map((r) => line(columns.map(([, get]) => get(r))))];
}

const TICK_COLUMNS = [
  ['t', (f) => fmt(f.t, 0)],
  ['track', (f) => (f.tracking === 'normal' ? 'ok' : `${f.tracking || '?'}${f.reason ? `/${f.reason}` : ''}`)],
  ['fuse', (f) => fmt(f.fuse_hz, 1)],
  ['prev', (f) => fmt(f.preview_hz, 1)],
  ['blocks', (f) => `${fmt(f.blocks)}/${fmt(f.block_cap)}`],
  ['drop', (f) => fmt(f.dropped)],
  ['tri', (f) => `${fmt(f.tri)}/${fmt(f.tri_cap)}`],
  ['tri%', (f) => (f.tri_cap > 0 ? `${Math.round((100 * f.tri) / f.tri_cap)}` : '-')],
  ['want', (f) => fmt(f.tri_wanted)],
  // The live mesh's stride: cells that many voxels a side (1 = every voxel).
  ['step', (f) => fmt(f.tri_stride)],
  ['frames', (f) => fmt(f.frames)],
  ['kf', (f) => fmt(f.keyframes)],
  ['jumps', (f) => fmt(f.jumps)],
  // Fusion held after pose jumps: holds so far / seconds in all, '*' while holding ('-' in older journals).
  ['hold', (f) => (f.holds ? `${fmt(f.holds)}/${fmt(f.hold_s, 1)}s${f.holding ? '*' : ''}` : '-')],
  ['therm', (f) => f.thermal || '-'],
  ['mem', (f) => fmt(f.mem_mb)],
  ['dist', (f) => fmt(f.dist_m, 1)],
  // Camera frames reaching the pipeline (ARKit's rate, 60 when it keeps up), and frames dropped since
  // the start because fusion was still busy ('-' in older journals).
  ['ar', (f) => fmt(f.ar_hz, 0)],
  ['skip', (f) => fmt(f.skipped)],
  // ARKit's classified mesh, internal builds (spike S-AI-3): faces of its live anchors.
  ['mesh', (f) => fmt(f.mesh_faces)],
  ['', (f) => [f.paused ? 'paused' : '', f.raw_write_failed ? 'raw!' : ''].filter(Boolean).join(' ')],
];

function format(report, options = {}) {
  const lines = [];
  const say = (text = '') => lines.push(text);
  const header = (report.document && report.document.header) ||
    ((report.sessions.at(-1) || { records: [] }).records.find((r) => r.event === 'session_start') || {}).fields || {};

  say(`Lidarka report: ${report.root}`);
  if (report.document) say(`made ${report.document.created} (format ${report.document.format})`);
  say(`app ${header.app_version || '?'} (${header.build || '?'}) · commit ${header.commit || '?'} · internal ${fmt(header.internal)}`);
  say(`device ${header.device || '?'} · iOS ${header.ios || '?'} · locale ${header.locale || '?'} · thermal ${header.thermal || '?'} · low power ${fmt(header.low_power)}`);
  const gb = (bytes) => (typeof bytes === 'number' ? `${(bytes / 1e9).toFixed(1)} GB` : '?');
  say(`memory ${gb(header.memory_bytes)} · free disk ${gb(header.free_disk_bytes)}`);
  if (report.document && report.document.skipped && report.document.skipped.length) {
    say(`left out of the ZIP (size caps): ${report.document.skipped.length} file(s)`);
  }

  say();
  say(`== Sessions (${report.sessions.length}) ==`);
  for (const session of report.sessions) {
    const start = session.records.find((r) => r.event === 'session_start');
    const f = (start && start.fields) || {};
    const by = (level) => session.records.filter((r) => r.level === level).length;
    say(`${session.name}  ${start ? start.time : '?'}  launch ${fmt(f.launch)}  app ${f.app_version || '?'} (${f.build || '?'}) ${f.commit || ''}  records ${session.records.length}  warnings ${by('warning')}  errors ${by('error')}  faults ${by('fault')}`);
  }

  say();
  say('== Warnings and errors (UTC) ==');
  const problems = [];
  for (const session of report.sessions) {
    for (const record of session.records) {
      if (LEVELS.indexOf(record.level) >= LEVELS.indexOf('warning')) problems.push({ session: session.name, record });
    }
  }
  if (!problems.length) say('none');
  const shown = options.all ? problems : problems.slice(-TIMELINE_LIMIT);
  if (shown.length < problems.length) say(`… ${problems.length - shown.length} earlier line(s); --all prints them`);
  let lastSession = null;
  for (const { session, record } of shown) {
    if (session !== lastSession) say(`-- ${session}`);
    lastSession = session;
    const message = record.message ? ` ${record.message}` : '';
    say(`${clock(record.time)} +${fmt(record.uptime, 1)}s ${record.level.toUpperCase().padEnd(7)} ${record.category}/${record.event}${message} ${fieldsText(record.fields)}`.trimEnd());
  }

  const recordings = captures(report.sessions);
  say();
  say(`== Quick LiDAR captures (${recordings.length}) ==`);
  recordings.forEach((capture, index) => {
    say(`-- capture ${index + 1} (${capture.session})${capture.start ? ` started ${capture.start.time}` : ''}`);
    if (capture.start) say(`start: ${fieldsText(capture.start.fields)}`);
    if (capture.ticks.length) {
      for (const row of table(capture.ticks.map((t) => t.fields || {}), TICK_COLUMNS)) say(row);
    } else {
      say('no telemetry');
    }
    if (capture.memoryStop) say(`memory stop: ${fieldsText(capture.memoryStop.fields)}`);
    if (capture.summary) say(`summary: ${fieldsText(capture.summary.fields)}`);
    if (capture.sceneMesh) say(`scene mesh: ${capture.sceneMesh.event === 'ql_scene_mesh' ? '' : 'FAILED '}${fieldsText(capture.sceneMesh.fields)}`);
    if (capture.finalize) say(`finalize: ${fieldsText(capture.finalize.fields)}`);
    const mirrors = mirrorsText(capture.finalize && capture.finalize.fields);
    if (mirrors) say(mirrors);
    const extraction = extractionText(capture.finalize && capture.finalize.fields);
    if (extraction) say(extraction);
    for (const text of textureText(capture.finalize && capture.finalize.fields) || []) say(text);
  });

  // «Обробити знову» for LiDAR: the same finalize from the raw data.
  const reprocessed = report.sessions.flatMap((session) => session.records.filter((r) => r.event === 'lidar_replay_finalize'));
  if (reprocessed.length) {
    say();
    say(`== LiDAR reprocess (${reprocessed.length}) ==`);
    for (const record of reprocessed) {
      say(`${clock(record.time)} finalize: ${fieldsText(record.fields)}`);
      const mirrors = mirrorsText(record.fields);
      if (mirrors) say(mirrors);
      const extraction = extractionText(record.fields);
      if (extraction) say(extraction);
      if ((record.fields || {}).held_frames > 0) say(`held after pose jumps: ${fmt(record.fields.held_frames)} recorded frame(s) left out`);
      for (const text of textureText(record.fields) || []) say(text);
    }
  }

  // The AI cleanup lab: its journal events, and the runs saved with the scan's raw data.
  const labEvents = report.sessions.flatMap((session) => session.records.filter((r) => r.category === 'ai'));
  if (labEvents.length || report.aiLab.length) {
    say();
    say(`== AI cleanup lab (${report.aiLab.length} run(s) saved, ${labEvents.length} journal event(s)) ==`);
    for (const record of labEvents) say(`${clock(record.time)} ${record.event}: ${fieldsText(record.fields)}`);
    for (const { name, run } of report.aiLab) {
      for (const text of aiLabText(name, run)) say(text);
    }
    if (report.aiLab.length) {
      const relative = path.relative(REPO, report.root);
      const inRepo = relative && !relative.startsWith('..') && !path.isAbsolute(relative);
      const last = report.aiLab[report.aiLab.length - 1].name;
      say(`replay on Linux: scripts/diag/ai-lab.sh ${inRepo ? relative : report.root} ${last}`);
    } else if (labEvents.some((r) => r.event === 'ai_lab_run' || r.event === 'ai_space_run')) {
      say('no run saved in this report: send it again with «Додати сирі дані скану» for the scan the lab ran on');
    }
  }

  say();
  say('== Anomalies ==');
  const found = anomalies(report, recordings);
  const mk = metricKitSummary(report.metricKit);
  if (mk.crashes.length) found.push(`${mk.crashes.length} crash(es) from MetricKit`);
  if (mk.hangs.length) found.push(`${mk.hangs.length} hang(s) from MetricKit`);
  if (!found.length) say('none');
  for (const text of found) say(`- ${text}`);

  say();
  say(`== MetricKit (${report.metricKit.length - mk.metrics} diagnostic, ${mk.metrics} metric payload(s)) ==`);
  for (const crash of mk.crashes) {
    say(`crash (${crash.file}): ${[crash.exception, crash.signal].filter(Boolean).join(' / ') || '?'} · app ${crash.app || '?'} · ${crash.os || '?'}`);
    if (crash.reason) say(`  reason: ${crash.reason}`);
    for (const frame of crash.frames) say(`  ${frame}`);
  }
  for (const hang of mk.hangs) {
    say(`hang (${hang.file}): ${hang.duration || '?'} · app ${hang.app || '?'}`);
    for (const frame of hang.frames) say(`  ${frame}`);
  }
  for (const text of mk.other) say(text);
  if (!mk.crashes.length && !mk.hangs.length && !mk.other.length) say('no crashes or hangs');

  if (report.hasCapture) {
    say();
    say('== Raw scan ==');
    const scan = readJSON(path.join(report.root, 'scan', 'scan.json')) || {};
    say(`scan ${scan.id || '?'} (${scan.mode || '?'}): the capture is in ${path.join(report.root, 'scan', 'capture')}`);
    const relative = path.relative(REPO, report.root);
    const inRepo = relative && !relative.startsWith('..') && !path.isAbsolute(relative);
    say(`replay on Linux: scripts/diag/replay.sh ${inRepo ? relative : report.root}`);
  }
  return lines.join('\n');
}

// MARK: - CLI

function reportName(zipPath) {
  return path.basename(zipPath).replace(/\.zip$/i, '').replace(/[^A-Za-z0-9._-]/g, '_') || 'report';
}

function main(argv) {
  const args = argv.slice(2);
  const usage = 'usage: node scripts/diag/report.cjs <report.zip | folder> [--out <dir>] [--all]';
  let input = null;
  let out = path.join(REPO, 'reports');
  let all = false;
  for (let i = 0; i < args.length; i += 1) {
    if (args[i] === '--out' && args[i + 1]) out = path.resolve(args[(i += 1)]);
    else if (args[i] === '--all') all = true;
    else if (args[i] === '-h' || args[i] === '--help') {
      console.log(usage);
      return 0;
    } else if (!input && !args[i].startsWith('--')) input = args[i];
    else {
      console.error(usage);
      return 2;
    }
  }
  if (!input) {
    console.error(usage);
    return 2;
  }
  try {
    let folder = path.resolve(input);
    if (fs.statSync(folder).isFile()) {
      const target = path.join(out, reportName(folder));
      const names = unpack(folder, target);
      console.log(`unpacked ${names.length} file(s) into ${target}`);
      folder = target;
    }
    console.log(format(load(reportRoot(folder)), { all }));
    return 0;
  } catch (error) {
    console.error(`report: ${error.message}`);
    return 1;
  }
}

if (require.main === module) process.exitCode = main(process.argv);

module.exports = {
  crc32, safeName, unpack, reportRoot, parseLines, normalize, load, captures, anomalies, metricKitSummary, topFrames,
  exceptionName, signalName, mirrorsText, extractionText, textureText, unseenShare, aiLabRuns, aiLabText, spaceLabText, format,
  reportName, main,
};
