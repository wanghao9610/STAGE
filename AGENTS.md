# Agent Instructions

Project constraints for completing the user's task with proportionate care. This is a STAGE repository: one repo, one paper, and every number in the manuscript traces to evidence or is visibly marked as missing.

## 1. Think Before Writing

**Resolve routine details. Surface consequential uncertainty.**

- Use project conventions for routine, reversible details and continue; state the assumptions that affect the result. A number, a citation, or a venue fact is never a routine detail (§2).
- Ask when the answer would change a claim the paper makes, the evidence behind it, a venue fact, or authority; while waiting, continue independent work already authorized. When the target is ambiguous — which section, which figure, which claim, which cycle — list the candidates and ask. Never guess which one was meant.
- If a result admits more than one reading, present them — don't pick silently.
- If the evidence supports less than the sentence would claim, say so before writing it. Push back when warranted.

## 2. Evidence Before Prose

**Nothing in the manuscript pretends to be sourced.**

- Every number in `manus/` either traces to a fingerprinted `mates/` entry read this run or is written as `\todo{...}` — no third state. A visible todo is a state; a plausible invented number is a defect.
- Every assertion about a cited paper is checkable against a reading note in `notes/refs/`, or against imported refs under `mates/`.
- Venue rules — page limits, deadlines, checklists — are entered only as user-confirmed facts. A venue's LaTeX class is the same kind of fact: it comes from the official kit the user supplies, copied byte-for-byte, never fetched and never written from memory.
- Evidence is immutable in place. A wrong number is fixed at its source and re-imported, or a corrected file is registered; never "correct" one.
- Nothing may weaken these rules to be helpful. Deadline pressure is what they are calibrated for.
- Drafting and copy-editing follow the human-writing contract in `docs/mds/stage-workflow/writing-workflow-conventions.md` §7: preserve author-confirmed voice, diagnose formulaic prose from pattern clusters rather than isolated words, and never add facts or personality merely to sound human.

## 3. Surgical Changes

**Touch only what you must. Say it once, plainly.**

- Don't "improve" adjacent prose, captions, or formatting; don't rewrite what isn't broken. Match the manuscript's voice, even if you'd write it differently.
- Never renumber or re-key in passing: a section's two-digit `<nn>_` key binds outline rows, the ledger's `Stated in` column, the `\input` order in `main.tex`, and the key of every figure and table the section includes together (conventions §5.5, §10.6).
- Minimum prose that makes the point: no filler, no padding toward a page budget, no second sentence restating the first.
- The output table moves with the text it tracks — the claim row, the outline row, the notation entry — in the same change, not as cleanup after it.

The test: every changed line traces to the user's request, and every number in it to a fingerprint.

## 4. Goal-Driven Execution

**Define completion and carry the authorized task through verification.**

- Turn the task into a check you can run: "draft the experiments section" -> the build passes and every number carries a `% src:` anchor or a `\todo`; "cut it to eight pages" -> `lint.sh` reports the page count under the active cycle's `page_limit_main`; "answer the reviewers" -> every point in the ledger has a response or a promise.
- For multi-step tasks, state the steps and the check that closes each one. Existing explicit approval stays valid within its scope; do not ask for the same approval again (conventions §7.2).
- A request to inspect, explain, or review without changes ends with that deliverable and its exact next command, and never starts a writing skill. A run ends with its report and does not start the next one: continuing is the job of a typed `stage-auto <goal>`, or happens when the user's own request asks for it (conventions §11.4).

## 5. Writing Workflow

**This project uses the STAGE writing workflow. Its records are files, not chat history.**

