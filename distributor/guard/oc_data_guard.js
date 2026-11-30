// Data guard for everyday opencode use (opencode plugin), written 2026-10-24 at Carl's request.
//
// PURPOSE: keep GDPR personal data out of OpenLLM prompts, and nothing else. Unpublished results may go to OpenLLM
// (Carl, 2026-10-22), so unlike ~/.claude/hooks/llm-egress-guard.js this guard does NOT block folders such as
// results/ or results_sensitive/. It checks what a tool RETURNED: if a tool's output contains a participant
// identifier, the output is replaced before the model sees it. That also catches data printed by a script
// (`Rscript -e 'head(pheno)'`), which a path rule cannot see.
//
// WHAT COUNTS AS AN IDENTIFIER: the M1 shapes in doc/identifiers.tsv of every governed project (the same facts the
// Claude guard reads, from ~/.claude/llm-egress-policy.json, read-only), applied in every folder, plus Swedish
// personnummer with a valid check digit. Raw data containers (the policy's deny_extensions), PDFs, images and other
// binary files cannot be scanned as text, so the read tool may not open them directly.
//
// NOT CAUGHT: participant-level rows without a recognisable ID, small cells in aggregates, and anything Carl types
// or pastes into opencode himself.
//
// FAILS CLOSED: an unreadable policy, a missing governed project or identifiers.tsv, a shape that will not compile,
// or any exception blocks every tool output until fixed. The log records the tool and the reason, never the token.
//
// VOUCHING (2026-10-24): Carl types `/vouch <file>` in opencode and confirms a Windows dialog
// (oc_data_guard_vouch.mjs). The file's path and sha256 go into the allow list, and the read tool may then open that
// file, binaries included, skipping the scan, also after it is regenerated (see isVouched). Tools may not touch the
// allow list or run the vouch script, so Qwen cannot vouch for itself (a text match; the dialog is the real gate).
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export const POLICY_FILE = path.join(os.homedir(), '.claude', 'llm-egress-policy.json');
// Local state lives outside the repo (2026-10-29): the log and the allow list record file paths.
const STATE_DIR = path.join(os.homedir(), 'AppData', 'Local', 'llm-relay', 'guard');
export const LOG_FILE = path.join(STATE_DIR, 'oc_data_guard.log');
export const ALLOW_FILE = path.join(STATE_DIR, 'oc_data_guard_allow.tsv');
export const BLOCK_PREFIX = 'Blocked by data guard:';

// --- allow list (vouched files) ------------------------------------------------------------------------------------
const key = (p) => (process.platform === 'win32' ? p.toLowerCase() : p);
export const sha256File = (f) => crypto.createHash('sha256').update(fs.readFileSync(f)).digest('hex');

// A vouch covers the PATH and the CONTENT (Carl 2026-10-24: never ask twice for the same file). The vouched path stays
// vouched when the file is regenerated with new content, and the vouched content stays vouched when it is renamed or
// copied. Accepted risk (Carl's decision): a vouched file later regenerated WITH participant IDs reaches the model
// through the read tool unscanned. Shell output of the same file is still scanned.
export function vouched(allowFile) {
  const out = { shas: new Set(), paths: new Set() };
  if (!allowFile || !fs.existsSync(allowFile)) return out;
  for (const line of fs.readFileSync(allowFile, 'utf8').split(/\r?\n/).slice(1)) {
    const [sha, p] = line.split('\t');
    if (sha) out.shas.add(sha);
    if (p) out.paths.add(key(path.resolve(p)));
  }
  return out;
}

export function isVouched(file, allowFile, directory) {
  if (typeof file !== 'string') return false;
  const v = vouched(allowFile);
  const abs = path.resolve(directory ?? process.cwd(), file);
  if (!fs.existsSync(abs) || !fs.statSync(abs).isFile()) return false;
  return v.paths.has(key(abs)) || (v.shas.size > 0 && v.shas.has(sha256File(abs)));
}

