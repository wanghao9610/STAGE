#!/usr/bin/env python3
"""Deterministic citation extraction, BibTeX hygiene, note resolution, and audit freshness.

Run from the paper root. Strictly read-only on repository files.

Subcommands:
  scan [--section <tex-path> ...]
      Extract all TeX citations, parse manus/bibs/reference.bib, check bib hygiene,
      resolve reading notes (notes/refs/ and MANIFEST-registered mates/*/metds/refs/),
      and group citing sentences by bibkey with note path and depth.
  snapshot
      Print one `inputs_sha256: v1:<sha256>` frontmatter line binding a CITES audit
      to current manuscript, bibliography, reading notes, and registered mates refs.
  check [report ...] [--has-current-all]
      Verify CITES_*.md reports against current inputs.

Exit codes: 0 = clean/ok/current, 2 = findings/stale, 1 = error/unknown.
"""

import argparse
from collections import defaultdict
import fnmatch
import hashlib
import os
from pathlib import Path, PurePosixPath
import re
import stat
import sys


# Natbib / TeX commands starting with \cite or \Cite that do NOT take citekeys.
NON_KEY_CITE_COMMANDS = frozenset({
    "citetext",
    "citestyle",
    "citesetup",
    "citeform",
    "citeleft",
    "citeright",
    "citemid",
    "citepunct",
    "citecolor",
    "citenumber",
    "citeindex",
})

# Macros that define/redefine commands rather than invoking a citation.
DEF_PREFIX_RE = re.compile(
    r"\\(?:new|renew|provide)command\*?\s*\{?\s*$"
    r"|\\Declare(?:Robust)?Command\*?\s*\{?\s*$"
    r"|\\(?:g|e|x)?def\s*$"
    r"|\\let\s*$"
)

# Required BibTeX fields per entry type. Tuples indicate "at least one of".
REQUIRED_FIELDS = {
    "article": ("author", "title", "journal", "year"),
    "inproceedings": ("author", "title", "booktitle", "year"),
    "conference": ("author", "title", "booktitle", "year"),
    "incollection": ("author", "title", "booktitle", "publisher", "year"),
    "book": (("author", "editor"), "title", "publisher", "year"),
    "inbook": (("author", "editor"), "title", ("chapter", "pages"), "publisher", "year"),
    "phdthesis": ("author", "title", "school", "year"),
    "mastersthesis": ("author", "title", "school", "year"),
    "techreport": ("author", "title", "institution", "year"),
    "proceedings": ("title", "year"),
    "booklet": ("title",),
    "manual": ("title",),
    "unpublished": ("author", "title", "note"),
    "misc": ("author", "title", "year"),
}


def _raise_walk_error(error):
    raise error


def ensure_regular_file(path, root=None):
    """Validate path exists, stays under root (if given), and is a regular file (never blocks on FIFO)."""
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


def file_digest(root, rel):
    path = root / rel
    if not path.exists() and not path.is_symlink():
        return "missing"
    path.resolve().relative_to(root)
    if not stat.S_ISREG(path.stat().st_mode):
        raise ValueError(f"not a regular file: {rel}")
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def strip_yaml_value(raw):
    """Strip inline YAML '#' comments (outside quotes) and surrounding quotes."""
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
    """Parse leading YAML frontmatter into a dict of scalar fields (lowercase keys)."""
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


def report_fields(path):
    """Read scope and inputs_sha256 from a report's frontmatter, stripping '#' comments."""
    ensure_regular_file(path)
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    if not lines or lines[0].rstrip(" \t\r") != "---":
        raise ValueError("report has no frontmatter")
    fields = {}
    for raw in lines[1:]:
        line = raw.rstrip("\r")
        if line.rstrip(" \t") == "---":
            return fields
        m = re.match(r"^(scope|inputs_sha256):\s*(.*)$", line)
        if m:
            key = m.group(1)
            if key in fields:
                raise ValueError(f"duplicate {key}")
            fields[key] = strip_yaml_value(m.group(2))
    raise ValueError("report frontmatter is not closed")


def strip_tex_comment(line):
    """Strip TeX comment from first '%' preceded by an even run of backslashes."""
    bs = 0
    for idx, ch in enumerate(line):
        if ch == "%" and bs % 2 == 0:
            return line[:idx], True
        bs = bs + 1 if ch == "\\" else 0
    return line, False


def parse_manifest_entries(root):
    """Return sorted list of manifest-registered relative paths under mates/ (without 'mates/' prefix)."""
    manifest = root / "mates/MANIFEST.md"
    if not manifest.exists() and not manifest.is_symlink():
        return []
    text = safe_read_text(manifest, root=root)
    entries = []
    for raw in text.splitlines():
        line = raw.rstrip("\r")
        if not line.startswith("## "):
            continue
        key = line[3:].strip()
        parts = PurePosixPath(key).parts
        if not key or key.startswith("/") or ".." in parts or "\\" in key:
            raise ValueError(f"invalid manifest path: {key!r}")
        entries.append(key)
    return sorted(set(entries))


