<div align="center">
  <img src="docs/srcs/stage-project-icon.png" alt="STAGE project icon" width="128">
  <h1>STAGE</h1>
  <p><strong>Systematic Toolchain for Authoring, Guiding, and Editing</strong></p>
  <p><em>STAR takes the STAGE to tell a STORY.</em></p>
  <p><a href="https://wanghao9610.github.io/STAGE/"><strong>Documentation site</strong></a></p>
</div>

**Language:** English | [简体中文](README.zh-CN.md)

STAGE turns a research project into a submitted paper without losing the chain of custody along the way. It keeps the manuscript, imported experimental evidence, writing metadata, and submission cycles in predictable locations, gives researchers and AI writing agents one build entrypoint and one shared set of instructions, and runs a complete writing workflow — evidence import, story, outline, drafting, figures and tables, audits, simulated review, response, and submission packaging. Every number in the manuscript traces to a fingerprinted evidence file or is visibly marked as missing; every claim is tracked from proposal to verification in a single ledger.

STAGE is the writing-side companion to [STAR](https://github.com/wanghao9610/STAR) (*Systematic Toolchain for AI Research*, [documentation site](https://wanghao9610.github.io/STAR/)): STAR runs the research and produces the method documents, results, and digests; STAGE snapshots them as read-only evidence and writes the paper on top. The pairing is optional — STAGE also works standalone, with evidence registered by hand.

STAGE is double-layered: this repository is the **template**; one paper = one **instance**, created by cloning the template or by installing its skeleton into an existing paper repo with `execs/update.sh --adopt`. Instances later sync STAGE-managed skills and workflow docs from upstream via `update.sh`, without touching the manuscript.

## Contents

- [Contents](#contents)
- [STAR · STAGE · STORY](#star--stage--story)
- [What STAGE provides](#what-stage-provides)
- [Project structure](#project-structure)
- [Manuscript template](#manuscript-template)
- [Requirements](#requirements)
- [Quick start](#quick-start)
  - [1. Create the paper repo](#1-create-the-paper-repo)
  - [1b. Or adopt a paper repo that already exists](#1b-or-adopt-a-paper-repo-that-already-exists)
  - [2. Configure `.env`](#2-configure-env)
  - [3. Path A: paired with a STAR repo](#3-path-a-paired-with-a-star-repo)
  - [4. Path B: standalone](#4-path-b-standalone)
  - [5. Build and lint](#5-build-and-lint)
  - [6. Start the writing workflow](#6-start-the-writing-workflow)
- [Agent harnesses](#agent-harnesses)
- [Writing workflow](#writing-workflow)
- [The path to a submission](#the-path-to-a-submission)
- [Evidence, fingerprints, and the claim ledger](#evidence-fingerprints-and-the-claim-ledger)
- [Project memory](#project-memory)
- [Updating STAGE skills and workflow docs](#updating-stage-skills-and-workflow-docs)
- [Project conventions](#project-conventions)
- [Adapting STAGE to a new paper](#adapting-stage-to-a-new-paper)
- [Change log](#change-log)
- [Citation](#citation)
- [License](#license)

## STAR · STAGE · STORY

The three projects cover successive scales of a researcher's work. Use any one independently, or connect them through fingerprinted evidence.

| Project | Scope | Links |
| --- | --- | --- |
| **STAR** — Systematic Toolchain for AI Research | Runs one research project from idea through reproducible experiments and paper-ready evidence. | [Website](https://wanghao9610.github.io/STAR/) · [GitHub](https://github.com/wanghao9610/STAR) |
| **STAGE** — Systematic Toolchain for Authoring, Guiding, and Editing | Turns one research contribution into a traceable paper, review cycle, and submission package. | **Current project** · [Website](https://wanghao9610.github.io/STAGE/) · [GitHub](https://github.com/wanghao9610/STAGE) |
| **STORY** — Systematic Toolchain for Organizing Research over Years | Shapes graduate research into a defensible master's thesis or doctoral dissertation, defense, and deposit. | [Website](https://wanghao9610.github.io/STORY/) · [GitHub](https://github.com/wanghao9610/STORY) |

## What STAGE provides

- **A consistent manuscript layout**: sections, figures with their sources, tables, bibliography, and venue styles each in one place under `manus/`.
- **A read-only evidence layer**: STAR artifacts (or hand-registered drops) are snapshotted into `mates/` with a fingerprint per file, recorded in `mates/MANIFEST.md`. Evidence flows one way — to fix a number, fix it upstream and re-import; `mates/` is never edited in place.
- **A claim ledger as the hub**: `notes/claims.md` links every claim's statements ⇄ evidence ⇄ status. Writing states claims, audits verify them, responses defend them.
- **One build entrypoint**: `execs/run.sh` compiles `manus/main.tex` with latexmk, out-of-tree into `wkdrs/builds/`, and prints the PDF path and page count.
- **Deterministic checks in scripts, judgment in skills**: `execs/scpts/lint.sh` catches undefined references, `\todo` markers, page-limit overruns, and anonymity leaks mechanically. It also raises advisory warnings for high-confidence chatbot residue and clustered formulaic prose; those warnings request human review and never classify authorship or block a submission by themselves.
- **A complete writing lifecycle** through sixteen complementary skills, in the order they run: wire the repo, curate evidence, shape the story, outline the paper, draft each section, build tables from evidence, design figures, curate references, polish the prose, audit every number, audit every citation, simulate review, write the response, pack the submission, build the poster, and report status.
- **Submission cycles as data**: each venue attempt lives in `cycls/<venue>_<year>/` with a user-confirmed `venue.yml` profile, received and simulated reviews, the response, and a frozen submission record.
- **One workflow, nine harnesses**: the same sixteen skills for Antigravity, Claude Code, Codex, Cursor, Devin, DSH, Kimi Code, Pi, and Qwen Code. Tool-neutral skill files live once under `.agents/skills/`, and the full `/stage` request router lives once under `.agents/commands/`; native trees link or delegate there and retain only harness-specific wording and argument adapters.
- **A memory the paper owns**: what a session learns that no file in the repository holds — a TeX toolchain quirk, a standing preference of yours, a framing already tried and rejected — is recorded under `.stage/memory/` and put in front of the next session by a hook, in whichever tool you drive STAGE with.
- **zh-CN mirrors for human readers**: `writing-workflow-skills.zh-CN.md` beside the skills guide and the Chinese landing page under `docs/` — kept in step, never loaded at runtime; skill `references/` and workflow conventions stay English-only and authoritative.

See [Writing workflow](#writing-workflow) for what each skill does and how to invoke it. The [Writing Workflow Skills Guide](docs/mds/stage-workflow/writing-workflow-skills.md) adds a paragraph per skill and the pipeline diagram; the rules every skill shares are in the [Writing Workflow Conventions](docs/mds/stage-workflow/writing-workflow-conventions.md), with the evidence-preserving prose pass in its [human-writing contract](docs/mds/stage-workflow/writing-workflow-conventions.md#human-writing-contract).

## Project structure

```text
STAGE/
├── manus/                  # The manuscript
│   ├── main.tex            # Entry point; compiles standalone out of the box
│   ├── secs/               # Section sources: <nn>_<slug>.tex (00_abstract.tex, 01_intro.tex, …, 10_ appendix)
│   ├── figs/               # Figure files: <nn>_<slug>.tex, <nn> the key of the section that includes it; figs/srcs/ holds its PDF and sources under the same name
│   ├── tabs/               # Tables: <nn>_<slug>.tex, keyed by the section that includes them, generated from evidence
│   ├── bibs/               # reference.bib
│   └── stys/               # stage.cls (the look) + stage.bst (the reference list) + stage.sty (\todo and authoring macros)
├── mates/                  # Imported evidence — read-only
│   ├── <source-slug>/      # Snapshots mirroring upstream STAR paths
│   ├── manual/             # Hand-registered evidence drops
│   └── MANIFEST.md         # The fingerprint ledger: one entry per evidence file
├── notes/                  # Writing metadata
│   ├── story.md            # Also: claims.md, outline.md, notation.md, style.md, adopt.md
│   └── refs/               # Reading notes per paper + refs_index.md
├── cycls/                  # Submission cycles
│   └── <venue>_<year>/     # venue.yml, template/ (the venue kit), reviews/, response/, SUBMISSION_<date>.md
├── tasks/                  # Revision scratch and promise lists
├── wkdrs/                  # Builds and ephemeral reports (gitignored, regenerable)
├── execs/
│   ├── run.sh              # Build entrypoint (latexmk, out-of-tree)
│   ├── update.sh           # Sync upstream STAGE skills and docs; --adopt installs the skeleton
│   └── scpts/              # inputs.sh (shared runtime), import.sh (evidence import), lint.sh (deterministic checks), fmt.sh (one sentence per line)
├── docs/                   # Project documentation
│   ├── index.html          # Documentation entrypoint for GitHub Pages (→ htmls/stage.html)
│   ├── exmps/              # Self-documenting LaTeX example paper + prebuilt onecolumn/twocolumn PDFs
│   ├── htmls/              # The landing pages: stage.html + stage_zh.html
│   ├── mds/stage-workflow/ # Conventions + skills guide (upstream-managed)
│   └── srcs/               # Documentation images and other static assets
├── .stage/memory/          # Project memory: what earlier sessions learned (local/ is git-ignored)
├── .agents/
│   ├── skills/             # Tool-neutral shared skill store; the only target of skill links
│   ├── commands/           # Shared /stage router and /stage-auto goal-run procedure
│   ├── scripts/            # Bash and awk JSON helpers the hooks and skill scripts share
│   ├── hooks.json          # Antigravity's hook registrations
│   ├── skills.json         # Registers Antigravity's /stage and /stage-auto wrappers
│   └── plugins/            # Codex marketplace discovery: one file link into .codex/plugins/
├── .agy/                   # Antigravity's hooks and its /stage and /stage-auto wrapper skills
├── .claude/
│   ├── skills/             # Writing workflow skills for Claude Code
│   ├── hooks/              # Hooks: project-memory index, session model id, involve and bash gates, commit guard
│   └── settings.json       # Registers all five hooks
├── .codex/                 # Codex hooks, per-skill manifests, and the $stage / $stage-auto plugin
├── .cursor/
│   ├── skills/             # Writing workflow skills for Cursor
│   ├── rules/              # Always-on rules: AGENTS.md body + skill-root ownership
│   ├── hooks/              # Hooks, registered in hooks.json
│   └── hooks.json
├── .devin/                 # Devin's /stage, /stage-auto, and † skill wrappers, hooks, rules, and import switches
├── .dsh/                   # DSH-native skills, hooks, and the /stage and /stage-auto command bundle
├── .kimi-code/
│   ├── skills/             # Writing workflow skills for Kimi Code
│   ├── plugins/            # User-installed /stage and /stage-auto plugin and marketplace
│   ├── hooks/              # Hooks + install.sh (Kimi registers globally)
│   └── hooks.example.toml  # The registration snippet install.sh writes for you
├── .pi/                    # Pi-native skills, prompts, agents, and capability extensions
├── .qwen/                  # Qwen-native skills, commands, hooks, and settings
├── .cursorignore           # Keeps builds and LaTeX junk out of Cursor's index
├── .env.example            # Local configuration example
├── AGENTS.md               # Shared instructions for AI writing agents
└── README.md
```

The abbreviated directory names follow STAR's convention:

| Directory | Stands for | Contents |
| --- | --- | --- |
| `manus/` | Manuscripts | The paper's LaTeX sources |
| `secs/` | Sections | One `.tex` file per section |
| `figs/` | Figures | Figure files `<nn>_<slug>.tex`; `srcs/` their rendered PDFs and editable sources |
| `tabs/` | Tables | Table `.tex` files, generated from evidence |
| `bibs/` | Bibliographies | `reference.bib` |
| `stys/` | Styles | `stage.cls`, `stage.bst`, and `stage.sty` — venue kits live in `cycls/<cycle>/template/`, not here |
| `mates/` | Materials | Imported evidence snapshots — read-only |
| `cycls/` | Cycles | One directory per submission attempt |
| `execs/` | Executions | Entrypoint scripts; `scpts/` the utilities |
| `wkdrs/` | Work directories | Builds and ephemeral reports, never committed |
| `exmps/` | Examples | Self-documenting LaTeX template example and prebuilt PDFs |
| `mds/` | Markdowns | Markdown documentation, grouped by topic |
| `srcs/` | Static sources | Images and other static assets the docs embed |

Three rules the tree alone does not carry: `mates/` is read-only (`import.sh` and `/stage-evid-curator` are the only writers, adding or replacing whole files with fingerprints); `wkdrs/` is never committed (durable audit outcomes live as status flips in `notes/claims.md` and entries in `tasks/`, not in reports); and the `execs/` root is closed (`run.sh` + `update.sh` and nothing else — utilities go in `execs/scpts/`).

## Manuscript template

`manus/` ships a compact, arXiv-style preprint template, split into three files by what a venue swap does to each — two of them are the thing being swapped, and one has to survive it:

| Layer | File | Owns | In the venue's format |
| --- | --- | --- | --- |
| The look | `manus/stys/stage.cls` | page geometry, fonts, the title header, headings (bold `\section`/`\subsection`, bold-italic `\subsubsection`), captions, floats, the citation package | **replaced** by the venue's own class |
| The reference list | `manus/stys/stage.bst` | how an entry is typeset: sorted by author, numbered `[3]`, and no DOI, URL, ISBN, or ISSN printed | **replaced** by the kit's own `.bst` |
| The authoring layer | `manus/stys/stage.sty` | `\todo{...}` plus the macros the writing skills emit into `secs/` and `tabs/` | **carried over verbatim** — the line `\usepackage{stys/stage}` stays whatever the class becomes |

`stage.bst` is `plainnat` with four fields silenced, which is the arrangement CVPR's own style makes: a DOI or URL stays in `reference.bib`, where it is the entry's provenance and what `/stage-refs-curator` re-fetches from, and is simply not typeset — so the reference list reads like a conference paper's rather than like a database export.

Keep that split when you extend the class or the package: anything a section or table file writes belongs in the package; anything only the page look needs belongs in the class. Project-specific macros (`\newcommand{\method}{...}`) go in `main.tex`, never in `stys/` — all three are template files, and the venue copy replaces two of them.

**Getting into a conference template.** You do not swap the class in place. `manus/main.tex` always compiles as the preprint; the venue's format is a **generated copy**:

1. Download the venue's official author kit (CVPR, NeurIPS, ACL, an IEEE journal — whatever it ships as).
2. `/stage-subm-packer convert kit=<path-to-zip-or-dir>` — the kit unpacks whole and unedited into `cycls/<cycle>/template/`, beside that cycle's `venue.yml`. It stays out of `manus/` deliberately: that tree is scanned by `lint.sh`, and a kit's own example `.tex` would trip the `\todo` count and the identity-leak scan. `template:` in `venue.yml` names the class inside the kit.
3. The run reads the kit's own example `.tex` for the macros it wants, writes a standalone copy under `wkdrs/` — the venue's class, `stage.sty` verbatim, a small generated `compat.sty` for what `stage.cls` provided and the venue class does not, a `main.tex` re-emitting your title/authors/abstract through the venue's macros, and `secs/`, `tabs/`, `figs/`, `bibs/` unchanged — then builds it and reports the page count **in that format**, which is the number `page_limit_main` actually means.

`manus/` is never edited, the copy is regenerated from scratch every run, and the template is never fetched or written from memory: an official kit is the only source. Whatever the conversion cannot do for you lands as a `- [ ]` line in `tasks/<cycle>_venue.md`, naming the skill that fixes it — a tracked list rather than a note in a chat window. Re-run `convert` as often as you like while trimming to the page limit — it skips every freeze gate, so it works on a manuscript that still has `\todo` markers in it.

**Class options** — `\documentclass{stys/stage}` (defaults to `onecolumn`): `onecolumn` | `twocolumn`, `anon`, `toc`, `numbers` (default) | `authoryear` | `nobib` (`biblatex`), `compactbib`, default `a4paper`, `11pt` in `onecolumn` / `10pt` in `twocolumn`, plus anything `article` takes. Inside the preamble, `\papercolor{black|blue|green|slate}` sets the accent color for links and citations only (default charcoal `black`).

**Title header & document structure** — collected in the preamble, typeset once by `\maketitle` with a light-tinted abstract band and icon+label resource bar:

| Command / Environment | Notes |
| --- | --- |
| `\title{...}` | an over-long title drops one font size automatically rather than pushing the header down the page |
| `\shorttitle{...}` | running header on pages 2+ (falls back to `\title`) |
| `\paperlogo[height]{file}` | optional page-1 top-left logo (default `0.40cm`; hidden under `anon`) |
| `\paperdate{...}` | optional page-1 top-right date above the top rule (hidden under `anon`) |
| `\paperfooter{...}` | optional page-1 bottom-left note with subtle hairline when set (hidden under `anon`) |
| `\author[1,\ast]{Name}` | repeatable, in order; the optional argument keys the superscripts |
| `\affiliation[1]{...}`, `\contribution[\ast]{...}` | repeatable |
| `\abstract{...}` | a **command, not an environment** — so `secs/00_abstract.tex` is `\input` in the preamble, not in the body |
| `\keywords{...}` | printed under the abstract inside the abstract band |
| `\code{}` `\project{}` `\dataset{}` `\model{}` `\demo{}` `\video{}` `\blog{}` `\paper{}` `\slides{}` `\correspondence{}` | icon+label links row; `\metadata[label]{value}` adds an arbitrary one |
| `\papertoc[compact\|main\|all]`, `\tableofcontents` | dedicated standalone bookish Contents page (full-width single-column even under `twocolumn`, starting §1 cleanly on the next page; bold sections, dotted-leader subsections, and ink-colored links; auto-emitted after `\maketitle` with class option `toc` — omit `toc` and call `\papertoc` after a Page-1 teaser figure if desired; default/`compact` = main + References + top-level Appendix, `main` = main + References, `all` = full report; `\tableofcontents` aliases `\papertoc`; silent no-op under `stage.sty` venue swaps) |
| `\beginappendix`, `\appendixtoc` | full-width appendix divider (spanning both columns in `twocolumn`) and matching borderless inline `etoc` appendix Contents (bold sections, dotted-leader subsections, ink-colored links; silent no-op under `stage.sty`) |
| `acknowledgments`, `contributions` | editorial unnumbered sections that silently hide in PDF output under `anon` (and are gated by `lint.sh` when `ANON=true`) |

**Authoring macros** from `stage.sty` (zero `tcolorbox`/TikZ dependencies, guarded for safe venue swaps under any class): `\todo{...}` (the unsourced-value marker `lint.sh` counts), `\parahead{...}` and `\headbf{...}`, `\cmark` / `\xmark`, `\tablestyle{sep}{stretch}`, Banded table helpers `\bandedtable` / `\topstrut` / `\botstrut`, the fixed-width columns `x{}` `y{}` `z{}` `P{}` and the `tabularx` column `Y`, the `Light*` row-highlight colors, `\figref` `\tabref` `\eqnref` `\algref` (delegating to `cleveref` when active), independent-counter guarded theorem environments (`theorem`, `lemma`, `proposition`, `corollary`, `definition`, `assumption`, `remark`), styled `lstlisting` code blocks, and lightweight `takeaway` / `promptbox` environments (upgraded with breakable `tcolorbox` under `stage.cls`, degrading cleanly to pure LaTeX under venue classes).

**Anonymity has two halves, and you want both.** The `anon` class option is the PDF half: the header prints "Anonymous Authors" and drops affiliations, contribution notes, the links row, and the page-1 logo, date, and footer note. `ANON=true` in `.env` is the source half: `lint.sh` then fails on identity in the text LaTeX typesets anywhere under `manus/` and on a `\documentclass` line without `anon`, and warns on each `github.com/` link; comments are not scanned, yet they ship with a source upload, so a real name left in one is yours to delete. The stock `main.tex` keeps its placeholders anonymous, so a fresh repo passes the source half as soon as `anon` is on its `\documentclass` line.

**Template example.** A self-documenting, conference-style example paper lives in [`docs/exmps/main.tex`](docs/exmps/main.tex) — using the same modular layout (`main.tex`, `secs/`, `figs/`, `tabs/`, `bibs/`, reusing `manus/stys/`) to showcase the title header, banded main and open appendix tables, vector figures, bibliography formatting, and a demonstration `\todo{}` marker. Prebuilt PDFs are checked in for both layouts — [one-column PDF](docs/exmps/stage-one.pdf) ([web preview](https://wanghao9610.github.io/STAGE/exmps/stage-one.pdf)) and [two-column PDF](docs/exmps/stage-two.pdf) ([web preview](https://wanghao9610.github.io/STAGE/exmps/stage-two.pdf)) — and you can rebuild either locally with `execs/run.sh`:

```bash
# Default one-column preprint layout
bash execs/run.sh --main docs/exmps/main.tex

# Two-column conference layout (without editing main.tex)
bash execs/run.sh --main docs/exmps/main.tex --outdir wkdrs/builds/exmps_twocol -usepretex='\PassOptionsToClass{twocolumn}{stys/stage}'
```

## Requirements

- **LaTeX**: a reasonably complete TeX Live (2022+) with `latexmk` (`stage.cls` uses `fancyhdr`, `titlesec`, `cleveref`, `natbib`, and `XCharter`/`newtx`; `XCharter`, `zi4`, `fontawesome5`, `nicematrix`, `siunitx`, `tcolorbox`, `listings`, and `etoc` are optional and fall back gracefully when absent).
- **Shell & deterministic auditors**: Bash 3.2+, POSIX `awk`, `git` 2.25+, `tar`, and system core Perl 5 (zero Python, zero CPAN modules, zero `jq`).
- **Optional tools**: `latexindent` (for `execs/scpts/fmt.sh`), Chrome/Chromium (for `fig_render.pl` HTML/SVG vector PDF, contact sheets, and 4-up page-rhythm grids, plus `fig_pptx.pl` cross-harness editable PPTX export), LibreOffice `soffice` (optional for `fig_pptx.pl to-pdf` takeover PDF export; PowerPoint/Keynote `--external-pdf` works when absent), Poppler `pdfinfo`/`pdffonts`/`pdftotext`/`pdftoppm` (for `fig_check.pl`, `fig_render.pl`, `fig_pptx.pl`, poster, and preflight PDF checks), `zstd` (for DSH session-log provenance resolution), and `pnpm` (only when installing the DSH router bundle).

## Quick start

### 1. Create the paper repo

Use this repository as a GitHub template, or clone/copy it — one paper, one repo:

```bash
git clone https://github.com/wanghao9610/STAGE
cd STAGE
rm -rf .git
cd ..
mv STAGE YOUR_PAPER_NAME
cd YOUR_PAPER_NAME
git init
git add .
git commit -m "First commit."
```

### 1b. Or adopt a paper repo that already exists

If a draft is already underway — a tex tree, months of commits, numbers already in the text — install the skeleton into it instead of moving it. Run at the root of that repository:

```bash
curl -fsSL https://raw.githubusercontent.com/wanghao9610/STAGE/main/execs/update.sh -o /tmp/stage-update.sh
bash /tmp/stage-update.sh --adopt
```

Nothing already there is overwritten: adoption copies only what is absent, then points you at `/stage-proj-adopt`, which interviews you about the paired STAR repo(s) and target venue, inventories the existing files, proposes how they map into the layout (confirming before touching anything), and records it all in `notes/adopt.md`. Numbers already sitting in the draft become `unsourced` claims — the audit backlog, not silent debt.

### 2. Configure `.env`

```bash
cp .env.example .env
```

```dotenv
# Default research/evidence repo (optional — leave empty when writing without one)
RESEARCH_HOME=
# Build engine: pdflatex | xelatex | lualatex
LATEX_ENGINE=pdflatex
# Submission anonymity mode: when true, lint.sh hunts identity leaks
ANON=false
# Upstream STAGE repo used by execs/update.sh
STAGE_REPOSITORY=https://github.com/wanghao9610/STAGE.git
# Harness trees kept current: comma-separated names | all | none
STAGE_HARNESSES=
# Optional. How much the skills ask before deciding: low | medium | high
INVOLVE=medium
# Optional. Reply and document language: en | zh; empty = follow the conversation
STAGE_LANG=
# Optional. Chrome/Chromium binary path for fig_render.pl / fig_pptx.pl (empty = auto-detect)
CHROME=
# Optional. Custom .ttf/.otf figure fonts dir for fig_render.pl / fig_pptx.pl (never manus/figs/srcs/fonts/)
FIG_FONTS_DIR=
# Optional. LibreOffice soffice binary path for fig_pptx.pl to-pdf (empty = auto-detect)
SOFFICE=
```

`RESEARCH_HOME` decides which quick-start path you are on. The local `.env` is ignored by Git.

`INVOLVE` (optional, `low` | `medium` | `high`) sets how much the skills ask before they decide. At `low` a skill takes the recommended option on judgment calls and logs that it did, commits what its run wrote without asking and names each commit in its reply, and — in Antigravity, Claude Code, Codex, Devin, and Qwen Code — the permission prompt before each file edit is skipped, in Claude Code and Devin also the one before a shell command that does not delete, overwrite a tracked file, install, push, or write to `mates/`, a venue kit, or `.env`; `medium` (the default) asks as documented; `high` confirms item by item. No level revokes an approval you already gave or grants one you did not: what you already approved — an earlier answer, or a clear request such as `and commit it` in the invocation — is not asked again within its scope. Hard gates are asked at every level, and no earlier approval stands in for one: the STOP line, deletions and overwrites, every `venue.yml` value entering as confirmed, the provenance of evidence being registered, and the decision points of the six slash-only skills. To change the level for one run, add the same token when you call a skill: `/stage-sect-drafter 03_method involve=low` — in Antigravity, Claude Code, Codex, Devin, and Qwen Code that token reaches the permission hooks too, including standalone `/swarm` and `/teamwork` invocations and single-wrapper forms such as `/swarm /stage-auto ... involve=low`, holding until the next matching command (a command without `involve=` resets back to `.env`, while `mates/`, venue kits, and `.env` stay protected at every level). Full rule: [conventions §7.7](docs/mds/stage-workflow/writing-workflow-conventions.md).

`STAGE_LANG` (optional, `en` | `zh`) sets the language of chat replies and of the Markdown the workflow writes — `notes/`, `tasks/`, `wkdrs/` reports. Left empty, everything follows the conversation's own language. Two things stay English whatever it says, because people outside the repository read them: the manuscript under `manus/`, and the response to reviewers. So do structural literals in any document — frontmatter keys, ledger statuses, IDs, paths, bibkeys, venue and metric names — which is what keeps a Chinese note machine-readable. Full rule: [conventions §7.6](docs/mds/stage-workflow/writing-workflow-conventions.md).

### 3. Path A: paired with a STAR repo

Point `RESEARCH_HOME` at your research/STAR project and import:

```bash
bash execs/scpts/import.sh
```

The import snapshots the writing-relevant STAR artifacts — the method documents (`metds/overview.md`, `framework.md`, `dataset.md`, `training.md`, `evaluation.md`, plus `adopt.md` and `codearc.md`), idea statements, reference notes and `reference.bib`, results tables, and experiment digests — into `mates/<slug>/` under the same relative paths, and records each file in `mates/MANIFEST.md` with its source, source commit, and content fingerprint. Re-run it after new experiments land; check for drift first with:

```bash
bash execs/scpts/import.sh --diff   # read-only staleness report; exit 2 when anything drifted, 1 on a hard error or an unreachable source
```

Several STAR repos can feed one paper: `import.sh --source PATH --slug NAME` imports any additional STAR-shaped checkout under its own slug. A bare `import.sh --diff` checks every imported STAR slug in `mates/MANIFEST.md` against its recorded source.

### 4. Path B: standalone

Leave `RESEARCH_HOME` empty. Drop evidence files — results exports, a collaborator's numbers, a wandb CSV — anywhere under `mates/manual/`, then run `/stage-evid-curator` to register each one in `mates/MANIFEST.md` as a `manual` entry whose source is stated in free text ("results emailed by X, 2026-08-01"). Everything downstream — drafting, tables, audits — is identical: a registered manual drop is exactly as citable as an imported STAR file, and an unregistered file does not exist as far as the writing skills are concerned.

### 5. Build and lint

```bash
bash execs/run.sh          # latexmk, out-of-tree → wkdrs/builds/ + PDF path and page count
bash execs/scpts/lint.sh   # hard gates + advisory clustered-prose review
bash execs/scpts/fmt.sh    # one sentence per line; --check reports drift and writes nothing
```

A fresh checkout compiles out of the box with plain pdflatex, and the stock manuscript carries one deliberate `\todo{}` — so the first lint run visibly demonstrates the gate that will later hold your real missing numbers. `lint.sh` fails hard on undefined references, page-limit overruns, remaining `\todo` markers, and (when `ANON=true`) identity leaks; everything else is a warning. One of those warnings is `fmt.sh --check`: LaTeX reads a newline as a space, so the manuscript is kept at one sentence per line — a diff that shows the sentence you changed rather than the paragraph it sits in, and a `% src:` comment always one line above the sentence it sources.

### 6. Start the writing workflow

The skeleton stands on its own — the layout, `.env`, `run.sh`, and `import.sh` are useful with no skills installed. To pick up the workflow, start at whichever of these describes you:

| Where you are | Start with |
| --- | --- |
| Fresh repo, evidence just imported | `/stage-stry-coach` |
| A draft adopted in step 1b | `/stage-proj-adopt` |
| Story finalized, ready to skeleton | `/stage-outl-planner` |
| Returning to a paper under way | `/stage-flow-status` |

`/stage-flow-status` is the one to remember: it reads the outline, ledger, manifest, and cycle state on disk and names the single next action with its exact command, so you never have to recall where you left off.

**Two session hooks.** One supplies the [project memory](#project-memory) index; the other states the runtime's model id so artifacts record `model_id` and `model_trail` (workflow conventions §8). In Antigravity and Claude Code both also run when a sub-agent starts — Antigravity fires `SessionStart` independently for each child conversation, and Claude Code fires `SubagentStart`: the provenance hook hands the delegate the command that resolves the delegate's own transcript, so an artifact a delegate writes records the model that wrote it rather than the session's, and the memory hook repeats the index for it. Antigravity, Claude, Codex, Cursor, Devin, Pi, and Qwen register them from the project. Kimi and DSH need their one-time installers (`.kimi-code/hooks/install.sh`, `.dsh/hooks/install.sh`) because those harnesses keep hook registration outside the repository. Codex project hooks still require approval through `/hooks`.

**Three more hooks decide rather than inject.** Antigravity, Claude, Codex, Devin, and Qwen carry the `INVOLVE=low` edit-permission gate (covering CLI `write_file`/`edit_file` and IDE file tools on Antigravity, and resolving per-invocation `involve=` across `/stage*` / `$stage*`, `/swarm`, `/teamwork`, and single-wrapper forms with reset-to-`.env` when omitted). Claude and Devin also carry its shell counterpart, `stage_bash_gate.sh`: at `low` it allows ordinary local commands — builds, lint, greps, scripts, staging and committing by name — while deletion, an overwrite of a tracked file, any write under `mates/` except through `execs/scpts/import.sh`, anything but a read of a venue kit or `.env`, installs (`sudo`, `tlmgr`, package managers), `git push` and other outward sends, `git pull`, job launches, history rewrites and pruning, branch switches, tag operations other than listing, and process or system control keep the host's normal prompt; the commit guard's deny still outranks its allow. All nine harnesses carry `stage_commit_guard.sh`, which declines the git commands [conventions §1](docs/mds/stage-workflow/writing-workflow-conventions.md) forbids. Pi registers it in its project extension; DSH and Kimi use their hook bridges. The hooks read and write JSON through the Bash and awk helpers in `.agents/scripts/`, so none needs `jq` or Python.

## Agent harnesses

STAGE ships the same sixteen skills across nine agent harnesses from one neutral `.agents/skills/` baseline and one shared `.agents/scripts/` 8-script hook core (zero `jq`, zero Python):

| Harness | Invocation | `/stage` & `/stage-auto` entry | Hooks & permission gates | Extra setup |
| --- | --- | --- | --- | --- |
| Antigravity (`agy`) | `/stage-<name>` | `.agy/skills/` (via `.agents/skills.json`) | `.agents/hooks.json` → `../.agy/hooks/` (memory, model-id, commit guard, involve edit gate) | Project-local |
| Claude Code (`claude`) | `/stage-<name>` | `.claude/commands/` | `.claude/settings.json` (memory + model-id on `SessionStart` & `SubagentStart`, commit guard, involve edit & bash gates) | Project-local |
| Codex (`codex`) | `$stage-<name>` | `.codex/plugins/stage` (via `.agents/plugins/marketplace.json`) | `.codex/hooks.json` (memory, model-id + `--check`, commit guard, involve edit gate) | Approve `/hooks`; install plugin (`codex plugin marketplace add .` && `codex plugin add stage@stage`) |
| Cursor (`cursor`) | `/stage-<name>` | `.cursor/commands/` | `.cursor/hooks.json` (memory, model-id, commit guard) | Project-local |
| Devin (`devin`) | `/stage-<name>` | `.devin/skills/` (plus 6 `†` user-only wrappers) | `.devin/hooks.v1.json` + `.devin/config.json` (memory, model-id, commit guard, involve edit/bash/recorder gates) | Project-local |
| DSH (`dsh`) | `/skill:stage-<name>` | `.dsh/commands/stage` | `.dsh/hooks.json` + `.dsh/cordis.patch.yml` (memory, model-id, commit guard) | Run `bash .dsh/hooks/install.sh`; install command bundle per profile |
| Kimi Code (`kimi`) | `/skill:stage-<name>` | `.kimi-code/plugins/stage` | `.kimi-code/hooks/` (memory, model-id, commit guard) | Run `bash .kimi-code/hooks/install.sh`; `/plugins install ./.kimi-code/plugins/stage` |
| Pi (`pi`) | `/stage-<name>` | `.pi/prompts/` | `.pi/extensions/stage-hooks/` (memory, live model-id, fail-closed commit guard) + subagent/questionnaire/permission extensions; plan mode is not included, install Pi's `examples/extensions/plan-mode` or similar if wanted | Trust project |
| Qwen Code (`qwen`) | `/stage-<name>` | `.qwen/commands/` | `.qwen/settings.json` (memory, model-id, commit guard, involve edit gate) | Trust folder |

**Collaborative multi-agent sessions.** STAGE works passively inside host-native multi-agent modes — Antigravity `invoke_subagent` (strict `Model: "inherit"` default; `agy 1.6.2+` honors explicit author requests for enabled Gemini models from the active `Model` enum with independent `SessionStart` `--resolve` slug provenance and strict `inherit` fallback), `/swarm` and `/teamwork` (concrete worker pinning across `swarm(action="models", all=true)` and in-place `swarm(action="model")` switching), and on-demand inline `run_workflow` (four built-in tiers, without adding `.agy/workflows/*.py`), Claude Code Agent Teams, Codex multi-agent dispatches, Kimi Code `AgentSwarm`, Pi `stage_subagent` `tasks[]`/`chain[]` runs, plus single-level subagent compatibility in Cursor, Devin, DSH, and Qwen Code — without adding a third slash command or fixed role roster. Team topology and internal discussion stay free while five hard boundaries bind every participant: no authority escalation (the six `†` skills, mandatory confirmations, STOP-line limits, and `involve` semantics stay unchanged), §9 fabrication boundary and read-only `mates/`, disjoint-file edits in the main checkout by default (any isolated workspace copy is landed and verified with `run.sh` + `lint.sh` before cleanup), single-writer shared ledgers and single commit owned by the coordinator, and context-isolated blind reviews/audits with a 2–3 round stall fuse ([conventions §6](docs/mds/stage-workflow/writing-workflow-conventions.md) and §13).

## Writing workflow

STAGE includes sixteen complementary skills that turn imported evidence and a story into a submitted paper with an auditable claim trail.

**How to invoke them.** The prefix is tool-specific:

| Tool | Invocation | Example |
| --- | --- | --- |
| Antigravity | `/stage-<name>` | `/stage-sect-drafter 01_intro` |
| Claude Code | `/stage-<name>` | `/stage-sect-drafter 01_intro` |
| Codex | `$stage-<name>` | `$stage-sect-drafter 01_intro` |
| Cursor | `/stage-<name>` | `/stage-sect-drafter 01_intro` |
| Devin | `/stage-<name>` | `/stage-sect-drafter 01_intro` |
| DSH | `/skill:stage-<name>` | `/skill:stage-sect-drafter 01_intro` |
| Kimi Code | `/skill:stage-<name>` | `/skill:stage-sect-drafter 01_intro` |
| Pi | `/stage-<name>` | `/stage-sect-drafter 01_intro` |
| Qwen Code | `/stage-<name>` | `/stage-sect-drafter 01_intro` |

Antigravity, Claude Code, Cursor, Devin, Pi, and Qwen Code expose `/stage [what you want to do]` directly from project files — Antigravity's and Devin's through two wrapper skills each, in `.agy/skills/` (registered by `.agents/skills.json`) and `.devin/skills/`, the rest through command files. The command sends the request through `.agents/commands/stage.md`; an empty request selects `stage-flow-status`, and a match to one of the six explicit-only skills asks for explicit confirmation, returns the exact `/stage-<name> <argument>` command, and waits.

Codex packages the shared router as the repo-local `stage` plugin. Register and install it once from the repository root, then start a new session:

```bash
codex plugin marketplace add .
codex plugin add stage@stage
```

Use `$stage` with no argument for the current paper status, or pass a request such as `$stage audit every number in the experiments section`. The plugin reads the same `.agents/commands/stage.md` roster as the other harnesses' `/stage` wrappers; it adds no second copy of that routing table.

Kimi Code packages the same router as a user-installed plugin under `.kimi-code/plugins/stage/`. Start Kimi Code from the repository root and run these commands in its prompt; `/new` may replace `/reload`:

```text
/plugins install ./.kimi-code/plugins/stage
/reload
```

Use `/stage` with no argument for the current paper status, or pass a described task; `/skill:stage` is the explicit spelling of the same external skill. Kimi copies a local plugin into its user-level managed directory, so repeat the install command after STAGE updates this plugin.

DSH packages the same router under `.dsh/commands/stage/`; installation requires `pnpm` on `PATH`. From the repository root, install it once into every profile that will run STAGE, inspect the composed configuration, then restart that profile:

```bash
dsh plugin --profile YOUR_PROFILE add ./.dsh/commands/stage
dsh --profile YOUR_PROFILE --dump-config
```

Use `/stage` with no argument for the current paper status, or pass a request such as `/stage audit every number in the experiments section`. The command starts one follow-up turn against the shared `.agents/commands/stage.md` roster, so DSH and the other harnesses route from the same source.

Every run ends the same way, with its report and the exact command to run next, and starts nothing further unless you ask it to keep going. `/stage-auto <goal> [involve=<level>]` pursues a stated goal rather than one request — `$stage-auto` in Codex; in Kimi Code and DSH it arrives with the same plugin or bundle as `/stage`. Typing it is your explicit grant authorizing the goal run to start all sixteen skills needed for the stated goal, including the six marked † (`stage-proj-adopt`, `stage-stry-coach`, `stage-outl-planner`, `stage-resp-writer`, `stage-subm-packer`, `stage-pstr-builder`), one unit of work at a time: unmarked skills run through the harness's native mechanism, while each † skill is announced in one line, dispatched via one subagent reading its harness-owned `SKILL.md` in full with the resolved `involve=<level>` token, logged as `what matched → what ran → what it wrote` in the decisions record, and tracked with a per-target Q&A ledger across multi-turn dialogue restarts. For example, `/stage-auto the method section drafted and its numbers audited` runs `stage-flow-status` first, then starts each next skill the goal needs. It stops when the goal's check passes, at a mode that exists to take your choice (`stage-refs-curator discover` or `position`, `stage-copy-editor style`, `stage-peer-reviewer extern=`), at a STOP-line action (submitting, pushing, uploading, installing, launching experiments), at a mandatory confirmation point or question only you can answer (stopping and reporting verbatim in headless runs), at an unconfirmed venue value when read-only or headless, when only work waiting on you is left (evidence to import, a promise you have not confirmed kept), when the next run would write a pre-existing dirty shared-state file or a file an earlier run of this invocation left uncommitted (commit it, then type the same command again), at a repeat of the same start, after a pass that changed nothing (except advancing to a new question in a target's Q&A ledger), or when a failed action's fix fails too. It never imports evidence (`mates/`), writes received reviews, invents a venue fact, or commits on its own; each skill it starts keeps its own commit step. In an active multi-agent session, or when a goal splits across independent disjoint sections, figures, tables, references, or audits, the coordinator may advance those disjoint units in parallel under conventions §6 without loosening any ledger, verification, confirmation, or single-commit boundary. The procedure lives once in `.agents/commands/stage-auto.md`, and every harness's entry point delegates to it ([conventions §11](docs/mds/stage-workflow/writing-workflow-conventions.md), item 5).

Six skills (marked † below) are explicit-only (slash-only): adoption, story, outline, response, submission, and poster selection. The generic `/stage` router never starts them on its own — run one only when you name it explicitly, or under a user-typed `/stage-auto <goal>` run (which still asks every mandatory confirmation point). Named harness manifests use `disable-model-invocation: true`; Codex uses `allow_implicit_invocation: false` in `.codex/skills/`, linked into the shared root; Devin gets a user-only wrapper per explicit-only skill in `.devin/skills/`. Antigravity enforces `disable-model-invocation: true` on its `/stage` and `/stage-auto` wrappers, while the six † skills loaded from shared `.agents/skills/` stay explicit-only by the roster alone. CI checks the guards against [conventions §11](docs/mds/stage-workflow/writing-workflow-conventions.md).

<div align="center">
  <img src="docs/srcs/stage-writing-workflow.png" alt="STAGE writing workflow: fifteen skills in the order they run in plus one that reads across them, what each one writes, and how the drafting loop and the rejection loop close" width="100%">
</div>

| Skill | Purpose | Main output |
| --- | --- | --- |
| `stage-proj-adopt` † | Wire a new or existing paper repo into STAGE: pair STAR repo(s) into `.env`, set the target venue, inventory and map an existing tex tree, and turn pre-existing draft numbers into `unsourced` claims for the audit backlog | `notes/adopt.md` |
| `stage-evid-curator` | Evidence intake: run `import.sh`, register hand-dropped files under `mates/manual/`, surface staleness — never edit evidence in place | `mates/<slug>/**`, `mates/manual/**`, entries in `mates/MANIFEST.md` |
| `stage-stry-coach` † | Dialogue-first story shaping: pitch, problem, key idea, contributions with claim IDs, venue rationale; seeds the claim ledger and the user-confirmed venue profile | `notes/story.md`, seeded `notes/claims.md`, `cycls/<cycle>/venue.yml` |
| `stage-outl-planner` † | Story → skeleton: section table with page budgets that sum within the venue limit, figure and table plans, claim→section assignment, skeleton `.tex` files, notation seed | `notes/outline.md`, `manus/secs/*.tex` skeletons, `notes/notation.md` |
| `stage-sect-drafter` | Draft or revise one section per invocation from its brief, mapped evidence, claims, and the notation canon; numbers without a fingerprint become `\todo{}` | `manus/secs/<nn>_<slug>.tex` |
| `stage-tabs-builder` | Generate tables from `mates/` evidence only — Banded main (`0x_*`) vs. Open appendix (`1x_*`) `booktabs` styling, one `% src:` fingerprint comment per data row, `\todo` cells for missing data, optional `fig_render.pl table` preview. Hand-typed numbers are the failure mode this skill exists to kill | `manus/tabs/<nn>_<slug>.tex` |
| `stage-figs-designer` | Own the paper visual system (`notes/style.md` `## Visual`), figure inventory, and each figure end to end: portable HTML/SVG (`.html` → Chrome vector PDF), exact-pt Matplotlib (`.py`), TikZ/Draw.io/optional PPTX under `figs/srcs/`, cross-harness editable PPTX export & optional takeover (`pptx` / `adopt-pptx` via `fig_pptx.pl`), graded `fig_check.pl` PDF + `strays` gate, optional `explore`/`refine`/`proof` studio under `wkdrs/figs_studio/`, and the `00_teaser` checklist | `manus/figs/<nn>_<slug>.tex` + `figs/srcs/` graphic and sources, `notes/style.md` (`## Visual`) |
| `stage-refs-curator` | Bibliography hygiene, reading-note intake for newly read papers, and related-work positioning; seeds from imported STAR refs when present, and `discover` searches by topic and proposes candidates when there are none | `manus/bibs/reference.bib`, `notes/refs/<ABBREV>.md`, `notes/refs/refs_index.md` |
| `stage-copy-editor` | Polish a section or the whole manuscript: clarity, flow, natural scholarly prose, notation consistency, length trim — paragraph-level rewrites preserve technical meaning, numbers, citations, attribution, and claim strength; `style` mode instead records the author's prose dials | edited prose in `manus/`, `wkdrs/reports/POLISH_<date>.md`, `tasks/` items, `notes/style.md` |
| `stage-clms-auditor` | The mechanical heart: extract every number from the manuscript, trace each to a fingerprinted evidence entry, verdict matched / mismatched / unsourced, flip ledger statuses, check evidence staleness | `notes/claims.md` status flips, `wkdrs/reports/CLAIMS_<date>.md`, `tasks/` items |
| `stage-cite-auditor` | Every `\cite` key resolves; every assertion about a cited work is checkable against a reading note — unverifiable assertions get flagged, never silently fixed | `wkdrs/reports/CITES_<date>.md`, `tasks/` items |
| `stage-peer-reviewer` | Simulated program committee: a five-perspective panel (novelty & related work, soundness, experimental rigor, clarity, devil's advocate) under a whitelist-or-verified citation contract, scored by anchored rubric bands with hard caps; `quick` runs a single-pass version; never edits the manuscript | `cycls/<cycle>/reviews/SIM_REVIEW_<date>.md` |
| `stage-resp-writer` † | Parse real and simulated reviews into a point ledger, map each attack to claims and evidence, draft the response within the venue's limit, record every promised change as a checkbox | `cycls/<cycle>/response/RESPONSE_<date>.md`, `tasks/<cycle>_promises.md`, `weakened` downgrades in `notes/claims.md` |
| `stage-subm-packer` † | Preflight and packaging: build + lint must pass, checklist walk, completeness sweep, conversion into the venue's own template from an official kit, package, submission record, freeze tag — camera-ready refuses to pack while promises sit unchecked | `cycls/<cycle>/SUBMISSION_<date>.md`, tag `freeze/<cycle>_<date>`, the kit at `cycls/<cycle>/template/`, venue follow-ups in `tasks/<cycle>_venue.md` |
| `stage-pstr-builder` † | The accepted paper as one sheet: a takeaway sentence, the claims the ledger carries at `verified`, figures reused from `manus/figs/srcs/` unmodified — with a legibility gate computed at print scale and no `\todo` allowed onto a wall | `cycls/<cycle>/poster/POSTER_PLAN.md` + `poster.tex`, render under `wkdrs/builds/poster/` |
| `stage-flow-status` | Read-only map of the whole flow: section/figure/table status, claim coverage by status, evidence freshness, cycle state, latest build — and the one next action with its exact command | Chat report; never writes |

**Targeting more than one venue.** One venue is one cycle. `cycls/<venue>_<year>/` owns that attempt's `venue.yml`, its official kit under `template/`, its reviews, its response, its `SUBMISSION_<date>.md`, and its freeze tag; the manuscript, the evidence, and the claim ledger are shared across all attempts.

- **In sequence** — rejected, then resubmitted elsewhere — is the native path. `/stage-stry-coach` creates the next cycle with that venue's confirmed profile, and `/stage-subm-packer convert kit=<path>` registers the new kit into it. Nothing in the old cycle moves, so which format went where stays reproducible from its freeze tag, and the `weakened` and `unsourced` claims in the shared ledger are the first things the next attempt fixes.
- **In parallel** — a CVPR copy and a NeurIPS copy at once, or just comparing page counts — works the same way, one cycle per venue: point `cycle:` in `notes/story.md` at the one you want, then convert. Copies land in `wkdrs/builds/<cycle>_<template>_<date>/`, named by cycle and template, so they never overwrite each other.
- **Two kits in one cycle** is not supported, deliberately. `cycls/<cycle>/template/` is singular and `venue.yml`'s `template:` names one class inside it; replacing a kit under a live cycle shows you the diff and asks first, because it changes the page budget every earlier decision was made against.

Two things to know when venues run in parallel. `notes/outline.md` carries one set of page budgets, so it can only be planned against one venue's limit — for the other, the page count `convert` reports is the check, which is exactly why conversion skips every gate and can be re-run at will. And `.env`'s `ANON` is one global flag while `anonymized:` is per cycle, so flip it when you switch; forgetting does not produce a wrongly formatted package, the run stops and names the line to change.

## The path to a submission

The skills chain into one path from evidence to a frozen submission. Steps 6–7 loop per section; step 8 repeats cheaply as often as you like; `/stage-flow-status` reads across all of it at any point.

1. **Wire the repo** — `/stage-proj-adopt` (or just fill `.env` on a fresh clone): STAR pairing, target venue, inventory of anything already written → `notes/adopt.md`.
2. **Bring in evidence** — `bash execs/scpts/import.sh` for STAR sources, `/stage-evid-curator` for hand-dropped files: fingerprinted snapshots under `mates/`, one `MANIFEST.md` entry each.
3. **Shape the story** — `/stage-stry-coach`: the pitch, contributions, and venue rationale in `notes/story.md`; each contribution becomes a `proposed` claim in the ledger; the venue's page limits and deadlines land in `cycls/<cycle>/venue.yml` as user-confirmed facts.
4. **Skeleton the paper** — `/stage-outl-planner`: section table with page budgets, figure and table plans, claim→section assignment in `notes/outline.md`; skeleton `.tex` files appear under `manus/secs/` and their `\input` lines are uncommented in `main.tex`; `notes/notation.md` is seeded.
5. **Build the reference base** — `/stage-refs-curator`: reading notes with citable facts in `notes/refs/`, a clean `reference.bib`, related-work positioning.
6. **Draft** — `/stage-sect-drafter`, one section per run, from the brief, evidence, and claims; `/stage-tabs-builder` generates the tables from evidence; `/stage-figs-designer` takes each figure from source to rendered PDF. Ledger statuses flip to `drafted`.
7. **Polish** — `/stage-copy-editor`: clarity, flow, natural scholarly prose, and notation consistency, with meaning, evidence, numbers, citations, and attribution untouchable. It diagnoses pattern clusters and rewrites at paragraph scale instead of replacing forbidden words. `/stage-copy-editor style` records the paper's writing style as measurable dials in `notes/style.md` first, if you want one.
8. **Audit** — `/stage-clms-auditor` traces every number to a fingerprint; `/stage-cite-auditor` checks every citation and assertion; each failure becomes a `tasks/` item and a ledger status, not a buried report line.
9. **Review and respond** — `/stage-peer-reviewer` convenes a five-perspective simulated panel (or a `quick` single pass) and writes its meta-review into `cycls/<cycle>/reviews/`; real reviews are dropped there as `received_<id>.md`; `/stage-resp-writer` turns them all into a point ledger, a response within the venue's limit that answers the real reviews alone once they arrive, and promise checkboxes in `tasks/`.
10. **Pack and freeze** — `/stage-subm-packer`: build and lint must pass, checklist walked, the paper converted into the venue's own template from the registered kit, package under `wkdrs/builds/`, `SUBMISSION_<date>.md` written, tag `freeze/<cycle>_<date>` created. Camera-ready mode refuses to pack while `tasks/<cycle>_promises.md` has unchecked boxes. Run `/stage-subm-packer convert kit=<path>` first, and as often as you need — conversion alone skips every freeze gate, so it works while the paper is still being trimmed to the page limit.
11. **Poster** — `/stage-pstr-builder`, after acceptance: `plan` picks the one takeaway and the `verified` claims that earn wall space and records what was cut; `render` emits `cycls/<cycle>/poster/poster.tex` and compiles it; the gate checks effective point size against the sheet's confirmed physical size and refuses a `\todo`. Figures come from `manus/figs/srcs/` unmodified — new artwork routes back to `/stage-figs-designer`.

## Evidence, fingerprints, and the claim ledger

Three principles carry the whole design:

**A. Evidence flows one way.** STAR artifacts (or hand-registered drops) are snapshotted into read-only `mates/` and the manuscript only cites them. Numbers live upstream: to fix one, fix it in STAR and re-import — never edit `mates/`. Every evidence file has an entry in `mates/MANIFEST.md`:

```markdown
## proj/wkdrs/results/results.md
- source-type: star
- source: $RESEARCH_HOME/wkdrs/results/results.md
- source-commit: 3f2a91c
- source-stamp: 2026-07-28
- sha256: <checksum of the file as it landed>
- imported: 2026-08-02
- covers: main COCO and LVIS results for Tables 1–2
```

The `source-stamp` is the upstream half of the fingerprint: the upstream file's own `generated:`/`updated:`/`finalized:` date. Staleness is detected by exact comparison against the current upstream value (`import.sh --diff`), never by file mtimes — so "the numbers changed under the paper" is a mechanical check, not a memory. `sha256` is the local half: it catches an in-place edit under `mates/` with no upstream reachable (conventions §8.2).

**B. The claim ledger is the hub.** `notes/claims.md` links every claim's statements ⇄ evidence ⇄ status:

```markdown
| ID | Claim | Type | Stated in | Evidence | Status |
|----|-------|------|-----------|----------|--------|
| C3 | +2.1 mask AP over X on LVIS | performance | `04_experiments`, `tabs/04_main-results` | `mates/proj/wkdrs/results/results.md#lvis` | verified |
```

Lifecycle: `proposed` (story) → `drafted` (stated in text) → `verified` (auditor matched evidence) / `unsourced` (stated with no fingerprint — must carry `\todo`) / `weakened` (conceded in a response) / `dropped`. The story seeds claims, the drafter states them, the auditor verifies them, the response defends them: the same rows, all the way to submission.

**C. Deterministic checks live in scripts, judgment lives in skills.** What a grep can catch — undefined references, `\todo` markers, page limits, anonymity leaks, stale stamps — is caught by `lint.sh` and `import.sh --diff` and can gate a submission. The prose-pattern scan is the explicit exception in force, not implementation: it deterministically locates high-confidence residue or clustered signals, but its warnings are advisory and require human judgment. What needs judgment — is this claim actually supported, is this the right table to make the point, does a paragraph sound formulaic in context — lives in the skills.

The fabrication boundary (conventions §9) closes the loop: every number in `manus/` either traces to a fingerprinted `mates/` entry or is written as `\todo{...}` — no third state; every assertion about a cited paper must be checkable against a reading note; venue rules are entered only as user-confirmed facts; and no skill may weaken these rules "to be helpful".

## Project memory

What a session learns that no file in the repository owns — a build that only works under one engine on this machine, a standing preference of yours, a framing the simulated panel already rejected — is recorded in the paper at `.stage/memory/`, not in whichever tool you happened to be driving. One file per fact; a session hook builds a one-line-per-fact index from those files and puts it in front of the agent in every supported harness.

Four kinds: `env` (a machine or TeX-toolchain fact, usually learned by failing), `pref` (how you want the work paced and reviewed; prose style belongs to `notes/style.md`), `insight` (a judgment that outlived the run that produced it), and `deadend` (tried, rejected, not worth retrying — the one a paper needs most between cycles). Two rules keep the store from becoming a second, drifting copy of the repository:

- **A fact is recorded there only when no file already owns it.** A number belongs to a fingerprinted `mates/` entry, a claim to `notes/claims.md`, a page limit to the cycle's `venue.yml`, what a paper says to `notes/refs/`, a promise to `tasks/`, a prose preference to `notes/style.md`. Memory holds the residue.
- **A memory is never a source.** It can never back a number in `manus/`, a venue rule, or an assertion about a cited work — the fabrication boundary does not soften because a memory recalls the value. Where a memory disagrees with a file in the repository, the file wins.

Facts that hold only on this machine, and anything you would rather keep off the repository, go to `.stage/memory/local/`, which git ignores the way it ignores `.env`; every other memory is versioned and travels with a clone. An `env` entry whose last confirmation is over 180 days old is flagged stale where the session sees it, since a machine changes under a fact recorded about it. Nothing is recorded without your say-so: the agent offers, you decide — and `INVOLVE=low` in `.env` turns that into record-and-tell. The file format, the index line the hooks build, and how a memory is retired are in [Project Memory](docs/mds/stage-workflow/writing-workflow-conventions.md#12-project-memory).

## Updating STAGE skills and workflow docs

After creating a paper from STAGE, you can sync later STAGE skill and writing workflow doc releases without touching the manuscript, the evidence, the notes, or Git remotes:

```bash
bash execs/update.sh
```

By default, the command updates these paths from STAGE's `main` branch:

- `AGENTS.md` always, and `.cursor/rules/` when Cursor is selected — the shared agent instructions and Cursor's mirrored runtime copy; your own edits to selected paths are replaced, and a run that includes Cursor moves the runtime copies together
- `.agents/skills/`, `.agents/commands/`, and `.agents/scripts/` first, then `.claude/skills/`, `.cursor/skills/`, `.dsh/skills/`, `.kimi-code/skills/`, `.pi/skills/`, and `.qwen/skills/` — the shared store, router, and JSON helpers plus every native harness copy; links are dereferenced when installed into a paper instance
- `.codex/plugins/` — the Codex-only `$stage` router and `$stage-auto` goal-run plugin and canonical marketplace; `.agents/plugins/marketplace.json` is only a file link to that marketplace, never a link over the directory
- `.dsh/commands/`, `.kimi-code/plugins/`, `.agy/skills/`, and `.devin/skills/` — the DSH, Kimi, Antigravity, and Devin `/stage` and `/stage-auto` packages (plus Devin's six `†` user-only wrappers), updated only when their respective harness is selected
- the corresponding hook, command, prompt, agent, and extension trees, plus `.codex/skills/` for Codex's per-skill UI manifests; the paper-owned memory store under `.stage/memory/` is never synced
- `docs/mds/stage-workflow/` — the workflow conventions (with its top-level Section loading map, project memory §12, and harness hooks/model provenance §13) and the skill guide (English and Chinese)
- `execs/run.sh` — the build entrypoint; your own edits to it are replaced, and the skills call it by name and by flag, so a repository that syncs a skill while keeping an older `run.sh` gets a run that fails at its build step
- `execs/scpts/inputs.sh`, `execs/scpts/import.sh`, `execs/scpts/lint.sh`, `execs/scpts/fmt.sh` — the four utilities, for the same reason: skills call `import.sh --diff` and `lint.sh --no-build` by name and flag, and a caller reading an exit code means the one its own version documents. A ref older than a utility simply skips it with a printed line
- `execs/update.sh` — the updater itself, so that no repository strands on an update mechanism too old to fetch its successor. When a non-diff update replaces it, it swaps itself atomically by rename and re-execs itself once (`STAGE_UPDATE_REEXEC=1`) so newly added upstream paths take effect in the same run

The repository it pulls from is `STAGE_REPOSITORY`, resolved in that order: the environment, then `.env`, then the default `https://github.com/wanghao9610/STAGE.git`. Set it in `.env` to track a fork permanently, or prefix a single command — `STAGE_REPOSITORY=… bash execs/update.sh` — to override it once. Nothing else in `.env` is ever synced, which is why every script under `execs/` is safe to replace: an instance's configuration does not live in them.

Which harness trees it touches is `STAGE_HARNESSES`, resolved from the environment, then `.env`, then `all`. Set `STAGE_HARNESSES=codex` to keep only Codex's `.codex/` tree current, or use any comma-separated set of `agy` (Antigravity), `claude`, `codex`, `cursor`, `devin`, `dsh`, `kimi`, `pi`, and `qwen`; `none` updates only the shared skeleton. A tree left out is not installed, updated, or deleted. The shared `.agents/skills/`, `.agents/scripts/`, and `.agents/commands/`, the agent instructions, workflow docs, and `execs/` scripts remain in every run.

Kept configuration — the seven hook registrations (`.agents/hooks.json`, `.claude/settings.json`, `.codex/hooks.json`, `.cursor/hooks.json`, `.devin/hooks.v1.json`, `.dsh/hooks.json`, `.qwen/settings.json`), project configs (`.pi/settings.json`, `.agents/skills.json`, `.devin/config.json`, `.cursorignore`), and the four LaTeX/editor root configs (`latexmkrc`, `.latexindent.yaml`, `.editorconfig`, `.vscode/settings.json`) — are installed when missing and otherwise kept unless `--force` is supplied. Ordinary updates run structural JSON AST drift checks (via `.agents/scripts/json.sh`) over all seven kept hook registrations, preserving custom project hooks while flagging missing or outdated STAGE entries (and checking `.agents/hooks.json` still points at `../.agy/hooks/`).

A `.claude/settings.json` kept from before the sub-agent hooks lacks two entries, and the command names each in a note: the `SubagentStart` block (reported as the missing `SubagentStart` registration) and the allow rule for the model-id resolver, without which a delegate records its `model_id` as `unrecorded` because it cannot answer a permission prompt. Copy both from upstream's file into yours: the block's two hook commands, and `"Bash(bash .claude/hooks/stage_model_id.sh --resolve:*)"` under `permissions.allow`.

An updater that still names a path upstream has since dropped stops with `Upstream ref is missing <path>` before it can replace itself. Fetch the current one by hand and commit it, then run `bash execs/update.sh` again:

```bash
curl -fsSL https://raw.githubusercontent.com/wanghao9610/STAGE/main/execs/update.sh -o execs/update.sh
```

The general forms are `bash execs/update.sh [REF | --ref REF] [--harnesses LIST] [--skill NAME] [--diff|--dry-run] [--force] [--prune-retired]` and `bash execs/update.sh [REF | --ref REF] [--harnesses LIST] --adopt`:

```bash
bash execs/update.sh --diff
bash execs/update.sh TAG_OR_BRANCH
bash execs/update.sh --ref 0123456789abcdef
bash execs/update.sh --harnesses claude
bash execs/update.sh --skill stage-flow-status
bash execs/update.sh --prune-retired
```

- `--diff` (alias `--dry-run`) previews an update without changing a file, and exits `2` when one is available, `0` when everything already matches, `1` on error — so a script can tell an available update from a failed check. Kept configuration that differs is listed as kept rather than counted, unless `--force` puts it back in scope.
- `REF` / `--ref REF` pins the update to a branch, tag, or `7–40` hex commit SHA.
- When a pinned ref predates optional harness packages or hook paths (such as `.agy/`, `.devin/`, `.dsh/commands/`, `.kimi-code/plugins/`, or `.pi/extensions/stage-hooks/`), both a normal update and `--adopt` report the absent optional path and continue; a missing required path still stops the run.
- `--harnesses LIST` overrides `STAGE_HARNESSES` for one run with comma-separated harness names, `all`, or `none`. Unselected trees are outside both the write set and the uncommitted-change check.
- `--skill NAME` updates that one skill across the shared root and the selected harness trees (plus `.agents/scripts` and `execs/scpts/inputs.sh`), and leaves `AGENTS.md`, workflow docs, and kept configs alone. An invalid name, or one absent from an upstream skill tree in scope, stops the command before it overwrites anything.
- `--prune-retired` removes known retired STAGE artifacts absent from the target ref (such as old `*_core.sh`/`memory_index.sh` helpers, retired `*.py` skill auditors, and retired `references/*_zh.md` files). Without it, retired paths are reported and left untouched.
- `--force` updates the same paths with both refusals lifted: uncommitted changes under them are overwritten instead of stopping the command, and the kept hook/project/LaTeX configuration above is overwritten instead of kept. It widens nothing — a file upstream does not have is still left alone, so your own skills and documents under those directories stay.
- `--adopt` installs the skeleton into a paper repository that already exists, copying only what is absent (see [step 1b](#1b-or-adopt-a-paper-repo-that-already-exists)); `--harnesses` limits which native trees are installed. It cannot be combined with `--force`: never touching an existing file is the whole contract.

`bash execs/update.sh --help` carries the full usage summary, so it stays correct when the flags change.

Files at matching paths are overwritten (preserving matching symlinks without symlink-to-copy churn) and new upstream files are added. Project-specific files that exist only in the updated directories are preserved and reported. Pass `--prune-retired` to remove known retired STAGE files (`*_core.sh`, `memory_index.sh`, legacy `*.py` skill auditors, retired `references/*_zh.md`, `AGENTS.zh-CN.md`, `stage*.zh-CN.md`, and folded spec files). The update does not modify other directories, the current branch, Git remotes, or the staging area — the manuscript, `mates/`, `notes/`, and `cycls/` are never in scope. Commit current work before updating, then review and commit the result with `git status` and `git diff`.

A paper set up before sections took two-digit keys, and figures and tables the key of the section that includes them, keeps its file names: the update never touches `manus/`. `lint.sh` now warns, and never fails, on each file name off conventions §10.6 — a one-digit `<n>_` section key, an unkeyed figure or table, an `_` inside a slug, numbers inside slugs padded to different widths, or a figure or table whose key is not that of the section that includes it. To clear the warnings, first give every section its two-digit key, the part and then the order within it (`3_method.tex` → `03_method.tex`, and its `\input` line in `main.tex`); then give every figure, figure source, and table the key of the section that includes it, and every slug its kebab-case form with the numbers inside it padded to one width, rewriting the `\input` and `\includegraphics` lines and the path cells in `notes/outline.md`, `notes/claims.md`, and open `tasks/` boxes in the same commit; `/stage-outl-planner` (reconcile) plans each `git mv` for you. The template's `main.tex` now also ships a commented teaser slot right after `\maketitle`, keyed `00` (conventions §8.5), and the update does not add it to yours: a teaser your introduction places keeps the introduction's key and draws no warning, while moving it into the slot as `figs/00_teaser.tex` (with its graphic at `figs/srcs/00_teaser.pdf`) is a re-key `/stage-outl-planner` (reconcile) plans, adding the slot where `main.tex` has none. `lint.sh` also now fails when `.env` sets `ANON` to anything but exactly `true` or `false` (conventions §3.4): a value it used to read silently as `false`, such as `ANON=true  # blind` or one with a trailing space, skipped the identity-leak scan, so move any comment onto its own line.

A paper set up before figures became LaTeX files keeps its rendered PDFs directly under `manus/figs/`, since the update never touches `manus/`. A figure is now `manus/figs/<nn>_<slug>.tex` — the float, its caption with one `% src:` line per numeric or comparative sentence, `\label{fig:<slug>}`, and `\includegraphics{figs/srcs/<nn>_<slug>}` — which its section places with `\input{figs/<nn>_<slug>}`, and every PDF, PPTX, script, and source map sits in `manus/figs/srcs/` under the figure file's name; `stage-figs-designer` now writes the caption and moves the claims it states in `notes/claims.md` under a `figs/<nn>_<slug>` token. `lint.sh` warns on each PDF left under `manus/figs/`. To clear the warnings, `git mv` each `manus/figs/<nn>_<slug>.pdf` into `manus/figs/srcs/`, move its `figure` float from the section into a new `manus/figs/<nn>_<slug>.tex` with the `\includegraphics` path rewritten, and replace it in the section with `\input{figs/<nn>_<slug>}`; change `\graphicspath{{figs/}}` in `manus/stys/stage.sty` to `\graphicspath{{figs/srcs/}}`; and replace the teaser slot in `main.tex` with `% \input{figs/00_teaser}`, the float moving into `manus/figs/00_teaser.tex`. A submission package now ships `figs/*.tex` and only the `figs/srcs/` graphics they include.

Working on STAGE itself rather than on a paper? See [`.github/CONTRIBUTING.md`](.github/CONTRIBUTING.md). Edit only the neutral authored source under `.agents/skills/` (or `AGENTS.md`), run `bash .github/scripts/port.sh --write` to sync all six adapted harness skill trees and derived targets, and verify locally with `bash .github/scripts/check_all.sh` (zero Python, zero `jq`). STAGE's own memories go under the git-ignored `.stage/memory/local/` whatever their scope: the versioned `.stage/memory/` tracks only `.gitkeep`.

## Project conventions

1. The manuscript lives under `manus/`: `main.tex` is the entry point; sections are `secs/<nn>_<slug>.tex`, the first digit `0` for the main body and `1` for the appendix, the second the order within that part; figures go in `figs/` as LaTeX figure files, with their rendered graphics and editable sources in `figs/srcs/`, and tables in `tabs/`, each named `<nn>_<slug>` with the `<nn>` of the one file that includes it (`00` for one `main.tex` includes directly), never a number of its own; every slug is lowercase kebab-case (`main-results`, never `main_results`), with any number inside it zero-padded to the width of the largest in its series (`ablation-02` … `ablation-10`), so a directory lists in the same order in git and the terminal as in VS Code, Overleaf, and Finder; the bibliography is `bibs/reference.bib`, and the template layers are in `stys/`.
2. Evidence lives under `mates/` and is read-only — `execs/scpts/import.sh` and `/stage-evid-curator` are its only writers. A wrong number is fixed at its source and re-imported, never edited in place.
3. Writing metadata lives under `notes/`: the fixed files `story.md`, `claims.md`, `outline.md`, `notation.md`, `style.md`, `adopt.md`, and reading notes in `notes/refs/`.
4. Submission cycles live under `cycls/<venue>_<year>/`, with the venue's official kit unpacked whole into that cycle's `template/`; revision scratch, promise lists, and venue follow-ups go in `tasks/`.
5. Builds and ephemeral reports live under `wkdrs/` and are never committed; durable outcomes land as status flips in `notes/claims.md` and entries in `tasks/`, not as report files.
6. Use `execs/run.sh` as the single build entrypoint and keep utilities in `execs/scpts/`; read runtime paths from `.env` rather than hardcoding machine-specific ones.
7. Every number in `manus/` either traces to a fingerprinted `mates/` entry or is written as `\todo{...}` — no third state — and every date written into an artifact comes from the system clock.
8. What a session learns that no file above owns goes to `.stage/memory/`, offered before it is written, with machine-specific facts and anything you keep off the repository in the git-ignored `.stage/memory/local/`; a memory never sources a number, a venue rule, or a claim about a cited paper.

The full collaboration and writing conventions are in [`AGENTS.md`](AGENTS.md) and [`docs/mds/stage-workflow/writing-workflow-conventions.md`](docs/mds/stage-workflow/writing-workflow-conventions.md).

## Adapting STAGE to a new paper

When you start a paper from STAGE, these are the adjustments worth making:

- Replace the title, authors, and affiliations in `manus/main.tex` with the real ones. Keep the anonymous placeholders, and put `anon` on the `\documentclass` line, during a double-blind cycle — `ANON=true` in `.env` makes `lint.sh` hunt identity leaks anywhere under `manus/` outside comments, a class line without `anon` among them; comments ship with a source upload, so delete a real name from one yourself.
- Copy `.env.example` to `.env` and set `RESEARCH_HOME` (empty when you are not pairing with a research repository), `LATEX_ENGINE`, `ANON`, and the optional `INVOLVE` and `STAGE_LANG`.
- Create the first submission cycle and its `venue.yml` with `/stage-stry-coach`. Page limits, deadlines, and checklist requirements are entered only as facts you confirmed — never invented.
- Unpack the venue's official kit whole into `cycls/<cycle>/template/`, not into `manus/`: that tree is the namespace `lint.sh` scans, and a kit's example `.tex` would trip its `\todo` count and its identity scan.
- Update the year and copyright holder in `LICENSE`.
- Replace `docs/htmls/stage.html`, `docs/htmls/stage_zh.html`, and `docs/srcs/` — they are STAGE's own landing pages and images, not your paper's. `docs/index.html` and `docs/index_zh.html` are the symlinks that mount those pages at the site root. The language switch between them uses absolute links (`/STAGE/index_zh.html`), so change the `/STAGE` prefix to your own repository name or the switch breaks. Leave `docs/mds/stage-workflow/` alone — `execs/update.sh` keeps it current.
- In an installed paper instance every selected harness is self-contained. In this template checkout, named trees may link shared files into `.agents/skills/`; materialize a tree before deleting the shared root. Keep `.agents/` with Codex, and keep each harness's hook/config files with its skills.

The skeleton stands on its own: the directory layout, `.env`, `execs/run.sh`, and `execs/scpts/lint.sh` all work with no skills installed at all, so deleting every tool directory is a supported way to use it. One paper, one repository — a second paper is a second instance of the template, not a second tree here.

## Change log

See [CHANGELOG.md](CHANGELOG.md) for the full release history. `bash execs/update.sh` follows `main`.

## Citation

If you find STAGE useful in your research writing, please cite:

```bibtex
@misc{stage2026,
  title = {{STAGE}: Systematic Toolchain for Authoring, Guiding, and Editing},
  author = {Hao Wang},
  howpublished = {\url{https://github.com/wanghao9610/STAGE}},
  year = {2026}
}
```

## License

STAGE is released under the [MIT License](LICENSE).
