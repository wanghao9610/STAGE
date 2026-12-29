# Exact-Point Matplotlib Plot Kit (Copy-In Cookbook)

STAGE ships **zero tracked `.py` files**. When a data figure is best built with Matplotlib (`manus/figs/srcs/<nn>_<slug>.py`), copy the needed helpers directly into that user-owned plot script so the figure rebuilds cleanly and self-contained from the repository root with zero external helper dependencies.

Load this reference alongside `references/visual-standards.md` before writing or revising any `manus/figs/srcs/<nn>_<slug>.py`.

## 1. Core Principles for Data Plots

1. **Exact TeX-point canvas (`figsize=(W/72, H/72)`).** Measure the exact slot width (`1col` or `2col` in pt) via `fig_render.pl measure` (and read `notes/style.md` `## Visual`), lay out axes and annotations in printed points from the top-left corner `(0, 0)`, and include the output PDF at `width=\linewidth`. Never use `tight_layout()` or `bbox_inches="tight"` when laying out in exact points — both silently rescale the printed text size!
2. **Real embedded TrueType fonts only (`pdf.fonttype: 42`).** Always set `pdf.fonttype: 42`, `ps.fonttype: 42`, and `svg.fonttype: "none"` so Matplotlib embeds real fonts and never emits Type 3 bitmap fonts (which `fig_check.pl` hard-blocks).
3. **No default plotting aesthetics.** Strip top/right spines, offset left/bottom spines outward so data marks at limits stay clear, end spines at first and last ticks (`set_bounds`), use Unicode minus (`\u2212`), set all labels horizontally (transpose bar/category charts when names would collide), and layer foreground `named=True` points over tinted background marks.
4. **Data provenance inside the script (§9a).** Read values directly from fingerprinted `mates/` files (never hand-typed literal arrays from chat or memory), and place a `# src: mates/<...>#<anchor> sha256: <hex>` comment (one `mates/` anchor per line) above every data series.

## 2. Copy-In Exact-Point Starter Kit

Copy only the helpers the figure uses into `manus/figs/srcs/<nn>_<slug>.py` and customize `TEXT_WIDTH`, `PALETTE`, and `KINDS` from `notes/style.md` `## Visual`:

