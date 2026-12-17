#!/usr/bin/env python3
"""Deterministic provenance, source, physical-size, and legibility checks for a STAGE poster.

Run from the paper root. Strictly read-only on repository files.

Usage:
  poster_check.py [--cycle <cycle>] [--pdf <path>]

Checks:
  1. cycls/<cycle>/poster/POSTER_PLAN.md:
     size:, orientation:, size_confirmed:, and ## Evidence sha256 vs mates/MANIFEST.md AND disk.
  2. cycls/<cycle>/poster/poster.tex:
     zero typeset \\todo{, % src: comments above content numbers, and referenced
     manus/figs/srcs/ graphics existing in any supported extension (.pdf/.png/.jpg/.jpeg/.eps).
  3. Compiled PDF (default wkdrs/builds/poster/poster.pdf):
     pdfinfo (1 page, width/height within 1.0 mm of confirmed size) and pdftotext -bbox
     parsed in Python (prints 10 smallest words & exact pt heights against
     references/poster-layout.md floors; never dumps raw XML). Degrades gracefully
     if pdfinfo or pdftotext is not installed.

Exit codes: 0 = clean/ok, 2 = findings/violations, 1 = error.
"""

import argparse
import hashlib
from html.parser import HTMLParser
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import statistics
import subprocess
import sys
import xml.etree.ElementTree as ET


SUPPORTED_GRAPHIC_EXTS = (".pdf", ".png", ".jpg", ".jpeg", ".eps")

# Standard poster sheet sizes in mm (portrait: short x long).
NAMED_SIZES_MM = {
    "a0": (841.0, 1189.0),
    "a1": (594.0, 841.0),
    "a2": (420.0, 594.0),
    "a3": (297.0, 420.0),
    "a4": (210.0, 297.0),
    "us large": (36.0 * 25.4, 48.0 * 25.4),
    "us-large": (36.0 * 25.4, 48.0 * 25.4),
    "us_large": (36.0 * 25.4, 48.0 * 25.4),
}

# Point-size floors from references/poster-layout.md §3.
FLOOR_SMALLEST_PT = 20.0
FLOOR_BODY_PT = 24.0
FLOOR_HEADER_PT = 36.0
FLOOR_TITLE_PT = 72.0

MATES_PATH_RE = re.compile(r"mates/([^\s#>,;`'\"()|]+)")
SHA_FIELD_RE = re.compile(r"\bsha256:\s*([0-9a-fA-F]{64}|n/a|[^\s,;)|]+)", flags=re.IGNORECASE)
HEX64_RE = re.compile(r"\b([0-9a-fA-F]{64})\b")

NUM_RE = re.compile(
    r"(?:(?<![A-Za-z0-9_.)}\]–—-])[+-])?"
    r"(?:\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?)"
    r"(?:[eE][+-]?\d+)?"
)

# Commands whose braced arguments are layout parameters, paths, URLs, or keys (not content numbers).
LAYOUT_1ARG_CMDS = frozenset({
    "column", "subcolumn", "vspace", "hspace", "scalebox",
    "includegraphics", "qrcode", "url", "nolinkurl",
    "label", "ref", "eqref", "autoref", "figref", "tabref", "eqnref", "algref", "cref", "Cref",
    "nocite", "color", "pagecolor", "colorlet", "input", "include",
    "begin", "end", "usetheme", "usecolorstyle", "usebackgroundstyle",
    "usetitlestyle", "useblockstyle", "useinnerblockstyle", "usenotestyle",
})

LAYOUT_2ARG_CMDS = frozenset({
    "fontsize", "setlength", "addtolength", "resizebox", "raisebox", "rule",
})

TEX_DIMEN_RE = re.compile(
    r"[+-]?(?:\d+(?:\.\d+)?|\.\d+)\s*"
    r"(?:pt|pc|in|bp|cm|mm|dd|cc|sp|em|ex|\\(?:linewidth|textwidth|textheight|paperwidth|paperheight|colwidth|columnsep|baselineskip))\b"
)


def ensure_regular_file(path, root=None):
    if not path.exists() and not path.is_symlink():
        raise FileNotFoundError(f"missing file: {path}")
    resolved = path.resolve()
    if root is not None:
        resolved.relative_to(root)
    st = path.stat()
    if not stat.S_ISREG(st.st_mode):
        raise ValueError(f"not a regular file: {path}")
    return resolved


def safe_read_text(path, root=None):
    ensure_regular_file(path, root=root)
    return path.read_text(encoding="utf-8", errors="replace")


