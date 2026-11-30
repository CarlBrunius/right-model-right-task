// Tests for gate_scan.mjs, the relay's send gate (Stage 2, Task 6). Run from the repo root:
//   node --test relay/node/test_gate_scan.mjs
// Every identifier here is synthetic: the shape XQ[0-9]{5}, which no real project uses, and a personnummer built at
// run time with the guard's own luhnOk (never typed in). Every test passes --policy and --allow pointing at temp
// files: nothing reads ~/.claude/llm-egress-policy.json or the real allow list.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { luhnOk } from '../../guard/oc_data_guard.js';

const SCRIPT = path.join(path.dirname(fileURLToPath(import.meta.url)), 'gate_scan.mjs');
const TOKEN = 'XQ12345';
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex');

// Every temp folder a test makes is removed when the file's tests end (pass or fail).
const TEMP_DIRS = [];
const tempDir = (prefix) => { const d = fs.mkdtempSync(path.join(os.tmpdir(), prefix)); TEMP_DIRS.push(d); return d; };
after(() => { for (const d of TEMP_DIRS) fs.rmSync(d, { recursive: true, force: true }); });

// The gate's verdict when its exit code and its JSON agree (0 pass, 1 hit with hits, 2 error), else a string that
// fails every comparison: node itself exits 1 when it cannot load the script, which must never read as a hit.
function verdict(r) {
  const s = r.out?.status;
  const ok = (r.code === 0 && s === 'pass') || (r.code === 1 && s === 'hit' && r.out.hits.length > 0) ||
    (r.code === 2 && s === 'error');
  return ok ? s : `inconsistent (exit ${r.code}, status ${s})`;
}

// A throwaway governed project (doc/identifiers.tsv with one shape), a policy listing it, an allow list with the
// header line vouched() skips, and helpers to write files, vouch for content, write a base manifest and run the gate.
function fixture({ shape = 'XQ[0-9]{5}' } = {}) {
  const dir = tempDir('gate-');
  const proj = path.join(dir, 'proj');
  fs.mkdirSync(path.join(proj, 'doc'), { recursive: true });
  fs.writeFileSync(path.join(proj, 'doc', 'identifiers.tsv'), `name\tpattern\nxq\t${shape}\n`);
  const policy = path.join(dir, 'policy.json');
  fs.writeFileSync(policy, JSON.stringify({ governed_projects: [proj], deny_extensions: ['.rds'] }));
  const allow = path.join(dir, 'allow.tsv');
  fs.writeFileSync(allow, 'sha256\tpath\tadded\n');
  const fx = {
    dir, proj, policy, allow,
    file(rel, content) {
      const f = path.join(dir, rel);
      fs.mkdirSync(path.dirname(f), { recursive: true });
      fs.writeFileSync(f, content);
      return f;
    },
    vouch(content) { fs.appendFileSync(allow, `${sha(content)}\t${path.join(dir, 'somewhere.txt')}\t2026-10-30T00:00:00Z\n`); },
    manifest(entries) {   // { 'R/a.R': <content at base>, ... }
      return fx.file('base_manifest.tsv', Object.entries(entries).map(([rel, c]) => `${rel}\t${sha(c)}\n`).join(''));
    },
    // args[0] is the mode; the session dirs, policy and allow file are added after it.
    run(args, { sessions = [proj], trusted = [], policyFile = policy } = {}) {
      const r = spawnSync(process.execPath, [SCRIPT, args[0], ...trusted.flatMap(s => ['--trusted-session-dir', s]),
        ...sessions.flatMap(s => ['--session-dir', s]), '--policy', policyFile, '--allow', allow, ...args.slice(1)],
      { encoding: 'utf8' });
      let out = null;
      try { out = JSON.parse(r.stdout); } catch { /* left null: the test fails on it */ }
      return { code: r.status, out, stdout: r.stdout, stderr: r.stderr };
    },
  };
  return fx;
}

// The text diff_text() writes (BASE line, log line, stat, then sections), with `sections` appended.
const PRE = ['BASE: 1111111  HEAD: 2222222', '', '2222222 round-1', '', ' R/a.R | 2 +-',
  ' 1 file changed, 1 insertion(+), 1 deletion(-)', '', ''].join('\n');
function section(file, lines, { a = `a/${file}`, b = `b/${file}`, header = `diff --git ${a} ${b}` } = {}) {
  return [header, 'index 1111111..2222222 100644', `--- ${a}`, `+++ ${b}`, '@@ -1,3 +1,3 @@', ...lines].join('\n') + '\n';
}
function diffRun(fx, text, { base = null } = {}) {
  const diff = fx.file('packet/DIFF.txt', text);
  const args = ['files', '--diff', diff];
  if (base) args.push('--manifest', fx.manifest(base));
  return fx.run(args);
}

