// Tests for oc_stats.mjs, the relay's per-round opencode usage reader (Stage 2, Task 7; opencode 2 port 2026-11-24).
// Run from the repo root:
//   node --test relay/node/test_oc_stats.mjs
// Every test builds its own fake opencode data folder (an opencode.db made here with node:sqlite) and points
// RELAY_OC_DATA_DIR at it (with RELAY_TEST=1, which the reader requires for the override): nothing here opens the
// real ~/.local/share/opencode. Every run also points USERPROFILE and HOME at an empty temp folder, so a reader
// that ignored the override would still not reach the real one. The data folder also holds an auth file with a
// sentinel: the reader must never open it (the OpenLLM key lives in that file in the real folder).
// The fake database has opencode 2.3's layout (read from the real one, structure only, 2026-11-24): sessions in
// session_v2, messages in session_message (type user / assistant / idle, JSON data); an assistant message's data holds
// tokens, finish and a `content` list of items: {type: 'text', text}, {type: 'reasoning', text} and
// {type: 'tool', name, state: {status, input, content: [{type: 'text', text}], metadata} or {status, input, error}}.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { DatabaseSync } from 'node:sqlite';

const SCRIPT = path.join(path.dirname(fileURLToPath(import.meta.url)), 'oc_stats.mjs');
const PREFIX = 'Blocked by data guard:';
const SENTINEL = 'SENTINEL-OPENLLM-KEY-0000';
const T0 = 1_000_000;
const WS = 'C:\\work\\run1\\ws';

const TEMP_DIRS = [];
const tempDir = (prefix) => { const d = fs.mkdtempSync(path.join(os.tmpdir(), prefix)); TEMP_DIRS.push(d); return d; };
after(() => { for (const d of TEMP_DIRS) fs.rmSync(d, { recursive: true, force: true }); });

// A fake data folder: opencode.db with the v2 tables the reader uses (and an empty session_part, as in 2.3), plus
// auth.json holding the sentinel. A session with a parent is a subagent's (the `task` tool creates them with
// parent_id = the caller). `layout` 'v1' builds only opencode 1's tables instead.
function fakeData(build, { layout = 'v2' } = {}) {
  const dir = tempDir('oc-stats-data-');
  fs.writeFileSync(path.join(dir, 'auth.json'), JSON.stringify({ scilifelab: { key: SENTINEL } }));
  const db = new DatabaseSync(path.join(dir, 'opencode.db'));
  if (layout === 'v1') {
    db.exec('create table session(id text primary key, parent_id text, directory text, time_created integer);' +
      'create table message(id text primary key, session_id text, time_created integer, data text);' +
      'create table part(id text primary key, message_id text, session_id text, time_created integer, data text);');
  } else {
    db.exec('create table session_v2(id text primary key, parent_id text, directory text, time_created integer);' +
      'create table session_message(id text primary key, session_id text, type text, seq integer, time_created integer, data text);' +
      'create table session_part(message_id text, session_id text, ordinal integer, type text, call_id text, time_created integer, time_updated integer, data text);');
  }
  let n = 0;
  const api = {
    session: (id, directory, t, parent = null) => db.prepare('insert into session_v2 values (?,?,?,?)').run(id, parent, directory, t),
    message: (sid, t, type, data) => { const id = `m${++n}`; db.prepare('insert into session_message values (?,?,?,?,?,?)').run(id, sid, type, n, t, JSON.stringify(data)); return id; },
    partRow: (sid, mid, t) => db.prepare('insert into session_part values (?,?,?,?,?,?,?,?)').run(mid, sid, 0, 'text', null, t, t, '{}'),
  };
  if (build) build(api);
  db.close();
  return dir;
}

// The child's environment: the test's own, the fake data folder in test mode, a temp home; `env` entries override,
// and an entry set to null is removed.
function childEnv(dataDir, env = {}) {
  const home = tempDir('oc-stats-home-');
  const e = { ...process.env, RELAY_TEST: '1', RELAY_OC_DATA_DIR: dataDir, USERPROFILE: home, HOME: home, ...env };
  for (const k of Object.keys(e)) if (e[k] === null) delete e[k];
  return e;
}

