# Cross-Harness Editable PPTX Bridge (Export & Bidirectional Takeover)

Portable, zero-Python, zero-CPAN, zero-npm workflow for exporting STAGE figures to object-level editable one-slide `.pptx` decks and optionally promoting hand-edited slides back to the authoritative manuscript figure source. Works identically across all nine STAGE harnesses using core Perl 5 (`fig_pptx.pl`, also reachable via `fig_render.pl pptx` and `fig_render.pl pptx-pdf`), headless Chrome/Chromium, Poppler, and optional LibreOffice `soffice`.

Load this reference when running `stage-figs-designer pptx FIGURE`, running `stage-figs-designer adopt-pptx FIGURE`, or guiding revisions to an existing `.pptx` figure when the optional local PPTX composer (`references/pptx-pipeline.md`) is absent. Both references share the same `.pptx`, `.sources.md`, and `.render.yml` contract.

## 1. Bidirectional Source-of-Truth State Machine

`notes/outline.md`'s `Source` column is always the single source of truth; `audit_figs.pl` verifies hashes (never mtimes) across six states:

| State | `outline.md` `Source` | Disk & `.render.yml` | `audit_figs.pl` verdict |
| --- | --- | --- | --- |
| Code primary | `.html` / `.py` / `.tex` / `.drawio` | No `.pptx` beside source | Clean (`exit 0`) when PDF and `src:` hashes match |
| Managed companion `.pptx` (synced) | `.html` / `.py` / `.tex` / `.drawio` | `manus/figs/srcs/<nn>_<slug>.pptx` exists; `.render.yml` records matching `pptx_sha256` and `pptx_source_sha256` alongside PDF hashes | Clean (`exit 0`; no `[leftover-pptx]`) |
| Stale companion `.pptx` | `.html` / `.py` / `.tex` / `.drawio` | Code primary changed (and `fig_render.pl html --render-yml` preserved `pptx_*` keys), so `disk_src != pptx_source_sha256` | `[pptx-export-stale]` (`exit 2`) → run `stage-figs-designer pptx <ID>` |
| Edited companion `.pptx` | `.html` / `.py` / `.tex` / `.drawio` | Author edited `.pptx` in PowerPoint/Keynote, so `disk_pptx != pptx_sha256` | `[pptx-edited-pending-adopt]` (`exit 2`) → run `stage-figs-designer adopt-pptx <ID>` (or `pptx <ID>` to overwrite) |
| Untracked `.pptx` | `.html` / `.py` / `.tex` / `.drawio` | `.pptx` exists with no `pptx_sha256` record in `.render.yml` | `[leftover-pptx]` (`exit 2`) |
| PPTX primary (taken over) | `manus/figs/srcs/<nn>_<slug>.pptx` | `.sources.md` holds migrated `% src:` lines; `.render.yml` hashes `.pptx` → `.pdf` plus `superseded_source` / `superseded_source_sha256` (no `pptx_*` keys); archived `.html`/`.py` stays read-only on disk | Clean (`exit 0`); archived source is skipped by anchor checks (modifying it prints a non-blocking informational note only) |

Presentation exports (`--slide-size 16x9`) live exclusively under gitignored `wkdrs/figs_pptx/<nn>_<slug>_16x9.pptx`, never write to `manus/figs/srcs/*.render.yml`, and never alter the paper's source-of-truth state.

## 2. Mode A — `pptx <FIGURE>` (Export Editable One-Slide PPTX)