// --- identifier shapes -------------------------------------------------------------------------------------------
// Same grammar as readIdentifiers() in llm-egress-guard.js, so the two guards read the file identically.
function readIdentifiers(root) {
  const f = path.join(root, 'doc', 'identifiers.tsv');
  if (!fs.existsSync(f)) return { error: `${f} is absent (M1 unconfigured)` };
  const lines = fs.readFileSync(f, 'utf8').split(/\r?\n/)
    .filter(s => s.trim() && !s.trim().startsWith('#'));
  if (!lines.length) return { shapes: [] };
  const cols = lines[0].split('\t');
  if (cols[0] !== 'name' || cols[1] !== 'pattern') return { error: `${f}: expected columns name<TAB>pattern` };
  const shapes = [];
  for (const line of lines.slice(1)) {
    const fld = line.split('\t');
    if (fld.length < 2 || !fld[0].trim() || !fld[1].trim()) continue;
    try {
      const re = new RegExp(fld[1].trim());
      shapes.push({ name: fld[0].trim(), find: (t) => re.test(t) });
    } catch (e) {
      return { error: `${f}: shape "${fld[0].trim()}" will not compile: ${e.message}` };
    }
  }
  return { shapes };
}

// Swedish personnummer / samordningsnummer: YYMMDD or YYYYMMDD, optional - or +, four digits, not inside a longer
// number, a plausible month and day (day + 60 for samordningsnummer), and a valid Luhn check digit.
export function luhnOk(ten) {
  let sum = 0;
  for (let i = 0; i < 10; i++) {
    let d = Number(ten[i]) * (i % 2 === 0 ? 2 : 1);
    sum += d > 9 ? d - 9 : d;
  }
  return sum % 10 === 0;
}
const PNR_RE = /(?<![0-9])((?:19|20)[0-9]{6}|[0-9]{6})[-+]?([0-9]{4})(?![0-9])/g;
const PERSONNUMMER = {
  name: 'personnummer',
  find: (t) => {
    for (const m of t.matchAll(PNR_RE)) {
      const ymd = m[1].slice(-6), month = Number(ymd.slice(2, 4)), day = Number(ymd.slice(4, 6)) % 60;
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31 && luhnOk(ymd + m[2])) return true;
    }
    return false;
  },
};

// --- configuration -------------------------------------------------------------------------------------------------
// Governed projects: the policy's explicit list plus any tree above the session directory that carries the
// transfer protocol's markers (as findProjectRoot() in the Claude guard). Every one must yield its shapes.
function markedRoot(start) {
  let d = path.resolve(start);
  for (let i = 0; i < 40; i++) {
    if (fs.existsSync(path.join(d, 'sync.conf')) || fs.existsSync(path.join(d, 'doc', 'identifiers.tsv'))) return d;
    const up = path.dirname(d);
    if (up === d) return null;
    d = up;
  }
  return null;
}

export function loadConfig(policyFile = POLICY_FILE, sessionDirs = []) {
  let policy;
  try {
    policy = JSON.parse(fs.readFileSync(policyFile, 'utf8'));
  } catch (e) {
    return { error: `cannot read egress policy ${policyFile}: ${e.message}` };
  }
  const roots = new Set((policy.governed_projects || []).map(p => path.resolve(p)));
  for (const d of sessionDirs) { const r = markedRoot(d); if (r) roots.add(r); }
  const shapes = [];
  for (const root of roots) {
    if (!fs.existsSync(root)) return { error: `governed project missing: ${root} (update governed_projects in the egress policy)` };
    const r = readIdentifiers(root);
    if (r.error) return { error: r.error };
    shapes.push(...r.shapes);
  }
  // Inside a governed project, its identifiers.tsv is the authority on what an identifier looks like (one governed project has no
  // Swedish participants, and the built-in check gave 3 false positives in results/, Carl 2026-10-24). A project
  // with Swedish participants declares a personnummer shape there. Elsewhere the built-in check is the floor.
  const under = (d, r) => { const rel = path.relative(key(r), key(path.resolve(d))); return !rel.startsWith('..') && !path.isAbsolute(rel); };
  if (!sessionDirs.some(d => [...roots].some(r => under(d, r)))) shapes.push(PERSONNUMMER);
  return { shapes, denyExt: (policy.deny_extensions || []).map(e => e.toLowerCase()) };
}