```python
#!/usr/bin/env python3
"""<Figure title> — exact-pt Matplotlib script."""
import os
import pathlib
import numpy as np
import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib import font_manager
from matplotlib.colors import to_hex, to_rgb
from matplotlib.lines import Line2D
from matplotlib.textpath import TextPath

# --- 1. Slot width (from `fig_render.pl measure` / notes/style.md ## Visual) ---
TEXT_WIDTH = 234.88  # pt (1col) or 487.82 (2col)
MIN_TYPE = 7.0       # pt floor from notes/style.md ## Visual

# --- 2. Palette (from notes/style.md ## Visual ### Palette) ---
INK = "#111111"
GREY = "#5a5a5a"
LEADER = "#3c3c3c"
RULE = "#9a9a9a"
PALE = "#d9d9d9"
PRIMARY = "#1f5561"
SECONDARY = "#c85a32"
RANK_ANCHORS = ["#edf4f6", "#9dc3cc", "#4f8c9b", "#1f5561", "#12333b"]

FS = {"head": 8.0, "title": 8.0, "label": 8.0, "tick": MIN_TYPE, "note": MIN_TYPE}
LW = {"spine": 0.8, "tick": 0.8, "line": 1.4, "thin": 0.7, "rule": 0.6, "leader": 0.6, "edge": 0.5, "ring": 0.8}
MARK, NAMED = 4.5, 5.4
TINT_FRAC, SHADE_FRAC = 0.55, 0.35
TICK_LEN, OFFSET = 3.0, 5.0

KINDS = {
    "ours": ("o", PRIMARY, "Ours"),
    "base": ("s", SECONDARY, "Baseline"),
}


def load_fonts(family="Lexend", font_dirs=None):
    """Register custom .ttf fonts from FIG_FONTS_DIR / explicit dirs, then configure rcParams."""
    dirs = list(font_dirs or [])
    env_dir = os.environ.get("FIG_FONTS_DIR", "").strip()
    if env_dir:
        dirs.append(env_dir)
    for d in dirs:
        p = pathlib.Path(d)
        if p.is_dir():
            for fp in sorted(p.glob("*.ttf")):
                font_manager.fontManager.addfont(str(fp.resolve()))
    plt.rcParams.update({
        "font.family": family,
        "font.size": FS["tick"],
        "text.color": INK,
        "axes.edgecolor": INK,
        "axes.labelcolor": INK,
        "axes.linewidth": LW["spine"],
        "axes.spines.top": False,
        "axes.spines.right": False,
        "axes.labelsize": FS["label"],
        "axes.titlesize": FS["title"],
        "axes.unicode_minus": True,
        "xtick.color": INK,
        "ytick.color": INK,
        "xtick.direction": "out",
        "ytick.direction": "out",
        "xtick.major.size": TICK_LEN,
        "ytick.major.size": TICK_LEN,
        "xtick.major.width": LW["tick"],
        "ytick.major.width": LW["tick"],
        "xtick.major.pad": 2.0,
        "ytick.major.pad": 2.0,
        "xtick.labelsize": FS["tick"],
        "ytick.labelsize": FS["tick"],
        "lines.linewidth": LW["line"],
        "lines.solid_capstyle": "round",
        "lines.markersize": MARK,
        "legend.frameon": False,
        "legend.fontsize": FS["note"],
        "mathtext.default": "regular",
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
        "svg.fonttype": "none",
        "figure.dpi": 72,
        "savefig.dpi": 300,
        "figure.facecolor": "white",
        "savefig.facecolor": "white",
    })


def text_width(s, size=FS["note"], weight="normal", family=None):
    """Exact printed width in pt via glyph outlines (avoids screen-renderer underestimation)."""
    fam = family or plt.rcParams["font.family"]
    if isinstance(fam, list):
        fam = fam[0]
    prop = font_manager.FontProperties(family=fam, weight=weight)
    return TextPath((0, 0), s, size=size, prop=prop).get_extents().x1


def tint(color, t=TINT_FRAC):
    r, g, b = to_rgb(color)
    return to_hex((r + (1 - r) * t, g + (1 - g) * t, b + (1 - b) * t))


def shade(color, t=SHADE_FRAC):
    return to_hex(tuple(v * (1 - t) for v in to_rgb(color)))


# --- 3. OKLab perceptual ramp ---
_M1 = np.array([
    [0.4122214708, 0.5363325363, 0.0514459929],
    [0.2119034982, 0.6806995451, 0.1073969566],
    [0.0883024619, 0.2817188376, 0.6299787005],
])
_M2 = np.array([
    [0.2104542553, 0.7936177850, -0.0040720468],
    [1.9779984951, -2.4285922050, 0.4505937099],
    [0.0259040371, 0.7827717662, -0.8086757660],
])


def to_oklab(h):
    c = np.array(to_rgb(h))
    c = np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)
    return _M2 @ np.cbrt(_M1 @ c)


def from_oklab(o):
    lin = np.clip(np.linalg.inv(_M1) @ ((np.linalg.inv(_M2) @ o) ** 3), 0.0, 1.0)
    return to_hex(np.where(lin <= 0.0031308, 12.92 * lin, 1.055 * lin ** (1 / 2.4) - 0.055))


def ramp(n, anchors=RANK_ANCHORS):
    oks = [to_oklab(a) for a in anchors]
    segs = len(oks) - 1
    out = []
    for u in np.linspace(0.0, 1.0, n):
        k = min(int(u * segs), segs - 1)
        t = u * segs - k
        out.append(from_oklab(oks[k] * (1 - t) + oks[k + 1] * t))
    return out


# --- 4. Top-left TeX-pt Canvas & plot helpers ---
class Canvas:
    def __init__(self, height, width=TEXT_WIDTH):
        self.W, self.H = float(width), float(height)
        self.fig = plt.figure(figsize=(self.W / 72.0, self.H / 72.0))

    def axes(self, x, y, w, h, offset=OFFSET):
        ax = self.fig.add_axes([x / self.W, 1.0 - (y + h) / self.H, w / self.W, h / self.H])
        for side in ("left", "bottom"):
            ax.spines[side].set_position(("outward", offset))
        return ax

    def text(self, x, y, s, size=FS["note"], weight="normal", ha="left", va="baseline", color=INK, **kw):
        return self.fig.text(x / self.W, 1.0 - y / self.H, s, fontsize=size, fontweight=weight,
                             ha=ha, va=va, color=color, **kw)

    def rule(self, x0, x1, y, lw=LW["rule"], color=RULE):
        self.fig.add_artist(Line2D([x0 / self.W, x1 / self.W], [1.0 - y / self.H] * 2,
                                   lw=lw, color=color, solid_capstyle="butt"))

    def panel_title(self, x, y, letter, title):
        self.text(x, y, f"({letter})", FS["title"], "bold")
        self.text(x + 14.5, y, title, FS["title"])

    def save(self, path):
        p = pathlib.Path(path)
        p.parent.mkdir(parents=True, exist_ok=True)
        self.fig.savefig(p)
        plt.close(self.fig)
        return p


def frame(ax, xticks, yticks, xfmt="%g", yfmt="%g"):
    """Set ticks and end each axis spine cleanly at its first and last tick."""
    ax.set_xticks(xticks)
    ax.set_yticks(yticks)
    ax.set_xticklabels([(xfmt % v).replace("-", "\u2212") for v in xticks])
    ax.set_yticklabels([(yfmt % v).replace("-", "\u2212") for v in yticks])
    ax.spines["bottom"].set_bounds(min(xticks), max(xticks))
    ax.spines["left"].set_bounds(min(yticks), max(yticks))


def xlabel(ax, s, xticks):
    """Center xlabel on the bounded axis line rather than the full axes box."""
    lo, hi = ax.get_xlim()
    return ax.set_xlabel(s, labelpad=3.0, x=((min(xticks) + max(xticks)) / 2.0 - lo) / (hi - lo))


def axis_label(name, better=None, sub=None):
    """Axis label with optional improvement arrow ('low' or 'high') and second line."""
    arrow = {"low": " \u2190", "high": " \u2192", None: ""}[better]
    return name + arrow + (f"\n{sub}" if sub else "")


def points(ax, x, y, kind, named=False):
    """Tinted context marks vs. larger darker white-ringed foreground marks."""
    marker, color, _ = KINDS[kind]
    d = NAMED if named else MARK
    side = d if marker == "o" else d * 0.886  # equal visual area for squares
    return ax.scatter(
        x, y, s=side ** 2, marker=marker,
        facecolors=shade(color) if named else tint(color),
        edgecolors="white" if named else color,
        linewidths=LW["ring"] if named else LW["edge"],
        zorder=5 if named else 4, clip_on=False,
    )


def beside(ax, xy, s, side="right", dy=0.0):
    """Direct label beside a mark (first choice whenever space is free)."""
    gap = NAMED / 2.0 + 2.8
    dx, ha = (gap, "left") if side == "right" else (-gap, "right")
    return ax.annotate(s, xy, xytext=(dx, dy), textcoords="offset points",
                       ha=ha, va="center", fontsize=FS["note"], linespacing=1.12, zorder=6)


def callout(ax, xy, s, to="up", length=12.0, ha=None, shift=0.0):
    """Label on a crisp straight leader when direct placement is crowded."""
    ux, uy = {"up": (0, 1), "down": (0, -1), "left": (-1, 0), "right": (1, 0)}[to]
    ax.annotate("", xy, xytext=(ux * length, uy * length), textcoords="offset points", zorder=6,
                arrowprops=dict(arrowstyle="-", lw=LW["leader"], color=LEADER,
                                shrinkA=0.0, shrinkB=NAMED / 2.0 + 1.4))
    far = length + 1.6
    if uy:
        return ax.annotate(s, xy, xytext=(shift, uy * far), textcoords="offset points",
                           ha=ha or "center", va="bottom" if uy > 0 else "top",
                           fontsize=FS["note"], linespacing=1.12, zorder=6)
    return ax.annotate(s, xy, xytext=(ux * far, shift), textcoords="offset points",
                       ha="left" if ux > 0 else "right", va="center",
                       fontsize=FS["note"], linespacing=1.12, zorder=6)


def stat(ax, s, x=1.0):
    return ax.text(x, 1.0, s, transform=ax.transAxes, ha="right", va="top", fontsize=FS["note"])


def reference(ax, y, x0, x1):
    return ax.plot([x0, x1], [y, y], color=RULE, lw=LW["thin"], dashes=(3, 2),
                   zorder=1, solid_capstyle="butt")


# Optional CLI hook for cross-harness editable PPTX export (references/pptx-bridge.md):
# `Canvas.save()` already emits live vector SVG text via `svg.fonttype: "none"` in `load_fonts()`.
# Example in `if __name__ == "__main__":`:
#   import argparse
#   ap = argparse.ArgumentParser()
#   ap.add_argument("--svg", help="Write exact-pt vector SVG (e.g. wkdrs/builds/figs/<nn>_<slug>.svg)")
#   args = ap.parse_args()
#   c.save(args.svg or "manus/figs/srcs/<nn>_<slug>.pdf")
```

