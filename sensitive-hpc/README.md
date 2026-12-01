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

## Now / next / later

- **Now (the day):** run the iris walkthrough with a laptop as "Bianca" (`BiancaTransfer/scenario/iris/LAPTOP.md`); an
  inventory of other approaches (how do others move code in and results out?); start a guideline and template
  repository.
- **Next:** benchmark the approaches; the guideline and template repository; port BiancaTransfer to Python.
- **Later:** one super-repository and procedure; expand from Bianca to NAISS Sens.

**Done when:** a newcomer follows the guideline end to end on synthetic data.

## Inventory (start here)

Add one row per approach you know of. Synthetic or public descriptions only.

| Approach | Cluster or environment | Code in | Results out | Who reviews the output | Link |
|---|---|---|---|---|---|
| BiancaTransfer | UPPMAX Bianca (NAISS) | hash-checked bundle, dry run first | outbound gate (IDs, small counts, file types) + a person | the project owner | [`BiancaTransfer/`](BiancaTransfer/README.md) |
| Facility-deployed pipelines | NGI Miarka (UPPMAX); offline except the deploy node | the facility deploys versioned pipelines, containers and references | DDS delivery to the data owner | the delivery responsible | [miarka-provision](https://github.com/NationalGenomicsInfrastructure/miarka-provision) |
| | | | | | |
