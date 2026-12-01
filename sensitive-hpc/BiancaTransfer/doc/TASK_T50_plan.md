# T-50 · Mounting Bianca's wharf: the plan, as carried out

**Written 2026-12-01 at the hackathon, after the work, as the record of how it
was done and what is left.** What the feature does is in
`doc/TASK_T50_spec.md`; the decision is D34; the queue entry is T-50 in
`doc/TASKS.md`.

## The ask, and the constraints it ran into

- The operator, 2026-09-21: *"I'm not loving having to transfer files
  manually."* Each exchange has two hand carries, step 3 (upload) and step 7
  (download).
- UPPMAX documents mounting the wharf outside Bianca with `sshfs`. On its own
  that fails silently: a dropped mount leaves an empty local folder that every
  tool happily writes into.
- `AGENTS.md` sets the rules every phase below kept to:
  - base R 3.6.0 and bash 4.2;
  - two config parsers that must agree, so a key goes into both;
  - a test that fails without the change, and the suite at `0 failed` with its
    count updated;
  - the four invariants (nothing identifying leaves; never merge or clobber;
    the baseline moves only on full success; no silent failure);
  - `move.sh` must not depend on R.

## Phase 0 · Understand, and measure the baseline

1. Ran the one-laptop scenario setup (`scenario/iris/LAPTOP.md`) on a Mac:
   - two folders as hosts, a third as Bianca's wharf, `sync.conf` filled in;
   - epoch 1 written on "Bianca" and copied home.
2. Read how the wharf is used:
   - `pack_transfer.R` and `stage_review.R` read `wharf_local`;
   - `postrun.R` and `move.sh` read `wharf_bianca`;
   - `move.sh` finds bundles with `to_bianca/*/`;
   - preflight already handles two wharf keys resolving to one directory.
3. Found that an absolute `wharf_local` is already accepted, so the basic
   version needs no code. Its only gap is the silent failure above.
4. Ran the full suite before any change: **1579 passed, 0 failed** outside a
   git checkout and 1582 inside one (Linux, R 4.3.3; this R lacks
   `tools::sha256sum`, so two assertions announce a skip).

## Phase 1 · Decide the design (D34)

| Question | Options | Chosen, and why |
|---|---|---|
| How much? | A docs only / **B key + refusals** / C tools run sshfs | **B.** A leaves the silent failure; C puts a password and a 2FA prompt inside base R. |
| What does "live" mean? | the path is a mount point / **a different filesystem from the project** / a marker file on Bianca | **Different filesystem.** It needs no extra step on Bianca, catches the common case (an unmounted point in the home directory), and allows a subfolder of a mount. A marker would need a one-time step on Bianca and an exemption in preflight's loose-file check. |
| How is it asked? | `stat` (GNU and BSD differ) / **POSIX `df -P`** | **`df -P`**, the same on Linux and macOS, and it names the mount source for a person to read. Bounded at 20 s; no answer means not live. |
| Windows? | skip / **volume comparison** | **Volume.** An SSHFS-Win mount is its own drive letter or UNC share. |
| Which tools refuse? | **`pack --pack`, `stage_review`, `preflight`**; the pack dry run only warns | The dry run writes nothing, and seeing the payload needs no mount. |
| Half-written bundles | **build under `.partial-<id>`, rename last** | A dropped mount makes a mid-pack death ordinary. `move.sh`'s glob already skips dot names, so Bianca needs no change. |
| Bianca side | **only a message in `postrun.R`** | Under a mount, packing is the release. Say so where it happens. Nothing else changes on the secure host. |
| Default | **`no`, and absent means `no`** | Every existing screen and count stays the same. |

## Phase 2 · Build, in this order

1. **The key, in both parsers.**
   - `src/config.R`: `.CFG_SPEC` entry and validation.
   - `src/config.sh`: `SYNC_KEYS`, `CFG_SCALARS`, the default and the same
     validation.
2. **The check**, in `src/config.R`:
   - `.df_parse()`, kept separate so it is testable on any OS;
   - `.df_fs()`, `.win_volume()`, `wharf_mount_state()`;
   - `wharf_mount_refusal()`, so every tool prints the same words.
3. **`preflight.R`**: a `wharf local mount` line only when the key is `yes`.
   Not checked on the sensitive-tree host.
4. **`pack_transfer.R`**:
   - the check, and the HALT on `--pack`;
   - `.partial-` and rename-last;
   - the leftover check;
   - "ALREADY IN BIANCA'S WHARF" in place of the carry text.
