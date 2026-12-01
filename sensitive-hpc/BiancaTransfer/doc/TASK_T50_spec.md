# T-50 · Mounting Bianca's wharf on the workstation: specification

**Status: built on the branch `wharf-mount`, 2026-12-01 (hackathon). Design
decision D34 awaits the operator. Not yet run against the real bianca-sftp.**
The plan that produced it is `doc/TASK_T50_plan.md`; the queue entry is T-50 in
`doc/TASKS.md`.

## 1. Purpose

Every exchange today has two hand carries: the operator uploads the inbound
bundle to Bianca's wharf and downloads the review bundle from it. UPPMAX
documents mounting the wharf on a computer outside Bianca with `sshfs`
(docs.uppmax.uu.se, cluster_guides/wharf). If the workstation's wharf *is* that
mount, the workstation tools write and read Bianca's wharf directly and both
carries disappear.

This feature makes that safe to rely on. The failure it exists for: when the
mount has dropped, the mount point is an ordinary empty local directory. Every
write into it succeeds, preflight's writability probe passes, and a bundle
packed into it never reaches Bianca.

### Goals

- G1. With the wharf mounted, an exchange needs no hand carry in either
  direction.
- G2. No workstation tool writes to, or reads from, a declared mount that is
  not live.
- G3. A pack that dies midway leaves nothing `move.sh` would try to place.
- G4. With the feature off, which is the default, every tool behaves exactly
  as before: same output, same preflight counts.
- G5. Nothing changes on Bianca's side: not `move.sh`, not the bundle format,
  not the gate.

### Non-goals

- Running `sshfs` from the tools: mounting is the operator's, with password and
  2FA.
- Proving the mount is of the *right* wharf (section 7).
- Making the outbound leg atomic on Bianca (`postrun.R` writes as before).

## 2. Terms

| Term | Meaning |
|---|---|
| workstation | the host that runs `pack_transfer.R` and `stage_review.R` and reads `wharf_local` |
| Bianca | the host that runs `move.sh` and `postrun.R` and reads `wharf_bianca` |
| mount point | the directory named by `wharf_local` when the key is `yes` |
| live | the mount point is on a different filesystem (POSIX) or volume (Windows) from the project root |
| down | it exists on the project's own filesystem or volume, or does not exist |
| unknown | the check could not answer; treated as down everywhere |

## 3. Configuration

### 3.1 The key

```
wharf_local_mount = no | yes
```

- In the shared `sync.conf`. Default `no`. **Absent means `no`.**
- Type `chr` in `.CFG_SPEC` (`src/config.R`); listed in `SYNC_KEYS` and
  `CFG_SCALARS` in `src/config.sh`, with default `CFG_wharf_local_mount="no"`.
- Any other value is refused by both parsers:
  `wharf_local_mount must be 'no' or 'yes', got '<value>'`.
- With `yes`, `wharf_local` names the mount point. It may be absolute or
  relative to the project root; both work, because liveness is checked by
  filesystem, not by path shape.
- Read by `preflight.R`, `pack_transfer.R`, `stage_review.R`, and by
  `postrun.R` for its closing message only. **`move.sh` never reads it.**

### 3.2 Rollout

A parser older than this change refuses a `sync.conf` that sets the key
(`unknown setting 'wharf_local_mount'`). On Bianca, `move.sh` sources the
*installed* `src/config.sh` before a bundle can replace it. Therefore:

- The shipped `sync.conf` carries the key **as a comment only**.
- A host's `sync.conf` may set the key only after that host runs the new
  `src/`. Order: push the new `src/` to Bianca, place it, then set the key in
  both copies of `sync.conf`.

## 4. The liveness check (`src/config.R`)

### 4.1 `wharf_mount_state(p, root = ".")`

Returns `list(state = "live" | "down" | "unknown", detail = <one line>)`.

| Condition | state | detail |
|---|---|---|
| `p` does not exist | down | `<p> does not exist -- create the mount point and mount the wharf on it` |
| POSIX, `df -P` gives no answer for `p` or `root` | unknown | `df -P did not say which filesystem <p> is on (a stale mount can hang it) -- unmount it and mount it again` |
| POSIX, same mount point for `p` and `root` | down | `<p> is on the project's own filesystem (<mount>), so nothing is mounted there` |
| POSIX, different mount points | live | `<source> mounted on <mount>` |
| Windows, volume of `p` or `root` unreadable | unknown | `cannot tell which volume <p> is on` |
| Windows, same volume | down | `<p> is on <vol>, the project's own volume, so nothing is mounted there` |
| Windows, different volumes | live | `<p> is on its own volume, <vol>` |

