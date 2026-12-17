#!/usr/bin/env python3
"""Verify exact conservation of protected LaTeX content across copy-editing passes.

Strictly read-only on repository files.

Usage:
  check_conservation.py <before-tex> <after-tex>
  check_conservation.py --git [path ...]

Checks exact conservation of:
  - numeric tokens in prose
  - math spans ($...$, $$...$$, \\(...\\), \\[...\\], equation*/align*/gather*/multline*/...)
  - citation, reference, and label keys (\\cite*, \\nocite, \\ref, \\eqref, \\autoref,
    \\figref, \\tabref, \\eqnref, \\algref, \\cref, \\Cref, \\label)
  - % src: comment lines
  - \\todo{...} markers and arguments
  - for manus/tabs/ and manus/figs/ float files: byte-identical non-\\caption lines

Exit codes: 0 = conserved, 2 = violations found, 1 = error.
"""

import argparse
from collections import Counter
import difflib
from pathlib import Path, PurePosixPath
import re
import stat
import subprocess
import sys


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

MATH_ENVS = frozenset({
    "equation", "equation*",
    "align", "align*",
    "gather", "gather*",
    "multline", "multline*",
    "eqnarray", "eqnarray*",
    "flalign", "flalign*",
    "alignat", "alignat*",
    "displaymath", "math",
})

REF_COMMANDS = frozenset({
    "ref", "eqref", "autoref", "figref", "tabref", "eqnref",
    "algref", "cref", "Cref", "pageref", "nameref",
})

MASK_ONLY_COMMANDS = frozenset({
    "input", "include", "includegraphics", "bibliography", "bibliographystyle",
})

NUM_RE = re.compile(
    r"(?:(?<![A-Za-z0-9_.)}\]–—-])[+-])?"
    r"(?:\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?|(?<![A-Za-z0-9_.])\.\d+)"
    r"(?:[eE][+-]?\d+)?"
)


def ensure_regular_file(path):
    if not path.exists() and not path.is_symlink():
        raise FileNotFoundError(f"missing file: {path}")
    st = path.stat()
    if not stat.S_ISREG(st.st_mode):
        raise ValueError(f"not a regular file: {path}")


def read_bytes_safe(path):
    ensure_regular_file(path)
    return path.read_bytes()


def is_float_tex_path(path_str):
    """Return True if path_str points directly under manus/tabs/ or manus/figs/ (not figs/srcs/)."""
    parts = PurePosixPath(Path(path_str).as_posix()).parts
    if len(parts) < 3 or not parts[-1].endswith(".tex"):
        return False
    return parts[-3:-1] in (("manus", "tabs"), ("manus", "figs"))


def strip_tex_comment(line):
    """Return (code_part, comment_part) splitting at first unescaped '%' (even-backslash rule)."""
    bs = 0
    for idx, ch in enumerate(line):
        if ch == "%" and bs % 2 == 0:
            return line[:idx], line[idx:]
        bs = bs + 1 if ch == "\\" else 0
    return line, ""


def split_code_and_src_comments(text):
    """Return (comment_stripped_code, list_of_src_comments)."""
    code_lines = []
    src_comments = []
    for raw in text.splitlines(keepends=True):
        nl = "\n" if raw.endswith("\n") else ""
        line = raw.rstrip("\r\n")
        code, comment = strip_tex_comment(line)
        code_lines.append(code + nl)
        if comment and re.match(r"^%\s*src\b", comment):
            src_comments.append(comment.rstrip())
    return "".join(code_lines), src_comments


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


def leading_backslashes(text, idx):
    c = 0
    j = idx - 1
    while j >= 0 and text[j] == "\\":
        c += 1
        j -= 1
    return c


def mask_span(chars, start, end):
    for k in range(start, end):
        if chars[k] != "\n":
            chars[k] = " "


