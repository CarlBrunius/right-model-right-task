// The relay's send gate scanner (llm-relay Stage 2, Task 6): decides whether files may leave the machine for Claude.
// It reuses the opencode data guard's own identifier shapes (guard/oc_data_guard.js, imported read-only).
//
//   node gate_scan.mjs tree <dir> --manifest-out <tsv> --session-dir <d>... [--policy f] [--allow f]
//   node gate_scan.mjs tree <dir> --changed-only --manifest <tsv> [--unscannable-is-hit] --session-dir <d>... [...]
//   node gate_scan.mjs files --session-dir <d>... [--manifest <tsv>] [--diff <DIFF.txt>] [--policy f] [--allow f]
//                      [--] <file>...
// (--trusted-session-dir <d> may stand for or join --session-dir: its shape names are printed, see displayNames().)
//
// stdout is one JSON line {"status": "pass"|"hit"|"error", "hits": [{"file", "shape", ...}], "unscannable": n,
// "error": "..."} (files mode adds "files": [{"file", "sha"}], the sha of the bytes that were scanned); exit 0 pass,
// 1 hit, 2 error. Matched text is never printed: a hit names the file and the shape only. A hit that names a scanned
// file also carries "sha" (the sha256 of the bytes scanned) and "lf_sha" (those bytes with every CRLF turned into LF;
// equal to "sha" when there is none) so the relay can keep them for the run (option A); a diff-section hit carries
// only "sha" (the section's file's base-manifest sha, when the file is in the manifest), and the preamble hit neither.
// A path is printed as the hit's file even when the path itself is what matched (ruling T6.4); the relay logs it to
// logs/gate_hits.tsv only.
//
// Shape names and error texts can come from a file Qwen writes (the review tree's doc/identifiers.tsv), so (ruling
// I1, final fix A7) stdout carries a shape's name only when its source is trusted and it is a plain short name that no
// shape matches (else `withheld`), and
// an error only as one of the fixed messages in ERR; the detail (the guard's own message, paths) goes to stderr,
// which the relay keeps in a local log.
//
// Fails closed: an unreadable policy, file or manifest, a bad option or any exception is status "error".
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadConfig, scan, vouched, isContainer, isUnscannable, ALLOW_FILE } from '../../guard/oc_data_guard.js';

const DEFAULT_POLICY = path.join(os.homedir(), '.claude', 'llm-egress-policy.json');
const EXIT = { pass: 0, hit: 1, error: 2 };

// The only error texts stdout ever carries (ruling I1).
const ERR = {
  args: 'bad arguments',
  policy: 'policy failed to load',
  shapes: 'shapes failed to load',
  allow: 'allow list failed to load',
  file: 'file unreadable',
  manifest: 'manifest unreadable or malformed',
  manifestOut: 'manifest could not be written',
  tree: 'tree holds a link, an unlistable folder or a path with a line break',
  diff: 'diff holds a section header other than diff --git',
  internal: 'internal error',
};

// `message` is one of ERR (stdout); `detail` goes to stderr only.
class GateError extends Error {
  constructor(message, detail = '') {
    super(message);
    this.detail = detail;
  }
}

// Notebooks are unscannable here (not in the guard): an output cell can hold a base64 image, which reads as text.
const GATE_UNSCANNABLE_EXT = ['.ipynb'];

// --- scanning -------------------------------------------------------------------------------------------------------
// A text is scanned whole and line by line, with every line ending (CRLF, CR, LF) removed (ruling T6.2): a shape
// anchored at a line end ("...$") then matches on a CRLF line too. Returns the index of the first matching shape, or
// -1. The guard's scan() runs on one shape at a time so that the index is known.
function shapeIndex(text, shapes) {
  if (typeof text !== 'string' || !text) return -1;
  const lines = text.split(/\r\n|\r|\n/);
  const first = (t) => shapes.findIndex(s => scan(t, [s]));
  const whole = first(lines.join('\n'));
  if (whole >= 0) return whole;
  for (const line of lines) {
    const i = first(line);
    if (i >= 0) return i;
  }
  return -1;
}

