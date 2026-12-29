# Portable HTML/SVG Figure Pipeline

Cross-harness authoring and rendering workflow for conceptual figures, teasers (`00_teaser`), method architectures, qualitative comparisons, and hybrid vector compositions. Works identically across all nine STAGE harnesses using zero Python, zero CPAN modules, and core Perl 5 (`fig_render.pl` + `fig_check.pl`) plus headless Chrome/Chromium and Poppler.

Load this reference alongside `references/visual-standards.md` whenever building or revising an HTML/SVG figure under `manus/figs/srcs/<nn>_<slug>.html`.

## 1. When to Use HTML/SVG vs. Other Sources

- **HTML/SVG (`.html`, default portable path for conceptual & composite figures)**: teasers (`00_teaser`), architecture/pipeline schematics, qualitative example comparisons, multi-panel conceptual layouts, annotated diagram + SVG chart hybrids.
- **Python Matplotlib (`.py`, `references/plot-kit.md`)**: dense statistical data plots directly reading large CSV/JSON/TSV `mates/` files.
- **TikZ (`.tex`) / Draw.io (`.drawio`)**: existing legacy sources or compact inline mathematical schematics.
- **Optional local PPTX (`references/pptx-pipeline.md`)**: only when Step 0 detects the local PPTX composer and the author wants editable slide output (or when revising an existing `.pptx` on disk).
- **Cross-harness PPTX export & takeover (`references/pptx-bridge.md`)**: export any `.html` figure to an editable 1:1 companion `.pptx` or 16:9 presentation slide (`stage-figs-designer pptx <FIGURE>`) via `fig_pptx.pl`, and optionally promote hand-edited slides back to primary `Source` (`stage-figs-designer adopt-pptx <FIGURE>`) while keeping the `.html` file as a read-only reference.

## 2. Authoring Contract (`manus/figs/srcs/<nn>_<slug>.html`)

1. **Exact slot dimensions in TeX points.** Measure the target width once via:
   ```bash
   perl .agents/skills/stage-figs-designer/scripts/fig_render.pl measure \
     [--template cycls/<cycle>/template] [--main manus/main.tex]
   ```
   Lock the HTML page box to the exact target slot width `<W>` (either `1col` or `2col` from `notes/style.md` `## Visual`) and a compact height `<H>` so LaTeX includes the PDF at `width=\linewidth` with zero unintended scaling:
   ```html
   <!doctype html>
   <html lang="en">
   <head>
     <meta charset="utf-8">
     <style>
       @page { size: 487.82pt 196pt; margin: 0; }
       * { box-sizing: border-box; }
       html, body {
         width: 487.82pt;
         height: 196pt;
         margin: 0;
         padding: 0;
         overflow: hidden;
         background: #ffffff;
         -webkit-print-color-adjust: exact;
         print-color-adjust: exact;
         font-family: "Lexend", "Optima", serif;
         font-size: 7.5pt;
         color: #1a1a1a;
       }
     </style>
   </head>
   <body>
     <!-- src: mates/proj/wkdrs/results/results.md#tab-main sha256: <64-hex> -->
     ...
   </body>
   </html>
   ```
2. **Live vector text only.** Every word, axis tick, metric, arrow label, equation, and legend stays live HTML or inline `<svg><text>` at `>= min figure type` (default `7pt`). Never rasterize text, never convert text to `<path>` outlines, and avoid `transform: scale(...)` that pushes effective font size below the floor.
3. **Typography & custom fonts (zero bundled binaries).** `fig_render.pl html` parses SFNT `name`, `OS/2`, and `post` tables in pure Perl and injects `@font-face` rules automatically into a temporary sibling file (cleaned up immediately after Chrome prints, preserving relative `<img>` URLs). Supply custom `.ttf`/`.otf` files via:
   - `.env` `FIG_FONTS_DIR=/path/to/fonts`,
   - `--fonts /path/to/fonts` (repeatable), or
   - a per-figure multi-file directory `manus/figs/srcs/<nn>_<slug>/` (which matches `<nn>_<slug>`).
   **Never** create `manus/figs/srcs/fonts/` — `execs/scpts/lint.sh` enforces `<nn>_<slug>` on every entry directly inside `manus/figs/srcs/`.
