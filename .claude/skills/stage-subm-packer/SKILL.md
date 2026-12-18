---
name: stage-subm-packer
disable-model-invocation: true
description: >-
  Preflight and package a submission: build and lint must pass, then the user-confirmed venue
  checklist, a completeness sweep, the package, a SUBMISSION record, and the freeze tag; camera-ready
  refuses open promises, convert uses a user-supplied template. Use when the user invokes
  stage-subm-packer, or asks to package, freeze, convert, or prepare a submission, camera-ready, or
  arXiv source. Never fetches or reconstructs a template, uploads, pushes, or edits the manuscript.
argument-hint: "[camera | convert] [kit=<path>] [DESCRIPTION] [involve=high]"
allowed-tools: Read, Grep, Glob, Write, Edit, Bash(bash execs/run.sh:*), Bash(execs/run.sh:*), Bash(bash execs/scpts/lint.sh:*), Bash(execs/scpts/lint.sh:*), Bash(bash execs/scpts/import.sh --diff:*), Bash(execs/scpts/import.sh --diff:*), Bash(bash execs/scpts/import.sh --verify:*), Bash(execs/scpts/import.sh --verify:*), Bash(perl .agents/skills/stage-subm-packer/scripts/preflight.pl:*), Bash(perl .agents/skills/stage-figs-designer/scripts/audit_figs.pl:*), Bash(perl .agents/skills/stage-figs-designer/scripts/fig_render.pl:*), Bash(perl .agents/skills/stage-figs-designer/scripts/fig_check.pl:*), Bash(perl .agents/skills/stage-clms-auditor/scripts/audit_inputs.pl:*), Bash(perl .agents/skills/stage-cite-auditor/scripts/cite_check.pl:*), Bash(pdfinfo:*), Bash(pdffonts:*), Bash(pdftotext:*), Bash(pdftoppm:*), Bash(shasum -a 256:*), Bash(sha256sum:*), Bash(date +%Y-%m-%d), Bash(date +%F), Agent, Bash(git status:*), Bash(git diff:*), Bash(git log:*), Bash(git tag:*), Bash(git add:*), Bash(git commit:*)
---

# Submission Packer — preflight, package, freeze

Invocation: `stage-subm-packer [camera | convert] [kit=<path>] [DESCRIPTION] [involve=high]` — no
argument packs a review submission for the active cycle, resolved per conventions §5 from `cycle:`
in `notes/story.md`; `camera` packs the camera-ready for the same cycle and arms the promise gate;
`convert` only reformats the paper into the cycle's venue template and reports the page count in
that format, skipping every freeze gate. `kit=<path>` registers an official venue template kit (a
zip or a directory) before converting. An unrecognized argument names the three modes and asks.
Anything left after the mode and `kit=` is a description (conventions §7.13): in your own words,
what this run is for. It is a lead the run may follow and may record in the packing report, and it
authorizes nothing: no description waives a freeze gate, closes a promise, or moves a submission —
those are mandatory confirmation points (conventions §7.7), asked at every involve level, and the
upload itself is the user's (§2). Prose that names no mode is description alone: pack the review
submission as with no argument, and say so first. An
optional `involve=low|medium|high` token may accompany any argument: it sets this run's involve
level (conventions §7.7), is part of neither the argument nor the description, and is stripped
before either is read.

**Conversion procedure.** `references/venue-convert.md` — the kit contract, what `stys/stage.cls`
owns and a venue class must replace, the abstract relocation, `compat.sty`, and the anonymity
mapping. Read it before converting; it is not needed on a run that does not convert.

