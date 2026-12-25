# Venue Template Conversion

How `stage-subm-packer` turns the manuscript into a copy that compiles under an
officially-supplied venue class. Loaded when a run converts — `convert` mode, or
a pack whose cycle has a `template:` naming a registered kit. `SKILL.md` states
the rules; this file is the procedure.

The shape in one line: **`manus/` is read; a standalone copy is written; the copy
is regenerated from scratch every run.** There is no in-place venue swap, no
second source of truth, and no incremental sync.

## The contract

Four rules. Each exists because the obvious shortcut past it produces a paper
that is wrong in a way nobody notices until a reviewer does.

1. **The kit is the only source of truth.** The venue's class, style, and
   bibliography-style files come from an official kit the user supplies. Never
   fetch one, never reconstruct one from memory of what CVPR's class looks like,
   never write a `.cls` (conventions §9). A class recalled rather than read is
   the same defect as a metric recalled rather than imported — it is usually
   close, and "usually close" is not a format a chair accepts.
2. **`manus/` is never edited, and nothing is added to it either.** Not `main.tex`,
   not `secs/`, not `tabs/`, not `bibs/reference.bib`, and not `stys/` — the kit
   lands in `cycls/<cycle>/template/` (step 1). The manuscript tree is read, and
   that is all that happens to it.
3. **Official files are copied byte-for-byte and never patched.** When the venue's
   own class appears to need a change to make the copy compile, the change belongs
   in the generated `compat.sty` or the generated `main.tex` — or, if neither can
   carry it, in the report. Editing a venue class silently makes the submission
   non-conforming.
4. **The copy is generated, never authored.** Nothing under the output directory
   survives the next run. A fix hand-applied there is a fix that disappears; the
   real fix goes to `manus/` (through the skill that owns the file) or to the
   conversion rules here.

## 1. Resolve the kit

**The kit lives at `cycls/<cycle>/template/`** — one kit per cycle, beside that
cycle's `venue.yml`, `reviews/`, and `response/`, because a venue's template
belongs to a venue attempt and has exactly that lifetime. Next year's resubmission
is a different cycle with a different kit, and neither has to be told apart from
the other by a directory name.

`template:` in `venue.yml` names the **class inside the kit**, not a directory:
`template: cvpr` means the generated `main.tex` says `\documentclass{cvpr}` (with the kit's
`.cls`, `.sty`, `.bst`, and support files placed at `<copy>/` root so the bundle compiles
standalone under empty `TEXINPUTS="" BSTINPUTS=""`, §3).
A kit ships several class and style files and often more than one plausible entry,
so the field is what picks one.

It is deliberately not under `manus/`. That tree is a **scanned namespace** —
`lint.sh` counts `\todo{` and hunts identity leaks across every `*.tex` in it — and
a kit's own example `.tex` carries sample author names and an Acknowledgments
section. Under `ANON=true` that is a hard lint failure raised by a third-party file
nobody is allowed to edit, on every pack, forever.

- **`kit=<path>` given** — the path is a zip or a directory. Unpack or copy it,
  whole and unmodified, into `cycls/<cycle>/template/`. If that directory already
  exists with different contents, show what differs and ask before replacing it
  (conventions §7.2): a kit swapped underneath a cycle changes the page budget
  every earlier decision was made against.
- **No `kit=`** — `cycls/<cycle>/template/` must already exist. Missing, and the
  run stops with the one thing that unblocks it: the official kit's path.
- **`template:` absent, empty, or `arxiv`** — no conversion. The package is the
  preprint form built from `stys/stage.cls`, which is what the manuscript already
  compiles as. Say so rather than converting to nothing.

The kit is tracked, not ignored: a package is only reproducible from a freeze tag
if the class that formatted it is in the same history. Kits that the venue forbids
redistributing are the user's call — say what is being committed and let them
decide (§7.2).

## 2. Read the kit

Read, in the unpacked kit: its example `.tex`, its `.cls` and `.sty` files, its
`.bst` if it ships one, and any README or author-instructions file. Extract, and
write down, six things:

| What | Where it usually is |
|---|---|
| the exact `\documentclass` line and its options | the example `.tex`, first line |
| packages the class does not load but the example does | the example's preamble |
| the native title / author / affiliation macros, with their exact signatures | the example's preamble and the class's `\newcommand`s |
| the bibliography style the kit expects | the example's `\bibliographystyle`, or the shipped `.bst` name |
| the anonymity switch | a `\...finalcopy` command, a `final`/`review` class option, or an `\ifreview`-style conditional |
| whether the abstract is an environment or a command | the example's body |