// The printed name of each shape (ruling I1, final fix A7): its own name only when it comes from a trusted source (the
// policy's governed projects, the built-in personnummer check, or a --trusted-session-dir: the source repository's
// doc/identifiers.tsv), is 1-40 of [A-Za-z0-9_.-] and no loaded shape matches the name itself; every other name prints
// as the fixed label `withheld` (a name from the review tree, which Qwen writes, can carry anything, and an index would
// be a channel Qwen can steer).
const SAFE_NAME = /^[A-Za-z0-9_.-]{1,40}$/;
const WITHHELD_NAME = 'withheld';
function displayNames(shapes, trusted) {
  return shapes.map((s) => (typeof s.name === 'string' && trusted.has(s.name) && SAFE_NAME.test(s.name) &&
    shapeIndex(s.name, shapes) < 0 ? s.name : WITHHELD_NAME));
}

// The printed name of the first shape `text` matches, or null.
function textHit(text, ctx) {
  const i = shapeIndex(text, ctx.shapes);
  return i < 0 ? null : ctx.names[i];
}

const sha256 = (buf) => crypto.createHash('sha256').update(buf).digest('hex');

// The bytes with every CRLF (0d 0a) turned into LF; the same bytes when there is no CRLF. Byte-wise, so a buffer
// that is not valid UTF-8 is not mangled.
const lfBytes = (buf) => {
  if (!buf.includes(13)) return buf;
  const out = [];
  for (let i = 0; i < buf.length; i++) {
    if (buf[i] === 13 && i + 1 < buf.length && buf[i + 1] === 10) { out.push(10); i++; }
    else out.push(buf[i]);
  }
  return Buffer.from(out);
};
const lfSha256 = (buf) => sha256(lfBytes(buf));

function readBytes(file, what, err = ERR.file) {
  try {
    if (!fs.statSync(file).isFile()) throw new Error('not a file');
    return fs.readFileSync(file);
  } catch (e) {
    throw new GateError(err, `cannot read ${what} ${file}: ${e.message}`);
  }
}

// The shapes for these session dirs. loadConfig() leaves out the personnummer check as soon as ANY session dir is in
// a governed project, and the review tree is a session dir whose sync.conf and doc/identifiers.tsv Qwen can write.
// So each dir is loaded on its own and the shapes are united: a planted sync.conf cannot switch the check off. The
// trusted dirs are loaded first. `trusted` holds the names whose source is trusted (A7): the shapes of the policy alone
// (its governed projects and the personnummer floor) and of each trusted dir; a name from any other dir is not in it.
function loadShapes(policy, trustedDirs, sessionDirs) {
  const shapes = [];
  const trusted = new Set();
  let denyExt = null;
  const load = (dirs, isTrusted) => {
    const cfg = loadConfig(policy, dirs);
    if (cfg.error) {
      throw new GateError(cfg.error.startsWith('cannot read egress policy') ? ERR.policy : ERR.shapes, cfg.error);
    }
    if (isTrusted) for (const s of cfg.shapes) trusted.add(s.name);
    return cfg;
  };
  load([], true);
  for (const [d, isTrusted] of [...trustedDirs.map(d => [d, true]), ...sessionDirs.map(d => [d, false])]) {
    let isDir = false;
    try { isDir = fs.statSync(d).isDirectory(); } catch { /* reported below */ }
    if (!isDir) throw new GateError(ERR.args, `session dir is not a folder: ${d}`);
    const cfg = load([d], isTrusted);
    shapes.push(...cfg.shapes);
    denyExt = cfg.denyExt;
  }
  return { shapes, denyExt, trusted };
}

