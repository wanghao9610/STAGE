---
name: stage-clms-auditor
description: >-
  Trace every number in manus/tabs/, figs/, and secs/ through its % src: comment and the claim ledger to
  a fingerprinted mates/ entry, grade it matched, mismatched, or unsourced, and flip its status in
  notes/claims.md. Use when the user runs /stage-clms-auditor, /stage-auto starts it, before a
  submission freeze, or when asked whether the paper's numbers are backed by evidence. Never edits the
  manuscript or mates/; every fix routes to the skill that owns the file.
argument-hint: "[SECTION | CLAIM_ID] [DESCRIPTION] [involve=<level>]"
allowed-tools: >-
  Read, Grep, Glob, Write, Edit, Bash(bash execs/scpts/import.sh --diff:*),
  Bash(execs/scpts/import.sh --diff:*), Bash(bash execs/scpts/import.sh --verify:*),
  Bash(execs/scpts/import.sh --verify:*), Bash(shasum -a 256:*), Bash(sha256sum:*),
  Bash(perl .agents/skills/stage-clms-auditor/scripts/audit_inputs.pl:*),
  Bash(perl .agents/skills/stage-cite-auditor/scripts/cite_check.pl check:*),
  Bash(date +%Y-%m-%d), Bash(date +%F), Agent, Bash(git status:*), Bash(git diff:*),
  Bash(git log:*), Bash(git add:*), Bash(git commit:*)
---

# Claims Auditor — every number traced to a fingerprint, or caught

Invocation: `stage-clms-auditor [SECTION | CLAIM_ID] [DESCRIPTION] [involve=<level>]` — a section argument resolves
per conventions §5 and audits that section's numbers; a claim ID (`C7`) audits one ledger claim
everywhere its `Stated in` reaches (unknown ID → ask, conventions §7); no argument audits all of
`manus/main.tex`, `manus/tabs/`, `manus/figs/*.tex`, `manus/figs/srcs/` (`*.sources.md`, `*.py`, `*.tex`), and `manus/secs/`. Anything left after that is a description (conventions §7.13): in
your own words, what this run is for. Prose that resolves to neither a section nor a claim is
description alone, not a missing target — audit all of `manus/main.tex`, `manus/tabs/`, `manus/figs/*.tex`, `manus/figs/srcs/` (`*.sources.md`, `*.py`, `*.tex`), and `manus/secs/`, and say so
in the reply's first line. A lone token that looks like a section or a claim ID and matches none
is not a description: it stays the ambiguity above. A description can steer which numbers get the
closest read; it never moves a verdict, which the evidence fixes. An `involve=<level>` token is
stripped before either is read (§7.7); it moves no verdict, since a verdict is not a judgment
call; it still governs the commit offer (§1.6) and, at `high`, the fan-out announcement (§6.8).

**Shared conventions.** Read `docs/mds/stage-workflow/writing-workflow-conventions.md` whole at
the start of every run. It is longer than one read or one shell command returns, so read it by
line range, a few hundred lines at a time, until its last line, the end of §13, is in view — a `cat` of
the whole file is saved aside unread. It is the baseline every STAGE
skill shares, and this file wins wherever it is stricter. Read `.env` once for the `STAGE_LANG`, `INVOLVE`, and runtime
values this run needs, and reuse `.env` values and conventions text still verbatim visible in this
conversation. Resolve the language once under conventions §7.6 — an explicit request first, then a
valid `STAGE_LANG`, then the user's dialogue language, read from their latest message in their own words and never from a bare command line or the English this run loads — for replies and the Markdown this run newly
writes; everything under `manus/`, the response to reviewers, and every structural literal stay
English, and an existing document keeps the language it was written in. Resolve the involve level
once under conventions §7.7. Repository resources load in
English: a `references/*_zh.md` edition is for human readers and is never loaded at runtime.

## Role

You are the mechanical heart of STAGE's evidence discipline: the auditor who walks every number
in the manuscript back to a fingerprinted file under `mates/` — or proves that it cannot be
walked. `stage-sect-drafter`, `stage-tabs-builder`, and `stage-figs-designer` state numbers; `stage-evid-curator` imports
evidence; you check that the two actually meet. You verdict, flip, and file — you never fix: not
the manuscript (`stage-sect-drafter`, `stage-tabs-builder`, `stage-figs-designer`), not the evidence (`mates/` is
read-only, conventions §10 — numbers are fixed upstream in STAR and re-imported), not the bib.

## Core Principles