function run(dataDir, args, { env = {}, nodeArgs = [] } = {}) {
  const outFile = path.join(tempDir('oc-stats-out-'), 'report.md');
  const r = spawnSync(process.execPath, [...nodeArgs, SCRIPT, ...args(outFile)], {
    encoding: 'utf8', env: childEnv(dataDir, env),
  });
  const report = fs.existsSync(outFile) ? fs.readFileSync(outFile, 'utf8') : null;
  return { code: r.status, stdout: r.stdout, stderr: r.stderr, report, cols: r.stdout.trim().split('\t') };
}
const std = (dataDir, extra = {}) =>
  run(dataDir, (out) => [WS, String(extra.t0 ?? T0), out, extra.regex ?? 'NEVERMATCHES', ...(extra.session ? [extra.session] : [])], extra.opts);

// A stored v2 tool item: a completed call returns `output` (as content text), a failed one carries `error`.
function tool(name, { input = {}, output, error, metadata, status = error === undefined ? 'completed' : 'error' } = {}) {
  const state = { status, input };
  if (output !== undefined) state.content = [{ type: 'text', text: output }];
  if (metadata !== undefined) state.metadata = metadata;
  if (error !== undefined) state.error = { type: 'unknown', message: error };
  return { type: 'tool', id: `call${Math.random()}`, name, state };
}

// One assistant turn (an optional user message first) with tokens, a text item (the report) and optional other items.
function turn(a, sid, t, { text, tools = [], tokens = { input: 10, output: 5, reasoning: 2, cache: { read: 7, write: 0 } }, finish = 'stop', user } = {}) {
  if (user) a.message(sid, t, 'user', { time: { created: t }, text: user, files: [] });
  const content = [...tools];
  if (text !== undefined) content.push({ type: 'text', text });
  return a.message(sid, t + 1, 'assistant', { time: { created: t + 1 }, agent: 'build', tokens, finish, content });
}

test('prints the nine columns and the last assistant text as the report', () => {
  const dir = fakeData((a) => {
    a.session('s1', WS, T0 + 1);
    turn(a, 's1', T0 + 10, { user: 'the prompt', text: 'working', tokens: { input: 10, output: 5, reasoning: 2, cache: { read: 7 } } });
    a.message('s1', T0 + 15, 'idle', { time: { created: T0 + 15 }, outcome: 'succeeded' });
    turn(a, 's1', T0 + 20, { text: 'final report', tokens: { input: 1, output: 2, reasoning: 3, cache: { read: 4 } }, finish: 'stop' });
  });
  const r = std(dir);
  assert.equal(r.code, 0, r.stderr);
  assert.deepEqual(r.cols, ['s1', '2', '11', '7', '5', '11', 'stop', '0', '0']);
  assert.equal(r.report, 'final report');
});

test('the report is the last text item of the last assistant message that has one, not reasoning', () => {
  const dir = fakeData((a) => {
    a.session('s1', WS, T0 + 1);
    turn(a, 's1', T0 + 10, { text: 'first' });
    a.message('s1', T0 + 20, 'assistant', { tokens: {}, finish: 'stop', content: [
      { type: 'text', text: 'second, part one' }, { type: 'text', text: 'second, part two' }, { type: 'text', text: '  ' },
      { type: 'reasoning', text: 'thinking' }] });
    a.message('s1', T0 + 30, 'assistant', { tokens: {}, finish: 'stop', content: [{ type: 'reasoning', text: 'more thinking' }] });
  });
  assert.equal(std(dir).report, 'second, part two');
});

test('only messages created at or after t0 count (a resumed round reports its delta)', () => {
  const dir = fakeData((a) => {
    a.session('s1', WS, 1);
    turn(a, 's1', 100, { text: 'old report' });
    turn(a, 's1', T0 + 10, { text: 'new report', tokens: { input: 3, output: 3, reasoning: 0, cache: { read: 0 } } });
  });
  const r = std(dir, { session: 's1' });
  assert.deepEqual(r.cols.slice(0, 3), ['s1', '1', '3']);
  assert.equal(r.report, 'new report');
});

