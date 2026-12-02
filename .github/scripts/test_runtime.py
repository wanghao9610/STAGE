#!/usr/bin/env python3
"""Local regression fixtures; no network, user configuration, or paper writes."""

import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
INPUTS = ROOT / ".agents/skills/stage-clms-auditor/scripts/inputs.py"
SCAN = ROOT / ".agents/skills/stage-flow-status/scripts/scan.sh"


class Fixture(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="stage-runtime-")
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.paper = self.base / "paper"
        self.paper.mkdir()
        self.env = os.environ.copy()
        for key in ("STAR_HOME", "STAGE_REPOSITORY", "STAGE_HARNESSES", "LATEX_ENGINE", "ANON"):
            self.env.pop(key, None)
        self.env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")

    def run_cmd(self, *args, cwd=None, **kwargs):
        return subprocess.run(args, cwd=cwd or self.paper, env=self.env,
                              text=True, capture_output=True, timeout=60, **kwargs)

    def write(self, rel, text):
        path = self.paper / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        return path

    def copy(self, rel):
        target = self.paper / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / rel, target)

    def git(self, *args, cwd=None):
        return self.run_cmd("git", "-c", "core.hooksPath=" + os.devnull,
                            "-c", "user.name=STAGE Fixture", "-c",
                            "user.email=fixture@example.invalid", *args,
                            cwd=cwd, check=True).stdout.strip()


class ImportTests(Fixture):
    def setUp(self):
        super().setUp()
        self.copy("execs/scpts/import.sh")
        self.source = self.base / "source"
        self.source.mkdir()
        self.git("init", "-q", cwd=self.source)
        (self.source / ".gitignore").write_text("wkdrs/\n")
        (self.source / "metds").mkdir()
        (self.source / "metds/evaluation.md").write_text("Synthetic fixture: 42\n")
        self.git("add", "--", ".gitignore", "metds/evaluation.md", cwd=self.source)
        self.git("commit", "-qm", "fixture", "--", ".gitignore", "metds/evaluation.md", cwd=self.source)
        self.head = self.git("rev-parse", "HEAD", cwd=self.source)

    def import_source(self):
        result = self.run_cmd("bash", "execs/scpts/import.sh", "--source", str(self.source), "--slug", "fixture")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return (self.paper / "mates/MANIFEST.md").read_text()

    def test_committed_source_records_clean_commit(self):
        manifest = self.import_source()
        self.assertIn("- source-commit: " + self.head + "\n", manifest)
        self.assertNotIn(self.head + "-dirty", manifest)

    def test_ignored_output_is_dirty_in_preview_and_import(self):
        target = self.source / "wkdrs/results/result.md"
        target.parent.mkdir(parents=True)
        target.write_text("Synthetic ignored result: 43\n")
        preview = self.run_cmd("bash", "execs/scpts/import.sh", "--source", str(self.source), "--diff")
        self.assertEqual(preview.returncode, 2, preview.stdout + preview.stderr)
        self.assertIn(self.head + "-dirty", preview.stdout)
        self.assertFalse((self.paper / "mates").exists())
        manifest = self.import_source()
        self.assertIn("- source-commit: " + self.head + "-dirty\n", manifest)
        self.assertIn(hashlib.sha256(target.read_bytes()).hexdigest(), manifest)

    def test_untracked_and_modified_sources_remain_dirty(self):
        for name in ("metds/dataset.md", "metds/evaluation.md"):
            with self.subTest(name=name):
                (self.source / name).write_text("Changed synthetic input\n")
                self.assertIn(self.head + "-dirty", self.import_source())

    def test_bare_diff_and_tamper_detection(self):
        self.import_source()
        clean = self.run_cmd("bash", "execs/scpts/import.sh", "--diff")
        self.assertEqual(clean.returncode, 0, clean.stdout + clean.stderr)
        self.assertNotIn("tampered", clean.stdout)
        (self.paper / "mates/fixture/metds/evaluation.md").write_text("Hand-edited in place\n")
        tampered = self.run_cmd("bash", "execs/scpts/import.sh", "--diff")
        self.assertEqual(tampered.returncode, 2, tampered.stdout + tampered.stderr)
        self.assertIn("tampered", tampered.stdout)

    def test_manual_entries_preserved_across_reimport(self):
        self.import_source()
        manual_file = self.write("mates/manual/hand.md", "Hand-dropped result: 99\n")
        manual_sha = hashlib.sha256(manual_file.read_bytes()).hexdigest()
        manual_block = (
            "\n## manual/hand.md\n"
            "- source-type: manual\n"
            f"- sha256: {manual_sha}\n"
            f"- imported: {datetime.date.today().isoformat()}\n"
        )
        manifest_path = self.paper / "mates/MANIFEST.md"
        manifest_path.write_text(manifest_path.read_text(encoding="utf-8") + manual_block, encoding="utf-8")
        refreshed = self.import_source()
        self.assertIn("## manual/hand.md\n", refreshed)
        self.assertIn(f"- sha256: {manual_sha}\n", refreshed)

    def test_invalid_slug_rejected(self):
        for bad_slug in ("../escape", "bad slug", ""):
            with self.subTest(slug=bad_slug):
                result = self.run_cmd("bash", "execs/scpts/import.sh", "--source", str(self.source), "--slug", bad_slug)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertFalse((self.paper / "mates").exists())


