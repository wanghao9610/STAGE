# Multi-Candidate Figure Studio Workflow (`explore` / `refine` / `proof`)

Opt-in iterative studio workflow for `stage-figs-designer`. Single-pass direct authoring remains the default for routine figures; use these modes explicitly when crafting high-stakes figures (`00_teaser`, flagship method overviews, complex main-body plots) or when the author wants side-by-side design exploration, structured refinement, or cold-context blind proofing.

All studio work is staged inside gitignored **`wkdrs/figs_studio/<nn>_<slug>/`** and is **never committed**. Only the author's picked candidate is promoted into tracked `manus/figs/srcs/` and `manus/figs/<nn>_<slug>.tex`.

## 1. Studio Directory Layout

```text
wkdrs/figs_studio/<nn>_<slug>/
├── brief.md          # Slot width/height, ## Visual excerpt, fingerprinted mates/ list, scoped text
├── author.md         # Verbatim author remarks (dated, tied to candidate #) — never turned into global rules
├── given/            # Optional screenshots/sketches provided by the author
├── 1/                # Candidate 1 workspace (disjoint writer ownership)
│   ├── source.html   # (or source.py / source.tex)
│   ├── picture.pdf   # 1-page vector render
│   ├── picture.png   # 3x PNG preview
│   ├── caption.tex   # Draft caption prose (1 sentence/line + % src:; \todo for 00 figures)
│   ├── note.md       # <= 5 lines: what the figure shows & how it is drawn
│   └── states/       # Per-turn snapshots (states/1/, states/2/, ...) for lossless rollback
├── 2/ ... 4/         # Additional candidates
├── sheet.png         # Neutral contact sheet assembled by fig_render.pl grid
└── before-after.png  # Side-by-side comparison after refine or proof fixes
```

## 2. Author-Feedback Discipline

- **The author alone judges visual quality.** Present candidates neutrally with one factual sentence per candidate taken from `note.md`. Never recommend a winner, never declare one candidate "best", and never steer the author's choice.
- **Praise is relative.** "Looks good" is not acceptance — promote only when the author explicitly picks a candidate, and mark `Status: final` only after all deterministic build/lint/`fig_check.pl` gates pass.
- **Record verbatim in `author.md`.** Append the author's exact feedback with date (`date +%Y-%m-%d`) and candidate number. Never distort an aesthetic comment on one figure into a rigid global rule, numeric cap, or mechanical checklist.
- **Respect direction lock.** Once the author likes a candidate's direction, refine that candidate rather than starting unrelated redesigns — unless they explicitly ask for a fresh direction or reject the plan's chart form/content.

## 3. Mode 1: `explore FIGURE` (Parallel Multi-Candidate Exploration)

Recommended for `00_teaser` and hero `0x_*` figures.

1. **Prepare `brief.md`.** Gather:
   - Target width/height (`1col` or `2col` from `notes/style.md` `## Visual` or `fig_render.pl measure`).
   - Relevant `notes/style.md` `## Visual` palette, typefaces, and `### Display plan` row.
   - Fingerprinted `mates/` files (after running `bash execs/scpts/import.sh --diff` for data figures) with their exact `sha256:` values from `mates/MANIFEST.md`.
   - Scoped manuscript prose with any old float for this figure stripped (`00_teaser` reads main body `manus/secs/0*.tex` only, excluding appendix `1*.tex`).
2. **Fan out 2–4 isolated candidates (conventions §6).** Dispatch 2–4 `Task` subagents with no `subagent_type` set (Cursor publishes no built-in type that writes files) in one turn (or run sequentially locally if delegation is unavailable, noting local fallback in the digest), giving each delegate **exclusive write ownership** of `wkdrs/figs_studio/<nn>_<slug>/<n>/` alone:
   - **Hero / `00_teaser` (`4` candidates recommended)**: assign each candidate a distinct primary reference from `notes/style.md` `### Visual references` (when multiple references are registered in `mates/manual/`), instructing it to learn craft level and technique without copying composition.
   - **Experiment / data figures (`2` candidates default, `4` if requested)**: assign Candidate 1 the **Primary form** and Candidate 2 the **Backup form** from `notes/style.md` `### Display plan` — and supply **zero visual reference screenshots** so data designs remain original and tailored to the evidence.
   - Every candidate enforces `references/visual-standards.md`, `references/html-svg-pipeline.md` (or `references/plot-kit.md`), and conventions §9a (every plotted value traces to `mates/` or stays omitted + `\todo{...}` in `caption.tex`).