1. **Resolve the figure and verify its source.** Resolve `<FIGURE>` against `notes/outline.md` (conventions §5; ambiguity → ask via `stage_questionnaire`, conventions §7). Confirm the row's `Source` exists on disk under `manus/figs/srcs/`.
2. **HTML/SVG source (`manus/figs/srcs/<nn>_<slug>.html`) — 1:1 paper companion (default):**
   ```bash
   perl .agents/skills/stage-figs-designer/scripts/fig_pptx.pl export \
     manus/figs/srcs/<nn>_<slug>.html \
     manus/figs/srcs/<nn>_<slug>.pptx \
     [--fonts DIR] [--flat] [--strict-vector] \
     --render-yml manus/figs/srcs/<nn>_<slug>.render.yml
   ```
   (Equivalent forwarding alias: `perl .agents/skills/stage-figs-designer/scripts/fig_render.pl pptx ...`.)
   - **Exact 1:1 paper scale (`--slide-size paper`, default)**: maps exact `@page` / root `<svg>` TeX points to OOXML EMU (`1 pt = 12700 EMU`), injecting `@font-face` rules via pure-Perl SFNT parsing (`.env` `FIG_FONTS_DIR`, per-figure directory, or `--fonts`).
   - **Object-level editability & semantic grouping**: emits native `rect`/`roundRect`, `ellipse`, `p:cxnSp` connectors (with `flipH`/`flipV`, dashes, and `<a:headEnd>`/`<a:tailEnd>` arrowheads), full SVG `<path>` → `<a:custGeom>` (arcs converted to cubic Béziers, multi-subpaths preserved), multi-run `<a:r>` rich text boxes (`txBox="1"`), embedded `p:pic` images, and semantic `p:grpSp` groups for card containers and `<g>` nodes with `>= 2` drawable children. Pass `--flat` to emit ungrouped top-level shapes instead.
   - **Layered hybrid fallback**: non-text nodes using OOXML-unsupported effects (`filter`, `backdrop-filter`, `clip-path`, `mask`, `<pattern>`, `<foreignObject>`, or complex radial/conic/multi-stop gradients) are isolated and rasterized via headless Chrome as 3× transparent RGBA PNG layers (`--scale 3`) placed beneath live editable text unless `--strict-vector` is specified. Every fallback layer is printed to stdout (`fallback: <desc> (<reason>) -> 3x transparent PNG`).
   - **Provenance & `ANON=true` hygiene**: extracts `src:` anchors from the source (and optional `--sources-md`) into a `[Sources]` block in slide speaker notes (`ppt/notesSlides/notesSlide1.xml`), writes empty `<dc:creator/>` and `<cp:lastModifiedBy/>` in `docProps/core.xml` so author identity never leaks under `ANON=true`, and merges `pptx_source_sha256`, `pptx_sha256`, `pptx_renderer: stage-ooxml-chrome`, and `pptx_exported` into `.render.yml` while preserving all existing PDF keys (`source_sha256`, `output_sha256`, `renderer`, `rendered`, `output`, `target_width_pt`).
3. **Presentation 16:9 widescreen export (`--slide-size 16x9`):**
   When the author asks for a 16:9 talk or slide-deck version, write exclusively into gitignored `wkdrs/figs_pptx/` and omit `--render-yml` (`fig_pptx.pl` rejects `--slide-size 16x9` with a `manus/figs/srcs/*.render.yml` target to prevent corrupting paper metadata):
   ```bash
   perl .agents/skills/stage-figs-designer/scripts/fig_pptx.pl export \
     manus/figs/srcs/<nn>_<slug>.html \
     wkdrs/figs_pptx/<nn>_<slug>_16x9.pptx \
     --slide-size 16x9 [--fonts DIR] [--flat]
   ```
   All coordinates, stroke widths, and font sizes scale proportionally into a centered `960pt × 540pt` (`12192000 × 6858000` EMU) 16:9 canvas with safe margins. Make **zero commit** for `wkdrs/figs_pptx/` exports.