def collect_manuscript_tex(root):
    """Collect manus/main.tex, manus/secs/*.tex, manus/tabs/*.tex, manus/figs/*.tex (never stys/ or figs/srcs/)."""
    files = []
    main = root / "manus/main.tex"
    if main.exists() or main.is_symlink():
        ensure_regular_file(main, root=root)
        files.append("manus/main.tex")
    for subdir, recursive in (("secs", True), ("tabs", True), ("figs", False)):
        base = root / "manus" / subdir
        if not base.exists() and not base.is_symlink():
            continue
        if not base.is_dir():
            raise ValueError(f"not a directory: manus/{subdir}")
        if recursive:
            for dirpath, dirnames, filenames in os.walk(base, onerror=_raise_walk_error):
                dirnames[:] = sorted(d for d in dirnames if not d.startswith("."))
                for name in sorted(filenames):
                    if name.startswith(".") or not fnmatch.fnmatch(name, "*.tex"):
                        continue
                    p = Path(dirpath) / name
                    ensure_regular_file(p, root=root)
                    files.append(p.relative_to(root).as_posix())
        else:
            entries = sorted(os.scandir(base), key=lambda e: e.name)
            for entry in entries:
                if entry.name.startswith(".") or not fnmatch.fnmatch(entry.name, "*.tex"):
                    continue
                p = Path(entry.path)
                if p.is_dir():
                    continue
                ensure_regular_file(p, root=root)
                files.append(p.relative_to(root).as_posix())
    return sorted(set(files))


def inputs_digest(root):
    """Compute v1:<sha256> over all citation-audit inputs."""
    paths = {
        "manus/main.tex",
        "manus/bibs/reference.bib",
        "notes/refs/refs_index.md",
        "mates/MANIFEST.md",
    }
    for rel in collect_manuscript_tex(root):
        paths.add(rel)

    refs_dir = root / "notes/refs"
    if refs_dir.exists() or refs_dir.is_symlink():
        if not refs_dir.is_dir():
            raise ValueError("not a directory: notes/refs")
        for dirpath, dirnames, filenames in os.walk(refs_dir, onerror=_raise_walk_error):
            dirnames[:] = sorted(d for d in dirnames if not d.startswith("."))
            for name in sorted(filenames):
                if name.startswith(".") or not fnmatch.fnmatch(name, "*.md"):
                    continue
                rel = (Path(dirpath) / name).relative_to(root).as_posix()
                paths.add(rel)

    # Validate manifest before reading; include registered mates/*/metds/refs/**
    file_digest(root, "mates/MANIFEST.md")
    for key in parse_manifest_entries(root):
        parts = PurePosixPath(key).parts
        if len(parts) >= 4 and parts[1] == "metds" and parts[2] == "refs":
            paths.add("mates/" + key)

    digest = hashlib.sha256(b"STAGE cites audit inputs v1\0")
    for rel in sorted(paths):
        digest.update(rel.encode("utf-8") + b"\0")
        digest.update(file_digest(root, rel).encode("ascii") + b"\0")
    return "v1:" + digest.hexdigest()


def build_tex_stream(text):
    """Strip TeX comments line-by-line and return (joined_code, line_starts, code_lines)."""
    raw_lines = text.splitlines()
    code_lines = []
    chunks = []
    line_starts = []
    offset = 0
    prev_had_comment = False
    for idx, raw in enumerate(raw_lines, start=1):
        line = raw.rstrip("\r")
        code, had_comment = strip_tex_comment(line)
        code_lines.append(code)
        if prev_had_comment:
            code_piece = code.lstrip(" \t")
        else:
            code_piece = code
        line_starts.append((offset, idx))
        if not code.strip() and not had_comment:
            chunks.append("\n\n")
            offset += 2
        elif had_comment:
            chunks.append(code_piece)
            offset += len(code_piece)
        else:
            chunks.append(code_piece + "\n")
            offset += len(code_piece) + 1
        prev_had_comment = had_comment
    return "".join(chunks), line_starts, code_lines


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
    """Consume balanced delimiter starting at pos; returns (inner, next_pos) or (None, pos)."""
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


def extract_sentence_context(code_lines, line_no, is_table=False):
    """Extract a concise readable citing sentence or table row around 1-based line_no."""
    if not code_lines or line_no < 1 or line_no > len(code_lines):
        return ""
    idx = line_no - 1
    line = code_lines[idx].strip()

    if is_table:
        # If inside a \caption, collect caption block; otherwise collect table row up to \\.
        if re.search(r"\\(?:sub)?caption\b", line):
            pieces = [line]
            depth = line.count("{") - line.count("}")
            j = idx + 1
            while depth > 0 and j < len(code_lines) and j < idx + 15:
                nxt = code_lines[j].strip()
                pieces.append(nxt)
                depth += nxt.count("{") - nxt.count("}")
                j += 1
            return re.sub(r"\s+", " ", " ".join(pieces)).strip()
        # Expand backward/forward to table row boundaries
        start = idx
        while start > 0:
            prev = code_lines[start - 1].strip()
            if not prev or prev.endswith("\\\\") or re.match(
                r"^\\(toprule|midrule|bottomrule|hline|cline|begin|end|caption|label)\b", prev
            ):
                break
            start -= 1
        end = idx
        while end < len(code_lines) - 1 and not code_lines[end].strip().endswith("\\\\"):
            nxt = code_lines[end + 1].strip()
            if not nxt or re.match(r"^\\(toprule|midrule|bottomrule|hline|cline|end)\b", nxt):
                break
            end += 1
        return re.sub(r"\s+", " ", " ".join(c.strip() for c in code_lines[start : end + 1])).strip()

    # For prose / figure caption: if the line itself is a full sentence (one-sentence-per-line),
    # or spans across continuation lines inside a sentence, capture the containing lines neatly.
    if line:
        start = idx
        while start > 0:
            prev = code_lines[start - 1].strip()
            if not prev:
                break
            if re.match(r"^\\(begin|end|section|subsection|subsubsection|paragraph|label|input|include|includegraphics|centering)\b", prev):
                break
            if re.search(r"[.!?]['\"\)\}\]]*$", prev) or prev.endswith("\\\\"):
                break
            # Stop if previous line was a complete \caption{...} or \parahead-terminated line
            if prev.startswith("\\caption") and prev.count("{") <= prev.count("}"):
                break
            start -= 1
        end = idx
        while end < len(code_lines) - 1:
            cur = code_lines[end].strip()
            if re.search(r"[.!?]['\"\)\}\]]*$", cur) or cur.endswith("\\\\"):
                break
            nxt = code_lines[end + 1].strip()
            if not nxt or re.match(
                r"^\\(begin|end|section|subsection|subsubsection|paragraph|parahead|item|label|input|include|includegraphics)\b",
                nxt,
            ):
                break
            end += 1
        return re.sub(r"\s+", " ", " ".join(c.strip() for c in code_lines[start : end + 1])).strip()
    return ""


