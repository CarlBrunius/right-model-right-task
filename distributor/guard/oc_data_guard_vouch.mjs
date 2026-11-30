// Vouch for a file so oc_data_guard.js lets opencode's read tool open it (binaries included) without the scan.
// Run by the opencode command /vouch (~/.config/opencode/commands/vouch.md); Carl confirms each vouch in a Windows
// dialog, because a tool call from the model could run this script too. Usage: node oc_data_guard_vouch.mjs <file>
// Prints no path (file names can contain identifiers, and this output goes into the opencode prompt).
// To withdraw a vouch, delete its line from %LOCALAPPDATA%\llm-relay\guard\oc_data_guard_allow.tsv in a text editor.
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import crypto from 'node:crypto';
import { ALLOW_FILE, sha256File, isVouched, vouched } from './oc_data_guard.js';

const DIALOG = [
  'Add-Type -AssemblyName System.Windows.Forms',
  '$m = "Vouch that this file holds no personal data, so opencode may send it to OpenLLM?`n`n" + $env:OCDG_PATH + ' +
    '"`n`nClick Yes only if YOU just typed /vouch."',
  "$r = [System.Windows.Forms.MessageBox]::Show($m, 'Data guard: vouch for a file', 'YesNo', 'Warning', 'Button2', 'DefaultDesktopOnly')",
  "if ($r -eq 'Yes') { exit 0 } else { exit 1 }",
].join('; ');

async function dialogConfirm(abs) {
  const r = spawnSync('powershell.exe', ['-NoProfile', '-Command', DIALOG],
    { env: { ...process.env, OCDG_PATH: abs }, timeout: 120000, windowsHide: true });
  return r.status === 0;
}

export async function addVouch(file, { allowFile = ALLOW_FILE, confirm = dialogConfirm, cwd = process.cwd() } = {}) {
  const abs = path.resolve(cwd, file);
  if (!fs.existsSync(abs) || !fs.statSync(abs).isFile()) return { ok: false, message: 'Not vouched: no such file.' };
  const sha = sha256File(abs);
  // A CRLF checkout (core.autocrlf=true) differs byte-wise from what git commits and what the relay's clone holds
  // (core.autocrlf=false), and the relay's gate matches vouches by sha only: record the LF form's sha too.
  const buf = fs.readFileSync(abs);
  const lfSha = buf.includes('\r\n')
    ? crypto.createHash('sha256').update(Buffer.from(buf.toString('latin1').replace(/\r\n/g, '\n'), 'latin1')).digest('hex')
    : null;
  const have = vouched(allowFile).shas;
  if (isVouched(abs, allowFile) && (!lfSha || have.has(lfSha))) {
    return { ok: true, message: `Already vouched (sha256 ${sha.slice(0, 12)}); nothing to confirm.` };
  }
  if (!(await confirm(abs, sha))) return { ok: false, message: 'Not vouched: not confirmed in the dialog.' };
  if (!fs.existsSync(allowFile)) {
    fs.mkdirSync(path.dirname(allowFile), { recursive: true });
    fs.writeFileSync(allowFile, 'sha256\tpath\tadded\n');
  }
  const added = new Date().toISOString();
  for (const s of [sha, lfSha]) if (s && !have.has(s)) fs.appendFileSync(allowFile, `${s}\t${abs}\t${added}\n`);
  return { ok: true, message: `Vouched: 1 file (sha256 ${sha.slice(0, 12)}). The read tool may open it while its content is unchanged.` };
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const file = process.argv.slice(2).join(' ').trim();
  // Always exit 0: opencode appears to drop a command's shell output on a non-zero exit (2026-10-24: after a No,
  // the model saw nothing), and the message itself says whether the vouch was recorded.
  console.log(file ? (await addVouch(file)).message : 'Usage: /vouch <path to the file>');
}
