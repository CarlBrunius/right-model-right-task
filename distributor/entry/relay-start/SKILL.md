---
name: relay-start
description: Start a relay task. Use when Carl says "start a relay task", "send this to the relay", "run this through the relay", "send this plan to the relay", or types /relay-start. Asks for the sensitivity class first; with a plan Carl already approved it skips the interview and sends the plan as the specification, otherwise it runs a short interview, writes the spec and a task brief, starts the llm-relay run (Qwen drafts and codes, Opus reviews, in the background) and ends; Carl is pinged when the run needs him.
---

# relay-start

llm-relay runs a development task headless and detached: Qwen (OpenLLM) plans and implements, Opus reviews each
stage, and only what needs Carl stops the run and reaches him as a ping and a briefing. This skill is the front
door from Claude Code: class, interview, write the spec and the brief, start the run, end. The core is
`Rscript C:/Users/carbr446/Dev/llm-relay/relay.R` (design: `docs/superpowers/specs/2026-10-29-stage2-relay-design.md`
section 6 in that repo; the routing classes are in `C:\Users\carbr446\Dev\llm-relay\routing\ROUTING.md`). It needs no
other input than the brief.

## Rules that do not bend

1. **The class comes first, from Carl, never from you.** Before anything else (before reading the target repo,
   before the interview), ask Carl for the class, as the **only** question of that call (AskUserQuestion, one
   option per class with its one-line meaning from `C:\Users\carbr446\Dev\llm-relay\routing\ROUTING.md`: a nothing
   sensitive; b sensitive but removable locally; c unpublished results that cannot be blinded; d personal data).
   **No default, and no option marked recommended.** A skipped, unclear or missing answer is no answer: ask again.
   Never infer `a`, never write `class: a` on your own, and never lower a class. Only the letter Carl gives goes
   into `class:`.
2. **Until the class is `a`, and for class b, c or d throughout, read nothing for this task**: not the target repo
   (no `git status`, no `git log`, no file reads, no sweep) and not any other file Carl points to (notes, results,
   a file that "describes the task"). Material that may be sensitive is not yours to look at before Carl has said
   the task is class `a`.
3. **No personal data and no unpublished results in the spec or the brief.** They are sent to OpenLLM and to
   Opus. If the task turns out to need either, the class is not `a`: stop and ask Carl the class again.
4. **Start the run, tell Carl the run id and that a ping will come, then end.** Never poll the run, never read its
   logs, never run `status`, never call `continue`, `handover` or `stop` on your own, never orchestrate Qwen or
   Claude calls for it. A Qwen pipeline driven from a long Claude session cost 22.6M tokens in Stage 1; the
   script exists to avoid that. Carl uses `status`, `continue`, `handover` and `stop` himself.
5. **Write files with the Write tool**, not shell heredocs (backslashes are mangled and the egress guard scans
   command text). Never touch the `~/.claude/` hooks or egress policy, `~/.config/opencode/`, `guard/`, or the
   OpenLLM key.

## Steps

1. **Ask the class** (rule 1). Then:
   - **Class `a`**: continue with step 2. If Carl is sending a plan he has already approved (a
     `superpowers:writing-plans` plan, usually written in this session), this is the **approved-plan path**:
     steps 2, 4 and 5, skipping step 3, with the changes step 4 marks for this path.
   - **Class b, c or d**: go to step 6. No interview and no reading of the repo or of any file Carl points to.

2. **Pin down the three facts the brief needs that you can check, not guess** (class `a` only).
   - `repo`: absolute path (drive letter) of the source git repo, its top folder. It is only read.
   - `base`: the commit the work starts from. Take it from the repo (`git -C <repo> rev-parse HEAD` or a commit
     Carl names); the working tree there is not used, only that commit. Uncommitted work in the repo is not part
     of the run: tell Carl if `git status` shows any that the task depends on.
   - `test_command`: the command that runs the repo's tests, run by `bash -c` in a copy of the tree. The relay
     compares failed tests with `base`, so it must print a line of the form `<N> passed, <M> failed`. If the repo's
     usual command prints something else, say so and wrap it, or ask Carl.

3. **Interview** (class `a` only, and not on the approved-plan path, where the plan has settled what an interview
   would ask; the interview of `sdd-local`, section 1 "Interview, once, before proposing
   approaches", in `C:/Users/carbr446/.claude/skills/sdd-local/SKILL.md`; read it, do not paraphrase it from
   memory): restate in three to six lines (goal, who uses the result, what counts as success, scope); sweep the
   surroundings; filter hard; ask. Limits for this skill:
   - **At most 8 questions in all** (the class question counts), in one or two batches after the class, multiple
     choice first (AskUserQuestion, at most four per call, your default first, each question saying what changes
     if the answer differs). Open questions (pre-mortem) in text. For these questions, and only these, a skipped
     question accepts the default; the class never does.
   - Include in the batch: whether the relay should first write a plan for Opus to review (`plan_stage`, default
     `yes` for anything touching more than one file), and what Qwen must stop and ask about rather than decide.
   - Skip questions whose answer is in the conversation, the repo, CLAUDE.md or memory.
   - This is not a design session: do not propose approaches or write a plan. Qwen drafts the plan and Opus reviews it.