def extract_citations_from_tex(rel_path, text):
    """Extract all TeX citations from a single file.

    Returns (citations_list, nocite_star_locations) where each citation is a dict:
      {file, line, command, keys, is_nocite, sentence}
    """
    stream, line_starts, code_lines = build_tex_stream(text)
    is_table = rel_path.startswith("manus/tabs/")
    citations = []
    nocite_stars = []
    n = len(stream)
    i = 0
    while i < n:
        if stream[i] != "\\":
            i += 1
            continue
        # Count consecutive backslashes: only an odd run before a letter starts a control word.
        bs_start = i
        while i < n and stream[i] == "\\":
            i += 1
        bs_count = i - bs_start
        if bs_count % 2 == 0:
            continue
        cmd_start = i - 1
        name_start = i
        while i < n and stream[i].isalpha():
            i += 1
        cmd = stream[name_start:i]
        if not cmd:
            i += 1
            continue
        is_cite = bool(re.fullmatch(r"(?:[Cc]ite[a-zA-Z]*|nocite|parencite|textcite|autocite)", cmd))
        if not is_cite or cmd.lower() in NON_KEY_CITE_COMMANDS:
            continue
        # Skip command definitions such as \renewcommand{\citep}{...}
        prefix_slice = stream[max(0, cmd_start - 40) : cmd_start]
        if DEF_PREFIX_RE.search(prefix_slice):
            continue

        pos = i
        if pos < n and stream[pos] == "*":
            pos += 1
        # Consume zero or more optional [...] arguments (natbib takes up to 2; multi-cite can have more).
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
        is_nocite = cmd == "nocite"
        raw_keys = [k.strip() for k in arg.split(",") if k.strip()]
        if is_nocite and raw_keys == ["*"]:
            nocite_stars.append(f"{rel_path}:{lno}")
            i = end_pos
            continue
        keys = [k for k in raw_keys if not (is_nocite and k == "*")]
        if keys:
            sentence = "" if is_nocite else extract_sentence_context(code_lines, lno, is_table=is_table)
            citations.append({
                "file": rel_path,
                "line": lno,
                "command": "\\" + cmd,
                "keys": keys,
                "is_nocite": is_nocite,
                "sentence": sentence,
            })
        i = end_pos
    return citations, nocite_stars


def extract_includes_and_refs(text):
    r"""Extract \input{...} targets and \ref-family label arguments from comment-stripped TeX."""
    stream, _, _ = build_tex_stream(text)
    inputs = set()
    refs = set()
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
        name_start = i
        while i < n and stream[i].isalpha():
            i += 1
        cmd = stream[name_start:i]
        if cmd in ("input", "include"):
            p = skip_ws(stream, i)
            if p < n and stream[p] == "{":
                arg, end_p = consume_balanced(stream, p, "{", "}")
                if arg is not None:
                    inputs.add(arg.strip())
                    i = end_p
                    continue
        elif cmd in ("ref", "eqref", "autoref", "figref", "tabref", "eqnref", "algref", "cref", "Cref"):
            p = i
            if p < n and stream[p] == "*":
                p += 1
            p = skip_ws(stream, p)
            if p < n and stream[p] == "{":
                arg, end_p = consume_balanced(stream, p, "{", "}")
                if arg is not None:
                    for item in arg.split(","):
                        if item.strip():
                            refs.add(item.strip())
                    i = end_p
                    continue
    return inputs, refs


def extract_labels(text):
    stream, _, _ = build_tex_stream(text)
    labels = set()
    for m in re.finditer(r"(?<!\\)\\label\s*\{([^}]*)\}", stream):
        lbl = m.group(1).strip()
        if lbl:
            labels.add(lbl)
    return labels


def normalize_title(raw):
    if not raw:
        return ""
    s = raw
    # Strip simple LaTeX accent commands like \'e or \"{o} while preserving letters
    s = re.sub(r"\\['\"`^~=.uvHc]\s*\{?([A-Za-z])\}?", r"\1", s)
    s = re.sub(r"\\[A-Za-z]+\*?", " ", s)
    s = s.replace("{", "").replace("}", "")
    s = re.sub(r"[^a-z0-9]+", " ", s.lower()).strip()
    return s


def normalize_doi(raw):
    if not raw:
        return ""
    s = raw.strip().strip("{}").strip()
    s = re.sub(r"^https?://(?:dx\.)?doi\.org/", "", s, flags=re.IGNORECASE)
    s = re.sub(r"^doi:\s*", "", s, flags=re.IGNORECASE)
    return s.strip().lower()


