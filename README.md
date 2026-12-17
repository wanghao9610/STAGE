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
- [Quick start](#quick-start)
  - [1. Create the paper repo](#1-create-the-paper-repo)
  - [1b. Or adopt a paper repo that already exists](#1b-or-adopt-a-paper-repo-that-already-exists)
  - [2. Configure `.env`](#2-configure-env)
  - [3. Path A: paired with a STAR repo](#3-path-a-paired-with-a-star-repo)
  - [4. Path B: standalone](#4-path-b-standalone)
  - [5. Build and lint](#5-build-and-lint)
  - [6. Start the writing workflow](#6-start-the-writing-workflow)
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
- **zh-CN mirrors for human readers**: `*_zh.md` beside skills' `references/` files, `writing-workflow-skills.zh-CN.md` beside the skills guide, and the Chinese landing pages under `docs/` — kept in step, never loaded at runtime, and the English files stay authoritative.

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
│   └── scpts/              # import.sh (evidence import), lint.sh (deterministic checks), fmt.sh (one sentence per line)
├── docs/                   # Project documentation
│   ├── index.html          # Documentation entrypoint for GitHub Pages (→ htmls/stage.html)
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
| `mds/` | Markdowns | Markdown documentation, grouped by topic |
| `srcs/` | Static sources | Images and other static assets the docs embed |

Three rules the tree alone does not carry: `mates/` is read-only (`import.sh` and `/stage-evid-curator` are the only writers, adding or replacing whole files with fingerprints); `wkdrs/` is never committed (durable audit outcomes live as status flips in `notes/claims.md` and entries in `tasks/`, not in reports); and the `execs/` root is closed (`run.sh` + `update.sh` and nothing else — utilities go in `execs/scpts/`).

## Manuscript template

`manus/` ships a compact, arXiv-style preprint template, split into three files by what a venue swap does to each — two of them are the thing being swapped, and one has to survive it:

| Layer | File | Owns | In the venue's format |
| --- | --- | --- | --- |
| The look | `manus/stys/stage.cls` | page geometry, fonts, the title panel, headings, captions, floats, the citation package | **replaced** by the venue's own class |
| The reference list | `manus/stys/stage.bst` | how an entry is typeset: sorted by author, numbered `[3]`, and no DOI, URL, ISBN, or ISSN printed | **replaced** by the kit's own `.bst` |
| The authoring layer | `manus/stys/stage.sty` | `\todo{...}` plus the macros the writing skills emit into `secs/` and `tabs/` | **carried over verbatim** — the line `\usepackage{stys/stage}` stays whatever the class becomes |

`stage.bst` is `plainnat` with four fields silenced, which is the arrangement CVPR's own style makes: a DOI or URL stays in `reference.bib`, where it is the entry's provenance and what `/stage-refs-curator` re-fetches from, and is simply not typeset — so the reference list reads like a conference paper's rather than like a database export.

Keep that split when you extend the class or the package: anything a section or table file writes belongs in the package; anything only the page look needs belongs in the class. Project-specific macros (`\newcommand{\method}{...}`) go in `main.tex`, never in `stys/` — all three are template files, and the venue copy replaces two of them.

**Getting into a conference template.** You do not swap the class in place. `manus/main.tex` always compiles as the preprint; the venue's format is a **generated copy**:

1. Download the venue's official author kit (CVPR, NeurIPS, ACL, an IEEE journal — whatever it ships as).
2. `/stage-subm-packer convert kit=<path-to-zip-or-dir>` — the kit unpacks whole and unedited into `cycls/<cycle>/template/`, beside that cycle's `venue.yml`. It stays out of `manus/` deliberately: that tree is scanned by `lint.sh`, and a kit's own example `.tex` would trip the `\todo` count and the identity-leak scan. `template:` in `venue.yml` names the class inside the kit.
3. The run reads the kit's own example `.tex` for the macros it wants, writes a standalone copy under `wkdrs/` — the venue's class, `stage.sty` verbatim, a small generated `compat.sty` for what `stage.cls` provided and the venue class does not, a `main.tex` re-emitting your title/authors/abstract through the venue's macros, and `secs/`, `tabs/`, `figs/`, `bibs/` unchanged — then builds it and reports the page count **in that format**, which is the number `page_limit_main` actually means.

`manus/` is never edited, the copy is regenerated from scratch every run, and the template is never fetched or written from memory: an official kit is the only source. Whatever the conversion cannot do for you lands as a `- [ ]` line in `tasks/<cycle>_venue.md`, naming the skill that fixes it — a tracked list rather than a note in a chat window. Re-run `convert` as often as you like while trimming to the page limit — it skips every freeze gate, so it works on a manuscript that still has `\todo` markers in it.

**Class options** — `\documentclass[twocolumn]{stys/stage}`: `onecolumn` | `twocolumn`, plus `anon` and anything `article` takes. Inside the preamble, `\paperstyle{fancy|simple}` picks a framed or flat title panel and `\papercolor{green|blue|black}` sets the theme.

**Title panel** — collected in the preamble, typeset once by `\maketitle`:

| Command | Notes |
| --- | --- |
| `\title{...}` | an over-long title drops one font size automatically rather than pushing the panel down the page |
| `\author[1,\ast]{Name}` | repeatable, in order; the optional argument keys the superscripts |
| `\affiliation[1]{...}`, `\contribution[\ast]{...}` | repeatable |
| `\abstract{...}` | a **command, not an environment** — so `secs/00_abstract.tex` is `\input` in the preamble, not in the body |
| `\keywords{...}` | printed under the abstract |
| `\code{}` `\project{}` `\dataset{}` `\demo{}` `\correspondence{}` `\paperdate{}` | the links row; `\metadata[label]{value}` adds an arbitrary one |

**Authoring macros** from `stage.sty`, available under any class: `\todo{...}` (the unsourced-value marker `lint.sh` counts), `\parahead{...}` and `\headbf{...}`, `\cmark` / `\xmark`, `\tablestyle{sep}{stretch}`, the fixed-width columns `x{}` `y{}` `z{}` `P{}` and the `tabularx` column `Y`, the `Light*` row-highlight colors, and `\figref` `\tabref` `\eqnref` `\algref` so one spelling per float type holds across the manuscript.

**Anonymity has two halves, and you want both.** The `anon` class option is the PDF half: the panel prints "Anonymous Authors" and drops affiliations, contribution notes, and the links row. `ANON=true` in `.env` is the source half: `lint.sh` then fails on identity in the text LaTeX typesets anywhere under `manus/` and on a `\documentclass` line without `anon`, and warns on each `github.com/` link; comments are not scanned, yet they ship with a source upload, so a real name left in one is yours to delete. The stock `main.tex` keeps its placeholders anonymous, so a fresh repo passes the source half as soon as `anon` is on its `\documentclass` line.

**Requirements** — a reasonably complete TeX Live (2022+): the class uses `tcolorbox`, `titlesec`, `cleveref`, `natbib`, `nicematrix`, and `siunitx`. `fontawesome5` is optional; without it the links row falls back to plain text labels.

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
```

`RESEARCH_HOME` decides which quick-start path you are on. The local `.env` is ignored by Git.

`INVOLVE` (optional, `low` | `medium` | `high`) sets how much the skills ask before they decide. At `low` a skill takes the recommended option on judgment calls and logs that it did, commits what its run wrote without asking and names each commit in its reply, and — in Antigravity, Claude Code, Codex, Devin, and Qwen Code — the permission prompt before each file edit is skipped, in Claude Code and Devin also the one before a shell command that does not delete, overwrite a tracked file, install, push, or write to `mates/`, a venue kit, or `.env`; `medium` (the default) asks as documented; `high` confirms item by item. No level revokes an approval you already gave or grants one you did not: what you already approved — an earlier answer, or a clear request such as `and commit it` in the invocation — is not asked again within its scope. Hard gates are asked at every level, and no earlier approval stands in for one: the STOP line, deletions and overwrites, every `venue.yml` value entering as confirmed, the provenance of evidence being registered, and the decision points of the six slash-only skills. To change the level for one run, add the same token when you call a skill: `/stage-sect-drafter 03_method involve=low` — in Antigravity and Claude Code that token reaches the permission prompts too, since the hooks read it off the session's most recent STAGE command and it holds until the next one; elsewhere the prompts follow `.env` alone. Full rule: [conventions §7.7](docs/mds/stage-workflow/writing-workflow-conventions.md).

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

**Three more hooks decide rather than inject.** Antigravity, Claude, Codex, Devin, and Qwen carry the `INVOLVE=low` edit-permission gate (on Antigravity covering both CLI `write_file`/`edit_file` and IDE file tools, and resolving `involve=` per invocation from `transcriptPath` as Claude Code does). Claude and Devin also carry its shell counterpart, `stage_bash_gate.sh`: at `low` it allows ordinary local commands — builds, lint, greps, scripts, staging and committing by name — while deletion, an overwrite of a tracked file, any write under `mates/` except through `execs/scpts/import.sh`, anything but a read of a venue kit or `.env`, installs (`sudo`, `tlmgr`, package managers), `git push` and other outward sends, `git pull`, job launches, history rewrites and pruning, branch switches, tag operations other than listing, and process or system control keep the host's normal prompt; the commit guard's deny still outranks its allow. All nine harnesses carry `stage_commit_guard.sh`, which declines the git commands [conventions §1](docs/mds/stage-workflow/writing-workflow-conventions.md) forbids. Pi registers it in its project extension; DSH and Kimi use their hook bridges. The hooks read and write JSON through the Bash and awk helpers in `.agents/scripts/`, so none needs `jq` or Python.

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

Antigravity, Claude Code, Cursor, Devin, Pi, and Qwen Code expose `/stage [what you want to do]` directly from project files — Antigravity's and Devin's through two wrapper skills each, in `.agy/skills/` (registered by `.agents/skills.json`) and `.devin/skills/`, the rest through command files. The command sends the request through `.agents/commands/stage.md`; an empty request selects `stage-flow-status`, and a match to one of the six slash-only skills returns the exact `/stage-<name> <argument>` command and waits.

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

Every run ends the same way, with its report and the exact command to run next, and starts nothing further unless you ask it to keep going. `/stage-auto <goal> [involve=<level>]` pursues a stated goal rather than one request — `$stage-auto` in Codex; in Kimi Code and DSH it arrives with the same plugin or bundle as `/stage`. For example, `/stage-auto the method section drafted and its numbers audited` runs `stage-flow-status` first, then starts each next unmarked skill the goal needs, one unit of work at a time. It stops when the goal's check passes, at any skill marked † (printing the exact command for you to type), at a mode that exists to take your choice (`stage-refs-curator discover` or `position`, `stage-copy-editor style`, `stage-peer-reviewer extern=`), at a STOP-line action, at a question only you can answer, at a venue value you have not confirmed, when only work waiting on you is left (evidence to import, a promise you have not confirmed kept), when the next run would write a file an earlier run of this invocation left uncommitted (commit it, then type the same command again), at a repeat of the same start, after a pass that changed nothing, or when a failed action's fix fails too. It never imports evidence, enters a venue fact, or commits on its own; each skill it starts keeps its own commit step. The procedure lives once in `.agents/commands/stage-auto.md`, and every harness's entry point delegates to it ([conventions §11](docs/mds/stage-workflow/writing-workflow-conventions.md), item 5).

Six skills (marked † below) are slash-only: adoption, story, outline, response, submission, and poster selection. Named harness manifests use `disable-model-invocation: true`; Codex uses `allow_implicit_invocation: false` in `.codex/skills/`, linked into the shared root; Devin gets a user-only wrapper per slash-only skill in `.devin/skills/`. Antigravity enforces `disable-model-invocation: true` on its `/stage` and `/stage-auto` wrappers, while the six † skills loaded from shared `.agents/skills/` stay slash-only by the roster alone. CI checks the guards against [conventions §11](docs/mds/stage-workflow/writing-workflow-conventions.md).

<div align="center">
  <img src="docs/mds/stage-workflow/stage-writing-workflow.png" alt="STAGE writing workflow: fifteen skills in the order they run in plus one that reads across them, what each one writes, and how the drafting loop and the rejection loop close" width="100%">
</div>

| Skill | Purpose | Main output |
| --- | --- | --- |
| `stage-proj-adopt` † | Wire a new or existing paper repo into STAGE: pair STAR repo(s) into `.env`, set the target venue, inventory and map an existing tex tree, and turn pre-existing draft numbers into `unsourced` claims for the audit backlog | `notes/adopt.md` |
| `stage-evid-curator` | Evidence intake: run `import.sh`, register hand-dropped files under `mates/manual/`, surface staleness — never edit evidence in place | `mates/<slug>/**`, `mates/manual/**`, entries in `mates/MANIFEST.md` |
| `stage-stry-coach` † | Dialogue-first story shaping: pitch, problem, key idea, contributions with claim IDs, venue rationale; seeds the claim ledger and the user-confirmed venue profile | `notes/story.md`, seeded `notes/claims.md`, `cycls/<cycle>/venue.yml` |
| `stage-outl-planner` † | Story → skeleton: section table with page budgets that sum within the venue limit, figure and table plans, claim→section assignment, skeleton `.tex` files, notation seed | `notes/outline.md`, `manus/secs/*.tex` skeletons, `notes/notation.md` |
| `stage-sect-drafter` | Draft or revise one section per invocation from its brief, mapped evidence, claims, and the notation canon; numbers without a fingerprint become `\todo{}` | `manus/secs/<nn>_<slug>.tex` |
| `stage-tabs-builder` | Generate tables from `mates/` evidence only — booktabs style, one `% src:` fingerprint comment per data row, `\todo` cells for missing data. Hand-typed numbers are the failure mode this skill exists to kill | `manus/tabs/<nn>_<slug>.tex` |
| `stage-figs-designer` | Own the figure inventory and each figure end to end: purpose, editable source and rendered PDF under `figs/srcs/`, the figure file with its sourced caption; the teaser (`00_teaser`, in `main.tex`'s slot under the title) gets its own checklist | `manus/figs/<nn>_<slug>.tex` + `figs/srcs/` graphic and sources |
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
- `docs/mds/stage-workflow/` — the workflow conventions (project memory is its §12, harness hooks and model provenance its §13), the skill guide and its Chinese edition, and the workflow diagram the guide embeds
- `execs/run.sh` — the build entrypoint; your own edits to it are replaced, and the skills call it by name and by flag, so a repository that syncs a skill while keeping an older `run.sh` gets a run that fails at its build step
- `execs/scpts/import.sh`, `execs/scpts/lint.sh`, `execs/scpts/fmt.sh` — the utilities, for the same reason: skills call `import.sh --diff` and `lint.sh --no-build` by name and flag, and a caller reading an exit code means the one its own version documents. A ref older than a utility simply skips it with a printed line
- `execs/update.sh` — the updater itself, so that no repository strands on an update mechanism too old to fetch its successor. It is installed by rename: the run doing the update finishes on the old file, and the next invocation uses the new one

The repository it pulls from is `STAGE_REPOSITORY`, resolved in that order: the environment, then `.env`, then the default `https://github.com/wanghao9610/STAGE.git`. Set it in `.env` to track a fork permanently, or prefix a single command — `STAGE_REPOSITORY=… bash execs/update.sh` — to override it once. Nothing else in `.env` is ever synced, which is why every script under `execs/` is safe to replace: an instance's configuration does not live in them.

Which harness trees it touches is `STAGE_HARNESSES`, resolved from the environment, then `.env`, then `all`. Set `STAGE_HARNESSES=codex` to keep only Codex's `.codex/` tree current, or use any comma-separated set of `agy` (Antigravity), `claude`, `codex`, `cursor`, `devin`, `dsh`, `kimi`, `pi`, and `qwen`; `none` updates only the shared skeleton. A tree left out is not installed, updated, or deleted. The shared `.agents/skills/`, `.agents/scripts/`, and `.agents/commands/`, the agent instructions, workflow docs, and `execs/` scripts remain in every run.

Harness configuration — `.cursorignore`, `.agents/hooks.json`, `.agents/skills.json`, `.claude/settings.json`, `.codex/hooks.json`, `.cursor/hooks.json`, `.devin/hooks.v1.json`, `.devin/config.json`, `.pi/settings.json`, and `.qwen/settings.json` — and the line-break rule `fmt.sh` and `lint.sh` read, `.latexindent.yaml` with its editor half `.editorconfig`, are installed only when missing and otherwise kept unless `--force` is supplied. The command reports a kept file that differs from upstream and names any STAGE hook absent from a kept registration (or a kept `.agents/hooks.json` not pointing at `../.agy/hooks/`).

A `.claude/settings.json` kept from before the sub-agent hooks lacks two entries, and the command names each in a note: the `SubagentStart` block (reported as the missing `SubagentStart delegate context` hook) and the allow rule for the model-id resolver, without which a delegate records its `model_id` as `unrecorded` because it cannot answer a permission prompt. Copy both from upstream's file into yours: the block's two hook commands, and `"Bash(bash .claude/hooks/stage_model_id.sh --resolve:*)"` under `permissions.allow`.

An updater that still names a path upstream has since dropped stops with `Upstream ref is missing <path>` before it can replace itself. Fetch the current one by hand and commit it, then run `bash execs/update.sh` again:

```bash
curl -fsSL https://raw.githubusercontent.com/wanghao9610/STAGE/main/execs/update.sh -o execs/update.sh
```

The general forms are `bash execs/update.sh [--diff] [ref] [--harnesses LIST] [--skill NAME] [--force]` and `bash execs/update.sh [ref] [--harnesses LIST] --adopt`:

```bash
bash execs/update.sh --diff
bash execs/update.sh TAG_OR_BRANCH
bash execs/update.sh --harnesses claude
bash execs/update.sh --skill stage-flow-status
```

- `--diff` previews an update without changing a file, and exits `2` when one is available, `0` when everything already matches, `1` on error — so a script can tell an available update from a failed check. Harness configuration that differs is listed as kept rather than counted, unless `--force` puts it back in scope.
- A `ref` pins the update to a tag or branch.
- When a pinned ref predates optional harness packages or hook paths (such as `.agy/`, `.devin/`, `.dsh/commands/`, `.kimi-code/plugins/`, or `.pi/extensions/stage-hooks/`), both a normal update and `--adopt` report the absent optional path and continue; a missing required path still stops the run.
- `--harnesses LIST` overrides `STAGE_HARNESSES` for one run with comma-separated harness names, `all`, or `none`. Unselected trees are outside both the write set and the uncommitted-change check.
- `--skill NAME` updates that one skill across the shared root and the selected harness trees, and leaves the agent instructions, workflow docs, and entrypoints alone. An invalid name, or one absent from an upstream skill tree in scope, stops the command before it overwrites anything.
- `--force` updates the same paths with both refusals lifted: uncommitted changes under them are overwritten instead of stopping the command, and the harness configuration is overwritten instead of kept. It widens nothing — a file upstream does not have is still left alone, so your own skills and documents under those directories stay.
- `--adopt` installs the skeleton into a paper repository that already exists, copying only what is absent (see [step 1b](#1b-or-adopt-a-paper-repo-that-already-exists)); `--harnesses` limits which native trees are installed. It cannot be combined with `--force`: never touching an existing file is the whole contract.

`bash execs/update.sh --help` carries the full usage summary, so it stays correct when the flags change.

Files at matching paths are overwritten and new upstream files are added. Project-specific files that exist only in the updated directories are preserved. To avoid deleting custom content, files removed upstream are not removed locally. STAGE no longer ships the following files, and an update keeps any copy your repository already has, so delete each one that came from STAGE: `AGENTS.zh-CN.md`; the `SKILL_zh.md` beside each skill and router plugin; the `stage.zh-CN.md` router in `.agents/commands/` and its four native wrappers in `.claude/commands/`, `.cursor/commands/`, `.pi/prompts/`, and `.qwen/commands/`, each of which adds a duplicate `/stage.zh-CN` entry to its harness's command menu; and, in `docs/mds/stage-workflow/`, every `*.zh-CN.md` twin except the skill guide's, together with `human-writing-guide.md`, `memory_spec.md`, and `model_id_spec.md`, whose rules the conventions now carry in §7, §12, and §13. A paper set up before the memory hooks built their index from each memory's frontmatter keeps its `.stage/memory/MEMORY.md` and `MEMORY.zh-CN.md`: no hook reads either any more, and you may delete them. The update does not modify other directories, the current branch, Git remotes, or the staging area — the manuscript, `mates/`, `notes/`, and `cycls/` are never in scope. Commit current work before updating, then review and commit the result with `git status` and `git diff`.

A paper set up before sections took two-digit keys, and figures and tables the key of the section that includes them, keeps its file names: the update never touches `manus/`. `lint.sh` now warns, and never fails, on each file name off conventions §10.6 — a one-digit `<n>_` section key, an unkeyed figure or table, an `_` inside a slug, numbers inside slugs padded to different widths, or a figure or table whose key is not that of the section that includes it. To clear the warnings, first give every section its two-digit key, the part and then the order within it (`3_method.tex` → `03_method.tex`, and its `\input` line in `main.tex`); then give every figure, figure source, and table the key of the section that includes it, and every slug its kebab-case form with the numbers inside it padded to one width, rewriting the `\input` and `\includegraphics` lines and the path cells in `notes/outline.md`, `notes/claims.md`, and open `tasks/` boxes in the same commit; `/stage-outl-planner` (reconcile) plans each `git mv` for you. The template's `main.tex` now also ships a commented teaser slot right after `\maketitle`, keyed `00` (conventions §8.5), and the update does not add it to yours: a teaser your introduction places keeps the introduction's key and draws no warning, while moving it into the slot as `figs/00_teaser.tex` (with its graphic at `figs/srcs/00_teaser.pdf`) is a re-key `/stage-outl-planner` (reconcile) plans, adding the slot where `main.tex` has none. `lint.sh` also now fails when `.env` sets `ANON` to anything but exactly `true` or `false` (conventions §3.4): a value it used to read silently as `false`, such as `ANON=true  # blind` or one with a trailing space, skipped the identity-leak scan, so move any comment onto its own line.

A paper set up before figures became LaTeX files keeps its rendered PDFs directly under `manus/figs/`, since the update never touches `manus/`. A figure is now `manus/figs/<nn>_<slug>.tex` — the float, its caption with one `% src:` line per numeric or comparative sentence, `\label{fig:<slug>}`, and `\includegraphics{figs/srcs/<nn>_<slug>}` — which its section places with `\input{figs/<nn>_<slug>}`, and every PDF, PPTX, script, and source map sits in `manus/figs/srcs/` under the figure file's name; `stage-figs-designer` now writes the caption and moves the claims it states in `notes/claims.md` under a `figs/<nn>_<slug>` token. `lint.sh` warns on each PDF left under `manus/figs/`. To clear the warnings, `git mv` each `manus/figs/<nn>_<slug>.pdf` into `manus/figs/srcs/`, move its `figure` float from the section into a new `manus/figs/<nn>_<slug>.tex` with the `\includegraphics` path rewritten, and replace it in the section with `\input{figs/<nn>_<slug>}`; change `\graphicspath{{figs/}}` in `manus/stys/stage.sty` to `\graphicspath{{figs/srcs/}}`; and replace the teaser slot in `main.tex` with `% \input{figs/00_teaser}`, the float moving into `manus/figs/00_teaser.tex`. A submission package now ships `figs/*.tex` and only the `figs/srcs/` graphics they include.

Working on STAGE itself rather than on a paper? Edit only the neutral authored source under `.agents/skills/`, then run `bash .github/scripts/port.sh --write` to regenerate all six adapted harness skill trees. Harness-only behavior belongs in that tree's rules or anchored overrides. Run `bash .github/scripts/port.sh` to prove every generated harness and shared link still matches, then `bash .github/scripts/check_consistency.sh` for the semantic invariants across all seven skill trees and nine harnesses. The two checks run in CI. STAGE's own memories go under the git-ignored `.stage/memory/local/` whatever their scope: a clone or the GitHub template copies the versioned `.stage/memory/` as is, so a memory about developing STAGE would reach every paper as a fact about that paper. `check_consistency.sh` fails on any tracked file there beyond the `.gitkeep` the template ships.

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

Highlights by date, newest first. `bash execs/update.sh` follows `main`.

- **2026-11-19** — Antigravity and Devin join as the eighth and ninth harnesses, each with its own hooks and `/stage` and `/stage-auto` wrapper skills, and Devin with a user-only wrapper per slash-only skill. Hooks read their JSON through the Bash and awk helpers in `.agents/scripts/`, with no `jq` or Python, and the commit guard sizes a commit in the checkout it runs in (the payload's working directory, a `cd`, or `git -C`) and declines `git stage` and `./*`. An existing paper runs `bash execs/update.sh` twice: the first run still uses the older updater, which does not copy `.agents/scripts/`, so the hooks ask for another update until the second run.
- **2026-10-09** — A figure is now a LaTeX file, `manus/figs/<nn>_<slug>.tex`, holding the float, a caption whose every numeric or comparative sentence carries its own `% src:` line, and `\label{fig:<slug>}`, with either inline TikZ or `\includegraphics{figs/srcs/<nn>_<slug>}`; a section places it with `\input{figs/<nn>_<slug>}`, as it places a table. The rendered PDF, PPTX, scripts, source maps, and render records live under `manus/figs/srcs/` with the figure file's name, and `stage.sty` sets `\graphicspath{{figs/srcs/}}`. `stage-figs-designer` now writes the caption that `stage-sect-drafter` used to write and records its claims in `notes/claims.md`; the drafter only places the figure. `stage-subm-packer` ships `figs/*.tex` and only the graphics they include, never a PPTX, script, or source map, and the auditors, `stage-copy-editor`, and `lint.sh` now cover figure captions as they cover a table's. `lint.sh` warns on any other file under `manus/figs/` and on a figure file whose graphic has another name.
- **2026-10-08** — LaTeX Workshop now builds through `bash execs/run.sh`, so the editor honours `LATEX_ENGINE` and the `TEXINPUTS` that let a venue class in `manus/stys/` load a sibling by bare name. Before, a `% !TeX program` line outranked `% !LW recipe` and ran the bare engine; the recipes stay as the fallback. A repository-root `latexmkrc` adds `-synctex=1` to every engine, because an engine run without it deleted the existing `.synctex.gz` and a command-line build broke editor ↔ PDF jumps until the next source change.

<details>
<summary>Earlier updates</summary>

- **2026-10-06** — Model-tier routing is gone: `STAGE_PLAN_MODEL`, `STAGE_EXEC_MODEL` and `STAGE_READ_MODEL` leave `.env.example`, and the skills, fan-outs, and conventions no longer name a tier. Argument hints share one style with STAR and STORY: read-only and audit skills advertise `[involve=<level>]`, `/stage-auto` names its suggested level, and the twelve Pi prompt templates that carried a generic `[TARGET] [DESCRIPTION] [involve=low|medium|high]` now carry each skill's own hint.
- **2026-09-27** — Section files become `secs/<nn>_<slug>.tex`: the first digit is the part (0 main body, 1 appendix), the second the order within it (`00_abstract`, `01_intro`, …, `10_appx-details`). A figure, its source and a table take the key of the one file that includes them — `secs/03_method.tex` places `figs/03_framework.pdf`, and `00` is `main.tex`'s — and slugs are lowercase kebab-case, unique per directory. The teaser has a commented slot after `\maketitle` that `stage-outl-planner` uncomments once it is planned. `lint.sh` warns on names off that grammar and on wrong includers, and now reads sources as TeX does: comments after an even run of backslashes, lines joined across a comment, include targets split over lines. A non-UTF-8 byte, an unreadable file, or a FIFO no longer stops or hangs it, and `ANON` must read exactly `true` or `false`, where a trailing comment used to skip the identity-leak scan.
- **2026-09-26** — Cross-references print capitalised names: `cleveref` loads with `capitalise`, and `stage.sty` sets the `\autoref` names to match (Section, Appendix, Figure, Table, …), again after every babel language switch. The dialogue language that replies follow when `STAGE_LANG` is unset is read from the user's latest message in their own words — never from a bare command line, pasted text, tool output, or the English skills a run loads — so a turn that is only a slash command no longer flips a Chinese conversation to English.
- **2026-09-25** — Fixes from a headless scenario test of fifteen real skill runs. The commit guard, in all seven copies, walks `sudo`, `xargs`, `timeout`, `eval` and similar wrappers, and declines a push that deletes or moves a tag on the remote, while a dry run passes. The Bash gate no longer prompts at `involve=low` for the `.env` read every skill opens with, and a quoted `;` or `|` no longer hides an overwrite. `execs/update.sh` installs `.latexindent.yaml` and `.editorconfig` when missing, `import.sh --diff` separates drift a re-import clears from missing or tampered upstream files, and all sixteen skills read the conventions to the end of §13 (harness hooks and model provenance).
- **2026-09-24** — `/stage-auto <goal>` pursues a stated goal: it runs `stage-flow-status`, starts the ten unmarked skills each handoff names, and stops at any † skill, at a mode that exists to take the author's choice, or at a repeat. It snapshots `git status` first and names dirty evidence under `mates/` in its opening line, never writes `mates/`, and a goal that asks for an audit or a review starts no writing skill. Every other run now ends with its report and the exact next command; continuing is `/stage-auto`'s job. The router's Chinese edition is retired.
- **2026-09-24** — The human-writing guide, the project-memory spec, and the model-id spec fold into the conventions, so one read carries every shared rule; the workflow diagram is redrawn in STAR's running-order layout. `execs/update.sh` goes back to only adding and overwriting: it no longer deletes files STAGE stopped shipping, and the README lists them for you to delete. Each skill also gained a model tier, removed again on 2026-10-06.
- **2026-09-24** — A review traced every rule to the skill that must carry it out. Every outline and ledger state now has a writer and every route a skill that can take the work, and `lint.sh`, `run.sh`, and the template enforce the gates the conventions promise — a failed build leaves `wkdrs/builds/main.failed`, and `lint.sh --no-build` refuses while it exists. `stage-subm-packer` flags claims the latest audit did not verify.
- **2026-09-24** — The hooks close the gaps an adversarial pass found. The Bash gate and the commit guards read a command as the shell spells it, so `\rm`, `r''m` and `$'rm'` are all `rm`, and see past environment-variable prefixes, `env`, `command`, and chained commands. The edit gates keep the prompt at `involve=low` for `mates/` behind a doubled slash and for an unpacked venue kit. A file a delegate writes records the delegate's model, the Claude, Qwen, and DSH provenance lines shell-quote their resolver's arguments, and Pi and Cursor send their file-writing delegates to agents that can write.
- **2026-09-23** — The Chinese twins no run loads are gone: the `SKILL_zh.md` editions, the four harness trees' `stage.zh-CN.md` command wrappers, and the `.zh-CN.md` copies of the workflow docs and `AGENTS.md`. An `involve=` token in an invocation now reaches Claude's edit gate, and the new `stage_bash_gate.sh` lets `INVOLVE=low` skip Claude's shell prompt for anything outside STAGE's red lines. An explicit approval is not asked again within its scope, and a recommended command spells out its involve level when it differs from `.env`.
- **2026-09-23** — Project memory routes by where a fact travels: a fact true only of this machine, or one the user keeps off the repository, goes to the git-ignored `.stage/memory/local/`, and everything else to the versioned `.stage/memory/`. The index is built from each file's `summary` frontmatter, so `MEMORY.md` is gone, and Codex loads it on every session start. A Claude delegate resolves its own model id at `SubagentStart`, and the Codex provenance line states the exact id. Also fixed: `stage-refs-curator` checks the workshop tier before any conference row, `stage-flow-status` follows symlinked trees, and every skill description fits DSH's 500-character catalog.
- **2026-08-25** — `import.sh --diff` exits 2 on drift and keeps 1 for hard errors, so a skill cannot mistake a misconfigured `STAR_HOME` for stale evidence, and the `ANON` scan ignores comments. The Qwen, DSH, and Pi commit guards gain STAGE's rule set, including freeze-tag protection. `unsourced` and `weakened` claims gain a licensed way back to `verified`. Every run closes with the next step as the exact command, verbatim, in the harness's own invocation syntax.
- **2026-08-24** — `.agents/skills/` becomes the single authored copy, and `port.sh` generates the six named harness trees from it. `stage-copy-editor` gains evidence-bound natural writing under a new human-writing guide, and `lint.sh` prints advisory prose warnings.
- **2026-08-23** — The harness trees align with STAR at seven. Codex and Kimi gain a `/stage` router plugin, the README presents the STAR · STAGE · STORY family, and LaTeX Workshop builds `main-zh.tex` with a XeLaTeX recipe.
- **2026-08-18** — The shared workflow vocabulary syncs from STAR, and the output table and the claims ledger take STAR's names. A claim on hand-registered evidence is marked as having no upstream check on how its number was picked.
- **2026-08-12** — The reference list stops reading like a database export: `stage.bst` ships, and `arxiv.cls` becomes `stage.cls`. Every skill takes a free-text description after its target (conventions §7.13), with sixteen argument hints.
- **2026-08-10** — `stage-peer-reviewer extern=<path>` points the same five-perspective panel at a paper this repository did not write, without the cycle, the build, or the ledger.
- **2026-08-08** — `stage-figs-designer` gains a Codex image-generation pipeline to PPTX. `INVOLVE=low` commits unasked, with the commit guard hooks holding the floor under it.
- **2026-08-07** — A paper's voice is a file: `notes/style.md` holds dials a run applies and a report measures. Delegation flips to fanning out wherever the work splits, with sixteen fan-out points and no permission question. `stage-flow-status` reads the registry through one `scan.sh` call instead of file by file.
- **2026-08-06** — `stage-refs-curator`'s reading fans out to one delegate per paper, peer-review panelists run their own searches, and every skill names its harness's dispatch tool, without which the fan-out never fired.
- **2026-08-05** — Every workflow artifact records the model that wrote it. `reference.bib` gets a written format for citekeys and provenance, `stage-refs-curator discover` searches by topic for a repository with no STAR pairing, and stopping conditions replace the request quotas. A sixteenth skill, `stage-pstr-builder`, builds the poster the accepted paper becomes. Manuscripts keep one sentence per line, and `execs/scpts/fmt.sh` formats without changing the text.
- **2026-08-04** — A named next action is run rather than printed. Chinese descriptions stay on one line, so a YAML fold no longer puts spaces inside words.
- **2026-08-03** — The Cursor and Kimi Code skill trees and the Chinese editions land, with a consistency check across all four trees. The environment wins over `.env` in every entry point. `stage-subm-packer` produces the venue's format as a generated copy rather than an in-place swap. The landing page, the workflow diagram, LaTeX Workshop settings that keep editor builds out of the tree, `execs/update.sh --force`, an `AGENTS.md` in STAR's shape, and per-paper memory under `.stage/memory/` arrive.
- **2026-08-02** — Initial STAGE release: the writing workflow conventions, fifteen `stage-*` skills, the executable layer under `execs/`, and `stage-peer-reviewer`'s five-perspective panel with an anchored rubric.

</details>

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