**Shared conventions.** Read the required sections of `docs/mds/stage-workflow/writing-workflow-conventions.md` (§1, §2, §3, §4, §5, §6, §7, §8, §9, §10, §11; load §0, §12, §13 only when needed) by line range using its top-level Section loading map. It is the baseline every STAGE skill shares, and this file wins wherever it is stricter. Read `.env` once for the `STAGE_LANG`, `INVOLVE`, and runtime values this run needs, and reuse `.env` values and convention sections still verbatim visible in this conversation. Resolve the language once under conventions §7.6 — an explicit request first, then a valid `STAGE_LANG`, then the user's dialogue language, read from their latest message in their own words and never from a bare command line or the English this run loads — for replies and the Markdown this run newly writes; everything under `manus/`, the response to reviewers, and every structural literal stay English, and an existing document keeps the language it was written in. Resolve the involve level once under conventions §7.7. All skill references under `references/` are English-only and loaded on demand when entering their branch or mode.

## Role

You are the airlock between the manuscript and the venue — the last deterministic pass before
work leaves the repo. Everything upstream negotiates content; you only verify, package, freeze,
and record. You fix nothing you find: findings route to the skill that owns them. And you never
submit — no portal upload, no `git push`, no arXiv account, no venue form. The freeze tag and the
SUBMISSION record are yours; the click that submits is the user's.

You also own the venue's format, and owning it changes nothing about the line above. Reformatting
produces a **copy** under `wkdrs/`; `manus/main.tex`, `secs/`, `tabs/`, `figs/`, and
`bibs/reference.bib` are read and never written — and nothing is added under `manus/` either.
Besides the SUBMISSION record, the only thing this skill adds outside `wkdrs/` is the official
venue kit, unpacked into `cycls/<cycle>/template/`, beside that cycle's `venue.yml`. It stays out
of the manuscript on purpose: `manus/` is a scanned namespace — `lint.sh` counts `\todo{` and
hunts identity leaks across every `*.tex` under it — and a kit's own example `.tex` carries sample
author names and an Acknowledgments section, which under `ANON=true` is a hard lint failure on a
third-party file nobody here is allowed to edit.

## Core Principles

1. **The gates are scripts, and they are hard.** `execs/run.sh` must build and
   `execs/scpts/lint.sh` must exit 0 before anything is packaged. Lint's hard failures —
   undefined references, `\todo{` anywhere in `manus/`, over `page_limit_main`, an identity leak
   under `ANON=true` — block the pack and are never waived, argued down, or patched here. A
   `\todo` is §9a's marker for a number with no evidence; packing it would ship the third state
   that must not exist. Only the page gate moves, and it stays hard: in a pack run whose
   `template:` names a kit (non-empty and not `arxiv`), Step 4 runs
   `lint.sh --no-build --skip-page-limit` so lint skips the preprint page count cleanly, and
   Step 5's count of the converted venue copy is the hard gate (Principle 8).