def extract_todos(code):
    """Extract all \\todo{...} arguments and return (todos, spans)."""
    todos = []
    spans = []
    n = len(code)
    i = 0
    while i < n:
        if code[i] != "\\":
            i += 1
            continue
        bs_start = i
        while i < n and code[i] == "\\":
            i += 1
        if (i - bs_start) % 2 == 0:
            continue
        cmd_start = i - 1
        name_start = i
        while i < n and code[i].isalpha():
            i += 1
        if code[name_start:i] != "todo":
            continue
        p = skip_ws(code, i)
        if p < n and code[p] == "{":
            arg, end_p = consume_balanced(code, p, "{", "}")
            if arg is not None:
                todos.append(f"\\todo{{{arg.replace(chr(13) + chr(10), chr(10))}}}")
                spans.append((cmd_start, end_p))
                i = end_p
                continue
    return todos, spans


def extract_math_spans(code, skip_ranges):
    """Extract math spans outside skip_ranges. Returns (spans_text, ranges)."""
    # Build quick skip mask
    n = len(code)
    skipped = [False] * n
    for s, e in skip_ranges:
        for k in range(s, min(e, n)):
            skipped[k] = True

    math_texts = []
    math_ranges = []
    i = 0
    while i < n:
        if skipped[i]:
            i += 1
            continue

        # Check \begin{math_env} ... \end{math_env}
        if code[i] == "\\" and leading_backslashes(code, i) % 2 == 0:
            # Handle \[ ... \] and \( ... \)
            if i + 1 < n and code[i + 1] in ("[", "("):
                open_ch = code[i + 1]
                close_seq = "\\]" if open_ch == "[" else "\\)"
                j = i + 2
                found = -1
                while j < n:
                    idx = code.find(close_seq, j)
                    if idx == -1:
                        break
                    if leading_backslashes(code, idx) % 2 == 0:
                        found = idx + 2
                        break
                    j = idx + 1
                if found != -1:
                    math_texts.append(code[i:found].replace("\r\n", "\n"))
                    math_ranges.append((i, found))
                    i = found
                    continue

            if code.startswith("\\begin", i) and (i + 6 == n or not code[i + 6].isalpha()):
                p = skip_ws(code, i + 6)
                if p < n and code[p] == "{":
                    env_name, after_env = consume_balanced(code, p, "{", "}")
                    if env_name in MATH_ENVS:
                        end_pat = re.compile(r"\\end\s*\{" + re.escape(env_name) + r"\}")
                        j = after_env
                        found = -1
                        for m in end_pat.finditer(code, j):
                            if leading_backslashes(code, m.start()) % 2 == 0:
                                found = m.end()
                                break
                        if found != -1:
                            math_texts.append(code[i:found].replace("\r\n", "\n"))
                            math_ranges.append((i, found))
                            i = found
                            continue

        # Check $$...$$ and $...$
        if code[i] == "$" and leading_backslashes(code, i) % 2 == 0:
            if i + 1 < n and code[i + 1] == "$":
                j = i + 2
                found = -1
                while j < n:
                    idx = code.find("$$", j)
                    if idx == -1:
                        break
                    if leading_backslashes(code, idx) % 2 == 0:
                        found = idx + 2
                        break
                    j = idx + 1
                if found != -1:
                    math_texts.append(code[i:found].replace("\r\n", "\n"))
                    math_ranges.append((i, found))
                    i = found
                    continue
            else:
                j = i + 1
                found = -1
                while j < n:
                    idx = code.find("$", j)
                    if idx == -1:
                        break
                    if leading_backslashes(code, idx) % 2 == 0:
                        found = idx + 1
                        break
                    j = idx + 1
                if found != -1:
                    math_texts.append(code[i:found].replace("\r\n", "\n"))
                    math_ranges.append((i, found))
                    i = found
                    continue

        i += 1
    return math_texts, math_ranges


