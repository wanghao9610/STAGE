#!/usr/bin/env python3
"""Measure prose style dials and check Never words/terms on LaTeX manuscript files.

Strictly read-only on repository files. Matches definitions in
`.agents/skills/stage-copy-editor/references/style-profile.md` while fixing:
  1. Strips TeX '%' comments before every metric and Never scan.
  2. Preserves prose following \\parahead{...} and \\item / \\item[...].
  3. Strips inline math, citations, refs, and labels before word counts and regexes.
  4. Handles scoped runs and missing PDF / pdfinfo cleanly for math density.
  5. Uses exact table-header filtering for `## Never` in notes/style.md and skips LaTeX keys.
  6. Checks `Never` terms from `## Terminology canon` in notes/notation.md.

Usage:
  style_metrics.py [--style notes/style.md] [--notation notes/notation.md]
                   [--pdf wkdrs/builds/main.pdf] [file ...]

Exit codes: 0 = measured cleanly (no Never violations), 2 = Never word/term violations, 1 = error.
"""

import argparse
import math
from pathlib import Path
import re
import shutil
import stat
import statistics
import subprocess
import sys


DISPLAY_MATH_ENVS = frozenset({
    "equation", "equation*",
    "align", "align*",
    "gather", "gather*",
    "multline", "multline*",
    "flalign", "flalign*",
    "alignat", "alignat*",
    "eqnarray", "eqnarray*",
    "displaymath",
})

SKIP_PROSE_ENVS = DISPLAY_MATH_ENVS | frozenset({
    "algorithm", "algorithm*", "algorithmic",
    "tabular", "tabular*", "tabularx", "NiceTabular", "NiceTabular*", "NiceTabularX",
    "tikzpicture", "pgfpicture", "verbatim", "lstlisting", "minted",
})

KEY_STRIP_COMMANDS = frozenset({
    "ref", "eqref", "autoref", "figref", "tabref", "eqnref",
    "algref", "cref", "Cref", "pageref", "nameref",
    "label", "input", "include", "includegraphics",
    "bibliography", "bibliographystyle", "url", "nolinkurl",
    "nocite", "parencite", "textcite", "autocite",
    "begin", "end",
})

UNWRAP_TEXT_COMMANDS = frozenset({
    "textbf", "textit", "emph", "texttt", "textsc", "textrm", "textsf",
    "text", "underline", "headbf", "mbox",
})

VOICE_RE = re.compile(r"\b(we|our|us)\b", flags=re.IGNORECASE)

HEDGE_RE = re.compile(
    r"\b(?:"
    r"we believe|it seems|it appears|arguably|somewhat|to some extent|"
    r"may be able|it is worth noting|presumably|seemingly|"
    r"might potentially|could potentially"
    r")\b",
    flags=re.IGNORECASE,
)

TRANSITION_RE = re.compile(
    r"\b(?:"
    r"however|moreover|furthermore|additionally|in addition|"
    r"therefore|thus|consequently|nevertheless|nonetheless|"
    r"meanwhile|conversely|in contrast|on the other hand|"
    r"as a result|for example|for instance|specifically|in particular|"
    r"firstly|secondly|thirdly|finally|in summary|to summarize"
    r")\b",
    flags=re.IGNORECASE,
)

STRUCTURAL_ONLY_RE = re.compile(
    r"^\s*\\(?:begin|end|label|input|include|includegraphics|section|subsection|"
    r"subsubsection|paragraph|subparagraph|bibliography|bibliographystyle|"
    r"centering|toprule|midrule|bottomrule|hline|cline|FloatBarrier|"
    r"vspace|hspace|setlength|renewcommand|newcommand|providecommand|"
    r"tablestyle|rowcolor|caption|subcaption)\*?(?:\[[^\]]*\])?(?:\{.*\})?\s*$"
)


def ensure_regular_file(path):
    if not path.exists() and not path.is_symlink():
        raise FileNotFoundError(f"missing file: {path}")
    st = path.stat()
    if not stat.S_ISREG(st.st_mode):
        raise ValueError(f"not a regular file: {path}")