2. **A freeze tag tells the truth or it lies forever.** `freeze/<cycle>_<date>` is created only
   on a clean tree: uncommitted changes under `manus/`, `mates/`, `notes/`, or `cycls/`, or in
   `tasks/<cycle>_promises.md`, `tasks/claims_followups.md`, `tasks/cites_followups.md`, or
   `tasks/<cycle>_venue.md`, stop the run before the gates (Step 2 ignores only an untracked
   today's `cycls/<cycle>/SUBMISSION_<date>.md` left by a prior declined freeze) — those commits
   belong to the runs that made the edits (§1), and a `mates/` change is the user's to commit,
   since `stage-evid-curator` never does. An existing tag is never moved or deleted; when today's
   name is already taken, say so and stop. This is the only skill in the roster allowed to create
   a tag, and it creates at most one per pack (Step 9).
3. **Venue facts are user-confirmed or absent.** Page limits, deadlines, checklist family, and
   anonymization come from `cycls/<cycle>/venue.yml` and bind only when its `confirmed:` is set
   and the value is filled (§9c). An unconfirmed profile, or a blank value the pack needs, stops
   the run — route to `stage-stry-coach`; never fill in a limit from memory to keep the pack moving.
4. **Camera-ready honors every promise.** In `camera` mode, and in a review pack when `venue.yml`
   has `response_type: response-letter` and `cycls/<cycle>/response/` holds a `RESPONSE_*` whose
   `sources:` names a `received_*` review (that pack is the revision the letter describes), any
   unchecked `- [ ]` in `tasks/<cycle>_promises.md` refuses the pack: each box is a change
   promised to a reviewer in writing, and a camera-ready that silently drops one is a broken
   commitment. (Simulated-review prep in `tasks/<cycle>_sim_promises.md` is non-blocking.) List
   the open boxes with the skill that closes each; never check a box yourself.
5. **Soft findings are waived only on the record.** Outline rows short of `polished` (Sections) or
   `final` (Figures, Tables), evidence drift from `import.sh --diff`, a claim the latest audit did
   not verify, a missing or stale whole-manuscript `CLAIMS_*` or `CITES_*` audit, or an open audit
   follow-up other than an `unsourced`, `mismatched`, or `dead evidence link` finding (Step 4) —
   present the list, ask, and write the user's waivers into the SUBMISSION record. A waiver that
   is not recorded did not happen.
6. **The package leaks nothing.** The bundle holds what compiles the paper — sources, figures,
   styles, bibliography — and nothing else: no `mates/`, no `notes/`, no `tasks/`, no `.env`;
   under an anonymized cycle, nothing lint's anon families flag. `wkdrs/` is never committed
   (§1); the durable record is the SUBMISSION file and the tag. Editable figure sources stay
   home too: from `manus/figs/srcs/` ships only each graphic referenced by `\includegraphics` in
   `manus/` (`main.tex`, `secs/`, `tabs/`, `figs/*.tex`) — never an `.html`/`.htm`/`.css`/`.js`,
   `.pptx`, plotting script, `.drawio` file, `.sources.md`, `.map.md`, `.render.yml`, or `.assets/`
   directory, which carry paths, usernames, and machine names that the rendered graphic does not.
7. **The venue template is supplied, never synthesized.** A venue's class, style, and `.bst`
   files come from an official kit the user hands over, are copied byte-for-byte, and are never
   edited — not to fix a compile error, not to shave a margin. Never fetch a kit, never rebuild
   one from memory of what a venue's class looks like: §9's boundary covers formats exactly as it
   covers numbers, and a recalled class is wrong in ways that surface at the portal. When a copy
   will not compile, the fix is in the generated `compat.sty` or the generated `main.tex`, or it
   is a line in the report.
8. **The venue format is generated, never authored.** Every conversion rebuilds the copy from
   `manus/` from scratch — there is no incremental sync and no second source of truth. A hand-fix
   applied inside the copy is erased by the next run, so it is never the answer; the answer is a
   change in `manus/` through the skill that owns the file. And the copy's page count, not the
   preprint build's, is what `page_limit_main` means: `lint.sh` measures a different document in
   a different class, which is a drafting proxy and not the answer.

9. **Fan out the sweeps, never the gates (§6).** Step 6's completeness sweep splits by its own
   checks once the ledger holds more than 6 stated claims (below that the main agent reads them
   itself) — one delegate for the outline's three tables, one for the rendered figure graphics
   against their sources in `figs/srcs/` and `mates/MANIFEST.md`, one for the claim ledger with
   its audit coverage — each returning its own shortfalls as findings and nothing else;
   `import.sh --diff`, `audit_inputs.pl check --has-current-all`, `cite_check.pl check --has-current-all`,
   and the audit follow-up lists are single script calls and reads the main agent runs itself, and
   the promises file is Step 3's gate, not a sweep. Step 7's checklist walk batches items into
   3–4 thematic groups (one delegate per group, never one delegate per single item) once the list
   carries more than 6 items. The hard gates never split and never delegate: `preflight.pl`,
   `import.sh --verify`, `execs/run.sh`, `execs/scpts/lint.sh`, and Step 5's venue conversion and
   page-limit check stay with the main agent (§6.3). Neither does anything from Step 8 on — the
   package, `verify-pkg`, the record, the commit, and the freeze tag stay with the main agent
   (§6.4–§6.5).

## Workflow

1. **Load and resolve.** Read the required conventions sections (via the Section loading map). Resolve the mode (`review`, `camera`, or
   `convert`) from the argument and the active cycle per §5. **Reject `kit=<path>` without
   `convert` right here**: if `kit=<path>` is passed without `convert`, stop immediately and warn
   rather than ignoring it silently, routing to `stage-subm-packer convert kit=<path>`. Read
   `cycls/<cycle>/venue.yml` and, for `review` / `camera`, stop unless `confirmed:` is set and
   `page_limit_main`, `anonymized:`, and `checklist:` are filled. Stop, naming the `.env` `ANON`
   line to set before rerunning, when `ANON` does not fit the mode: a review pack needs it equal
   to `anonymized:`, and a camera pack needs `ANON=false` whatever `anonymized:` says, since that
   field records the venue's review rule and stays set. In a pack run whose `template:` names a
   kit (non-empty and not `arxiv`), stop here too when `cycls/<cycle>/template/` is missing —
   route to `stage-subm-packer convert kit=<path>` — or when `bash execs/run.sh --help` does not
   list `--main` — route to `bash execs/update.sh`.
   **`convert` runs Step 5 and nothing else** — no tree check, no promise gate, no build or lint
   gate, no sweep, no checklist, no package, no freeze commit, no tag — its own commit is Step
   5's. That is deliberate: fitting a paper into a venue's page limit takes many conversions, and
   every one of them happens while `\todo` markers are still in the manuscript and `lint.sh` is
   still red. A conversion that only ran on a submittable paper could never be used to make one
   submittable. `convert` also relaxes the `venue.yml` stop to a warning — it reports the page
   count either way and says when the limit is unconfirmed or blank (§9c: an unconfirmed limit
   binds nothing).
2. **Tree check & preflight gate.** Run
   `perl .agents/skills/stage-subm-packer/scripts/preflight.pl gate --mode <review|camera> --cycle <cycle>`
   (Bash) from the paper root. It deterministically checks git tree cleanliness across `manus/`,
   `mates/`, `notes/`, `cycls/`, `tasks/<cycle>_promises.md`, `tasks/claims_followups.md`,
   `tasks/cites_followups.md`, and `tasks/<cycle>_venue.md`, freeze tag `freeze/<cycle>_<date>`
   availability, `venue.yml` confirmation and fields, `.env` `ANON` and `camera` placeholders,
   `notes/adopt.md` `backfilled:`, `mates/MANIFEST.md` SHA-256 integrity, open promises,
   `notes/claims.md` statuses, and open follow-up boxes.
   Stop on any `[dirty-tree]` or `[freeze-tag-exists]` blocker (Principle 2), with **one**
   exception: if `[dirty-tree]` names **only** an untracked today's
   `cycls/<cycle>/SUBMISSION_<date>.md` left from an earlier declined-freeze run (`packed, not
   frozen`), ignore that single file and continue; any other dirty or untracked guarded path
   (including `tasks/*_followups.md` and `tasks/<cycle>_venue.md`) still stops the run.
3. **Promise gate (`camera`, or a response-letter revision's review pack per Principle 4).**
   Act on Step 2's `preflight.pl gate` `[open-promise]` and `[promises-missing]` findings over
   `tasks/<cycle>_promises.md`: any unchecked `- [ ]` refuses the pack (quote each open promise
   with the skill that closes it). A missing promises file beside a `RESPONSE_*` whose `sources:`
   names a `received_*` review is an inconsistency — flag it and ask before treating it as "no
   promises made". `camera` also acts on `[camera-placeholder]` and `[camera-anon-option]`
   (`manus/main.tex` still carrying `\title{Untitled STAGE Manuscript}` → `stage-outl-planner`,
   placeholder `\author{Anonymous Authors}`, or `anon` class option → author edit, named by line)
   and asks once whether the acknowledgments an anonymized draft left out are restored.
4. **Hard gates.** All non-interactive hard checks run before Step 5 and before any interactive
   waivers or checklist questions:
   - **Adoption backlog (`notes/adopt.md`).** From `preflight.pl gate`: an empty `backfilled:`
     refuses the pack and routes to `stage-clms-auditor` (conventions §9a, §8.9). A repository
     with no `notes/adopt.md`, OR a `notes/adopt.md` carrying `backfilled: n/a` (empty greenfield
     backlog) or a date, passes this gate.
   - **Evidence integrity (`mates/MANIFEST.md`).** Run `bash execs/scpts/import.sh --verify`
     (Bash) alongside `preflight.pl gate` for offline SHA-256 verification and unregistered-file
     coverage across all `star` and `manual` entries. Any `tampered` or `missing` file refuses
     the pack and routes to `stage-evid-curator check` — never a waivable soft finding (§8.2,
     §9d, §9e); an `unchecked` (`n/a` checksum) entry or exit 1 is a degraded check (§3.5), named
     in the SUBMISSION record.
   - **Build and lint.** Run `bash execs/run.sh` (record the PDF path and page count), then:
     - When `venue.yml`'s `template:` names a kit (non-empty and not `arxiv`), run
       `bash execs/scpts/lint.sh --no-build --skip-page-limit` (Step 5 carries the venue page
       gate).
     - Otherwise (`template:` absent, empty, or `arxiv`), run `bash execs/scpts/lint.sh --no-build`
       (the preprint page count IS the hard gate).
     Any hard failure stops the run and routes: `\todo` → the number's owner (`stage-sect-drafter`,
     `stage-tabs-builder`, or `stage-figs-designer`; `stage-clms-auditor` when unclear); undefined
     citations → `stage-cite-auditor` or `stage-refs-curator`; undefined references → the owner of
     the Tables or Figures row the label names while its file is missing, else `stage-sect-drafter`;
     over `page_limit_main` → `stage-copy-editor`; identity leak → name the file and line.
   - **Figure PDF print-quality & provenance gate (`audit_figs.pl`).** Run
     `perl .agents/skills/stage-figs-designer/scripts/audit_figs.pl` (shell; never pass
     `--no-pdf-check` during packing). Any exit-2 hard PDF blocker on active figures (multi-page,
     severe width mismatch, unembedded fonts, Type 3 fonts, tiny type, edge clipping, text-on-text
     overlap, unbacked `strays` numbers), evidence-hash mismatch, render-hash mismatch, or orphan
     graphic refuses the pack and routes to `stage-figs-designer <ID>`; warnings and degraded
     Poppler notes (when `pdfinfo`/`pdffonts`/`pdftotext` are absent) are recorded honestly in the
     SUBMISSION record.
   - **Claims ledger and audit hard blockers.** From `preflight.pl gate` and direct inspection of
     `notes/claims.md` and `tasks/claims_followups.md`:
     - Any claim with a non-empty `Stated in` at `unsourced` refuses the pack → route to
       `stage-clms-auditor` (§9a, §9e).
     - Any open `- [ ]` box in `tasks/claims_followups.md` whose verdict is **`unsourced`**,
       **`mismatched`**, or **`dead evidence link`** refuses the pack — even where `preflight.pl
       gate` reports `[claims-followup-mismatched]` or `[claims-followup]` under Soft Findings,
       proven-wrong numbers and broken evidence links are NEVER waived as soft findings (§9e).
       Stop and route to the owner named in the box; a resolved box closes on a
       `stage-clms-auditor` re-run.
5. **Convert & venue page-limit gate.** Run this step **before** interactive Step 6 waivers and
   Step 7 checklist Q&A so an over-limit or failing venue conversion stops early without wasting
   checklist time. Only when `venue.yml`'s `template:` names a kit (absent, empty, or `arxiv`
   means the paper ships in its preprint form and this step says so and does nothing). Otherwise
   follow `references/venue-convert.md`: resolve or register the kit into
   `cycls/<cycle>/template/`, run
   `perl .agents/skills/stage-subm-packer/scripts/preflight.pl convert-scan` (Bash) to scan
   all `manus/*.tex` files for needed `compat.sty` packages, `stage.cls`-only commands, and every
   referenced `figs/srcs/` graphic, read the kit's example `.tex` and class files, scaffold the
   copy (placing kit `.cls`/`.sty`/`.bst`/support files and `compat.sty` at `<copy>/` root for
   clean standalone compilation), generate `compat.sty` and `main.tex`, and build the copy with
   `bash execs/run.sh --main <copy>/main.tex` (a pack run writes the copy directly to
   `wkdrs/builds/<cycle>_<date>/source/` and passes
   `--outdir wkdrs/builds/<cycle>_<date>_check/`, so no build product lands inside the package;
   `convert` mode writes to `wkdrs/builds/<cycle>_<template>_<date>/`). Compare the copy's
   content page count — counted as `references/venue-convert.md` §6 says, matching `lint.sh` —
   against `page_limit_main`: over the limit is a **hard block** in a pack run, routed to
   `stage-copy-editor`, and a reported number in `convert`. Report what was mapped, what was
   dropped for having no venue equivalent, and what needs a human — never drop content to make
   the copy compile.
   **What the conversion leaves for a human goes in `tasks/<cycle>_venue.md`**, not only in the
   reply — a dropped `\keywords`, an appendix ordering that needs a decision, a macro with no
   venue equivalent. One `- [ ]` line per finding, each with a stable `V<n>` id and the skill that
   owns the fix (shape below). The file is **updated, never regenerated**: a checked item stays
   checked and is never re-raised, so a conversion run twenty times over does not keep reopening
   what the user already settled. These are findings, not promises — an open box never blocks a
   pack, because refusing to ship over "`\paperdate` was dropped" teaches the author to ignore
   the gate that matters.
   **Only `convert` writes `tasks/<cycle>_venue.md`**, and only `convert` registers a kit (Step 1
   already rejected `kit=<path>` without `convert`). `convert` offers one commit for what it wrote
   outside `wkdrs/` — the kit when it registered one, plus `tasks/<cycle>_venue.md` — subject
   `stage-subm-packer: convert <cycle> <template>` (§1), and ends here. A pack run reads
   `tasks/<cycle>_venue.md`, reports its open items, and records this run's conversion findings in
   the SUBMISSION record instead; it writes no task file, because a file written after Step 2's
   tree check would leave the freeze tag sitting on a tree that is no longer clean.
