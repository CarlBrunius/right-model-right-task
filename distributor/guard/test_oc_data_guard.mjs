// Tests for oc_data_guard.js. Run: node --test test_oc_data_guard.mjs
// Every identifier below is synthetic: subject numbers in the 900s and site XX, outside the real ranges, as in
// a governed project's own gate fixtures. The personnummer is the public Skatteverket example 811218-9876.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  loadConfig, scan, luhnOk, isContainer, createHooks, createHooksV2, BLOCK_PREFIX, sha256File,
} from './oc_data_guard.js';
import { addVouch } from './oc_data_guard_vouch.mjs';

// --- fixtures: a throwaway policy + governed project in a temp dir -----------------------------------------------
function fixture({ identifiers = 'name\tpattern\tnote\ngroup_num\t(^|[^A-Za-z0-9])(DS|DR|HC)[-_ ]?[0-9]{2,4}([^0-9]|$)\tx\n', project = true } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ocdg-'));
  const proj = path.join(dir, 'proj');
  if (project) {
    fs.mkdirSync(path.join(proj, 'doc'), { recursive: true });
    if (identifiers !== null) fs.writeFileSync(path.join(proj, 'doc', 'identifiers.tsv'), identifiers);
  }
  const policy = path.join(dir, 'policy.json');
  fs.writeFileSync(policy, JSON.stringify({ governed_projects: [proj.replace(/\\/g, '/')], deny_extensions: ['.rds', '.parquet'] }));
  return { dir, proj, policy };
}

// --- detection ------------------------------------------------------------------------------------------------------
test('project shape in tool output is found', () => {
  const cfg = loadConfig(fixture().policy);
  assert.equal(cfg.error, undefined);
  assert.equal(scan('row 3: sample DR904 had 2 visits', cfg.shapes)?.name, 'group_num');
});

test('tab-separated aggregate table passes', () => {
  const cfg = loadConfig(fixture().policy);
  assert.equal(scan('group\tn\tmean\nDS\t12\t3.4\nDR\t9\t2.1\n', cfg.shapes), null);
});

test('personnummer with a valid check digit is found, with or without century and dash', () => {
  const cfg = loadConfig(fixture().policy);
  for (const s of ['pnr 811218-9876 x', 'pnr 19811218-9876', 'pnr 198112189876', '8112189876'])
    assert.equal(scan(s, cfg.shapes)?.name, 'personnummer', s);
});

test('date-like numbers that fail the check digit, or sit inside longer numbers, pass', () => {
  const cfg = loadConfig(fixture().policy);
  assert.equal(scan('id 811218-9875', cfg.shapes), null);          // wrong check digit
  assert.equal(scan('n=123198112189876', cfg.shapes), null);       // embedded in a longer number
  assert.equal(luhnOk('8112189876'), true);
  assert.equal(luhnOk('8112189875'), false);
});

test('raw data containers are recognised by extension, case-insensitively', () => {
  const cfg = loadConfig(fixture().policy);
  assert.equal(isContainer('C:/x/results_sensitive/fit.RDS', cfg.denyExt), true);
  assert.equal(isContainer('C:/x/analysis/fit.R', cfg.denyExt), false);
});

// --- configuration fails closed -------------------------------------------------------------------------------------
test('unreadable policy is a config error', () => {
  assert.match(loadConfig(path.join(os.tmpdir(), 'no-such-policy.json')).error, /policy/);
});

test('governed project without identifiers.tsv is a config error', () => {
  assert.match(loadConfig(fixture({ identifiers: null }).policy).error, /identifiers\.tsv/);
});

test('governed project directory missing is a config error', () => {
  assert.match(loadConfig(fixture({ project: false }).policy).error, /missing/);
});

test('a shape that does not compile is a config error', () => {
  assert.match(loadConfig(fixture({ identifiers: 'name\tpattern\nbad\t(unclosed\n' }).policy).error, /compile/);
});

// --- hooks ----------------------------------------------------------------------------------------------------------
const hooksFor = (policy) => createHooks({ load: () => loadConfig(policy) });

test('after-hook replaces output, title and matching metadata when a shape is present', async () => {
  const h = hooksFor(fixture().policy);
  const out = { title: 'list DR904', output: 'subject DR904\n', metadata: { output: 'subject DR904\n', exit: 0 } };
  await h['tool.execute.after']({ tool: 'bash', sessionID: 's', callID: 'c', args: {} }, out);
  assert.ok(out.output.startsWith(BLOCK_PREFIX));
  assert.doesNotMatch(JSON.stringify(out), /DR904/);
  assert.equal(out.metadata.exit, 0);                              // non-matching metadata is kept
});