def safe_read_text(path):
    ensure_regular_file(path)
    return path.read_text(encoding="utf-8", errors="replace")


def strip_tex_comment(line):
    bs = 0
    for idx, ch in enumerate(line):
        if ch == "%" and bs % 2 == 0:
            return line[:idx]
        bs = bs + 1 if ch == "\\" else 0
    return line


def leading_backslashes(text, idx):
    c = 0
    j = idx - 1
    while j >= 0 and text[j] == "\\":
        c += 1
        j -= 1
    return c


def skip_ws(text, pos):
    n = len(text)
    while pos < n and text[pos] in " \t":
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


def strip_inline_math(line):
    """Remove $...$ and \\(...\\) spans from a single comment-stripped line."""
    out = []
    n = len(line)
    i = 0
    while i < n:
        if line[i] == "$" and leading_backslashes(line, i) % 2 == 0:
            if i + 1 < n and line[i + 1] == "$":
                j = i + 2
                found = -1
                while j < n:
                    idx = line.find("$$", j)
                    if idx == -1:
                        break
                    if leading_backslashes(line, idx) % 2 == 0:
                        found = idx + 2
                        break
                    j = idx + 1
                if found != -1:
                    out.append(" ")
                    i = found
                    continue
            else:
                j = i + 1
                found = -1
                while j < n:
                    idx = line.find("$", j)
                    if idx == -1:
                        break
                    if leading_backslashes(line, idx) % 2 == 0:
                        found = idx + 1
                        break
                    j = idx + 1
                if found != -1:
                    out.append(" ")
                    i = found
                    continue
        if line[i] == "\\" and i + 1 < n and line[i + 1] == "(" and leading_backslashes(line, i) % 2 == 0:
            j = i + 2
            found = -1
            while j < n:
                idx = line.find("\\)", j)
                if idx == -1:
                    break
                if leading_backslashes(line, idx) % 2 == 0:
                    found = idx + 2
                    break
                j = idx + 1
            if found != -1:
                out.append(" ")
                i = found
                continue
        out.append(line[i])
        i += 1
    return "".join(out)


def strip_keys_and_macros(line, strip_math=True, unwrap_text=True):
    """Strip citations, refs, labels, urls, optional inline math, and unwrap prose macros."""
    s = strip_inline_math(line) if strip_math else line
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
        bs_count = i - bs_start
        if bs_count % 2 == 0:
            # Escaped backslashes (e.g. \\ line break)
            out.append(" ")
            continue
        # Odd run: preserve preceding pairs as space, parse control sequence
        name_start = i
        while i < n and s[i].isalpha():
            i += 1
        cmd = s[name_start:i]
        if not cmd:
            # Escaped punctuation like \%, \$, \&, \_ -> keep char
            if i < n:
                out.append(s[i])
                i += 1
            continue

        is_cite = bool(re.fullmatch(r"[Cc]ite[a-zA-Z]*", cmd)) and cmd.lower() != "citetext"
        if is_cite or cmd in KEY_STRIP_COMMANDS or cmd == "todo":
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
            p2 = skip_ws(s, pos)
            if p2 < n and s[p2] == "{":
                arg, end_pos = consume_balanced(s, p2, "{", "}")
                if arg is not None:
                    pos = end_pos
                    if cmd == "algref" and pos < n and s[pos] == "{":
                        _, end_pos2 = consume_balanced(s, pos, "{", "}")
                        pos = end_pos2
            out.append(" ")
            i = pos
            continue

        if cmd == "href":
            p = skip_ws(s, i)
            if p < n and s[p] == "{":
                _, p2 = consume_balanced(s, p, "{", "}")
                p3 = skip_ws(s, p2)
                if p3 < n and s[p3] == "{":
                    txt, p4 = consume_balanced(s, p3, "{", "}")
                    if txt is not None:
                        out.append(" " + strip_keys_and_macros(txt, strip_math=strip_math, unwrap_text=unwrap_text) + " ")
                        i = p4
                        continue
            out.append(" ")
            continue

        if cmd == "textcolor":
            p = skip_ws(s, i)
            if p < n and s[p] == "{":
                _, p2 = consume_balanced(s, p, "{", "}")
                p3 = skip_ws(s, p2)
                if p3 < n and s[p3] == "{":
                    txt, p4 = consume_balanced(s, p3, "{", "}")
                    if txt is not None:
                        out.append(" " + strip_keys_and_macros(txt, strip_math=strip_math, unwrap_text=unwrap_text) + " ")
                        i = p4
                        continue
            out.append(" ")
            continue

        if unwrap_text and cmd in UNWRAP_TEXT_COMMANDS:
            p = skip_ws(s, i)
            if p < n and s[p] == "{":
                txt, p2 = consume_balanced(s, p, "{", "}")
                if txt is not None:
                    out.append(strip_keys_and_macros(txt, strip_math=strip_math, unwrap_text=unwrap_text))
                    i = p2
                    continue

        # Any other LaTeX macro name is replaced by space (keeping following braced content if any)
        out.append(" ")
    cleaned = "".join(out)
    cleaned = cleaned.replace("{", " ").replace("}", " ").replace("~", " ")
    return re.sub(r"\s+", " ", cleaned).strip()