def sha256_file(path, root=None):
    ensure_regular_file(path, root=root)
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def strip_yaml_value(raw):
    s = raw.strip()
    if not s:
        return ""
    if s[0] in ("'", '"'):
        q = s[0]
        out = []
        i = 1
        while i < len(s):
            if q == '"' and s[i] == "\\" and i + 1 < len(s):
                out.append(s[i + 1])
                i += 2
                continue
            if s[i] == q:
                return "".join(out)
            out.append(s[i])
            i += 1
        return s.strip("\"'")
    for idx, ch in enumerate(s):
        if ch == "#" and (idx == 0 or s[idx - 1].isspace()):
            s = s[:idx]
            break
    return s.strip()


def parse_frontmatter(text):
    lines = text.splitlines()
    if not lines or lines[0].rstrip(" \t\r") != "---":
        return None
    fields = {}
    for raw in lines[1:]:
        line = raw.rstrip("\r")
        if line.rstrip(" \t") == "---":
            return fields
        m = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", line)
        if m:
            key = m.group(1).lower()
            if key not in fields:
                fields[key] = strip_yaml_value(m.group(2))
    return None


def resolve_cycle(root, cycle_arg):
    if cycle_arg:
        cycle = cycle_arg.strip()
    else:
        story = root / "notes/story.md"
        if not story.exists() and not story.is_symlink():
            raise ValueError("no --cycle given and notes/story.md is absent")
        fm = parse_frontmatter(safe_read_text(story, root=root)) or {}
        cycle = fm.get("cycle", "").strip()
        if not cycle:
            raise ValueError("no --cycle given and notes/story.md has no frontmatter 'cycle:'")
    parts = PurePosixPath(cycle).parts
    if not cycle or "/" in cycle or "\\" in cycle or ".." in parts:
        raise ValueError(f"invalid cycle name: {cycle!r}")
    return cycle


def parse_manifest(root):
    manifest = root / "mates/MANIFEST.md"
    if not manifest.exists() and not manifest.is_symlink():
        return {}
    text = safe_read_text(manifest, root=root)
    entries = {}
    cur_key = None
    for raw in text.splitlines():
        line = raw.rstrip("\r")
        if line.startswith("## "):
            key = line[3:].strip()
            parts = PurePosixPath(key).parts
            if not key or key.startswith("/") or ".." in parts or "\\" in key:
                raise ValueError(f"invalid manifest path: {key!r}")
            cur_key = key
            entries[cur_key] = {}
        elif cur_key is not None:
            m = re.match(r"^-\s*([A-Za-z0-9_-]+):\s*(.*)$", line.strip())
            if m:
                entries[cur_key][m.group(1).lower()] = strip_yaml_value(m.group(2))
    return entries


def parse_confirmed_dimensions_mm(size_str, orientation_str):
    """Parse (size, orientation) -> ((width_mm, height_mm), warning_or_none)."""
    s = (size_str or "").strip()
    ori = (orientation_str or "").strip().lower()
    if not s:
        return None, "missing size:"

    low = s.lower()
    # Named sizes (also match e.g. "A0 (841 x 1189 mm)")
    for name, (short_mm, long_mm) in NAMED_SIZES_MM.items():
        if low == name or re.match(rf"^{re.escape(name)}(?:\b|\s*\()", low):
            if ori == "landscape":
                return (long_mm, short_mm), None
            if ori == "portrait":
                return (short_mm, long_mm), None
            return None, f"invalid or missing orientation: {orientation_str!r}"

    # Explicit dimensions: e.g. "841 x 1189 mm", "36 × 48 in", "90cm x 120cm", "48x36 inches"
    m = re.search(
        r"(\d+(?:\.\d+)?)\s*(mm|cm|in|inch|inches|pt|ft)?\s*(?:x|×|\*|by)\s*"
        r"(\d+(?:\.\d+)?)\s*(mm|cm|in|inch|inches|pt|ft)\b",
        low,
    )
    if not m:
        return None, f"could not parse sheet size {size_str!r}"

    w_val = float(m.group(1))
    u1 = m.group(2) or m.group(4)
    h_val = float(m.group(3))
    u2 = m.group(4)
    factors = {"mm": 1.0, "cm": 10.0, "in": 25.4, "inch": 25.4, "inches": 25.4, "pt": 25.4 / 72.0, "ft": 304.8}
    w_mm = w_val * factors[u1]
    h_mm = h_val * factors[u2]

    warn = None
    if ori == "portrait" and w_mm > h_mm + 1.0:
        warn = f"orientation is 'portrait' but size '{size_str}' has width ({w_mm:.1f} mm) > height ({h_mm:.1f} mm)"
    elif ori == "landscape" and h_mm > w_mm + 1.0:
        warn = f"orientation is 'landscape' but size '{size_str}' has height ({h_mm:.1f} mm) > width ({w_mm:.1f} mm)"
    return (w_mm, h_mm), warn


