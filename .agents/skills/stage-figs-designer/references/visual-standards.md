# Visual Standards & Craft Contract

Visual craft counterpart to STAGE's human-writing contract (conventions §7). Load this reference when running `stage-figs-designer plan`, designing or revising any figure (`00_teaser`, `0x_*`, or `1x_*`), or evaluating visual quality before promoting a figure to `final`.

## 1. Precedence

Visual preferences never outrank factual integrity or venue rules. The binding order is:

1. **Conventions §9 (fabrication boundary)**: every plotted number traces to a fingerprinted `mates/` entry or becomes a `\todo{...}` in the caption — never plausible artwork, estimated curves, or invented examples.
2. **`notes/notation.md`**: symbols, terms, and abbreviations match the paper's canon verbatim.
3. **Venue rules & anonymity (`cycls/<cycle>/venue.yml` and `.env` `ANON=true`)**: confirmed page budgets, column geometry, and double-blind hygiene (zero author names, lab logos, institutional watermarks, or identifying URLs in artwork under `ANON=true`).
4. **`notes/style.md` `## Visual`**: the paper's locked palette, typefaces, display plan, and visual references below.

## 2. Visual Craft Contract (Every Display)

- **Visual quality is the first criterion.** Correct and tidy is necessary and not sufficient.
- **No disorder, conspicuous blank areas, or illegibility.** Every region earns its space; margins, alignment lines, and gaps stay uniform and intentional.
- **Finished in detail.** A figure never looks like default plotting-library output and never looks machine-generated. Lines, arrows, ticks, corner radii, and margins are finished individually and stay crisp at 3× zoom.
- **"Rich" means graphic and data content, never dense text.** Compact richness comes from layering, structure, and granular evidence (individual runs, models, seeds, layers, distributions, ranks) rather than accumulated sentences, oversized icons, or repeated identical boxes.
- **Multi-depth layered colour.** Every hue varies in depth across primary data (saturated dark tones carrying foreground weight), secondary/context data (muted mid-tones), and pale grounds (quiet containers and bands). Flat single-hue palettes and pale-only figures are rejected; every main figure combines at least two contrasting colour groups that belong together.
- **Live vector text only.** All words, labels, ticks, legends, callouts, and equations are live vector text at or above the figure type floor (`7pt` default in STAGE; never smaller than caption text) and survive `pdftotext -bbox` and `pdffonts` checks.
- **Horizontal labels & direct reading.** Axis labels, tick names, and group names run horizontally — transpose the chart rather than rotating or slanting labels. Place names directly beside marks or curves whenever space allows before falling back to legends or straight leaders.
- **Grayscale and accessibility survival.** Primary vs. secondary hierarchy and series identity survive grayscale print via luminance separation plus distinct shapes, line weights, or dash patterns.
- **Self-evident meaning and convincing examples.** A first-time reader grasps what every visual encoding represents without hunting through prose; qualitative examples come verbatim from fingerprinted `mates/` evidence (omissions marked with ellipses) and highlight the decisive change.

## 3. Anti-AI-Slop Prohibition List

Reject and revise any display exhibiting these habits:

- Separating labels or clauses with middle dots (`·`).
- Cartoonish, eye-catching, or oversized icons — and generic clipart clichés (robots, gears, magnifying glasses, clipboards, lightbulbs, sparkles). Icons, when used at all, are small, uniform in stroke weight, monochrome or muted, and strictly auxiliary.
- Panel letters followed by sentence-long titles (`(a) Our proposed end-to-end architecture that improves...`). Keep panel titles crisp noun phrases (`(a) Attention routing`).
- Oversized KPI callout numbers, giant display headers, or oversized circles/blocks representing little data.
- Default matplotlib blue (`#1f77b4`) / seaborn defaults or generic AI-purple/cyan card backgrounds.
- Plain Helvetica, Arial, TeX Gyre Heros, or system-default sans-serif typefaces inside figures. Choose distinct, refined typefaces (for example `Roboto Serif`, `Lexend` paired with `Avenir Heavy` or `Roboto Serif` headings, `Optima`, or `Times New Roman` with bold/italic hierarchy) and keep the same typeface pair across every figure in the paper.
- Vertical or slanted tick labels under columns.
- Dense unmotivated connecting lines, decorative gradients, drop shadows, or boxed frames around every element.
- Assembling many disconnected tiny panels when one integrated composition sharing axes, alignment lines, and legends can develop the single conclusion.

