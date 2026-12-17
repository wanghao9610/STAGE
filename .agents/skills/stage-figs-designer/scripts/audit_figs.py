#!/usr/bin/env python3
"""Read-only figure inventory, render-hash, evidence-fingerprint, and include audit.

Run from the paper root. Strictly read-only on repository files.

Audits notes/outline.md (`## Figures`) against manus/figs/, manus/figs/srcs/,
mates/MANIFEST.md (and disk SHA-256), manus/main.tex, and manus/secs/*.tex:
  - orphan rendered graphics and unplanned figure files
  - missing figure .tex files, sources, renders, and PPTX companions
  - .pptx + .sources.md + .render.yml hash verification (and .render.yml for .py/.tex if present)
  - sha256 verification of % src: / # src: / <!-- src: anchors vs MANIFEST.md and disk bytes
  - unplanned \\input{figs/...} and \\includegraphics in manus/main.tex and manus/secs/
  - <nn>_ key mismatches against outline Section and including file

Exit codes: 0 = clean, 2 = findings/drift, 1 = error.
"""

import argparse
import hashlib
import os
from pathlib import Path, PurePosixPath
import re
import stat
import sys


GRAPHIC_EXTS = (".pdf", ".png", ".jpg", ".jpeg", ".eps", ".svg", ".mps")
EDITABLE_EXTS = (".pptx", ".py", ".tex", ".drawio")
HTML_SRC_RE = re.compile(r"<!--\s*src:\s*(.*?)-->")
LINE_SRC_RE = re.compile(r"(?:%|#)\s*src:\s*(.*)$")
MATES_PATH_RE = re.compile(r"mates/([^\s#>,;`'\"()]+)")
SHA_RE = re.compile(r"\bsha256:\s*([0-9a-fA-F]{64}|n/a|[^\s,;]+)", flags=re.IGNORECASE)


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


def parse_flat_yml(text):
    data = {}
    for raw in text.splitlines():
        line = raw.rstrip("\r").strip()
        if not line or line.startswith("#") or line == "---":
            continue
        m = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", line)
        if m:
            data[m.group(1).lower()] = strip_yaml_value(m.group(2))
    return data


def split_md_row(line):
    stripped = line.strip()
    if not stripped.startswith("|"):
        return None
    parts = re.split(r"(?<!\\)\|", stripped)
    if parts and parts[0].strip() == "":
        parts = parts[1:]
    if parts and parts[-1].strip() == "":
        parts = parts[:-1]
    return [p.replace("\\|", "|").strip() for p in parts]


def is_md_separator(cells):
    return bool(cells) and all(re.fullmatch(r":?-{1,}:?", c.strip()) for c in cells)


def parse_outline(text):
    """Parse ## Sections and ## Figures tables from notes/outline.md."""
    sections = []
    figures = []
    cur_section = ""
    headers = None

    for raw in text.splitlines():
        line = raw.rstrip("\r")
        m_h = re.match(r"^##\s+(.*)$", line)
        if m_h:
            cur_section = m_h.group(1).strip().lower()
            headers = None
            continue
        cells = split_md_row(line)
        if cells is None:
            headers = None
            continue
        if is_md_separator(cells):
            continue
        if headers is None:
            headers = [c.strip().lower() for c in cells]
            continue
        row = {headers[i]: cells[i] for i in range(min(len(headers), len(cells)))}
        if cur_section.startswith("sections"):
            sections.append(row)
        elif cur_section.startswith("figures"):
            figures.append(row)
    return sections, figures


def parse_manifest(root):
    """Parse mates/MANIFEST.md into {rel_under_mates: {sha256, source_type}}."""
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


def strip_tex_comment(line):
    bs = 0
    for idx, ch in enumerate(line):
        if ch == "%" and bs % 2 == 0:
            return line[:idx], True
        bs = bs + 1 if ch == "\\" else 0
    return line, False


def build_tex_stream(text):
    chunks = []
    line_starts = []
    offset = 0
    prev_comment = False
    for idx, raw in enumerate(text.splitlines(), start=1):
        code, had_comment = strip_tex_comment(raw.rstrip("\r"))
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