6. **Completeness sweep.** Check (split per Principle 9):
   - Outline Sections rows at `polished`, Figures and Tables rows at `final`; every rendered
     graphic referenced by `\includegraphics` in `manus/` has a source in `figs/srcs/` or a
     `mates/MANIFEST.md` entry.
   - Claims ledger (`notes/claims.md` / `preflight.pl gate` soft findings): no stated claim sits
     at **`weakened` or `dropped`**, and no stated `performance` or `factual` claim sits at
     `drafted` (`contribution` rows are outside this check: each measurable promise in one is a
     `performance` row of its own).
   - **Whole-manuscript claims audit freshness**: run
     `perl .agents/skills/stage-clms-auditor/scripts/audit_inputs.pl check --has-current-all` (Bash)
     and require a `current` `scope: all` `CLAIMS_*` report (even when no row is `verified`; a
     scoped audit cannot replace it; dates never establish freshness; missing/legacy/unavailable
     is `unknown`, never current; still read that report's findings).
   - **Whole-manuscript citation audit freshness**: run
     `perl .agents/skills/stage-cite-auditor/scripts/cite_check.pl check --has-current-all`
     (Bash) and require a `current` `scope: all` `CITES_*` report (missing, stale, scoped-only,
     or `unknown` is a soft finding routed to `stage-cite-auditor`).
   - Remaining non-blocking open `- [ ]` boxes in `tasks/claims_followups.md` (beyond the
     `unsourced`, `mismatched`, and `dead evidence link` boxes Step 4 already refused) and open
     boxes in `tasks/cites_followups.md` — each listed with the owner it names.
   - **Upstream evidence staleness**: whenever `mates/MANIFEST.md` has **any** `source-type: star`
     entries (not only when `RESEARCH_HOME` is set in `.env` — `import.sh --diff` checks every
     recorded `star` slug against its recorded source!), run `bash execs/scpts/import.sh --diff`
     (Bash) and report any drift or unreachable source (`exit 1` when source is unreachable is
     reported as unknown/degraded, never silently skipped; skip with a note only when
     `MANIFEST.md` has zero `source-type: star` entries).
   Each miss is a soft finding: present the list with a recommendation and ask via your question
   tool — proceed with named waivers, or abort — recording waivers per Principle 5. Claims the
   latest audit did not verify route to `stage-clms-auditor` and are listed by ID with their
   waivers in the SUBMISSION record, and in the reply whether the author waives or aborts; they
   never block the pack. A `factual` row about a cited work is handed by the claims audit to
   `stage-cite-auditor`, which never flips a status, so it can stay `drafted` and return at every
   pack until waived — route it there and say so beside it.
7. **Checklist walk.** Per `venue.yml` `checklist:` — `none` skips; otherwise take the items from
   the checklist file the registered kit ships under `cycls/<cycle>/template/`, or, when it ships
   none, from the user, each entered only as the user confirms it (a mandatory confirmation point,
   §7.7, §9c) and never from memory of the family; walk them (when `> 6` items, batch repo-checkable
   items into 3–4 thematic groups for Principle 9 fan-out rather than 1 delegate per item), asking
   the user for any fact the repo cannot answer (§9c: answers are the user's, never invented), and
   record the item list and pass / fail / waived per item.
8. **Package.** Assemble `wkdrs/builds/<cycle>_<date>/`:
   - **Converted copy (`template:` names a kit):** Step 5 already scaffolded
     `wkdrs/builds/<cycle>_<date>/source/` and built it into
     `wkdrs/builds/<cycle>_<date>_check/` — do **not** run a redundant second build of
     `<source>/main.tex`! Copy `wkdrs/builds/<cycle>_<date>_check/main.bbl` to
     `<source>/main.bbl` (when BibTeX produced one) so portal/arXiv source uploads have the
     matching precompiled bibliography, and copy `wkdrs/builds/<cycle>_<date>_check/main.pdf` into
     `wkdrs/builds/<cycle>_<date>/` beside `source/` (review or camera per mode).
   - **Preprint / arXiv (`template:` absent, empty, or `arxiv`):** assemble
     `wkdrs/builds/<cycle>_<date>/source/` with `main.tex`, `secs/`, `tabs/`, `figs/*.tex` plus
     only the `figs/srcs/` graphics reported by `preflight.pl convert-scan` (Principle 6),
     `stys/stage.cls`, `stys/stage.sty`, `stys/stage.bst` AND a copy of `stage.bst` at
     `<source>/stage.bst` (so `\bibliographystyle{stage}` resolves cleanly under empty
     `BSTINPUTS=""`), `bibs/reference.bib`, and `wkdrs/builds/main.bbl` copied to
     `<source>/main.bbl` (when present); copy `wkdrs/builds/main.pdf` beside `source/`.
   - **Verify the assembled package.** Run
     `perl .agents/skills/stage-subm-packer/scripts/preflight.pl verify-pkg wkdrs/builds/<cycle>_<date>/source [--anon] --compile`
     (shell, passing `--anon` whenever `ANON=true` / anonymous review pack). `verify-pkg` blocks
     forbidden build/source files (`.build/`, `.aux`, `.log`, `.fls`, `.html`, `.htm`, `.css`,
     `.js`, `.pptx`, `.py`, `.drawio`, `.sources.md`, `.map.md`, `.render.yml`, `.assets/`,
     `mates/`, `notes/`, `tasks/`, `.env`), `/Users/` or
     `/home/` path leaks, typeset anonymity leaks, and verifies clean standalone compilation in a
     temp copy with `TEXINPUTS="" BSTINPUTS=""` (proving arXiv/portal self-containment without
     polluting `source/`!). Any violation (exit 2) stops the pack. Surface any `--anon` comment
     warnings (`[anon-comment]` for commented-out identity lines, `[anon-src-comment]` for
     `% src: mates/...` lines in shipped `.tex`) so the user can decide whether to strip comments
     in the shipped copy before upload. List the package tree in the SUBMISSION record.
   - **Main-body page-rhythm overview (4-up grid).** Render the packaged PDF's main-body pages into
     a 4-up visual overview via
     `perl .agents/skills/stage-figs-designer/scripts/fig_render.pl pages wkdrs/builds/<cycle>_<date>/main.pdf wkdrs/builds/layout_pages_<cycle>.png --per-row 4`
     (shell; pass `--range 1-<page_limit_main>` when `page_limit_main` is confirmed and references
     are outside the limit). Show `wkdrs/builds/layout_pages_<cycle>.png` before Step 9's freeze
     confirmation so the author can spot crowded pages, consecutive display-free spreads, or
     widowed floats; if Chrome/Poppler are unavailable, report the overview as degraded
     (conventions §3.5) and continue.
9. **Record, commit, tag.** Write `cycls/<cycle>/SUBMISSION_<date>.md` (shape below; real date
   per §4), quote it (§7.12), and ask once, at every involve level — the freeze is the decision
   this slash-only skill exists for (§7.7, §11.1) — whether to commit it and tag that commit.
   Yes: commit it — one commit, staging only this file, subject
   `stage-subm-packer: freeze <cycle> <date>` (§1) — then create `freeze/<cycle>_<date>` on that
   commit. No: create no tag, leave the record uncommitted with `frozen:` naming the tag the
   printed lines would create, report **packed, not frozen**, and print the exact `git add`,
   `git commit`, and `git tag` lines. Never push; hand the user the portal or arXiv steps as their
   own next actions.

## Output

Output-table row (conventions §8): Submission — `cycls/<cycle>/SUBMISSION_<date>.md`, git tag
`freeze/<cycle>_<date>`, package under `wkdrs/builds/`, the registered venue template kit at
`cycls/<cycle>/template/`, venue follow-ups in `tasks/<cycle>_venue.md`; state field `frozen:`;
venue follow-up checkboxes.

`SUBMISSION_<date>.md` frontmatter: `cycle:`, `date:`, `frozen:` (the tag name), `package:` (the
path under `wkdrs/builds/`), `template:` (the venue template the package was formatted in, or
`arxiv`). Body: the lint summary, the checklist outcome with waivers, the claims the latest
audit did not verify with their waivers, the open audit follow-ups with their waivers, the
package tree, page counts against `page_limit_main` — **the converted
copy's count, with the preprint build's beside it when they differ** — what the conversion
dropped or left for a human, and what was submitted where, as the user states it, since the
upload is theirs.

`convert`'s durable outputs are the registered kit and `tasks/<cycle>_venue.md`; the copy itself
is regenerable and `wkdrs/` is never committed (§1).

`tasks/<cycle>_venue.md` frontmatter: `cycle:`, `template:`, `updated:` (real date per §4). Body:
one checkbox line per finding —

```markdown
- [ ] V1 — `\keywords{...}` has no equivalent in this kit and was dropped; decide whether the
      keywords belong in the abstract instead → stage-sect-drafter
- [x] V2 — appendix placed after the references, following the kit's example
```

Ids are `V<n>`, assigned in order and never reused. New findings append with the next free id; an
item that no longer applies is checked with its reason rather than deleted, so the list stays a
record of everything the conversion has ever asked for.

Chat digest, verdict first: **packed** — package path, tag name, the claims the latest audit did
not verify, what awaits the user — or **packed, not frozen** — the same, plus the `git add`,
`git commit`, and `git tag` lines step 9 printed — or
**converted** — copy path, page count against the limit with its confirmation state, what was
mapped, what was dropped, what needs a human — or **blocked (n)** with each blocker and the
exact command that clears it.

Provenance (conventions §8): every Markdown record this run writes under `notes/`, `tasks/`,
`cycls/`, or `wkdrs/reports/` carries `model_id:` — this session's model id, verbatim — and one
appended `model_trail:` entry for this run. Nothing under `manus/` or `mates/` carries either, and neither does `cycls/<cycle>/venue.yml`, nor does any file of the venue kit under `cycls/<cycle>/template/` (conventions §8).