4. **Apply `references/visual-standards.md`.** Use CSS Grid/Flexbox for strict alignment, inline `<svg>` for crisp connectors, curves, and marks, multi-depth colour from `notes/style.md` `## Visual` `### Palette`, zero middle-dot (`·`) separators, zero plain Helvetica/Arial/TeX Gyre Heros, and zero AI-slop icon clichés.

## 3. Evidence Provenance & Optional Illustrative Rasters

1. **Inline `<!-- src: ... -->` comments (§9a).** Every data series, quoted qualitative example, or plotted value in `manus/figs/srcs/<nn>_<slug>.html` carries its own HTML comment with the current `sha256:` copied verbatim from `mates/MANIFEST.md` as read this run:
   ```html
   <!-- src: mates/<slug>/path/to/file#anchor sha256: <64-hex> -->
   ```
   Keep one `mates/` anchor per comment line when recording `sha256:` so `audit_figs.pl` verifies every fingerprint cleanly. Any value missing from fingerprinted `mates/` evidence is omitted from the artwork and written as `\todo{...}` in `manus/figs/<nn>_<slug>.tex`.
2. **Optional companion `.sources.md`.** Create `manus/figs/srcs/<nn>_<slug>.sources.md` when the figure embeds illustrative spot rasters (below) or benefits from an element-to-anchor table beside the HTML source.
3. **Optional illustrative spot rasters (`role: illustrative-only`).** When an image-generation tool is available in the active harness and a conceptual figure genuinely gains from a small organic object, environment, or scientific texture that would look crude as vector shapes:
   - **Never evidence**: never generate charts, plots, qualitative model outputs, dataset samples, paper facsimiles, logos, labels, or numbers.
   - **Prompt rules**: plain white background, clear silhouette, **zero baked-in text, labels, numbers, logos, or watermarks**. Under `ANON=true`, prompts omit the paper title, author names, affiliations, repository paths, unreleased metrics, and verbatim manuscript sentences; if an asset cannot be prompted cleanly under `ANON=true`, draw it natively in SVG instead.
   - **Storage & logging**: inspect the generated raster before keeping it; save accepted files under `manus/figs/srcs/<nn>_<slug>.assets/<name>.png`, embed via relative `<img src="<nn>_<slug>.assets/<name>.png">` with all annotations, arrows, and text overlaid as live HTML/SVG, and log the exact prompt, intended crop, and `role: illustrative-only` in `manus/figs/srcs/<nn>_<slug>.sources.md`.

## 4. Render, Inspect, and Gate (`fig_render.pl` & `fig_check.pl`)

1. **Draft render + 3× PNG visual inspection.** Render into `wkdrs/builds/figs/` during iteration so ephemeral `.png` previews never pollute `manus/figs/srcs/`:
   ```bash
   perl .agents/skills/stage-figs-designer/scripts/fig_render.pl html \
     manus/figs/srcs/<nn>_<slug>.html \
     wkdrs/builds/figs/<nn>_<slug>.pdf \
     [--fonts DIR] --scale 3
   ```
   This emits `wkdrs/builds/figs/<nn>_<slug>.pdf` (one-page vector PDF via headless Chrome; respects `CHROME=` in `.env` or `$CHROME`) and `wkdrs/builds/figs/<nn>_<slug>.png` at 216 DPI (`3×` print size via `pdftoppm`). Inspect the whole 3× PNG and check dense regions closely against `references/visual-standards.md` and `notes/notation.md`.