def parse_plan_evidence(text):
    """Extract (line_no, mates_rel, recorded_sha_or_none) under ## Evidence in POSTER_PLAN.md."""
    in_ev = False
    rows = []
    for lno, raw in enumerate(text.splitlines(), start=1):
        line = raw.rstrip("\r")
        if re.match(r"^##\s+", line):
            in_ev = bool(re.match(r"^##\s+Evidence\b", line, flags=re.IGNORECASE))
            continue
        if not in_ev:
            continue
        mates_rels = MATES_PATH_RE.findall(line)
        if not mates_rels:
            continue
        m_sha = SHA_FIELD_RE.search(line)
        if m_sha:
            rec_sha = m_sha.group(1).lower()
        else:
            m_hex = HEX64_RE.search(line)
            rec_sha = m_hex.group(1).lower() if m_hex else None
        for mrel in mates_rels:
            rows.append((lno, mrel, rec_sha))
    return rows


def strip_tex_comment(line):
    bs = 0
    for idx, ch in enumerate(line):
        if ch == "%" and bs % 2 == 0:
            return line[:idx], line[idx:]
        bs = bs + 1 if ch == "\\" else 0
    return line, ""


def leading_backslashes(text, idx):
    c = 0
    j = idx - 1
    while j >= 0 and text[j] == "\\":
        c += 1
        j -= 1
    return c


def skip_ws(text, pos):
    n = len(text)
    while pos < n and text[pos] in " \t\n\r":
        pos += 1
    return pos


def consume_balanced(text, pos, open_ch, close_ch):
    n = len(text)
    if pos >= n or text[pos] != open_ch:
        return None, pos
    depth = 0
    brace_depth = 0
    start = pos + 1
    i = pos
    while i < n:
        ch = text[i]
        if ch == "\\" and i + 1 < n:
            i += 2
            continue
        if open_ch == "[":
            if ch == "{":
                brace_depth += 1
            elif ch == "}" and brace_depth > 0:
                brace_depth -= 1
            elif brace_depth == 0:
                if ch == "[":
                    depth += 1
                elif ch == "]":
                    depth -= 1
                    if depth == 0:
                        return text[start:i], i + 1
        else:
            if ch == open_ch:
                depth += 1
            elif ch == close_ch:
                depth -= 1
                if depth == 0:
                    return text[start:i], i + 1
        i += 1
    return None, pos


def build_tex_stream(text):
    chunks = []
    line_starts = []
    offset = 0
    prev_comment = False
    for idx, raw in enumerate(text.splitlines(), start=1):
        code, comment = strip_tex_comment(raw.rstrip("\r"))
        had_comment = bool(comment)
        piece = code.lstrip(" \t") if prev_comment else code
        line_starts.append((offset, idx))
        if had_comment:
            chunks.append(piece)
            offset += len(piece)
        else:
            chunks.append(piece + " ")
            offset += len(piece) + 1
        prev_comment = had_comment
    return "".join(chunks), line_starts


def offset_to_line(line_starts, offset):
    lo, hi = 0, len(line_starts) - 1
    ans = 1
    while lo <= hi:
        mid = (lo + hi) // 2
        if line_starts[mid][0] <= offset:
            ans = line_starts[mid][1]
            lo = mid + 1
        else:
            hi = mid - 1
    return ans


def find_typeset_todos(text):
    stream, line_starts = build_tex_stream(text)
    masked = re.sub(r"\\\\", "\x01\x01", stream)
    hits = []
    for m in re.finditer(r"\\todo\s*\{", masked):
        hits.append(offset_to_line(line_starts, m.start()))
    return hits