def parse_bib(text):
    """Full BibTeX entry parser with hygiene checks.

    Returns dict:
      entries: list of {key, type, line, fields}
      at_in_comments: list of (line_no, line_text)
      manual_check_titles: list of (line_no, raw_title, norm_title)
      parse_errors: list of str
    """
    lines = text.splitlines(keepends=True)
    line_offsets = []
    pos = 0
    for idx, ln in enumerate(lines, start=1):
        line_offsets.append((pos, idx))
        pos += len(ln)

    entries = []
    strings = {}
    at_in_comments = []
    manual_check_titles = []
    parse_errors = []

    in_manual_block = False
    n = len(text)
    i = 0

    def lineno_at(off):
        return offset_to_line(line_offsets, off)

    def read_value_piece(p):
        p = skip_ws(text, p)
        if p >= n:
            return None, p
        ch = text[p]
        if ch == "{":
            depth = 0
            start = p + 1
            j = p
            while j < n:
                if text[j] == "{":
                    depth += 1
                elif text[j] == "}":
                    depth -= 1
                    if depth == 0:
                        return text[start:j], j + 1
                j += 1
            parse_errors.append(f"unclosed brace in field value starting at line {lineno_at(p)}")
            return text[start:], n
        if ch == '"':
            depth = 0
            start = p + 1
            j = p + 1
            while j < n:
                c = text[j]
                if c == "\\" and j + 1 < n:
                    j += 2
                    continue
                if c == "{":
                    depth += 1
                elif c == "}" and depth > 0:
                    depth -= 1
                elif c == '"' and depth == 0:
                    return text[start:j], j + 1
                j += 1
            parse_errors.append(f"unclosed string in field value starting at line {lineno_at(p)}")
            return text[start:], n
        # Bareword (digits or @string macro)
        m = re.match(r"[^\s,})#]+", text[p:])
        if not m:
            return "", p
        token = m.group(0)
        val = strings.get(token.lower(), token)
        return val, p + len(token)

    def read_field_value(p):
        parts = []
        piece, p = read_value_piece(p)
        if piece is None:
            return "", p
        parts.append(piece)
        while True:
            p2 = skip_ws(text, p)
            if p2 < n and text[p2] == "#":
                piece, p = read_value_piece(p2 + 1)
                if piece is None:
                    break
                parts.append(piece)
            else:
                break
        return "".join(parts), p

    while i < n:
        # Process line-by-line outside entries so '%' comments are audited for '@'
        # and '%% Needs manual check' blocks are extracted cleanly.
        line_start = i
        nl = text.find("\n", i)
        line_end = n if nl == -1 else nl + 1
        raw_line = text[line_start:line_end].rstrip("\r\n")
        stripped = raw_line.lstrip(" \t")

        if not stripped:
            i = line_end
            continue

        if stripped.startswith("%"):
            lno = lineno_at(line_start)
            if re.match(r"^%%\s*Needs\s+manual\s+check\b", stripped, flags=re.IGNORECASE):
                in_manual_block = True
            elif stripped.startswith("%%") and in_manual_block:
                in_manual_block = False

            if "@" in stripped:
                at_in_comments.append((lno, stripped))

            if in_manual_block and not stripped.startswith("%%"):
                body = stripped.lstrip("%").strip()
                m_q = re.match(r'^["“](.+?)["”]', body)
                title_candidate = None
                if m_q:
                    title_candidate = m_q.group(1).strip()
                else:
                    m_d = re.match(r"^([^—–]+?)\s*(?:—|–|--)\s*", body)
                    if m_d:
                        title_candidate = m_d.group(1).strip().strip('"\'')
                if title_candidate:
                    norm = normalize_title(title_candidate)
                    if norm:
                        manual_check_titles.append((lno, title_candidate, norm))
            i = line_end
            continue

        # Not a comment line: search for '@' on this line
        at_idx = text.find("@", i, line_end)
        if at_idx == -1:
            i = line_end
            continue

        in_manual_block = False
        entry_line = lineno_at(at_idx)
        m_type = re.match(r"@\s*([A-Za-z]+)\s*([{(])", text[at_idx:])
        if not m_type:
            parse_errors.append(f"malformed '@' directive at line {entry_line}")
            i = at_idx + 1
            continue

        etype = m_type.group(1).lower()
        open_ch = m_type.group(2)
        close_ch = "}" if open_ch == "{" else ")"
        body_start = at_idx + m_type.end()

        if etype in ("preamble", "comment"):
            # Skip balanced delimiter
            depth = 1
            j = body_start
            in_q = False
            while j < n and depth > 0:
                c = text[j]
                if c == "\\" and j + 1 < n and in_q:
                    j += 2
                    continue
                if c == '"' and depth == 1:
                    in_q = not in_q
                elif not in_q:
                    if c == open_ch:
                        depth += 1
                    elif c == close_ch:
                        depth -= 1
                j += 1
            if depth != 0:
                parse_errors.append(f"unclosed @{etype} starting at line {entry_line}")
            i = j
            continue

        if etype == "string":
            j = skip_ws(text, body_start)
            m_name = re.match(r"([A-Za-z0-9_:-]+)\s*=", text[j:])
            if m_name:
                sname = m_name.group(1).lower()
                sval, j = read_field_value(j + m_name.end())
                strings[sname] = sval
            # Advance to closing delimiter
            j = skip_ws(text, j)
            if j < n and text[j] == close_ch:
                i = j + 1
            else:
                depth = 1
                while j < n and depth > 0:
                    if text[j] == open_ch:
                        depth += 1
                    elif text[j] == close_ch:
                        depth -= 1
                    j += 1
                i = j
            continue

        # Regular entry: read citekey up to ',' or closing delimiter
        j = skip_ws(text, body_start)
        key_start = j
        while j < n and text[j] not in ",\r\n" + close_ch:
            j += 1
        key = text[key_start:j].strip()
        if not key:
            parse_errors.append(f"missing citekey in @{etype} at line {entry_line}")
        j = skip_ws(text, j)
        if j < n and text[j] == ",":
            j += 1

        fields = {}
        closed = False
        while j < n:
            j = skip_ws(text, j)
            if j >= n:
                break
            if text[j] == close_ch:
                closed = True
                j += 1
                break
            # Skip inline comments inside entry if any (non-standard but defensive)
            if text[j] == ",":
                j += 1
                continue
            m_field = re.match(r"([A-Za-z0-9_:-]+)\s*=", text[j:])
            if not m_field:
                # Could be stray token or unexpected '@' indicating unclosed previous entry
                if text[j] == "@":
                    parse_errors.append(f"unclosed entry '{key or etype}' starting at line {entry_line}")
                    break
                parse_errors.append(f"unexpected syntax in entry '{key}' at line {lineno_at(j)}")
                # Advance to next comma or closing delimiter
                while j < n and text[j] not in ("," + close_ch + "\n"):
                    j += 1
                if j < n and text[j] == ",":
                    j += 1
                continue
            fname = m_field.group(1).lower()
            fval, j = read_field_value(j + m_field.end())
            fields[fname] = fval.strip()
            j = skip_ws(text, j)
            if j < n and text[j] == ",":
                j += 1

        if not closed:
            parse_errors.append(f"unclosed entry '{key or etype}' starting at line {entry_line}")

        entries.append({
            "key": key,
            "type": etype,
            "line": entry_line,
            "fields": fields,
        })
        i = j

    return {
        "entries": entries,
        "at_in_comments": at_in_comments,
        "manual_check_titles": manual_check_titles,
        "parse_errors": parse_errors,
    }