def extract_keys_and_mask_ranges(code):
    """Extract citation, reference, and label keys, plus ranges to mask before numeric extraction."""
    keys = []
    mask_ranges = []
    n = len(code)
    i = 0
    while i < n:
        if code[i] != "\\":
            i += 1
            continue
        bs_start = i
        while i < n and code[i] == "\\":
            i += 1
        if (i - bs_start) % 2 == 0:
            continue
        cmd_start = i - 1
        name_start = i
        while i < n and code[i].isalpha():
            i += 1
        cmd = code[name_start:i]
        if not cmd:
            i += 1
            continue

        is_cite = (
            bool(re.fullmatch(r"(?:[Cc]ite[a-zA-Z]*|nocite|parencite|textcite|autocite)", cmd))
            and cmd.lower() not in NON_KEY_CITE_COMMANDS
        )
        is_ref = cmd in REF_COMMANDS
        is_label = cmd == "label"
        is_mask_only = cmd in MASK_ONLY_COMMANDS

        if not (is_cite or is_ref or is_label or is_mask_only):
            continue

        pos = i
        if pos < n and code[pos] == "*":
            pos += 1
        # Optional [...] args (citations, includegraphics, etc.)
        while True:
            p2 = skip_ws(code, pos)
            if p2 < n and code[p2] == "[":
                opt, p3 = consume_balanced(code, p2, "[", "]")
                if opt is None:
                    break
                pos = p3
            else:
                break
        p2 = skip_ws(code, pos)
        if p2 >= n or code[p2] != "{":
            continue
        arg, end_pos = consume_balanced(code, p2, "{", "}")
        if arg is None:
            continue

        if is_cite:
            for k in arg.split(","):
                k = k.strip()
                if not k:
                    continue
                if cmd == "nocite" and k == "*":
                    keys.append("nocite:*")
                else:
                    keys.append(f"cite:{k}")
        elif is_ref:
            for k in arg.split(","):
                k = k.strip()
                if k:
                    keys.append(f"ref:{k}")
            # \algref{alg:x}{ln:y} takes an optional immediately adjacent second brace group
            if cmd == "algref" and end_pos < n and code[end_pos] == "{":
                arg2, end_pos2 = consume_balanced(code, end_pos, "{", "}")
                if arg2 is not None:
                    if arg2.strip():
                        keys.append(f"ref:{arg2.strip()}")
                    end_pos = end_pos2
        elif is_label:
            if arg.strip():
                keys.append(f"label:{arg.strip()}")

        if is_cite:
            # Mask only the {keys} argument so numeric page notes inside optional [...] stay conserved.
            mask_ranges.append((p2, end_pos))
        else:
            mask_ranges.append((cmd_start, end_pos))
        i = end_pos

    return keys, mask_ranges


def extract_numeric_tokens(code, mask_ranges):
    chars = list(code)
    for s, e in mask_ranges:
        mask_span(chars, s, min(e, len(chars)))
    masked = "".join(chars)
    return NUM_RE.findall(masked)


def strip_caption_bodies_bytes(raw_bytes):
    """Replace contents of every uncommented \\(sub)?caption[...]{...} with a canonical marker.

    Everything outside caption arguments is preserved byte-for-byte.
    """
    text = raw_bytes.decode("latin-1")
    n = len(text)
    out = []
    i = 0
    caption_idx = 0
    in_comment = False
    while i < n:
        ch = text[i]
        if in_comment:
            out.append(ch)
            if ch == "\n":
                in_comment = False
            i += 1
            continue
        if ch == "%" and leading_backslashes(text, i) % 2 == 0:
            in_comment = True
            out.append(ch)
            i += 1
            continue
        if ch == "\\" and leading_backslashes(text, i) % 2 == 0:
            m = re.match(r"\\((?:sub)?caption)\b", text[i:])
            if m:
                cmd_end = i + m.end()
                pos = cmd_end
                # Optional [...] short caption
                p_opt = skip_ws(text, pos)
                has_opt = False
                if p_opt < n and text[p_opt] == "[":
                    opt_val, p_after_opt = consume_balanced_comment_aware(text, p_opt, "[", "]")
                    if opt_val is not None:
                        has_opt = True
                        pos = p_after_opt
                p_arg = skip_ws(text, pos)
                if p_arg < n and text[p_arg] == "{":
                    arg_val, p_after_arg = consume_balanced_comment_aware(text, p_arg, "{", "}")
                    if arg_val is not None:
                        marker = f"\\{m.group(1)}"
                        if has_opt:
                            marker += f"[<CAPTION_OPT_{caption_idx}>]"
                        marker += f"{{<CAPTION_BODY_{caption_idx}>}}"
                        out.append(marker)
                        caption_idx += 1
                        i = p_after_arg
                        continue
        out.append(ch)
        i += 1
    return "".join(out).encode("latin-1")