def extract_graphics_and_paths(text):
    """Extract (graphics_list, graphicspaths) from comment-stripped poster.tex."""
    stream, line_starts = build_tex_stream(text)
    graphics = []  # (line_no, opts, target)
    gpaths = []

    n = len(stream)
    i = 0
    while i < n:
        if stream[i] != "\\":
            i += 1
            continue
        bs_start = i
        while i < n and stream[i] == "\\":
            i += 1
        if (i - bs_start) % 2 == 0:
            continue
        cmd_start = i - 1
        name_start = i
        while i < n and stream[i].isalpha():
            i += 1
        cmd = stream[name_start:i]
        if cmd == "graphicspath":
            p = skip_ws(stream, i)
            if p < n and stream[p] == "{":
                arg, end_p = consume_balanced(stream, p, "{", "}")
                if arg is not None:
                    for m_gp in re.finditer(r"\{([^{}]+)\}", arg):
                        gpaths.append(m_gp.group(1).strip())
                    i = end_p
                    continue
        elif cmd == "includegraphics":
            pos = i
            if pos < n and stream[pos] == "*":
                pos += 1
            opts_parts = []
            while True:
                p2 = skip_ws(stream, pos)
                if p2 < n and stream[p2] == "[":
                    opt, p3 = consume_balanced(stream, p2, "[", "]")
                    if opt is None:
                        break
                    opts_parts.append(opt)
                    pos = p3
                else:
                    break
            p2 = skip_ws(stream, pos)
            if p2 < n and stream[p2] == "{":
                arg, end_p = consume_balanced(stream, p2, "{", "}")
                if arg is not None:
                    lno = offset_to_line(line_starts, cmd_start)
                    graphics.append((lno, ",".join(opts_parts), re.sub(r"\s+", " ", arg).strip()))
                    i = end_p
                    continue
    return graphics, gpaths


def strip_layout_for_number_scan(code_line):
    """Strip layout commands, lengths, URLs, citations, refs, and labels from one line."""
    s = code_line
    out = []
    n = len(s)
    i = 0
    while i < n:
        if s[i] != "\\":
            out.append(s[i])
            i += 1
            continue
        bs_start = i
        while i < n and s[i] == "\\":
            i += 1
        if (i - bs_start) % 2 == 0:
            out.append(" ")
            continue
        name_start = i
        while i < n and s[i].isalpha():
            i += 1
        cmd = s[name_start:i]
        if not cmd:
            if i < n:
                out.append(s[i])
                i += 1
            continue

        is_cite = bool(re.fullmatch(r"[Cc]ite[a-zA-Z]*", cmd)) and cmd.lower() != "citetext"
        if is_cite or cmd in LAYOUT_1ARG_CMDS or cmd in LAYOUT_2ARG_CMDS or cmd == "href" or cmd == "definecolor":
            pos = i
            if pos < n and s[pos] == "*":
                pos += 1
            while True:
                p2 = skip_ws(s, pos)
                if p2 < n and s[p2] == "[":
                    opt, p3 = consume_balanced(s, p2, "[", "]")
                    if opt is None:
                        break
                    pos = p3
                else:
                    break
            args_to_strip = 1
            if cmd in LAYOUT_2ARG_CMDS:
                args_to_strip = 2
            elif cmd == "definecolor":
                args_to_strip = 3
            for _ in range(args_to_strip):
                p2 = skip_ws(s, pos)
                if p2 < n and s[p2] == "{":
                    _, end_p = consume_balanced(s, p2, "{", "}")
                    pos = end_p
                    if cmd == "algref" and pos < n and s[pos] == "{":
                        _, end_p2 = consume_balanced(s, pos, "{", "}")
                        pos = end_p2
                else:
                    break
            out.append(" ")
            i = pos
            continue

        # Strip optional [...] options after commands like \block[...]{...} or \node[...]
        pos = i
        p2 = skip_ws(s, pos)
        if p2 < n and s[p2] == "[":
            opt, p3 = consume_balanced(s, p2, "[", "]")
            if opt is not None:
                pos = p3
        out.append(" ")
        i = pos

    cleaned = "".join(out)
    # Strip URLs / DOIs in plain text too
    cleaned = re.sub(r"https?://\S+", " ", cleaned)
    cleaned = re.sub(r"\b10\.\d{4,9}/\S+", " ", cleaned)
    cleaned = TEX_DIMEN_RE.sub(" ", cleaned)
    return cleaned


