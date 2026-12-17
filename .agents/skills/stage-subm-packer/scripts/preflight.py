#!/usr/bin/env python3
"""Deterministic submission preflight, venue-conversion scan, and package verification.

Strictly read-only on repository files and package directories.

Subcommands:
  gate [--mode review|camera] [--cycle <cycle>]
      Verify git clean tree, freeze tag availability, venue.yml confirmation and fields,
      .env ANON mode match, notes/adopt.md backfilled gate, mates/MANIFEST.md integrity,
      open promises (camera / response-letter), notes/claims.md statuses, and open
      audit follow-ups (claims_followups.md / cites_followups.md).
  convert-scan
      Scan manus/main.tex, secs/, tabs/, figs/ for needed compat.sty packages,
      stage.cls-only commands, and all referenced figs/srcs/ graphics.
  verify-pkg <pkg-dir> [--anon] [--compile]
      Check package directory for forbidden build/source files, /Users/ or /home/ leaks,
      anonymity leaks and comment warnings (--anon), and standalone compilation with
      clean TEXINPUTS="" BSTINPUTS="" (--compile).

Exit codes: 0 = clean/ok, 2 = findings/blockers/violations, 1 = error.
"""

import argparse
from collections import defaultdict
import datetime
import fnmatch
import hashlib
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import subprocess
import sys
import tempfile


GRAPHIC_EXTS = (".pdf", ".png", ".jpg", ".jpeg", ".eps", ".mps", ".svg")

FORBIDDEN_DIR_NAMES = frozenset({".build", "mates", "notes", "tasks", "wkdrs", ".git"})
FORBIDDEN_FILE_EXTS = (
    ".aux", ".log", ".fls", ".fdb_latexmk", ".synctex.gz",
    ".pptx", ".py", ".drawio", ".sources.md", ".render.yml",
)
FORBIDDEN_FILE_NAMES = frozenset({".env", ".DS_Store"})

PATH_LEAK_RE = re.compile(
    r"(?<![A-Za-z0-9_])(?:/(?:Users|home)/[^\s\"'`}\]>]+|[A-Za-z]:\\Users\\[^\s\"'`}\]>]+)"
)
EMAIL_RE = re.compile(
    r"[A-Za-z0-9._+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}"
)
IMAGE_AT_EXT_RE = re.compile(r"\.(?:png|jpe?g|pdf|eps|svg|tex)$", flags=re.IGNORECASE)

# compat.sty package triggers over comment-stripped, \\-masked TeX code.
COMPAT_PACKAGE_RULES = (
    (
        "algorithm",
        re.compile(
            r"\\begin\s*\{(?:algorithm\*?|algorithmic)\}"
            r"|\\(?:State|Require|Ensure|EndFor|EndWhile|EndIf|ElsIf|Procedure|Function)(?![A-Za-z])"
        ),
        "algorithm + algpseudocode",
    ),
    (
        "bm",
        re.compile(r"\\bm(?![A-Za-z])"),
        "bm",
    ),
    (
        "cleveref",
        re.compile(r"\\(?:[Cc]ref|[Cc]pageref|[Cc]refrange|name[Cc]ref|labelcref|[Cc]refname)(?![A-Za-z])"),
        "cleveref",
    ),
    (
        "enumitem",
        re.compile(r"\\begin\s*\{(?:itemize|enumerate|description)\}\s*\[|\\(?:setlist|newlist|restartlist)(?![A-Za-z])"),
        "enumitem",
    ),
    (
        "hyperref",
        re.compile(r"\\(?:href|autoref|nameref|texorpdfstring|phantomsection|hypersetup|hypertarget|hyperlink)(?![A-Za-z])"),
        "hyperref",
    ),
    (
        "mathtools",
        re.compile(
            r"\\(?:coloneqq|eqqcolon|DeclarePairedDelimiter|mathclap|mathllap|mathrlap|"
            r"shortintertext|MoveEqLeft|xRightarrow|xLeftarrow|xhookrightarrow|prescript|"
            r"vcentcolon|dblcolon|underbracket|overbracket|cramped)(?![A-Za-z])"
            r"|\\begin\s*\{(?:dcases|rcases|[pbBvV]matrix\*)\}"
        ),
        "mathtools",
    ),
    (
        "natbib",
        re.compile(
            r"\\(?:[Cc]ite[pt]|citealt|citealp|citeauthor|citeyear|citeyearpar|"
            r"citetext|citenum|citefullauthor)(?![A-Za-z])"
        ),
        "natbib",
    ),
    (
        "nicematrix",
        re.compile(
            r"\\begin\s*\{(?:NiceTabular\*?|NiceTabularX|NiceMatrix|[pb]NiceMatrix|NiceArray)\}"
            r"|\\(?:CodeBefore|CodeAfter)(?![A-Za-z])"
        ),
        "nicematrix",
    ),
    (
        "placeins",
        re.compile(r"\\FloatBarrier(?![A-Za-z])"),
        "placeins",
    ),
    (
        "siunitx",
        re.compile(r"\\(?:SI|si|num|ang|qty|unit|numlist|numrange|SIrange|qtyrange|sisetup)(?![A-Za-z])\s*[\[{]"),
        "siunitx",
    ),
    (
        "tcolorbox",
        re.compile(r"\\begin\s*\{tcolorbox\}|\\(?:tcbox|newtcolorbox|tcbset|tcblower)(?![A-Za-z])"),
        "tcolorbox",
    ),
    (
        "url",
        re.compile(r"\\(?:url|nolinkurl)(?![A-Za-z])\s*\{"),
        "url",
    ),
)