5. **`stage_review.R`**: the check before a bundle is chosen, with mount-aware
   advice.
6. **`postrun.R`**: the release line after `--pack`.
7. **`sync.conf`**: the key documented, **as a comment**.
   - Found while writing the spec: an older parser refuses a file that sets the
     key, and on Bianca `move.sh` reads the installed parser first.
   - Shipping it active could strand Bianca. The rollout rule is spec §3.2.

## Phase 3 · Tests

1. **`src/tests/test_wharf_mount.R`** (new, 47 assertions):
   - the parse and volume helpers;
   - an existing empty folder is down;
   - a dead mount: the dry run warns, `--pack` HALTs and writes nothing (with a
     control that packs the same tree with the key off);
   - a leftover `.partial-`;
   - `stage_review` and preflight on a dead mount, each with a control;
   - a whole exchange through a live mount, with **`/dev/shm` (tmpfs) standing
     in**. It announces a skip where no second filesystem exists.
2. **`test_config.R`**: both parsers agree on `yes`; both reject a bad value.
3. **`test_pack_transfer.R`**:
   - §21: a pack killed after the payload leaves only `.partial-<id>`, and the
     next pack names it.
   - §17 now counts the move.sh copy hash under either name. The claim is still
     "hashed once".
4. **Mutation checks.** Each was removed in turn, and each removal made its
   test fail:
   - the pack HALT;
   - the stage HALT;
   - the preflight line;
   - the leftover check;
   - rename-last.
5. **The full suite: 1637 passed, 0 failed** in a git checkout. 55 assertions
   are new. The `AGENTS.md` count goes to 1638 (1583 + 55).

## Phase 4 · Documentation

- `README.md`: a "Mounting the wharf" section (install, mount, check, config,
  what changes, unmount), the T-50 plan line, and the counts.
- `scenario/iris/LAPTOP.md`: "No carrying", without sshfs (a shared folder) and
  with sshfs to localhost.
- `doc/DECISIONS.md` D34, `doc/TASKS.md` T-50, and `doc/THREAT_MODEL.md` §5
  (the release moves; exposure; what is not checked).
- `sensitive-hpc/README.md`: an inventory row.

## Phase 5 · Verify outside the suite

1. **On a Mac** (R 4.6.1, bash 5.3), a scripted no-carry exchange:
   **14 of 14.**
   - macOS `df -P` parses: `/dev/disk3s5 on /System/Volumes/Data`.
   - `yes` on a plain folder is refused.
   - Bundle ids match the Linux run exactly.
2. **A real sshfs mount** (Linux, sshfs over ssh to localhost as a separate
   user). The wharf sat at the UPPMAX layout path, reachable only through the
   mount. All 15 steps as expected:
   - live: preflight PASS; the pack writes straight into the wharf; Bianca
     places it (new 2, update 1, epoch 2); postrun packs and prints the release
     line; the workstation stages it;
   - unmounted: preflight FAIL, and `--pack` HALTs with nothing written;
   - connection killed under the mount: `df` fails in about a second (no hang),
     and both refuse.
3. **A finding.** Mounted as a different user from the one that ran postrun,
   `stage_review --apply` placed the result but could not clear the bundle, so
   it HALTed and kept it. That is safe, but surprising. The README now says to
   mount as the same UPPMAX user.

## Phase 6 · Deliver

1. Rebased onto the latest `main`. The one conflict was a row added to the
   same inventory table, kept beside ours.
2. A patch and `open_pr.sh` open the pull request from the participant's own
   GitHub account. The build environment had no GitHub login.
3. A one-page visual demo of the route in three states (by hand, mounted,
   dropped) and the real run's output, for the presentation.

## What is left

1. **One real exchange through a mount of `bianca-sftp`**, from inside SUNET,
   with a real project. Measure and record:
   - the remote path that mounts the wharf (`<project>/<user>` per the UPPMAX
     sftp guide, unverified);
   - the `df -P` line for it, on macOS (FUSE-T or macFUSE) and Linux;
   - what a dropped connection does when `reconnect` needs 2FA;
   - that the bundle ids match the hand-carry route for the same change.
   Then fix the README's mount command to the one that worked.
2. **The operator decides D34**, above all the release-point change.
3. **Windows (SSHFS-Win):** the volume check has run only as a string test.
4. **Later, if wanted:**
   - check that the mount is the *right* wharf (compare the printed source
     with `uppmax_user` and `naiss_project`, or a marker file on Bianca);
   - rename-last for `postrun.R`'s review bundle too;
   - fold the new refusals into T-46's clean / not-clean rule when that ships.