test('after-hook leaves clean output untouched', async () => {
  const h = hooksFor(fixture().policy);
  const out = { title: 'read', output: 'estimate 0.42 (0.30-0.55)\n', metadata: { lines: 1 } };
  const before = JSON.stringify(out);
  await h['tool.execute.after']({ tool: 'read', sessionID: 's', callID: 'c', args: {} }, out);
  assert.equal(JSON.stringify(out), before);
});

test('after-hook blocks every output while the config is broken', async () => {
  const h = hooksFor(path.join(os.tmpdir(), 'no-such-policy.json'));
  const out = { title: 'read', output: 'estimate 0.42\n', metadata: {} };
  await h['tool.execute.after']({ tool: 'read', sessionID: 's', callID: 'c', args: {} }, out);
  assert.ok(out.output.startsWith(BLOCK_PREFIX));
});

test('after-hook fails closed when the scan itself throws', async () => {
  const h = createHooks({ load: () => { throw new Error('boom'); } });
  const out = { title: 'read', output: 'estimate 0.42\n', metadata: {} };
  await h['tool.execute.after']({ tool: 'read', sessionID: 's', callID: 'c', args: {} }, out);
  assert.ok(out.output.startsWith(BLOCK_PREFIX));
});

test('before-hook refuses to read a raw data container but lets bash run', async () => {
  const h = hooksFor(fixture().policy);
  await assert.rejects(h['tool.execute.before']({ tool: 'read', sessionID: 's', callID: 'c' },
    { args: { filePath: 'C:/x/results/fit.rds' } }));
  await h['tool.execute.before']({ tool: 'bash', sessionID: 's', callID: 'c' },
    { args: { command: 'Rscript analysis/summary.R' } });
});

test('before-hook refuses binary files (PDF, images, NUL bytes) that the output scan cannot see', async () => {
  const f = fixture();
  const bin = path.join(f.dir, 'table.dat');
  fs.writeFileSync(bin, Buffer.from([0x50, 0x00, 0x01, 0x02]));
  const txt = path.join(f.dir, 'summary.txt');
  fs.writeFileSync(txt, 'estimate 0.42\n');
  const h = hooksFor(f.policy);
  const read = (filePath) => h['tool.execute.before']({ tool: 'read', sessionID: 's', callID: 'c' }, { args: { filePath } });
  await assert.rejects(read(bin));
  await assert.rejects(read(path.join(f.dir, 'report.PDF')));     // by extension, even before it exists
  await assert.rejects(read(path.join(f.dir, 'fig1.png')));
  await read(txt);
});

test('inside a governed project its identifiers.tsv is authoritative: no built-in personnummer check', () => {
  const f = fixture();
  fs.mkdirSync(path.join(f.proj, 'results'), { recursive: true });
  const inside = loadConfig(f.policy, [path.join(f.proj, 'results')]);
  assert.equal(scan('value 8112189876', inside.shapes), null);
  assert.equal(scan('sample DR904', inside.shapes)?.name, 'group_num');
  const outside = loadConfig(f.policy, [f.dir]);
  assert.equal(scan('value 8112189876', outside.shapes)?.name, 'personnummer');
});

// --- vouching: Carl overrides a file he can vouch for --------------------------------------------------------------
function vouchFixture() {
  const f = fixture();
  const allow = path.join(f.dir, 'allow.tsv');
  const bin = path.join(f.dir, 'report.pdf');
  fs.writeFileSync(bin, Buffer.from([0x25, 0x50, 0x44, 0x46, 0x00]));
  const txt = path.join(f.dir, 'table.txt');
  fs.writeFileSync(txt, 'value 8112189876\nsite DR904\n');
  const h = createHooks({ load: () => loadConfig(f.policy), allowFile: allow, directory: f.dir });
  const before = (tool, args) => h['tool.execute.before']({ tool, sessionID: 's', callID: 'c' }, { args });
  const after = async (filePath, text) => {
    const out = { title: 'read', output: text, metadata: {} };
    await h['tool.execute.after']({ tool: 'read', sessionID: 's', callID: 'c', args: { filePath } }, out);
    return out.output;
  };
  return { f, allow, bin, txt, before, after };
}

test('vouching needs confirmation; without it nothing is recorded', async () => {
  const v = vouchFixture();
  assert.equal((await addVouch(v.bin, { allowFile: v.allow, confirm: async () => false })).ok, false);
  await assert.rejects(v.before('read', { filePath: v.bin }));
});

test('a vouched binary may be read and a vouched text file passes the output scan', async () => {
  const v = vouchFixture();
  for (const file of [v.bin, v.txt])
    assert.equal((await addVouch(file, { allowFile: v.allow, confirm: async () => true })).ok, true);
  await v.before('read', { filePath: v.bin });
  assert.equal(await v.after(v.txt, 'site DR904'), 'site DR904');
  assert.ok((await v.after(path.join(v.f.dir, 'other.txt'), 'site DR904')).startsWith(BLOCK_PREFIX));
});