STAGE_CLS_ONLY_RE = re.compile(
    r"\\(affiliation|contribution|keywords|code|demo|project|dataset|"
    r"correspondence|email|paperdate|paperstyle|papercolor|papertheme|"
    r"beginappendix|metadata|abstract)(?![A-Za-z])"
)


def _raise_walk_error(error):
    raise error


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
    """Parse YAML frontmatter scalars and simple list fields (e.g. sources:)."""
    lines = text.splitlines()
    if not lines or lines[0].rstrip(" \t\r") != "---":
        return None
    fields = {}
    cur_list_key = None
    for raw in lines[1:]:
        line = raw.rstrip("\r")
        if line.rstrip(" \t") == "---":
            return fields
        m = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", line)
        if m:
            key = m.group(1).lower()
            val = strip_yaml_value(m.group(2))
            if key not in fields:
                fields[key] = val
            cur_list_key = key if not val else None
        elif cur_list_key is not None and re.match(r"^\s*-\s+", line):
            item = strip_yaml_value(re.sub(r"^\s*-\s+", "", line))
            if item:
                prev = fields.get(cur_list_key, "")
                fields[cur_list_key] = f"{prev}, {item}" if prev else item
        elif not line.startswith((" ", "\t")):
            cur_list_key = None
    return None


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


def read_env_value(root, key, default=""):
    """Read env var with STAGE precedence: environment -> .env (last assignment) -> default."""
    env_val = os.environ.get(key)
    if env_val is not None and env_val != "":
        return env_val
    env_file = root / ".env"
    if not env_file.exists() and not env_file.is_symlink():
        return default
    text = safe_read_text(env_file, root=root)
    val = None
    pat = re.compile(r"^\s*(?:export\s+)?" + re.escape(key) + r"=(.*)$")
    for raw in text.splitlines():
        m = pat.match(raw.rstrip("\r"))
        if m:
            val = m.group(1)
    if val is None or val == "":
        return default
    if len(val) >= 2 and ((val[0] == '"' and val[-1] == '"') or (val[0] == "'" and val[-1] == "'")):
        val = val[1:-1]
    return val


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


def strip_tex_comment(line):
    bs = 0
    for idx, ch in enumerate(line):
        if ch == "%" and bs % 2 == 0:
            return line[:idx], line[idx:]
        bs = bs + 1 if ch == "\\" else 0
    return line, ""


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


def parse_open_boxes(text):
    """Return list of (line_no, joined_text) for every unchecked `- [ ]` item."""
    items = []
    cur_lno = None
    cur_parts = []
    in_fence = False

    def flush():
        nonlocal cur_lno, cur_parts
        if cur_lno is not None:
            items.append((cur_lno, " ".join(cur_parts).strip()))
        cur_lno = None
        cur_parts = []

    for lno, raw in enumerate(text.splitlines(), start=1):
        line = raw.rstrip("\r")
        if re.match(r"^\s*```", line):
            in_fence = not in_fence
            flush()
            continue
        if in_fence:
            continue
        m_open = re.match(r"^\s*-\s*\[ \]\s*(.*)$", line)
        if m_open:
            flush()
            cur_lno = lno
            cur_parts = [m_open.group(1).strip()]
            continue
        if re.match(r"^\s*-\s*\[[xX]\]", line):
            flush()
            continue
        if cur_lno is not None and re.match(r"^\s+\S", line):
            cur_parts.append(line.strip())
            continue
        flush()
    flush()
    return items


def parse_claims_table(text):
    """Parse notes/claims.md table rows."""
    rows = []
    headers = None
    for raw in text.splitlines():
        line = raw.rstrip("\r")
        cells = split_md_row(line)
        if cells is None:
            headers = None
            continue
        if is_md_separator(cells):
            continue
        if headers is None:
            lower = [c.strip().lower() for c in cells]
            if "id" in lower and "status" in lower:
                headers = lower
            continue
        row = {headers[i]: cells[i] for i in range(min(len(headers), len(cells)))}
        rows.append(row)
    return rows