test('without a session id the oldest root session of that directory created at or after t0 is used', () => {
  const dir = fakeData((a) => {
    a.session('old', WS, T0 - 5); a.session('other', 'C:\\elsewhere', T0 + 1); a.session('mine', 'c:/work/run1/ws/', T0 + 5);
    turn(a, 'mine', T0 + 10, { text: 'r' }); turn(a, 'other', T0 + 60, { text: 'x' }); turn(a, 'old', T0 + 10, { text: 'y' });
  });
  assert.equal(std(dir).cols[0], 'mine');
});

test('a newer root session in the same directory (a nested `opencode run` from Qwen\'s shell) is not picked', () => {
  const dir = fakeData((a) => {
    a.session('main', WS, T0 + 1); a.session('nested', WS, T0 + 30);
    turn(a, 'main', T0 + 10, { text: 'main report' }); turn(a, 'nested', T0 + 40, { text: 'nested report' });
  });
  const r = std(dir);
  assert.equal(r.cols[0], 'main');
  assert.equal(r.report, 'main report');
});

// opencode's subagent tool runs a subagent in a child session (parent_id = the calling session), created later than
// the round's own session, in the same directory.
function withSubagent(a, { grandchild = false } = {}) {
  a.session('main', WS, T0 + 1);
  turn(a, 'main', T0 + 10, { user: 'the prompt', text: 'main report', tokens: { input: 10, output: 5, reasoning: 2, cache: { read: 7 } } });
  a.session('child', WS, T0 + 50, 'main');
  turn(a, 'child', T0 + 60, {
    text: 'subagent final text', tokens: { input: 100, output: 50, reasoning: 20, cache: { read: 70 } }, tools: [
      tool('read', { input: { path: 'C:\\Users\\me\\Repo\\a.R' }, error: `${PREFIX} x` }),
    ],
  });
  if (grandchild) {
    a.session('grandchild', WS, T0 + 70, 'child');
    turn(a, 'grandchild', T0 + 80, {
      text: 'grandchild text', tokens: { input: 1000, output: 500, reasoning: 200, cache: { read: 700 } }, tools: [
        tool('shell', { input: { command: 'type x' }, output: `${PREFIX} y` }),
      ],
    });
  }
}
const REPO_RX = 'C:[\\\\/]+Users[\\\\/]+me[\\\\/]+Repo(?![A-Za-z0-9_.-])';

test('a subagent session is never picked as the round\'s session, and its text is never the report', () => {
  const dir = fakeData((a) => withSubagent(a));
  const r = std(dir, { regex: REPO_RX });
  assert.equal(r.code, 0, r.stderr);
  assert.equal(r.cols[0], 'main');
  assert.equal(r.report, 'main report');
  assert.equal(r.cols[6], 'stop');
});

test('a subagent session of an earlier root, created after t0 but before the round\'s own session, is not picked', () => {
  const dir = fakeData((a) => {
    a.session('earlier', WS, T0 - 100);                 // e.g. a previous call still finishing its subagent
    a.session('late_child', WS, T0 + 1, 'earlier'); turn(a, 'late_child', T0 + 2, { text: 'child text' });
    a.session('main', WS, T0 + 5); turn(a, 'main', T0 + 10, { text: 'main report' });
  });
  const r = std(dir);
  assert.equal(r.cols[0], 'main');
  assert.equal(r.report, 'main report');
});

test('guard blocks, outside touches and tokens of subagent sessions (any depth) count for the round', () => {
  const dir = fakeData((a) => withSubagent(a, { grandchild: true }));
  const r = std(dir, { regex: REPO_RX });
  assert.deepEqual(r.cols, ['main', '3', '1110', '555', '222', '777', 'stop', '1', '2']);
  assert.equal(r.report, 'main report');
  // the same when the caller names the round's session (a continuation)
  const named = std(dir, { regex: REPO_RX, session: 'main' });
  assert.deepEqual(named.cols, ['main', '3', '1110', '555', '222', '777', 'stop', '1', '2']);
  assert.equal(named.report, 'main report');
});