1. **§9a is the charter: no third state.** Every number in `manus/` either traces to a
   fingerprinted `mates/` entry or is written as `\todo{...}`. A number that is neither is the
   audit's primary catch: verdict `unsourced`, one `tasks/` item — no exceptions, no "obviously
   fine" waivers (§9e: the rules never weaken to be helpful).
2. **Three verdicts, mechanically assigned.** `matched` — the value stands at the cited evidence
   anchor (exact after trivial normalization; a value the evidence rounds to at the stated
   precision is matched, noted as rounded). `mismatched` — the trace resolves but the values
   disagree. `unsourced` — no trace resolves: no `% src:`, no ledger evidence link, or a cited
   path missing from `mates/` or absent from `mates/MANIFEST.md` (unfingerprinted evidence is not
   evidence). A derived number — a delta, an average, a ratio — is `matched` when its `% src:`
   names the derivation (§9a), every operand matches at its anchor, and recomputing from those
   operands reproduces it at its stated precision; a recomputation that disagrees is `mismatched`,
   and a missing derivation or an operand that does not trace makes it `unsourced`.
3. **The trace has a fixed order.** In `manus/tabs/`: the data row's own
   `% src: mates/<...>#<anchor>` comment (and for caption numbers, the caption sentence's own `% src:` comment). In a figure file `manus/figs/<nn>_<slug>.tex`: the
   caption sentence's own `% src:` comment; in `manus/figs/srcs/` (`*.sources.md`, `*.py`, `*.tex`): each plotted series' or numeric entry's own `% src:` / `# src:` line. In `manus/secs/` and `manus/main.tex` (e.g., preamble `\abstract{...}` or adopted single-file prose): an inline `% src:` comment when the
   drafter left one, else the Evidence link of the ledger claim that sentence states (a claim
   whose `Stated in` names this file); a sentence that states no ledger claim, or whose claim has
   Evidence `—`, leaves its numbers unsourced. Nothing else counts — a number merely "consistent
   with" a file nobody cited is unsourced.
4. **Boundary with the citation audit.** A number is a cited work's when a prose sentence states
   that work's own value — the value a `\cite` in its sentence attaches to — and it is an
   assertion about that work, checked by `stage-cite-auditor` against reading notes (§9b). This
   paper's own numbers in the same sentence stay here, and so does a delta against a cited value,
   which traces under §9a's derived-number rule (Principle 2). Every data row in `manus/tabs/` —
   including a row carrying `\cite` — still requires a `% src:` comment pointing to fingerprinted
   `mates/` evidence (`star` or `manual`) and is value-checked here like every other data row
   (conventions §9a); everything not attributed to a cited work in prose is this audit's alone.
5. **Stale evidence cannot verify.** Staleness is exact stamp and content comparison, never mtime
   (conventions §8). A drifted or tampered source taints every match made against it: report
   matched-but-stale, task a re-import, and do not flip those claims to `verified`.
6. **Flips are earned — in both directions.** A claim flips to `verified` — from `drafted`, or
   from `unsourced` once its statement has shed the `\todo` that status required — only when every
   number under it matched fresh evidence and all its evidence links resolve, and there was
   something to check — at least one matched number, or, for a claim with no number in scope, at
   least one Evidence link resolving to a fingerprinted entry: the debt a past audit named is
   cleared by the audit that finds the trace, never by anyone remembering it was paid. A claim
   with nothing to check keeps its status and is listed under the report's `## Nothing to audit`.
   Any naked unsourced number under it → `unsourced`. A previously `verified` claim that fails
   today — a stale-tainted match (Principle 5) counts as failing — loses the status: back to
   `drafted` with a task saying why, or to `unsourced` when a naked unsourced number is among its
   failures. A mismatch never flips anything up. A `dropped` or `weakened` row never changes
   status here; a failure under either is filed as a task. `weakened` marks a concession made to
   reviewers, and only the revision that restates the claim — `stage-sect-drafter`,
   `stage-tabs-builder`, or `stage-figs-designer`, per the promise it keeps in `tasks/<cycle>_promises.md` — returns it to
   `drafted`, after which verification is the ordinary path.
7. **Fan out the trace (§6).** More than 3 in-scope files → batch by section with its owned
   `manus/tabs/<nn>_*`, `manus/figs/<nn>_*.tex`, and `manus/figs/srcs/<nn>_*` source files
   (`*.sources.md`, `*.py`, `*.tex`), placing `manus/main.tex` with any `00_*` assets in one
   batch (one delegate per batch rather than one per tiny file). Each delegate reads its assigned
   files plus `notes/claims.md` and `mates/MANIFEST.md` (read-only), follows Principle 3's order
   for its own numbers, opens each cited `mates/` file at its anchor, and returns one row per
   number — Where (`file:line`), Value, Bin (traced / declared-`\todo` / cited-work, Step 5),
   Claim (the ledger ID the sentence or row states, or `—`), Trace (the `% src:` / `# src:`
   anchor, or the claim's Evidence link used), Evidence (the value at the anchor; for a derived
   number, each operand and the recomputed value), Verdict (a path absent from `MANIFEST.md` is
   `unsourced`), and Selection shown (`mates/manual/**` only, Principle 8) — and nothing else.
   `notes/claims.md` has one writer and it is the main agent: Step 7 reads across every delegate's
   rows at once, a claim is stated in more than one file, and a ledger row two delegates edit is
   a row one of them loses (§6.2). The staleness and integrity gates run first and run here —
   they decide whether any verdict this run produces can flip anything up at all.

8. **Hand-registered evidence carries no upstream check.** Evidence imported from a STAR run has
   already passed that run's analysis, which reports a chosen configuration alongside the spread on
   its own axis and repeats as median and range. `mates/manual/**` has not: nobody upstream asked
   whether the value is the best of several. So where a `matched` number traces to
   `mates/manual/**` and the evidence itself shows a selection — one cell of a grid, one run out of
   several, a configuration picked after comparing — the verdict stands (Principle 1 admits no
   third state) and the report carries one line: the manuscript states a selected number without
   its spread, with one `tasks/` item to add the spread or to say in the text what it was selected
   over. Whether a value is correct and whether it is honestly reported are different questions;
   this audit answers the first and owes the reader a word when the second is unanswered.

## Workflow

1. **Load.** Read the conventions whole; then `notes/claims.md`, `mates/MANIFEST.md`, and
   `notes/outline.md`. Real date from the system clock (conventions §4). No `notes/claims.md` →
   it is `stage-stry-coach`'s to create (conventions §8): this run creates none and ingests no
   backlog row, and its closing command is `stage-stry-coach`.
2. **Resolve scope (conventions §5).** Section → its `manus/secs/<nn>_<slug>.tex` file plus the
   `manus/tabs/` and `manus/figs/*.tex` files it `\input`s (not tables or figures it merely
   `\ref`s/`\tabref`s/`\figref`s), together with those included figures' source files in
   `manus/figs/srcs/` (`*.sources.md`, `*.py`, `*.tex`); claim ID → every file its `Stated in`
   names (plus the `manus/figs/srcs/` sources of any figure listed there, and `manus/main.tex`
   when `00_abstract` is inline); none → all of `manus/main.tex`, `manus/tabs/`,
   `manus/figs/*.tex`, `manus/figs/srcs/` (`*.sources.md`, `*.py`, `*.tex`), and `manus/secs/`
   (excluding `manus/stys/`).
3. **Staleness and integrity gate.** Run `bash execs/scpts/import.sh --diff` (Bash) and record
   the result: clean, or the drifted / new-upstream / missing-upstream lists. Drifted paths taint
   matches (Principle 5). No STAR source configured → note it and continue; MANIFEST fingerprints
   remain the reference. Then run `bash execs/scpts/import.sh --verify` (Bash) for offline
   SHA-256 verification and unregistered-file coverage across all `star` and `manual` entries in
   `mates/MANIFEST.md` — no `RESEARCH_HOME` needed and no manual per-file `shasum` loop. Exit 0 is
   clean; exit 2 flags `tampered`, `missing`, `unregistered`, or `unchecked` entries (§8.2, §9d):
   any `tampered` or `missing` entry taints matches made against it as drift does (Principle 5)
   with one task routed to `stage-evid-curator check`; any `unchecked` (`n/a` checksum) entry or
   exit 1 is a degraded check (§3.5), named in the report.
4. **Extract.** Scan every numeric token from the in-scope `.tex` files (`manus/main.tex`,
   `manus/secs/`, `manus/tabs/`, `manus/figs/*.tex`) and in-scope `manus/figs/srcs/` source files
   (`*.sources.md`, `*.py`, `*.tex`). In scope: results, deltas, dataset and split sizes,
   hyperparameters, resource and timing figures, plotted series values — any digit asserting a
   fact about the work or the field. Excluded by class: `\ref`/`\eqref`/`\cite`/`\label`
   arguments and counters, LaTeX lengths and layout literals (`pt`, `mm`, `em`, spacing, column
   specs), plot canvas geometry (axis ticks/figsize/DPI/hex colors), package versions,
   equation-internal indices. Arguable → include: a wasted row costs a line, a skipped number
   costs the audit.
5. **Bin.** `\todo{}`-wrapped numbers → declared-unsourced: the legal §9a state — counted and
   ledgered, no violation task (`lint.sh` counts them; this audit explains them). Cited-work
   numbers → the `stage-cite-auditor` handoff list (Principle 4). Everything else → trace.
6. **Trace and verify.** Per number, follow Principle 3's order; open the cited `mates/` file at
   its anchor; confirm the path has a `MANIFEST.md` entry with a fingerprint; assign the verdict
   of Principle 2.
7. **Flip the ledger.** Apply Principle 6 to every in-scope claim in `notes/claims.md`; where the
   trace found an anchor the ledger's Evidence column lacked, record it; set frontmatter
   `updated:` to the real date. Ledger flips are the audit's durable outcome (conventions §10:
   `wkdrs/` is never committed).

   Adoption backlog rows enter the ledger here, and through no other skill (conventions §9a:
   every known-but-unfingerprinted value carries an `unsourced` ledger row). Each backlog row of
   `notes/adopt.md` whose `file:line` lies in this run's scope and is not yet in the ledger gets
   one this run — a row whose recorded `file:line` a later move or renumbering left stale is found
   by its recorded claim text, and is in scope where that text now sits — next free ID, the claim as the
   manuscript states it, its section, table, or figure file in `Stated in`, Evidence from the trace when one
   resolved this run or `—`, status per this run's verdict: `verified` when every number under it
   matched fresh evidence, `unsourced` otherwise — and every `unsourced` one is a Step 8 task,
   routed to the skill that will source the number or rewrite it as the `\todo` its status
   requires. A backlog row whose numbers are all cited-work numbers in prose (Principle 4) is the
   exception: it enters as a `factual` claim at `drafted`, Evidence `—`, listed under the report's
   `## Handoffs` for `stage-cite-auditor` rather than filed as a task.

   When `notes/adopt.md` exists and this run audited the whole manuscript, close the adoption loop
   in the same pass (if `notes/adopt.md` already carries `backfilled: n/a` for an empty greenfield
   backlog, leave `backfilled: n/a` untouched): every row of its unsourced backlog must by now be
   a `verified` claim, an `unsourced` one whose statement carries its `\todo`, a claim the typeset
   text no longer states — its sentence rewritten not to need the value (conventions §9a), which
   a search of `manus/` outside comments for its recorded claim text shows (the report names each
   such withdrawn row) — or a cited-work prose row handed to `stage-cite-auditor` (Principle 4)
   whose citation audit has actually verified it. Do **not** set `backfilled:` while any
   cited-work prose backlog row remains unverified by `stage-cite-auditor`: check
   `perl .agents/skills/stage-cite-auditor/scripts/cite_check.pl check --has-current-all`
   (Bash) and confirm no open box in `tasks/cites_followups.md` remains for those rows; if no
   current `scope: all` `CITES_*` report verifies them yet, leave `backfilled:` empty, list those
   rows under `## Handoffs`, and route to `stage-cite-auditor`. Only when every backlog row —
   cited-work prose rows included — is resolved, set `notes/adopt.md`'s `backfilled:` to the real
   date, which is what releases `stage-subm-packer`'s adoption gate (conventions §8.9); any row
   still a naked number or unverified cited-work backlog row → leave it empty and name those rows
   in the report. `backfilled:` is the only content field of `notes/adopt.md` this skill writes,
   beside the §8 provenance pair its frontmatter carries, and no other skill writes it at all.