def extract_tex_commands(text):
    """Extract (inputs, graphics, has_inline_drawing) from comment-stripped TeX."""
    stream, line_starts = build_tex_stream(text)
    inputs = []    # (line_no, target)
    graphics = []  # (line_no, target)
    has_inline = bool(re.search(r"\\begin\s*\{(?:tikzpicture|pgfpicture|picture)\}", stream))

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
        if cmd not in ("input", "include", "includegraphics"):
            continue
        pos = i
        if pos < n and stream[pos] == "*":
            pos += 1
        while True:
            p2 = skip_ws(stream, pos)
            if p2 < n and stream[p2] == "[":
                opt, p3 = consume_balanced(stream, p2, "[", "]")
                if opt is None:
                    break
                pos = p3
            else:
                break
        p2 = skip_ws(stream, pos)
        if p2 >= n or stream[p2] != "{":
            continue
        arg, end_pos = consume_balanced(stream, p2, "{", "}")
        if arg is None:
            continue
        lno = offset_to_line(line_starts, cmd_start)
        target = re.sub(r"\s+", " ", arg).strip()
        if cmd in ("input", "include"):
            inputs.append((lno, target))
        else:
            graphics.append((lno, target))
        i = end_pos
    return inputs, graphics, has_inline


def build_section_key_resolver(section_rows):
    """Build lookup helpers from notes/outline.md ## Sections rows."""
    exact = {
        "main.tex": "00",
        "manus/main.tex": "00",
        "main": "00",
        "00": "00",
        "0": "00",
        "00_abstract": "00",
        "00_abstract.tex": "00",
        "teaser": "00",
    }
    title_pairs = []
    for row in section_rows:
        num = row.get("#", "").strip().strip("`")
        fcell = row.get("file", "").strip().strip("`")
        title = row.get("title", "").strip().strip("`")
        key = None
        m_f = re.search(r"(?:^|/)(\d{2})_[^/]+\.tex$", fcell)
        if m_f:
            key = m_f.group(1)
        elif re.fullmatch(r"\d{1,2}", num):
            key = f"{int(num):02d}"
        if not key:
            continue
        if num:
            exact[num.lower()] = key
            if re.fullmatch(r"\d{1,2}", num):
                exact[str(int(num))] = key
                exact[f"{int(num):02d}"] = key
                exact[f"§{int(num)}"] = key
                exact[f"§{int(num):02d}"] = key
        if fcell:
            exact[fcell.lower()] = key
            base = PurePosixPath(fcell).name.lower()
            exact[base] = key
            stem = base[:-4] if base.endswith(".tex") else base
            exact[stem] = key
            if "_" in stem:
                exact[stem.split("_", 1)[1]] = key
        if title:
            exact[title.lower()] = key
            title_pairs.append((title.lower(), key))

    def resolve(section_cell):
        s = section_cell.strip().strip("`").strip()
        if not s:
            return None
        low = s.lower()
        if low in exact:
            return exact[low]
        # Leading section prefix like "03_method", "§3 Method", "Section 3", "3 (Method)"
        m_lead = re.match(r"^(?:section\s+|sec\.?\s+|§\s*)?(\d{1,2})(?:[_:\s\-–—(]|$)", low)
        if m_lead:
            return f"{int(m_lead.group(1)):02d}"
        # Substring title match (unambiguous)
        matches = {key for title, key in title_pairs if low in title or title in low}
        if len(matches) == 1:
            return next(iter(matches))
        return None

    return resolve


def normalize_fig_file(cell):
    s = cell.strip().strip("`").strip()
    if not s:
        return ""
    s = s.lstrip("./")
    if s.startswith("manus/figs/"):
        return s
    if s.startswith("figs/"):
        return "manus/" + s
    if "/" not in s:
        return "manus/figs/" + (s if s.endswith(".tex") else s + ".tex")
    return s


def normalize_source_path(cell):
    s = cell.strip().strip("`").strip()
    if not s or s in ("—", "-", "none", "n/a"):
        return ""
    s = s.lstrip("./")
    if s.startswith("figs/srcs/"):
        return "manus/" + s
    return s


def file_stem_and_key(rel_path):
    name = PurePosixPath(rel_path).name
    stem = name[:-4] if name.endswith(".tex") else name.split(".", 1)[0]
    m = re.match(r"^(\d{2})_", stem)
    return stem, (m.group(1) if m else None)