export function scan(text, shapes) {
  if (typeof text !== 'string' || !text) return null;
  for (const s of shapes) if (s.find(text)) return { name: s.name };
  return null;
}

export function isContainer(file, denyExt) {
  return typeof file === 'string' && denyExt.includes(path.extname(file).toLowerCase());
}

// The read tool can hand PDFs and images to the model as attachments, which never pass through the output scan,
// and other binary files cannot be scanned as text. So the read tool may not open them (added 2026-10-24 after the
// first dry run on a governed project found 26 such files).
const BINARY_EXT = ['.pdf', '.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.tif', '.tiff',
  '.docx', '.xlsx', '.xls', '.pptx', '.doc', '.zip', '.7z'];
export function isUnscannable(file) {
  if (typeof file !== 'string') return false;
  if (BINARY_EXT.includes(path.extname(file).toLowerCase())) return true;
  try {
    const fd = fs.openSync(file, 'r');
    try {
      const buf = Buffer.alloc(8192);
      return buf.subarray(0, fs.readSync(fd, buf, 0, 8192, 0)).includes(0);
    } finally { fs.closeSync(fd); }
  } catch { return false; }                                         // missing file: the read tool reports that itself
}

// --- hooks ---------------------------------------------------------------------------------------------------------
// Each metadata string is scanned on its own: JSON.stringify would turn "\nDR904" into "\\nDR904", and the shapes'
// boundary class would then see the letter n and miss the token.
function redact(value, shapes) {
  if (typeof value === 'string') return scan(value, shapes) ? `${BLOCK_PREFIX} redacted` : value;
  if (Array.isArray(value)) return value.map(v => redact(v, shapes));
  if (value && typeof value === 'object') {
    for (const k of Object.keys(value)) value[k] = redact(value[k], shapes);
  }
  return value;
}
function firstHit(value, shapes) {
  if (typeof value === 'string') return scan(value, shapes);
  if (value && typeof value === 'object') {
    for (const v of Object.values(value)) { const h = firstHit(v, shapes); if (h) return h; }
  }
  return null;
}

export function createHooks({ load, logFile = null, allowFile = null, directory = process.cwd() }) {
  const tamper = allowFile
    ? new RegExp(`oc_data_guard_vouch|${path.basename(allowFile).replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}`, 'i')
    : /oc_data_guard_vouch/i;
  const vouched = (file) => { try { return isVouched(file, allowFile, directory); } catch { return false; } };
  const log = (tool, reason) => {
    if (!logFile) return;
    try { fs.mkdirSync(path.dirname(logFile), { recursive: true }); fs.appendFileSync(logFile, JSON.stringify({ at: new Date().toISOString(), tool, reason }) + '\n'); } catch { /* never breaks the hook */ }
  };
  const block = (output, text) => {
    output.output = `${BLOCK_PREFIX} ${text}`;
    output.title = 'blocked by data guard';
    output.metadata = {};
  };
  return {
    'tool.execute.before': async (input, output) => {
      if (tamper.test(JSON.stringify(output.args ?? ''))) {
        log(input.tool, 'tamper');
        throw new Error(`${BLOCK_PREFIX} only Carl can vouch for files, by typing /vouch in opencode. Do not work around this.`);
      }
      let cfg;
      try { cfg = load(); } catch { return; }                        // the after-hook blocks the output instead
      if (cfg.error || input.tool !== 'read') return;
      const file = output.args?.filePath;
      if (vouched(file)) return;
      if (isContainer(file, cfg.denyExt) || isUnscannable(file)) {
        log(input.tool, 'unscannable');
        throw new Error(`${BLOCK_PREFIX} binary files and raw data containers cannot be checked for identifiers. ` +
          'Load or convert it in R or the shell and print only aggregated or de-identified text. ' +
          'If Carl can vouch for this file, he can type /vouch <path> in opencode.');
      }
    },
    'tool.execute.after': async (input, output) => {
      try {
        if (input.tool === 'read' && vouched(input.args?.filePath)) { log(input.tool, 'vouched'); return; }
        const cfg = load();
        if (cfg.error) {
          log(input.tool, 'config');
          block(output, `guard configuration error, so no tool output is passed on until it is fixed: ${cfg.error}`);
          return;
        }
        const hit = scan(output.output, cfg.shapes) || scan(output.title, cfg.shapes) || firstHit(output.metadata, cfg.shapes);
        if (!hit) return;
        log(input.tool, hit.name);
        output.output = `${BLOCK_PREFIX} this output contained a participant identifier (shape "${hit.name}") and was ` +
          'not passed to the model. Work with aggregated or de-identified output instead. ' +
          'If Carl can vouch for the file, he can type /vouch <path> in opencode (read tool only).';
        if (scan(output.title, cfg.shapes)) output.title = 'blocked by data guard';
        if (output.metadata) output.metadata = redact(output.metadata, cfg.shapes);
      } catch (e) {
        log(input?.tool, 'error');
        block(output, 'the guard itself failed, so this output was withheld.');
      }
    },
  };
}