def strip_leading_parahead_or_item(line):
    """If line starts with \\parahead{...} or \\item[...], strip ONLY that prefix and preserve trailing prose."""
    s = line.lstrip(" \t")
    if s.startswith("\\parahead"):
        rest_pos = len("\\parahead")
        if rest_pos < len(s) and s[rest_pos].isalpha():
            return line
        p = skip_ws(s, rest_pos)
        if p < len(s) and s[p] == "{":
            _, end_p = consume_balanced(s, p, "{", "}")
            return s[end_p:].lstrip(" \t")
        return s[rest_pos:].lstrip(" \t")
    if s.startswith("\\item"):
        rest_pos = len("\\item")
        if rest_pos < len(s) and s[rest_pos].isalpha():
            return line
        p = skip_ws(s, rest_pos)
        if p < len(s) and s[p] == "[":
            _, end_p = consume_balanced(s, p, "[", "]")
            return s[end_p:].lstrip(" \t")
        return s[rest_pos:].lstrip(" \t")
    return line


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


def parse_style_md(text):
    """Parse ## Dials and ## Never from notes/style.md using exact header row filtering."""
    dials = {}
    never_rows = []  # list of (term, replacement)
    section = ""
    in_table = False
    header_seen = False
    col_map = {}

    for raw in text.splitlines():
        line = raw.rstrip("\r")
        m_h = re.match(r"^##\s+(.*)$", line)
        if m_h:
            section = m_h.group(1).strip().lower()
            in_table = False
            header_seen = False
            col_map = {}
            continue
        cells = split_md_row(line)
        if cells is None:
            if in_table:
                in_table = False
                header_seen = False
                col_map = {}
            continue
        if is_md_separator(cells):
            continue
        if not header_seen:
            lower = [c.strip().lower() for c in cells]
            if section.startswith("dials") and "dial" in lower and "setting" in lower:
                in_table = True
                header_seen = True
                col_map = {"dial": lower.index("dial"), "setting": lower.index("setting")}
                continue
            if section.startswith("never") and lower and lower[0] == "never":
                in_table = True
                header_seen = True
                col_map = {"never": 0, "use": 1 if len(lower) > 1 else -1}
                continue
            continue

        if not in_table:
            continue
        if section.startswith("dials"):
            d_idx, s_idx = col_map["dial"], col_map["setting"]
            if d_idx < len(cells) and s_idx < len(cells):
                dname = cells[d_idx].strip().strip("`").lower()
                sval = cells[s_idx].strip().strip("`")
                if dname:
                    dials[dname] = sval
        elif section.startswith("never"):
            n_idx = col_map["never"]
            u_idx = col_map["use"]
            if n_idx < len(cells):
                term = cells[n_idx].strip().strip("`").strip('"\'')
                repl = cells[u_idx].strip() if 0 <= u_idx < len(cells) else ""
                if term and term not in ("—", "-"):
                    never_rows.append((term, repl))

    return dials, never_rows