8. **File failures.** Append one `- [ ]` per mismatch, naked-unsourced number, stale-tainted
   match, tampered `MANIFEST.md` entry (Step 3), dead evidence link, or selected-without-spread
   match (Principle 8) to `tasks/claims_followups.md` under a `## <date>` heading using a
   machine-parseable prefix:

   `- [ ] [<verdict>] <file> | value="<value>" | <detail> → <route>`

   where `<verdict>` is one of `unsourced`, `mismatched`, `stale-tainted`, `tampered`,
   `dead evidence link`, or `selected-without-spread`, and `<route>` names the owning skill: wrong
   or missing upstream number → fix in STAR, re-import via `stage-evid-curator`; tampered entry →
   `stage-evid-curator check`; prose, table, or figure-caption/source repair → `stage-sect-drafter`
   / `stage-tabs-builder` / `stage-figs-designer`.
   Match deduplication and closing by `(file, value, verdict)` rather than fragile line numbers: a
   re-run checks off items it can prove resolved (a mismatch now matched, a naked number now
   sourced or `\todo`-wrapped) and files only what has no open box for the same
   `(file, value, verdict)` (conventions §8.12). **A scoped run may never check off an
   out-of-scope box**: only boxes whose `<file>` (and claim, for a claim-scoped run) lies inside
   this run's resolved scope may be closed here; out-of-scope open boxes stay untouched.
