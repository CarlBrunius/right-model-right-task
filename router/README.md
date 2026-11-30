# Track 1: Router (who may see it?)

**State: the rules are written and agreed; nothing is built.** This is the hackathon's new piece.

The router takes a task and decides which lane it may go to, before anything is sent to a model:

```
ID scan ──► model sorts ──► unsure? ask ──► ticket
scripted;    lanes a, b, c    the stricter lane   class + reason
personal     with a reason    until a person      ──► its lane
data stop                     says otherwise
here
```

## The rules it implements

The full rules: [`../distributor/routing/ROUTING.md`](../distributor/routing/ROUTING.md). In short:

| Class | The task carries | Route |
|---|---|---|
| a | nothing sensitive | Claude, or the distributor (an open model writes, Claude reviews) |
| b | sensitive content that can be removed locally without destroying the task | blind locally, a person checks the blinded prompt, then Claude; de-blind the answer locally |
| c | unpublished results without personal data, where blinding would destroy the task | an open model hosted in Sweden only |
| d | personal data, pseudonymised included | no model |

Decision order: personal data needed? -> d (incidental IDs removed locally -> b). Unpublished results? -> blindable ->
b, else c. Otherwise a. Two rules from the owner's design: **a deterministic local check comes first**, so personal
data never reach a model; an open model may then sort the rest into a, b or c. **Claude never blinds**: asking Claude
to blind something has already sent it.

In the owner's design the router only routes: it classifies a task, a person confirms, it starts a lane and stops. It
does not run the work; the distributor does ("route, delegate, run" are kept apart).

## The ticket (agree it first)

```json
{
  "task":  "add a CV-fold helper",
  "class": "a",
  "why":   "code only, no data",
  "route": "distributor",
  "scan":  "no ID shapes found"
}
```

Every other track reads this, so agree its fields in the first hour of the day.

## Now / next / later

- **Now (the day):** 30-50 synthetic tasks, labelled by people who know the rules; a classifier prompt on a
  SciLifeLab-hosted model; a scorecard that counts misses (too lenient: a leak) apart from over-caution.
- **Next:** the ticket format agreed; the ID scan wired in (from the guardrails track); a source for project metadata.
- **Later:** an opencode router that starts a lane; blinding and de-blinding for class b.

**Done when:** one prompt and one model, scored reproducibly on the task set.

**Watch out:** "unpublished" is a fact about the project, not about the text: a model cannot read it off the task, so
the router needs project metadata. And a miss is a leak: count the misses, not the accuracy.