### 4.2 Helpers

- `.df_fs(p)` runs `df -P <p>` through `system2` with **`timeout = 20`**,
  because a dead sshfs connection can hang anything that stats the mount. A
  non-zero status, a timeout, an error, or fewer than two lines returns `NULL`.
- `.df_parse(line)` parses one `df -P` data line into `list(source, mount)`:
  the mount point is everything after the capacity column (`NN%`, or `-` for a
  pseudo filesystem). The number columns may be negative. A source or mount
  point containing spaces survives. The header line returns `NULL`.
- `.win_volume(p)` returns `"C:"` for a drive-letter path (either slash, upper
  case), `"//server/share"` (lower case) for a UNC path, and `NA` otherwise.

### 4.3 The refusal text, `wharf_mount_refusal(s)`

```
wharf_local_mount = yes in sync.conf, but the wharf is not mounted: <detail>.
  Mount Bianca's wharf there (README.md, "Mounting the wharf"), then run this again.
  Or set wharf_local_mount = no and carry bundles by hand, as before.
```

## 5. Behaviour, tool by tool

With `wharf_local_mount = no`, every row below is "as before", apart from the
rename in 5.3, which applies always and changes no output.

### 5.1 `preflight.R`

- Key `no`: **no new line** (G4).
- Key `yes`: one check line, `wharf local mount`, placed after the
  `wharf writable` checks:

| Host / state | Verdict | Text |
|---|---|---|
| sensitive-tree owner (Bianca) | PASS | `not checked here -- Bianca does not read wharf_local` |
| no part of the path exists here | PASS | `not on this host -- ...` |
| live | PASS | `live: <source> mounted on <mount>` |
| down or unknown | **FAIL** | `NOT mounted: <detail>. pack_transfer.R --pack and stage_review.R refuse until it is` |

### 5.2 `pack_transfer.R`

The check runs after classification and before anything in the wharf is read.

| Run | Mount live | Mount down or unknown |
|---|---|---|
| dry run | prints `wharf mount live: <detail>`; exit 0 | prints `NOTE: <refusal>` and `--pack will HALT until it is.`; exit 0 |
| `--pack` | writes, and prints the ALREADY block below instead of CARRY IT ACROSS | **HALT** with the refusal, exit 1, nothing written |

```
ALREADY IN BIANCA'S WHARF -- wharf_local is a mount of it (wharf_local_mount = yes),
  so there is nothing to carry. Do not upload it as well.
```

The receiving commands (`bash <wharf_bianca>/to_bianca/<id>/move.sh ...`) are
printed in both cases.

### 5.3 Building a bundle (all packs, mounted or not)

1. The bundle is built in `to_bianca/.partial-<bundle_id>/`: payload,
   `PLACEMENT.tsv`, `TOMBSTONES.tsv`, `MANIFEST_CANDIDATE.tsv`,
   `BUNDLE_META.tsv`, and the verified `move.sh`, in that order, as before.
2. The last step renames it to `to_bianca/<bundle_id>/`. That is one rename in
   one directory, which over sshfs is one SFTP rename on Bianca's side.
3. If the rename fails: remove `.partial-<id>`, then HALT
   `could not rename <partial> to <bundle>; bundle removed`.
4. Any earlier failure that the packer catches removes `.partial-<id>`, as it
   removed the bundle before. A failure it cannot catch, such as an R error on
   a dropped mount, leaves `.partial-<id>`.
5. `move.sh` finds bundles with the glob `to_bianca/*/`, which does not match
   a leading dot, so a leftover is never placed.
6. Before writing, a leftover `.partial-*` in `to_bianca/` makes `--pack` HALT:
   `an unfinished pack left <path>. It never became a bundle and move.sh cannot see it. Remove it, then pack again.`
   This check comes before the existing "unprocessed bundle(s)" HALT.

### 5.4 `stage_review.R`

With the key `yes`, before a bundle is chosen, in the dry run and in `--apply`
alike:

- mount not live: **HALT** with the refusal;
- live, but there is no `from_bianca/`: HALT
  `no <wharf>/from_bianca/ in the mounted wharf -- Bianca has not packed a review bundle yet (postrun.R --pack). Nothing is to be carried: it appears here when it is packed.`

The old advice ("Bring a review bundle here first.") is not given under a
mount, because a dropped mount is not fixed by carrying. With the key `no`,
nothing changes.

