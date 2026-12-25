# Table Design & Visual Verification Reference

Design, LaTeX craft, and preview reference for `stage-tabs-builder`. Load on demand when designing a new table or restyling an existing one under `manus/tabs/<nn>_<slug>.tex`.

Evidence provenance always wins over visual polish: every data cell still traces to a fingerprinted `mates/` entry via its per-row `% src:` comment or becomes `\todo{...}` (conventions §9a), and restyling **never** alters a single number.

## 1. Visual Craft Rules for Tables

- **Body typeface only.** Tables use the manuscript's body typeface — never introduce figure display fonts. Use bold, italic, and small capitals for hierarchy, keeping the type size uniform across the table.
- **Horizontal rules only.** Never use vertical rules (`|`) and never box individual cells. Top and bottom rules are heavier (`\toprule`, `\bottomrule`), inner dividers thinner (`\midrule`, `\cmidrule`).
- **Clear comparison structure.** Place directly compared numbers adjacent to one another; separate summary/average/Ours rows cleanly; align numeric columns with uniform decimal places per metric and place units in the column header.
- **Best & second-best markers are claims.** Bold the best result (and underline the second-best only when helpful) **only** where cited `mates/` evidence backs the comparison and a `notes/claims.md` row covers it — never over a column containing `\todo{...}` (Principle 4).
- **Fit layout width structurally.** Never shrink an over-wide table with `\resizebox` or `\scalebox`. Tighten wording, stack multi-line headers (never hyphenating header words), drop repeated words down a column, adjust `\tablestyle{sep}{stretch}`, or split/transpose the table.
- **Prohibited**: middle-dot (`·`) separators, icons, decorative gradients, rounded frames, drop shadows, dark solid backgrounds, competing vivid colours, or paragraph explanations inside cells.

## 2. Two Styles: Banded (`0x_*` Main Body) vs. Open (`1x_*` Appendix)

Read `notes/style.md` `## Visual` (`table style (main)`, `table style (appendix)`, and `### Palette`) when present; fall back to `manus/stys/stage.sty` `Light*` tints (`LightGray`, `LightBlue`, `LightCyan`, `LightGreen`, etc.) when no `## Visual` palette exists.

### Main-body Banded style (`0x_*`, default for main text)

A main-text table should look intentionally designed and belong visually to the paper's figures: a tinted header, subtle alternating row bands, and a distinct tinted summary/Ours row.

1. **Zero rule padding locally inside the float via `\bandedtable`.** Call `\bandedtable` from `stage.sty` inside the `table` environment (which locally zeroes `\aboverulesep`/`\belowrulesep` and sets balanced row height — never zero rule padding globally in `main.tex`), and **omit `@{}` flush edges** on the column spec — otherwise `\rowcolor` bands overhang the rules or leave ragged white slits beside `\toprule`/`\midrule`/`\bottomrule`.
2. **Explicit vertical struts in plain value cells via `\topstrut` / `\botstrut`.** With zeroed rule separation, add `\topstrut` (`\rule{0pt}{1.12em}`) on rows directly below a rule (header and first row of a group) and `\botstrut` (`\rule[-0.42em]{0pt}{0pt}`) on rows directly above a rule (header and last row of a group). Place struts inside a **plain value cell** (never inside `\multicolumn`, where LaTeX skips them, and never inside an `m{...}` column, where they shift the row baseline!).
3. **Alternating bands restart cleanly per group.** Restart band alternation under each group heading; rows forming a single logical entry share one band. Keep the palette restrained (one quiet ground tint + one accent highlight from `notes/style.md` `## Visual`, or `stage.sty` `Light*` colours so the table compiles cleanly after any venue swap).

```tex
\begin{table}[t]
\tablestyle{4.5pt}{1.08}
\bandedtable
\caption{Main benchmark comparison on Dataset~X.
% src: mates/proj/wkdrs/results/results.md#tab-main
Our method achieves 54.6 mIoU, outperforming Baseline~A by +1.3 points at identical resolution.}
\label{tab:main-results}
\begin{tabular}{lccc}
\toprule
\rowcolor{LightBlue}
\textbf{Method} & \topstrut\textbf{mIoU} ($\uparrow$) & \textbf{F1} ($\uparrow$) & \textbf{Latency (ms)} ($\downarrow$)\botstrut \\
\midrule
Baseline A~\cite{2024_BaseA_Smith} & \topstrut 53.3 & 68.1 & 14.2 \\  % src: mates/proj/wkdrs/results/results.md#tab-main
\rowcolor{LightGray}
Baseline B~\cite{2024_BaseB_Lee} & 52.7 & 67.4 & 15.8 \\  % src: mates/proj/wkdrs/results/results.md#tab-main
\midrule
\rowcolor{LightCyan}
\textbf{Ours} & \topstrut\textbf{54.6} & \textbf{69.4} & \textbf{13.9}\botstrut \\  % src: mates/proj/wkdrs/results/results.md#tab-main
\bottomrule
\end{tabular}
\end{table}
```