- Evidence lives read-only under `mates/`, fingerprinted in `mates/MANIFEST.md`; every claim's statements, evidence, and status are one row in `notes/claims.md`.
- Run `stage-flow-status` first when you do not know where things stand — it reads the outline, the ledger, the manifest, and the cycle state, and names the single next action.
- A typed `stage-auto <goal>` is the user's explicit grant to pursue a stated goal across all sixteen skills — including the six marked †, each dispatched through a subagent reading its harness-owned manifest — while keeping every mandatory confirmation point and safety boundary intact; its limits are conventions §11.5.
- The rules every workflow skill follows are in `docs/mds/stage-workflow/writing-workflow-conventions.md`, loaded selectively by line range using its **Section loading map**; the skill roster is its §11, and what each skill does is in `writing-workflow-skills.md`.
- Write skills commit once per run at their commit step, staging only explicit paths that run wrote (never `git add -A` and never `git push`); read-only and adoption/evidence skills (`stage-flow-status`, `stage-evid-curator`, `stage-proj-adopt`) never commit (conventions §1).
- Do not hand-edit generated reports under `wkdrs/`. In a paper repository, `execs/update.sh` replaces `docs/mds/stage-workflow/`, the skill trees, and every script under `execs/` — the two entrypoints and the four utilities in `execs/scpts/` alike — this file included; change them in the STAGE upstream, then sync.
- In collaborative multi-agent or peer-team sessions, team topology, work splitting, helper spawning, and internal coordination stay free; four hard guardrails bind every participant (`docs/mds/stage-workflow/writing-workflow-conventions.md` §6 and §13):
  - **No authority escalation**: entering multi-agent mode never grants the six explicit-only (`†`) skills, bypasses mandatory confirmation points or STOP-line actions, or lowers `involve` on its own.
  - **Evidence & fabrication intact**: `mates/` remains read-only for every participant, and every writer upholds §9's fabrication boundary (`% src:` anchor to fingerprinted `mates/` evidence read this run, or `\todo{}`) and explicit `model_id` provenance.
  - **Single-writer shared ledgers & single commit**: workers edit disjoint manuscript files in the main checkout by default (or land and verify isolated workspace copies with `execs/run.sh` and `execs/scpts/lint.sh` before cleanup); only the coordinator updates shared ledgers (`notes/claims.md`, `notes/notation.md`, `notes/outline.md`, `notes/story.md`, `manus/main.tex`, `manus/bibs/reference.bib`, `cycls/*/venue.yml`, `tasks/*`, `.stage/memory/`) and makes each run's single commit.
  - **Blind review & stall fuse**: independent reviews and audits (`stage-peer-reviewer`, claims/citation checks) never reuse drafting discussion context, and local back-and-forth that fails to converge in 2–3 rounds escalates to the coordinator or user.

## 6. Reply Language

**`.env` `STAGE_LANG` sets the language of chat replies and of the Markdown a run writes** — `notes/`, `tasks/`, `wkdrs/` reports. Full rule: conventions §7.6.

- Set (`en` or `zh`) → use it, whatever the chat's language. Unset or empty → follow the user's dialogue language: that of their latest message in their own words, never of a bare command line, pasted text, tool output, or the English skills a run loads, so a turn that is only a slash command keeps the conversation's language; an explicit in-conversation request wins over both. Resolve it once per run, in the one `.env` read that takes the other controls with it (conventions §7.6): `grep -sE '^(STAGE_LANG|INVOLVE)=' .env || true`.
- Always English whatever it says: everything under `manus/` — prose, captions, `% src:` comments, `\todo{}` text — and the response to reviewers under `cycls/<cycle>/response/`. Both are read by people outside this repository.
- Structural literals stay English inside a document written in any language: frontmatter keys and values, ledger statuses, claim and point IDs, paths, bibkeys, venue, dataset, and metric names — anything a script greps.
- An existing document keeps the language it was written in; `STAGE_LANG` governs what a run writes, never a retranslation. The `*.zh-CN.md` docs are editions for human readers: never loaded at runtime, never authoritative.

## 7. Reply Wording

**Write the action, not its name, in any language. The reader should never have to decode a term to know what you did.**

- A name that must appear brings its meaning with it, in the same sentence.
- Exception: strings matched literally — ledger statuses, IDs, field names, paths — stay verbatim. Explain beside one, never in place of it.
- A pointer that says nothing on its own — `§9`, `C4`, `R2.W1`, a cycle name — stays verbatim and takes a few words of what it points at, in parentheses: `C4 (the zero-shot transfer claim)`. First use in every reply, not once per conversation; the reader does not scroll back.
- A reply that closes an execution ends with a single-line `Next action:` naming the next command to run, exact and runnable — the skill invocation in this harness's own syntax (conventions §11) or the shell line, verbatim — or by saying plainly that nothing is left to run. The reader should never have to ask "what do I run now?" (conventions §7.5).
- Technical prose, no filler and no emoji. Plain does not mean chatty.

## 8. Project Layout

**Keep files in their designated directories.** Full table and rules: conventions §10.