def parse_notation_never(text):
    """Parse ## Terminology canon | Use | Never | Notes | from notes/notation.md."""
    entries = []  # list of (never_term, use_term)
    section = ""
    in_table = False
    header_seen = False
    use_col = -1
    never_col = -1

    for raw in text.splitlines():
        line = raw.rstrip("\r")
        m_h = re.match(r"^##\s+(.*)$", line)
        if m_h:
            section = m_h.group(1).strip().lower()
            in_table = False
            header_seen = False
            continue
        cells = split_md_row(line)
        if cells is None:
            if in_table:
                in_table = False
                header_seen = False
            continue
        if is_md_separator(cells):
            continue
        if not header_seen:
            lower = [c.strip().lower() for c in cells]
            if ("terminology" in section or "canon" in section or not section) and "use" in lower and "never" in lower:
                in_table = True
                header_seen = True
                use_col = lower.index("use")
                never_col = lower.index("never")
            continue
        if not in_table:
            continue
        if use_col < len(cells) and never_col < len(cells):
            use_val = cells[use_col].strip().strip("`")
            raw_never = cells[never_col].strip()
            if not raw_never or raw_never in ("—", "-", "none", "n/a"):
                continue
            for piece in re.split(r"[,;/]", raw_never):
                term = piece.strip().strip("`").strip('"\'')
                if term and term.lower() not in ("—", "-", "none", "n/a"):
                    entries.append((term, use_val))
    return entries


def compile_term_regex(term):
    escaped = re.escape(term)
    prefix = r"\b" if term and (term[0].isalnum() or term[0] == "_") else ""
    suffix = r"\b" if term and (term[-1].isalnum() or term[-1] == "_") else ""
    return re.compile(prefix + escaped + suffix, flags=re.IGNORECASE)


def count_words(clean_prose):
    return sum(1 for tok in clean_prose.split() if any(ch.isalnum() for ch in tok))


def percentile(sorted_vals, pct):
    if not sorted_vals:
        return 0.0
    if len(sorted_vals) == 1:
        return float(sorted_vals[0])
    k = (len(sorted_vals) - 1) * pct
    f = math.floor(k)
    c = math.ceil(k)
    if f == c:
        return float(sorted_vals[int(k)])
    return sorted_vals[f] * (c - k) + sorted_vals[c] * (k - f)


def get_pdf_pages(pdf_path):
    """Return (pages_int, reason_if_none)."""
    if not pdf_path.exists() and not pdf_path.is_symlink():
        return None, f"PDF not found ({pdf_path})"
    try:
        ensure_regular_file(pdf_path)
    except (OSError, ValueError) as exc:
        return None, str(exc)
    if shutil.which("pdfinfo") is None:
        return None, "pdfinfo not installed"
    res = subprocess.run(["pdfinfo", str(pdf_path)], capture_output=True, text=True, timeout=30)
    if res.returncode != 0:
        return None, f"pdfinfo failed on {pdf_path}"
    m = re.search(r"^Pages:\s*(\d+)\s*$", res.stdout, flags=re.MULTILINE)
    if not m:
        return None, f"pdfinfo reported no Pages for {pdf_path}"
    pages = int(m.group(1))
    if pages <= 0:
        return None, f"PDF has {pages} pages"
    return pages, None