3. **Render and build neutral contact sheet.** For each candidate `<n>`, render `picture.pdf` + 3× `picture.png` via `fig_render.pl` and verify basic print health via `fig_check.pl` (sending back any candidate that failed to render or overflowed its page). Then assemble `sheet.png` in one Shell call:
   ```bash
   perl .agents/skills/stage-figs-designer/scripts/fig_render.pl grid \
     wkdrs/figs_studio/<nn>_<slug>/sheet.png \
     1=wkdrs/figs_studio/<nn>_<slug>/1/picture.png \
     2=wkdrs/figs_studio/<nn>_<slug>/2/picture.png \
     [3=... 4=...] --per-row 2
   ```
4. **Show neutrally and ask.** Present `sheet.png` (and individual PNG paths) with one neutral summary sentence per candidate, and ask via AskQuestion which candidate to refine, promote, or rethink — zero recommendation bias. Record the reply in `author.md`.

## 4. Mode 2: `refine FIGURE` (Snapshot-Backed Refinement)

Before every edit to candidate `<n>`, snapshot `source.*`, `picture.pdf`, `picture.png`, and `caption.tex` into `wkdrs/figs_studio/<nn>_<slug>/<n>/states/<turn>/` (incrementing `<turn>`). To roll back to an earlier turn `<k>`, copy `states/<k>/` back as the active state before applying the next edit.

Choose one of four structured refinement sub-patterns based on the author's request:

1. **Targeted edit (default).** Append the author's exact words to `author.md` (saving any reference image under `given/`). Apply strictly what the author asked for and leave everything else unchanged. Re-render via `fig_render.pl`, run `fig_check.pl`, and assemble `before-after.png`:
   ```bash
   perl .agents/skills/stage-figs-designer/scripts/fig_render.pl grid \
     wkdrs/figs_studio/<nn>_<slug>/before-after.png \
     Before=wkdrs/figs_studio/<nn>_<slug>/<n>/states/<prev>/picture.png \
     After=wkdrs/figs_studio/<nn>_<slug>/<n>/picture.png --per-row 2
   ```
2. **3-way parallel elevation ("make this picked direction stronger overall").** Copy candidate `<n>` into 3 sibling folders (`<n>-colour/`, `<n>-layers/`, `<n>-density/`) and dispatch 3 `Task` subagents with no `subagent_type` set (Cursor publishes no built-in type that writes files) in parallel, each keeping the chosen content and core layout while elevating one distinct dimension:
   - **Colour & contrast**: deeper figure-ground separation, richer tonal gradation, stronger visual hierarchy.
   - **Layers & structure**: tighter alignment grid, cleaner grouping, refined visual flow and breathing room.
   - **Density & detail**: richer granular data/structure, sharper callouts, zero wasted whitespace without adding text walls.
   Assemble a neutral comparison grid via `fig_render.pl grid` and show all options without steering.
3. **4-way `--colours` re-skin (colours rejected, layout kept).** Dispatch 4 `Task` subagents with no `subagent_type` set (Cursor publishes no built-in type that writes files) in parallel from candidate `<n>`, each designing a genuinely distinct harmonious palette (grounds, headers, primary data, accents, text together) while preserving content, layout, typography, and any semantic entity-colour ownership already locked by `00_teaser` (never swapping Entity A's and Entity B's colours). Assemble a 2×2 grid via `fig_render.pl grid`.
4. **`propose` (critique without drawing).** Inspect the active candidate region by region and propose **at most 6 concrete refinements** for the author to pick from — each naming `(1) place, (2) present state, (3) proposed replacement`. Draw nothing until the author selects which refinements to apply.