// One file: its path (as `label`) is always scanned; then a vouched sha skips the content, a raw data container is a
// hit, an unscannable file (binary extension, a notebook or a NUL byte) is a hit or only counted, and anything else
// is scanned as text. `buf` is the one read of the file: the sha and the scan see the same bytes.
function checkFile(file, label, buf, ctx, unscannableIsHit) {
  const pathHit = textHit(label, ctx);
  if (pathHit) return { hit: pathHit };
  if (ctx.allow.shas.has(sha256(buf))) return {};
  if (isContainer(file, ctx.denyExt)) return { hit: 'container' };
  if (isUnscannable(file) || GATE_UNSCANNABLE_EXT.includes(path.extname(file).toLowerCase()) || buf.includes(0)) {
    return unscannableIsHit ? { hit: 'unscannable' } : { unscannable: true };
  }
  const hit = textHit(buf.toString('utf8'), ctx);
  return hit ? { hit } : {};
}

// --- base manifest --------------------------------------------------------------------------------------------------
// `path<TAB>sha256` per line, paths relative with '/' separators (ruling T6.2). Any malformed line is an error.
function readManifest(file) {
  const text = readBytes(file, 'the base manifest', ERR.manifest).toString('utf8');
  const m = new Map();
  text.split('\n').forEach((raw, i) => {
    const line = raw.replace(/\r$/, '');
    if (!line) return;
    const f = line.split('\t');
    if (f.length !== 2 || !f[0] || !/^[0-9a-f]{64}$/.test(f[1]) || m.has(f[0])) {
      throw new GateError(ERR.manifest, `base manifest line ${i + 1} is malformed or repeats a path`);
    }
    m.set(f[0], f[1]);
  });
  return m;
}

// --- tree mode ------------------------------------------------------------------------------------------------------
// Every regular file under `root` as a relative '/' path. The top-level .git (the review repo's own) is skipped, and
// node_modules at any depth when `skipModules`. Anything that is neither a file nor a folder (a link, a junction) is
// an error: the gate does not follow it, and the reviewer could.
function walk(root, skipModules) {
  const out = [];
  const visit = (dir, rel) => {
    let entries;
    try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch (e) {
      throw new GateError(ERR.tree, `cannot list ${dir}: ${e.message}`);
    }
    for (const e of entries) {
      const r = rel ? `${rel}/${e.name}` : e.name;
      if (/[\t\r\n]/.test(r)) throw new GateError(ERR.tree, `a path holds a tab or line break: ${JSON.stringify(r)}`);
      if (e.isDirectory()) {
        if (!rel && e.name.toLowerCase() === '.git') continue;
        if (skipModules && e.name.toLowerCase() === 'node_modules') continue;
        visit(path.join(dir, e.name), r);
      } else if (e.isFile()) {
        out.push(r);
      } else {
        throw new GateError(ERR.tree, `not a plain file or folder: ${r}`);
      }
    }
  };
  visit(root, '');
  return out.sort();
}

function treeMode(o, ctx) {
  const root = o.positional[0];
  const changedOnly = o.flags.has('--changed-only');
  const base = changedOnly ? readManifest(o['--manifest']) : null;
  const hits = [];
  let unscannable = 0;
  const lines = [];
  for (const rel of walk(root, !changedOnly)) {
    const file = path.join(root, ...rel.split('/'));
    const buf = readBytes(file, 'file');
    const sha = sha256(buf);
    lines.push(`${rel}\t${sha}\n`);
    if (base && base.get(rel) === sha) continue;            // unchanged since base: scanned by the base gate
    const r = checkFile(file, rel, buf, ctx, o.flags.has('--unscannable-is-hit'));
    if (r.hit) hits.push({ file: rel, shape: r.hit, sha, lf_sha: lfSha256(buf) });
    if (r.unscannable) unscannable += 1;
  }
  if (o['--manifest-out']) {
    const out = o['--manifest-out'];
    const tmp = `${out}.tmp-${process.pid}`;
    try {
      fs.writeFileSync(tmp, lines.join(''));
      fs.renameSync(tmp, out);
    } catch (e) {
      try { fs.rmSync(tmp, { force: true }); } catch { /* nothing more to do */ }
      throw new GateError(ERR.manifestOut, `cannot write the manifest ${out}: ${e.message}`);
    }
  }
  return { hits, unscannable };
}