test('a vouched file stays vouched at its path when regenerated (Carl 2026-10-24)', async () => {
  const v = vouchFixture();
  await addVouch(v.txt, { allowFile: v.allow, confirm: async () => true });
  fs.appendFileSync(v.txt, 'site DR905\n');
  assert.equal(await v.after(v.txt, 'site DR905'), 'site DR905');
  const r = await addVouch(v.txt, { allowFile: v.allow, confirm: async () => { throw new Error('asked again'); } });
  assert.match(r.message, /already vouched/i);
});

test('changed content at another path is not vouched', async () => {
  const v = vouchFixture();
  await addVouch(v.txt, { allowFile: v.allow, confirm: async () => true });
  const other = path.join(v.f.dir, 'other_table.txt');
  fs.writeFileSync(other, 'site DR905\n');
  assert.ok((await v.after(other, 'site DR905')).startsWith(BLOCK_PREFIX));
});

test('vouching content that is already vouched does not ask again', async () => {
  const v = vouchFixture();
  await addVouch(v.bin, { allowFile: v.allow, confirm: async () => true });
  const r = await addVouch(v.bin, { allowFile: v.allow, confirm: async () => { throw new Error('asked again'); } });
  assert.equal(r.ok, true);
  assert.match(r.message, /already vouched/i);
  assert.equal(fs.readFileSync(v.allow, 'utf8').trim().split('\n').length, 2);   // header + one entry, no duplicate
});

test('vouching a CRLF file also vouches its LF form, as git commits it (2026-11-23)', async () => {
  const v = vouchFixture();
  const crlf = path.join(v.f.dir, 'plan_crlf.md');
  fs.writeFileSync(crlf, 'site DR904\r\nvalue 1\r\n');
  await addVouch(crlf, { allowFile: v.allow, confirm: async () => true });
  const lf = path.join(v.f.dir, 'plan_lf.md');
  fs.writeFileSync(lf, 'site DR904\nvalue 1\n');
  assert.equal(await v.after(lf, 'site DR904'), 'site DR904');
});

test('a CRLF file vouched before the LF form was recorded gets it on a second /vouch', async () => {
  const v = vouchFixture();
  const crlf = path.join(v.f.dir, 'plan_crlf.md');
  fs.writeFileSync(crlf, 'site DR904\r\n');
  fs.writeFileSync(v.allow, `sha256\tpath\tadded\n${sha256File(crlf)}\t${crlf}\tx\n`);   // the old vouch: CRLF sha only
  let asked = false;
  const r = await addVouch(crlf, { allowFile: v.allow, confirm: async () => (asked = true) });
  assert.equal(r.ok, true);
  assert.ok(asked);
  const again = await addVouch(crlf, { allowFile: v.allow, confirm: async () => { throw new Error('asked again'); } });
  assert.match(again.message, /already vouched/i);
  const lf = path.join(v.f.dir, 'plan_lf.md');
  fs.writeFileSync(lf, 'site DR904\n');
  assert.equal(await v.after(lf, 'site DR904'), 'site DR904');
});

test('a vouch follows the content: a renamed copy is allowed too', async () => {
  const v = vouchFixture();
  await addVouch(v.bin, { allowFile: v.allow, confirm: async () => true });
  const copy = path.join(v.f.dir, 'renamed.pdf');
  fs.copyFileSync(v.bin, copy);
  await v.before('read', { filePath: copy });
});

test('tools may not touch the allow list or run the vouch script', async () => {
  const v = vouchFixture();
  await assert.rejects(v.before('bash', { command: `echo x >> ${v.allow}` }));
  await assert.rejects(v.before('bash', { command: 'node oc_data_guard_vouch.mjs report.pdf' }));
  await assert.rejects(v.before('write', { filePath: v.allow, content: 'x' }));
});

// --- opencode 2 adapter (2026-11-24) ----------------------------------------------------------------------------------
// opencode 2 calls each hook with one mutable event (probed live on v2.3.2): the read tool's argument is `input.path`;
// a completed call carries result = {output: <structured>, content: [{type: 'text', text}], metadata}, and only
// `content` reaches the model. The adapter runs the v1 hooks above unchanged.
const v2Read = (p, text, extra = {}) => ({ tool: 'read', sessionID: 's', messageID: 'm', id: 'c', input: { path: p }, status: 'completed',
  result: { output: { type: 'text', content: text, offset: 1, lineCount: 1 }, content: [{ type: 'text', text: `1: ${text}` }], metadata: { truncated: false } }, ...extra });
const v2Shell = (command, text) => ({ tool: 'shell', sessionID: 's', messageID: 'm', id: 'c', input: { command }, status: 'completed',
  result: { output: { exitCode: 0, output: text, wallTimeSeconds: 0.1 }, content: [{ type: 'text', text }], metadata: { status: 'completed', truncated: false, exit: 0 } } });