def is_arxiv_only(entry):
    """Detect arXiv-only / CoRR preprint entries."""
    f = entry["fields"]
    archive_prefix = f.get("archiveprefix", "").strip().lower()
    journal = f.get("journal", "").strip()
    booktitle = f.get("booktitle", "").strip()
    howpub = f.get("howpublished", "").strip()
    note = f.get("note", "").strip()
    eprint = f.get("eprint", "").strip()

    venue_text = " ".join(v for v in (journal, booktitle) if v)
    venue_is_arxiv = bool(re.search(r"\b(?:arxiv|corr)\b", venue_text, flags=re.IGNORECASE))

    if venue_text and not venue_is_arxiv:
        return False
    if archive_prefix == "arxiv":
        return True
    if eprint and (not venue_text or venue_is_arxiv):
        return True
    if venue_is_arxiv:
        return True
    if re.search(r"\barxiv\b", howpub + " " + note, flags=re.IGNORECASE):
        return True
    return False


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


def parse_refs_index_links(index_text, base_dir, root):
    """Parse Citekey -> note path from a refs_index.md file."""
    mapping = {}
    broken = []
    lines = index_text.splitlines()
    in_notes_table = False
    cite_col = None
    note_col = None

    for raw in lines:
        line = raw.rstrip("\r")
        if line.startswith("#"):
            in_notes_table = False
            cite_col = None
            note_col = None
            continue
        cells = split_md_row(line)
        if cells is None:
            if in_notes_table:
                in_notes_table = False
                cite_col = None
                note_col = None
            continue
        if is_md_separator(cells):
            continue
        lower = [c.lower() for c in cells]
        if not in_notes_table:
            if "citekey" in lower and "note" in lower:
                in_notes_table = True
                cite_col = lower.index("citekey")
                note_col = lower.index("note")
            continue
        if cite_col >= len(cells) or note_col >= len(cells):
            continue
        key = cells[cite_col].strip().strip("`").strip()
        if not key or key.startswith("<"):
            continue
        note_cell = cells[note_col].strip()
        m_link = re.search(r"\[[^\]]*\]\(([^)]+)\)", note_cell)
        target = m_link.group(1).strip() if m_link else note_cell.strip("`").strip()
        if not target or target in ("—", "-", "none", "n/a"):
            continue
        # Resolve relative to base_dir or root
        cand = root / target if target.startswith(("notes/", "mates/")) else base_dir / target
        try:
            resolved = ensure_regular_file(cand, root=root)
            rel = resolved.relative_to(root).as_posix()
            mapping[key] = rel
        except (OSError, ValueError):
            broken.append((key, target))
    return mapping, broken