// --- diff ----------------------------------------------------------------------------------------------------------
// git's C-style quoting ("a/x\ty", octal bytes \ooo): the unquoted string, or null when it is not well formed.
// An unquoted name is returned as it is.
const ESCAPES = { a: 7, b: 8, f: 12, n: 10, r: 13, t: 9, v: 11, '\\': 92, '"': 34 };
function unquoteGit(s) {
  if (!s.startsWith('"')) return s;
  if (s.length < 2 || !s.endsWith('"')) return null;
  const ch = Array.from(s.slice(1, -1));
  const bytes = [];
  for (let i = 0; i < ch.length; i++) {
    if (ch[i] === '"') return null;
    if (ch[i] !== '\\') { bytes.push(...Buffer.from(ch[i], 'utf8')); continue; }
    const n = ch[++i];
    if (n !== undefined && Object.hasOwn(ESCAPES, n)) { bytes.push(ESCAPES[n]); continue; }
    const oct = ch.slice(i, i + 3).join('');
    if (/^[0-3][0-7]{2}$/.test(oct)) { bytes.push(parseInt(oct, 8)); i += 2; continue; }
    return null;
  }
  return Buffer.from(bytes).toString('utf8');
}

// The name on a ---/+++ line as git wrote it (still quoted). git appends a tab after a name holding a space; an
// unquoted name never ends in a tab (a tab forces quoting), so one trailing tab is always git's.
const headerName = (line) => line.slice(4).replace(/\t$/, '');

// Vouched at base (decision 15, ruling T6.2): X comes from the `--- a/X` line, unquoted. The section must be the
// plain a/ b/ form git writes for a modified or deleted file (`+++ b/X` or /dev/null) and its `diff --git` line must
// be exactly `diff --git <a-name> <b-name>`, so neither a content line nor an odd header can name another file. X
// must be in the base manifest with a sha the allow list holds.
function vouchedAtBase(sec, manifest, allow) {
  if (!manifest || sec.anomaly || sec.rawA === undefined || sec.rawB === undefined || sec.rawA === '/dev/null') return false;
  const a = unquoteGit(sec.rawA);
  if (a === null || !a.startsWith('a/')) return false;
  const x = a.slice(2);
  let rawB = sec.rawB;
  if (rawB === '/dev/null') {
    rawB = sec.rawA.startsWith('"') ? `"b/${sec.rawA.slice(3)}` : `b/${sec.rawA.slice(2)}`;
  } else if (unquoteGit(rawB) !== `b/${x}`) {
    return false;
  }
  if (sec.header !== `diff --git ${sec.rawA} ${rawB}`) return false;
  const baseSha = manifest.get(x);
  return Boolean(baseSha) && allow.shas.has(baseSha);
}

function sectionLabel(sec) {
  for (const raw of [sec.rawB, sec.rawA]) {
    if (raw === undefined || raw === '/dev/null') continue;
    const u = unquoteGit(raw);
    if (u !== null) return /^[ab]\//.test(u) ? u.slice(2) : u;
  }
  return sec.header.slice('diff --git '.length);
}