If the author remains dissatisfied after a full refinement round because of **what** the figure shows, its chart form, or its column span, stop polishing and revise `notes/style.md` `### Display plan` via `stage-figs-designer plan` before drawing anew.

## 5. Mode 3: `proof FIGURE` (Cold-Context Blind Review + Deterministic Gate)

Run once on the author's picked candidate before promoting it into `manus/figs/srcs/`.

1. **Parallel blind check + script gate.** Run both in parallel:
   - **Cold-context blind delegate (read-only, zero drafting chat history)**: hand it ONLY the 3× `picture.png`, `caption.tex`, scoped manuscript text, `notes/notation.md`, and cited `mates/` files. Instruct it to report **factual and technical faults only** in two categories — (1) *Against the paper & `mates/`*: any value, arrow direction, ordering, symbol, name, or highlight contradicting the text or evidence; (2) *On the sheet*: illegible, overlapping, or clipped text, duplicate names for one concept, or misaligned headings — stating place, what stands there, and the exact quoted evidence. Forbid taste, colour, redesign, or addition proposals (write `none` if clean).
   - **Deterministic `fig_check.pl` gate**: run `fig_check.pl` on `picture.pdf` with `--width`, `--floor`, and `--sources <cited_mates...> caption.tex` (or `--no-strays` for pure conceptual diagrams with zero `mates/` series).
2. **Minimal surgical correction.** Verify every reported fault against `mates/` and the manuscript. Fix only confirmed faults with the smallest possible change — preserve sheet width/height and add no unasked elements.
3. **Re-verify and show `before-after.png`.** Re-run `fig_render.pl` and `fig_check.pl` (must exit `0` with zero hard errors). Whenever `picture.pdf` changed, generate `before-after.png` via `fig_render.pl grid` and show it to the author alongside a one-line per-fault summary.

## 6. Promotion ("Install") into Tracked Manuscript

Promote ONLY after the author explicitly picks a candidate (and preferably after `proof` exits clean):

1. **Copy tracked source & vector PDF only.** Copy the picked candidate's editable source (`source.html` → `manus/figs/srcs/<nn>_<slug>.html`, or `.py`/`.tex`), optional `.assets/` and `.sources.md`, and final 1-page vector `picture.pdf` → `manus/figs/srcs/<nn>_<slug>.pdf`. Never copy `wkdrs/figs_studio/` scratch folders, `sheet.png`, `states/`, or `author.md` into `manus/`.
2. **Write fresh `.render.yml`.** Compute exact `source_sha256` and `output_sha256` on the promoted files in `manus/figs/srcs/` (or re-run `fig_render.pl html ... --no-png --render-yml ...`) so `audit_figs.pl` verifies 100% hash equality.
3. **Emit `manus/figs/<nn>_<slug>.tex` & update ledgers.** Follow `SKILL.md` Steps 4.2–4.4 and Step 6 (`manus/figs/<nn>_<slug>.tex` with `% src:` caption lines, `notes/claims.md`, `notes/outline.md`, optional `fig_render.pl onpage` preview, and `bash execs/run.sh && bash execs/scpts/lint.sh --no-build`).
4. **Prose handover without mutating `manus/secs/`.** If the promoted figure changes panel lettering, metrics, or descriptions referenced by existing prose in `manus/secs/`, **never edit `manus/secs/` from `stage-figs-designer`**. Instead, append one `- [ ]` checkbox per affected sentence to `tasks/figs_handover.md` (frontmatter `updated:`, `model_id:`, `model_trail:` per conventions §8), naming `manus/secs/<nn>_<slug>.tex:<line>`, the mismatch, and routing it to `stage-sect-drafter <nn>` (or `stage-copy-editor <nn>` for wording-only alignment). Stage `tasks/figs_handover.md` in this run's single commit (§1).
