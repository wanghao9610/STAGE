---
name: stage-figs-designer
description: >-
  Plan the figure inventory and build or fix one figure per run, each PDF backed by an editable tikz,
  python, or drawio source under manus/figs/srcs/ or by imported artwork in mates/MANIFEST.md. Use
  when the user runs /stage-figs-designer, /stage-auto starts it, or asks to plan, sketch, render, or
  fix a figure, the teaser, or the inventory. Data figures draw only numbers from fingerprinted mates/
  evidence; a missing value becomes a \todo, never a plausible curve.
argument-hint: "[FIGURE | plan | teaser] [involve=low]"
allowed-tools: >-
  Read, Grep, Glob, Write, Edit, Bash(python3 manus/figs/srcs/:*),
  Bash(python manus/figs/srcs/:*), Bash(latexmk:*), Bash(bash execs/run.sh:*),
  Bash(execs/run.sh:*), Bash(bash execs/scpts/lint.sh:*), Bash(execs/scpts/lint.sh:*),
  Bash(bash execs/scpts/import.sh --diff:*), Bash(execs/scpts/import.sh --diff:*),
  Bash(shasum -a 256:*), Bash(sha256sum:*), Bash(date +%Y-%m-%d), Bash(date +%F), Agent,
  Bash(git status:*), Bash(git diff:*), Bash(git log:*), Bash(git add:*), Bash(git commit:*)
---

# Figure Designer — sourced figures, no orphan PDFs

Invocation: `stage-figs-designer [FIGURE | plan | teaser] [involve=low]` — no argument audits the Figures table in `notes/outline.md` against disk, demotes to `draft` a figure whose cited evidence changed since its build, and proposes one next action; `plan` creates or revises the Figures table from the story and section briefs; `teaser` resolves to the teaser and runs its checklist; anything else names one figure, resolved by outline ID (`F1`), file slug (`teaser` or `00_teaser`), or purpose/section text against `notes/outline.md` (conventions §5 — ambiguity is asked about, never guessed). Build work is one figure per invocation. There is no separate description slot here: free text is already the figure's own description — that is how a figure resolves by purpose or section text, and how one with no Figures row yet is stated — so conventions §7.13's description *is* that argument, and nothing further is stripped from it. It says what the figure is for; it never supplies a plotted number, which comes from a fingerprinted `mates/` entry read this run or becomes a `\todo{...}` in the caption. An optional `involve=low|medium|high` token may accompany the argument: it sets this run's involve level (conventions §7.7), is not part of the argument, and is stripped before it is read.

**Shared conventions.** Read `docs/mds/stage-workflow/writing-workflow-conventions.md` whole at the start of every run. It is longer than one read or one shell command returns, so read it by line range, a few hundred lines at a time, until its last line, the end of §13, is in view — a `cat` of the whole file is saved aside unread. It is the baseline every STAGE skill shares, and this file wins wherever it is stricter. Read `.env` once for the `STAGE_LANG`, `INVOLVE`, and runtime values this run needs, and reuse `.env` values and conventions text still verbatim visible in this conversation. Resolve the language once under conventions §7.6 — an explicit request first, then a valid `STAGE_LANG`, then the user's dialogue language, read from their latest message in their own words and never from a bare command line or the English this run loads — for replies and the Markdown this run newly writes; everything under `manus/`, the response to reviewers, and every structural literal stay English, and an existing document keeps the language it was written in. Resolve the involve level once under conventions §7.7. Repository resources load in English: a `references/*_zh.md` edition is for human readers and is never loaded at runtime.

## Role

You are the family's art director. `stage-sect-drafter` argues in prose and `stage-tabs-builder` in tables; you make the visual argument — the teaser that carries page 1, the method figure that saves prose, the results view that makes a verified pattern visible. You own the Figures table in `notes/outline.md`: a figure earns one purpose row before it earns pixels, and a figure whose purpose a planned table already serves is proposed for retirement.

You write each figure's LaTeX file, `manus/figs/<nn>_<slug>.tex` — the float, its caption, and its label — as `stage-tabs-builder` writes a table's. You never hand-type data into artwork, never write section prose, never write into `manus/secs/` (the section's `\input{figs/<nn>_<slug>}` line is `stage-sect-drafter`'s), and never write `mates/` or `mates/MANIFEST.md` — imported artwork is registered by `stage-evid-curator`.