## 3. Known Pitfalls

- **Screen measurement vs. PDF outlines**: estimating text width from screen-renderer bounding boxes underestimates printed PDF widths and clips at the right edge; measure with `text_width()` (`TextPath`).
- **Darkening warm hues**: `shade()` pushes orange toward brown and light blue toward navy; when a foreground mark must remain instantly recognizable as its hue, keep the full hue (or a modest `t=0.15`–`0.20` shade) with a crisp white edge ring.
- **`tight_layout` / `bbox_inches="tight"`**: both shift or crop the exact-pt canvas, causing LaTeX's `width=\linewidth` to rescale every font size away from its designed pt value. Keep both off and adjust `Canvas(height=...)` explicitly.
- **Hatch fills**: dense hatch patterns clutter vector output and collide visually with embedded labels; prefer distinct OKLab fill tones or crisp dashed/solid outlines.
- **CJK `.otf` blank-print pitfall**: Matplotlib with `pdf.fonttype: 42` embeds TrueType outlines only and prints CFF-based `.otf` CJK glyphs **blank** in the output PDF. If any figure needs CJK glyphs (rare in English STAGE manuscripts, e.g., multilingual examples), supply a `.ttf` TrueType font or route that figure through `references/html-svg-pipeline.md`.
- **Vertical or slanted category names**: never rotate x-tick names; flip the chart horizontally so names read left to right.