def audit_src_anchors(root, rel_path, manifest, disk_sha_cache, require_sha):
    """Audit % src: / # src: / <!-- src: anchors in one file. Returns (findings, unchecked)."""
    findings = []
    unchecked = []
    text = safe_read_text(root / rel_path, root=root)

    for lno, raw in enumerate(text.splitlines(), start=1):
        line = raw.rstrip("\r")
        payloads = [m.group(1) for m in HTML_SRC_RE.finditer(line)]
        if not payloads:
            m = LINE_SRC_RE.search(line)
            if m:
                payloads.append(m.group(1))
        for payload in payloads:
            mates_rels = MATES_PATH_RE.findall(payload)
            if not mates_rels:
                continue
            m_sha = SHA_RE.search(payload)
            recorded_sha = m_sha.group(1).lower() if m_sha else None

            for mrel in mates_rels:
                parts = PurePosixPath(mrel).parts
                if not mrel or mrel.startswith("/") or ".." in parts or "\\" in mrel:
                    findings.append(f"[invalid-src-path] {rel_path}:{lno}: unsafe mates path 'mates/{mrel}'")
                    continue
                if mrel not in manifest:
                    findings.append(
                        f"[unregistered-evidence] {rel_path}:{lno}: mates/{mrel} is not registered in mates/MANIFEST.md"
                    )
                    continue
                disk_path = root / "mates" / mrel
                if not disk_path.exists() and not disk_path.is_symlink():
                    findings.append(
                        f"[missing-evidence-file] {rel_path}:{lno}: mates/{mrel} is missing on disk"
                    )
                    continue
                if mrel not in disk_sha_cache:
                    disk_sha_cache[mrel] = sha256_file(disk_path, root=root)
                disk_sha = disk_sha_cache[mrel]
                man_sha = manifest[mrel].get("sha256", "").lower()

                if man_sha and man_sha != "n/a" and disk_sha != man_sha:
                    findings.append(
                        f"[tampered-evidence] {rel_path}:{lno}: mates/{mrel} disk sha256 ({disk_sha[:12]}) "
                        f"disagrees with mates/MANIFEST.md ({man_sha[:12]})"
                    )

                if recorded_sha is not None:
                    if man_sha and man_sha != "n/a" and recorded_sha != man_sha:
                        findings.append(
                            f"[evidence-sha-mismatch] {rel_path}:{lno}: recorded sha256 ({recorded_sha[:12]}) "
                            f"!= MANIFEST.md ({man_sha[:12]}) for mates/{mrel} — rebuild figure and demote row to draft"
                        )
                    elif recorded_sha != disk_sha:
                        findings.append(
                            f"[evidence-disk-sha-mismatch] {rel_path}:{lno}: recorded sha256 ({recorded_sha[:12]}) "
                            f"!= disk sha256 ({disk_sha[:12]}) for mates/{mrel}"
                        )
                elif require_sha:
                    unchecked.append(f"{rel_path}:{lno}: mates/{mrel} has no recorded sha256: (unchecked)")
    return findings, unchecked


def find_rendered_graphics_for_stem(srcs_dir, stem):
    if not srcs_dir.is_dir():
        return []
    found = []
    for ext in GRAPHIC_EXTS:
        cand = srcs_dir / (stem + ext)
        if cand.exists() or cand.is_symlink():
            found.append(cand)
    return found


def resolve_graphic_target(root, target):
    t = target.lstrip("./")
    candidates = []
    if t.startswith("figs/srcs/"):
        base = root / "manus" / t
    elif "/" not in t:
        base = root / "manus/figs/srcs" / t
    else:
        base = root / "manus" / t
    if base.suffix.lower() in GRAPHIC_EXTS:
        candidates.append(base)
    else:
        for ext in GRAPHIC_EXTS:
            candidates.append(Path(str(base) + ext))
    for cand in candidates:
        if cand.exists() or cand.is_symlink():
            ensure_regular_file(cand, root=root)
            return cand.relative_to(root).as_posix()
    return None