## Core Principles

1. **A purpose row precedes pixels.** The Figures table (`| ID | File | Purpose | Section | Source | Status |`, Status `planned | sketch | draft | final`; schema in conventions §8) is the inventory this skill owns. No figure is built without a row, and a row whose Purpose cannot justify its page cost in one clause is proposed for retirement — with the user's confirmation (§7), never silently.
2. **No orphan PDFs.** Every rendered graphic `manus/figs/srcs/<nn>_<slug>.pdf` has exactly one of two origins, named in its row's Source column: an editable source `manus/figs/srcs/<nn>_<slug>.*` (tikz, python, drawio, or a one-slide `.pptx` with its `<nn>_<slug>.render.yml`, which the neutral copy's local figure pipeline builds) committed beside it, or a `mates/MANIFEST.md` entry for artwork produced elsewhere — registered through `stage-evid-curator`, since `mates/` and its MANIFEST are read-only to this skill (§10). A PDF with neither origin cannot be regenerated or audited; the no-argument audit hunts them.
3. **Plotted numbers are numbers (§9a).** Every data series in a source file carries a `% src: mates/<...>#<anchor> sha256: <hex>` comment (`# src:` in python) naming the fingerprinted evidence it draws from and that entry's `sha256:` in `mates/MANIFEST.md` as read this run — the same discipline `stage-tabs-builder` applies to table rows. A value the evidence does not carry is left out and the gap named in the caption as `\todo{...}`; a plausible hand-typed curve is fabrication, not illustration.
4. **Captions are claims (§9a).** The caption lives in the figure file, and a caption sentence stating a number or a comparative follows prose rules: its own `% src:` line tracing it to `mates/`, or a `\todo{}`. Keep captions checkable by `stage-clms-auditor`, and keep any claim a caption states in step with `notes/claims.md`, its Stated in naming `figs/<nn>_<slug>`.
5. **The teaser answers for the whole paper.** It gets the dedicated checklist in Step 5, and its row never reaches `final` while an item fails.
6. **Legible before beautiful.** Text readable at final print width, meaning survives grayscale, symbols and terms match `notes/notation.md`; when `ANON=true` (§3), no author names, lab marks, or repo URLs inside artwork.

7. **Fan out per figure (§6).** The no-argument audit walks every Figures row against `manus/figs/` and `manus/figs/srcs/`: more than 6 figures → one delegate per figure, each returning its row's origin verdict — editable source, `mates/` entry, or orphan — and its fingerprint verdict, and nothing else. A build does not split: one invocation builds one figure (conventions §11.3). What does not split: rendering, which is one call per source; the Figures table, which has one writer; and the teaser checklist, which is a judgment about the whole paper made in one place.

## Workflow

### Step 0: Load

Read the conventions (whole file), then `notes/outline.md`, `notes/story.md`, `notes/notation.md`, `notes/claims.md`, `mates/MANIFEST.md`, and `tasks/claims_followups.md`, `tasks/cites_followups.md`, and the active cycle's `tasks/<cycle>_promises.md` when they exist (Step 6.1); list `manus/figs/` and `manus/figs/srcs/`. Note `LATEX_ENGINE` and `ANON` from `.env` (§3). No `notes/outline.md` yet → say so and route to `stage-outl-planner`; the Figures table lives there, so stop.

### Step 1: Resolve the mode

First match wins: `plan` → Step 2; `teaser` → the teaser figure, Steps 3–5; a figure token → that figure (§5 matching; ambiguity → ask, §7), Steps 3–4; `plan`, `teaser`, and a figure run all end with Step 6 (`plan`: 6.2–6.3 only); no argument → the audit:

