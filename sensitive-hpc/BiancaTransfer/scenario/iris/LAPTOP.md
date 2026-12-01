# The iris scenario on one laptop (no Bianca needed)

The walkthrough in [`README.md`](README.md) is written for a real Bianca project. You can
run the same exchange with **two folders on your laptop playing the two hosts** and a
third folder playing Bianca's wharf. Carrying a bundle across becomes a plain `cp -r`.
Everything else is the real tool, unchanged: the same commands, the same checks, the
same gate.

Tried end to end on Windows (Git Bash, R 4.6.1) on 2026-12-01: cycle 1 gave the
predicted verdicts exactly. Not yet tried on macOS or Linux; the commands below are
plain bash and should work there too.

## What you need

- **R** (any version from 3.6.0) and **bash 4 or newer**. Windows: Git for Windows
  provides bash. macOS: the system `/bin/bash` is 3.2, so `brew install bash` first.
- **`Rscript` on the `PATH` of that bash** (check with `Rscript --version`). On Windows
  Git Bash it often is not: call it by its full path, for example
  `"/c/Program Files/R/R-4.6.1/bin/Rscript.exe"`, or add that folder to `PATH`.
- **A working folder whose path has no spaces** (`~/bt` below is fine; a folder under
  `OneDrive - <org>` is not).
- **The `mixOmics` package** for step 5 only (the analysis; the tool itself needs no
  packages). It is a large install from Bioconductor, so **start it first**:

  ```r
  install.packages("BiocManager"); BiocManager::install("mixOmics")
  ```
- **Time:** the commands of cycle 1 run in a few minutes. With reading and predicting
  the gate's verdicts, which is the point, budget about an hour.

  Cycle 2 also needs `MUVR2`, from CRAN: `install.packages("MUVR2")`. Cycle 1 alone
  makes the point, so leave cycle 2 out if time is short.

## Set up the two "hosts" (once)

```bash
mkdir -p ~/bt && cd ~/bt
cp -r <path to>/BiancaTransfer MyBiancaTest     # the workstation
mkdir -p MyBiancaTest/analysis MyBiancaTest/results wharf_bianca
```

Edit `MyBiancaTest/sync.conf`. Five lines change:

```
uppmax_user   = hackuser
naiss_project = naiss0000-0-0000
wd_local      = MyBiancaTest
wd_bianca     = MyBianca
wharf_bianca  = <ABSOLUTE path of ~/bt/wharf_bianca>
```

The first two are labels here, so any value will do. `wharf_bianca` must be the
absolute path: `echo ~/bt/wharf_bianca` prints it on macOS and Linux, and
`cygpath -m ~/bt/wharf_bianca` prints the `C:/Users/...` form on Windows. Leaving it
at its default makes the placer halt on its containment check in step 4, exactly as on
Bianca.

Now make "Bianca" a copy of the workstation, which on the real thing is the upload in
step 0 of the walkthrough. `sync.conf` is one shared file, so it is copied as is:

```bash
cp -r MyBiancaTest MyBianca
```

Author the first baseline on "Bianca" and carry it home:

```bash
cd ~/bt/MyBianca
Rscript src/sync_check.R write --bootstrap --allow-empty=analysis,results
cp doc/FILE_MANIFEST.tsv ../MyBiancaTest/doc/
Rscript src/preflight.R                          # in BOTH folders: want 0 FAIL, 2 WARN
```

## Cycle 1

Open [`README.md`](README.md), section "2. The quick version", "The cycle". Do its
steps in the folder named below. Only the carrying steps and step 5 differ:

| Step | Folder | Difference from the walkthrough |
|---|---|---|
| 1. write `doc/identifiers.tsv` | `MyBiancaTest` | none. This appends the row with real tabs: `printf 'specimen_code\t%s\tsynthetic specimen code\n' '(^\|[^A-Za-z0-9])IRIS-SPC-[0-9]{4}([^0-9]\|$)' >> doc/identifiers.tsv` |
| 2. stage and pack | `MyBiancaTest` | none |
| 3. carry in | `MyBiancaTest` | `mkdir -p ../wharf_bianca/to_bianca && cp -r wharf/to_bianca/<bundle-id> ../wharf_bianca/to_bianca/` |
| 4. place | `MyBianca` | `bash ~/bt/wharf_bianca/to_bianca/<bundle-id>/move.sh`, then the same with `--apply` |
| 5. run the analysis | `MyBianca` | no `module load`: just the two `Rscript analysis/...` lines |
| 6. the outbound gate | `MyBianca` | none: predict, run `postrun.R`, resolve the six findings, `--pack` |
| 7. carry home | `MyBianca` | `mkdir -p ../MyBiancaTest/wharf/from_bianca && cp -r ../wharf_bianca/from_bianca/<bundle-id> ../MyBiancaTest/wharf/from_bianca/` |
| 8. verify and place | `MyBiancaTest` | none |

(Reading this file raw rather than on GitHub? In step 1 the two `|` in the pattern carry
a backslash only so the table renders; type them without it.)

What you should see, as on Bianca: step 4's dry run says `new 2   update 1`; step 6
says `include 2   withheld 4   withheld-unnameable 2   gone 0`, and after the six
fixes `include 5   withheld 0`.

## No carrying: the mounted wharf, on one laptop

[`README.md`](../../README.md), "Mounting the wharf", removes both carries
(steps 3 and 7) by mounting Bianca's wharf on the workstation. You can watch it
on one laptop in two ways. Either way, set the two lines in `sync.conf` in
**both** folders: it is one shared file.

**Without sshfs.** Both "hosts" are on one disk here, so they can simply share
one wharf:

```
wharf_local       = <ABSOLUTE path of ~/bt/wharf_bianca>
wharf_local_mount = no
```

Steps 3 and 7 disappear: `--pack` writes straight into
`wharf_bianca/to_bianca/`, and step 8 reads `wharf_bianca/from_bianca/`. Keep
`wharf_local_mount = no`. The shared folder is on the laptop's own disk, not a
mount, and `yes` is refused for exactly that reason; set it to `yes` once and
run `Rscript src/preflight.R` in `MyBiancaTest` to see the refusal.

**With sshfs (macOS or Linux).** A real mount of the same folder, over ssh to
your own machine (macOS: System Settings > General > Sharing > Remote Login):

```bash
mkdir -p ~/bt_wharf_mnt
sshfs localhost:$HOME/bt/wharf_bianca ~/bt_wharf_mnt
```

```
wharf_local       = <ABSOLUTE path of ~/bt_wharf_mnt>
wharf_local_mount = yes
```

`Rscript src/preflight.R` in `MyBiancaTest` prints `wharf local mount` as
`live: localhost:... mounted on ...`. Now unmount it (`umount ~/bt_wharf_mnt`)
and run `Rscript src/pack_transfer.R --pack`: it refuses, because the mount
point is an empty local folder again and a bundle written there would never
arrive. That refusal is what the key adds.

## What the laptop does not show you

- **Two operating systems.** Bianca runs Linux with bash 4.2 and R 3.6.0; your laptop
  runs whatever it runs. A script that works here can still fail there.
- **The transfer itself.** `cp -r` copies bytes exactly. A real SFTP client in text
  mode rewrites line endings, and every file then fails its hash on arrival. On the
  real thing, always transfer in binary mode.
- **Two filesystems.** On Bianca the wharf and the project are on different
  filesystems, which is why the walkthrough says `cp`, never `mv`.
- **The boundary.** Nothing stops you from reading `MyBianca/results_sensitive/` on
  your laptop. On Bianca, nothing gets out except through the gate.