const v2For = (policy, opts = {}) => createHooksV2({ load: () => loadConfig(policy), ...opts });

test('v2 after-hook withholds a shell result holding a shape: content, output and metadata', async () => {
  const h = v2For(fixture().policy);
  const e = v2Shell('Rscript x.R', 'subject DR904\n');
  await h.after(e);
  assert.equal(e.result.content.length, 1);
  assert.ok(e.result.content[0].text.startsWith(BLOCK_PREFIX));
  assert.doesNotMatch(JSON.stringify(e.result), /DR904/);
  assert.equal(e.result.output.exitCode, 0);                       // the structure stays; only text is replaced
});

test('v2 after-hook withholds a personnummer that appears only in the structured output', async () => {
  const h = v2For(fixture().policy);
  const e = v2Shell('x', 'ok');
  e.result.output.output = 'pnr 811218-9876';
  await h.after(e);
  assert.ok(e.result.content[0].text.startsWith(BLOCK_PREFIX));
  assert.doesNotMatch(JSON.stringify(e.result), /811218-9876/);
});

test('v2 after-hook leaves a clean result untouched', async () => {
  const h = v2For(fixture().policy);
  const e = v2Read('C:/x/summary.txt', 'estimate 0.42 (0.30-0.55)');
  const before = JSON.stringify(e);
  await h.after(e);
  assert.equal(JSON.stringify(e), before);
});

test('v2 after-hook blocks every result while the config is broken, and when it throws', async () => {
  for (const h of [v2For(path.join(os.tmpdir(), 'no-such-policy.json')), createHooksV2({ load: () => { throw new Error('boom'); } })]) {
    const e = v2Read('C:/x/summary.txt', 'estimate 0.42');
    await h.after(e);
    assert.ok(e.result.content[0].text.startsWith(BLOCK_PREFIX));
    assert.doesNotMatch(JSON.stringify(e.result), /0\.42/);
  }
});

test('v2 after-hook fails closed on a result it does not recognise', async () => {
  const h = v2For(fixture().policy);
  const e = v2Shell('x', 'ok');
  e.result.content = 'subject DR904';                             // not a list: unknown shape
  await h.after(e);
  assert.ok(e.result.content[0].text.startsWith(BLOCK_PREFIX));
  assert.doesNotMatch(JSON.stringify(e.result), /DR904/);
});

test('v2 after-hook leaves a failed call alone (as v1: errors are not scanned)', async () => {
  const h = v2For(fixture().policy);
  const e = { tool: 'read', input: { path: 'missing.txt' }, status: 'error', error: new Error('File not found: missing.txt') };
  await h.after(e);
  assert.equal(e.error.message, 'File not found: missing.txt');
});

test('v2 before-hook reads the path from input.path: binary files and containers are refused', async () => {
  const f = fixture();
  const h = v2For(f.policy);
  const before = (p) => h.before({ tool: 'read', sessionID: 's', id: 'c', input: { path: p } });
  await assert.rejects(before(path.join(f.dir, 'report.PDF')), (e) => e.message.startsWith(BLOCK_PREFIX));
  await assert.rejects(before('C:/x/results/fit.rds'));
  fs.writeFileSync(path.join(f.dir, 'summary.txt'), 'estimate 0.42\n');
  await before(path.join(f.dir, 'summary.txt'));
});

test('v2 hooks honour vouches by input.path, and tools may not run the vouch script', async () => {
  const v = vouchFixture();
  await addVouch(v.txt, { allowFile: v.allow, confirm: async () => true });
  await addVouch(v.bin, { allowFile: v.allow, confirm: async () => true });
  const h = createHooksV2({ load: () => loadConfig(v.f.policy), allowFile: v.allow, directory: v.f.dir });
  await h.before({ tool: 'read', input: { path: v.bin } });
  const e = v2Read(v.txt, 'site DR904');
  await h.after(e);
  assert.equal(e.result.content[0].text, '1: site DR904');
  await assert.rejects(h.before({ tool: 'shell', input: { command: 'node oc_data_guard_vouch.mjs report.pdf' } }));
});

test('the opencode 2 entry registers both tool hooks under the v2 names', async () => {
  const { default: plugin } = await import('./oc2/index.js');
  assert.equal(typeof plugin.id, 'string');
  const reg = {};
  await plugin.setup({ location: { directory: os.tmpdir() }, tool: { hook: async (name, fn) => { reg[name] = fn; } } });
  assert.deepEqual(Object.keys(reg).sort(), ['execute.after', 'execute.before']);
});

// --- the real policy loads (no data read: only the policy and identifiers.tsv) ---------------------------------------
test('the live egress policy loads without a config error', () => {
  const cfg = loadConfig();
  assert.equal(cfg.error, undefined, cfg.error);
  assert.ok(cfg.shapes.length >= 2);
});