def audit_poster_numbers(root, poster_rel, text, manifest, disk_sha_cache):
    """Check every body number has a '% src: mates/...' comment on the line above, and verify src entries."""
    findings = []
    lines = text.splitlines()
    has_begin_doc = any(
        re.search(r"\\begin\s*\{document\}", strip_tex_comment(ln.rstrip("\r"))[0])
        for ln in lines
    )
    in_body = not has_begin_doc

    src_above_mates = []  # mates rels seen in current contiguous comment block immediately above

    for lno, raw in enumerate(lines, start=1):
        line = raw.rstrip("\r")
        code, comment = strip_tex_comment(line)

        if not in_body:
            if re.search(r"\\begin\s*\{document\}", code):
                in_body = True
            src_above_mates = []
            continue
        if re.search(r"\\end\s*\{document\}", code):
            break

        # Validate any % src: mates/... comment wherever it appears
        comment_mates = []
        if comment and re.match(r"^%\s*src:", comment):
            comment_mates = MATES_PATH_RE.findall(comment)
            for mrel in comment_mates:
                parts = PurePosixPath(mrel).parts
                if not mrel or mrel.startswith("/") or ".." in parts or "\\" in mrel:
                    findings.append(f"[invalid-src-path] {poster_rel}:{lno}: unsafe mates path 'mates/{mrel}'")
                    continue
                if mrel not in manifest:
                    findings.append(
                        f"[unregistered-evidence] {poster_rel}:{lno}: mates/{mrel} not in mates/MANIFEST.md"
                    )
                else:
                    mp = root / "mates" / mrel
                    if not mp.exists() and not mp.is_symlink():
                        findings.append(f"[missing-evidence-file] {poster_rel}:{lno}: mates/{mrel} missing on disk")
                    else:
                        if mrel not in disk_sha_cache:
                            disk_sha_cache[mrel] = sha256_file(mp, root=root)
                        man_sha = manifest[mrel].get("sha256", "").lower()
                        if man_sha and man_sha != "n/a" and disk_sha_cache[mrel] != man_sha:
                            findings.append(
                                f"[tampered-evidence] {poster_rel}:{lno}: mates/{mrel} disk sha256 != MANIFEST.md"
                            )

        # Pure comment line: accumulate src comments for the immediately following code line
        if not code.strip():
            if comment:
                if comment_mates:
                    src_above_mates.extend(comment_mates)
            else:
                # Blank line resets the immediately-above src comment
                src_above_mates = []
            continue

        # Code line: check for content numbers
        # Skip \maketitle or pure brace lines
        cleaned = strip_layout_for_number_scan(code)
        nums = NUM_RE.findall(cleaned)
        if nums and not src_above_mates:
            findings.append(
                f"[unsourced-number] {poster_rel}:{lno}: number(s) {', '.join(nums)} lack a "
                "'% src: mates/...' comment on the line above"
            )
        # Reset after consuming a code line (one % src: covers the line below it)
        src_above_mates = []

    return findings


def resolve_poster_graphic(root, poster_dir, gpaths, target):
    """Resolve an \\includegraphics target relative to poster_dir (plus gpaths) across supported extensions."""
    search_bases = [poster_dir]
    for gp in gpaths:
        search_bases.append(poster_dir / gp)

    t = target.strip()
    has_ext = PurePosixPath(t).suffix.lower() in SUPPORTED_GRAPHIC_EXTS
    for base in search_bases:
        cand_base = base / t
        candidates = [cand_base] if has_ext else [Path(str(cand_base) + ext) for ext in SUPPORTED_GRAPHIC_EXTS]
        for cand in candidates:
            if cand.exists() or cand.is_symlink():
                resolved = ensure_regular_file(cand, root=root)
                return resolved.relative_to(root).as_posix()
    return None


class _BboxHTMLParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.words = []
        self._cur = None
        self._buf = []

    def handle_starttag(self, tag, attrs):
        if tag.lower() == "word":
            attr_map = {k.lower(): v for k, v in attrs}
            self._cur = attr_map
            self._buf = []

    def handle_data(self, data):
        if self._cur is not None:
            self._buf.append(data)

    def handle_endtag(self, tag):
        if tag.lower() == "word" and self._cur is not None:
            text = "".join(self._buf).strip()
            if text:
                try:
                    ymin = float(self._cur["ymin"])
                    ymax = float(self._cur["ymax"])
                    xmin = float(self._cur.get("xmin", "0"))
                    self.words.append((ymax - ymin, text, xmin, ymin))
                except (KeyError, ValueError):
                    pass
            self._cur = None
            self._buf = []


def parse_bbox_words(xml_text):
    """Parse pdftotext -bbox XHTML/XML output into list of (height_pt, word, xMin, yMin)."""
    words = []
    cleaned = re.sub(r"<!DOCTYPE[^>]*>", "", xml_text, count=1, flags=re.IGNORECASE)
    try:
        elem_root = ET.fromstring(cleaned)
        for elem in elem_root.iter():
            local = elem.tag.rsplit("}", 1)[-1].lower()
            if local != "word":
                continue
            text = (elem.text or "").strip()
            if not text:
                continue
            try:
                ymin = float(elem.attrib["yMin"])
                ymax = float(elem.attrib["yMax"])
                xmin = float(elem.attrib.get("xMin", "0"))
                words.append((ymax - ymin, text, xmin, ymin))
            except (KeyError, ValueError):
                continue
        return words
    except ET.ParseError:
        parser = _BboxHTMLParser()
        parser.feed(xml_text)
        return parser.words