### 5.5 `postrun.R` (Bianca)

No change in behaviour. After `--pack`, with the key `yes`, it adds:

```
wharf_local_mount = yes: the workstation already sees this bundle through its
mount. Packing it was the release; nothing is carried. On the workstation:
  Rscript src/stage_review.R
```

### 5.6 `move.sh` (Bianca)

Unchanged. It does not read the key.

## 6. Operator procedure

1. Install sshfs. Linux: `sshfs` or `fuse-sshfs`. macOS: FUSE-T with its
   sshfs, or macFUSE with SSHFS. Windows: SSHFS-Win.
2. From inside SUNET, mount the wharf as **the same UPPMAX user who runs
   `postrun.R`**:
   `sshfs <user>@bianca-sftp.uppmax.uu.se:<project>/<user> <mount point> -o reconnect,ServerAliveInterval=15`
   (the remote path is unverified; see section 9).
3. Check it is the right folder: the same entries on both sides.
4. Set `wharf_local = <mount point>` and `wharf_local_mount = yes` in both
   copies of `sync.conf` (after the rollout in 3.2).
5. `Rscript src/preflight.R` on the workstation: `wharf local mount` should be
   PASS `live: ...`.
6. Unmount when done: `umount` (macOS) or `fusermount -u` (Linux).

## 7. Threat model changes

- **The release moves.** The workstation sees a review bundle as soon as
  `postrun.R --pack` writes it, so packing is the release. The last look at
  `REVIEW.md` moves to postrun's dry run. Recorded in D34 and
  `THREAT_MODEL.md` §5.
- **Exposure.** While mounted, the whole wharf is readable on the workstation,
  coding agents included. Keep the mount point outside any directory an agent
  may read; unmount when not transferring.
- **Not checked: the right wharf.** The mount source is printed for a person to
  read; nothing compares it with `uppmax_user` or `naiss_project`.
- **False live: a second local disk.** A mount point on another local
  filesystem reads as live.
- **Ownership.** `stage_review.R` deletes the review bundle from the wharf after
  placing. Mounted as a different user from the one that ran postrun, it can't,
  and it HALTs after placing, with the bundle kept. Measured; see the plan.

## 8. Compatibility

- R ≥ 3.6.0, base only: `system2(timeout =)` exists from 3.5.0. There are no
  new packages, no native pipe and no lambda shorthand.
- `config.sh` still parses under bash 3.2; `move.sh` is untouched (bash 4.2).
- An old `sync.conf` (no key) works unchanged with the new tools. A new
  `sync.conf` that sets the key fails loudly with old tools (3.2).

## 9. Acceptance, and how each item is tested

| # | Requirement | Test |
|---|---|---|
| A1 | Both parsers accept `no`/`yes` with identical values; both reject others | `test_config.R` (agreement block; reject list) |
| A2 | `.df_parse` handles GNU, pseudo-fs, sshfs-with-space lines, header | `test_wharf_mount.R` §1 |
| A3 | `.win_volume` drive, case, UNC, POSIX | `test_wharf_mount.R` §2 |
| A4 | An existing empty folder beside the project is down; a missing one is down | `test_wharf_mount.R` §3 |
| A5 | Dead mount: dry run warns, exit 0; `--pack` HALTs and writes nothing | `test_wharf_mount.R` §5, control §6 |
| A6 | A leftover `.partial-` is named as an unfinished pack | `test_wharf_mount.R` §7; `test_pack_transfer.R` §21 |
| A7 | A pack killed midway leaves only `.partial-<id>` | `test_pack_transfer.R` §21 |
| A8 | `stage_review.R` on a dead mount names the mount, not a carry | `test_wharf_mount.R` §8 with control |
| A9 | preflight FAILs a dead declared mount; prints no line with the key off | `test_wharf_mount.R` §9 |
| A10 | Live mount: a whole exchange with nothing carried; postrun's release line | `test_wharf_mount.R` §10 (tmpfs stands in) |
| A11 | Each refusal is load-bearing | mutation runs: each of 5 mutations fails its test |
| A12 | Real sshfs: live, unmount, dropped connection | `sshfs` demo run (plan, phase 5), not in the suite |
| A13 | Real bianca-sftp from inside SUNET | **open** |

Open questions for A13: the remote path to mount; how `df -P` reports a
FUSE-T or macFUSE mount; what a dropped connection does when `reconnect`
needs 2FA it cannot supply.