def analyze_files(files, never_rules):
    """Analyze comment-stripped LaTeX files for all style dials and Never hits."""
    word_counts = []
    voice_hits = 0
    hedge_hits = 0
    transition_hits = 0
    parahead_count = 0
    itemize_count = 0
    enumerate_count = 0
    display_math_count = 0
    never_hits = []

    compiled_rules = [
        (term, repl, source, compile_term_regex(term))
        for term, repl, source in never_rules
    ]

    for fpath in files:
        text = safe_read_text(fpath)
        skip_stack = []
        in_bracket_math = False
        in_dollar_math = False

        for lno, raw in enumerate(text.splitlines(), start=1):
            code = strip_tex_comment(raw.rstrip("\r"))
            if not code.strip():
                continue

            # Mask \\ pairs for structural macro checks
            masked = re.sub(r"\\\\", "\x01\x01", code)

            # Enumeration counts (comment-stripped!)
            parahead_count += len(re.findall(r"\\parahead(?![A-Za-z])", masked))
            itemize_count += len(re.findall(r"\\begin\s*\{itemize\}", masked))
            enumerate_count += len(re.findall(r"\\begin\s*\{enumerate\}", masked))

            # Display-math counts (comment-stripped!)
            display_math_count += len(
                re.findall(
                    r"\\begin\s*\{(?:equation|align|gather|multline|flalign|alignat|eqnarray|displaymath)\*?\}",
                    masked,
                )
            )
            display_math_count += len(re.findall(r"\\\[", masked))
            # Count $$ opening pairs (excluding escaped \$)
            was_dollar_math = in_dollar_math
            unesc_dd = [m.start() for m in re.finditer(r"\$\$", masked) if leading_backslashes(masked, m.start()) % 2 == 0]
            if unesc_dd:
                for _ in unesc_dd:
                    if not in_dollar_math:
                        display_math_count += 1
                    in_dollar_math = not in_dollar_math

            # Never scan on comment-stripped, key-stripped line (skipping pure math/tabular blocks? No, scan prose & captions)
            key_clean = strip_keys_and_macros(code, strip_math=True, unwrap_text=True)
            if key_clean and compiled_rules:
                for term, repl, source, rx in compiled_rules:
                    if rx.search(key_clean):
                        never_hits.append((str(fpath), lno, term, repl, source, key_clean))

            # Track skipped environments for prose sentence metrics
            opens = re.findall(r"\\begin\s*\{([^}]+)\}", masked)
            closes = re.findall(r"\\end\s*\{([^}]+)\}", masked)

            was_skipping = bool(skip_stack) or in_bracket_math or was_dollar_math
            for env in opens:
                if env in SKIP_PROSE_ENVS:
                    skip_stack.append(env)
            if "\\[" in masked and "\\]" not in masked:
                in_bracket_math = True
            elif "\\]" in masked:
                in_bracket_math = False
            for env in closes:
                if skip_stack and skip_stack[-1] == env:
                    skip_stack.pop()
                elif env in skip_stack:
                    skip_stack.remove(env)

            if was_skipping or skip_stack or in_bracket_math or in_dollar_math:
                continue
            if "\\[" in masked and "\\]" in masked:
                # Strip single-line display math before prose test
                code = re.sub(r"\\\[.*?\\\]", " ", code)

            # Preserve prose after \parahead{...} and \item / \item[...]
            prose_candidate = strip_leading_parahead_or_item(code)
            if not prose_candidate.strip():
                continue
            if STRUCTURAL_ONLY_RE.match(prose_candidate):
                continue

            clean_prose = strip_keys_and_macros(prose_candidate, strip_math=True, unwrap_text=True)
            wc = count_words(clean_prose)
            if wc == 0:
                continue

            word_counts.append(wc)
            if VOICE_RE.search(clean_prose):
                voice_hits += 1
            if HEDGE_RE.search(clean_prose):
                hedge_hits += 1
            if TRANSITION_RE.search(clean_prose):
                transition_hits += 1

    return {
        "word_counts": word_counts,
        "voice_hits": voice_hits,
        "hedge_hits": hedge_hits,
        "transition_hits": transition_hits,
        "parahead_count": parahead_count,
        "itemize_count": itemize_count,
        "enumerate_count": enumerate_count,
        "display_math_count": display_math_count,
        "never_hits": sorted(never_hits, key=lambda x: (x[0], x[1], x[2].lower(), x[4])),
    }