What the kit does not show is not invented. A venue whose kit ships no anonymity
switch gets none, and the report says the anonymity had to be handled another way
— it does not get a `\cvprfinalcopy` borrowed from a different venue.

## 3. Scaffold the copy

Output directory: `wkdrs/builds/<cycle>_<template>_<date>/` in `convert` mode; the
package's `source/` directory (`wkdrs/builds/<cycle>_<date>/source/`) in a pack run. Either way
it is regenerated whole.

Run `perl .agents/skills/stage-subm-packer/scripts/preflight.pl convert-scan` first to
deterministically inventory every needed `compat.sty` package, every `stage.cls`-only command in
`manus/main.tex`, and every `\includegraphics` graphic referenced anywhere across `manus/main.tex`,
`manus/secs/`, `manus/tabs/`, and `manus/figs/*.tex` (not only `figs/*.tex`, since adopted drafts
or inline figures may call `\includegraphics` from sections or tables).

Copy in, byte-for-byte and unedited:

- every kit support file from `cycls/<cycle>/template/` — `.cls`, `.sty`, `.bst`, `.clo`, `.def`,
  `.cfg`, `.fd`, and any official venue logos/badges/graphics the class itself loads — → the
  copy's **root** `<copy>/` (leaving behind the kit's example `.tex`, README, and sample paper
  figures). Root placement guarantees `\documentclass{<template>}` and
  `\bibliographystyle{<kit-bst>}` resolve cleanly under `TEXINPUTS="" BSTINPUTS=""` (which arXiv
  and submission portals enforce, and which `preflight.pl verify-pkg --compile` tests). For a
  preprint/arXiv pack without conversion, copy `manus/stys/stage.bst` to `<copy>/stage.bst` at
  root alongside `stys/` for the same reason.
- `manus/stys/stage.sty` → the copy's `stys/stage.sty` — **the authoring layer ships
  verbatim.** It is a self-contained, zero-`tcolorbox`, zero-TikZ package that guards its
  content-level packages and definitions against venue-class conflicts (`beamer`, `IEEEtran`,
  `revtex4-2`, `revtex4-1`, `acmart`, `llncs`) and carries `\todo`, `\parahead`, `\cmark`,
  `\tablestyle`, Banded table helpers (`\bandedtable`, `\topstrut`, `\botstrut`), the `x`/`y`/`z`/
  `P`/`Y` column types, the `Light*` row colors, `\figref`/`\tabref`/`\eqnref` (delegating to
  `\cref` when loaded), the one- and two-argument `\algref`, guarded independent-counter theorem
  environments (`theorem`..`remark`), styled standard `lstlisting`, pure-LaTeX fallbacks for
  `takeaway`/`promptbox`/`acknowledgments`/`contributions`, silent `\papertoc` and `\appendixtoc` no-ops, the
  `accentcolor` fallback, and `\graphicspath{{figs/srcs/}}`. Under `stage.cls`, `takeaway` and
  `promptbox` upgrade visually via guarded breakable `tcolorbox`; after a venue swap, `stage.sty`'s
  pure-LaTeX definitions take over cleanly without requiring `tcolorbox`. This is the layer
  designed to survive the swap; do not re-implement any of it in `compat.sty`.
- `manus/secs/`, `manus/tabs/` → unedited
- `manus/figs/*.tex` → the copy's `figs/`, unedited, and from `manus/figs/srcs/`
  only each graphic reported by `preflight.pl convert-scan` (referenced by `\includegraphics` in
  `manus/main.tex`, `secs/`, `tabs/`, or `figs/*.tex`) → the copy's `figs/srcs/`.
  **Nothing else under `figs/srcs/`**: rendered graphics are what the paper needs,
  and a `.pptx`, plotting script, `.drawio` file, `.sources.md`, `.render.yml`, or
  `.assets/` directory can carry a path, a username, or a machine name into an
  anonymous submission.
- `manus/bibs/reference.bib` → the copy's `bibs/`

A venue needing a different citation style is a `\bibliographystyle{...}` change in
the generated `main.tex`, never an edit to `manus/bibs/reference.bib`.

