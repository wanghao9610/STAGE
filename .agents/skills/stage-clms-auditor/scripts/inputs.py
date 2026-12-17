#!/usr/bin/env python3
"""Bind a claims audit to repository contents, never to calendar dates.

Run from the paper root. snapshot prints one frontmatter field; check reads
CLAIMS reports and writes nothing. Exit 0: current, 2: changed, 1: unknown.
The digest is deliberately project-wide even for a scoped audit: it proves
freshness, not coverage or correctness, which remain the auditor's decisions.
"""

import argparse
import fnmatch
import hashlib
import os
import re
import stat
import sys
from pathlib import Path, PurePosixPath


def file_digest(root, rel):
    path = root / rel
    # An absent input is part of the snapshot; creating it invalidates the audit.
    # A dangling link or unreadable/non-regular input is unknown, not absent.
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


def _raise_walk_error(error):
    raise error


def inputs_digest(root):
    paths = {"manus/main.tex", "notes/claims.md", "notes/outline.md",
             "notes/adopt.md", "mates/MANIFEST.md"}
    manus_dir = root / "manus"
    for directory in ("secs", "tabs", "figs"):
        base = manus_dir / directory
        if (base.exists() or base.is_symlink()) and not base.is_dir():
            raise ValueError(f"not a directory: manus/{directory}")
    for dirpath, dirnames, filenames in os.walk(manus_dir, onerror=_raise_walk_error):
        cur = Path(dirpath)
        rel_dir = cur.relative_to(manus_dir)
        if rel_dir == Path("."):
            dirnames[:] = sorted(d for d in dirnames if not d.startswith(".") and d != "stys")
        else:
            dirnames[:] = sorted(d for d in dirnames if not d.startswith("."))
        in_figs = rel_dir == Path("figs") or (rel_dir.parts and rel_dir.parts[0] == "figs")
        for name in sorted(filenames):
            if name.startswith("."):
                continue
            if in_figs or fnmatch.fnmatch(name, "*.tex"):
                rel = (cur / name).relative_to(root)
                paths.add(rel.as_posix())
    manifest = root / "mates/MANIFEST.md"
    # Validate before reading so a FIFO cannot block a status check.
    file_digest(root, "mates/MANIFEST.md")
    if manifest.exists():
        for line in manifest.read_text(encoding="utf-8").splitlines():
            if not line.startswith("## "):
                continue
            key = line[3:].strip()
            parts = PurePosixPath(key).parts
            if not key or key.startswith("/") or ".." in parts or "\\" in key:
                raise ValueError(f"invalid manifest path: {key!r}")
            paths.add("mates/" + key)
    digest = hashlib.sha256(b"STAGE claims audit inputs v1\0")
    for rel in sorted(paths):
        digest.update(rel.encode("utf-8") + b"\0")
        digest.update(file_digest(root, rel).encode("ascii") + b"\0")
    return "v1:" + digest.hexdigest()


def _strip_yaml_scalar(raw):
    value = raw.strip()
    if not value:
        return ""
    if value[0] in ("'", '"'):
        quote = value[0]
        end = value.find(quote, 1)
        if end != -1:
            rest = value[end + 1:].strip()
            if not rest or rest.startswith("#"):
                return value[1:end]
        return value
    return re.sub(r"(?:^|\s+)#.*$", "", value).strip()


def report_fields(path):
    if not stat.S_ISREG(path.stat().st_mode):
        raise ValueError("report is not a regular file")
    lines = path.read_text(encoding="utf-8").splitlines()
    if not lines or lines[0].rstrip(" \t") != "---":
        raise ValueError("report has no frontmatter")
    fields = {}
    for line in lines[1:]:
        if line.rstrip(" \t") == "---":
            return fields
        match = re.fullmatch(r"(scope|inputs_sha256):\s*(.*?)\s*", line)
        if match:
            key, value = match.groups()
            if key in fields:
                raise ValueError(f"duplicate {key}")
            fields[key] = _strip_yaml_scalar(value)
    raise ValueError("report frontmatter is not closed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("snapshot", "check"))
    parser.add_argument("reports", nargs="*", help="check these reports; default: all CLAIMS_*.md")
    parser.add_argument(
        "--has-current-all",
        action="store_true",
        help="check only: exit 0 iff >=1 report has scope: all and current inputs, 2 if only stale/scoped exist, 1 on unknown/error",
    )
    args = parser.parse_args()
    if args.mode == "snapshot" and (args.reports or args.has_current_all):
        parser.error("snapshot takes no report paths or --has-current-all")
    root = Path.cwd().resolve()
    if not (root / "manus").is_dir():
        print("unknown: run from the paper root (manus/ absent)", file=sys.stderr)
        return 1
    try:
        current = inputs_digest(root)
    except (OSError, ValueError) as error:
        print(f"unknown: cannot fingerprint audit inputs: {error}", file=sys.stderr)
        return 1
    if args.mode == "snapshot":
        print("inputs_sha256: " + current)
        return 0
    reports = [Path(name) for name in args.reports] if args.reports else sorted(
        Path("wkdrs/reports").glob("CLAIMS_*.md"))
    if not reports:
        print("unknown: no claims audit report")
        return 1
    result = 0
    has_current_all = False
    had_unknown = False
    for report in reports:
        try:
            fields = report_fields(report)
            expected = fields.get("inputs_sha256", "")
            if not re.fullmatch(r"v1:[0-9a-f]{64}", expected) or not fields.get("scope"):
                raise ValueError("missing or invalid inputs_sha256 / scope; re-audit")
            state = "current" if expected == current else "stale"
            print(f"{report}: {state} (scope: {fields['scope']})")
            if state == "current" and fields["scope"] == "all":
                has_current_all = True
            if state == "stale" and result == 0:
                result = 2
        except (OSError, ValueError) as error:
            print(f"{report}: unknown ({error})")
            had_unknown = True
            result = 1
    if args.has_current_all:
        if has_current_all:
            return 0
        return 1 if had_unknown else 2
    return result


if __name__ == "__main__":
    sys.exit(main())