// --- diff mode -----------------------------------------------------------------------------------------------------
test('clean diff passes', () => {
  const fx = fixture();
  const r = diffRun(fx, PRE + section('R/a.R', [' x <- 1', '-y <- 2', '+y <- 3']));
  assert.equal(verdict(r), 'pass');
  assert.deepEqual(r.out.hits, []);
});

test('hit in an added line of an unvouched file', () => {
  const fx = fixture();
  const r = diffRun(fx, PRE + section('R/a.R', [' x <- 1', '-y <- 2', `+y <- "${TOKEN}"`]));
  assert.equal(verdict(r), 'hit');
  assert.equal(r.out.status, 'hit');
  assert.equal(r.out.hits.length, 1);
  assert.equal(r.out.hits[0].shape, 'xq');
  assert.match(r.out.hits[0].file, /R\/a\.R/);
});

test('hit in a context line of a vouched-at-base file passes', () => {
  const fx = fixture();
  const base = `ctx ${TOKEN}\ny <- 2\n`;
  fx.vouch(base);
  const r = diffRun(fx, PRE + section('R/a.R', [` ctx ${TOKEN}`, '-y <- 2', '+y <- 3']), { base: { 'R/a.R': base } });
  assert.equal(verdict(r), 'pass', r.stdout);
  assert.equal(r.out.status, 'pass');
});

test('the same context line is a hit when the base content is not vouched', () => {
  const fx = fixture();
  const base = `ctx ${TOKEN}\ny <- 2\n`;   // in the manifest, but its sha is not in the allow list
  const r = diffRun(fx, PRE + section('R/a.R', [` ctx ${TOKEN}`, '-y <- 2', '+y <- 3']), { base: { 'R/a.R': base } });
  assert.equal(verdict(r), 'hit');
});

test('hit in an added line of a vouched-at-base file is a hit', () => {
  const fx = fixture();
  const base = 'x <- 1\ny <- 2\n';
  fx.vouch(base);
  const r = diffRun(fx, PRE + section('R/a.R', [' x <- 1', '-y <- 2', `+y <- "${TOKEN}"`]), { base: { 'R/a.R': base } });
  assert.equal(verdict(r), 'hit');
  assert.equal(r.out.hits[0].shape, 'xq');
});

test('hit in a removed line of an unvouched file is a hit', () => {
  const fx = fixture();
  const r = diffRun(fx, PRE + section('R/a.R', [' x <- 1', `-y <- "${TOKEN}"`, '+y <- 3']));
  assert.equal(verdict(r), 'hit');
});

test('hit in a context line of an unvouched file is a hit', () => {
  const fx = fixture();
  const r = diffRun(fx, PRE + section('R/a.R', [` x <- "${TOKEN}"`, '-y <- 2', '+y <- 3']));
  assert.equal(verdict(r), 'hit');
});

test('hit in a diff header path is a hit', () => {
  const fx = fixture();
  const r = diffRun(fx, PRE + section(`R/${TOKEN}.R`, [' x <- 1', '-y <- 2', '+y <- 3']));
  assert.equal(verdict(r), 'hit');
  // T6.4: a header-path hit reports the file path (it goes only to logs/gate_hits.tsv).
  assert.match(r.out.hits[0].file, new RegExp(`R/${TOKEN}\\.R`));
});

test('hit in the stat section is a hit', () => {
  const fx = fixture();
  const pre = PRE.replace(' R/a.R | 2 +-', ` R/a.R | 2 +-\n R/${TOKEN}.md | 1 +`);
  const r = diffRun(fx, pre + section('R/a.R', [' x <- 1', '-y <- 2', '+y <- 3']));
  assert.equal(verdict(r), 'hit');
});

test('a new file copied from a vouched file is still scanned', () => {
  const fx = fixture();
  const base = `v ${TOKEN}\n`;
  fx.vouch(base);
  const copy = ['diff --git a/R/copy.R b/R/copy.R', 'new file mode 100644', 'index 0000000..2222222',
    '--- /dev/null', '+++ b/R/copy.R', '@@ -0,0 +1 @@', `+v ${TOKEN}`].join('\n') + '\n';
  const r = diffRun(fx, PRE + copy, { base: { 'R/a.R': base } });   // no base entry for R/copy.R
  assert.equal(verdict(r), 'hit');
  assert.match(r.out.hits[0].file, /R\/copy\.R/);
});