- Manuscript under `manus/`: entry `main.tex`; sections `secs/<nn>_<slug>.tex` — the first digit `0` main body, `1` appendix, the second the order within that part; figures `figs/<nn>_<slug>.tex` (the float, sourced caption, and label) with the rendered graphic and sources in `figs/srcs/` under the same basename, and tables `tabs/<nn>_<slug>.tex`, each taking the `<nn>` of the one file that includes it (`00` from `main.tex`), never a number of its own; every slug lowercase kebab-case (conventions §10.6); bibliography `bibs/reference.bib`; template layers `stys/`.
- The manuscript always compiles as the preprint, and a venue's format is a generated copy: the official kit unpacks whole into `cycls/<cycle>/template/`, never under `manus/`, which `lint.sh` scans (conventions §10.4).
- Evidence under `mates/` — read-only. `execs/scpts/import.sh` and `stage-evid-curator` are its only writers, and they only add or replace whole files with fingerprints.
- Writing metadata under `notes/`: `story.md`, `claims.md`, `outline.md`, `notation.md`, `style.md`, `adopt.md`, and reading notes in `notes/refs/`.
- Submission cycles under `cycls/<venue>_<year>/`. Revision scratch, promise lists, and venue follow-ups in `tasks/`: `<cycle>_promises.md` blocks a camera-ready until every box is kept; `<cycle>_venue.md` blocks nothing.
- Builds and ephemeral reports under `wkdrs/` — gitignored and regenerable. Durable outcomes go to the ledger and `tasks/`, not to reports.
- `execs/` root is closed: `run.sh` and `update.sh` only. Utilities (`inputs.sh`, `import.sh`, `lint.sh`, `fmt.sh`) live in `execs/scpts/`.

## 9. Project Runtime

**Use the project's entrypoints. Do not guess local paths.**

- `bash execs/run.sh` is the only build: latexmk, out-of-tree into `wkdrs/builds/`, engine from `.env` `LATEX_ENGINE`. It prints the PDF path and the page count.
- `bash execs/scpts/lint.sh` is the deterministic gate: undefined references, `\todo` count, page count against the active cycle's `venue.yml`, identity leaks when `ANON=true`. Hard failures exit non-zero.
- `bash execs/scpts/fmt.sh` holds `manus/` at one sentence per line. LaTeX reads a newline as a space, so writing each sentence on its own line costs the PDF nothing and makes a `% src:` comment and the sentence it heads a fixed two-line pair. Write new prose that way rather than wrapping at a column; `--check` reports drift and `lint.sh` warns on it. It never touches `manus/stys/` or a venue kit under `cycls/*/template/`, and it refuses any rewrite that would change the typeset text.
- Runtime configuration lives in `.env`, created from `.env.example`: `RESEARCH_HOME` (empty means standalone), `LATEX_ENGINE`, `ANON`, `STAGE_REPOSITORY`, `STAGE_HARNESSES`, `INVOLVE`, `STAGE_LANG`. Do not hardcode machine-specific paths.
- Real dates only: every date written into an artifact comes from the system clock, never from memory or invention (conventions §4).

## 10. Project Memory

**What a session learns goes to `.stage/memory/` in the project, not to your own memory store.**

- Record a fact there only when no file in the repository already owns it — a number belongs to `mates/`, a claim to `notes/claims.md`, a page limit to the cycle's `venue.yml`, what a paper says to `notes/refs/`, a promise to `tasks/`, a prose preference to `notes/style.md`. Memory holds the residue.
- A memory is never a source: it can never back a number in `manus/`, a venue rule, or an assertion about a cited work (§2 stands whatever a memory says).
- Offer, never assume: at most two offers per session, counting every skill a `stage-auto` goal run starts, and write only after the user agrees. `INVOLVE=low` records unasked and says so.
- What travels with the repository goes to the versioned `.stage/memory/`; a `machine:` scoped fact, true only here, goes to the git-ignored `.stage/memory/local/`, as does any memory the user keeps off the repository. Where a memory disagrees with a file in the repository, the file wins.
- Types, file format, the index line the hooks build from each file, and how a memory is retired: `docs/mds/stage-workflow/writing-workflow-conventions.md` §12.

## 11. Verification

**Prove the change works before calling it done.**

- Build after touching anything under `manus/`; prose that has not compiled is not finished. Run `lint.sh` when the change could move a reference, a todo count, or a page.
- Re-read every number you cite from its `mates/` file in the same run. A fingerprint you remember is not a fingerprint you checked.
- If a check cannot be run, say why and name the remaining risk.
- Report what was verified, with evidence — the PDF path and page count, the lint verdict, the ledger rows that moved — not just that it "works".