// --- opencode 2 (2026-11-24) ---------------------------------------------------------------------------------------
// opencode 2 does not run v1 plugins: it loads a plugin DIRECTORY (oc2/index.js here) and calls each tool hook with one
// mutable event (probed live on v2.3.2). The read tool's argument is input.path (v1: filePath); a completed call
// carries result = {output: <structured>, content: [{type: 'text', text}], metadata}, and only `content` reaches the
// model. This adapter maps the event to v1's (input, output) pair, runs createHooks' hooks above unchanged, and on a
// block replaces content and every string in output (shape kept). A result of unknown shape, or any exception, is
// withheld (fails closed). As in v1, a failed call (status "error") is not scanned.
function* stringsIn(v) {
  if (typeof v === 'string') yield v;
  else if (Array.isArray(v)) for (const x of v) yield* stringsIn(x);
  else if (v && typeof v === 'object') for (const x of Object.values(v)) yield* stringsIn(x);
}
function wipeStrings(v, text) {
  if (typeof v === 'string') return text;
  if (Array.isArray(v)) return v.map((x) => wipeStrings(x, text));
  if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, wipeStrings(x, text)]));
  return v;
}

export function createHooksV2(options) {
  const v1 = createHooks(options);
  const args = (event) => {
    const a = { ...(event?.input ?? {}) };
    if (a.filePath === undefined && a.path !== undefined) a.filePath = a.path;
    return a;
  };
  const v1Input = (event) => ({ tool: event?.tool, sessionID: event?.sessionID, callID: event?.id, args: args(event) });
  const withhold = (event, text, metadata = {}) => {
    const r = event.result && typeof event.result === 'object' ? event.result : {};
    event.result = { ...r, output: wipeStrings(r.output, `${BLOCK_PREFIX} redacted`), content: [{ type: 'text', text }], metadata };
  };
  return {
    before: (event) => v1['tool.execute.before'](v1Input(event), { args: args(event) }),
    after: async (event) => {
      if (event?.status !== 'completed') return;
      try {
        const r = event.result;
        if (!r || typeof r !== 'object' || !Array.isArray(r.content)) throw new Error('unknown result shape');
        const text = [...r.content.map((c) => (typeof c?.text === 'string' ? c.text : '')), ...stringsIn(r.output)].join('\n');
        const out = { output: text, title: '', metadata: r.metadata };
        await v1['tool.execute.after'](v1Input(event), out);
        if (out.output !== text) withhold(event, out.output, out.metadata ?? {});
      } catch {
        withhold(event, `${BLOCK_PREFIX} the guard itself failed, so this output was withheld.`);
      }
    },
  };
}

export default {
  id: 'data-guard',
  server: async (input) => createHooks({
    load: () => loadConfig(POLICY_FILE, [input?.directory].filter(Boolean)),
    logFile: LOG_FILE,
    allowFile: ALLOW_FILE,
    directory: input?.directory ?? process.cwd(),
  }),
};