2. **Promote final vector PDF + `.render.yml`.** Once the figure is visually clean, render directly to `manus/figs/srcs/<nn>_<slug>.pdf` with `--no-png` (so no stray `.png` sits in `manus/figs/srcs/`) and `--render-yml` so exact SHA-256 provenance is recorded:
   ```bash
   perl .agents/skills/stage-figs-designer/scripts/fig_render.pl html \
     manus/figs/srcs/<nn>_<slug>.html \
     manus/figs/srcs/<nn>_<slug>.pdf \
     --no-png --render-yml manus/figs/srcs/<nn>_<slug>.render.yml
   ```
   `.render.yml` records `source_sha256`, `output_sha256`, `renderer: chrome-headless`, and the real `rendered` date (`YYYY-MM-DD`). If Chrome/Chromium is absent, report a degraded check (conventions §3.5), commit the `.html` source, print the exact render command for the user, and keep `Status` short of `final`.
3. **Run the graded `fig_check.pl` gate.**
   ```bash
   # Data-bearing figure (enables stray-number audit against cited mates/ files + figure .tex):
   perl .agents/skills/stage-figs-designer/scripts/fig_check.pl \
     manus/figs/srcs/<nn>_<slug>.pdf \
     --width <W> --floor <FLOOR> \
     --sources <cited_mates_files...> manus/figs/<nn>_<slug>.tex

   # Pure conceptual diagram (no mates/ numerical series):
   perl .agents/skills/stage-figs-designer/scripts/fig_check.pl \
     manus/figs/srcs/<nn>_<slug>.pdf \
     --width <W> --floor <FLOOR> --no-strays
   ```
   - **Hard blockers (exit `2`, block `Status: final` and submission)**: `[pdf-page-count]` (Pages ≠ 1), `[pdf-width-severe]` (> 25% width mismatch), `[pdf-font-unembedded]`, `[pdf-font-type3]`, `[pdf-type-tiny]` (`< floor - 1.5pt`), `[pdf-text-clipped]`, `[pdf-text-overlap]` (non-adjacent non-halo text boxes overlapping `> 0.8 pt²`), and `[stray-number]` (printed decimals or numbers `>= 20` absent from `--sources` even allowing rounding and `×100` percentage scaling).
   - **Warnings (exit `0`, review and fix when feasible)**: `[pdf-width-drift]` (`> 2.0pt`), `[pdf-type-small]` (`[floor - 1.5, floor - 0.1) pt`), `[pdf-text-crowded]` (`0.3–0.8 pt²`).
   - **Degraded (exit `0` with explicit note)**: when `pdfinfo`, `pdffonts`, or `pdftotext` is absent on the host (conventions §3.5).
4. **Optional on-page preview.** Check how the figure sits inside the compiled manuscript without touching `manus/`:
   ```bash
   perl .agents/skills/stage-figs-designer/scripts/fig_render.pl onpage \
     manus/figs/srcs/<nn>_<slug>.pdf \
     wkdrs/builds/figs/<nn>_<slug>_page.png \
     --label fig:<slug>
   ```

## 5. Coexistence & Packaging Hygiene

- **Coexistence with `references/pptx-pipeline.md` and `references/pptx-bridge.md`**: HTML/SVG is the portable default across all harnesses; `references/pptx-pipeline.md` remains intact for harnesses with the local PPTX composer, while `references/pptx-bridge.md` exports any `.html` figure to editable `.pptx` across all nine harnesses (and `fig_render.pl html --render-yml` preserves companion `pptx_*` keys whenever a managed sibling `.pptx` stays on disk so `audit_figs.pl` flags `[pptx-export-stale]` accurately).
- **Submission isolation**: `stage-subm-packer`'s `preflight.pl verify-pkg` explicitly forbids `.html`, `.htm`, `.css`, `.js`, `.pptx`, `.sources.md`, `.render.yml`, `.map.md`, and `.assets/` inside shipped source bundles — only the compiled `manus/figs/srcs/<nn>_<slug>.pdf` and `manus/figs/<nn>_<slug>.tex` enter arXiv or venue source packages.