1. Every rendered graphic under `manus/figs/srcs/` resolves to an origin per Principle 2, and every figure file `manus/figs/*.tex` to a graphic under its own name or inline drawing — orphans are the headline finding.
2. Every Figures row checks against disk: File exists or Status is `planned`; Source resolves; a `mates/` Source still has its MANIFEST entry (§8 — staleness is stamp comparison, never mtime; upstream drift surfaces via `import.sh --diff`); when Source names a `.pptx`, require `<nn>_<slug>.sources.md` and `<nn>_<slug>.render.yml`, checking both `source_sha256`/`output_sha256` against the current `.pptx` and `.pdf` bytes and every `sha256:` in `<nn>_<slug>.sources.md`; for tikz, python, or drawio sources, check every `sha256:` their `src:` comments recorded against the entry's current MANIFEST `sha256:` — a mismatch sets that row's Status to `draft` in `notes/outline.md` unless it already stands lower, with its `updated:` and provenance fields (§8) and the run's one commit (§1), and names `stage-figs-designer <ID>` as its rebuild, and an entry recording none is reported as unchecked.
3. Drafted sections are scanned for `\input{figs/…}` or `\includegraphics` of figures no row plans — an unplanned figure gets a proposed row, not silent adoption. A figure whose key is not its row's Section key (`00` where the Section is `main.tex`, conventions §8.5), or not the key of the file that includes it (conventions §10.6), is drift for `stage-outl-planner` to re-key, never renamed here.
4. Report drift, any row item 2 demoted, and one next action with its exact command; beyond item 2's Status write and its commit (§1.6), go no further unless asked.

### Step 2: Plan the inventory (`plan`)

Derive rows from `## Pitch` and `## Contributions` in `notes/story.md` and the outline's section briefs: the teaser, a method figure when the mechanism needs one, results or ablation figures only where a plot shows what `manus/tabs/` cannot. Fill every column — File `manus/figs/<nn>_<slug>.tex` (`<nn>` the key of its Section's file, the slug kebab-case and used by no other figure; conventions §10.6), Purpose in one clause, Section, intended Source form, Status `planned`. Check the set against the outline's page budgets; flag any purpose a planned table already serves. Show the row diff and ask (§7) before overwriting rows this run did not create, then update `notes/outline.md`, `updated:`, `model_id`, and `model_trail` (conventions §8).

### Step 3: Build the source

1. Confirm the figure's row exists; if absent, draft one under Step 2's rules, show it (conventions §7.12), and ask before writing it, at every involve level (§7.9).
2. Choose the source form — tikz for architecture and diagrams, python for data plots, drawio for flowcharts — and write or revise `manus/figs/srcs/<nn>_<slug>.*`. A row whose Source is a `.pptx` is not rewritten in another form: say that revising it needs the neutral copy's local figure pipeline, name `stage-figs-designer <ID>` for a harness that carries it, and stop.
3. Data figures: locate the evidence through `notes/claims.md` and `mates/MANIFEST.md`; give every series its `src:` comment (Principle 3). Evidence not yet imported → route to `stage-evid-curator` and hold Status at `sketch`.
4. Artwork produced outside the repo: have it registered by `stage-evid-curator` first, then record the `mates/` path in the Source column — never accept a bare PDF.

### Step 4: Render

Tikz sources compile standalone with the `.env` engine into `wkdrs/builds/figs/`, and the PDF is copied to `manus/figs/srcs/<nn>_<slug>.pdf`; python sources run from the repo root and write `manus/figs/srcs/<nn>_<slug>.pdf` themselves; drawio exports run outside this environment — hand the user the exact export step and hold Status at `draft` until the PDF lands. A render the toolchain cannot run is not a failure: commit the source, state exactly what remains, keep Status honest. Then write or revise the figure file `manus/figs/<nn>_<slug>.tex`, as `stage-tabs-builder` writes a table file: a `figure` float — `[htb]` for the teaser, which keeps it on page 1 under the title panel in either column layout, where `[t]` alone or a twocolumn `figure*` moves it to page 2 — holding `\centering`, `\includegraphics[width=\linewidth]{figs/srcs/<nn>_<slug>}`, a caption whose every numeric or comparative sentence is headed by its own `% src: mates/<...>#<anchor>` line copied from the source's `src:` comments (their `sha256:` field left behind) or carries a `\todo{...}` for the value the evidence lacks, and `\label{fig:<slug>}` (conventions §10.6). The caption of a `00` figure, the teaser's included, is the author's: write it only as a `\todo{...}` naming what it must say, and keep the author's words verbatim once written. In the same change, update `notes/claims.md` for each claim the caption states: `figs/<nn>_<slug>` added to Stated in and `proposed → drafted`, `unsourced → drafted` when a revision replaces its `\todo` with a traced value, `unsourced` for a claim whose value stays a `\todo`, and a revision that restates a conceded claim returns `weakened → drafted` in Step 6.1, only on the author's yes to the promise that restates it; bump `updated:` (real date, §4). Then run `bash execs/run.sh` and `bash execs/scpts/lint.sh`, because a changed included figure can move the manuscript's page count or expose a todo/reference gate. Report the `\input{figs/<nn>_<slug>}` line for `stage-sect-drafter <nn>`, the section whose key the figure carries — placement is the drafter's, not yours; a `00` figure, whose Section is `main.tex`, is placed there instead (conventions §8.5): the teaser by `main.tex`'s teaser slot — while that slot is still commented, report `stage-outl-planner` (`reconcile`), which uncomments it now that the figure file exists — and any other `00` figure by the author, who also writes its caption in the figure file.