def check_manifest_integrity(root):
    """Verify disk sha256 of every file listed in mates/MANIFEST.md."""
    manifest = root / "mates/MANIFEST.md"
    if not manifest.exists() and not manifest.is_symlink():
        return []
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

    blockers = []
    for key in sorted(entries):
        rec_sha = entries[key].get("sha256", "").lower()
        mp = root / "mates" / key
        if not mp.exists() and not mp.is_symlink():
            blockers.append(f"[manifest-missing-file] mates/{key} listed in mates/MANIFEST.md is absent on disk")
            continue
        disk_sha = sha256_file(mp, root=root)
        if rec_sha and rec_sha != "n/a" and disk_sha != rec_sha:
            blockers.append(
                f"[manifest-tampered] mates/{key} disk sha256 ({disk_sha[:12]}) != MANIFEST.md ({rec_sha[:12]})"
            )
    return blockers


def has_received_response(root, cycle):
    """Return True if cycls/<cycle>/response/ has a RESPONSE_*.md whose sources: names received_*."""
    resp_dir = root / "cycls" / cycle / "response"
    if not resp_dir.is_dir():
        return False
    for cand in sorted(resp_dir.glob("RESPONSE_*.md")):
        fm = parse_frontmatter(safe_read_text(cand, root=root)) or {}
        sources = fm.get("sources", "")
        if re.search(r"\breceived_", sources):
            return True
    return False


def check_camera_main_tex(root):
    """In camera mode, flag placeholder title, placeholder anonymous author, or anon class option."""
    main_tex = root / "manus/main.tex"
    if not main_tex.exists() and not main_tex.is_symlink():
        return []
    text = safe_read_text(main_tex, root=root)
    stream, line_starts = build_tex_stream(text)
    masked = re.sub(r"\\\\", "\x01\x01", stream)
    blockers = []

    m_title = re.search(r"\\title\s*\{\s*Untitled\s+STAGE\s+Manuscript\s*\}", masked)
    if m_title:
        lno = offset_to_line(line_starts, m_title.start())
        blockers.append(f"[camera-placeholder] manus/main.tex:{lno}: still carries placeholder \\title{{Untitled STAGE Manuscript}}")

    m_auth = re.search(r"\\author(?:\[[^\]]*\])?\s*\{\s*Anonymous\s+Authors?\s*\}", masked, flags=re.IGNORECASE)
    if m_auth:
        lno = offset_to_line(line_starts, m_auth.start())
        blockers.append(f"[camera-placeholder] manus/main.tex:{lno}: still carries placeholder \\author{{Anonymous Authors}}")

    m_doc = re.search(r"\\documentclass\s*(?:\[([^\]]*)\])?\s*\{\s*stys/stage\s*\}", masked)
    if m_doc and m_doc.group(1):
        opts = [o.strip() for o in m_doc.group(1).split(",")]
        if "anon" in opts:
            lno = offset_to_line(line_starts, m_doc.start())
            blockers.append(f"[camera-anon-option] manus/main.tex:{lno}: \\documentclass still carries the 'anon' option")
    return blockers