// The diff algorithm (decision 15, spec 6.5). Lines are split on LF and lose a trailing CR. Lines before the first
// `diff --git` (BASE line, log line, stat) are scanned as text. In each section the header lines (everything before
// the first @@, `Binary files ... differ` included) are always scanned, and so are @@ lines (their function context
// is file text), `\ No newline` lines and any line that is not a content line. Content lines (after the first @@:
// ' ', '+', '-') are all scanned, without their marker, unless the file is vouched at base: then only the '+' lines.
// A line starting `diff ` that is not `diff --git ` (a combined diff, `diff --cc`) makes the whole diff an error
// (M4): its sections would otherwise merge into the one before.
function scanDiff(text, manifest, ctx) {
  const lines = text.split('\n').map(l => l.replace(/\r$/, ''));
  if (lines.length && lines[lines.length - 1] === '') lines.pop();
  const preamble = [];
  const sections = [];
  let sec = null;
  for (const line of lines) {
    if (line.startsWith('diff --git ')) {
      sec = { header: line, always: [line], content: [], inHunk: false, anomaly: false };
      sections.push(sec);
      continue;
    }
    if (line.startsWith('diff ')) throw new GateError(ERR.diff, 'a section header other than diff --git');
    if (!sec) { preamble.push(line); continue; }
    if (line.startsWith('@@')) { sec.inHunk = true; sec.always.push(line); continue; }
    if (!sec.inHunk) {
      sec.always.push(line);
      for (const [prefix, key] of [['--- ', 'rawA'], ['+++ ', 'rawB']]) {
        if (!line.startsWith(prefix)) continue;
        if (sec[key] !== undefined) sec.anomaly = true;
        sec[key] = headerName(line);
      }
      continue;
    }
    const mark = line[0];
    if (mark === '+' || mark === '-' || mark === ' ') sec.content.push({ added: mark === '+', text: line.slice(1) });
    else sec.always.push(line);
  }

  const hits = [];
  const pre = textHit(preamble.join('\n'), ctx);
  if (pre) hits.push({ section: '(BASE line, log and stat)', shape: pre });   // the preamble carries no sha
  for (const s of sections) {
    const onlyAdded = vouchedAtBase(s, manifest, ctx.allow);
    const content = s.content.filter(c => !onlyAdded || c.added).map(c => c.text);
    const h = textHit(s.always.join('\n'), ctx) || textHit(content.join('\n'), ctx);
    if (h) {
      // The section's file as the base knew it (the unquoted a/ path): when it is in the manifest the hit carries
      // its base-manifest sha (option A); a new file (--- /dev/null) is not, and neither is lf_sha (diff-section
      // hits carry "sha" only).
      const u = s.rawA !== undefined && s.rawA !== '/dev/null' ? unquoteGit(s.rawA) : null;
      const x = u !== null && u.startsWith('a/') ? u.slice(2) : null;
      const baseSha = x !== null && manifest && manifest.has(x) ? manifest.get(x) : null;
      hits.push({ section: sectionLabel(s), shape: h, ...(baseSha ? { sha: baseSha } : {}) });
    }
  }
  return hits;
}

function filesMode(o, ctx) {
  const hits = [];
  const files = [];
  const manifest = o['--manifest'] ? readManifest(o['--manifest']) : null;
  for (const file of o.positional) {
    const buf = readBytes(file, 'packet file');
    const sha = sha256(buf);
    files.push({ file, sha });
    const r = checkFile(file, path.basename(file), buf, ctx, true);
    if (r.hit) hits.push({ file, shape: r.hit, sha, lf_sha: lfSha256(buf) });
  }
  if (o['--diff']) {
    const diff = o['--diff'];
    const buf = readBytes(diff, 'diff file');
    const sha = sha256(buf);
    files.push({ file: diff, sha });
    const nameHit = textHit(path.basename(diff), ctx);
    if (nameHit) hits.push({ file: diff, shape: nameHit, sha, lf_sha: lfSha256(buf) });
    for (const h of scanDiff(buf.toString('utf8'), manifest, ctx)) {
      hits.push({ file: `${diff} > ${h.section}`, shape: h.shape, ...(h.sha ? { sha: h.sha } : {}) });
    }
  }
  return { hits, unscannable: 0, files };
}