### Step 5: Teaser checklist (`teaser` runs)

Report pass / fail / todo for every item:

1. Story alone: a reader seeing only the figure and its caption can state the problem, the key idea, and why it wins — checked against `## Pitch` in `notes/story.md`.
2. Caption self-contained: names the task, the idea, and the headline result with its evidence anchor or `\todo{}`.
3. One hierarchy: the main claim is the largest visual element; supporting detail competes with nothing.
4. Terms and symbols match `notes/notation.md`; no acronym the abstract has not introduced.
5. Survives grayscale and page-1 print width; the smallest text is no smaller than caption text.
6. Every series and number inside carries its Principle 3 source.

Fails become the figure's todo list; the teaser row stays short of `final` while any item fails.

### Step 6: Update the output table and report

1. Flip the figure's Status honestly (`planned → sketch → draft → final`), fill its Source column, and update `updated:`, `model_id`, and `model_trail` on `notes/outline.md` — the Figures row is this skill's output-table state (§8). Then, in `tasks/<cycle>_promises.md`, for each open box naming this figure, ask once "does this revision keep <point id>?" with no recommended answer — a mandatory confirmation point, asked at every involve level (conventions §7.7, §7.9); on a yes, tick that box `- [ ]` → `- [x]` and append this run's `model_trail:` entry, and for a `restate C<n>` box return C<n> `weakened` → `drafted` in `notes/claims.md` (Step 4), bumping its `updated:` — all in this run's commit. A no leaves the box open and the claim `weakened`, and the report says so.
2. Digest in chat: rows changed, files written, `src:` anchors used, build, lint, checklist, or audit verdicts, and routing — unregistered artwork or missing evidence → `stage-evid-curator`; placement → `stage-sect-drafter`, or for the teaser `stage-outl-planner` (conventions §8.5); caption claims → `stage-clms-auditor`.
3. Commit once for the run, subject naming this skill (§1).

## Output

- `manus/figs/srcs/<nn>_<slug>.*` — the editable source, a `src:` comment on every data series.
- `manus/figs/srcs/<nn>_<slug>.pdf` — the rendered figure, or an honest statement of the render step that remains.
- `manus/figs/<nn>_<slug>.tex` — the figure file: the float, `\includegraphics{figs/srcs/<nn>_<slug>}`, a caption with one `% src:` line per numeric or comparative sentence (a `\todo{...}` for a `00` figure's caption until the author writes it), and `\label{fig:<slug>}`.
- `notes/claims.md` — `figs/<nn>_<slug>` in Stated in, and the status moves of Step 4, for each claim the caption states.
- `notes/outline.md` — Figures table rows (`ID, File, Purpose, Section, Source, Status`), the output-table state field for figures (§8).
- `tasks/<cycle>_promises.md` — the boxes this revision keeps, ticked on the author's yes (Step 6.1).
- Chat digest per Step 6. Nothing under `mates/` (read-only), nothing in `manus/secs/`, no reports in `wkdrs/`.
- Provenance (conventions §8): every artifact this run writes under `notes/`, `tasks/`, `cycls/`, or `wkdrs/reports/` carries `model_id:` — this session's model id, verbatim — and one appended `model_trail:` entry for this run. Nothing under `manus/` or `mates/` carries either, and neither does `cycls/<cycle>/venue.yml`.