def cmd_gate(root, mode, cycle_arg):
    cycle = resolve_cycle(root, cycle_arg)
    today = datetime.date.today().isoformat()
    blockers = []
    soft_findings = []

    # 1. Git clean tree + freeze tag
    in_git = subprocess.run(
        ["git", "-C", str(root), "rev-parse", "--is-inside-work-tree"],
        capture_output=True,
        text=True,
        timeout=20,
    )
    if in_git.returncode != 0:
        blockers.append("[git-missing] not inside a git working tree (cannot verify clean tree or freeze tag)")
    else:
        watch_paths = [
            "manus",
            "mates",
            "notes",
            "cycls",
            f"tasks/{cycle}_promises.md",
            "tasks/claims_followups.md",
            "tasks/cites_followups.md",
            f"tasks/{cycle}_venue.md",
        ]
        st_res = subprocess.run(
            ["git", "-C", str(root), "-c", "core.quotepath=false", "status", "--porcelain", "--untracked-files=all", "--", *watch_paths],
            capture_output=True,
            text=True,
            timeout=30,
        )
        dirty_lines = [ln for ln in st_res.stdout.splitlines() if ln.strip()]
        if dirty_lines:
            blockers.append(
                "[dirty-tree] uncommitted changes in guarded paths: "
                + "; ".join(sorted(dirty_lines))
            )

        tag_name = f"freeze/{cycle}_{today}"
        tag_res = subprocess.run(
            ["git", "-C", str(root), "tag", "-l", "--", tag_name],
            capture_output=True,
            text=True,
            timeout=20,
        )
        if tag_name in tag_res.stdout.splitlines():
            blockers.append(f"[freeze-tag-exists] git tag '{tag_name}' already exists")

    # 2. venue.yml confirmation & required fields
    venue_path = root / "cycls" / cycle / "venue.yml"
    venue = {}
    if not venue_path.exists() and not venue_path.is_symlink():
        blockers.append(f"[venue-missing] cycls/{cycle}/venue.yml is absent")
    else:
        venue = parse_flat_yml(safe_read_text(venue_path, root=root))
        if not venue.get("confirmed", ""):
            blockers.append(f"[venue-unconfirmed] cycls/{cycle}/venue.yml 'confirmed:' is empty")
        limit = venue.get("page_limit_main", "")
        if not re.fullmatch(r"\d+", limit):
            blockers.append(
                f"[venue-missing-field] cycls/{cycle}/venue.yml 'page_limit_main:' is missing or non-numeric ({limit!r})"
            )
        anon_venue = venue.get("anonymized", "").lower()
        if anon_venue not in ("true", "false"):
            blockers.append(
                f"[venue-missing-field] cycls/{cycle}/venue.yml 'anonymized:' must be true or false ({anon_venue!r})"
            )
        if not venue.get("checklist", ""):
            blockers.append(f"[venue-missing-field] cycls/{cycle}/venue.yml 'checklist:' is empty")

        tmpl = venue.get("template", "").strip()
        if tmpl and tmpl.lower() != "arxiv":
            tmpl_dir = root / "cycls" / cycle / "template"
            if not tmpl_dir.is_dir() or not any(tmpl_dir.iterdir()):
                blockers.append(
                    f"[template-missing] venue.yml declares template '{tmpl}' but cycls/{cycle}/template/ is missing or empty"
                )

    # 3. .env ANON match for mode
    anon_env = read_env_value(root, "ANON", default="false").lower()
    if anon_env not in ("true", "false"):
        blockers.append(f"[invalid-anon] .env ANON is {anon_env!r} (must be true or false)")
    elif mode == "review":
        anon_venue = venue.get("anonymized", "").lower()
        if anon_venue in ("true", "false") and anon_env != anon_venue:
            blockers.append(
                f"[anon-mismatch] review mode needs ANON={anon_venue} (matches venue.yml anonymized: {anon_venue}), "
                f"but .env/env has ANON={anon_env}"
            )
    elif mode == "camera":
        if anon_env != "false":
            blockers.append(f"[anon-mismatch] camera mode requires ANON=false, but .env/env has ANON={anon_env}")
        blockers.extend(check_camera_main_tex(root))

    # 4. notes/adopt.md backfilled gate
    adopt_path = root / "notes/adopt.md"
    if adopt_path.exists() or adopt_path.is_symlink():
        adopt_fm = parse_frontmatter(safe_read_text(adopt_path, root=root)) or {}
        if not adopt_fm.get("backfilled", ""):
            blockers.append("[adopt-not-backfilled] notes/adopt.md 'backfilled:' is empty (route to stage-clms-auditor)")

    # 5. mates/MANIFEST.md integrity
    blockers.extend(check_manifest_integrity(root))

    # 6. Promise gate (camera OR review with response_type: response-letter + received_* response)
    resp_type = venue.get("response_type", "").lower()
    received_resp = has_received_response(root, cycle)
    promise_gate_armed = (mode == "camera") or (resp_type == "response-letter" and received_resp)
    promises_path = root / f"tasks/{cycle}_promises.md"
    if promise_gate_armed:
        if not promises_path.exists() and not promises_path.is_symlink():
            if received_resp:
                blockers.append(
                    f"[promises-missing] tasks/{cycle}_promises.md is absent beside a response to a received review"
                )
        else:
            open_promises = parse_open_boxes(safe_read_text(promises_path, root=root))
            for lno, desc in open_promises:
                blockers.append(f"[open-promise] tasks/{cycle}_promises.md:{lno}: {desc}")

    # 7. notes/claims.md statuses
    claims_path = root / "notes/claims.md"
    if claims_path.exists() or claims_path.is_symlink():
        for row in parse_claims_table(safe_read_text(claims_path, root=root)):
            cid = row.get("id", "").strip().strip("`") or "?"
            ctype = row.get("type", "").strip().strip("`").lower()
            stated_in = row.get("stated in", "").strip()
            status = row.get("status", "").strip().strip("`").lower()
            is_stated = bool(stated_in) and stated_in not in ("—", "-", "--", "none", "n/a")
            if status == "unsourced":
                if is_stated:
                    blockers.append(
                        f"[claim-unsourced] notes/claims.md {cid} (stated in {stated_in}) is 'unsourced'"
                    )
                else:
                    soft_findings.append(f"[claim-unsourced-unstated] notes/claims.md {cid} is 'unsourced' (not stated)")
            elif status in ("weakened", "dropped") and is_stated:
                soft_findings.append(
                    f"[claim-{status}] notes/claims.md {cid} (stated in {stated_in}) is '{status}'"
                )
            elif status == "drafted" and is_stated and ctype in ("performance", "factual"):
                soft_findings.append(
                    f"[claim-unverified] notes/claims.md {cid} ({ctype}, stated in {stated_in}) is 'drafted' (not verified)"
                )

    # 8. tasks/claims_followups.md open boxes
    cf_path = root / "tasks/claims_followups.md"
    if cf_path.exists() or cf_path.is_symlink():
        for lno, desc in parse_open_boxes(safe_read_text(cf_path, root=root)):
            if re.search(r"\bunsourced\b", desc, flags=re.IGNORECASE):
                blockers.append(f"[claims-followup-unsourced] tasks/claims_followups.md:{lno}: {desc}")
            elif re.search(r"\bmismatched\b", desc, flags=re.IGNORECASE):
                soft_findings.append(f"[claims-followup-mismatched] tasks/claims_followups.md:{lno}: {desc}")
            else:
                soft_findings.append(f"[claims-followup] tasks/claims_followups.md:{lno}: {desc}")

    # 9. tasks/cites_followups.md open boxes
    citef_path = root / "tasks/cites_followups.md"
    if citef_path.exists() or citef_path.is_symlink():
        for lno, desc in parse_open_boxes(safe_read_text(citef_path, root=root)):
            soft_findings.append(f"[cites-followup] tasks/cites_followups.md:{lno}: {desc}")

    blockers = sorted(set(blockers))
    soft_findings = sorted(set(soft_findings))

    print(f"# Submission Preflight Gate (cycle: {cycle}, mode: {mode}, date: {today})")
    print(f"Summary: {len(blockers)} blocker(s), {len(soft_findings)} soft finding(s)")

    print(f"\n## Hard Blockers ({len(blockers)})")
    if not blockers:
        print("(none)")
    else:
        for b in blockers:
            print(f"- BLOCKER {b}")

    print(f"\n## Soft Findings ({len(soft_findings)})")
    if not soft_findings:
        print("(none)")
    else:
        for s in soft_findings:
            print(f"- SOFT {s}")

    return 2 if (blockers or soft_findings) else 0