test('gate catches a hit on a CRLF line', () => {
  // T6.4: the shape is anchored at the line end, so "XQ12345\r" only matches once the CR is stripped.
  const fx = fixture({ shape: 'XQ[0-9]{5}$' });
  const r = diffRun(fx, PRE + section('R/a.R', [' x <- 1', '-y <- 2']) + `+x ${TOKEN}\r\n+z <- 4\r\n`);
  assert.equal(verdict(r), 'hit', r.stdout);
  assert.equal(r.out.hits[0].shape, 'xq');
});

test('a CRLF diff of a vouched-at-base file still reads its paths', () => {
  // The CR is stripped before the ---/+++ names are read; otherwise "R/a.R\r" is not in the manifest (a false hit).
  const fx = fixture();
  const base = `ctx ${TOKEN}\ny <- 2\n`;
  fx.vouch(base);
  const text = (PRE + section('R/a.R', [` ctx ${TOKEN}`, '-y <- 2', '+y <- 3'])).replaceAll('\n', '\r\n');
  assert.equal(verdict(diffRun(fx, text, { base: { 'R/a.R': base } })), 'pass');
});

test('a CRLF packet file is scanned line by line', () => {
  const fx = fixture({ shape: 'XQ[0-9]{5}$' });
  const f = fx.file('packet/REPORT.md', `a ${TOKEN}\r\nb\r\n`);
  assert.equal(verdict(fx.run(['files', f])), 'hit');
});

test('a section with two --- lines is not vouched', () => {
  const fx = fixture();
  const base = `ctx ${TOKEN}\n`;
  fx.vouch(base);
  const text = ['diff --git a/R/v.R b/R/v.R', '--- a/R/u.R', '--- a/R/v.R', '+++ b/R/v.R', '@@ -1,2 +1,2 @@',
    ` ctx ${TOKEN}`, '+y'].join('\n') + '\n';
  assert.equal(verdict(diffRun(fx, PRE + text, { base: { 'R/v.R': base } })), 'hit');
});

test('a content line that looks like a header cannot make an unvouched file vouched', () => {
  // A5: after the first @@, "--- a/..." and "+++ b/..." are content lines, never the section's paths.
  const fx = fixture();
  const base = 'v <- 1\n';
  fx.vouch(base);
  const text = ['diff --git a/R/u.R b/R/u.R', 'index 1111111..2222222 100644', '--- a/R/u.R', '+++ b/R/u.R',
    '@@ -1,4 +1,4 @@', '--- a/R/v.R', '+++ b/R/v.R', ` ctx ${TOKEN}`, ' z'].join('\n') + '\n';
  const r = diffRun(fx, PRE + text, { base: { 'R/v.R': base } });
  assert.equal(verdict(r), 'hit');
});

test('a header whose --- path does not match its diff --git line is not vouched', () => {
  const fx = fixture();
  const base = `ctx ${TOKEN}\n`;
  fx.vouch(base);
  const text = section('R/v.R', [` ctx ${TOKEN}`, '+y'], { header: 'diff --git a/R/u.R b/R/u.R' });
  const r = diffRun(fx, PRE + text, { base: { 'R/v.R': base } });
  assert.equal(verdict(r), 'hit');
});

test('without a/ b/ prefixes (diff.noprefix) nothing is vouched', () => {
  const fx = fixture();
  const base = `ctx ${TOKEN}\n`;
  fx.vouch(base);
  // A file at a/R/v.R shown without prefixes: "--- a/R/v.R" must not be read as R/v.R.
  const text = section('R/v.R', [` ctx ${TOKEN}`, '+y'], { a: 'a/R/v.R', b: 'a/R/v.R' });
  const r = diffRun(fx, PRE + text, { base: { 'R/v.R': base } });
  assert.equal(verdict(r), 'hit');
});

test('binary sections send only their header, which is scanned', () => {
  const fx = fixture();
  const bin = ['diff --git a/fig/p.png b/fig/p.png', 'index 1111111..2222222 100644',
    'Binary files a/fig/p.png and b/fig/p.png differ'].join('\n') + '\n';
  assert.equal(verdict(diffRun(fx, PRE + bin)), 'pass');
  assert.equal(verdict(diffRun(fx, PRE + bin.replaceAll('p.png', `${TOKEN}.png`))), 'hit');
});

