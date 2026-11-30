// Stage 2 (Task 7): usage and final report of one opencode round. A port of Stage 1's oc_stats.js with two changes:
// the outside-path pattern is an argument, and one column is added (guard_blocks). Ported to opencode 2.3's storage
// on 2026-11-24 (opencode 2 no longer writes the session/message/part tables): sessions are in session_v2, messages
// in session_message (type user / assistant / idle, JSON data); an assistant message's data holds tokens, finish and
// a `content` list of items ({type: 'text'}, {type: 'reasoning'}, {type: 'tool', name, state}). A database without
// those tables, or with session_part rows for the round (opencode 2.4 moves items there), gives a "?" row with finish
// unsupported_schema: never silent zeros.
// Usage: node oc_stats.mjs <directory> <t0_epoch_ms> <report_out> <outside_regex> [session_id]
// The round's session is a root session (no parent_id): opencode's subagent tool runs subagents in child sessions
// of the caller, and those are never the round's own. Without a session id: the OLDEST root session in <directory>
// created at or after t0 (the relay's call starts first; a nested `opencode run` from Qwen's shell starts later).
// With one (a continued or resumed round): that session, which must be a root session in <directory>. A session id
// that is not a plain id (letters, digits, '_'; it becomes a `-s` argument) gives a "?" row, as does a missing or
// mismatched session.
// The round counts the messages of its session AND of all its descendants (subagents, at any depth) created at or
// after t0, so a continued round reports its own delta, not the session's running total.
// Prints one tab-separated row: session turns input output reasoning cache_read finish outside guard_blocks
//   turns, tokens = assistant messages of the session tree; finish = the root session's last assistant finish
//   outside      = tool items whose input (what a tool was asked to touch, serialised) matches <outside_regex>
//                  (case-insensitive); what tools returned and what anyone said do not count
//   guard_blocks = tool items of the round where the data guard withheld output: the guard's block prefix is in the
//                  item's state content, output, error, title or metadata (not its input: a command that merely
//                  echoes the prefix is not a block, and user or assistant text never counts)
// and writes the root session's last non-empty assistant text item to <report_out> (an empty file when there is none).
// It reads one file only: opencode.db in the opencode data folder (~/.local/share/opencode; RELAY_OC_DATA_DIR
// replaces it in test mode only, RELAY_TEST=1, and is an error otherwise). That folder also holds the OpenLLM key;
// this script never lists the folder or opens any other file in it. The database is opened read-only and waits up
// to 5 s for a lock another opencode process holds.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { DatabaseSync } from 'node:sqlite';

// Same string as BLOCK_PREFIX in guard/oc_data_guard.js (the guard is not imported: this reader needs nothing else from it).
const BLOCK_PREFIX = 'Blocked by data guard:';
const NO_ROW = (finish) => ['?', '?', '?', '?', '?', '?', finish, '?', '?'].join('\t');