## 4. Provenance, `.render.yml`, and Gate

Every `manus/figs/srcs/<nn>_<slug>.py` script must:

1. Carry `# src: mates/<...>#<anchor> sha256: <hex>` (one `mates/` anchor per line) for every data series plotted, reading the underlying CSV/JSON/Markdown table directly from `mates/`.
2. Run cleanly from the repository root (`python3 manus/figs/srcs/<nn>_<slug>.py`) and write `manus/figs/srcs/<nn>_<slug>.pdf`.
3. Be followed immediately by:
   - Computing exact `source_sha256` and `output_sha256` and writing `manus/figs/srcs/<nn>_<slug>.render.yml` (`renderer: python-matplotlib`, real `rendered: YYYY-MM-DD`).
   - Rendering a 3× PNG preview into `wkdrs/builds/figs/` (`pdftoppm -png -r 216 -f 1 -l 1 -singlefile manus/figs/srcs/<nn>_<slug>.pdf wkdrs/builds/figs/<nn>_<slug>`) to inspect every label, leader, and margin by eye.
   - Running `fig_check.pl` with `--sources` naming every cited `mates/` file plus `manus/figs/<nn>_<slug>.tex`:
     ```bash
     perl .agents/skills/stage-figs-designer/scripts/fig_check.pl \
       manus/figs/srcs/<nn>_<slug>.pdf \
       --width <W> --floor <FLOOR> \
       --sources <cited_mates_files...> manus/figs/<nn>_<slug>.tex
     ```
   - Optional on-page preview via `fig_render.pl onpage`.
   - **Optional editable PPTX export (`references/pptx-bridge.md`)**: to export a 1:1 companion `.pptx` or a 16:9 talk slide under `wkdrs/figs_pptx/`, run the script with `--svg wkdrs/builds/figs/<nn>_<slug>.svg` (keeping live vector text via `svg.fonttype: "none"`) and pass that SVG to `fig_pptx.pl export` with `--source-for-hash manus/figs/srcs/<nn>_<slug>.py`. Data plots stay `.py`-primary by default; promoting a `.py` plot's `.pptx` via `stage-figs-designer adopt-pptx` requires explicit secondary author confirmation at every involve level and a zero-tolerance `fig_check.pl --strays` numerical fidelity pass (`references/pptx-bridge.md`).