def check_render_yml(root, render_yml_path, expected_src_path, default_pdf_path):
    """Verify source_sha256 and output_sha256 in a .render.yml file."""
    findings = []
    rel_yml = render_yml_path.relative_to(root).as_posix()
    meta = parse_flat_yml(safe_read_text(render_yml_path, root=root))
    rec_src = meta.get("source_sha256", "").lower()
    rec_out = meta.get("output_sha256", "").lower()

    out_rel = meta.get("output", "")
    if out_rel:
        out_path = root / out_rel if out_rel.startswith("manus/") else render_yml_path.parent / out_rel
    else:
        out_path = default_pdf_path

    if not rec_src:
        findings.append(f"[render-missing-hash] {rel_yml}: missing source_sha256")
    elif not expected_src_path.exists() and not expected_src_path.is_symlink():
        findings.append(f"[missing-source] {rel_yml}: source {expected_src_path.relative_to(root).as_posix()} absent")
    else:
        actual_src = sha256_file(expected_src_path, root=root)
        if rec_src != actual_src:
            findings.append(
                f"[render-source-hash-mismatch] {rel_yml}: source_sha256 ({rec_src[:12]}) != "
                f"{expected_src_path.relative_to(root).as_posix()} ({actual_src[:12]})"
            )

    if not rec_out:
        findings.append(f"[render-missing-hash] {rel_yml}: missing output_sha256")
    elif not out_path.exists() and not out_path.is_symlink():
        findings.append(f"[missing-render] {rel_yml}: rendered output {out_path.relative_to(root).as_posix()} absent")
    else:
        actual_out = sha256_file(out_path, root=root)
        if rec_out != actual_out:
            findings.append(
                f"[render-output-hash-mismatch] {rel_yml}: output_sha256 ({rec_out[:12]}) != "
                f"{out_path.relative_to(root).as_posix()} ({actual_out[:12]})"
            )
    return findings