def resolve_notes(root, manifest_entries):
    """Resolve bibkey -> {path, origin, depth} from notes/refs/ and registered mates/*/metds/refs/."""
    notes = {}
    broken_links = []

    # 1. notes/refs/refs_index.md
    refs_dir = root / "notes/refs"
    index_path = refs_dir / "refs_index.md"
    if index_path.exists() or index_path.is_symlink():
        idx_text = safe_read_text(index_path, root=root)
        idx_map, idx_broken = parse_refs_index_links(idx_text, refs_dir, root)
        broken_links.extend(idx_broken)
        for key, rel in sorted(idx_map.items()):
            fm = parse_frontmatter(safe_read_text(root / rel, root=root)) or {}
            depth = fm.get("depth", "") or "native"
            notes[key] = {"path": rel, "origin": "notes/refs (refs_index)", "depth": depth}

    # 2. Fallback scan of notes/refs/*.md frontmatter `bibkey:`
    if refs_dir.exists() or refs_dir.is_symlink():
        if not refs_dir.is_dir():
            raise ValueError("not a directory: notes/refs")
        for dirpath, dirnames, filenames in os.walk(refs_dir, onerror=_raise_walk_error):
            dirnames[:] = sorted(d for d in dirnames if not d.startswith("."))
            for name in sorted(filenames):
                if name.startswith(".") or not name.endswith(".md") or name == "refs_index.md":
                    continue
                p = Path(dirpath) / name
                rel = p.relative_to(root).as_posix()
                fm = parse_frontmatter(safe_read_text(p, root=root))
                if not fm:
                    continue
                bkey = fm.get("bibkey", "").strip().strip("`")
                if bkey and bkey not in notes:
                    depth = fm.get("depth", "") or "native"
                    notes[bkey] = {"path": rel, "origin": "notes/refs (frontmatter)", "depth": depth}

    # 3. Registered mates/*/metds/refs/** ONLY (unregistered files on disk are ignored!)
    registered_set = set(manifest_entries)
    mates_ref_mds = [
        key for key in manifest_entries
        if len(PurePosixPath(key).parts) >= 4
        and PurePosixPath(key).parts[1] == "metds"
        and PurePosixPath(key).parts[2] == "refs"
        and key.endswith(".md")
    ]
    # Check registered refs_index.md files under mates/*/metds/refs/ first
    for key in sorted(mates_ref_mds):
        if PurePosixPath(key).name != "refs_index.md":
            continue
        p = root / "mates" / key
        if not p.exists() and not p.is_symlink():
            continue
        idx_text = safe_read_text(p, root=root)
        idx_map, _ = parse_refs_index_links(idx_text, p.parent, root)
        for bkey, rel in sorted(idx_map.items()):
            # Enforce registration: target note itself MUST be registered in MANIFEST.md
            if not rel.startswith("mates/") or rel[len("mates/"):] not in registered_set:
                continue
            if bkey not in notes:
                fm = parse_frontmatter(safe_read_text(root / rel, root=root)) or {}
                depth = fm.get("depth", "") or "imported"
                notes[bkey] = {"path": rel, "origin": "mates (MANIFEST-registered)", "depth": depth}

    # Scan frontmatter of each registered mates/*/metds/refs/**/*.md
    for key in sorted(mates_ref_mds):
        if PurePosixPath(key).name == "refs_index.md":
            continue
        p = root / "mates" / key
        if not p.exists() and not p.is_symlink():
            continue
        rel = "mates/" + key
        fm = parse_frontmatter(safe_read_text(p, root=root))
        if not fm:
            continue
        bkey = fm.get("bibkey", "").strip().strip("`")
        if bkey and bkey not in notes:
            depth = fm.get("depth", "") or "imported"
            notes[bkey] = {"path": rel, "origin": "mates (MANIFEST-registered)", "depth": depth}

    return notes, broken_links


def resolve_scope_files(root, all_tex, section_args):
    """Resolve --section targets plus any tabs/figs files they \\input or \\ref."""
    if not section_args:
        return list(all_tex)

    # Index labels defined in manus/tabs/*.tex and manus/figs/*.tex
    label_to_file = {}
    for rel in all_tex:
        if rel.startswith(("manus/tabs/", "manus/figs/")):
            for lbl in extract_labels(safe_read_text(root / rel, root=root)):
                label_to_file[lbl] = rel

    selected = set()
    for arg in section_args:
        cand = Path(arg)
        if not cand.is_absolute():
            cand = root / cand
        resolved = ensure_regular_file(cand, root=root)
        rel = resolved.relative_to(root).as_posix()
        selected.add(rel)

        text = safe_read_text(resolved, root=root)
        inputs, refs = extract_includes_and_refs(text)
        for inc in inputs:
            inc_clean = inc.lstrip("./")
            if not inc_clean.endswith(".tex"):
                inc_clean += ".tex"
            for candidate_rel in (f"manus/{inc_clean}", inc_clean):
                if candidate_rel in all_tex:
                    selected.add(candidate_rel)
        for r in refs:
            if r in label_to_file:
                selected.add(label_to_file[r])

    return sorted(selected)