## 4. Tiered Rules by Display Kind

STAGE separates displays by filename key (`<nn>_<slug>`, conventions §10.6):

### Main-body hero & conceptual figures (`00_teaser`, `0x_*` overview/method)

- **`00_teaser` (Page-1 hero)**: placed in `manus/main.tex`'s `[htb]` slot right under `\maketitle` so it stays on page 1 in either single- or two-column layouts. Presents the work as a whole (problem, key mechanism, why it wins) — it may anticipate one headline result, but must not read as a plain results chart. Its caption in `manus/figs/00_teaser.tex` is author-owned (`\todo{...}` until the author writes it, conventions §8.5).
- **Method & overview figures (`0x_*`)**: flat structured layout with clear region separation, strict alignment, moderate concise text (phrases or short sentences, never text walls), refined typography, and multi-depth colour that establishes semantic colour ownership for the rest of the paper (e.g., which colour means "Ours" vs. key baselines).
- **Visual references**: hero/overview figures benefit from author-curated reference figures registered under `mates/manual/` (Section 6).

### Main-body experiment & data figures (`0x_*`)

- **Planned as one set (`stage-figs-designer plan`)**: choose all main-text chart forms together so **no two main-body figures repeat the same dominant chart form**, and the primary and backup forms offered for one figure are offered for no other.
- **One conclusion, no repeated results**: every part of the figure supports its one-sentence conclusion; do not merge unrelated populations or metrics into one canvas, and do not duplicate numbers already plotted in another main-body figure.
- **Most detailed existing `mates/` data**: go back from summary averages to granular existing measurements in `mates/` (individual models, datasets, layers, budgets, seeds, distributions). Selecting, grouping, sorting, counting, and binning existing values is permitted; inventing analyses or unobserved points is forbidden (§9a).
- **Drawn without reference figures**: do not bind experiment figures to reference screenshots that constrain chart originality; inherit the paper's typefaces and semantic palette from `notes/style.md` `## Visual` instead.
- **Space, span, and height**: mix single-column (`1col`) and double-column (`2col`) figures deliberately across the paper. Span both columns only when the content genuinely needs width; keep two-column figures compact in height without shrinking text below `min figure type`. Distribute visually strong figures across early and late pages, avoiding consecutive display-free spreads.
- **Redesign default forms**: a bare default bar chart or a few thin lines with dots is unfinished. Fit axis ranges closely to data (marking any truncated axis explicitly) and layer foreground vs. background marks by weight and depth.

### Main-body tables (`0x_*`)

- Tables use the manuscript's body typeface (never figure display fonts) and follow `stage-tabs-builder/references/table-design.md` (Banded style in main text with harmonious tints drawn from `notes/style.md` `## Visual` `### Palette`, horizontal rules only, zero vertical rules).

### Appendix figures & tables (`1x_*`)

- **Simple in every respect.** Appendix figures use the most direct clear chart form with the paper's locked typefaces and palette, without extra visual embellishment.
- Appendix tables use the Open `booktabs` style (no row fills, bold only where necessary; see `stage-tabs-builder/references/table-design.md`).
- Include only supporting evidence, diagnostics, or limitations that bear on a main-text statement; omit redundant side dumps.

## 5. Caption Discipline

Captions live in `manus/figs/<nn>_<slug>.tex` (and `manus/tabs/<nn>_<slug>.tex`):

- **Affirmative and self-contained**: state the finding and what a first-time reader needs to decode the visual encodings (marks, shading, error bars, direction arrows).
- **Zero disclaimers or justifications**: never apologize for sample size, space constraints, or visual choices inside a caption.
- **Concise**: captions consume page budget; do not repeat experimental procedures or full prose paragraphs already stated in `manus/secs/`.
- **STAGE formatting and provenance**: write one sentence per line (conventions §3.7), use `manus/stys/stage.sty` cross-reference macros (`\figref`, `\tabref`, `\eqnref`, `\algref`), head every numeric or comparative caption sentence with its own `% src: mates/<...>#<anchor>` line (or `\todo{...}`, conventions §9a), and keep `00` figure captions (including `00_teaser`) as author-owned (`\todo{...}` until written by the author, conventions §8.5).