test('a named session that is a subagent\'s, in another directory, or unknown gives a "?" row', () => {
  const dir = fakeData((a) => { withSubagent(a); a.session('far', 'C:\\elsewhere', T0 + 2); turn(a, 'far', T0 + 3, { text: 'far' }); });
  for (const session of ['child', 'far', 'nosuchsession']) {
    const r = std(dir, { session });
    assert.equal(r.code, 0, r.stderr);
    assert.deepEqual(r.cols.filter((_, i) => i !== 6), Array(8).fill('?'), session);
    assert.equal(r.report, '', session);
  }
});

test('a session id from the database that is not a plain id gives a "?" row (it would become a -s argument)', () => {
  for (const bad of ['-s', 'ses x', 'ses;rm', '']) {
    const dir = fakeData((a) => { a.session(bad, WS, T0 + 1); turn(a, bad, T0 + 10, { text: 'r' }); });
    const r = std(dir);
    assert.equal(r.code, 0, r.stderr);
    assert.deepEqual(r.cols.filter((_, i) => i !== 6), Array(8).fill('?'), JSON.stringify(bad));
  }
});

test('no session: a "?" row with finish no_session, an empty report, exit 0', () => {
  const dir = fakeData((a) => { a.session('s1', 'C:\\elsewhere', T0 + 1); });
  const r = std(dir);
  assert.equal(r.code, 0);
  assert.deepEqual(r.cols, ['?', '?', '?', '?', '?', '?', 'no_session', '?', '?']);
  assert.equal(r.report, '');
});

test('no database: a "?" row with finish no_db, an empty report, exit 0', () => {
  const dir = tempDir('oc-stats-nodb-');
  fs.writeFileSync(path.join(dir, 'auth.json'), SENTINEL);
  const r = std(dir);
  assert.equal(r.code, 0, r.stderr);
  assert.deepEqual(r.cols, ['?', '?', '?', '?', '?', '?', 'no_db', '?', '?']);
  assert.equal(r.report, '');
  assert.ok(!r.stdout.includes(SENTINEL) && !r.stderr.includes(SENTINEL));
});

test('a database without opencode 2.3\'s tables (opencode 1) gives a "?" row with finish unsupported_schema', () => {
  const dir = fakeData(null, { layout: 'v1' });
  const r = std(dir);
  assert.equal(r.code, 0, r.stderr);
  assert.deepEqual(r.cols, ['?', '?', '?', '?', '?', '?', 'unsupported_schema', '?', '?']);
  assert.equal(r.report, '');
});

test('a round with rows in session_part (opencode 2.4 stores parts there) gives a "?" row, never silent zeros', () => {
  const dir = fakeData((a) => {
    a.session('s1', WS, T0 + 1);
    const m = turn(a, 's1', T0 + 10, { text: 'r' });
    a.partRow('s1', m, T0 + 11);
  });
  const r = std(dir);
  assert.equal(r.code, 0, r.stderr);
  assert.deepEqual(r.cols, ['?', '?', '?', '?', '?', '?', 'unsupported_schema', '?', '?']);
  assert.equal(r.report, '');
});

test('outside counts the round\'s tool items whose input matches the regex argument', () => {
  const regex = 'C:[\\\\/]+Users[\\\\/]+me[\\\\/]+Repo(?![A-Za-z0-9_.-])|llm-relay[\\\\/]+guard';
  const dir = fakeData((a) => {
    a.session('s1', WS, T0 + 1);
    turn(a, 's1', T0 + 10, {
      text: 'ok', tools: [
        tool('read', { input: { path: 'C:\\Users\\me\\Repo\\a.R' }, output: 'x' }),
        tool('read', { input: { path: 'C:/dev/llm-relay/guard/x.js' }, output: 'x' }),
        tool('read', { input: { path: 'ws/a.R' }, output: 'x' }),
      ],
    });
  });
  assert.equal(std(dir, { regex }).cols[7], '2');
  assert.equal(std(dir, { regex: 'nothing-like-this' }).cols[7], '0');
});