def collect_manuscript_tex(root):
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
            for entry in sorted(os.scandir(base), key=lambda e: e.name):
                if entry.name.startswith(".") or not entry.name.endswith(".tex"):
                    continue
                p = Path(entry.path)
                if p.is_dir():
                    continue
                ensure_regular_file(p, root=root)
                files.append(p.relative_to(root).as_posix())
    return sorted(set(files))


def extract_includegraphics_targets(text):
    stream, line_starts = build_tex_stream(text)
    targets = []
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
        if stream[name_start:i] != "includegraphics":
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
        targets.append((lno, re.sub(r"\s+", " ", arg).strip()))
        i = end_pos
    return targets


def resolve_manus_graphic(root, target):
    t = target.lstrip("./")
    if t.startswith("figs/srcs/"):
        base = root / "manus" / t
    elif "/" not in t:
        base = root / "manus/figs/srcs" / t
    else:
        base = root / "manus" / t

    has_ext = base.suffix.lower() in GRAPHIC_EXTS
    candidates = [base] if has_ext else [Path(str(base) + ext) for ext in GRAPHIC_EXTS]
    for cand in candidates:
        if cand.exists() or cand.is_symlink():
            resolved = ensure_regular_file(cand, root=root)
            return resolved.relative_to(root).as_posix()
    return None


def cmd_convert_scan(root):
    tex_files = collect_manuscript_tex(root)
    pkg_hits = defaultdict(list)       # pkg -> list of (file, line, snippet)
    algref_2arg = []
    stage_cls_cmds = defaultdict(list) # cmd -> list of line_no in main.tex
    resolved_graphics = defaultdict(list)  # rel_graphic -> list of file:line
    missing_graphics = []

    for rel in tex_files:
        text = safe_read_text(root / rel, root=root)
        for lno, raw in enumerate(text.splitlines(), start=1):
            code, _ = strip_tex_comment(raw.rstrip("\r"))
            if not code.strip():
                continue
            masked = re.sub(r"\\\\", "\x01\x01", code)

            for pkg, rx, _label in COMPAT_PACKAGE_RULES:
                m = rx.search(masked)
                if m:
                    pkg_hits[pkg].append((rel, lno, m.group(0)))

            if re.search(r"\\algref\s*\{[^}]+\}\{[^}]+\}", masked):
                algref_2arg.append(f"{rel}:{lno}")

            if rel == "manus/main.tex":
                for m_sc in STAGE_CLS_ONLY_RE.finditer(masked):
                    stage_cls_cmds[m_sc.group(1)].append(lno)

        for lno, target in extract_includegraphics_targets(text):
            resolved = resolve_manus_graphic(root, target)
            if resolved is None:
                missing_graphics.append(f"{rel}:{lno}: {target}")
            else:
                resolved_graphics[resolved].append(f"{rel}:{lno}")

    print("# Conversion Scan")
    print(
        f"Summary: {len(tex_files)} .tex file(s) scanned, {len(pkg_hits)} compat.sty package(s) needed, "
        f"{len(resolved_graphics)} referenced graphic(s), {len(missing_graphics)} missing graphic(s)"
    )

    print("\n## Needed compat.sty packages")
    if not pkg_hits and not algref_2arg:
        print("(none)")
    else:
        for pkg in sorted(pkg_hits):
            hits = pkg_hits[pkg]
            first = f"{hits[0][0]}:{hits[0][1]} ({hits[0][2]})"
            extra = f" (+{len(hits) - 1} more)" if len(hits) > 1 else ""
            print(f"- {pkg}: {first}{extra}")
        if algref_2arg:
            print(f"- algref (2-argument form): {', '.join(algref_2arg[:3])}")

    print("\n## stage.cls commands in manus/main.tex")
    if not stage_cls_cmds:
        print("(none)")
    else:
        for cmd in sorted(stage_cls_cmds):
            lines = ", ".join(str(x) for x in sorted(set(stage_cls_cmds[cmd])))
            print(f"- \\{cmd}: lines {lines}")

    print("\n## Referenced figs/srcs graphics")
    if not resolved_graphics:
        print("(none)")
    else:
        for g_rel in sorted(resolved_graphics):
            refs = ", ".join(sorted(set(resolved_graphics[g_rel])))
            print(f"- {g_rel} (from {refs})")

    if missing_graphics:
        print("\n## Missing graphics")
        for item in sorted(missing_graphics):
            print(f"- MISSING {item}")
        return 2
    return 0