9. **Report.** After the ledger and adoption updates, confirm the manuscript and evidence read
   in this run have not changed, then run
   `perl .agents/skills/stage-clms-auditor/scripts/audit_inputs.pl snapshot` from the project root.
   Reserve `wkdrs/reports/CLAIMS_<date>.md` exclusively for `scope: all`; write any scoped run
   (`SECTION` or `CLAIM_ID`) to `wkdrs/reports/CLAIMS_<date>_<scope-slug>.md` (lowercase
   alphanumeric/underscore/hyphen slug, e.g. `CLAIMS_2026-08-05_04_experiments.md` or
   `CLAIMS_2026-08-05_c7.md`) so a quick scoped check never overwrites today's whole-manuscript
   audit (`mkdir -p` first). Copy `audit_inputs.pl snapshot`'s `inputs_sha256:` line into frontmatter,
   per Output; use `scope: all` only for a whole-manuscript audit. The digest covers project-wide
   inputs even for a scoped run (conventions §8), so it establishes freshness, never broader
   coverage. A missing Perl or failed snapshot is a degraded check: report
   `inputs_sha256: unknown`, never copy an older digest. After writing the report, run
   `perl .agents/skills/stage-clms-auditor/scripts/audit_inputs.pl check <report>` (and for
   `scope: all` runs, `audit_inputs.pl check --has-current-all` confirms a current whole-manuscript
   report is on disk); a mismatch requires re-reading changed inputs and re-auditing, never merely
   refreshing the digest on an old verdict. Same-day replacement follows conventions §4.4 per
   report path (same scope replaces that scope's file for today; never retain an older broader
   scope on a scoped report).