// Real git output (T6.2): paths git C-quotes ("q\"uote.R", "b\\sl.R"), a path with a space (git adds a tab after it
// on the ---/+++ lines) and a non-ASCII path (left alone with core.quotepath=false). Each file's base content holds
// the token on a context line and is vouched, so the diff passes only if every path is read back correctly.
function gitRepoDiff() {
  const dir = tempDir('gate-git-');
  const git = (args, input) => {
    const r = spawnSync('git', ['-c', 'core.protectNTFS=false', '-c', 'core.quotepath=false', '-c', 'user.name=t',
      '-c', 'user.email=t@example.invalid', '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=NUL', ...args],
    { cwd: dir, input, encoding: 'utf8' });
    assert.equal(r.status, 0, r.stderr);
    return r.stdout.trim();
  };
  git(['init', '-q']);
  const names = ['q"uote.R', 'b\\sl.R', 'sp ace.R', 'R/åäö.R'];
  const before = `ctx ${TOKEN}\ny <- 2\n`, after = `ctx ${TOKEN}\ny <- 3\n`;
  const commit = (content, parent) => {
    const blob = git(['hash-object', '-w', '--stdin'], content);
    for (const n of names) git(['update-index', '--add', '--cacheinfo', `100644,${blob},${n}`]);
    return git(['commit-tree', git(['write-tree']), ...(parent ? ['-p', parent] : []), '-m', 'c']);
  };
  const c1 = commit(before), c2 = commit(after, c1);
  const diff = git(['diff', '-U15', '--no-color', '--no-ext-diff', '--no-textconv', '--no-renames', c1, c2]);
  return { names, before, diff: `${PRE}${diff}\n` };
}