def cmd_scan(root, section_args):
    all_tex = collect_manuscript_tex(root)
    scope_tex = resolve_scope_files(root, all_tex, section_args)
    scope_set = set(scope_tex)

    # 1. Extract citations from whole manuscript
    all_citations = []
    nocite_stars = []
    for rel in all_tex:
        text = safe_read_text(root / rel, root=root)
        cites, stars = extract_citations_from_tex(rel, text)
        all_citations.extend(cites)
        nocite_stars.extend(stars)

    cited_locations = defaultdict(list)  # key -> list of (file, line, command, is_nocite, sentence)
    for c in all_citations:
        for k in c["keys"]:
            cited_locations[k].append(c)

    # 2. Parse reference.bib
    bib_path = root / "manus/bibs/reference.bib"
    bib_exists = bib_path.exists() or bib_path.is_symlink()
    if bib_exists:
        bib_data = parse_bib(safe_read_text(bib_path, root=root))
    else:
        bib_data = {
            "entries": [],
            "at_in_comments": [],
            "manual_check_titles": [],
            "parse_errors": [],
        }

    entries = bib_data["entries"]
    bib_by_key = {}
    key_counts = defaultdict(list)
    lower_key_map = defaultdict(list)
    title_map = defaultdict(list)
    doi_map = defaultdict(list)
    missing_req = []
    arxiv_only = []

    for e in entries:
        k = e["key"]
        if k:
            key_counts[k].append(e["line"])
            lower_key_map[k.lower()].append((k, e["line"]))
            if k not in bib_by_key:
                bib_by_key[k] = e
        ntitle = normalize_title(e["fields"].get("title", ""))
        if ntitle:
            title_map[ntitle].append((k or f"<line {e['line']}>", e["line"]))
        ndoi = normalize_doi(e["fields"].get("doi", ""))
        if ndoi:
            doi_map[ndoi].append((k or f"<line {e['line']}>", e["line"]))

        # Required fields
        req_spec = REQUIRED_FIELDS.get(e["type"], ("title",))
        missing = []
        for req in req_spec:
            if isinstance(req, tuple):
                if not any(e["fields"].get(opt, "").strip() for opt in req):
                    missing.append("/".join(req))
            else:
                if not e["fields"].get(req, "").strip():
                    missing.append(req)
        if missing:
            missing_req.append((k or f"<line {e['line']}>", e["type"], e["line"], missing))

        if is_arxiv_only(e):
            arxiv_only.append(e)

    dup_keys = {k: lines for k, lines in sorted(key_counts.items()) if len(lines) > 1}
    case_dup_keys = {
        lk: items for lk, items in sorted(lower_key_map.items())
        if len({k for k, _ in items}) > 1
    }
    dup_titles = {t: items for t, items in sorted(title_map.items()) if len(items) > 1}
    dup_dois = {d: items for d, items in sorted(doi_map.items()) if len(items) > 1}

    # Manual-check overlap with entries
    manual_overlaps = []
    for lno, raw_title, norm_title in bib_data["manual_check_titles"]:
        if norm_title in title_map:
            matched_keys = [k for k, _ in title_map[norm_title]]
            manual_overlaps.append((lno, raw_title, matched_keys))

    # 3. Diff keys against bib
    cited_keys = sorted(cited_locations.keys())
    bib_keys = sorted(bib_by_key.keys())
    undefined_keys = sorted(k for k in cited_keys if k not in bib_by_key)
    uncited_keys = sorted(k for k in bib_keys if k not in cited_locations)

    # 4. Resolve reading notes
    manifest_entries = parse_manifest_entries(root)
    notes_map, broken_index_links = resolve_notes(root, manifest_entries)

    # In-scope citing sentences (excluding \nocite)
    scoped_sentences = defaultdict(list)
    for c in all_citations:
        if c["is_nocite"] or c["file"] not in scope_set:
            continue
        for k in c["keys"]:
            scoped_sentences[k].append(c)

    missing_note_keys = sorted(k for k in scoped_sentences if k not in notes_map)
    shallow_note_keys = sorted(
        k for k in scoped_sentences
        if k in notes_map and notes_map[k]["depth"] == "abstract-and-intro"
    )

    hygiene_count = (
        len(bib_data["parse_errors"])
        + len(dup_keys)
        + len(case_dup_keys)
        + len(dup_titles)
        + len(dup_dois)
        + len(missing_req)
        + len(bib_data["at_in_comments"])
        + len(manual_overlaps)
        + len(broken_index_links)
    )
    finding_count = len(undefined_keys) + hygiene_count + len(missing_note_keys) + len(shallow_note_keys)

    # Print structured report
    scope_label = ", ".join(scope_tex) if section_args else "all"
    print(f"# Citation Scan (scope: {scope_label})")
    print(
        f"Summary: {len(cited_keys)} cited key(s), {len(bib_keys)} bib entry/entries, "
        f"{len(undefined_keys)} undefined, {len(uncited_keys)} uncited, "
        f"{hygiene_count} bib hygiene defect(s), {len(arxiv_only)} arXiv-only, "
        f"{len(missing_note_keys)} in-scope key(s) without note, "
        f"{len(shallow_note_keys)} shallow (abstract-and-intro)"
    )
    if not bib_exists:
        print("Note: manus/bibs/reference.bib is absent.")
    if nocite_stars:
        print("Note: \\nocite{*} present at: " + ", ".join(sorted(nocite_stars)))

    print("\n## Undefined keys")
    if not undefined_keys:
        print("(none)")
    else:
        for k in undefined_keys:
            locs = sorted({f"{c['file']}:{c['line']}" for c in cited_locations[k]})
            print(f"- {k}: {', '.join(locs)}")

    print("\n## Uncited bib entries")
    if not uncited_keys:
        print("(none)")
    else:
        for k in uncited_keys:
            e = bib_by_key[k]
            print(f"- {k} (@{e['type']}, line {e['line']})")

    print("\n## Bib hygiene defects")
    if hygiene_count == 0:
        print("(none)")
    else:
        for err in bib_data["parse_errors"]:
            print(f"- [parse-error] {err}")
        for k, lines in dup_keys.items():
            print(f"- [duplicate-key] {k} at lines {', '.join(str(x) for x in lines)}")
        for lk, items in case_dup_keys.items():
            desc = ", ".join(f"{k} (line {ln})" for k, ln in items)
            print(f"- [case-duplicate-key] {lk}: {desc}")
        for ntitle, items in dup_titles.items():
            desc = ", ".join(f"{k} (line {ln})" for k, ln in items)
            print(f"- [duplicate-title] '{ntitle}': {desc}")
        for ndoi, items in dup_dois.items():
            desc = ", ".join(f"{k} (line {ln})" for k, ln in items)
            print(f"- [duplicate-doi] '{ndoi}': {desc}")
        for k, etype, lno, missing in sorted(missing_req):
            print(f"- [missing-required-fields] {k} (@{etype}, line {lno}): missing {', '.join(missing)}")
        for lno, line_text in bib_data["at_in_comments"]:
            print(f"- [at-in-comment] manus/bibs/reference.bib:{lno}: {line_text}")
        for lno, raw_title, matched_keys in manual_overlaps:
            print(
                f"- [manual-check-overlap] manus/bibs/reference.bib:{lno}: "
                f'"{raw_title}" overlaps entry/entries {", ".join(sorted(matched_keys))}'
            )
        for key, target in sorted(broken_index_links):
            print(f"- [broken-note-link] {key} -> {target} (missing on disk)")

    print("\n## arXiv-only entries (advisory)")
    if not arxiv_only:
        print("(none)")
    else:
        for e in sorted(arxiv_only, key=lambda x: (x["key"], x["line"])):
            note_info = notes_map.get(e["key"])
            note_str = note_info["path"] if note_info else "none"
            eprint = e["fields"].get("eprint", "") or e["fields"].get("journal", "") or e["fields"].get("howpublished", "")
            print(f"- {e['key']} (@{e['type']}, line {e['line']}, ref={eprint!r}, note={note_str})")

    print("\n## Citing sentences by key")
    if not scoped_sentences:
        print("(none)")
    else:
        for k in sorted(scoped_sentences.keys()):
            note_info = notes_map.get(k)
            if note_info:
                header_meta = f"note={note_info['path']} | origin={note_info['origin']} | depth={note_info['depth']}"
            else:
                header_meta = "note=MISSING | depth=none"
            bib_tag = "" if k in bib_by_key else " [UNDEFINED]"
            print(f"\n### {k}{bib_tag} ({header_meta})")
            for c in sorted(scoped_sentences[k], key=lambda x: (x["file"], x["line"])):
                print(f"- {c['file']}:{c['line']} ({c['command']}): {c['sentence']}")

    return 2 if finding_count > 0 else 0