- **Optional copy-only venue abbreviation** (when a tight page limit calls for it):
  transform only the **copied** `<copy>/bibs/reference.bib` using a deterministic
  mapping (e.g., standard IEEE abbreviations for `CVPR`/`ICCV`/`ECCV`/`NeurIPS`/
  `ICML`/`ICLR`/`ACL`/`EMNLP`/`TPAMI`/`IJCV`, and stripping leading duplicate
  years such as `2025 IEEE/CVF ...` and conference `publisher` fields). Keep
  `manus/bibs/reference.bib` verbatim and lossless for `stage-refs-curator`
  `verify`/`score`.

## 4. Generate `compat.sty`

Write `compat.sty` at the copy's **root** `<copy>/compat.sty` (loaded as `\usepackage{compat}`).
`stage.sty` covers the macros the writing skills emit. What it deliberately does
**not** cover is the content-level packages `stys/stage.cls` loads on top of it —
and a section or table written against those breaks under a venue class that loads
none of them. `compat.sty` closes exactly that gap:

| Provided by `stage.cls`, absent from `stage.sty` | Reaches body files as |
|---|---|
| `algorithm`, `algpseudocode`, plus `\renewcommand{\algorithmicrequire}{\textbf{Input:}}` and `\renewcommand{\algorithmicensure}{\textbf{Output:}}` | `\begin{algorithm}`, `\State`, `\Require`, `\Ensure` |
| `amsthm` *(also guarded in `stage.sty`; check for venue class conflicts such as `llncs`/`acmart`)* | `\begin{theorem}`, `\begin{lemma}`, `\begin{proposition}`, `\begin{corollary}`, `\begin{definition}`, `\begin{remark}`, `\begin{assumption}`, `\begin{proof}` |
| `mathtools`, `bm` | `\coloneqq`, `\bm{}`, `\DeclarePairedDelimiter` |
| `listings` *(also guarded in `stage.sty`; check when a venue suppresses or customizes listings)* | `\begin{lstlisting}`, `\lstinline` |
| `siunitx` | `\SI{}`, `\num{}` |
| `nicematrix` | `NiceTabular` |
| `enumitem` | `\begin{itemize}[leftmargin=*]` |
| `natbib` (only if the venue class does not already load `natbib` or `biblatex`) | `\citep`, `\citet`, `\citealt`, `\citeauthor`, `\citeyear` |
| `url` (only if neither class nor `hyperref` loads it) | `\url{}`, `\nolinkurl{}` |
| `hyperref` (only if the venue class does not already load it; load before `cleveref`) | `\href{}`, `\autoref{}`, `\hypersetup{}` |
| `cleveref` (load after `amsmath` and `hyperref`) | `\cref{}`, `\Cref{}` |
| `placeins` | `\FloatBarrier` |
| `textcomp` | `\textdegree`, `\textcelsius`, `\textmu` |
| `setspace` | `\setstretch`, `\onehalfspacing`, `\doublespacing` |
| `etoolbox` | `\ifdefempty`, `\gappto`, `\ifblank`, `\AtBeginEnvironment` |
| `tcolorbox`, `hyphenat` *(legacy explicit `tcolorbox` usage; `stage.sty`'s `takeaway`/`promptbox` need no `tcolorbox`)* | `\begin{tcolorbox}`, `\nohyphens`, `\hyp` (still scanned for older repos updated via `execs/update.sh`) |

**Do NOT redefine `\p@ALG@line` or `\theALG@line` in `compat.sty` alongside `stage.sty`'s `\algref`.** `stage.sty`
already ships both one-argument `\algref{alg:x}` and two-argument `\algref{alg:x}{ln:y}` (which
expands to `Algorithm~\ref{alg:x}.\ref{ln:y}`). Prefixing `\p@ALG@line` or `\theALG@line` with
`\thealgorithm.` — as `stage.cls` does for its own `\algref` — causes double numbering
(`Algorithm 2.2.3`) under `stage.sty`. Leave `algpseudocode`'s default `\p@ALG@line` and
`\theALG@line` intact and let `stage.sty`'s built-in `\algref` handle both forms cleanly.

**Add only what the copied body files actually use.** Start from `preflight.pl convert-scan`'s
needed-package list (plus checking `textcomp`, `setspace`, `etoolbox` if used) and
include each package only on a hit — and never duplicate a package the venue class already loads
with options (especially `natbib`, `hyperref`, `geometry`, `caption`). Copying `stage.cls`'s
whole `\RequirePackage` list into `compat.sty` is how option clashes get manufactured.

**Page-boundary hooks go into every `compat.sty`**, whatever the body uses, matching `stage.cls`
and `lint.sh` so §6 counts content pages accurately whether references start mid-page, at the top
of a new page, or before/after the appendix:

```latex
\ifdefined\AddToHook
  \AddToHook{env/thebibliography/before}{%
    \par
    \if@firstcolumn
      \ifdim\pagetotal=0pt
        \ifdim\@colroom=\@colht
          \label{stage@refs@top}%
        \fi
      \fi
    \fi
    \label{stage@bodyend}%
  }%
  \AddToHook{env/thebibliography/begin}{%
    \label{stage@refs}%
  }%
\fi
```

When the manuscript has an appendix, also emit `\label{stage@appx}` at the appendix start (e.g.,
right after `\appendix` in the generated `main.tex`, or via
`\AddToHook{cmd/appendix/after}{\label{stage@appx}}` in `compat.sty`).

Load order in the generated `main.tex`: the venue class (`\documentclass{<template>}`), then
`\usepackage{stys/stage}`, then `\usepackage{compat}`. Anything `compat.sty` defines that the
venue class already defines uses `\providecommand` — never `\renewcommand` over a venue macro.

## 5. Generate `main.tex`

Built from the venue's own macros (step 2) filled with values read out of
`manus/main.tex`. Follow `\input` chains reachable from that preamble: values are
not always written literally in `main.tex` — `stage-outl-planner` moves the
abstract into `manus/secs/00_abstract.tex` and leaves an `\input` behind.

Carried over:

- **Title, authors, affiliations, contribution notes, keywords, metadata links**,
  re-emitted through the venue's macros. See the table below for what each
  `stage.cls` command holds.
- **Paper-specific `\newcommand` / `\renewcommand`** from `manus/main.tex`'s own
  preamble — `\method` and its kind. These are the paper's, not the framework's,
  so they are not in `stage.sty` or `compat.sty`, and the body depends on them.
- **The `\input{secs/...}` order**, exactly as `manus/main.tex` fixes it — the
  `<nn>_` prefix is load-bearing (conventions §5.5).
- **`\bibliographystyle{...}`** set to the kit's style; `\bibliography{bibs/reference}`.
  - **For `IEEEtran` + `IEEEtran.bst`**: keep the official `.bst`/`.cls` untouched and
    inject `@IEEEtranBSTCTL` through `<copy>/bibs/ieee_ctl.bib` (aligned with
    `stage.bst`'s `> 6` → `1` + `et~al.` rule):

    ```bibtex
    @IEEEtranBSTCTL{IEEEexample:BSTcontrol,
      CTLuse_forced_etal       = "yes",
      CTLmax_names_forced_etal = "6",
      CTLnames_show_etal       = "1",
      CTLdash_repeated_names   = "yes"
    }
    ```

    Emit `\bstctlcite{IEEEexample:BSTcontrol}` at the start of `\begin{document}`
    and set `\bibliography{bibs/ieee_ctl,bibs/reference}`.
- **The appendix**, if `manus/main.tex` has one, as the venue's own appendix
  mechanism. Venues differ on whether the appendix precedes or follows the
  references; follow the kit's example, and say in the report which order was used.

### What `stage.cls` owns

Every command below is defined by `stys/stage.cls` and by nothing else. Under a
venue class each one is either re-expressed through a native equivalent or dropped
— left as-is, it is an undefined control sequence and the copy does not compile.

| `stage.cls` command | Role | Becomes |
|---|---|---|
| `\shorttitle{...}` | Running header (pages 2+) | the venue's running-title macro (e.g., `\titlerunning`), or dropped when it has none |
| `\paperlogo[height]{file}` | Page-1 top-left logo | **dropped** (also suppressed under anonymity) — venue classes own header chrome |
| `\paperfooter{...}` | Page-1 bottom-left note | **dropped** (also suppressed under anonymity) — venue classes own the footer/notice |
| `\affiliation[key]{...}` | Title header | the venue's affiliation macro |
| `\contribution[mark]{...}` | Title header | the venue's equal-contribution / corresponding-author note, or a `\thanks` |
| `\keywords{...}` | Abstract block | the venue's keywords macro, or dropped when it has none |
| `\code` `\project` `\dataset` `\model` `\demo` `\video` `\blog` `\paper` `\slides` | Links row | a links line in the venue's own idiom, or dropped; redacted under anonymity |
| `\correspondence{...}`, `\email{...}` | Links row | the venue's corresponding-author note; dropped under anonymity |
| `\paperdate{...}` | Page-1 top-right date | dropped — venue classes date the proceedings themselves |
| `\papercolor{...}` *(options: `black`, `blue`, `green`, `slate`; legacy: `\paperstyle{...}`, `\papertheme{...}`)* | Link/citation accent (or legacy panel style/theme) | **dropped.** Drives `stage.cls`'s accent/panel look and has no venue equivalent |
| `\beginappendix` | Appendix divider | the venue's appendix mechanism (usually `\appendix`), with `\label{stage@appx}` |
| `\papertoc` *(optional `[compact\|main\|all]`; also unified via `\tableofcontents`)* | Dedicated standalone Contents page (`etoc`, full-width single-column even under `twocolumn`, advancing §1 to the next page) | **dropped** — `stage.sty` provides a silent no-op fallback (`\providecommand{\papertoc}[1][]{}`) so calls in `main.tex` or `secs/` compile untouched under venue classes without inserting a standalone TOC page or eating conference page limits |
| `\appendixtoc` | Borderless inline appendix Contents (`etoc`) | **dropped** — `stage.sty` also provides a silent no-op fallback so calls in `secs/` compile untouched under venue classes |
| `\metadata[label]{value}` | Links row | a links line, or dropped; redacted under anonymity |

Class options `toc`, `authoryear`, and `nobib` (`biblatex`) belong to `stage.cls` as well: `toc` (which auto-emits `\papertoc` after `\maketitle` to insert a dedicated standalone Contents page) is dropped under a venue class so it never eats conference page limits, and citation style and bibliography loading follow the official kit's class options and `.bst`.

### The abstract moves

The one relocation that is easy to miss and always breaks the build when missed.

`stage.cls` takes the abstract as a **preamble command**, `\abstract{...}`, so
`manus/main.tex` calls it before `\begin{document}` and `stage-outl-planner`'s
`\input{secs/00_abstract}` sits in the preamble too. Nearly every venue class wants
a **body environment**, `\begin{abstract}...\end{abstract}` after `\maketitle`.

So: extract the abstract text — from `\abstract{...}` in `manus/main.tex`, or from
whatever file the preamble `\input`s — and re-emit it through the venue's own
mechanism in the body. Do **not** `\input{secs/00_abstract}` into the generated
preamble: the venue class either does not define `\abstract` at all (compile error)
or defines an incompatible one (silently wrong output). The rest of `secs/` is
`\input` normally inside the body, unchanged.

### Anonymity

Not a separate mode — it follows what the run is already doing:

| `.env` `ANON` | The copy |
|---|---|
| `true` | anonymous: authors "Anonymous Author(s)", affiliations "Anonymous Institution", `\code`/`\project`/`\dataset`/`\model`/`\demo`/`\video`/`\blog`/`\paper`/`\slides` and bare `\metadata` URLs replaced with "Link redacted for review", `\correspondence`/`\email`/`\paperlogo`/`\paperfooter` dropped, `acknowledgments` and `contributions` blocks omitted/redacted, the kit's anonymity switch on |
| `false` | full metadata, the kit's final-copy switch on |

Step 1 of the main workflow has already matched `ANON` to the mode, so the copy
follows `ANON` alone; a `convert` run takes it as set, so set `ANON=false` before
converting for the camera-ready.

## 6. Build, iterate, count pages

Build the copy through the same entrypoint and the same engine as everything else:

```
bash execs/run.sh --main <copy>/main.tex
```

It compiles with the copy's own directory as the working directory and the copy's
`stys/` on TEXINPUTS, so a build that passes proves the copy is self-contained —
which is the point. Without `--outdir`, products land in `<copy>/.build/`, never in
`wkdrs/builds/`, so the manuscript build that `lint.sh --no-build` reuses is not
clobbered. A pack run adds `--outdir wkdrs/builds/<cycle>_<date>_check/`: its copy
is the package's source directory, and a `.build/` inside it would ship `.log` and
`.fls` files carrying absolute paths.

`--main` arrived with this feature, so a paper repository whose `execs/run.sh`
predates it would pass the flag to latexmk as an unknown option. Check once, before
building: `bash execs/run.sh --help` lists `--main` or it does not. When it does
not, stop — the copy is written and the build is the step that could not run — and
give the one-line fix: `bash execs/update.sh`, which syncs the entrypoint along with
the skill trees and the workflow docs. If a run of that leaves `--main` still absent,
this repository's `update.sh` predates self-syncing too — a current one installs its
own replacement, an older one cannot — so both entrypoints have to be copied from
upstream by hand, and saying so is the report. Never paper over it with a bare `latexmk`
line: §3.3 puts every build through the entrypoint so the engine comes from one
place, and a package built by a different command is not evidence that
`execs/run.sh` can build it.

On failure, fix `compat.sty` or the generated `main.tex` and rebuild. Never patch a
venue file (contract rule 3), and never drop content to make it compile — content
that cannot be mapped is reported, not deleted.

**The page count from this build is the one that counts.** `lint.sh` measures the
preprint build, which is a different document in a different class: useful as a
drafting proxy, not as the answer to whether the paper fits. Count it the way
`lint.sh` counts the preprint, reading the four page-boundary labels `compat.sty` and `main.tex`
record in this build's `main.aux` (`stage@appx`, `stage@bodyend`, `stage@refs@top`, `stage@refs`):
- Unless `venue.yml` has `references_in_limit: true`: if an appendix precedes or opens on the
  references page (`stage@appx` ≤ `stage@refs`, or `stage@appx` without `stage@refs`), count
  `stage@appx - 1` (minimum 1) content pages; else if `stage@bodyend < stage@refs`, count
  `stage@bodyend`; else if `stage@refs@top == stage@refs` and `stage@refs > 1`, count
  `stage@refs - 1`; else count `stage@refs` (reported with both content pages and total PDF pages).
- With `references_in_limit: true`: if `stage@appx > stage@refs`, count `stage@appx - 1` (minimum 1)
  content pages including references; otherwise count total PDF pages.
- With none of those labels — a venue bibliography that is not a `thebibliography` environment or
  a TeX kernel older than 2020-10-01 — the count is the PDF's total pages, and the report says so.
Compare this count against `page_limit_main`:

- **pack run, over the limit** — a hard block, routed to `stage-copy-editor`.
- **`convert` run, over the limit** — reported with the overflow, no gate.
- **`confirmed:` unset or `page_limit_main` blank in `venue.yml`** — report the
  count and say the limit is unconfirmed or blank. Neither binds anything
  (conventions §9c).

## 7. Report

Two places, and the split is the point: the chat reply is read once, the follow-up
list is read on the next run.

**`tasks/<cycle>_venue.md`** — every finding that needs a human, one `- [ ]` line
each with a stable `V<n>` id and the skill that owns the fix. Written by `convert`
only; a pack run reads it and puts its own findings in `SUBMISSION_<date>.md`
instead. Update it, never regenerate it: read the existing file first, keep every
checked item checked and do not re-raise it, append genuinely new findings with the
next free id, and check — with the reason, never delete — an item that no longer
applies. A conversion run for the twentieth time should produce an empty diff on a
list the user has already worked through.

**The chat reply**, verdict first, then:

- where the copy is and its page count against the limit, with the limit's
  confirmation state
- what was mapped: the class and options, the title-metadata macros used, the
  bibliography style, the anonymity switch, what `compat.sty` had to add
- what was **dropped**, one line each — `\papercolor`, `\paperdate`, `\paperlogo`,
  `\paperfooter`, `\shorttitle` (when the venue has no running-title macro), and
  anything else with no venue equivalent
- what needs a human: a venue rule the conversion does not automate, a package the
  kit does not provide that the content needs, anything that could not be mapped
  one-to-one, the appendix ordering choice

A checklist the kit expects inside the paper is one of those findings: a `V<n>`
item in `tasks/<cycle>_venue.md`, routed to `stage-outl-planner` for its appendix
row.

Never let a gap pass silently to make the report look clean. A conversion that
compiled by quietly dropping the keywords is a conversion that will surprise
someone at the portal.