def classify_sentence_length(med):
    if med <= 22:
        return "short"
    if med <= 30:
        return "medium"
    return "long"


def build_parser():
    parser = argparse.ArgumentParser(
        prog="style_metrics.py",
        description="Measure prose style dials and Never words/terms over manuscript .tex files.",
    )
    parser.add_argument(
        "--style",
        default=None,
        help="Path to style profile (default: notes/style.md if present).",
    )
    parser.add_argument(
        "--notation",
        default=None,
        help="Path to notation canon (default: notes/notation.md if present).",
    )
    parser.add_argument(
        "--pdf",
        default=None,
        help="Path to compiled PDF for math density (default: wkdrs/builds/main.pdf on whole-manuscript runs).",
    )
    parser.add_argument(
        "files",
        nargs="*",
        help="Target .tex files (default: all manus/secs/*.tex).",
    )
    return parser


def main(argv=None):
    parser = build_parser()
    args = parser.parse_args(argv)

    try:
        # Resolve target files
        default_secs = sorted(
            p for p in Path("manus/secs").glob("*.tex") if not p.name.startswith(".")
        ) if Path("manus/secs").is_dir() else []

        if args.files:
            files = [Path(f) for f in args.files]
            for f in files:
                ensure_regular_file(f)
            resolved_given = {f.resolve() for f in files}
            resolved_all = {p.resolve() for p in default_secs}
            is_scoped = not (resolved_all and resolved_given == resolved_all)
        else:
            if not default_secs:
                print("error: no target files given and no manus/secs/*.tex found", file=sys.stderr)
                return 1
            files = default_secs
            for f in files:
                ensure_regular_file(f)
            is_scoped = False

        # Load style.md
        dials = {}
        never_rules = []
        style_status = "absent"
        style_path = Path(args.style) if args.style is not None else Path("notes/style.md")
        if style_path.exists() or style_path.is_symlink():
            dials, style_never = parse_style_md(safe_read_text(style_path))
            for term, repl in style_never:
                never_rules.append((term, repl, str(style_path)))
            style_status = f"loaded ({style_path})"
        elif args.style is not None:
            raise FileNotFoundError(f"style file not found: {args.style}")

        # Load notation.md
        notation_status = "absent"
        notation_path = Path(args.notation) if args.notation is not None else Path("notes/notation.md")
        if notation_path.exists() or notation_path.is_symlink():
            not_never = parse_notation_never(safe_read_text(notation_path))
            for term, use_val in not_never:
                never_rules.append((term, use_val, str(notation_path)))
            notation_status = f"loaded ({notation_path})"
        elif args.notation is not None:
            raise FileNotFoundError(f"notation file not found: {args.notation}")

        metrics = analyze_files(files, never_rules)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1

    wcs = sorted(metrics["word_counts"])
    tot = len(wcs)
    list_total = metrics["itemize_count"] + metrics["enumerate_count"]
    parahead_count = metrics["parahead_count"]
    eq_count = metrics["display_math_count"]

    def target_tag(dial_name):
        val = dials.get(dial_name)
        return f" (target: {val})" if val else ""

    print(f"# Style Metrics ({len(files)} file(s), {'scoped' if is_scoped else 'whole-manuscript'})")
    print(f"Files: {', '.join(str(f) for f in files)}")
    print(f"Style profile: {style_status} | Notation canon: {notation_status}")
    print(f"Prose lines measured: {tot}")

    print("\n## Dials")
    if tot == 0:
        print(f"- sentence length{target_tag('sentence length')}: not measured — 0 prose lines")
        print(f"- sentence rhythm{target_tag('sentence rhythm')}: not measured — 0 prose lines")
        print(f"- voice{target_tag('voice')}: not measured — 0 prose lines")
        print(f"- transitions{target_tag('transitions')}: not measured — 0 prose lines")
        print(f"- hedging{target_tag('hedging')}: not measured — 0 prose lines")
    else:
        med = statistics.median(wcs)
        mean = statistics.mean(wcs)
        stdev = statistics.pstdev(wcs) if tot > 1 else 0.0
        cv = (stdev / mean) if mean > 0 else 0.0
        p25 = percentile(wcs, 0.25)
        p75 = percentile(wcs, 0.75)
        iqr = p75 - p25
        short_n = sum(1 for w in wcs if w <= 22)
        med_n = sum(1 for w in wcs if 22 < w <= 30)
        long_n = sum(1 for w in wcs if w > 30)
        band = classify_sentence_length(med)
        print(
            f"- sentence length{target_tag('sentence length')}: median {med:.1f} words "
            f"[{band}] (mean {mean:.1f}, min {wcs[0]}, max {wcs[-1]})"
        )
        print(
            f"- sentence rhythm{target_tag('sentence rhythm')}: IQR {iqr:.1f} "
            f"(p25={p25:.1f}, p75={p75:.1f}), stdev {stdev:.1f}, CV {cv:.2f} "
            f"[short={short_n}, medium={med_n}, long={long_n}] (judgment-assisted)"
        )
        fp_rate = 100.0 * metrics["voice_hits"] / tot
        print(
            f"- voice{target_tag('voice')}: {fp_rate:.1f} per 100 sentences "
            f"({metrics['voice_hits']}/{tot} we/our/us)"
        )
        tr_rate = 100.0 * metrics["transition_hits"] / tot
        print(
            f"- transitions{target_tag('transitions')}: {tr_rate:.1f} per 100 sentences "
            f"({metrics['transition_hits']}/{tot} explicit connectives; judgment-assisted)"
        )
        hg_rate = 100.0 * metrics["hedge_hits"] / tot
        print(
            f"- hedging{target_tag('hedging')}: {hg_rate:.1f} per 100 sentences "
            f"({metrics['hedge_hits']}/{tot} hedged sentences)"
        )

    print(
        f"- enumeration{target_tag('enumeration')}: \\parahead={parahead_count}, "
        f"lists={list_total} (itemize={metrics['itemize_count']}, enumerate={metrics['enumerate_count']})"
    )

    # Math density
    if is_scoped and args.pdf is None:
        print(
            f"- math density{target_tag('math density')}: not measured per page — scoped run "
            f"({eq_count} display-math env(s) in scope; pass --pdf or run over all manus/secs/*.tex)"
        )
    else:
        pdf_path = Path(args.pdf) if args.pdf is not None else Path("wkdrs/builds/main.pdf")
        if args.pdf is None and not pdf_path.exists() and Path("wkdrs/builds").is_dir():
            reg_pdfs = []
            for cand in Path("wkdrs/builds").glob("*.pdf"):
                try:
                    st = cand.stat()
                    if stat.S_ISREG(st.st_mode):
                        reg_pdfs.append((st.st_mtime, cand))
                except OSError:
                    continue
            if reg_pdfs:
                reg_pdfs.sort(key=lambda item: (-item[0], item[1].name))
                pdf_path = reg_pdfs[0][1]
        pages, reason = get_pdf_pages(pdf_path)
        if pages is None:
            print(
                f"- math density{target_tag('math density')}: not measured — {reason} "
                f"({eq_count} display-math env(s) counted)"
            )
        else:
            print(
                f"- math density{target_tag('math density')}: {eq_count / pages:.2f} per page "
                f"({eq_count} display-math env(s) / {pages} page(s) in {pdf_path})"
            )

    never_hits = metrics["never_hits"]
    print(f"\n## Never violations ({len(never_hits)})")
    if not never_hits:
        print("(none)")
    else:
        for fstr, lno, term, repl, source, snippet in never_hits:
            use_note = f" -> use: {repl}" if repl else ""
            short_snip = snippet if len(snippet) <= 120 else snippet[:117] + "..."
            print(f'- {fstr}:{lno}: "{term}" ({source}{use_note}) | {short_snip}')

    return 2 if never_hits else 0


if __name__ == "__main__":
    sys.exit(main())
