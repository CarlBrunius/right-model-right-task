// Dry run of oc_data_guard.js over a folder tree: how many files would the guard block, per top-level folder?
// Prints counts only (no file names, no tokens), so the output is safe to paste into any LLM conversation.
// Usage: node oc_data_guard_audit.mjs <folder> [--list]
//   --list also prints the path and shape name of every blocked file. File names can themselves contain
//   identifiers, so run --list in your own terminal only, never through Claude or another cloud model.
// Approximation: opencode's read tool may truncate long files, so a hit deep in a long file counts here even when
// a real read would stop before it.
import fs from 'node:fs';
import path from 'node:path';
import { loadConfig, scan, isContainer, isUnscannable } from './oc_data_guard.js';

const root = path.resolve(process.argv[2] ?? '.');
const list = process.argv.includes('--list');
const hits = [];
const cfg = loadConfig(undefined, [root]);
if (cfg.error) { console.log(`config error: ${cfg.error}`); process.exit(1); }

const MAX = 16 * 1024 * 1024;
const rows = new Map();   // top-level folder -> counts
const row = (top) => rows.get(top) ?? rows.set(top, { files: 0, clean: 0, blocked: 0, container: 0, unreadable: 0, shapes: {} }).get(top);

function walk(dir) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (e.name === '.git' || e.name === 'node_modules') continue;
    const p = path.join(dir, e.name);
    if (e.isDirectory()) { walk(p); continue; }
    const rel = path.relative(root, p);
    const r = row(rel.includes(path.sep) ? rel.split(path.sep)[0] : '(top level)');
    r.files++;
    if (isContainer(p, cfg.denyExt)) { r.container++; continue; }
    // unreadable = binary (PDF, image, NUL bytes): the read tool refuses it. Text over 16 MB is counted here too,
    // although the read tool would open (and truncate) it.
    if (isUnscannable(p) || fs.statSync(p).size > MAX) { r.unreadable++; continue; }
    const hit = scan(p, cfg.shapes) || scan(fs.readFileSync(p, 'utf8'), cfg.shapes);
    if (hit) {
      r.blocked++; r.shapes[hit.name] = (r.shapes[hit.name] ?? 0) + 1;
      if (list) hits.push(`${rel}\t${hit.name}`);
    } else r.clean++;
  }
}
walk(root);
console.log('folder\tfiles\tclean\tblocked\tcontainer\tunreadable\tblocked_by_shape');
for (const [top, r] of [...rows].sort()) {
  const shapes = Object.entries(r.shapes).map(([k, v]) => `${k}:${v}`).join(' ') || '-';
  console.log([top, r.files, r.clean, r.blocked, r.container, r.unreadable, shapes].join('\t'));
}
if (list) { console.log('\nblocked files (keep this list out of LLM conversations):'); for (const h of hits) console.log(h); }