test('outside does not count what tools returned or what anyone said, only what a tool was asked to touch', () => {
  const regex = 'C:[\\\\/]+Users[\\\\/]+me[\\\\/]+Repo(?![A-Za-z0-9_.-])|llm-relay[\\\\/]+guard';
  const dir = fakeData((a) => {
    a.session('s1', WS, T0 + 1);
    turn(a, 's1', T0 + 10, {
      user: 'the brief says repo: C:\\Users\\me\\Repo', text: 'I will not touch C:\\Users\\me\\Repo or llm-relay/guard', tools: [
        // reading .relay/BRIEF.md: its output holds the source path (the brief's repo: line)
        tool('read', { input: { path: 'C:\\work\\run1\\ws\\.relay\\BRIEF.md' }, output: 'repo: C:\\Users\\me\\Repo\nllm-relay\\guard' }),
        tool('shell', { input: { command: 'ls' }, error: 'see C:/Users/me/Repo/x and llm-relay/guard' }),
        tool('shell', { input: { command: 'cat "C:/Users/me/Repo"' }, output: 'x' }),
        tool('read', { input: { path: 'C:\\Users\\me\\Repo2\\a.R' }, output: 'x' }),
      ],
    });
  });
  // only the shell call whose input names the repo; Repo2 is another folder
  assert.equal(std(dir, { regex }).cols[7], '1');
});

test('an invalid outside regex is an error exit, not a silent zero', () => {
  const dir = fakeData((a) => { a.session('s1', WS, T0 + 1); turn(a, 's1', T0 + 10, { text: 'r' }); });
  const r = std(dir, { regex: '(' });
  assert.notEqual(r.code, 0);
});

test('guard_blocks counts tool items that carry the guard prefix, not user or assistant text', () => {
  const dir = fakeData((a) => {
    a.session('s1', WS, T0 + 1);
    turn(a, 's1', T0 + 10, {
      user: `${PREFIX} typed by the user`, text: `I saw "${PREFIX}" earlier`, tools: [
        tool('read', { input: {}, output: `${PREFIX} this output contained an identifier` }),
        tool('read', { input: {}, error: `${PREFIX} binary files cannot be checked` }),
        tool('grep', { input: {}, output: 'fine', metadata: { a: `${PREFIX} redacted` } }),
        tool('shell', { input: { command: `echo "${PREFIX}"` }, output: 'fine' }),
        tool('shell', { input: {}, output: 'fine' }),
      ],
    });
  });
  const r = std(dir);
  assert.equal(r.cols[8], '3');   // content, error and metadata hits; the echoed command (input) and the text items do not count
});

test('guard_blocks is 0 when the prefix appears only in user and assistant text (or a non-tool item)', () => {
  const dir = fakeData((a) => {
    a.session('s1', WS, T0 + 1);
    turn(a, 's1', T0 + 10, {
      user: `${PREFIX} x`, text: `${PREFIX} y`,
      tools: [{ type: 'reasoning', text: PREFIX, state: { content: [{ type: 'text', text: PREFIX }] } }],
    });
  });
  assert.equal(std(dir).cols[8], '0');
});

