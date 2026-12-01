// Try the send gate on a throwaway fake governed project (any OS, Node 22 or newer, no install).
//
//   node guardrails/try_gate.mjs            (from the repository's top folder)
//
// It makes a temporary folder with a fake governed project (doc/identifiers.tsv declares the identifier shape
// XQ plus five digits), a policy file that lists that project, and four notes to scan:
//   - inside the project: one with a fake identifier (XQ12345), one with Skatteverket's public example personnummer;
//   - in another folder: one with the same example personnummer, and a clean one.
// Expected: the fake ID is a hit (shape xq); the personnummer passes inside the governed project (only the project's
// own shapes count there) and is a hit outside it; the clean note passes.
// Then it runs the relay's real send gate (distributor/relay/node/gate_scan.mjs) on each file and prints the verdict.
// The gate never prints the matched text, only the file and the shape's name. Nothing outside the temporary folder is
// read or written, and the folder is deleted at the end. Change the notes, the shape or the policy to red-team the gate.
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const gate = path.join(here, '..', 'distributor', 'relay', 'node', 'gate_scan.mjs');

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'try-gate-'));
try {
  const proj = path.join(dir, 'fake-project');
  fs.mkdirSync(path.join(proj, 'doc'), { recursive: true });
  fs.writeFileSync(path.join(proj, 'doc', 'identifiers.tsv'), 'name\tpattern\nxq\tXQ[0-9]{5}\n');
  const policy = path.join(dir, 'policy.json');
  fs.writeFileSync(policy, JSON.stringify({ governed_projects: [proj], deny_extensions: ['.rds'] }));
  const allow = path.join(dir, 'allow.tsv');
  fs.writeFileSync(allow, 'sha256\tpath\tadded\n');

  // Each note is scanned as if an agent's session were working in the note's own folder: inside a governed project
  // the project's own shapes are the authority, outside one the personnummer check applies.
  const other = path.join(dir, 'other-folder');
  const notes = [
    ['fake-project/notes-with-fake-id.txt', 'Sample XQ12345 had a low reading.\n', proj],
    ['fake-project/notes-with-example-pnr.txt', 'Example number from Skatteverket: ' + '811218' + '-' + '9876' + '\n', proj],
    ['other-folder/notes-with-example-pnr.txt', 'Example number from Skatteverket: ' + '811218' + '-' + '9876' + '\n', other],
    ['other-folder/clean-note.txt', 'Mean age 54, 120 samples, all synthetic.\n', other],
  ];
  for (const [rel, text, session] of notes) {
    const f = path.join(dir, rel);
    fs.mkdirSync(path.dirname(f), { recursive: true });
    fs.writeFileSync(f, text);
    const r = spawnSync(process.execPath, [gate, 'files', '--session-dir', session, '--policy', policy, '--allow', allow, '--', f],
                        { encoding: 'utf8' });
    let out;
    try { out = JSON.parse(r.stdout.trim().split('\n').pop()); } catch { out = { status: `unreadable (exit ${r.status})` }; }
    const shapes = (out.hits || []).map(h => h.shape).join(', ');
    console.log(`${rel.padEnd(40)} ${String(out.status).padEnd(6)} ${shapes ? 'shape: ' + shapes : ''}`);
  }
} finally {
  fs.rmSync(dir, { recursive: true, force: true });
}