4. **Matplotlib Python source (`manus/figs/srcs/<nn>_<slug>.py`):**
   STAGE's Perl scripts never call Python internally. Run the user's own `python3` plot script to emit an ephemeral exact-size vector SVG into `wkdrs/builds/figs/` with `svg.fonttype: "none"` (`references/plot-kit.md`), then run `fig_pptx.pl export` on that SVG while passing `--source-for-hash` pointing at the `.py` file so `pptx_source_sha256` binds to the Python source:
   ```bash
   python3 manus/figs/srcs/<nn>_<slug>.py --svg wkdrs/builds/figs/<nn>_<slug>.svg
   perl .agents/skills/stage-figs-designer/scripts/fig_pptx.pl export \
     wkdrs/builds/figs/<nn>_<slug>.svg \
     manus/figs/srcs/<nn>_<slug>.pptx \
     --source-for-hash manus/figs/srcs/<nn>_<slug>.py \
     --render-yml manus/figs/srcs/<nn>_<slug>.render.yml
   ```
   (For 16:9 talk slides from `.py`, omit `--render-yml` and write to `wkdrs/figs_pptx/<nn>_<slug>_16x9.pptx` with `--slide-size 16x9`.) Matplotlib `.py` plots remain code-primary by default; treat exported `.pptx` files as companion or talk deliverables unless the author explicitly triggers Section 3's data-plot guardrail.
5. **Optional visual comparison & degraded reporting:**
   - If `soffice` is present (`.env` `SOFFICE=`, `$SOFFICE`, `PATH`, or macOS LibreOffice), render a temporary preview PDF + 3× PNG into `wkdrs/builds/figs/` (`fig_pptx.pl to-pdf manus/figs/srcs/<nn>_<slug>.pptx wkdrs/builds/figs/<nn>_<slug>_pptx.pdf --scale 3`) and build a side-by-side grid via `fig_render.pl grid wkdrs/builds/figs/<nn>_<slug>_compare.png Source=wkdrs/builds/figs/<nn>_<slug>.png PPTX=wkdrs/builds/figs/<nn>_<slug>_pptx.png --per-row 2`.
   - If `soffice` is absent, report the skipped visual comparison honestly as a degraded check (conventions §3.5) and report the exact `exported:` counts, `fonts used:` list, and every `fallback:` line emitted by `fig_pptx.pl`.
   - If Chrome/Chromium is absent (`fig_pptx.pl export` exits `1`), report the degraded check (conventions §3.5) and print the exact remaining command.
6. **Commit rule:** 16:9 exports under `wkdrs/figs_pptx/` make **zero commit**. A 1:1 companion export that writes `manus/figs/srcs/<nn>_<slug>.pptx` and updates `manus/figs/srcs/<nn>_<slug>.render.yml` stages ONLY those two files in one commit per `SKILL.md` Step 6.3 (honoring conventions §1.6 and `INVOLVE`).

## 3. Mode B — `adopt-pptx <FIGURE>` (Promote Hand-Edited `.pptx` to Primary `Source`)

Use this mode when the author has manually edited `manus/figs/srcs/<nn>_<slug>.pptx` in PowerPoint or Keynote and wants to promote it to the authoritative `Source` in `notes/outline.md` (or to refresh the PDF, `.render.yml`, and `fig_check.pl` gate on a figure whose `Source` is already `.pptx`).

1. **Preconditions & mandatory data-plot guardrail:**
   - Confirm `manus/figs/srcs/<nn>_<slug>.pptx` exists on disk.
   - **Data-plot guardrail (mandatory at EVERY involve level, conventions §7.7, §7.9)**: if the figure's current `Source` is a Matplotlib `.py` script (`manus/figs/srcs/<nn>_<slug>.py`), stop before modifying any file and ask explicitly via `stage_questionnaire` for secondary author confirmation, stating both consequences: (a) promoting `.pptx` disconnects future manuscript updates from the reproducible `.py` plotting script (which stays archived as read-only reference), and (b) the resulting PDF must pass `fig_check.pl --strays` numerical fidelity gating with zero unbacked numbers against fingerprinted `mates/` evidence. Never auto-approve this gate at `involve=low`.
   - If the figure cites `mates/` data anchors, run `bash execs/scpts/import.sh --diff` first (`SKILL.md` Step 3.2).