def consume_balanced_comment_aware(text, pos, open_ch, close_ch):
    """Balanced delimiter scan that skips TeX '%' comments so braces inside comments don't unbalance."""
    n = len(text)
    if pos >= n or text[pos] != open_ch:
        return None, pos
    depth = 0
    brace_depth = 0
    start = pos + 1
    i = pos
    in_comment = False
    while i < n:
        ch = text[i]
        if in_comment:
            if ch == "\n":
                in_comment = False
            i += 1
            continue
        if ch == "%" and leading_backslashes(text, i) % 2 == 0:
            in_comment = True
            i += 1
            continue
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


def extract_inventory(raw_bytes):
    text = raw_bytes.decode("utf-8", errors="replace")
    code, src_comments = split_code_and_src_comments(text)
    todos, todo_ranges = extract_todos(code)
    math_spans, math_ranges = extract_math_spans(code, todo_ranges)
    keys, key_ranges = extract_keys_and_mask_ranges(code)
    nums = extract_numeric_tokens(code, todo_ranges + math_ranges + key_ranges)
    return {
        "numeric": Counter(nums),
        "math": Counter(math_spans),
        "keys": Counter(keys),
        "src_comments": Counter(src_comments),
        "todos": Counter(todos),
    }


def diff_counters(before_c, after_c):
    removed = []
    added = []
    for item in sorted(set(before_c.keys()) | set(after_c.keys())):
        b = before_c.get(item, 0)
        a = after_c.get(item, 0)
        if b > a:
            removed.append((item, b - a))
        elif a > b:
            added.append((item, a - b))
    return removed, added


def check_pair(label, before_bytes, after_bytes, check_non_caption):
    """Compare before_bytes vs after_bytes; return list of violation messages."""
    violations = []
    before_inv = extract_inventory(before_bytes)
    after_inv = extract_inventory(after_bytes)

    categories = (
        ("numeric", "numeric tokens"),
        ("math", "math spans"),
        ("keys", "citation/ref/label keys"),
        ("src_comments", "% src: comment lines"),
        ("todos", "\\todo{...} markers"),
    )
    for key, title in categories:
        removed, added = diff_counters(before_inv[key], after_inv[key])
        if removed or added:
            lines = [f"[{label}] {title} not conserved:"]
            for item, count in removed:
                suffix = f" (x{count})" if count > 1 else ""
                lines.append(f"  - {item}{suffix}")
            for item, count in added:
                suffix = f" (x{count})" if count > 1 else ""
                lines.append(f"  + {item}{suffix}")
            violations.append("\n".join(lines))

    if check_non_caption:
        b_skel = strip_caption_bodies_bytes(before_bytes)
        a_skel = strip_caption_bodies_bytes(after_bytes)
        if b_skel != a_skel:
            b_lines = b_skel.decode("utf-8", errors="replace").splitlines(keepends=True)
            a_lines = a_skel.decode("utf-8", errors="replace").splitlines(keepends=True)
            diff_lines = list(
                difflib.unified_diff(
                    b_lines,
                    a_lines,
                    fromfile=f"before:{label} (non-caption)",
                    tofile=f"after:{label} (non-caption)",
                    n=1,
                )
            )
            body = "".join(diff_lines).rstrip("\n")
            if not body:
                body = "  (byte-level difference in line endings or non-caption bytes)"
            violations.append(f"[{label}] non-\\caption lines are not byte-identical:\n{body}")

    return violations


def run_git(repo_root, *args):
    return subprocess.run(
        ["git", "-C", str(repo_root), *args],
        capture_output=True,
        timeout=30,
    )


