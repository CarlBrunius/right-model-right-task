# Track 3: Sensitive HPC (code in, results out)

**State: in place for one cluster.** BiancaTransfer moves files between a workstation and a NAISS/UPPMAX Bianca
project, with disclosure gates on the outbound leg, and includes a worked example on the iris data set. **It is in
this repository: [`BiancaTransfer/`](BiancaTransfer/README.md)** (a snapshot taken on 2026-12-01, without the
maintainer's working history).

**Start here on the day:** [`BiancaTransfer/scenario/iris/LAPTOP.md`](BiancaTransfer/scenario/iris/LAPTOP.md) runs
the iris walkthrough on one laptop, with two folders playing the workstation and "Bianca". You need R, bash 4 or newer
and the `mixOmics` package. Known bugs and the plans: the end of
[`BiancaTransfer/README.md`](BiancaTransfer/README.md). Agents: [`BiancaTransfer/AGENTS.md`](BiancaTransfer/AGENTS.md).

```
Workstation ──► bundle in ──► secure cluster ──► results out
code on GitHub,   hash-checked,    Bianca now,          a gate screens,
synthetic data    dry run first    NAISS Sens next      a person decides
```

Bianca has no network: code goes in as a hash-checked bundle (base R and bash, a SHA-256 manifest); results come out
past a gate that screens for identifiers, small counts and file types, and a person makes the release decision. No
model reads results on their way out: until a person releases them, they are still inside.

There are few guidelines for doing reproducible, agent-assisted work this way: agents code outside, on synthetic
data; the data stay inside.

## How it works today, and where we are building

Four places, two directions, two lifts done by hand. The cluster side is swappable: the same pattern should fit another
NAISS sensitive-data service. The numbered marks are the work areas below.

![The transfer protocol: local project and local wharf on the workstation; cluster wharf and cluster project on the
secure cluster; code in by pack_transfer.R, a manual lift and move.sh; results out by postrun.R, a manual lift and
stage_review.R; marks 1 to 5 show the work areas](transfer-map.svg)

| Mark | Work area       | What it changes                                                                                                                       | Owner                  |
| ---- | --------------- | ------------------------------------------------------------------------------------------------------------------------------------- | ---------------------- |
| 1    | Installers      | setup, configuration and preflight on both hosts                                                                                      | a team (taken)         |
| 2    | Containers      | a container on the workstation side and one on the cluster side; expected to also give multi-OS support                               | a team (taken)         |
| 3    | Auto wharf sync | replaces both manual lifts                                                                                                            | a team (taken)         |
| 4    | Command syntax  | simpler commands for a better UX; for example, `move.sh` runs two ways today (`bash src/move.sh` and `bash <wharf>/<bundle>/move.sh`) | the maintainer (taken) |
| 5    | Porting         | R and bash to Rust or Python                                                                                                          | **open**               |

## Now / next / later

- **Now (the day):** run the iris walkthrough with a laptop as "Bianca" (`BiancaTransfer/scenario/iris/LAPTOP.md`); an
  inventory of other approaches (how do others move code in and results out?); start a guideline and template
  repository.
- **Next:** benchmark the approaches; the guideline and template repository; port BiancaTransfer to Python.
- **Later:** one super-repository and procedure; expand from Bianca to NAISS Sens.

**Done when:** a newcomer follows the guideline end to end on synthetic data.

## Inventory (start here)

Add one row per approach you know of. Synthetic or public descriptions only.

| Approach                                                     | Cluster or environment                              | Code in                                                                | Results out                                              | Who reviews the output   | Link                                                                                   |
| ------------------------------------------------------------ | --------------------------------------------------- | ---------------------------------------------------------------------- | -------------------------------------------------------- | ------------------------ | -------------------------------------------------------------------------------------- |
| BiancaTransfer                                               | UPPMAX Bianca (NAISS)                               | hash-checked bundle, dry run first                                     | outbound gate (IDs, small counts, file types) + a person | the project owner        | [`BiancaTransfer/`](BiancaTransfer/README.md)                                          |
| Facility-deployed pipelines                                  | NGI Miarka (UPPMAX); offline except the deploy node | the facility deploys versioned pipelines, containers and references    | DDS delivery to the data owner                           | the delivery responsible | [miarka-provision](https://github.com/NationalGenomicsInfrastructure/miarka-provision) |
| BiancaTransfer, wharf mounted with sshfs (T-50, on a branch) | UPPMAX Bianca (NAISS)                               | the same bundle, packed straight into the mounted wharf: no hand carry | the same gate; packing the review bundle is the release  | the project owner        | [Mounting the wharf](BiancaTransfer/README.md#mounting-the-wharf)                      |
|                                                              |                                                     |                                                                        |                                                          |                          |                                                                                        |