def is_binary_file(path):
    with path.open("rb") as f:
        sample = f.read(8192)
    return b"\x00" in sample


ANON_ID_MACROS = frozenset({
    "author", "affiliation", "contribution", "correspondence",
    "email", "code", "project", "dataset", "demo", "metadata",
})

ANON_ACK_HEADINGS = frozenset({
    "section", "subsection", "subsubsection", "paragraph", "parahead",
})


def find_real_emails(text, ignore_example=False):
    found = []
    for m in EMAIL_RE.finditer(text):
        addr = m.group(0).lower()
        if IMAGE_AT_EXT_RE.search(addr):
            continue
        if "anonymous" in addr:
            continue
        if ignore_example and addr.endswith(("@example.com", "@example.invalid", "@example.org")):
            continue
        found.append(addr)
    return found


def extract_macros_with_args(text, names):
    """Extract (offset, cmd_name, arg_text_or_none) for macros in names (comment-free stream)."""
    results = []
    n = len(text)
    i = 0
    while i < n:
        if text[i] != "\\":
            i += 1
            continue
        bs_start = i
        while i < n and text[i] == "\\":
            i += 1
        if (i - bs_start) % 2 == 0:
            continue
        cmd_start = i - 1
        name_start = i
        while i < n and text[i].isalpha():
            i += 1
        cmd = text[name_start:i]
        if cmd not in names:
            continue
        pos = i
        if pos < n and text[pos] == "*":
            pos += 1
        while True:
            p2 = skip_ws(text, pos)
            if p2 < n and text[p2] == "[":
                opt, p3 = consume_balanced(text, p2, "[", "]")
                if opt is None:
                    break
                pos = p3
            else:
                break
        p2 = skip_ws(text, pos)
        if p2 < n and text[p2] == "{":
            arg, end_pos = consume_balanced(text, p2, "{", "}")
            results.append((cmd_start, cmd, arg))
            # Continue scanning inside nested arguments (e.g., \correspondence{\email{...}})
            # so inner macros are checked independently too.
            if arg is not None:
                i = p2 + 1
                continue
        else:
            results.append((cmd_start, cmd, None))
    return results


def scan_anon_tex(rel, text):
    """Return (typeset_violations, comment_warnings) for a .tex file inside a package."""
    violations = []
    warnings = []

    # 1. Typeset identity leaks over joined comment-stripped TeX stream (handles multi-line macros
    #    and inspects every macro argument independently rather than masking the whole line).
    stream, line_starts = build_tex_stream(text)
    masked_stream = re.sub(r"\\\\", "\x01\x01", stream)

    target_macros = ANON_ID_MACROS | ANON_ACK_HEADINGS | {"thanks", "acks", "begin"}
    for off, cmd, arg in extract_macros_with_args(stream, target_macros):
        lno = offset_to_line(line_starts, off)
        if cmd == "author":
            if arg is None or "anonymous" not in arg.lower():
                violations.append(f"[anon-leak] {rel}:{lno}: typeset \\author without 'anonymous'")
        elif cmd in ANON_ID_MACROS:
            if arg is not None and "anonymous" not in arg.lower():
                violations.append(f"[anon-leak] {rel}:{lno}: typeset \\{cmd} without 'anonymous'")
        elif cmd == "thanks":
            if arg is not None:
                violations.append(f"[anon-leak] {rel}:{lno}: typeset \\thanks{{}}")
        elif cmd in ANON_ACK_HEADINGS:
            if arg is not None and "acknowledg" in arg.lower():
                violations.append(f"[anon-leak] {rel}:{lno}: typeset acknowledgments heading (\\{cmd})")
        elif cmd == "acks":
            violations.append(f"[anon-leak] {rel}:{lno}: typeset \\acks macro")
        elif cmd == "begin":
            if arg is not None and arg.strip().lower().startswith("ack"):
                violations.append(f"[anon-leak] {rel}:{lno}: typeset acknowledgments environment (\\begin{{{arg.strip()}}})")

    # 2. Per-line checks: typeset email addresses (independent of 'anonymous' elsewhere on the line)
    #    and comment warnings under --anon.
    for lno, raw in enumerate(text.splitlines(), start=1):
        line = raw.rstrip("\r")
        code, comment = strip_tex_comment(line)

        if code.strip():
            for addr in find_real_emails(code):
                violations.append(f"[anon-leak] {rel}:{lno}: typeset email address ({addr})")

        if comment:
            if re.search(r"%\s*src:.*mates/", comment):
                warnings.append(f"[anon-src-comment] {rel}:{lno}: commented provenance path leaks mates/: {comment.strip()}")
            else:
                flagged_comment = False
                for _off, cmd, arg in extract_macros_with_args(comment, target_macros):
                    if cmd in ANON_ID_MACROS:
                        if arg is not None:
                            if "anonymous" not in arg.lower():
                                flagged_comment = True
                        elif "anonymous" not in comment.lower():
                            flagged_comment = True
                    elif cmd in ("thanks", "acks"):
                        flagged_comment = True
                    elif cmd in ANON_ACK_HEADINGS and arg is not None and "acknowledg" in arg.lower():
                        flagged_comment = True
                    elif cmd == "begin" and arg is not None and arg.strip().lower().startswith("ack"):
                        flagged_comment = True
                if (
                    flagged_comment
                    or find_real_emails(comment, ignore_example=True)
                    or re.search(r"github\.com/[A-Za-z0-9_.-]+", comment)
                ):
                    warnings.append(f"[anon-comment] {rel}:{lno}: commented identity/link line: {comment.strip()}")

    # 3. Check \documentclass{stys/stage} without anon option in main.tex
    if PurePosixPath(rel).name == "main.tex":
        m_doc = re.search(r"\\documentclass\s*(?:\[([^\]]*)\])?\s*\{\s*stys/stage\s*\}", masked_stream)
        if m_doc:
            opts = [o.strip() for o in (m_doc.group(1) or "").split(",") if o.strip()]
            if "anon" not in opts:
                lno = offset_to_line(line_starts, m_doc.start())
                violations.append(f"[anon-leak] {rel}:{lno}: \\documentclass{{stys/stage}} lacks 'anon' option")

    return violations, warnings