def run_audit(root):
    outline_path = root / "notes/outline.md"
    if not outline_path.exists() and not outline_path.is_symlink():
        raise FileNotFoundError("notes/outline.md is absent (route to stage-outl-planner)")

    outline_text = safe_read_text(outline_path, root=root)
    section_rows, figure_rows = parse_outline(outline_text)
    resolve_section_key = build_section_key_resolver(section_rows)
    manifest = parse_manifest(root)
    disk_sha_cache = {}

    figs_dir = root / "manus/figs"
    srcs_dir = root / "manus/figs/srcs"

    findings = []
    unchecked_notes = []
    row_reports = []
    audited_src_files = set()

    planned_files = {}   # canonical manus/figs/<stem>.tex -> row
    planned_stems = {}   # stem -> row
    mates_origin_stems = set()

    for row in figure_rows:
        fid = row.get("id", "").strip().strip("`") or "?"
        file_rel = normalize_fig_file(row.get("file", ""))
        section_cell = row.get("section", "").strip()
        source_rel = normalize_source_path(row.get("source", ""))
        status = row.get("status", "").strip().strip("`").lower()
        row_issues = []

        if not file_rel:
            issue = f"[missing-outline-file] {fid}: empty File column in notes/outline.md"
            findings.append(issue)
            row_reports.append((fid, "(empty)", status, [issue]))
            continue

        stem, actual_key = file_stem_and_key(file_rel)
        planned_files[file_rel] = row
        planned_stems[stem] = row

        # 1. Section key check
        expected_key = resolve_section_key(section_cell)
        if expected_key is None:
            row_issues.append(
                f"[unknown-section] {fid} ({file_rel}): Section '{section_cell}' did not resolve to a section key"
            )
        elif actual_key != expected_key:
            row_issues.append(
                f"[section-key-mismatch] {fid} ({file_rel}): key '{actual_key or '?'}' != "
                f"expected '{expected_key}' for Section '{section_cell}'"
            )

        # 2. Figure .tex file & source checks when status != planned
        fig_path = root / file_rel
        fig_exists = fig_path.exists() or fig_path.is_symlink()
        has_inline_drawing = False
        if fig_exists:
            fig_text = safe_read_text(fig_path, root=root)
            _, fig_graphics, has_inline_drawing = extract_tex_commands(fig_text)
            f_src_issues, _ = audit_src_anchors(root, file_rel, manifest, disk_sha_cache, require_sha=False)
            row_issues.extend(f_src_issues)
            audited_src_files.add(file_rel)
            if not fig_graphics and not has_inline_drawing and status != "planned":
                row_issues.append(f"[figure-without-graphic] {fid} ({file_rel}): no \\includegraphics or inline drawing")
            for g_lno, g_target in fig_graphics:
                resolved_g = resolve_graphic_target(root, g_target)
                if resolved_g is None:
                    row_issues.append(
                        f"[missing-render] {fid} ({file_rel}:{g_lno}): graphic '{g_target}' not found under manus/figs/srcs/"
                    )
                else:
                    g_stem = PurePosixPath(resolved_g).stem
                    if g_stem != stem:
                        row_issues.append(
                            f"[graphic-name-mismatch] {fid} ({file_rel}:{g_lno}): includes '{resolved_g}' "
                            f"whose stem '{g_stem}' != figure stem '{stem}'"
                        )
        elif status != "planned":
            row_issues.append(f"[missing-file] {fid}: {file_rel} absent on disk (status: {status})")

        # 3. Source checks
        if source_rel.startswith("mates/"):
            mates_key = source_rel[len("mates/"):]
            mates_origin_stems.add(stem)
            if mates_key not in manifest:
                row_issues.append(
                    f"[unregistered-mates-source] {fid}: {source_rel} is not in mates/MANIFEST.md"
                )
            else:
                mpath = root / source_rel
                if not mpath.exists() and not mpath.is_symlink():
                    if status != "planned":
                        row_issues.append(f"[missing-source] {fid}: {source_rel} absent on disk")
                else:
                    if mates_key not in disk_sha_cache:
                        disk_sha_cache[mates_key] = sha256_file(mpath, root=root)
                    man_sha = manifest[mates_key].get("sha256", "").lower()
                    if man_sha and man_sha != "n/a" and disk_sha_cache[mates_key] != man_sha:
                        row_issues.append(
                            f"[tampered-evidence] {fid}: {source_rel} disk sha256 != mates/MANIFEST.md"
                        )
        elif source_rel:
            src_path = root / source_rel
            src_exists = src_path.exists() or src_path.is_symlink()
            if source_rel.startswith("manus/figs/srcs/"):
                src_stem = PurePosixPath(source_rel).name.split(".", 1)[0]
                if src_stem != stem:
                    row_issues.append(
                        f"[source-name-mismatch] {fid}: Source '{source_rel}' stem '{src_stem}' != '{stem}'"
                    )
            if not src_exists and status != "planned":
                row_issues.append(f"[missing-source] {fid}: {source_rel} absent on disk (status: {status})")

            # PPTX pipeline checks
            if source_rel.endswith(".pptx") and (status != "planned" or src_exists):
                sources_md = srcs_dir / f"{stem}.sources.md"
                render_yml = srcs_dir / f"{stem}.render.yml"
                pdf_path = srcs_dir / f"{stem}.pdf"
                if not sources_md.exists() and not sources_md.is_symlink():
                    row_issues.append(
                        f"[missing-pptx-companion] {fid}: manus/figs/srcs/{stem}.sources.md is missing"
                    )
                else:
                    s_rel = sources_md.relative_to(root).as_posix()
                    s_issues, s_unchk = audit_src_anchors(root, s_rel, manifest, disk_sha_cache, require_sha=True)
                    row_issues.extend(s_issues)
                    unchecked_notes.extend(s_unchk)
                    audited_src_files.add(s_rel)
                if not render_yml.exists() and not render_yml.is_symlink():
                    row_issues.append(
                        f"[missing-pptx-companion] {fid}: manus/figs/srcs/{stem}.render.yml is missing"
                    )
                else:
                    row_issues.extend(check_render_yml(root, render_yml, src_path, pdf_path))

            # Legacy .py / .tex / .drawio source checks
            elif source_rel.endswith((".py", ".tex", ".drawio")):
                leftover_pptx = srcs_dir / f"{stem}.pptx"
                render_yml = srcs_dir / f"{stem}.render.yml"
                pdf_path = srcs_dir / f"{stem}.pdf"
                if leftover_pptx.exists() or leftover_pptx.is_symlink():
                    row_issues.append(
                        f"[leftover-pptx] {fid}: legacy source {source_rel} has leftover manus/figs/srcs/{stem}.pptx"
                    )
                if src_exists:
                    s_issues, s_unchk = audit_src_anchors(root, source_rel, manifest, disk_sha_cache, require_sha=True)
                    row_issues.extend(s_issues)
                    unchecked_notes.extend(s_unchk)
                    audited_src_files.add(source_rel)
                if (
                    source_rel.endswith((".py", ".tex"))
                    and (render_yml.exists() or render_yml.is_symlink())
                    and not (leftover_pptx.exists() or leftover_pptx.is_symlink())
                ):
                    row_issues.extend(check_render_yml(root, render_yml, src_path, pdf_path))
                if status in ("draft", "final") and not has_inline_drawing:
                    if not find_rendered_graphics_for_stem(srcs_dir, stem):
                        row_issues.append(
                            f"[missing-render] {fid}: no rendered graphic under manus/figs/srcs/{stem}.* (status: {status})"
                        )
        elif status != "planned":
            row_issues.append(f"[missing-source] {fid}: empty Source column (status: {status})")

        findings.extend(row_issues)
        row_reports.append((fid, file_rel, status, row_issues))

    # 4. Scan disk manus/figs/*.tex for unplanned figure files
    disk_fig_tex = []
    if figs_dir.exists() or figs_dir.is_symlink():
        if not figs_dir.is_dir():
            raise ValueError("not a directory: manus/figs")
        for entry in sorted(os.scandir(figs_dir), key=lambda e: e.name):
            if entry.name.startswith(".") or not entry.name.endswith(".tex"):
                continue
            p = Path(entry.path)
            if p.is_dir():
                continue
            ensure_regular_file(p, root=root)
            rel = p.relative_to(root).as_posix()
            disk_fig_tex.append(rel)
            if rel not in planned_files:
                findings.append(f"[unplanned-figure-file] {rel}: present on disk with no row in notes/outline.md")
            if rel not in audited_src_files:
                f_issues, _ = audit_src_anchors(root, rel, manifest, disk_sha_cache, require_sha=False)
                findings.extend(f_issues)
                audited_src_files.add(rel)

    # 5. Scan disk manus/figs/srcs/ for orphan graphics and unaudited source maps
    disk_graphics = []
    disk_editables_by_stem = set()
    if srcs_dir.exists() or srcs_dir.is_symlink():
        if not srcs_dir.is_dir():
            raise ValueError("not a directory: manus/figs/srcs")
        entries = sorted(os.scandir(srcs_dir), key=lambda e: e.name)
        for entry in entries:
            if entry.name.startswith("."):
                continue
            p = Path(entry.path)
            if p.is_dir():
                continue
            ensure_regular_file(p, root=root)
            low = entry.name.lower()
            stem = entry.name.split(".", 1)[0]
            if any(low.endswith(ext) for ext in EDITABLE_EXTS):
                disk_editables_by_stem.add(stem)

        manifest_basenames = {PurePosixPath(k).name for k in manifest}
        for entry in entries:
            if entry.name.startswith("."):
                continue
            p = Path(entry.path)
            if p.is_dir():
                continue
            rel = p.relative_to(root).as_posix()
            low = entry.name.lower()
            stem = entry.name.split(".", 1)[0]

            # Audit any extra .sources.md / .py / .tex / .drawio not already checked via outline rows
            if (low.endswith(".sources.md") or any(low.endswith(ext) for ext in (".py", ".tex", ".drawio"))) and rel not in audited_src_files:
                s_issues, s_unchk = audit_src_anchors(root, rel, manifest, disk_sha_cache, require_sha=True)
                findings.extend(s_issues)
                unchecked_notes.extend(s_unchk)
                audited_src_files.add(rel)

            if any(low.endswith(ext) for ext in GRAPHIC_EXTS):
                disk_graphics.append(rel)
                has_local_origin = stem in disk_editables_by_stem
                has_mates_origin = (stem in mates_origin_stems) or (entry.name in manifest_basenames)
                if not has_local_origin and not has_mates_origin:
                    findings.append(
                        f"[orphan-graphic] {rel}: no local editable source ({stem}.{{pptx,py,tex,drawio}}) "
                        "and no registered mates/MANIFEST.md origin"
                    )
                if stem not in planned_stems:
                    findings.append(
                        f"[unplanned-graphic] {rel}: stem '{stem}' has no row in notes/outline.md"
                    )

    # 6. Scan manus/main.tex and manus/secs/*.tex for unplanned \input{figs/...} and \includegraphics
    scan_tex = []
    main_tex = root / "manus/main.tex"
    if main_tex.exists() or main_tex.is_symlink():
        ensure_regular_file(main_tex, root=root)
        scan_tex.append(("manus/main.tex", "00"))
    secs_dir = root / "manus/secs"
    if secs_dir.exists() or secs_dir.is_symlink():
        if not secs_dir.is_dir():
            raise ValueError("not a directory: manus/secs")
        for entry in sorted(os.scandir(secs_dir), key=lambda e: e.name):
            if entry.name.startswith(".") or not entry.name.endswith(".tex"):
                continue
            p = Path(entry.path)
            if p.is_dir():
                continue
            ensure_regular_file(p, root=root)
            m_k = re.match(r"^(\d{2})_", entry.name)
            scan_tex.append((p.relative_to(root).as_posix(), m_k.group(1) if m_k else None))

    for rel, includer_key in scan_tex:
        text = safe_read_text(root / rel, root=root)
        inputs, graphics, _ = extract_tex_commands(text)
        for lno, target in inputs:
            t = target.lstrip("./")
            if not (t.startswith("figs/") or t.startswith("manus/figs/")):
                continue
            norm_fig = t if t.startswith("manus/") else "manus/" + t
            if not norm_fig.endswith(".tex"):
                norm_fig += ".tex"
            if norm_fig not in planned_files:
                findings.append(
                    f"[unplanned-input] {rel}:{lno}: \\input{{{target}}} has no row in notes/outline.md"
                )
            _, tgt_key = file_stem_and_key(norm_fig)
            if includer_key and tgt_key and tgt_key != includer_key:
                findings.append(
                    f"[includer-key-mismatch] {rel}:{lno}: \\input{{{target}}} has key '{tgt_key}', "
                    f"expected includer key '{includer_key}'"
                )

        for lno, target in graphics:
            t = target.lstrip("./")
            base = PurePosixPath(t).name
            stem = base.split(".", 1)[0]
            if stem not in planned_stems:
                findings.append(
                    f"[unplanned-includegraphics] {rel}:{lno}: \\includegraphics{{{target}}} has no row in notes/outline.md"
                )
            m_k = re.match(r"^(\d{2})_", stem)
            if includer_key and m_k and m_k.group(1) != includer_key:
                findings.append(
                    f"[includer-key-mismatch] {rel}:{lno}: \\includegraphics{{{target}}} has key '{m_k.group(1)}', "
                    f"expected includer key '{includer_key}'"
                )

    # Deduplicate while keeping deterministic sorted order
    findings = sorted(set(findings))
    unchecked_notes = sorted(set(unchecked_notes))

    print("# Figure Audit")
    print(
        f"Summary: {len(figure_rows)} outline row(s), {len(disk_fig_tex)} manus/figs/*.tex, "
        f"{len(disk_graphics)} graphic(s) in manus/figs/srcs/, "
        f"{len(findings)} finding(s), {len(unchecked_notes)} unchecked src line(s)"
    )

    print("\n## Outline rows")
    if not row_reports:
        print("(none)")
    else:
        for fid, file_rel, status, r_issues in row_reports:
            verdict = "ok" if not r_issues else f"{len(r_issues)} issue(s)"
            print(f"- {fid}: {file_rel} (status: {status or '?'}) -> {verdict}")

    print("\n## Findings")
    if not findings:
        print("(none)")
    else:
        for item in findings:
            print(f"- {item}")

    if unchecked_notes:
        print("\n## Unchecked src entries (no sha256 recorded)")
        for item in unchecked_notes:
            print(f"- {item}")

    return 2 if findings else 0


def build_parser():
    parser = argparse.ArgumentParser(
        prog="audit_figs.py",
        description="Read-only audit of notes/outline.md Figures against manus/figs/, manus/figs/srcs/, mates/MANIFEST.md, and manuscript includes.",
    )
    return parser


def main(argv=None):
    build_parser().parse_args(argv)
    root = Path.cwd().resolve()
    if not (root / "manus").is_dir():
        print("error: run from the paper root (manus/ absent)", file=sys.stderr)
        return 1
    try:
        return run_audit(root)
    except (OSError, ValueError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