def cmd_snapshot(root):
    current = inputs_digest(root)
    print("inputs_sha256: " + current)
    return 0


def cmd_check(root, report_args, has_current_all):
    current = inputs_digest(root)
    reports = [Path(name) for name in report_args] if report_args else sorted(
        Path("wkdrs/reports").glob("CITES_*.md")
    )
    if not reports:
        print("unknown: no citation audit report")
        return 1

    result = 0
    current_all_reports = []
    parsed_any = False

    for report in reports:
        try:
            fields = report_fields(report)
            expected = fields.get("inputs_sha256", "")
            scope = fields.get("scope", "")
            if not re.fullmatch(r"v1:[0-9a-f]{64}", expected) or not scope:
                raise ValueError("missing or invalid inputs_sha256 / scope; re-audit")
            parsed_any = True
            state = "current" if expected == current else "stale"
            print(f"{report}: {state} (scope: {scope})")
            if state == "current" and scope == "all":
                current_all_reports.append(str(report))
            if state == "stale" and result == 0:
                result = 2
        except (OSError, ValueError) as error:
            print(f"{report}: unknown ({error})")
            result = 1

    if has_current_all:
        if current_all_reports:
            print(f"has-current-all: yes ({', '.join(current_all_reports)})")
            return 0
        print("has-current-all: no")
        return 2 if parsed_any else 1

    return result


def build_parser():
    parser = argparse.ArgumentParser(
        prog="cite_check.py",
        description="Deterministic citation extraction, BibTeX hygiene, note resolution, and audit freshness.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    scan_p = sub.add_parser(
        "scan",
        help="Scan manuscript citations, check reference.bib hygiene, and resolve reading notes.",
    )
    scan_p.add_argument(
        "--section",
        action="extend",
        nargs="+",
        default=[],
        metavar="TEX_PATH",
        help="Limit citing-sentence output to these .tex file(s) and their included/referenced tabs/figs.",
    )

    sub.add_parser(
        "snapshot",
        help="Print inputs_sha256: v1:<sha256> over all citation-audit inputs.",
    )

    check_p = sub.add_parser(
        "check",
        help="Check CITES_*.md report freshness against current inputs.",
    )
    check_p.add_argument(
        "reports",
        nargs="*",
        help="Check these report files; default: all wkdrs/reports/CITES_*.md.",
    )
    check_p.add_argument(
        "--has-current-all",
        action="store_true",
        help="Exit 0 if at least one report is current with scope: all; 2 if none; 1 on error/no valid reports.",
    )
    return parser


def main(argv=None):
    parser = build_parser()
    args = parser.parse_args(argv)
    root = Path.cwd().resolve()
    if not (root / "manus").is_dir():
        print("unknown: run from the paper root (manus/ absent)", file=sys.stderr)
        return 1
    try:
        if args.command == "scan":
            return cmd_scan(root, args.section)
        if args.command == "snapshot":
            return cmd_snapshot(root)
        if args.command == "check":
            return cmd_check(root, args.reports, args.has_current_all)
    except (OSError, ValueError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 1


if __name__ == "__main__":
    sys.exit(main())