// --- command line ---------------------------------------------------------------------------------------------------
// --session-dir: a folder whose shapes are scanned for and whose shape names print as `withheld`; --trusted-session-dir:
// the same, with its shape names printed (the source repository; A7).
const VALUE_OPTS = new Set(['--manifest-out', '--manifest', '--session-dir', '--trusted-session-dir', '--diff', '--policy', '--allow']);
const FLAG_OPTS = new Set(['--changed-only', '--unscannable-is-hit']);
const MODE_OPTS = {
  tree: new Set(['--manifest-out', '--manifest', '--session-dir', '--trusted-session-dir', '--policy', '--allow', '--changed-only',
    '--unscannable-is-hit']),
  files: new Set(['--manifest', '--session-dir', '--trusted-session-dir', '--diff', '--policy', '--allow']),
};

function parseArgs(argv) {
  const bad = (detail) => new GateError(ERR.args, detail);
  const [mode, ...rest] = argv;
  if (!Object.hasOwn(MODE_OPTS, mode ?? '')) throw bad('the first argument must be tree or files');
  const o = { mode, sessionDirs: [], trustedDirs: [], positional: [], flags: new Set() };
  for (let i = 0; i < rest.length; i++) {
    const a = rest[i];
    if (a === '--') { o.positional.push(...rest.slice(i + 1)); break; }
    if (a.startsWith('--') && !MODE_OPTS[mode].has(a)) throw bad(`unknown option for ${mode} mode: ${a}`);
    if (VALUE_OPTS.has(a)) {
      if (i + 1 >= rest.length) throw bad(`${a} needs a value`);
      const v = rest[++i];
      if (a === '--session-dir') o.sessionDirs.push(v);
      else if (a === '--trusted-session-dir') o.trustedDirs.push(v);
      else if (o[a] !== undefined) throw bad(`${a} is given twice`);
      else o[a] = v;
    } else if (FLAG_OPTS.has(a)) {
      o.flags.add(a);
    } else {
      o.positional.push(a);
    }
  }
  if (!o.sessionDirs.length && !o.trustedDirs.length) throw bad('at least one --session-dir or --trusted-session-dir is required');
  if (mode === 'tree') {
    if (o.positional.length !== 1) throw bad('tree mode takes exactly one folder');
    const changedOnly = o.flags.has('--changed-only');
    if (changedOnly && !o['--manifest']) throw bad('--changed-only needs --manifest');
    if (!changedOnly && (o['--manifest'] || o.flags.has('--unscannable-is-hit'))) {
      throw bad('--manifest and --unscannable-is-hit go with --changed-only');
    }
    if (!changedOnly && !o['--manifest-out']) throw bad('tree mode needs --manifest-out (or --changed-only)');
    let isDir = false;
    try { isDir = fs.statSync(o.positional[0]).isDirectory(); } catch { /* reported below */ }
    if (!isDir) throw bad(`not a folder: ${o.positional[0]}`);
  } else if (!o.positional.length && !o['--diff']) {
    throw bad('files mode needs at least one file or --diff');
  }
  return o;
}

export function run(argv) {
  const o = parseArgs(argv);
  const { shapes, denyExt, trusted } = loadShapes(o['--policy'] ?? DEFAULT_POLICY, o.trustedDirs, o.sessionDirs);
  let allow;
  try { allow = vouched(o['--allow'] ?? ALLOW_FILE); } catch (e) { throw new GateError(ERR.allow, e.message); }
  const ctx = { shapes, names: displayNames(shapes, trusted), denyExt, allow };
  const r = o.mode === 'tree' ? treeMode(o, ctx) : filesMode(o, ctx);
  return { status: r.hits.length ? 'hit' : 'pass', ...r, error: '' };
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  let result;
  try {
    result = run(process.argv.slice(2));
  } catch (e) {
    // stdout: only a fixed message. stderr (a local log): the detail, or a foreign exception's stack.
    const gate = e instanceof GateError;
    process.stderr.write(`${gate ? `${e.message}: ${e.detail}` : String(e?.stack ?? e)}\n`);
    result = { status: 'error', hits: [], unscannable: 0, error: gate ? e.message : ERR.internal };
  }
  process.stdout.write(`${JSON.stringify(result)}\n`);
  process.exitCode = EXIT[result.status];
}