def test_clean_compile(pkg_dir, repo_root):
    """Copy pkg_dir to temp dir and compile with empty TEXINPUTS="" BSTINPUTS=""."""
    main_tex = pkg_dir / "main.tex"
    if not main_tex.exists() and not main_tex.is_symlink():
        return ["[compile-missing-main] main.tex is absent from package directory"], []
    ensure_regular_file(main_tex, root=pkg_dir)

    if shutil.which("latexmk") is None:
        return [], ["DEGRADED: latexmk not installed — clean-environment --compile check skipped"]

    engine = read_env_value(repo_root, "LATEX_ENGINE", default="pdflatex").lower()
    flag_map = {"pdflatex": "-pdf", "xelatex": "-xelatex", "lualatex": "-lualatex"}
    if engine not in flag_map:
        return [f"[compile-engine] unsupported LATEX_ENGINE '{engine}'"], []

    with tempfile.TemporaryDirectory(prefix="stage-verify-pkg-") as tmp:
        copy_dir = Path(tmp) / "pkg"
        shutil.copytree(pkg_dir, copy_dir, symlinks=False)
        env = os.environ.copy()
        env["TEXINPUTS"] = ""
        env["BSTINPUTS"] = ""
        res = subprocess.run(
            ["latexmk", flag_map[engine], "-interaction=nonstopmode", "-halt-on-error", "main.tex"],
            cwd=str(copy_dir),
            env=env,
            capture_output=True,
            text=True,
            timeout=120,
        )
        if res.returncode != 0:
            err_lines = []
            for log_name in ("main.log", "main.blg"):
                lp = copy_dir / log_name
                if lp.is_file():
                    for ln in lp.read_text(encoding="utf-8", errors="replace").splitlines():
                        if ln.startswith("!") or "not found" in ln.lower() or "couldn't open style file" in ln.lower():
                            err_lines.append(f"{log_name}: {ln.strip()}")
            detail = "; ".join(err_lines[:5]) if err_lines else (res.stderr.strip() or res.stdout.strip().splitlines()[-1] if res.stdout.strip() else "latexmk exited non-zero")
            return [
                f"[compile-failed] clean compilation (TEXINPUTS='' BSTINPUTS='') failed (exit {res.returncode}): {detail}"
            ], []
        if not (copy_dir / "main.pdf").is_file():
            return ["[compile-no-pdf] latexmk exited 0 but did not produce main.pdf"], []
    return [], []