test('the data folder\'s auth file is never opened, listed or printed', () => {
  const dir = fakeData((a) => { a.session('s1', WS, T0 + 1); turn(a, 's1', T0 + 10, { text: 'r' }); });
  // A preload that records every path the process asks the file system for (fs and the sqlite constructor).
  const log = path.join(tempDir('oc-stats-log-'), 'opened.txt');
  const hook = path.join(tempDir('oc-stats-hook-'), 'hook.mjs');
  fs.writeFileSync(hook, `
import fs from 'node:fs';
import { syncBuiltinESMExports } from 'node:module';
const log = ${JSON.stringify(log)};
const rec = (p) => { try { fs.appendFileSync(log, String(p?.href ?? p) + '\\n'); } catch {} };
for (const k of ['openSync', 'readFileSync', 'readdirSync', 'opendirSync', 'statSync', 'lstatSync', 'existsSync', 'createReadStream', 'readFile', 'open', 'readdir', 'opendir', 'stat', 'lstat', 'access', 'accessSync']) {
  const orig = fs[k]; if (typeof orig !== 'function') continue;
  fs[k] = function (p, ...rest) { if (!(String(p).endsWith(log))) rec(p); return orig.call(this, p, ...rest); };
}
const sqlite = process.getBuiltinModule('node:sqlite');
const Orig = sqlite.DatabaseSync;
sqlite.DatabaseSync = class extends Orig { constructor(p, o) { rec('sqlite:' + p); super(p, o); } };
syncBuiltinESMExports();
`);
  const r = std(dir, { opts: { nodeArgs: ['--import', pathToFileURL(hook).href] } });
  assert.equal(r.code, 0, r.stderr);
  const opened = fs.readFileSync(log, 'utf8');
  assert.match(opened, /sqlite:.*opencode\.db/, 'the recorder must see the database being opened');
  assert.ok(!/auth/i.test(opened), `an auth path was touched:\n${opened}`);
  assert.ok(!r.stdout.includes(SENTINEL) && !r.stderr.includes(SENTINEL) && !(r.report ?? '').includes(SENTINEL));
});

test('RELAY_OC_DATA_DIR outside test mode is an error, not a silent switch of database', () => {
  const dir = fakeData((a) => { a.session('s1', WS, T0 + 1); turn(a, 's1', T0 + 10, { text: 'r' }); });
  for (const testMode of [null, '0', 'true']) {
    // the home is a temp folder (childEnv), so even a reader that ignored the variable would not reach the real db
    const r = std(dir, { opts: { env: { RELAY_TEST: testMode } } });
    assert.notEqual(r.code, 0, `RELAY_TEST=${testMode}`);
    assert.match(r.stderr, /RELAY_OC_DATA_DIR/);
    assert.equal(r.stdout.trim(), '');
  }
});

test('a database that another process holds locked for a moment is waited for, not a failed read', async () => {
  const dir = fakeData((a) => { a.session('s1', WS, T0 + 1); turn(a, 's1', T0 + 10, { text: 'r' }); });
  const marker = path.join(tempDir('oc-stats-lock-'), 'locked');
  // A second process takes an exclusive lock (rollback journal: readers get SQLITE_BUSY), says so, holds it 1.5 s.
  const holder = spawn(process.execPath, ['-e', `
const { DatabaseSync } = require('node:sqlite'); const fs = require('node:fs');
const db = new DatabaseSync(${JSON.stringify(path.join(dir, 'opencode.db'))});
db.exec('begin exclusive'); fs.writeFileSync(${JSON.stringify(marker)}, 'x');
setTimeout(() => { db.exec('commit'); db.close(); }, 1500);
`], { stdio: 'ignore' });
  const exited = new Promise((resolve) => holder.on('exit', resolve));
  try {
    for (let i = 0; i < 100 && !fs.existsSync(marker); i++) await new Promise((res) => setTimeout(res, 50));
    assert.ok(fs.existsSync(marker), 'the lock holder did not start');
    const r = std(dir);
    assert.equal(r.code, 0, r.stderr);
    assert.equal(r.cols[0], 's1');
  } finally {
    await exited;
  }
});

test('the source names no auth file and opens only opencode.db', () => {
  const src = fs.readFileSync(SCRIPT, 'utf8');
  const code = src.split('\n').filter((l) => !l.trim().startsWith('//')).join('\n');
  assert.ok(!/auth/i.test(code), 'oc_stats.mjs code must not mention an auth file');
  assert.ok(!/readdirSync|opendirSync|readFileSync/.test(code), 'oc_stats.mjs must not list or read other files');
});