## 6. Reference Pool (`mates/manual/`)

STAGE ships zero bundled reference images or font binaries. When the author selects published figures whose craft, layout, or typography should anchor `00_teaser` or hero figures:

1. Place each reference image under `mates/manual/` (for example `mates/manual/visual-refs/<name>.png`) and register it through `stage-evid-curator register <path>` so it carries a clean manifest record.
2. Catalog it in `notes/style.md` under `## Visual` → `### Visual references` with its typefaces, specific strengths, and explicit `Adapt / Avoid` notes (for instance: "adopt layered card hierarchy; keep icons smaller and plainer").
3. Learn craft level and technique from references — never copy a reference's composition verbatim.
4. For custom `.ttf`/`.otf` typefaces, store them in a user-owned local folder pointed to by `.env` `FIG_FONTS_DIR=` (or pass `--fonts <dir>` to `fig_render.pl`, or place per-figure fonts inside `manus/figs/srcs/<nn>_<slug>/`). Never create `manus/figs/srcs/fonts/` because `execs/scpts/lint.sh` enforces `<nn>_<slug>` on every entry directly inside `manus/figs/srcs/`.

## 7. Schema for `notes/style.md` `## Visual`

`notes/style.md` is co-owned at the section level (conventions §8.11): `stage-copy-editor` owns the prose sections (`## Dials`, `## Prefer / Avoid`, `## Never`, `## Samples`) and preserves `## Visual` untouched; `stage-figs-designer` owns `## Visual` (and may lazily initialize `notes/style.md` with frontmatter plus `## Visual` when the file does not exist yet) and preserves every prose section untouched. `stage-tabs-builder`, `stage-pstr-builder`, and `stage-subm-packer` read `## Visual` without editing it.

Write `## Visual` using this exact four-subsection schema so deterministic helpers (`audit_figs.pl`, `fig_check.pl`) and downstream skills can read slot widths, type floor, table style, and palette cleanly:

```markdown
## Visual

### Visual dials
| Dial | Setting | Notes |
|---|---|---|
| figure typefaces | Roboto Serif + Lexend | headings / body |
| min figure type | 7pt | venue floor overrides if stricter |
| target slot widths | 1col=234.88pt, 2col=487.82pt | measured via fig_render.pl measure |
| table style (main) | banded | harmonious tints from Palette below |
| table style (appendix) | open | clean booktabs, no row shading |
| grayscale safe | required | distinct luminance + markers/dashes |

### Palette
| Role / Entity | Hex | Depth / Usage |
|---|---|---|
| Ours (primary) | #1f5561 | deep primary data & emphasis |
| Baseline A | #c85a32 | contrasting secondary series |
| Neutral / Context | #5a5a5a | intervals, rules, muted context |
| Ground tint | #f3f6f7 | quiet panel/header ground |
| Gradient (5-step) | #edf4f6 -> #9dc3cc -> #4f8c9b -> #1f5561 -> #12333b | OKLab continuous ramp |

### Display plan
| ID | Conclusion (one sentence) | Primary form | Backup form | Span / Width | Tier |
|---|---|---|---|---|---|
| F1 | Our framework unifies X and Y to achieve Z without extra supervision | layered architecture + mini-result inset | before/after pipeline contrast | 2col (487.82pt) | hero (`00_teaser`) |
| F2 | Accuracy scales smoothly with budget while baselines saturate early | curves with shaded confidence bands | rank-ordered slopegraph | 1col (234.88pt) | main (`0x`) |

### Visual references
| Path (mates/manual/...) | Typefaces | Strengths | Adapt / Avoid |
|---|---|---|---|
| mates/manual/visual-refs/ref-hero.png | Roboto Serif | crisp visual hierarchy, layered depth | keep icons smaller and plainer |
```