2. **Migrate provenance to `.sources.md` deterministically:**
   When promoting from an `.html`, `.py`, or `.tex` source, run `extract-sources` rather than transcribing 64-hex SHA-256 fingerprints by hand:
   ```bash
   perl .agents/skills/stage-figs-designer/scripts/fig_pptx.pl extract-sources \
     manus/figs/srcs/<nn>_<slug>.<old_ext> \
     manus/figs/srcs/<nn>_<slug>.sources.md \
     [--existing manus/figs/srcs/<nn>_<slug>.sources.md --merge]
   ```
   This normalizes every `<!-- src: ... -->`, `# src: ...`, and `% src: ...` line referencing `mates/` into `% src: ...` entries, deduplicating while preserving any existing `role: illustrative-only` raster prompt records when `--merge` is given. For pure conceptual figures with zero `mates/` series anchors, ensure `manus/figs/srcs/<nn>_<slug>.sources.md` still exists with a minimal header noting that the figure is conceptual and carries no numerical `mates/` series (satisfying the `.pptx` companion contract checked by `audit_figs.pl`).
3. **Retain the old code source as read-only archived reference:**
   **Never delete** the previous `manus/figs/srcs/<nn>_<slug>.html` / `.py` / `.tex` / `.drawio` file. Keep it untouched in `manus/figs/srcs/` and pass `--superseded-source manus/figs/srcs/<nn>_<slug>.<old_ext>` to `fig_pptx.pl to-pdf` below. `.render.yml` records `superseded_source` and `superseded_source_sha256` (dropping companion `pptx_*` keys), so `audit_figs.pl` cleanly skips anchor checks on the archived file and emits only a non-blocking informational note if it is later edited.
4. **Export or validate the 1-page PDF (`fig_pptx.pl to-pdf`):**
   `fig_pptx.pl to-pdf` (forwarding alias: `fig_render.pl pptx-pdf`) resolves the renderer in order: `--soffice` → `$ENV{SOFFICE}` → `.env` `SOFFICE=` → `PATH` (`soffice`, `libreoffice`) → `/Applications/LibreOffice.app/Contents/MacOS/soffice`.
   - **When `soffice` is available:**
     ```bash
     perl .agents/skills/stage-figs-designer/scripts/fig_pptx.pl to-pdf \
       manus/figs/srcs/<nn>_<slug>.pptx \
       manus/figs/srcs/<nn>_<slug>.pdf \
       --no-png \
       --render-yml manus/figs/srcs/<nn>_<slug>.render.yml \
       --width <W> \
       [--superseded-source manus/figs/srcs/<nn>_<slug>.<old_ext>]
     ```
     Records `renderer: soffice-headless`, `source_sha256` (of `.pptx`), `output_sha256` (of `.pdf`), `rendered`, and optional `superseded_source` / `superseded_source_sha256`. Inspect a 3× PNG preview rendered into `wkdrs/builds/figs/` (never leaving stray `.png` files in `manus/figs/srcs/`).
   - **When `soffice` is absent and the author supplies a PowerPoint/Keynote-exported 1-page PDF (`--external-pdf`):**
     ```bash
     perl .agents/skills/stage-figs-designer/scripts/fig_pptx.pl to-pdf \
       manus/figs/srcs/<nn>_<slug>.pptx \
       manus/figs/srcs/<nn>_<slug>.pdf \
       --external-pdf <path/to/exported-one-page.pdf> \
       --no-png \
       --render-yml manus/figs/srcs/<nn>_<slug>.render.yml \
       --width <W> \
       [--superseded-source manus/figs/srcs/<nn>_<slug>.<old_ext>]
     ```
     Verifies single-page PDF (`pdfinfo` when present), copies to `manus/figs/srcs/<nn>_<slug>.pdf` if paths differ, and locks hashes with `renderer: external-pptx-export`.
   - **When neither `soffice` nor `--external-pdf` is available (`exit 2`, `DEGRADED:`):**
     Never install LibreOffice (conventions §2). Keep `Status` at `draft` (never `final`), report the degraded check honestly (conventions §3.5), and hand the author the exact two resume paths: (a) export a 1-page PDF from PowerPoint or Keynote and re-run `stage-figs-designer adopt-pptx <ID>` naming that PDF path, or (b) install LibreOffice yourself (or set `SOFFICE=` in `.env`) and re-run `stage-figs-designer adopt-pptx <ID>`.