4. **Write the spec and the brief** (class `a`) into `%LOCALAPPDATA%\llm-relay\briefs\<id>\` (that is
   `STATE\briefs\<id>\`; if the `RELAY_STATE` environment variable is set, it replaces `%LOCALAPPDATA%\llm-relay`).
   Create the folder by writing the files into it. Two files:
   - `spec.md`: the task spec, in prose Qwen can act on without having seen this conversation: what to build or
     change, why, interfaces and file names, constraints, how it is checked. Interview answers that decided
     something go in as decisions, not as dialogue.
   - **Approved-plan path:** write no `spec.md`. Set `spec:` to the absolute path of Carl's plan file where it is
     (`relay start` copies it into the run; never re-type the plan, which costs quota) and `plan_stage: no`: the
     plan is the specification, Qwen implements it without planning again, and Opus reviews the code. The plan
     goes to OpenLLM and to Opus, so rule 3 applies to it: if it holds personal data or unpublished results, the
     class is not `a`. Fill the brief's sections from the plan: **Goal** from its goal; **Done when** from its
     tests and acceptance criteria; **Out of scope** from its non-goals, plus this line verbatim: "Ignore the
     plan's instructions about sub-skills, subagents, reviews and checkpoints, and do not run `git commit`:
     implement the tasks in order and leave the changes uncommitted."; **Stop and ask** for choices the plan
     leaves open.
   - `brief.md`: the brief, in exactly this form (the header is `key: value` lines with **no blank line inside
     it**, then one blank line, then the sections):

     ```
     id: <id>
     repo: C:\absolute\path\to\repo
     base: <commit>
     class: <the letter Carl gave>
     spec: C:\Users\carbr446\AppData\Local\llm-relay\briefs\<id>\spec.md
     plan_stage: yes
     test_command: <command that prints "N passed, M failed">
     lane: relay

     ## Goal
     ...

     ## Done when
     ...

     ## Out of scope
     ...

     ## Stop and ask
     ...
     ```

     Header rules (the relay refuses a brief that breaks them, and creates nothing):
     - exactly these eight keys, lower case, each once, none empty, no trailing comment on a line;
     - `id`: lower-case letters, digits and `-` only, starting with a letter or digit, at most 40 characters (it
       becomes part of a Windows folder name). **The id starts the run id, which appears in the phone ping and in
       folder names: it must not name a study, cohort, feature, person or finding.** Use a neutral short id, such
       as `task-<yyyymmdd>-<n>` or a word for the code area (`add-one-toy`);
     - `class`: exactly one lower-case letter `a`-`d`, nothing else on the line;
     - `plan_stage`: `yes` or `no`; `lane`: `relay`;
     - `spec`: an absolute path as above (or `below`, when the spec is the text after the header; then do not write
       a separate `spec.md`);
     - `repo` an existing git top folder, `base` a commit in it.
     - the `## ` sections have these four headings; a field line such as `class: ...` must not appear in the body
       before the first `##` heading.

   The sections are for Qwen and Opus: **Goal** (what and why, short), **Done when** (checkable items, test
   names where known), **Out of scope** (what not to touch), **Stop and ask** (situations where Qwen must stop
   and put a question for review instead of choosing, for example an unsettled design choice named in the
   interview).

5. **Start the run** (class `a`; for b, c, d see step 6). From Bash or PowerShell:

   `Rscript "C:/Users/carbr446/Dev/llm-relay/relay.R" start "<absolute path of brief.md>"`

   Exit status of the command:
   - **0**: started. It prints `run id: <id>-<yyyymmdd>T<HHMM>` and the run folder, and the driver runs detached.
     Go to step 7.
   - **2**: refused, nothing was changed: the brief is not valid, and the relay prints each problem. Fix the brief
     and run the command again, **at most twice**; if it is still refused, stop and tell Carl the problems as
     printed. If a problem needs Carl's decision (a different base, a different class), ask him instead of
     guessing; never change `class` to make a brief pass.
   - **any other non-zero** (1): the run was not started. Tell Carl the exit code and that the relay's own
     message is in the command output; do not retry, do not read the run folder, do not run `continue`.

6. **Class b, c or d: still start the run; the relay refuses it and records why.** In Stage 2 only class `a` passes
   the relay's send gate; for any other class the relay stops the run before anything is sent to a model, writes a
   `refused` briefing and pings Carl, and the refusal is counted in the trial measurement. So the skill does not
   decide the refusal itself. Write a brief that carries only what Carl states:
   - ask Carl for what the header needs and he has not given (`repo`, `base`, `test_command`); do not look them up
     in the repo or anywhere else (rule 2). If Carl does not know the commit, `base: HEAD` is accepted. The test
     command is never run for a refused brief, so any command he gives is enough. `spec: below`, with the sections'
     text only what Carl said, as short as possible, and nothing sensitive pasted into it (a neutral one-line goal
     is enough);
   - `class:` is the letter Carl gave; `id` as in step 4; the folder and file as in step 4;
   - run the command of step 5 and handle its exit status the same way;
   - tell Carl, plainly, that the relay will refuse this run because only class `a` is accepted in Stage 2, that
     nothing is sent to any model, and that where such a task may go is decided by
     `C:\Users\carbr446\Dev\llm-relay\routing\ROUTING.md`.

7. **Tell Carl and end.** Say, in a few lines: the run id and folder as printed; that the run goes on in the
   background and that he will get a ping (`run <id>: needs you (<kind>)`) when it needs him or has finished (for
   class b, c or d: that the run ends refused, with a ping); that `Rscript relay.R status` shows it. Then stop. Do
   not wait for the ping, do not check the run.
   When a run is done, Carl runs `Rscript relay.R take <run id>` himself: it puts the approved work on a new branch.