test('paths git quotes, or ends with a tab, are read back from real git output', () => {
  const fx = fixture();
  const g = gitRepoDiff();
  assert.match(g.diff, /"a\/q\\"uote\.R"/);          // the fixture really produced quoted paths
  assert.match(g.diff, /--- a\/sp ace\.R\t/);
  const base = Object.fromEntries(g.names.map(n => [n, g.before]));
  assert.equal(verdict(diffRun(fx, g.diff)), 'hit');   // nothing vouched: the context lines are hits
  fx.vouch(g.before);
  const r = diffRun(fx, g.diff, { base });
  assert.equal(verdict(r), 'pass', r.stdout);
});

test('a diff-section hit carries the base-manifest sha of its file, and no lf_sha; a new file carries neither', () => {
  const fx = fixture();
  const base = `old ${TOKEN}\n`;
  const r = diffRun(fx, PRE + section('R/a.R', [' x <- 1', `-y ${TOKEN}`, '+y <- 3']), { base: { 'R/a.R': base } });
  assert.equal(verdict(r), 'hit', r.stdout);
  assert.equal(r.out.hits.length, 1);
  assert.match(r.out.hits[0].file, /R\/a\.R/);
  assert.equal(r.out.hits[0].sha, sha(base));                    // the base-manifest sha of the section's file
  assert.equal(r.out.hits[0].lf_sha, undefined);
  const nf = ['diff --git a/R/new.R b/R/new.R', 'new file mode 100644', 'index 0000000..2222222',
    '--- /dev/null', '+++ b/R/new.R', '@@ -0,0 +1 @@', `+n ${TOKEN}`].join('\n') + '\n';
  const r2 = diffRun(fx, PRE + nf, { base: { 'R/a.R': base } });
  assert.equal(verdict(r2), 'hit', r2.stdout);
  assert.match(r2.out.hits[0].file, /R\/new\.R/);
  assert.equal(r2.out.hits[0].sha, undefined);                   // not in the manifest: neither sha
  assert.equal(r2.out.hits[0].lf_sha, undefined);
});

test('the preamble hit carries no sha', () => {
  const fx = fixture();
  const pre = PRE.replace('BASE: 1111111  HEAD: 2222222', `BASE: 1111111  HEAD: ${TOKEN}222`);
  const r = diffRun(fx, pre + section('R/a.R', [' x <- 1', '-y <- 2', '+y <- 3']));
  assert.equal(verdict(r), 'hit', r.stdout);
  assert.equal(r.out.hits.length, 1);
  assert.match(r.out.hits[0].file, /BASE line, log and stat/);
  assert.equal(r.out.hits[0].sha, undefined);
  assert.equal(r.out.hits[0].lf_sha, undefined);
});

// --- files mode ----------------------------------------------------------------------------------------------------
test('a vouched packet file is skipped, an unvouched one with a hit is a hit', () => {
  const fx = fixture();
  const vouchedText = `notes ${TOKEN}\n`;
  fx.vouch(vouchedText);
  const a = fx.file('packet/BRIEF.md', vouchedText);
  const b = fx.file('packet/REPORT.md', `report ${TOKEN} ok\n`);
  const r = fx.run(['files', a, b]);
  assert.equal(verdict(r), 'hit');
  assert.deepEqual(r.out.hits.map(h => h.file), [b]);
  assert.deepEqual(r.out.files.map(f => f.sha), [sha(vouchedText), sha(`report ${TOKEN} ok\n`)]);
});

test('a packet-file hit carries sha and lf_sha', () => {
  const fx = fixture();
  const crlf = `x ${TOKEN}\r\ny\r\n`;
  const f = fx.file('packet/REPORT.md', crlf);
  const r = fx.run(['files', f]);
  assert.equal(verdict(r), 'hit', r.stdout);
  assert.equal(r.out.hits.length, 1);
  assert.equal(r.out.hits[0].file, f);
  assert.equal(r.out.hits[0].sha, sha(crlf));
  assert.equal(r.out.hits[0].lf_sha, sha(crlf.replaceAll('\r\n', '\n')));
});

test('a hit on the diff file name carries that file\'s own sha and lf_sha', () => {
  const fx = fixture();
  const text = PRE;
  const diff = fx.file('packet/XQ12345_diff.txt', text);
  const r = fx.run(['files', '--diff', diff]);
  assert.equal(verdict(r), 'hit', r.stdout);
  const h = r.out.hits.find((x) => x.file === diff);
  assert.ok(h, 'the diff file name is a hit');
  assert.equal(h.shape, 'xq');
  assert.equal(h.sha, sha(text));
  assert.equal(h.lf_sha, sha(text.replaceAll('\r\n', '\n')));
  assert.deepEqual(r.out.files.map(f => f.sha), [sha(text)]);   // the scanned-files list agrees
});

function syntheticPersonnummer() {
  for (let c = 0; c < 10; c++) if (luhnOk(`121212121${c}`)) return `121212-121${c}`;
  throw new Error('no check digit');
}

test('a synthetic Luhn-valid personnummer outside governed dirs is a hit', () => {
  const fx = fixture();
  const pnr = syntheticPersonnummer();
  const plain = path.dirname(fx.file('plain/x.txt', 'x'));
  const f = fx.file('packet/PROMPT.md', `subject ${pnr} visited\n`);
  const r = fx.run(['files', f], { sessions: [plain] });
  assert.equal(verdict(r), 'hit');
  assert.equal(r.out.hits[0].shape, 'personnummer');
  assert.ok(!r.stdout.includes(pnr.slice(0, 6)));
});

test('a review tree that plants sync.conf cannot switch the personnummer check off', () => {
  // The review tree is a session dir; with sync.conf and an empty identifiers.tsv it reads as a governed project,
  // and loadConfig() drops the personnummer floor when any session dir is governed. The gate unions per-dir configs.
  const fx = fixture();
  const pnr = syntheticPersonnummer();
  const plain = path.dirname(fx.file('src/x.txt', 'x'));
  fx.file('review/sync.conf', 'push_dirs = R\n');
  const review = path.dirname(fx.file('review/doc/identifiers.tsv', 'name\tpattern\n'));
  const f = fx.file('packet/PROMPT.md', `subject ${pnr} visited\n`);
  const r = fx.run(['files', f], { sessions: [plain, path.dirname(review)] });
  assert.equal(verdict(r), 'hit', r.stdout);
  assert.equal(r.out.hits[0].shape, 'personnummer');
});

test('a container or binary file in a packet is a hit', () => {
  const fx = fixture();
  assert.equal(verdict(fx.run(['files', fx.file('packet/x.rds', 'data')])), 'hit');
  assert.equal(verdict(fx.run(['files', fx.file('packet/y.txt', Buffer.from([65, 0, 66]))])), 'hit');
  // A NUL byte past the first 8 KB (the guard's isUnscannable() reads only those) is still found.
  const late = Buffer.concat([Buffer.alloc(9000, 97), Buffer.from([0, 66])]);
  assert.equal(verdict(fx.run(['files', fx.file('packet/z.txt', late)])), 'hit');
});

test('missing policy file is an error with exit 2', () => {
  const fx = fixture();
  const f = fx.file('packet/PROMPT.md', 'clean\n');
  const r = fx.run(['files', f], { policyFile: path.join(fx.dir, 'no-such-policy.json') });
  assert.equal(verdict(r), 'error');
  assert.equal(r.code, 2);
  assert.match(r.out.error, /policy/);
});

test('an unreadable packet file, a bad option or a malformed manifest is an error with exit 2', () => {
  const fx = fixture();
  assert.equal(verdict(fx.run(['files', path.join(fx.dir, 'packet', 'absent.md')])), 'error');
  assert.equal(verdict(fx.run(['files', '--bogus', fx.file('packet/a.md', 'x')])), 'error');
  const diff = fx.file('packet/DIFF.txt', PRE);
  assert.equal(verdict(fx.run(['files', '--diff', diff, '--manifest', fx.file('bad.tsv', 'R/a.R\tnot-a-sha\n')])), 'error');
  assert.equal(verdict(fx.run(['files', '--diff', diff, '--manifest', path.join(fx.dir, 'none.tsv')])), 'error');
  assert.equal(verdict(fx.run(['files', '--diff', diff])), 'pass');   // the same diff is fine without a manifest
});

// --- tree mode -----------------------------------------------------------------------------------------------------
test('tree mode writes the manifest and counts a container as a hit', () => {
  const fx = fixture();
  const contents = { 'a.txt': 'clean\n', 'sub/b.txt': 'also clean\n', 'data.rds': 'raw', 'fig.png': 'png' };
  for (const [rel, c] of Object.entries(contents)) fx.file(`tree/${rel}`, c);
  fx.file(`tree/.git/x`, `${TOKEN}\n`);               // skipped
  fx.file(`tree/node_modules/m/y.txt`, `${TOKEN}\n`);  // skipped at base
  const out = path.join(fx.dir, 'manifest.tsv');
  const r = fx.run(['tree', path.join(fx.dir, 'tree'), '--manifest-out', out]);
  assert.equal(verdict(r), 'hit', r.stdout);
  assert.deepEqual(r.out.hits.map(h => h.file), ['data.rds']);
  assert.equal(r.out.unscannable, 1);
  const lines = fs.readFileSync(out, 'utf8').trimEnd().split('\n').sort();
  assert.deepEqual(lines, Object.entries(contents).map(([rel, c]) => `${rel}\t${sha(c)}`).sort());
});

test('tree mode: a text hit in a file or its path is a hit; a vouched file is skipped', () => {
  const fx = fixture();
  fx.file('tree/R/a.R', `id <- "${TOKEN}"\n`);
  fx.file(`tree/R/${TOKEN}.R`, 'x <- 1\n');
  const v = `v ${TOKEN}\n`;
  fx.vouch(v);
  fx.file('tree/R/vouched.R', v);
  const r = fx.run(['tree', path.join(fx.dir, 'tree'), '--manifest-out', path.join(fx.dir, 'm.tsv')]);
  assert.deepEqual(r.out.hits.map(h => h.file).sort(), [`R/${TOKEN}.R`, 'R/a.R']);
});

test('changed-only tree mode scans new and changed files and treats a new unscannable file as a hit', () => {
  // T6.1: unchanged files (same path and sha as base_manifest.tsv) are skipped; node_modules is not skipped here.
  const fx = fixture();
  const baseText = `old ${TOKEN}\n`;
  const t = (rel, c) => fx.file(`tree/${rel}`, c);
  t('R/same.R', baseText);
  t('R/clean.R', 'x <- 2\n');
  const manifest = fx.manifest({ 'R/same.R': baseText, 'R/clean.R': 'x <- 1\n' });
  const run = () => fx.run(['tree', path.join(fx.dir, 'tree'), '--changed-only', '--manifest', manifest,
    '--unscannable-is-hit']);
  let r = run();
  assert.equal(verdict(r), 'pass', r.stdout);
  t('R/clean.R', `x <- "${TOKEN}"\n`);                   // changed since base
  t('node_modules/m/y.txt', `${TOKEN}\n`);               // new, under node_modules
  t('doc/fig.pdf', 'pdf');                               // new, unscannable
  r = run();
  assert.equal(verdict(r), 'hit');
  assert.deepEqual(r.out.hits.map(h => h.file).sort(), ['R/clean.R', 'doc/fig.pdf', 'node_modules/m/y.txt']);
});

test('a tree hit carries the sha and lf_sha of the bytes scanned', () => {
  const fx = fixture();
  const lf = `id <- "${TOKEN}"\n`;
  const crlf = lf.replaceAll('\n', '\r\n');
  fx.file('tree/lf.R', lf);
  fx.file('tree/crlf.R', crlf);
  const r = fx.run(['tree', path.join(fx.dir, 'tree'), '--manifest-out', path.join(fx.dir, 'm.tsv')]);
  assert.equal(verdict(r), 'hit', r.stdout);
  const h = (name) => r.out.hits.find((x) => x.file === name);
  assert.deepEqual(Object.keys(h('lf.R')).sort(), ['file', 'lf_sha', 'sha', 'shape']);
  assert.equal(h('lf.R').sha, sha(lf));
  assert.equal(h('lf.R').lf_sha, sha(lf));                       // no CRLF: the two agree
  assert.equal(h('crlf.R').sha, sha(crlf));
  assert.equal(h('crlf.R').lf_sha, sha(lf));                     // the LF form of the bytes scanned
});

// --- output hygiene ------------------------------------------------------------------------------------------------
test('output never contains the matched token', () => {
  const fx = fixture();
  const f = fx.file('packet/REPORT.md', `x ${TOKEN} y\n`);
  const r1 = fx.run(['files', f]);
  const r2 = diffRun(fx, PRE + section('R/a.R', [` c ${TOKEN}`, `-r ${TOKEN}`, `+a ${TOKEN}`]));
  for (const r of [r1, r2]) {
    assert.equal(verdict(r), 'hit');
    assert.ok(!r.stdout.includes(TOKEN), r.stdout);
  }
  assert.deepEqual(Object.keys(r1.out.hits[0]).sort(), ['file', 'lf_sha', 'sha', 'shape']);   // a scanned file
  assert.deepEqual(Object.keys(r2.out.hits[0]).sort(), ['file', 'shape']);   // a diff-section hit, no manifest
});

// Ruling I1. A review tree is a session dir and Qwen can write its doc/identifiers.tsv: shape names and load errors
// from it must not reach stdout.
function plantedReview(fx, identifiers) {
  fx.file('review/sync.conf', 'push_dirs = R\n');
  fx.file('review/doc/identifiers.tsv', identifiers);
  return path.join(fx.dir, 'review');
}

test('probe P1 (A7): a planted shape name prints as the fixed label withheld, never as itself or an index', () => {
  const fx = fixture();
  const review = plantedReview(fx, 'name\tpattern\nXQ54321\tx <- \nbad name!\tzz[0-9]\nSmith1970\tqq[0-9]\n');
  const r1 = fx.run(['files', fx.file('packet/a.R', 'x <- 1\n')], { sessions: [fx.proj, review] });
  const r2 = fx.run(['files', fx.file('packet/b.R', 'zz9\n')], { sessions: [fx.proj, review] });
  const r3 = fx.run(['files', fx.file('packet/d.R', 'qq9\n')], { sessions: [fx.proj, review] });   // a safe name, but planted
  for (const r of [r1, r2, r3]) {
    assert.equal(verdict(r), 'hit', r.stdout);
    assert.equal(r.out.hits[0].shape, 'withheld');
    assert.ok(!r.stdout.includes('XQ54321') && !r.stdout.includes('bad name') && !r.stdout.includes('Smith1970'), r.stdout);
  }
  // a safe name from a trusted source (here the policy's governed project) that matches no shape is printed as it is
  assert.equal(fx.run(['files', fx.file('packet/c.R', `${TOKEN}\n`)], { sessions: [fx.proj, review] }).out.hits[0].shape, 'xq');
});

test('A7: a source repository given as --trusted-session-dir prints its own shape names; as --session-dir it does not', () => {
  const fx = fixture();
  const src = path.join(fx.dir, 'src');                      // not in the policy: its shapes are trusted only when named so
  fx.file('src/doc/identifiers.tsv', 'name\tpattern\nsrcid\tSRC[0-9]{4}\n');
  const f = fx.file('packet/e.R', 'id <- "SRC1234"\n');
  const trusted = fx.run(['files', f], { sessions: [], trusted: [src] });
  assert.equal(verdict(trusted), 'hit', trusted.stdout);
  assert.equal(trusted.out.hits[0].shape, 'srcid');
  const untrusted = fx.run(['files', f], { sessions: [src] });
  assert.equal(verdict(untrusted), 'hit', untrusted.stdout);
  assert.equal(untrusted.out.hits[0].shape, 'withheld');
  // the review tree planting the trusted name with a catch-all pattern gains nothing: the catch-all matches the name
  // itself, so every shape of that name prints as withheld (more withholding, never a planted name)
  const review = plantedReview(fx, 'name\tpattern\nsrcid\t.\n');
  const both = fx.run(['files', fx.file('packet/g.R', 'clean\n')], { sessions: [review], trusted: [src] });
  assert.equal(verdict(both), 'hit', both.stdout);
  assert.equal(both.out.hits[0].shape, 'withheld');
  // a planted name equal to a trusted one, with a narrow pattern, prints the trusted name only (no new information)
  const review2 = plantedReview(fx, 'name\tpattern\nsrcid\tZZ[0-9]{3}\n');
  const narrow = fx.run(['files', fx.file('packet/h.R', 'ZZ123\n')], { sessions: [review2], trusted: [src] });
  assert.equal(narrow.out.hits[0].shape, 'srcid');
});

test('probe P2: a planted shape that will not compile gives a fixed error; the pattern goes to stderr only', () => {
  const fx = fixture();
  const review = plantedReview(fx, 'name\tpattern\nXQ54321\t(XQ67890\n');
  const r = fx.run(['files', fx.file('packet/a.md', 'clean\n')], { sessions: [fx.proj, review] });
  assert.equal(verdict(r), 'error');
  assert.equal(r.out.error, 'shapes failed to load');
  assert.ok(!r.stdout.includes('XQ54321') && !r.stdout.includes('XQ67890'), r.stdout);
  assert.match(r.stderr, /will not compile/);
});

test('every error on stdout comes from the closed list', () => {
  const fx = fixture();
  const absent = path.join(fx.dir, `${TOKEN}-absent.md`);
  const cases = [
    [fx.run(['files', absent]), 'file unreadable'],
    [fx.run(['files', fx.file('p.md', 'x')], { policyFile: path.join(fx.dir, 'none.json') }), 'policy failed to load'],
    [fx.run(['files', `--bogus-${TOKEN}`, fx.file('q.md', 'x')]), 'bad arguments'],
    [fx.run(['files', '--diff', fx.file('d.txt', PRE), '--manifest', fx.file('m.tsv', `${TOKEN}\tnot-a-sha\n`)]),
      'manifest unreadable or malformed'],
  ];
  for (const [r, msg] of cases) {
    assert.equal(verdict(r), 'error');
    assert.equal(r.out.error, msg);
    assert.ok(!r.stdout.includes(TOKEN), r.stdout);
  }
});

// M3: the deletion branch of the vouched-at-base check (+++ /dev/null), plain and quoted.
function deletion(a) {
  const b = a.startsWith('"') ? `"b/${a.slice(3)}` : `b/${a.slice(2)}`;
  return [`diff --git ${a} ${b}`, 'deleted file mode 100644', 'index 1111111..0000000', `--- ${a}`, '+++ /dev/null',
    '@@ -1,2 +0,0 @@', `-ctx ${TOKEN}`, '-y <- 2'].join('\n') + '\n';
}

test('a deleted vouched file passes; a deleted unvouched file with a hit in a - line is a hit', () => {
  const fx = fixture();
  const base = `ctx ${TOKEN}\ny <- 2\n`;
  const text = PRE + deletion('a/R/a.R') + deletion('"a/q\\"uote.R"');
  assert.equal(verdict(diffRun(fx, text, { base: { 'R/a.R': base, 'q"uote.R': base } })), 'hit');
  fx.vouch(base);
  const r = diffRun(fx, text, { base: { 'R/a.R': base, 'q"uote.R': base } });
  assert.equal(verdict(r), 'pass', r.stdout);
  // only one of the two vouched: the other one's - line is a hit
  const r2 = diffRun(fx, text, { base: { 'R/a.R': base } });
  assert.equal(verdict(r2), 'hit');
  assert.deepEqual(r2.out.hits.map(h => h.file.replace(/^.* > /, '')), ['q"uote.R']);
});

test('M4: a section header other than diff --git makes the whole diff an error', () => {
  const fx = fixture();
  const base = 'x <- 1\n';
  fx.vouch(base);
  const cc = ['diff --cc R/m.R', 'index 1111111,2222222..3333333', '--- a/R/m.R', '+++ b/R/m.R', '@@@ -1,1 -1,1 +1,2 @@@',
    `+ id <- "${TOKEN}"`].join('\n') + '\n';
  const r = diffRun(fx, PRE + section('R/a.R', [' x <- 1', '+y <- 2']) + cc, { base: { 'R/a.R': base } });
  assert.equal(verdict(r), 'error');
  assert.equal(r.out.error, 'diff holds a section header other than diff --git');
});

test('M6: a notebook is unscannable: counted at base, a hit when new or changed, a hit in a packet', () => {
  const fx = fixture();
  const nb = JSON.stringify({ cells: [{ cell_type: 'code', source: ['x <- 1'], outputs: [] }] });
  fx.file('tree/a.ipynb', nb);
  const tree = path.join(fx.dir, 'tree');
  const base = fx.run(['tree', tree, '--manifest-out', path.join(fx.dir, 'm.tsv')]);
  assert.equal(verdict(base), 'pass');
  assert.equal(base.out.unscannable, 1);
  fx.file('tree/b.ipynb', nb);
  const changed = fx.run(['tree', tree, '--changed-only', '--manifest', path.join(fx.dir, 'm.tsv'), '--unscannable-is-hit']);
  assert.equal(verdict(changed), 'hit');
  assert.deepEqual(changed.out.hits, [{ file: 'b.ipynb', shape: 'unscannable', sha: sha(nb), lf_sha: sha(nb) }]);
  assert.equal(verdict(fx.run(['files', fx.file('packet/c.IPYNB', nb)])), 'hit');
});