5. **Run `fig_check.pl`, update outline/claims, build & lint, and commit once:**
   - Run `fig_check.pl` on `manus/figs/srcs/<nn>_<slug>.pdf` with `--width <W> --floor <FLOOR>` and `--sources <cited_mates_files...> manus/figs/<nn>_<slug>.tex` whenever `.sources.md` holds `mates/` anchors (mandatory with zero tolerance for promoted `.py` data plots; pass `--no-strays` only for pure conceptual diagrams with zero `mates/` anchors). Any exit-2 hard blocker keeps `Status` short of `final`.
   - Update `notes/outline.md` (`Source` → `manus/figs/srcs/<nn>_<slug>.pptx`, `Status` per `SKILL.md` Step 6.1, bumping `updated:`, `model_id:`, `model_trail:`) and sync `manus/figs/<nn>_<slug>.tex`, `notes/claims.md`, and `tasks/figs_handover.md` (if edited visual labels require prose alignment in `manus/secs/`).
   - Rejoin `SKILL.md` Steps 4.4 and 6: verify host `\input`, run `bash execs/run.sh && bash execs/scpts/lint.sh --no-build`, settle any open `tasks/<cycle>_promises.md` boxes, and commit once staging only this run's touched files.

## 4. Revert Path (Returning to Retained `.html` / `.py` Source)

Because `adopt-pptx` preserves the superseded code source on disk, reverting is reversible and lossless:

1. Confirm with the author before discarding manual slide edits in `.pptx`.
2. Switch `Source` in `notes/outline.md` back to `manus/figs/srcs/<nn>_<slug>.<html|py|tex|drawio>` (updating `updated:`, `model_id:`, `model_trail:`).
3. Re-render `manus/figs/srcs/<nn>_<slug>.pdf` and overwrite `manus/figs/srcs/<nn>_<slug>.render.yml` from the restored code source (`fig_render.pl html ... --no-png --render-yml ...`, or `python3 manus/figs/srcs/<nn>_<slug>.py` + fresh `.render.yml`).
4. Either refresh the companion `.pptx` via `stage-figs-designer pptx <ID>` (writing fresh `pptx_source_sha256` and `pptx_sha256` so `audit_figs.pl` stays green), or — with explicit user confirmation (conventions §7.7) — remove `manus/figs/srcs/<nn>_<slug>.pptx` so no untracked `[leftover-pptx]` remains.
5. Run `fig_check.pl`, `audit_figs.pl`, and `bash execs/run.sh && bash execs/scpts/lint.sh --no-build`, then commit once.

## 5. Artifact & Packaging Summary

- **Tracked under `manus/figs/srcs/`**: `<nn>_<slug>.pptx` (1:1 companion or promoted primary), `<nn>_<slug>.render.yml`, `<nn>_<slug>.sources.md`, `<nn>_<slug>.pdf`, and any retained read-only `<nn>_<slug>.<html|py|tex|drawio>` reference.
- **Gitignored / ephemeral**: `wkdrs/figs_pptx/<nn>_<slug>_16x9.pptx` (presentation exports), `wkdrs/builds/figs/<nn>_<slug>.svg` (Matplotlib intermediate SVG), and comparison PNGs.
- **Submission bundles**: `stage-subm-packer`'s `preflight.pl verify-pkg` continues to exclude `.pptx`, `.html`, `.py`, `.sources.md`, and `.render.yml`, shipping only `manus/figs/<nn>_<slug>.tex` and `manus/figs/srcs/<nn>_<slug>.pdf`.