def run_poster_check(root, cycle, pdf_override):
    poster_dir = root / "cycls" / cycle / "poster"
    plan_path = poster_dir / "POSTER_PLAN.md"
    tex_path = poster_dir / "poster.tex"
    pdf_path = Path(pdf_override) if pdf_override else (root / "wkdrs/builds/poster/poster.pdf")
    if not pdf_path.is_absolute():
        pdf_path = (root / pdf_path).resolve()

    manifest = parse_manifest(root)
    disk_sha_cache = {}

    findings = []
    warnings = []
    degraded = []
    confirmed_dims_mm = None
    size_str = ""
    ori_str = ""
    size_confirmed = ""

    # 1. Check POSTER_PLAN.md
    if not plan_path.exists() and not plan_path.is_symlink():
        findings.append(f"[plan-missing] cycls/{cycle}/poster/POSTER_PLAN.md is absent")
    else:
        plan_text = safe_read_text(plan_path, root=root)
        fm = parse_frontmatter(plan_text)
        if fm is None:
            findings.append(f"[plan-no-frontmatter] cycls/{cycle}/poster/POSTER_PLAN.md lacks YAML frontmatter")
        else:
            size_str = fm.get("size", "")
            ori_str = fm.get("orientation", "")
            size_confirmed = fm.get("size_confirmed", "")
            if not size_str:
                findings.append("[plan-missing-field] POSTER_PLAN.md missing 'size:'")
            if ori_str.lower() not in ("portrait", "landscape"):
                findings.append(
                    f"[plan-missing-field] POSTER_PLAN.md 'orientation:' must be portrait or landscape (got {ori_str!r})"
                )
            if not size_confirmed:
                findings.append("[plan-missing-field] POSTER_PLAN.md missing 'size_confirmed:'")
            if size_str and ori_str.lower() in ("portrait", "landscape"):
                confirmed_dims_mm, dim_warn = parse_confirmed_dimensions_mm(size_str, ori_str)
                if confirmed_dims_mm is None:
                    findings.append(f"[plan-invalid-size] POSTER_PLAN.md: {dim_warn}")
                elif dim_warn:
                    findings.append(f"[plan-orientation-mismatch] POSTER_PLAN.md: {dim_warn}")

        ev_rows = parse_plan_evidence(plan_text)
        for lno, mrel, rec_sha in ev_rows:
            parts = PurePosixPath(mrel).parts
            if not mrel or mrel.startswith("/") or ".." in parts or "\\" in mrel:
                findings.append(f"[invalid-evidence-path] POSTER_PLAN.md:{lno}: unsafe path 'mates/{mrel}'")
                continue
            if not rec_sha:
                findings.append(f"[evidence-missing-sha] POSTER_PLAN.md:{lno}: mates/{mrel} lacks sha256:")
            if mrel not in manifest:
                findings.append(
                    f"[evidence-not-in-manifest] POSTER_PLAN.md:{lno}: mates/{mrel} not in mates/MANIFEST.md"
                )
                continue
            man_sha = manifest[mrel].get("sha256", "").lower()
            mp = root / "mates" / mrel
            if not mp.exists() and not mp.is_symlink():
                findings.append(f"[missing-evidence-file] POSTER_PLAN.md:{lno}: mates/{mrel} absent on disk")
                continue
            if mrel not in disk_sha_cache:
                disk_sha_cache[mrel] = sha256_file(mp, root=root)
            disk_sha = disk_sha_cache[mrel]

            if man_sha and man_sha != "n/a" and disk_sha != man_sha:
                findings.append(
                    f"[tampered-evidence] POSTER_PLAN.md:{lno}: mates/{mrel} disk sha256 ({disk_sha[:12]}) "
                    f"!= mates/MANIFEST.md ({man_sha[:12]})"
                )
            if rec_sha:
                if man_sha and man_sha != "n/a" and rec_sha != man_sha:
                    findings.append(
                        f"[evidence-manifest-sha-mismatch] POSTER_PLAN.md:{lno}: plan sha256 ({rec_sha[:12]}) "
                        f"!= MANIFEST.md ({man_sha[:12]}) for mates/{mrel}"
                    )
                if rec_sha != disk_sha:
                    findings.append(
                        f"[evidence-disk-sha-mismatch] POSTER_PLAN.md:{lno}: plan sha256 ({rec_sha[:12]}) "
                        f"!= disk sha256 ({disk_sha[:12]}) for mates/{mrel}"
                    )

    # 2. Check poster.tex
    poster_rel = f"cycls/{cycle}/poster/poster.tex"
    graphics_resolved = []
    if not tex_path.exists() and not tex_path.is_symlink():
        findings.append(f"[poster-tex-missing] {poster_rel} is absent")
    else:
        tex_text = safe_read_text(tex_path, root=root)
        todo_lines = find_typeset_todos(tex_text)
        for lno in todo_lines:
            findings.append(f"[todo-found] {poster_rel}:{lno}: typeset \\todo{{}} is forbidden on a poster")

        findings.extend(audit_poster_numbers(root, poster_rel, tex_text, manifest, disk_sha_cache))

        graphics, gpaths = extract_graphics_and_paths(tex_text)
        for lno, opts, target in graphics:
            if re.search(r"\b(?:trim|clip)\b", opts):
                warnings.append(
                    f"[graphic-transform] {poster_rel}:{lno}: \\includegraphics uses trim/clip ({opts!r}); "
                    "reuse figures unmodified"
                )
            resolved_rel = resolve_poster_graphic(root, poster_dir, gpaths, target)
            if resolved_rel is None:
                findings.append(
                    f"[missing-poster-graphic] {poster_rel}:{lno}: graphic '{target}' not found "
                    f"(checked {', '.join(SUPPORTED_GRAPHIC_EXTS)})"
                )
            else:
                graphics_resolved.append((lno, target, resolved_rel))
                if not resolved_rel.startswith("manus/figs/srcs/"):
                    findings.append(
                        f"[graphic-outside-srcs] {poster_rel}:{lno}: '{target}' resolved to '{resolved_rel}' "
                        "(poster figures must reuse manus/figs/srcs/ graphics)"
                    )

    # 3. Check compiled PDF via pdfinfo and pdftotext -bbox
    pdf_info_summary = "not checked"
    smallest_words = []
    word_stats = None

    if not pdf_path.exists() and not pdf_path.is_symlink():
        findings.append(f"[pdf-missing] compiled poster PDF not found at {pdf_path}")
    else:
        ensure_regular_file(pdf_path)

        # pdfinfo check
        if shutil.which("pdfinfo") is None:
            degraded.append("pdfinfo not installed — page count and physical sheet size not verified")
            pdf_info_summary = "degraded (pdfinfo absent)"
        else:
            res = subprocess.run(["pdfinfo", str(pdf_path)], capture_output=True, text=True, timeout=30)
            if res.returncode != 0:
                findings.append(f"[pdfinfo-error] pdfinfo failed on {pdf_path}: {res.stderr.strip()}")
            else:
                m_pages = re.search(r"^Pages:\s*(\d+)\s*$", res.stdout, flags=re.MULTILINE)
                m_size = re.search(
                    r"^Page size:\s*([0-9.]+)\s*x\s*([0-9.]+)\s*pts",
                    res.stdout,
                    flags=re.MULTILINE,
                )
                m_rot = re.search(r"^Page rot:\s*(-?\d+)\s*$", res.stdout, flags=re.MULTILINE)
                pages = int(m_pages.group(1)) if m_pages else None
                rot = int(m_rot.group(1)) % 360 if m_rot else 0
                if pages != 1:
                    findings.append(f"[pdf-page-count] expected 1 page, pdfinfo reported {pages}")
                if m_size:
                    w_pt = float(m_size.group(1))
                    h_pt = float(m_size.group(2))
                    if rot in (90, 270):
                        w_pt, h_pt = h_pt, w_pt
                    w_mm = w_pt * 25.4 / 72.0
                    h_mm = h_pt * 25.4 / 72.0
                    pdf_info_summary = f"{pages} page(s), {w_mm:.1f} x {h_mm:.1f} mm ({w_pt:.1f} x {h_pt:.1f} pts)"
                    if confirmed_dims_mm is not None:
                        exp_w, exp_h = confirmed_dims_mm
                        dw = abs(w_mm - exp_w)
                        dh = abs(h_mm - exp_h)
                        pdf_info_summary += f" [delta: {dw:.2f} x {dh:.2f} mm vs confirmed {exp_w:.1f} x {exp_h:.1f} mm]"
                        if dw > 1.0 or dh > 1.0:
                            findings.append(
                                f"[pdf-size-mismatch] rendered {w_mm:.1f} x {h_mm:.1f} mm differs from "
                                f"confirmed {exp_w:.1f} x {exp_h:.1f} mm by {dw:.2f} x {dh:.2f} mm (> 1.0 mm)"
                            )
                else:
                    findings.append(f"[pdfinfo-parse] could not parse Page size from pdfinfo output for {pdf_path}")

        # pdftotext -bbox check
        if shutil.which("pdftotext") is None:
            degraded.append("pdftotext not installed — text legibility (word bbox heights) not verified")
        else:
            res = subprocess.run(
                ["pdftotext", "-bbox", str(pdf_path), "-"],
                capture_output=True,
                text=True,
                timeout=30,
            )
            if res.returncode != 0:
                findings.append(f"[pdftotext-error] pdftotext -bbox failed on {pdf_path}: {res.stderr.strip()}")
            else:
                words = parse_bbox_words(res.stdout)
                if not words:
                    degraded.append(
                        "pdftotext -bbox extracted 0 words (text may be outlined/rasterized — Legible degraded)"
                    )
                else:
                    words.sort(key=lambda w: (w[0], w[1], w[3], w[2]))
                    smallest_words = words[:10]
                    heights = [w[0] for w in words]
                    word_stats = {
                        "count": len(words),
                        "min": heights[0],
                        "median": statistics.median(heights),
                        "max": heights[-1],
                    }
                    if heights[0] < FLOOR_SMALLEST_PT:
                        findings.append(
                            f"[legibility-below-floor] smallest word '{words[0][1]}' is {heights[0]:.1f} pt "
                            f"(< {FLOOR_SMALLEST_PT:.0f} pt smallest-text floor in references/poster-layout.md)"
                        )
                    if word_stats["median"] < FLOOR_BODY_PT:
                        warnings.append(
                            f"[legibility-body-floor] median word bbox height {word_stats['median']:.1f} pt "
                            f"is below {FLOOR_BODY_PT:.0f} pt body floor"
                        )
                    if word_stats["max"] < FLOOR_TITLE_PT:
                        warnings.append(
                            f"[legibility-title-floor] largest word bbox height {word_stats['max']:.1f} pt "
                            f"is below {FLOOR_TITLE_PT:.0f} pt takeaway/title floor "
                            "(bbox height reads slightly under nominal pt; verify title scale)"
                        )

    findings = sorted(set(findings))
    warnings = sorted(set(warnings))

    print(f"# Poster Check (cycle: {cycle})")
    print(
        f"Plan: size={size_str or '?'} | orientation={ori_str or '?'} | "
        f"size_confirmed={size_confirmed or 'UNCONFIRMED'}"
    )
    print(f"PDF ({pdf_path}): {pdf_info_summary}")
    print(f"Graphics resolved: {len(graphics_resolved)}")
    for lno, target, resolved_rel in graphics_resolved:
        print(f"  - poster.tex:{lno}: {target} -> {resolved_rel}")

    print("\n## Legibility (pdftotext -bbox vs poster-layout.md floors)")
    print(
        f"Floors: smallest >= {FLOOR_SMALLEST_PT:.0f} pt | body >= {FLOOR_BODY_PT:.0f} pt | "
        f"headers >= {FLOOR_HEADER_PT:.0f} pt | title/takeaway >= {FLOOR_TITLE_PT:.0f} pt"
    )
    if word_stats is None:
        print("(not measured)")
    else:
        print(
            f"Words: {word_stats['count']} | min={word_stats['min']:.1f} pt | "
            f"median={word_stats['median']:.1f} pt | max={word_stats['max']:.1f} pt"
        )
        print("10 smallest words:")
        for idx, (h_pt, word, x_pt, y_pt) in enumerate(smallest_words, start=1):
            flag = " [BELOW 20pt FLOOR]" if h_pt < FLOOR_SMALLEST_PT else ""
            print(f"  {idx:2d}. {h_pt:6.2f} pt  {word!r}  (x={x_pt:.1f}, y={y_pt:.1f}){flag}")

    if degraded:
        print("\n## Degraded checks")
        for item in degraded:
            print(f"- DEGRADED: {item}")

    if warnings:
        print("\n## Warnings")
        for item in warnings:
            print(f"- WARN: {item}")

    print(f"\n## Findings ({len(findings)})")
    if not findings:
        print("(none)")
    else:
        for item in findings:
            print(f"- {item}")

    return 2 if findings else 0


def build_parser():
    parser = argparse.ArgumentParser(
        prog="poster_check.py",
        description="Verify POSTER_PLAN.md, poster.tex, graphics, PDF size, and word legibility.",
    )
    parser.add_argument(
        "--cycle",
        default=None,
        help="Cycle name under cycls/<cycle>/ (default: active cycle: from notes/story.md).",
    )
    parser.add_argument(
        "--pdf",
        default=None,
        help="Path to compiled poster PDF (default: wkdrs/builds/poster/poster.pdf).",
    )
    return parser


def main(argv=None):
    args = build_parser().parse_args(argv)
    root = Path.cwd().resolve()
    if not (root / "manus").is_dir():
        print("error: run from the paper root (manus/ absent)", file=sys.stderr)
        return 1
    try:
        cycle = resolve_cycle(root, args.cycle)
        return run_poster_check(root, cycle, args.pdf)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
