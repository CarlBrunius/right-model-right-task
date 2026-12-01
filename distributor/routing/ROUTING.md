# Sensitivity routing table (agreed 2026-10-23)

Decides where an LLM task may go before anything is sent. Agreed with Carl on 2026-10-23 (session 25162ea2).
Unclear cases: ask Carl, use the stricter class while waiting, and log the decision in
`%LOCALAPPDATA%\llm-relay\routing\decisions.tsv` (local, not in git). The log describes the kind of content
(e.g. "unpublished effect table"), never the content itself.

## Classes

| class   | what the task carries                                                            | example                                                                                             | route                                                                                                                                                                                                                                                                         |
| ------- | -------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **(a)** | nothing sensitive                                                                | fix a bug in MUVAR package code; add a test to StatTools; a file-format migration                   | Claude, or the Qwen pipeline (Qwen implements, Claude reviews) when that saves quota                                                                                                                                                                                          |
| **(b)** | sensitive content that can be removed locally without destroying the task        | a crash in a script over unpublished results, reproduced on synthetic data with coded feature names | blind locally, Carl checks the blinded prompt, then Claude                                                                                                                                                                                                                    |
| **(c)** | unpublished results without personal data, where blinding would destroy the task | interpreting an unpublished result table; drafting a discussion of unpublished findings             | Qwen (OpenLLM) only. No capable reviewer exists there: Carl reviews, or the code part is split off as (b)                                                                                                                                                                     |
| **(d)** | personal data, pseudonymised included                                            | sample-level phenotype or omics files; participant-level tables                                     | no LLM route. Personal data are not analysed on this computer. If it happens anyway it is an exception, decided by Carl and logged, never a standing route. Accepted standing exception: a governed project's local mirror (protected on the Claude side by the egress guard) |

## Decision order

1. Does the task need personal data? Yes -> (d).
   If personal data only appear incidentally (an ID in an error message) and the task does not need them,
   remove them locally -> (b).
2. Does it carry unpublished results? Yes -> can they be blinded without destroying the task?
   Yes -> (b). No -> (c).
3. Otherwise -> (a).

Claude sees unpublished results only when blinded (Carl, 2026-10-23). OpenLLM never sees personal data (Carl,
2026-10-22).

## Blinding rules

- **Who blinds (corrected by Carl 2026-10-23):** unpublished results without personal data may go unblinded to
  OpenLLM, so Qwen may do the blinding. Never Claude: asking Claude to blind something has already sent it.
  Personal data have no LLM route at all, so they are never blinded by a model.
- **Who classifies (Carl 2026-10-28):** a deterministic local check first, so personal data (d) never reach a
  model; Qwen (OpenLLM) may then sort the rest into (a), (b) or (c). Not built yet.
- **Blind the finding, not only the data.** For unpublished results the sensitive thing is the result itself:
  - values -> synthetic or permuted;
  - feature, metabolite, gene and study names -> codes (`F001`, `STUDY_A`);
  - words that state the finding, in variable and function names, comments, file and plot titles, commit
    messages and error messages. Example: `plot_tmao_cvd_association()` with the comment "strong effect in
    women" leaks the finding even when the data are synthetic.
- **Last check before sending:** scan the blinded prompt for the project's name list (features, study terms).
  Carl checks every blinded prompt until he decides otherwise.
- **Split when a task is only partly blindable:** the code part goes blinded to Claude; the interpretation part
  goes to Qwen or stays with Carl.

## Where this is enforced (and where it is not)

- Claude side: `~/.claude/hooks/llm-egress-guard.js` blocks reads of disclosive files in governed projects. It
  blocks; it does not route.
- Qwen side (since 2026-10-24): `guard\oc_data_guard.js`, loaded from the global opencode config, so in every
  opencode session including pipeline runs. Lenient by design: no folder is off-limits; any tool output that
  contains an M1 identifier shape (from every governed project's doc/identifiers.tsv) or a valid personnummer is
  replaced before the model sees it, and the read tool may not open raw data containers. Not caught: rows without
  a recognisable ID, small cells, text Carl types himself. Log: `%LOCALAPPDATA%\llm-relay\guard\oc_data_guard.log`
  (tool + shape name only).
  Dry run per folder: `node guard\oc_data_guard_audit.mjs <folder>` (counts only).
  Override: Carl types `/vouch <path>` in opencode and confirms a dialog once; the file stays readable at that path,
  also after regeneration (accepted risk: regenerated content is not scanned on the read tool).
  Personnummer check: only outside governed projects.
- This table itself is not enforced. A scripted pipeline must refuse to send a (c) or (d) workspace to Claude.

## Not yet measured

Qwen-only quality on interpretation and writing tasks (class c). The bench measured coding only: Qwen alone
was 98-99 on well-specified tasks and 21/65 on a multi-defect bug hunt.