const norm = (s) => String(s || '').replace(/\//g, '\\').replace(/\\+$/, '').toLowerCase();

// Every string inside a value (strings, arrays, plain objects).
function* strings(v) {
  if (typeof v === 'string') yield v;
  else if (Array.isArray(v)) for (const x of v) yield* strings(x);
  else if (v && typeof v === 'object') for (const x of Object.values(v)) yield* strings(x);
}

export function isGuardBlock(part) {
  if (!part || part.type !== 'tool' || !part.state) return false;
  const { content, output, error, title, metadata } = part.state;
  for (const s of strings([content, output, error, title, metadata])) if (s.includes(BLOCK_PREFIX)) return true;
  return false;
}

// What a tool was asked to touch: the part's state.input, serialised (paths appear JSON-escaped, as in the db).
export function isOutsideTouch(part, re) {
  if (!part || part.type !== 'tool' || !part.state || part.state.input === undefined) return false;
  return re.test(JSON.stringify(part.state.input));
}

// The same pattern the relay checks a caller's session id against (qwen.R, OC_SESSION_PATTERN).
const SESSION_ID = /^[A-Za-z0-9][A-Za-z0-9_]*$/;

// The session and every session below it (parent_id chains), as a CTE prefix for the message queries.
const TREE = 'with recursive tree(id) as (select ? union select s.id from session_v2 s join tree t on s.parent_id = t.id) ';

export function roundStats({ dbFile, dir, t0, reportOut, outsideRegex, sessionArg }) {
  const OUT = new RegExp(outsideRegex, 'i');
  if (!fs.existsSync(dbFile)) { fs.writeFileSync(reportOut, ''); return NO_ROW('no_db'); }
  const db = new DatabaseSync(dbFile, { readOnly: true, timeout: 5000 });
  try {
    const tables = new Set(db.prepare("select name from sqlite_master where type = 'table'").all().map((r) => r.name));
    if (!tables.has('session_v2') || !tables.has('session_message')) { fs.writeFileSync(reportOut, ''); return NO_ROW('unsupported_schema'); }
    let sid;
    if (sessionArg) {
      const row = db.prepare('select id, directory from session_v2 where id = ? and parent_id is null').get(sessionArg);
      if (!row || norm(row.directory) !== norm(dir)) { fs.writeFileSync(reportOut, ''); return NO_ROW('not_root_session'); }
      sid = row.id;
    } else {
      const rows = db.prepare('select id, directory from session_v2 where parent_id is null and time_created >= ? order by time_created asc, id asc').all(t0);
      sid = (rows.find((r) => norm(r.directory) === norm(dir)) || {}).id;
      if (sid === undefined) { fs.writeFileSync(reportOut, ''); return NO_ROW('no_session'); }
    }
    if (typeof sid !== 'string' || !SESSION_ID.test(sid)) { fs.writeFileSync(reportOut, ''); return NO_ROW('bad_session_id'); }
    if (tables.has('session_part') &&
        db.prepare(TREE + 'select 1 from session_part where session_id in (select id from tree) and time_created >= ? limit 1').get(sid, t0)) {
      fs.writeFileSync(reportOut, ''); return NO_ROW('unsupported_schema');
    }
    const msgs = db.prepare(TREE + 'select session_id, type, data from session_message where session_id in (select id from tree) and time_created >= ? order by time_created, seq').all(sid, t0);
    let turns = 0, inp = 0, out = 0, rea = 0, cr = 0, finish = '-';
    let report = '', guardBlocks = 0, outside = 0;
    for (const m of msgs) {
      if (m.type !== 'assistant') continue;
      let d; try { d = JSON.parse(m.data); } catch { continue; }
      turns++; const t = d.tokens || {};
      inp += t.input || 0; out += t.output || 0; rea += t.reasoning || 0; cr += (t.cache || {}).read || 0;
      const root = m.session_id === sid;   // the report and finish come from the root session only
      if (root) finish = d.finish || finish;
      for (const item of Array.isArray(d.content) ? d.content : []) {
        if (root && item?.type === 'text' && String(item.text || '').trim()) report = item.text;
        if (isGuardBlock(item)) guardBlocks++;
        if (isOutsideTouch(item, OUT)) outside++;
      }
    }
    fs.writeFileSync(reportOut, report);
    return [sid, turns, inp, out, rea, cr, finish, outside, guardBlocks].join('\t');
  } finally {
    db.close();
  }
}

function main(argv) {
  const [dir, t0, reportOut, outsideRegex, sessionArg] = argv;
  if (!dir || !Number.isFinite(Number(t0)) || !reportOut || outsideRegex === undefined) {
    console.error('usage: node oc_stats.mjs <directory> <t0_epoch_ms> <report_out> <outside_regex> [session_id]');
    return 2;
  }
  const override = process.env.RELAY_OC_DATA_DIR;
  if (override && process.env.RELAY_TEST !== '1') {
    console.error('oc_stats: RELAY_OC_DATA_DIR is set outside test mode (RELAY_TEST=1); unset it');
    return 2;
  }
  const dataDir = override || path.join(os.homedir(), '.local', 'share', 'opencode');
  try {
    console.log(roundStats({ dbFile: path.join(dataDir, 'opencode.db'), dir, t0: Number(t0), reportOut, outsideRegex, sessionArg: sessionArg || undefined }));
    return 0;
  } catch (e) {
    console.error(`oc_stats: ${e.message}`);
    return 2;
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) process.exitCode = main(process.argv.slice(2));