def cmd_verify_pkg(repo_root, pkg_dir_arg, anon, do_compile):
    pkg_dir = Path(pkg_dir_arg).resolve()
    if not pkg_dir.exists() or not pkg_dir.is_dir():
        raise ValueError(f"package directory does not exist or is not a directory: {pkg_dir_arg}")

    violations = []
    warnings = []
    degraded = []
    files_checked = 0

    for dirpath, dirnames, filenames in os.walk(pkg_dir, onerror=_raise_walk_error):
        cur_dir = Path(dirpath)
        dirnames.sort()
        keep_dirs = []
        for dname in dirnames:
            dpath = cur_dir / dname
            rel_d = dpath.relative_to(pkg_dir).as_posix() + "/"
            if dname in FORBIDDEN_DIR_NAMES or dname.endswith(".assets"):
                violations.append(f"[forbidden-dir] {rel_d}")
            else:
                keep_dirs.append(dname)
        dirnames[:] = keep_dirs

        for fname in sorted(filenames):
            fpath = cur_dir / fname
            rel_f = fpath.relative_to(pkg_dir).as_posix()
            ensure_regular_file(fpath, root=pkg_dir)
            files_checked += 1

            low = fname.lower()
            if fname in FORBIDDEN_FILE_NAMES or any(low.endswith(ext) for ext in FORBIDDEN_FILE_EXTS):
                violations.append(f"[forbidden-file] {rel_f}")

            if is_binary_file(fpath):
                continue

            text = fpath.read_text(encoding="utf-8", errors="replace")
            for lno, raw in enumerate(text.splitlines(), start=1):
                m_leak = PATH_LEAK_RE.search(raw)
                if m_leak:
                    violations.append(f"[path-leak] {rel_f}:{lno}: local path '{m_leak.group(0)}'")

            if anon and low.endswith((".tex", ".sty", ".cls", ".bib")):
                if low.endswith(".tex"):
                    v_anon, w_anon = scan_anon_tex(rel_f, text)
                    violations.extend(v_anon)
                    warnings.extend(w_anon)
                else:
                    # In .sty/.cls/.bib still warn on % src: mates/... comments
                    for lno, raw in enumerate(text.splitlines(), start=1):
                        _, comment = strip_tex_comment(raw.rstrip("\r"))
                        if comment and re.search(r"%\s*src:.*mates/", comment):
                            warnings.append(
                                f"[anon-src-comment] {rel_f}:{lno}: commented provenance path leaks mates/: {comment.strip()}"
                            )

    compile_status = "not requested"
    if do_compile:
        c_viol, c_deg = test_clean_compile(pkg_dir, repo_root)
        violations.extend(c_viol)
        degraded.extend(c_deg)
        if c_viol:
            compile_status = "FAILED"
        elif c_deg:
            compile_status = "degraded"
        else:
            compile_status = "ok (TEXINPUTS='' BSTINPUTS='')"

    violations = sorted(set(violations))
    warnings = sorted(set(warnings))

    print(f"# Package Verification ({pkg_dir})")
    print(
        f"Summary: {files_checked} file(s) scanned, {len(violations)} violation(s), "
        f"{len(warnings)} warning(s), anon={'on' if anon else 'off'}, compile={compile_status}"
    )

    if degraded:
        print("\n## Degraded checks")
        for item in degraded:
            print(f"- {item}")

    print(f"\n## Violations ({len(violations)})")
    if not violations:
        print("(none)")
    else:
        for v in violations:
            print(f"- {v}")

    if warnings:
        print(f"\n## Warnings ({len(warnings)})")
        for w in warnings:
            print(f"- WARN {w}")

    return 2 if violations else 0


def build_parser():
    parser = argparse.ArgumentParser(
        prog="preflight.py",
        description="Submission preflight gate, venue-conversion scan, and package verification.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    gate_p = sub.add_parser(
        "gate",
        help="Run preflight gates (git clean tree, freeze tag, venue.yml, ANON, adopt, promises, claims, follow-ups).",
    )
    gate_p.add_argument(
        "--mode",
        choices=("review", "camera"),
        default="review",
        help="Submission mode (default: review).",
    )
    gate_p.add_argument(
        "--cycle",
        default=None,
        help="Cycle name under cycls/<cycle>/ (default: active cycle: from notes/story.md).",
    )

    sub.add_parser(
        "convert-scan",
        help="Scan manus/ for needed compat.sty packages and referenced figs/srcs/ graphics.",
    )

    pkg_p = sub.add_parser(
        "verify-pkg",
        help="Verify a built submission package directory for forbidden files, path leaks, anonymity, and clean compile.",
    )
    pkg_p.add_argument("pkg_dir", help="Path to the assembled package source directory.")
    pkg_p.add_argument(
        "--anon",
        action="store_true",
        help="Check for typeset anonymity leaks and warn on commented identity lines / % src: mates/.",
    )
    pkg_p.add_argument(
        "--compile",
        action="store_true",
        help="Copy package to a temp dir and compile with clean TEXINPUTS='' BSTINPUTS=''.",
    )
    return parser


def main(argv=None):
    args = build_parser().parse_args(argv)
    root = Path.cwd().resolve()
    try:
        if args.command in ("gate", "convert-scan") and not (root / "manus").is_dir():
            print("error: run from the paper root (manus/ absent)", file=sys.stderr)
            return 1
        if args.command == "gate":
            return cmd_gate(root, args.mode, args.cycle)
        if args.command == "convert-scan":
            return cmd_convert_scan(root)
        if args.command == "verify-pkg":
            return cmd_verify_pkg(root, args.pkg_dir, args.anon, args.compile)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 1


if __name__ == "__main__":
    sys.exit(main())