class UpdateTests(Fixture):
    @classmethod
    def setUpClass(cls):
        cls.upstream_temp = tempfile.TemporaryDirectory(prefix="stage-upstream-")
        cls.addClassCleanup(cls.upstream_temp.cleanup)
        # Snapshot the live working tree (tracked + untracked non-ignored files)
        # so uncommitted changes to execs/update.sh and harness trees are tested.
        cls.upstream = Path(cls.upstream_temp.name) / "source with spaces"
        cls.upstream.mkdir()
        listed = subprocess.check_output(
            ["git", "-C", str(ROOT), "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        )
        for raw in listed.split(b"\0"):
            if not raw:
                continue
            rel = os.fsdecode(raw)
            src = ROOT / rel
            if not src.exists() and not src.is_symlink():
                continue
            dst = cls.upstream / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            if src.is_symlink():
                os.symlink(os.readlink(src), dst)
            else:
                shutil.copy2(src, dst)
        git_env = os.environ.copy()
        git_env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        git_base = [
            "git", "-C", str(cls.upstream), "-c", "core.hooksPath=" + os.devnull,
            "-c", "gc.auto=0", "-c", "maintenance.auto=false",
            "-c", "user.name=STAGE Fixture", "-c", "user.email=fixture@example.invalid",
        ]
        cls.ref = "runtime-fixture"
        subprocess.run(git_base + ["init", "-q", "-b", cls.ref], env=git_env, check=True)
        subprocess.run(git_base + ["add", "-A"], env=git_env, check=True)
        subprocess.run(git_base + ["commit", "-qm", "upstream"], env=git_env, check=True)
        subprocess.run(git_base + ["repack", "-a", "-d", "-q"], env=git_env, check=True)

    def setUp(self):
        super().setUp()
        self.copy("execs/update.sh")
        self.copy("execs/run.sh")

    def preview(self, *args):
        return self.run_cmd("bash", "execs/update.sh", self.ref, "--diff", "--skill", "stage-flow-status", *args)

    def test_quoted_crlf_and_duplicate_assignments(self):
        for quote in ('"', "'"):
            with self.subTest(quote=quote):
                self.write(".env", "STAGE_HARNESSES=invalid\r\n"
                           f"  STAGE_HARNESSES={quote}codex{quote}\r\n"
                           f"STAGE_REPOSITORY={quote}{self.upstream}{quote}\r\n")
                result = self.preview()
                self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
                self.assertIn(".codex/skills/stage-flow-status", result.stdout)
                self.assertFalse((self.paper / ".agents").exists())

    def test_environment_and_flag_precedence(self):
        self.write(".env", "STAGE_HARNESSES=invalid\nSTAGE_REPOSITORY=invalid\n")
        self.env.update(STAGE_HARNESSES="codex", STAGE_REPOSITORY=str(self.upstream))
        result = self.preview()
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.env["STAGE_HARNESSES"] = "invalid"
        result = self.preview("--harnesses", "codex")
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)

    def test_empty_harness_setting_uses_default(self):
        self.write(".env", f'STAGE_HARNESSES=""\nSTAGE_REPOSITORY="{self.upstream}"\n')
        result = self.preview()
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn(".claude/skills/stage-flow-status", result.stdout)
        self.assertIn(".codex/skills/stage-flow-status", result.stdout)


class AuditInputTests(Fixture):
    def setUp(self):
        super().setUp()
        self.write("manus/main.tex", "\\input{secs/01_intro}\n")
        self.write("manus/secs/01_intro.tex", "Synthetic value: 42.\n")
        self.write("notes/claims.md", "| C1 | synthetic claim | verified |\n")
        self.write("notes/outline.md", "| 01 | 01_intro.tex | polished |\n")
        self.write("mates/manual/result.md", "Synthetic value: 42.\n")
        self.register_evidence()
        today = datetime.date.today().isoformat()
        self.report = self.write(f"wkdrs/reports/CLAIMS_{today}.md",
                                 f"---\ndate: {today}\nscope: all\n{self.snapshot()}---\nFixture\n")

    def register_evidence(self):
        checksum = hashlib.sha256((self.paper / "mates/manual/result.md").read_bytes()).hexdigest()
        self.write("mates/MANIFEST.md", "# Evidence manifest\n\n## manual/result.md\n"
                   f"- sha256: {checksum}\n- imported: {datetime.date.today().isoformat()}\n")

    def snapshot(self):
        result = self.run_cmd(sys.executable, str(INPUTS), "snapshot")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result.stdout

    def check_report(self):
        return self.run_cmd(sys.executable, str(INPUTS), "check", str(self.report))

    def test_unchanged_inputs_and_mtime_only_are_current(self):
        self.assertEqual(self.check_report().returncode, 0)
        os.utime(self.paper / "mates/manual/result.md", None)
        self.assertEqual(self.check_report().returncode, 0)

    def test_same_day_refresh_invalidates_all_verified_ledger(self):
        self.write("mates/manual/result.md", "Synthetic value: 43.\n")
        self.register_evidence()
        result = self.check_report()
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn(": stale", result.stdout)
        self.assertIn("verified", (self.paper / "notes/claims.md").read_text())

    def test_changed_bytes_with_restored_mtime_are_stale(self):
        path = self.paper / "manus/secs/01_intro.tex"
        before = path.stat()
        path.write_text("Synthetic value: 43.\n")
        os.utime(path, ns=(before.st_atime_ns, before.st_mtime_ns))
        self.assertEqual(self.check_report().returncode, 2)

    def test_tamper_without_manifest_change_is_stale(self):
        self.write("mates/manual/result.md", "Changed outside the import\n")
        self.assertEqual(self.check_report().returncode, 2)

    def test_rendered_figure_and_editable_source_changes_are_stale(self):
        for name in ("01_plot.pdf", "01_plot.pptx", "01_plot.sources.md"):
            with self.subTest(name=name):
                path = self.write("manus/figs/srcs/" + name, "Synthetic figure input\n")
                before = self.snapshot().strip()
                self.report.write_text(f"---\nscope: all\n{before}\n---\n")
                path.write_text("Changed synthetic data mark\n")
                self.assertEqual(self.check_report().returncode, 2)

    def test_added_and_removed_inputs_are_stale(self):
        path = self.write("manus/tabs/01_results.tex", "Synthetic table\n")
        self.assertEqual(self.check_report().returncode, 2)
        path.unlink()
        self.assertEqual(self.check_report().returncode, 0)
        (self.paper / "mates/manual/result.md").unlink()
        self.assertEqual(self.check_report().returncode, 2)

    def test_legacy_and_malformed_reports_are_unknown(self):
        for text in ("---\nscope: all\n---\n", "scope: all\n", "---\nscope: all\n"):
            with self.subTest(text=text):
                self.report.write_text(text)
                self.assertEqual(self.check_report().returncode, 1)

    def test_partial_scope_is_preserved(self):
        self.report.write_text(self.report.read_text().replace("scope: all", "scope: C1"))
        result = self.check_report()
        self.assertEqual(result.returncode, 0)
        self.assertIn("scope: C1", result.stdout)

    def test_no_reports_are_unknown(self):
        self.report.unlink()
        result = self.run_cmd(sys.executable, str(INPUTS), "check")
        self.assertEqual(result.returncode, 1)

    def test_non_regular_input_does_not_block(self):
        path = self.paper / "mates/manual/result.md"
        path.unlink()
        os.mkfifo(path)
        self.assertEqual(self.check_report().returncode, 1)

    def test_manifest_path_traversal_is_unknown(self):
        self.write("mates/MANIFEST.md", "# Evidence manifest\n\n## ../escape.md\n- sha256: deadbeef\n")
        snap = self.run_cmd(sys.executable, str(INPUTS), "snapshot")
        self.assertEqual(snap.returncode, 1, snap.stdout + snap.stderr)
        checked = self.check_report()
        self.assertEqual(checked.returncode, 1, checked.stdout + checked.stderr)

    def test_unreadable_subdirectory_does_not_crash(self):
        if os.geteuid() == 0:
            self.skipTest("root reads chmod 000 directories")
        locked = self.paper / "manus/secs/locked_dir"
        locked.mkdir(parents=True)
        os.chmod(locked, 0)
        self.addCleanup(lambda: os.chmod(locked, 0o755))
        checked = self.check_report()
        self.assertEqual(checked.returncode, 1, checked.stdout + checked.stderr)
        self.assertNotIn("Traceback", checked.stderr)


class FmtTests(Fixture):
    def setUp(self):
        super().setUp()
        self.copy("execs/scpts/fmt.sh")
        self.copy(".latexindent.yaml")
        self.bindir = self.base / "bin"
        self.bindir.mkdir()

    def install_stub(self, body):
        stub = self.bindir / "latexindent"
        stub.write_text("#!/usr/bin/env bash\n" + body, encoding="utf-8")
        os.chmod(stub, os.stat(stub).st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
        self.env["PATH"] = f"{self.bindir}:{os.environ.get('PATH', '')}"

    def test_protected_paths_and_usage_errors(self):
        self.install_stub("exit 0\n")
        self.write("manus/stys/stage.sty", "Keep me.\n")
        self.write("cycls/v_2026/template/a.tex", "Keep me.\n")
        for target in ("manus/stys/stage.sty", "cycls/v_2026/template/a.tex", "manus/stys/../stys/stage.sty"):
            with self.subTest(target=target):
                res = self.run_cmd("bash", "execs/scpts/fmt.sh", "--check", target)
                self.assertEqual(res.returncode, 3, res.stdout + res.stderr)
        bad_opt = self.run_cmd("bash", "execs/scpts/fmt.sh", "--bogus")
        self.assertEqual(bad_opt.returncode, 3, bad_opt.stdout + bad_opt.stderr)
        # Missing latexindent must exit 3.
        no_indent_env = self.env.copy()
        no_indent_env["PATH"] = "/usr/bin:/bin"
        if shutil.which("latexindent", path=no_indent_env["PATH"]) is None:
            missing = subprocess.run(
                ["bash", "execs/scpts/fmt.sh", "--check"],
                cwd=self.paper, env=no_indent_env, text=True, capture_output=True, timeout=30,
            )
            self.assertEqual(missing.returncode, 3, missing.stdout + missing.stderr)

    def test_default_targets_and_exit_codes(self):
        # Stub splits ". " into ".\n" inside the target file (last argument).
        self.install_stub(
            'target="${@: -1}"\n'
            'perl -0777 -pi -e \'s/\\. /\\.\\n/g\' "${target}"\n'
        )
        self.write("manus/main.tex", "Clean line.\n")
        self.write("manus/secs/01_intro.tex", "Already split.\n")
        self.write("manus/figs/01_plot.tex", "First sentence. Second sentence.\n")
        self.write("manus/figs/srcs/01_plot.tex", "Source sentence. Untouched sentence.\n")
        self.write("manus/tabs/01_tab.tex", "Table line.\n")

        check_drift = self.run_cmd("bash", "execs/scpts/fmt.sh", "--check")
        self.assertEqual(check_drift.returncode, 1, check_drift.stdout + check_drift.stderr)
        self.assertIn("manus/figs/01_plot.tex", check_drift.stdout)
        self.assertNotIn("manus/figs/srcs/01_plot.tex", check_drift.stdout)

        applied = self.run_cmd("bash", "execs/scpts/fmt.sh")
        self.assertEqual(applied.returncode, 0, applied.stdout + applied.stderr)
        self.assertEqual(
            (self.paper / "manus/figs/01_plot.tex").read_text(encoding="utf-8"),
            "First sentence.\nSecond sentence.\n",
        )
        self.assertEqual(
            (self.paper / "manus/figs/srcs/01_plot.tex").read_text(encoding="utf-8"),
            "Source sentence. Untouched sentence.\n",
        )

        check_clean = self.run_cmd("bash", "execs/scpts/fmt.sh", "--check")
        self.assertEqual(check_clean.returncode, 0, check_clean.stdout + check_clean.stderr)

    def test_refused_rewrite_and_tool_failure(self):
        self.write("manus/secs/01_intro.tex", "First sentence. Second sentence.\n")
        # Rewrite that alters typeset text must exit 2 and keep original bytes.
        self.install_stub('target="${@: -1}"\nprintf "Altered text.\\n" > "${target}"\n')
        refused = self.run_cmd("bash", "execs/scpts/fmt.sh", "manus/secs/01_intro.tex")
        self.assertEqual(refused.returncode, 2, refused.stdout + refused.stderr)
        self.assertEqual(
            (self.paper / "manus/secs/01_intro.tex").read_text(encoding="utf-8"),
            "First sentence. Second sentence.\n",
        )
        # Tool crash must exit 4.
        self.install_stub("exit 1\n")
        failed = self.run_cmd("bash", "execs/scpts/fmt.sh", "manus/secs/01_intro.tex")
        self.assertEqual(failed.returncode, 4, failed.stdout + failed.stderr)


class ScanTests(Fixture):
    def test_scan_inventory_env_bibtex_boxes_and_frontmatter(self):
        self.write(
            ".env",
            'export STAR_HOME="/tmp/star"\n'
            "LATEX_ENGINE=xelatex\n"
            'export ANON="true"\n'
            "STAGE_REPOSITORY=https://example.invalid/stage\n"
            "STAGE_HARNESSES=claude,codex\n"
            "STAGE_LANG=en\n"
            '  INVOLVE="low"\n',
        )
        # Unclosed frontmatter must not leak body lines as frontmatter.
        self.write("notes/story.md", "---\ntitle: Unclosed\nLeaked body line\n")
        self.write("manus/secs/01_intro.tex", "Intro.\n")
        self.write("manus/secs/.hidden.tex", "Hidden.\n")
        (self.paper / "manus/figs/srcs/01_teaser").mkdir(parents=True)
        self.write("manus/figs/srcs/01_teaser/panel.pdf", "pdf\n")
        self.write(
            "manus/bibs/reference.bib",
            "@string{cvpr = {CVPR}}\n"
            "@preamble{\"preamble\"}\n"
            "@comment{ignored}\n"
            "@article{smith2026,\n  title={Paper}\n}\n"
            "@inproceedings{doe2025,\n  title={Other}\n}\n",
        )
        self.write(
            "tasks/venue_2026_promises.md",
            "---\ncycle: venue_2026\n---\n"
            "Prose mentioning - [x] inline is not a task box.\n"
            "- [ ] Open promise\n"
            "  wrapped detail\n"
            "- [x] Kept promise\n",
        )
        res = self.run_cmd("bash", str(SCAN))
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        out = res.stdout
        for var in ("STAR_HOME=", "LATEX_ENGINE=", "ANON=", "STAGE_REPOSITORY=",
                    "STAGE_HARNESSES=", "STAGE_LANG=", "INVOLVE="):
            self.assertIn(var, out)
        self.assertNotIn("Leaked body line", out)
        self.assertIn("manus/secs/01_intro.tex", out)
        self.assertNotIn(".hidden.tex", out)
        self.assertIn("manus/figs/srcs/01_teaser/", out)
        self.assertIn("smith2026", out)
        self.assertIn("doe2025", out)
        for non_entry in ("cvpr", "preamble", "ignored"):
            self.assertNotIn(f"\n{non_entry}\n", out)
        self.assertIn("- [ ] Open promise", out)
        self.assertIn("- [x] Kept promise", out)
        self.assertNotIn("Prose mentioning - [x]", out)


class LintTests(Fixture):
    def setUp(self):
        super().setUp()
        self.copy("execs/scpts/lint.sh")
        run_stub = self.write("execs/run.sh", "#!/usr/bin/env bash\nexit 0\n")
        os.chmod(run_stub, os.stat(run_stub).st_mode | stat.S_IXUSR)
        self.write("wkdrs/builds/main.log", "Output written on main.pdf (2 pages, 100 bytes).\n")
        self.write("wkdrs/builds/main.pdf", "%PDF-1.4\n")
        self.write("manus/main.tex", "\\documentclass[anon]{stys/stage}\n\\begin{document}\n\\end{document}\n")

    def test_export_anon_and_contribution_macro(self):
        self.write(".env", 'export ANON="true"\n')
        self.write("manus/secs/01_intro.tex", "\\contribution{Alice designed the model.}\n")
        res = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(res.returncode, 1, res.stdout + res.stderr)
        self.assertIn("FAIL: ANON=true and 1 possible identity leak(s):", res.stdout)
        self.assertIn("manus/secs/01_intro.tex:1:", res.stdout)

    def test_no_build_rejects_failed_marker_and_warns_on_stale_assets(self):
        self.write("wkdrs/builds/main.failed", "failed\n")
        failed = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(failed.returncode, 1, failed.stdout + failed.stderr)
        self.assertIn("the last build failed", failed.stdout + failed.stderr)
        (self.paper / "wkdrs/builds/main.failed").unlink()

        # Make cls, bst, and rendered graphic newer than wkdrs/builds/main.pdf.
        pdf = self.paper / "wkdrs/builds/main.pdf"
        old = pdf.stat().st_mtime - 60
        os.utime(pdf, (old, old))
        for rel in ("manus/stys/stage.cls", "manus/stys/stage.bst", "manus/figs/srcs/01_plot.pdf"):
            self.write(rel, "updated\n")
        stale = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(stale.returncode, 0, stale.stdout + stale.stderr)
        self.assertIn("these sources changed after the reused build", stale.stdout)
        for rel in ("manus/stys/stage.cls", "manus/stys/stage.bst", "manus/figs/srcs/01_plot.pdf"):
            self.assertIn(rel, stale.stdout)


class ConfigTests(unittest.TestCase):
    def test_vscode_settings_is_valid_jsonc(self):
        raw = (ROOT / ".vscode/settings.json").read_text(encoding="utf-8")
        # Strip // line comments outside string literals, then parse as JSON.
        stripped = re.sub(
            r'"(?:\\.|[^"\\])*"|//[^\n]*',
            lambda m: m.group(0) if m.group(0).startswith('"') else "",
            raw,
        )
        data = json.loads(stripped)
        self.assertIn("latex-workshop.latex.autoClean.run", data)
        self.assertIn("latex-workshop.latex.tools", data)


@unittest.skipUnless(shutil.which("latexmk"), "latexmk unavailable; build CI runs this fixture")
class BuildTests(Fixture):
    def test_editor_build_retains_inputs_for_read_only_lint(self):
        shutil.copytree(ROOT / "manus", self.paper / "manus")
        for rel in ("execs/run.sh", "execs/scpts/lint.sh", "execs/scpts/fmt.sh", "latexmkrc", ".latexindent.yaml"):
            self.copy(rel)
        self.write(".env", "LATEX_ENGINE=pdflatex\nANON=false\n")
        settings = (ROOT / ".vscode/settings.json").read_text()
        cleanup = re.search(r'"latex-workshop.latex.autoClean.run":\s*"([^"]+)"', settings).group(1)
        built = self.run_cmd("bash", "execs/run.sh")
        self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
        if cleanup in ("onBuilt", "onSucceeded"):
            self.run_cmd("bash", "execs/run.sh", "-c", check=True)
        checked = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(checked.returncode, 1, checked.stdout + checked.stderr)
        self.assertIn("FAIL: 1 todo marker(s)", checked.stdout)
        self.assertIn("1 hard failure(s), 0 warning(s)", checked.stdout)
        self.assertTrue((self.paper / "wkdrs/builds/main.log").is_file())
        self.assertTrue((self.paper / "wkdrs/builds/main.pdf").is_file())

    def test_subdirectory_build_writes_synctex(self):
        shutil.copytree(ROOT / "manus", self.paper / "manus")
        for rel in ("execs/run.sh", "latexmkrc"):
            self.copy(rel)
        self.write(".env", "LATEX_ENGINE=pdflatex\nANON=false\n")
        built = self.run_cmd("bash", "../execs/run.sh", cwd=self.paper / "manus")
        self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
        self.assertTrue((self.paper / "wkdrs/builds/main.pdf").is_file())
        self.assertTrue((self.paper / "wkdrs/builds/main.synctex.gz").is_file())


if __name__ == "__main__":
    unittest.main(verbosity=2)