> Note: Keep each data row and its trailing `% src: mates/<...>#<anchor>` comment on **one source line**, and place `\rowcolor{...}` on the line immediately preceding that data row so every data row stays cleanly greppable. If using custom hex colours from `notes/style.md` `## Visual` rather than `stage.sty`'s `Light*` palette, define them locally inside the `table` float via `\definecolor{TabHead}{HTML}{...}` so the table stays portable across venue conversions.

### Appendix Open style (`1x_*`, or plain monochrome when requested)

Keep appendix tables simple, unshaded, and crisp:

- Pure `booktabs` (`\toprule`, `\midrule`, `\bottomrule`) with `@{}` flush edges (`\begin{tabular}{@{}lccc@{}}`).
- Group headings: `\addlinespace[3pt]`, then `\multicolumn{n}{@{}l@{}}{\textbf{Group Name}} \\`, followed by `\cmidrule(l{0pt}r{0pt}){1-n}`.
- No background row colours; bold only where necessary.

## 3. In-Cell Micro-Visuals (Optional, Main Text)

Where a slim visual makes magnitude or ranking readable at a glance, add micro-visuals that **accompany** the numeric values (never replacing them) and stay on the same data-row line as the row's `% src:` comment:

- **Proportional inline bar** (in an `l` column, common full width `L` across all rows, scale stated in header, e.g., `0–100%`):
  ```tex
  \textcolor{TabBar}{\rule{22.4pt}{4.2pt}}\textcolor{LightGray}{\rule{17.6pt}{4.2pt}}~56.0
  ```
- **Legend / method colour chip** (tied to the paper's `## Visual` `### Palette`, `0.55em × 3pt` so it reads as a colour swatch rather than a list dash):
  ```tex
  \textcolor{TabPrimary}{\rule[0.15ex]{0.55em}{3pt}}~Ours
  ```

## 4. LaTeX Table Pitfall Checklist

Verify every table against these common LaTeX failure modes before shipping:

1. **`\multicolumn{1}{c}{...}` widening**: a centered single-column `\multicolumn` header wider than its `p{...}` column silently widens that column and squeezes `tabularx` `X`/`Y` columns — inspect stacked headers in the rendered PDF.
2. **Strut placement**: never put `\rule` struts inside `\multicolumn` (ignored) or inside `m{...}` columns (shifts vertical baseline); always place them in the first plain value cell.
3. **Negative `\multirow`**: `\multirow[t]{-n}` centers over preceding rows; note that placing a three-line block across two rows triggers a harmless overfull vbox warning.
4. **TikZ cell marks**: if drawing custom inline marks in a cell, use filled shapes without strokes (TikZ bounding boxes omit stroke width and clip edges).
5. **Colour chips vs. dashes**: a narrow bar before a row name reads like an en-dash bullet — use `0.55em × 3pt` chips.
6. **Float placement `[p]`**: `[p]` can isolate a table onto a dedicated float page and cost page budget; prefer `[t]` or `[tb]`. When moving a float in running text, preserve the paragraph blank line.
7. **Zero silent value drift**: when restyling an existing table, compare every emitted cell value against its re-read `mates/` anchor before committing (Step 5.1).

## 5. Standalone Tight-Cropped & On-Page Visual Preview

Inspect table alignment, band edges, struts, overfull boxes, and visual balance before running the full manuscript lint:

```bash
# Tight-cropped standalone PDF + 3x PNG at exact column/text width (ephemeral under wkdrs/):
perl .agents/skills/stage-figs-designer/scripts/fig_render.pl table \
  manus/tabs/<nn>_<slug>.tex \
  wkdrs/builds/tabs/<nn>_<slug>.pdf \
  --width <W> [--main manus/main.tex] [--scale 3]

# Optional compiled page preview inside a non-destructive temp copy of manus/:
perl .agents/skills/stage-figs-designer/scripts/fig_render.pl onpage \
  manus/tabs/<nn>_<slug>.tex \
  wkdrs/builds/tabs/<nn>_<slug>_page.png \
  --label tab:<slug>
```

`<W>` is the measured `1col` or `2col` width from `notes/style.md` `## Visual` (or `fig_render.pl measure`). Inspect `wkdrs/builds/tabs/<nn>_<slug>.png` at 3× zoom for clipped rules, white gaps beside `\rowcolor`, misaligned decimals, or crowded stacked headers. If `pdftoppm` or `latexmk` is unavailable, report a degraded preview (conventions §3.5) and continue with Step 5.2.