def cmd_git_mode(paths, kind_override):
    top = subprocess.run(
        ["git", "rev-parse", "--show-toplevel"],
        capture_output=True,
        text=True,
        timeout=30,
    )
    if top.returncode != 0:
        raise ValueError("not inside a git repository")
    repo_root = Path(top.stdout.strip()).resolve()
    cwd = Path.cwd().resolve()

    head_chk = run_git(repo_root, "rev-parse", "--verify", "HEAD")
    if head_chk.returncode != 0:
        raise ValueError("git HEAD does not exist")

    rel_paths = []
    if paths:
        for p_str in paths:
            p = Path(p_str)
            abs_p = p.resolve() if p.is_absolute() else (cwd / p).resolve()
            try:
                rel = abs_p.relative_to(repo_root).as_posix()
            except ValueError as exc:
                raise ValueError(f"path outside git repository: {p_str}") from exc
            rel_paths.append(rel)
        rel_paths = sorted(set(rel_paths))
    else:
        diff_res = run_git(
            repo_root,
            "diff",
            "--name-only",
            "HEAD",
            "--",
            "manus/secs",
            "manus/tabs",
            "manus/figs",
        )
        if diff_res.returncode != 0:
            raise ValueError(diff_res.stderr.decode("utf-8", errors="replace").strip() or "git diff failed")
        for line in diff_res.stdout.decode("utf-8", errors="replace").splitlines():
            rel = line.strip()
            if not rel or not rel.endswith(".tex"):
                continue
            if rel.startswith("manus/figs/srcs/"):
                continue
            rel_paths.append(rel)
        rel_paths = sorted(set(rel_paths))

    if not rel_paths:
        print("OK: no modified manuscript .tex files to check.")
        return 0

    all_violations = []
    for rel in rel_paths:
        show = run_git(repo_root, "show", f"HEAD:{rel}")
        if show.returncode != 0:
            raise ValueError(f"{rel} is not in git HEAD")
        after_path = repo_root / rel
        after_bytes = read_bytes_safe(after_path)
        check_nc = (kind_override in ("tab", "fig")) or (
            kind_override == "auto" and is_float_tex_path(rel)
        )
        all_violations.extend(check_pair(rel, show.stdout, after_bytes, check_nc))

    if all_violations:
        print(f"VIOLATION: {len(all_violations)} conservation violation(s) across {len(rel_paths)} file(s):")
        for v in all_violations:
            print(v)
        return 2

    print(f"OK: conserved across {len(rel_paths)} file(s): {', '.join(rel_paths)}")
    return 0


def cmd_file_mode(before_path_str, after_path_str, kind_override):
    before_path = Path(before_path_str)
    after_path = Path(after_path_str)
    before_bytes = read_bytes_safe(before_path)
    after_bytes = read_bytes_safe(after_path)

    check_nc = (kind_override in ("tab", "fig")) or (
        kind_override == "auto"
        and (is_float_tex_path(before_path_str) or is_float_tex_path(after_path_str))
    )
    label = after_path_str
    violations = check_pair(label, before_bytes, after_bytes, check_nc)
    if violations:
        print(f"VIOLATION: {len(violations)} conservation violation(s) in {label}:")
        for v in violations:
            print(v)
        return 2

    print(f"OK: conserved ({before_path_str} -> {after_path_str})")
    return 0


def build_parser():
    parser = argparse.ArgumentParser(
        prog="check_conservation.py",
        description="Verify exact conservation of numbers, math, cite/ref/label keys, % src: comments, \\todo{}, and non-\\caption lines.",
    )
    parser.add_argument(
        "--git",
        action="store_true",
        help="Compare git HEAD vs working tree for given paths (or all modified manus/{secs,tabs,figs}/*.tex).",
    )
    parser.add_argument(
        "--kind",
        choices=("auto", "sec", "tab", "fig"),
        default="auto",
        help="Override float detection for non-\\caption byte-identity check (default: auto from path).",
    )
    parser.add_argument(
        "paths",
        nargs="*",
        help="Without --git: <before-tex> <after-tex>. With --git: optional paths to check.",
    )
    return parser


def main(argv=None):
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        if args.git:
            return cmd_git_mode(args.paths, args.kind)
        if len(args.paths) != 2:
            parser.error("provide <before-tex> <after-tex>, or use --git [path ...]")
        return cmd_file_mode(args.paths[0], args.paths[1], args.kind)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