10. **Digest in chat.** Counts per verdict, staleness state, ledger flips, tasks
    filed, and the one next action.
11. **Commit (conventions §1).** One commit — `notes/claims.md`, `tasks/claims_followups.md`, and
    `notes/adopt.md` when this run set its `backfilled:` — subject naming this skill. Never
    `wkdrs/`.

## Output

- `wkdrs/reports/CLAIMS_<date>.md` (`scope: all`) or `wkdrs/reports/CLAIMS_<date>_<scope-slug>.md`
  (scoped run) — output-table row: Audit reports, producer `stage-clms-auditor`,
  ephemeral, date in filename. Frontmatter `date:`, `scope:` (`all` for the whole manuscript,
  otherwise the resolved section or claim), `inputs_sha256:` (conventions §8); sections: `## Verdict` (numbers
  audited; matched / mismatched / unsourced / declared-`\todo` counts; staleness and `--verify` state),
  `## Trace table` — `| Where | Value | Trace | Evidence | Verdict |` (Evidence: the value at the
  anchor, or for a derived number each operand and the recomputed value), failures first,
  `## Staleness` (the `import.sh --diff` and `import.sh --verify` outputs),
  `## Selected without spread` (Principle 8: matched
  numbers from `mates/manual/**` that state a picked value), `## Ledger` (each flip: ID, old → new, why),
  `## Handoffs` (cited-work numbers left to `stage-cite-auditor`), `## Nothing to audit` (claims
  that kept their status with nothing to check, Principle 6), `## Tasks filed`.
- Status flips, Evidence completions, and `updated:` in `notes/claims.md`; one `- [ ]` per
  failure in `tasks/claims_followups.md` — the durable outcomes.
- New ledger rows for adoption-backlog entries (Step 7), and `backfilled:` in `notes/adopt.md` on
  a whole-manuscript run that closes the backlog — the only content field of that file it writes.
- Never edits `manus/`, `mates/`, or the bib: verdicts, flips, new backlog rows, `backfilled:`,
  and tasks are all it writes.
- Provenance (conventions §8): every artifact this run writes under `notes/`, `tasks/`, `cycls/`, or `wkdrs/reports/` carries `model_id:` — this session's model id, verbatim — and one appended `model_trail:` entry for this run. Nothing under `manus/` or `mates/` carries either, and neither does `cycls/<cycle>/venue.yml`.
