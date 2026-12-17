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
import time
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
        for key in ("RESEARCH_HOME", "STAR_HOME", "STAGE_REPOSITORY", "STAGE_HARNESSES", "LATEX_ENGINE", "ANON"):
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
        self.copy("execs/scpts/inputs.sh")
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

    def test_verify_offline_reports_all_five_states(self):
        self.import_source()
        manual_file = self.write("mates/manual/hand.md", "Manual metric: 77\n")
        manual_sha = hashlib.sha256(manual_file.read_bytes()).hexdigest()
        manifest_path = self.paper / "mates/MANIFEST.md"
        manifest_path.write_text(
            manifest_path.read_text(encoding="utf-8")
            + f"\n## manual/hand.md\n- source-type: manual\n- sha256: {manual_sha}\n- imported: 2026-01-05\n",
            encoding="utf-8",
        )
        # Clean offline verify (even after removing upstream source)
        shutil.rmtree(self.source)
        clean = self.run_cmd("bash", "execs/scpts/import.sh", "--verify")
        self.assertEqual(clean.returncode, 0, clean.stdout + clean.stderr)
        self.assertIn("ok            fixture/metds/evaluation.md", clean.stdout)
        self.assertIn("ok            manual/hand.md", clean.stdout)

        # Introduce all four failure states: tampered, missing, unregistered, unchecked
        (self.paper / "mates/fixture/metds/evaluation.md").write_text("Tampered!\n")
        manual_file.unlink()
        self.write("mates/manual/unreg.md", "Not in manifest\n")
        unchecked_file = self.write("mates/manual/nohash.md", "No hash recorded\n")
        manifest_path.write_text(
            manifest_path.read_text(encoding="utf-8")
            + "\n## manual/nohash.md\n- source-type: manual\n- sha256: n/a (no sha256 tool on this host)\n- imported: 2026-01-05\n",
            encoding="utf-8",
        )
        bad = self.run_cmd("bash", "execs/scpts/import.sh", "--verify")
        self.assertEqual(bad.returncode, 2, bad.stdout + bad.stderr)
        self.assertIn("tampered      fixture/metds/evaluation.md", bad.stdout)
        self.assertIn("missing       manual/hand.md", bad.stdout)
        self.assertIn("unregistered  manual/unreg.md", bad.stdout)
        self.assertIn("unchecked     manual/nohash.md", bad.stdout)

        # Traversal entry in MANIFEST must exit 1 (error)
        manifest_path.write_text("# Evidence manifest\n\n## ../escape.md\n- sha256: deadbeef\n", encoding="utf-8")
        err = self.run_cmd("bash", "execs/scpts/import.sh", "--verify")
        self.assertEqual(err.returncode, 1, err.stdout + err.stderr)

    def test_diff_reports_unregistered_and_unchecked(self):
        self.import_source()
        # Stray unregistered file under mates/fixture/ must fail --diff (never "in sync")
        stray = self.write("mates/fixture/stray.md", "Dropped outside import.sh\n")
        res_stray = self.run_cmd("bash", "execs/scpts/import.sh", "--diff")
        self.assertEqual(res_stray.returncode, 2, res_stray.stdout + res_stray.stderr)
        self.assertIn("unregistered", res_stray.stdout)
        self.assertIn("stray.md", res_stray.stdout)
        stray.unlink()

        # Matching file with missing MANIFEST entry must also report unregistered
        manifest_path = self.paper / "mates/MANIFEST.md"
        orig_manifest = manifest_path.read_text(encoding="utf-8")
        manifest_path.write_text("# Evidence manifest\n", encoding="utf-8")
        res_unreg = self.run_cmd("bash", "execs/scpts/import.sh", "--source", str(self.source), "--slug", "fixture", "--diff")
        self.assertEqual(res_unreg.returncode, 2, res_unreg.stdout + res_unreg.stderr)
        self.assertIn("unregistered", res_unreg.stdout)

        # n/a sha256 must report unchecked (never "in sync")
        na_manifest = re.sub(r"- sha256: [0-9a-f]{64}", "- sha256: n/a (no sha256 tool on this host)", orig_manifest)
        manifest_path.write_text(na_manifest, encoding="utf-8")
        res_unchk = self.run_cmd("bash", "execs/scpts/import.sh", "--diff")
        self.assertEqual(res_unchk.returncode, 2, res_unchk.stdout + res_unchk.stderr)
        self.assertIn("unchecked", res_unchk.stdout)

    def test_import_tamper_guard_and_force(self):
        self.import_source()
        local_eval = self.paper / "mates/fixture/metds/evaluation.md"
        local_eval.write_text("Hand-edited in place\n")
        blocked = self.run_cmd("bash", "execs/scpts/import.sh", "--source", str(self.source), "--slug", "fixture")
        self.assertEqual(blocked.returncode, 1, blocked.stdout + blocked.stderr)
        self.assertIn("/stage-evid-curator check", blocked.stderr)
        self.assertEqual(local_eval.read_text(), "Hand-edited in place\n")

        forced = self.run_cmd("bash", "execs/scpts/import.sh", "--source", str(self.source), "--slug", "fixture", "--force")
        self.assertEqual(forced.returncode, 0, forced.stdout + forced.stderr)
        self.assertEqual(local_eval.read_text(), "Synthetic fixture: 42\n")

    def test_import_preserves_imported_date_for_untouched_files(self):
        self.import_source()
        manifest_path = self.paper / "mates/MANIFEST.md"
        backdated = re.sub(r"- imported: \d{4}-\d{2}-\d{2}", "- imported: 2026-01-05", manifest_path.read_text(encoding="utf-8"))
        manifest_path.write_text(backdated, encoding="utf-8")

        # Add a second file in a new commit; untouched evaluation.md must keep 2026-01-05 and old commit
        (self.source / "metds/dataset.md").write_text("Dataset size: 1000\n")
        self.git("add", "--", "metds/dataset.md", cwd=self.source)
        self.git("commit", "-qm", "add dataset", "--", "metds/dataset.md", cwd=self.source)
        new_head = self.git("rev-parse", "HEAD", cwd=self.source)

        refreshed = self.import_source()
        eval_block = refreshed.split("## fixture/metds/evaluation.md")[1].split("## ")[0]
        ds_block = refreshed.split("## fixture/metds/dataset.md")[1].split("## ")[0]
        self.assertIn("- imported: 2026-01-05\n", eval_block)
        self.assertIn(f"- source-commit: {self.head}\n", eval_block)
        self.assertIn(f"- imported: {datetime.date.today().isoformat()}\n", ds_block)
        self.assertIn(f"- source-commit: {new_head}\n", ds_block)

        # Dirty -> clean transition updates source-commit while preserving imported date
        (self.source / "metds/training.md").write_text("Epochs: 10\n")
        dirty_manifest = self.import_source()
        self.assertIn(f"- source-commit: {new_head}-dirty\n", dirty_manifest)
        manifest_path.write_text(
            dirty_manifest.replace(
                f"## fixture/metds/training.md\n- source-type: star\n- source: {self.source}/metds/training.md\n- source-commit: {new_head}-dirty\n- source-stamp: n/a\n",
                f"## fixture/metds/training.md\n- source-type: star\n- source: {self.source}/metds/training.md\n- source-commit: {new_head}-dirty\n- source-stamp: n/a\n",
            ).replace(f"- imported: {datetime.date.today().isoformat()}\n- covers: training setup", "- imported: 2026-01-06\n- covers: training setup"),
            encoding="utf-8",
        )
        self.git("add", "--", "metds/training.md", cwd=self.source)
        self.git("commit", "-qm", "commit training", "--", "metds/training.md", cwd=self.source)
        clean_head = self.git("rev-parse", "HEAD", cwd=self.source)
        pinned_manifest = self.import_source()
        tr_block = pinned_manifest.split("## fixture/metds/training.md")[1].split("## ")[0]
        self.assertIn(f"- source-commit: {clean_head}\n", tr_block)
        self.assertIn("- imported: 2026-01-06\n", tr_block)

    def test_research_home_only_no_star_home_fallback(self):
        # STAR_HOME must NOT be accepted as a fallback (Q14).
        self.write(".env", f'STAR_HOME="{self.source}"\n')
        res_old = self.run_cmd("bash", "execs/scpts/import.sh")
        self.assertEqual(res_old.returncode, 1, res_old.stdout + res_old.stderr)
        self.assertIn("RESEARCH_HOME", res_old.stderr)

        # RESEARCH_HOME works and stores portable $RESEARCH_HOME/... source paths.
        self.write(".env", f'export RESEARCH_HOME="{self.source}"\n')
        res_new = self.run_cmd("bash", "execs/scpts/import.sh", "--slug", "fixture")
        self.assertEqual(res_new.returncode, 0, res_new.stdout + res_new.stderr)
        manifest = (self.paper / "mates/MANIFEST.md").read_text(encoding="utf-8")
        self.assertIn("- source: $RESEARCH_HOME/metds/evaluation.md\n", manifest)
        # Positional --diff <slug> resolves recorded $RESEARCH_HOME cleanly.
        diff_pos = self.run_cmd("bash", "execs/scpts/import.sh", "--diff", "fixture")
        self.assertEqual(diff_pos.returncode, 0, diff_pos.stdout + diff_pos.stderr)

    def test_four_source_types_self_import_and_bib_seed(self):
        # Self-import refusal
        for bad in (self.paper, self.paper / "mates"):
            (self.paper / "mates").mkdir(exist_ok=True)
            res = self.run_cmd("bash", "execs/scpts/import.sh", "--source", str(bad), "--slug", "self")
            self.assertEqual(res.returncode, 1, res.stdout + res.stderr)

        # Expanded STAR formats + reference.bib auto-seed
        (self.source / "wkdrs/results").mkdir(parents=True, exist_ok=True)
        (self.source / "wkdrs/results/m.csv").write_text("a,b\n1,2\n")
        (self.source / "metds/refs").mkdir(parents=True, exist_ok=True)
        (self.source / "metds/refs/reference.bib").write_text("@article{k1, title={A}}\n")
        res_star = self.run_cmd("bash", "execs/scpts/import.sh", "--source", str(self.source), "--slug", "sstar")
        self.assertEqual(res_star.returncode, 0, res_star.stdout + res_star.stderr)
        self.assertTrue((self.paper / "mates/sstar/wkdrs/results/m.csv").is_file())
        self.assertTrue((self.paper / "manus/bibs/reference.bib").is_file())
        self.assertIn("k1", (self.paper / "manus/bibs/reference.bib").read_text(encoding="utf-8"))

        # STAGE source type
        stage_src = self.base / "other_stage"
        (stage_src / ".stage").mkdir(parents=True)
        (stage_src / "notes").mkdir()
        (stage_src / "notes/claims.md").write_text("| C1 | claim |\n")
        (stage_src / "manus/secs").mkdir(parents=True)
        (stage_src / "manus/secs/01_intro.tex").write_text("Intro.\n")
        res_stage = self.run_cmd("bash", "execs/scpts/import.sh", "--source", str(stage_src), "--slug", "sstage")
        self.assertEqual(res_stage.returncode, 0, res_stage.stdout + res_stage.stderr)
        self.assertTrue((self.paper / "mates/sstage/manus/secs/01_intro.tex").is_file())
        self.assertIn("- source-type: stage\n", (self.paper / "mates/MANIFEST.md").read_text(encoding="utf-8"))

        # STORY source type
        story_src = self.base / "other_story"
        (story_src / ".story").mkdir(parents=True)
        (story_src / "manus/chaps").mkdir(parents=True)
        (story_src / "manus/chaps/01_intro.tex").write_text("Chapter.\n")
        res_story = self.run_cmd("bash", "execs/scpts/import.sh", "--source", str(story_src), "--slug", "sstory")
        self.assertEqual(res_story.returncode, 0, res_story.stdout + res_story.stderr)
        self.assertTrue((self.paper / "mates/sstory/manus/chaps/01_intro.tex").is_file())
        self.assertIn("- source-type: story\n", (self.paper / "mates/MANIFEST.md").read_text(encoding="utf-8"))

        # Generic source type
        gen_src = self.base / "generic_src"
        (gen_src / "results").mkdir(parents=True)
        (gen_src / "results/out.tsv").write_text("k\tv\n1\t2\n")
        res_gen = self.run_cmd("bash", "execs/scpts/import.sh", "--source", str(gen_src), "--slug", "sgen")
        self.assertEqual(res_gen.returncode, 0, res_gen.stdout + res_gen.stderr)
        self.assertTrue((self.paper / "mates/sgen/results/out.tsv").is_file())
        self.assertIn("- source-type: generic\n", (self.paper / "mates/MANIFEST.md").read_text(encoding="utf-8"))

    def test_check_register_impact_curated_covers_and_pinned(self):
        self.import_source()
        # Curate covers: and add - pinned:
        manifest_path = self.paper / "mates/MANIFEST.md"
        txt = manifest_path.read_text(encoding="utf-8")
        txt = txt.replace("- covers: evaluation protocol and headline results", "- pinned: frozen-v1\n- covers: curated eval headline")
        manifest_path.write_text(txt, encoding="utf-8")
        # Upstream diverges -> --check reports pinned (upstream diverged) with exit 0
        (self.source / "metds/evaluation.md").write_text("Upstream changed: 99\n")
        chk_pin = self.run_cmd("bash", "execs/scpts/import.sh", "--check")
        self.assertEqual(chk_pin.returncode, 0, chk_pin.stdout + chk_pin.stderr)
        self.assertIn("pinned (upstream diverged)", chk_pin.stdout)

        # Re-import updates bytes, preserves curated covers:
        refreshed = self.import_source()
        self.assertIn("- covers: curated eval headline\n", refreshed)

        # --register copies external file into mates/manual/ and warns if gitignored
        self.git("init", "-q", cwd=self.paper)
        self.write(".gitignore", "*.log\n")
        ext_log = self.base / "run.log"
        ext_log.write_text("raw log\n")
        reg = self.run_cmd(
            "bash", "execs/scpts/import.sh", "--register",
            "--path", str(ext_log), "--owner", "Dr. Ada", "--created", "2026-01-10", "--note", "calibration log",
        )
        self.assertEqual(reg.returncode, 0, reg.stdout + reg.stderr)
        self.assertIn(".gitignore ignores 1 registered file(s)", reg.stdout)
        mf = manifest_path.read_text(encoding="utf-8")
        self.assertIn("## manual/run.log\n", mf)
        self.assertIn("- owner: Dr. Ada\n", mf)
        self.assertIn("- created: 2026-01-10\n", mf)
        self.assertIn("- covers: calibration log\n", mf)

        # Duplicate --register is refused
        reg_dup = self.run_cmd("bash", "execs/scpts/import.sh", "--register", "--path", str(ext_log))
        self.assertEqual(reg_dup.returncode, 1, reg_dup.stdout + reg_dup.stderr)

        # --impact finds claims.md and manus/ % src: references
        self.write("notes/claims.md", "| ID | Claim | Status | Evidence |\n| --- | --- | --- | --- |\n| C1 | Metric 99 | verified | mates/fixture/metds/evaluation.md#main |\n")
        self.write("manus/secs/04_eval.tex", "% src: mates/fixture/metds/evaluation.md#main\nOur score is 99.\n")
        imp = self.run_cmd("bash", "execs/scpts/import.sh", "--impact", "mates/fixture/metds/evaluation.md")
        self.assertEqual(imp.returncode, 0, imp.stdout + imp.stderr)
        self.assertIn("C1 (verified)", imp.stdout)
        self.assertIn("manus/secs/04_eval.tex:1:", imp.stdout)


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

    def test_note_agy_hooks_catches_dot_slash_and_abs_paths_and_adopts_vscode(self):
        proj = self.base / "agy_note_proj"
        proj.mkdir()
        self.git("init", "-q", cwd=proj)
        (proj / ".env").write_text(f'STAGE_REPOSITORY="{self.upstream}"\nSTAGE_HARNESSES=agy\n', encoding="utf-8")
        adopted = self.run_cmd("bash", str(ROOT / "execs/update.sh"), self.ref, "--adopt", "--harnesses", "agy", cwd=proj)
        self.assertEqual(adopted.returncode, 0, adopted.stdout + adopted.stderr)
        self.assertTrue((proj / ".vscode/settings.json").is_file())
        hooks_path = proj / ".agents/hooks.json"
        good_hooks = hooks_path.read_text(encoding="utf-8")

        # Clean ../.agy/hooks/ must NOT emit the note
        clean_diff = self.run_cmd("bash", "execs/update.sh", self.ref, "--diff", "--harnesses", "agy", cwd=proj)
        self.assertEqual(clean_diff.returncode, 0, clean_diff.stdout + clean_diff.stderr)
        self.assertNotIn("does not point at ../.agy/hooks/", clean_diff.stdout)

        # ./ and /abs/ and mixed paths must ALL trigger the note
        for label, mutated in (
            ("dot-slash", good_hooks.replace("../.agy/hooks/", "./.agy/hooks/")),
            ("abs-path", good_hooks.replace("../.agy/hooks/", "/abs/path/.agy/hooks/")),
            ("mixed-dot-slash", good_hooks.replace("../.agy/hooks/stage_memory.sh", "./.agy/hooks/stage_memory.sh")),
            ("double-parent", good_hooks.replace("../.agy/hooks/stage_memory.sh", "../../.agy/hooks/stage_memory.sh")),
        ):
            with self.subTest(variant=label):
                hooks_path.write_text(mutated, encoding="utf-8")
                diff_res = self.run_cmd("bash", "execs/update.sh", self.ref, "--diff", "--harnesses", "agy", cwd=proj)
                self.assertIn("does not point at ../.agy/hooks/", diff_res.stdout + diff_res.stderr)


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

    def test_frontmatter_inline_comments_and_delimiter_whitespace(self):
        snap = self.snapshot().strip()
        self.report.write_text(
            f"---   \nscope: all  # whole manuscript\n{snap}  # computed\n---  \nBody\n",
            encoding="utf-8",
        )
        res = self.check_report()
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertIn("current (scope: all)", res.stdout)

        # Quoted value with inline comment
        hash_val = snap.split(": ", 1)[1]
        self.report.write_text(
            f'---\t\nscope: "all" # quoted\ninputs_sha256: \'{hash_val}\' # quoted\n---\t\n',
            encoding="utf-8",
        )
        res_q = self.check_report()
        self.assertEqual(res_q.returncode, 0, res_q.stdout + res_q.stderr)

    def test_has_current_all_flag_exit_codes(self):
        snap = self.snapshot().strip()
        stale_hash = "v1:" + "0" * 64
        r_stale = self.write("wkdrs/reports/CLAIMS_2026-01-01.md", f"---\nscope: all\ninputs_sha256: {stale_hash}\n---\n")
        r_scoped = self.write("wkdrs/reports/CLAIMS_2026-01-02.md", f"---\nscope: C1\n{snap}\n---\n")
        r_legacy = self.write("wkdrs/reports/CLAIMS_2026-01-03.md", "---\nscope: all\n---\n")

        # Stale + current-all -> default check exits 2, --has-current-all exits 0
        res_def = self.run_cmd(sys.executable, str(INPUTS), "check", str(r_stale), str(self.report))
        self.assertEqual(res_def.returncode, 2, res_def.stdout + res_def.stderr)
        res_all = self.run_cmd(sys.executable, str(INPUTS), "check", "--has-current-all", str(r_stale), str(self.report))
        self.assertEqual(res_all.returncode, 0, res_all.stdout + res_all.stderr)

        # Legacy unknown + current-all -> --has-current-all still exits 0
        res_leg_ok = self.run_cmd(sys.executable, str(INPUTS), "check", "--has-current-all", str(r_legacy), str(self.report))
        self.assertEqual(res_leg_ok.returncode, 0, res_leg_ok.stdout + res_leg_ok.stderr)

        # Only current scoped -> default check exits 0, --has-current-all exits 2
        res_sc_def = self.run_cmd(sys.executable, str(INPUTS), "check", str(r_scoped))
        self.assertEqual(res_sc_def.returncode, 0)
        res_sc_all = self.run_cmd(sys.executable, str(INPUTS), "check", "--has-current-all", str(r_scoped))
        self.assertEqual(res_sc_all.returncode, 2, res_sc_all.stdout + res_sc_all.stderr)

        # Only stale -> --has-current-all exits 2
        res_st_all = self.run_cmd(sys.executable, str(INPUTS), "check", "--has-current-all", str(r_stale))
        self.assertEqual(res_st_all.returncode, 2, res_st_all.stdout + res_st_all.stderr)

        # Only legacy unknown -> --has-current-all exits 1
        res_unk_all = self.run_cmd(sys.executable, str(INPUTS), "check", "--has-current-all", str(r_legacy))
        self.assertEqual(res_unk_all.returncode, 1, res_unk_all.stdout + res_unk_all.stderr)

    def test_adopt_and_top_level_manus_tex_hashed_but_stys_excluded(self):
        # Adding/editing notes/adopt.md invalidates audit
        adopt = self.write("notes/adopt.md", "---\nadopted: 2026-01-01\nbackfilled:\n---\n")
        self.assertEqual(self.check_report().returncode, 2)
        adopt.unlink()
        self.assertEqual(self.check_report().returncode, 0)

        # Adding/editing manus/macros.tex invalidates audit
        macros = self.write("manus/macros.tex", "\\newcommand{\\foo}{bar}\n")
        self.assertEqual(self.check_report().returncode, 2)
        macros.unlink()
        self.assertEqual(self.check_report().returncode, 0)

        # manus/stys/ changes are excluded from the claims audit inputs hash
        self.write("manus/stys/stage.sty", "% style\n")
        self.write("manus/stys/extra.tex", "% style helper\n")
        self.assertEqual(self.check_report().returncode, 0)


class FmtTests(Fixture):
    def setUp(self):
        super().setUp()
        self.copy("execs/scpts/inputs.sh")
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
        self.write("manus/figs/srcs/01_fig.tex", "Keep me.\n")
        self.write("cycls/v_2026/template/a.tex", "Keep me.\n")
        os.symlink("../stys/stage.sty", self.paper / "manus/secs/99_sym.tex") if (self.paper / "manus/secs").mkdir(parents=True, exist_ok=True) or True else None
        for target in (
            "manus/stys/stage.sty",
            "manus/figs/srcs/01_fig.tex",
            "cycls/v_2026/template/a.tex",
            "manus/stys/../stys/stage.sty",
            "manus/secs/99_sym.tex",
        ):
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

    @unittest.skipUnless(shutil.which("latexindent"), "latexindent unavailable")
    def test_real_latexindent_exempts_tables_math_and_handles_caption_below(self):
        tab_src = (
            "\\begin{table}[t]\n"
            "\\centering\n"
            "\\begin{tabular}{lc}\n"
            "\\toprule\n"
            "Method & Acc \\\\\n"
            "\\midrule\n"
            "Smith et al. & 27.5 \\\\ % src: mates/x/eval.md#main\n"
            "Ours & 31.2 \\\\ % src: mates/x/eval.md#main\n"
            "\\bottomrule\n"
            "\\end{tabular}\n"
            "\\caption{Main results on ImageNet. Our method improves accuracy.}\n"
            "\\label{tab:main}\n"
            "\\end{table}\n"
        )
        tight_src = (
            "\\begin{table}[t]\n"
            "\\begin{tabular*}{\\linewidth}{lc}\n"
            "Smith et al. & 27.5 \\\\ % src: mates/x/eval.md#r1\n"
            "\\end{tabular*}\\caption{Tight caption. Second sentence.}\n"
            "\\end{table}\n"
        )
        math_src = (
            "We define the loss as\n"
            "\\begin{align}\n"
            "a &= b. \\\\\n"
            "c &= d.\n"
            "\\end{align}\n"
            "\\begin{align*}\n"
            "e &= f.\n"
            "\\end{align*}\n"
            "\\begin{tabularx}{\\linewidth}{lX}\n"
            "Smith et al. & Fast. Accurate. \\\\ % src: mates/x/eval.md#tx\n"
            "\\end{tabularx}\n"
            "\\begin{gather}\n"
            "x = 1. \\\\\n"
            "y = 2.\n"
            "\\end{gather}\n"
            "\\begin{gather*}\n"
            "z = 3.\n"
            "\\end{gather*}\n"
            "\\begin{multline}\n"
            "u + v + \\\\\n"
            "w.\n"
            "\\end{multline}\n"
            "\\begin{multline*}\n"
            "p + q.\n"
            "\\end{multline*}\n"
            "Final sentence.\n"
        )
        f_tab = self.write("manus/tabs/04_main.tex", tab_src)
        f_tight = self.write("manus/tabs/04_tight.tex", tight_src)
        f_math = self.write("manus/secs/03_math.tex", math_src)

        res = self.run_cmd("bash", "execs/scpts/fmt.sh")
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertIn("Smith et al. & 27.5 \\\\ % src: mates/x/eval.md#main", f_tab.read_text(encoding="utf-8"))
        self.assertIn("Ours & 31.2 \\\\ % src: mates/x/eval.md#main", f_tab.read_text(encoding="utf-8"))
        self.assertIn("\\end{tabular*}\\caption{Tight caption.\n", f_tight.read_text(encoding="utf-8"))
        self.assertIn("Smith et al. & Fast. Accurate. \\\\ % src: mates/x/eval.md#tx", f_math.read_text(encoding="utf-8"))
        self.assertIn("We define the loss as\n\\begin{align}", f_math.read_text(encoding="utf-8"))

        recheck = self.run_cmd("bash", "execs/scpts/fmt.sh", "--check")
        self.assertEqual(recheck.returncode, 0, recheck.stdout + recheck.stderr)

    @unittest.skipUnless(shutil.which("latexindent"), "latexindent unavailable")
    def test_real_latexindent_preserves_sentence_starting_macros_quotes_and_math(self):
        merged = (
            "Intro sentence. "
            "\\citet{smith2024} showed this. "
            "\\figref{fig:1} illustrates it. "
            "\\tabref{tab:1} reports numbers. "
            "\\eqnref{eq:1} defines loss. "
            "\\algref{alg:1} lists steps. "
            "\\cref{sec:1} explains why. "
            "\\Cref{sec:2} extends it. "
            "\\autoref{sec:3} concludes. "
            "\\textbf{Bold} start. "
            "\\emph{Emph} start. "
            "\\method improves accuracy. "
            "``Quoted'' sentence. "
            "$x = 1$ holds here.\n"
        )
        f = self.write("manus/secs/01_macros.tex", merged)
        res = self.run_cmd("bash", "execs/scpts/fmt.sh", "manus/secs/01_macros.tex")
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        lines = [line.strip() for line in f.read_text(encoding="utf-8").splitlines() if line.strip()]
        self.assertEqual(len(lines), 14, lines)
        for prefix in ("\\citet", "\\figref", "\\tabref", "\\eqnref", "\\algref",
                       "\\cref", "\\Cref", "\\autoref", "\\textbf", "\\emph",
                       "\\method", "``Quoted''", "$x = 1$"):
            self.assertTrue(any(line.startswith(prefix) for line in lines), f"missing sentence line starting with {prefix}: {lines}")
        recheck = self.run_cmd("bash", "execs/scpts/fmt.sh", "--check", "manus/secs/01_macros.tex")
        self.assertEqual(recheck.returncode, 0, recheck.stdout + recheck.stderr)

    def test_check_equiv_and_indent_bypass(self):
        orig = self.write(
            "orig.tex",
            "Accuracy is 94.2\\% on \\url{https://example.org/a%20b}.\nNext sentence.\n\n"
            "\\begin{Verbatim}\n  keep   spacing\n\\end{Verbatim}\n",
        )
        traced = self.write(
            "traced.tex",
            "% src: mates/exp/results.md#acc\n"
            "Accuracy is 94.2\\% on \\url{https://example.org/a%20b}.\n"
            "% src: mates/exp/results.md#note\nNext sentence.\n\n"
            "\\begin{Verbatim}\n  keep   spacing\n\\end{Verbatim}\n",
        )
        bad_prose = self.write("bad_prose.tex", "Accuracy is 94.3\\% on \\url{https://example.org/a%20b}.\nNext sentence.\n\n\\begin{Verbatim}\n  keep   spacing\n\\end{Verbatim}\n")
        bad_verb = self.write("bad_verb.tex", "Accuracy is 94.2\\% on \\url{https://example.org/a%20b}.\nNext sentence.\n\n\\begin{Verbatim}\n  keep spacing\n\\end{Verbatim}\n")

        ok_res = self.run_cmd("bash", "execs/scpts/fmt.sh", "--check-equiv", str(orig), str(traced))
        self.assertEqual(ok_res.returncode, 0, ok_res.stdout + ok_res.stderr)
        for bad in (bad_prose, bad_verb):
            bad_res = self.run_cmd("bash", "execs/scpts/fmt.sh", "--check-equiv", str(orig), str(bad))
            self.assertEqual(bad_res.returncode, 1, bad_res.stdout + bad_res.stderr)

        # Indent-only change bypasses rewrite (line_shape).
        self.install_stub('target="${@: -1}"\nperl -pi -e \'s/^/    /\' "${target}"\n')
        f = self.write("manus/secs/01_ind.tex", "One sentence.\n")
        res_ind = self.run_cmd("bash", "execs/scpts/fmt.sh", "--check", "manus/secs/01_ind.tex")
        self.assertEqual(res_ind.returncode, 0, res_ind.stdout + res_ind.stderr)
        self.assertEqual(f.read_text(encoding="utf-8"), "One sentence.\n")

    @unittest.skipUnless(shutil.which("latexindent"), "latexindent unavailable")
    def test_real_latexindent_verbatim_cjk_glued_and_closer_guard(self):
        # Verbatim + CJK paragraph preserved while English splits
        f_mix = self.write(
            "manus/secs/01_mix.tex",
            "\\begin{Verbatim}\n  keep   exact   spaces\n  First. Second.\n\\end{Verbatim}\n\n"
            "First English sentence. Second English sentence.\n\n"
            "ResNet 在 ImageNet 上取得了 76.1\\% 的准确率。\n第二句中文不合并。\n",
        )
        res = self.run_cmd("bash", "execs/scpts/fmt.sh", "manus/secs/01_mix.tex")
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        txt = f_mix.read_text(encoding="utf-8")
        self.assertIn("  keep   exact   spaces\n  First. Second.\n", txt)
        self.assertIn("First English sentence.\nSecond English sentence.\n", txt)
        self.assertIn("ResNet 在 ImageNet 上取得了 76.1\\% 的准确率。\n第二句中文不合并。\n", txt)

        # Glued footnote/cite/thin-space handled cleanly without refusal
        f_glued = self.write(
            "manus/secs/02_glued.tex",
            "It works well.\\footnote{See appendix.} It is fast.\n"
            "See Fig.\\,3 for more. It holds.\n",
        )
        res_g = self.run_cmd("bash", "execs/scpts/fmt.sh", "manus/secs/02_glued.tex")
        self.assertEqual(res_g.returncode, 0, res_g.stdout + res_g.stderr)
        self.assertIn("It works well.\\footnote{See appendix.}\n", f_glued.read_text(encoding="utf-8"))
        self.assertIn("See Fig.\\,3 for more.\n", f_glued.read_text(encoding="utf-8"))

        # Closer alone on its line is refused (exit 2) and untouched
        split_src = "\\textbf{Table 1.\n    Main results.\n}\n"
        f_split = self.write("manus/secs/03_split.tex", split_src)
        res_s = self.run_cmd("bash", "execs/scpts/fmt.sh", "manus/secs/03_split.tex")
        self.assertEqual(res_s.returncode, 2, res_s.stdout + res_s.stderr)
        self.assertEqual(f_split.read_text(encoding="utf-8"), split_src)


class ScanTests(Fixture):
    def test_scan_inventory_env_bibtex_boxes_and_frontmatter(self):
        self.write(
            ".env",
            'export RESEARCH_HOME="/tmp/star"\n'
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
        for var in ("RESEARCH_HOME=", "LATEX_ENGINE=", "ANON=", "STAGE_REPOSITORY=",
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

    def test_scan_large_manifest_refs_index_caps_trail_and_failed_build(self):
        # 35 MANIFEST entries (exceeds old 25-entry raw-line truncation)
        manifest_lines = ["# Evidence manifest\n"]
        for i in range(1, 36):
            day = f"2026-08-{i:02d}" if i <= 31 else f"2026-09-{i - 31:02d}"
            manifest_lines.append(
                f"## proj/wkdrs/results/r{i:02d}.md\n"
                "- source-type: star\n"
                f"- source: $RESEARCH_HOME/wkdrs/results/r{i:02d}.md\n"
                "- source-commit: abc123\n"
                "- source-stamp: n/a\n"
                f"- sha256: {'a' * 64}\n"
                f"- imported: {day}\n"
                f"- covers: result {i}\n"
            )
        self.write("mates/MANIFEST.md", "\n".join(manifest_lines))

        # outline.md with model_trail entries for per-scope latest dates
        self.write(
            "notes/outline.md",
            "---\n"
            "finalized: 2026-08-01\n"
            "updated: 2026-09-05\n"
            "model_id: test-model\n"
            "model_trail:\n"
            "  - { date: 2026-08-02, model: m1, skill: stage-sect-drafter, scope: 03_method }\n"
            "  - { date: 2026-09-03, model: m2, skill: stage-sect-drafter, scope: 03_method }\n"
            "  - date: 2026-08-20\n"
            "    model: m2\n"
            "    skill: stage-tabs-builder\n"
            "    scope: T1\n"
            "---\n"
            "## Sections\n"
            "| # | File | Title | Budget (pages) | Claims | Status |\n"
            "| 03 | 03_method.tex | Method | 2.0 | C1 | drafted |\n",
        )

        # refs_index.md with >200 rows in §2 so §4 would have been truncated before
        sec2_rows = ["| Citekey | Note | Venue | Why | Depth | Score | Model |", "| --- | --- | --- | --- | --- | --- | --- |"]
        for i in range(1, 211):
            sec2_rows.append(f"| `key_{i:03d}` | [N{i}.md](N{i}.md) | ICML | reason | — | 8.0 | m |")
        self.write(
            "notes/refs/refs_index.md",
            "---\nupdated: 2026-09-01\nmodel_id: m\n---\n"
            "## 2. Papers with notes\n"
            + "\n".join(sec2_rows)
            + "\n\n## 4. Provenance\n"
            "| Citekey | Source | Record URL | Fetched |\n"
            "| --- | --- | --- | --- |\n"
            "| `smith2026`† | DBLP | https://example.invalid/1 | 2026-09-01 |\n"
            "| `doe2025`‡ | arXiv | https://example.invalid/2 | 2026-09-01 |\n"
            "| `only_in_idx` | DBLP | https://example.invalid/3 | 2026-09-01 |\n",
        )
        self.write(
            "manus/bibs/reference.bib",
            "@article{smith2026,\n  title={A}\n}\n"
            "@article{doe2025,\n  title={B}\n}\n"
            "@article{only_in_bib,\n  title={C}\n}\n",
        )
        self.write("wkdrs/builds/main.failed", "")
        self.write(
            "wkdrs/builds/main.log",
            "This is pdfTeX\n"
            "! Undefined control sequence.\n"
            "l.12 \\badmacro\n"
            "              {x}\n",
        )
        self.write("wkdrs/builds/main.blg", "I found no \\bibdata command---while reading file main.aux\n")

        res = self.run_cmd("bash", str(SCAN))
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        out = res.stdout
        self.assertIn("entries: 35; newest_imported: 2026-09-04", out)
        self.assertIn("proj/wkdrs/results/r35.md", out)
        self.assertIn("-- model_trail latest date by scope --", out)
        self.assertIn("03_method: 2026-09-03 (stage-sect-drafter)", out)
        self.assertIn("T1: 2026-08-20 (stage-tabs-builder)", out)
        self.assertIn("## 4. Provenance", out)
        self.assertIn("`smith2026`†", out)
        self.assertIn("bib_entries: 3; provenance_rows: 3", out)
        diff_sec = out.split("### reference.bib <-> refs_index.md §4 key diff")[1].split("## CYCLES")[0]
        self.assertIn("only_in_bib", diff_sec)
        self.assertIn("only_in_idx", diff_sec)
        self.assertNotIn("smith2026", diff_sec)
        self.assertNotIn("doe2025", diff_sec)
        self.assertIn("### wkdrs/builds/main.failed — PRESENT", out)
        self.assertIn("! Undefined control sequence.", out)
        self.assertIn("I found no \\bibdata command", out)


class LintTests(Fixture):
    def setUp(self):
        super().setUp()
        self.copy("execs/scpts/inputs.sh")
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

    def test_skip_page_limit_and_unconfirmed_venue(self):
        self.write("wkdrs/builds/main.log", "Output written on main.pdf (5 pages, 100 bytes).\n")
        self.write("notes/story.md", "---\ncycle: conf_2027\n---\n")
        self.write("cycls/conf_2027/venue.yml", "page_limit_main: 2\nreferences_in_limit: false\nconfirmed:\n")

        # Unconfirmed venue skips page-limit check per conventions §9c
        unconf = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(unconf.returncode, 0, unconf.stdout + unconf.stderr)
        self.assertIn("confirmed: is unset", unconf.stdout)

        # Confirmed venue enforces page limit
        self.write("cycls/conf_2027/venue.yml", "page_limit_main: 2\nreferences_in_limit: false\nconfirmed: 2026-08-01\n")
        over = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(over.returncode, 1, over.stdout + over.stderr)
        self.assertIn("exceeds page_limit_main 2", over.stdout)

        # --skip-page-limit skips with note
        skipped = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build", "--skip-page-limit")
        self.assertEqual(skipped.returncode, 0, skipped.stdout + skipped.stderr)
        self.assertIn("page-limit check skipped (--skip-page-limit)", skipped.stdout)

    def test_stage_refs_and_appx_page_boundaries(self):
        self.write("wkdrs/builds/main.log", "Output written on main.pdf (12 pages, 100 bytes).\n")
        self.write("notes/story.md", "---\ncycle: conf_2027\n---\n")
        self.write("cycls/conf_2027/venue.yml", "page_limit_main: 8\nreferences_in_limit: false\nconfirmed: 2026-08-01\n")

        # (a) Appendix precedes references (appx on p9, refs on p11) -> 8 content pages
        self.write("wkdrs/builds/main.aux", "\\newlabel{stage@appx}{{1}{9}}\n\\newlabel{stage@refs}{{A}{11}}\n")
        res_appx = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(res_appx.returncode, 0, res_appx.stdout + res_appx.stderr)
        self.assertIn("8 content pages (before the appendix on page 9", res_appx.stdout)

        # (b) bodyend on p8, refs on p9 -> 8 content pages
        self.write("wkdrs/builds/main.aux", "\\newlabel{stage@bodyend}{{4}{8}}\n\\newlabel{stage@refs}{{4}{9}}\n")
        res_be = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(res_be.returncode, 0, res_be.stdout + res_be.stderr)
        self.assertIn("8 content pages (references start on page 9", res_be.stdout)

        # (c) refs@top on p9 (\clearpage before refs) -> 8 content pages
        self.write("wkdrs/builds/main.aux", "\\newlabel{stage@refs@top}{{4}{9}}\n\\newlabel{stage@bodyend}{{4}{9}}\n\\newlabel{stage@refs}{{4}{9}}\n")
        res_top = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(res_top.returncode, 0, res_top.stdout + res_top.stderr)
        self.assertIn("8 content pages (references start at top of page 9", res_top.stdout)

        # (d) bodyend on p9, refs on p9, no refs@top (mid-page refs on p9) -> 9 pages > 8 -> FAIL
        self.write("wkdrs/builds/main.aux", "\\newlabel{stage@bodyend}{{4}{9}}\n\\newlabel{stage@refs}{{4}{9}}\n")
        res_mid = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(res_mid.returncode, 1, res_mid.stdout + res_mid.stderr)
        self.assertIn("9 content pages", res_mid.stdout)

        # (e) references_in_limit=true with appendix on p9 -> 8 content pages incl refs -> OK
        self.write("cycls/conf_2027/venue.yml", "page_limit_main: 8\nreferences_in_limit: true\nconfirmed: 2026-08-01\n")
        self.write("wkdrs/builds/main.aux", "\\newlabel{stage@refs}{{4}{7}}\n\\newlabel{stage@appx}{{4}{9}}\n")
        res_rin = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(res_rin.returncode, 0, res_rin.stdout + res_rin.stderr)
        self.assertIn("8 content pages including references (before the appendix on page 9", res_rin.stdout)

    def test_prose_worth_noting_and_parahead_flush(self):
        self.write(
            "manus/secs/01_prose.tex",
            "It is worth noting that this result stands as a testament to the method.\n\n"
            "This section delves into the setup.\n"
            "\\parahead{Details} The method stands as a testament to simplicity.\n\n"
            "\\parahead{Cluster} It is worth noting that this lays a foundation for future work.\n",
        )
        res = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertIn("manus/secs/01_prose.tex:1: prose review (inflated-significance,stock-signposting)", res.stdout)
        self.assertNotIn("manus/secs/01_prose.tex:3:", res.stdout)
        self.assertNotIn("manus/secs/01_prose.tex:4:", res.stdout)
        self.assertIn("manus/secs/01_prose.tex:6: prose review (inflated-significance,stock-signposting)", res.stdout)

    def test_anon_hardened_parahead_ack_email_and_multiline_author(self):
        self.write(".env", "ANON=true\n")
        self.write(
            "manus/secs/01_leaks.tex",
            "Anonymous contact: alice@uni.edu\n"
            "\\email{anonymous@example.com} and bob@uni.edu\n"
            "Anonymous review \\author{Alice Smith}\n"
            "\\author{Anonymous Authors \\and Jane Doe}\n"
            "\\author{\n"
            "  Anonymous Authors \\\\\n"
            "  Jane Doe\n"
            "}\n"
            "\\parahead{Acknowledgments} Thanks.\n"
            "\\author{Anonymous Authors}\n"
            "\\author{\n"
            "  Anonymous Authors\n"
            "}\n"
            "\\correspondence{\\email{anonymous@example.com}}\n",
        )
        res = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(res.returncode, 1, res.stdout + res.stderr)
        self.assertIn("FAIL: ANON=true and 6 possible identity leak(s):", res.stdout)
        for ln in (1, 2, 3, 4, 5, 9):
            self.assertIn(f"manus/secs/01_leaks.tex:{ln}:", res.stdout)
        for clean_ln in (10, 11, 12, 13, 14):
            self.assertNotIn(f"manus/secs/01_leaks.tex:{clean_ln}:", res.stdout)

    def test_fls_freshness_blg_log_checks_verbatim_todo_and_utf8_prose(self):
        # 1. Valid .fls + .fdb_latexmk: unwired file newer than PDF stays clean,
        #    while a recorded input or .bib newer than PDF warns stale.
        self.write("manus/secs/01_intro.tex", "Clean intro.\n")
        self.write("manus/secs/02_unwired.tex", "Unwired draft.\n")
        self.write("manus/bibs/reference.bib", "@article{a, title={A}}\n")
        pdf = self.paper / "wkdrs/builds/main.pdf"
        old = pdf.stat().st_mtime - 120
        for p in ("manus/main.tex", "manus/secs/01_intro.tex", "manus/bibs/reference.bib"):
            os.utime(self.paper / p, (old, old))
        newer = pdf.stat().st_mtime + 60
        os.utime(self.paper / "manus/secs/02_unwired.tex", (newer, newer))
        self.write(
            "wkdrs/builds/main.fls",
            f"PWD {self.paper}/manus\nINPUT main.tex\nINPUT secs/01_intro.tex\n",
        )
        self.write("wkdrs/builds/main.fdb_latexmk", '  "bibs/reference.bib" 0 1 hash ""\n')
        res_clean = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(res_clean.returncode, 0, res_clean.stdout + res_clean.stderr)
        self.assertNotIn("these sources changed after the reused build", res_clean.stdout)

        # Touch recorded .bib -> stale warning naming bibs/reference.bib
        os.utime(self.paper / "manus/bibs/reference.bib", (newer, newer))
        res_stale = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(res_stale.returncode, 0, res_stale.stdout + res_stale.stderr)
        self.assertIn("these sources changed after the reused build", res_stale.stdout)
        self.assertIn("manus/bibs/reference.bib", res_stale.stdout)
        os.utime(self.paper / "manus/bibs/reference.bib", (old, old))

        # 2. Log checks: multiply-defined, Label(s) may have changed, Missing character
        self.write(
            "wkdrs/builds/main.log",
            "Output written on main.pdf (2 pages, 100 bytes).\n"
            "LaTeX Warning: Label `sec:a' multiply defined.\n"
            "LaTeX Warning: Label(s) may have changed. Rerun to get cross-references right.\n"
            "Missing character: There is no 中 in font cmr10!\n",
        )
        res_log = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(res_log.returncode, 0, res_log.stdout + res_log.stderr)
        self.assertIn("multiply-defined label(s)", res_log.stdout)
        self.assertIn("Label(s) may have changed", res_log.stdout)
        self.assertIn("1 missing character(s)", res_log.stdout)
        self.write("wkdrs/builds/main.log", "Output written on main.pdf (2 pages, 100 bytes).\n")

        # 3. .blg empty-bib warning vs .blg error hard fail
        self.write("wkdrs/builds/main.blg", "I found no \\citation commands---while reading file main.aux\n")
        res_blg_w = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(res_blg_w.returncode, 0, res_blg_w.stdout + res_blg_w.stderr)
        self.assertIn("no citations or empty bibliography", res_blg_w.stdout)

        self.write("wkdrs/builds/main.blg", "There was 1 error message\n")
        res_blg_e = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(res_blg_e.returncode, 1, res_blg_e.stdout + res_blg_e.stderr)
        self.assertIn("bibliography log wkdrs/builds/main.blg reports error(s)", res_blg_e.stdout)
        (self.paper / "wkdrs/builds/main.blg").unlink()

        # 4. Verbatim-safe \todo + prose review under LC_ALL=C skipping verbatim/quote/math/tabular
        self.write(
            "manus/secs/01_intro.tex",
            "\\begin{verbatim}\n\\todo{ignore in verbatim}\nI hope this helps.\n\\end{verbatim}\n"
            "\\begin{quote}\nI hope this helps.\n\\end{quote}\n"
            "\\begin{align}\nI hope this helps.\n\\end{align}\n"
            "Ignore \\verb|\\todo{inline verb}| and \\\\todo{linebreak}.\n"
            "See \\url{https://example.org/a%20b} and \\todo[inline]{real one}.\n\n"
            "希望这对您有帮助。\n",
        )
        os.utime(self.paper / "manus/secs/01_intro.tex", (old, old))
        env_c = self.env.copy()
        env_c["LC_ALL"] = "C"
        res_c = subprocess.run(
            ["bash", "execs/scpts/lint.sh", "--no-build"],
            cwd=self.paper, env=env_c, text=True, capture_output=True, timeout=60,
        )
        self.assertEqual(res_c.returncode, 1, res_c.stdout + res_c.stderr)
        self.assertIn("FAIL: 1 todo marker(s)", res_c.stdout)
        self.assertIn("manus/secs/01_intro.tex:12:", res_c.stdout)
        self.assertIn("manus/secs/01_intro.tex:14: prose review (chatbot-residue)", res_c.stdout)
        for skipped_ln in (3, 6, 9):
            self.assertNotIn(f"manus/secs/01_intro.tex:{skipped_ln}: prose review", res_c.stdout)


class InputsTests(Fixture):
    def test_inputs_helpers_and_todo_awk(self):
        self.copy("execs/scpts/inputs.sh")
        self.write(
            "u.env",
            '\ufeff# header\nexport RESEARCH_HOME=  "../proj"  # comment\n'
            'QUOTED="a # b" # tail\nURL=https://example.org/p#sec # note\n'
            'ANON=true  # inline\n',
        )
        self.write(
            "u_story.md",
            "---\ncycle: cvpr_2027 # active\n---\n\nBody text:\ncycle: fake_2099\n",
        )
        self.write(
            "u_todos.tex",
            "Line break \\\\todo{not}\n"
            "Real \\todo{one} and \\todo[inline]{two} and \\todo[opt={a [b] c}]{three}\n"
            "See \\url{https://example.com/a%20b} and \\todo{four}\n"
            "\\begin{verbatim}\n\\todo{in verbatim}\n\\end{verbatim}\n"
            "\\begin{lstlisting}\n\\todo{in lstlisting}\n\\end{lstlisting}\n"
            "\\begin{minted}{python}\n\\todo{in minted}\n\\end{minted}\n"
            "\\todo[inline]%\n{five}\n",
        )
        script = (
            'source execs/scpts/inputs.sh\n'
            '[[ "$(stage_env_value RESEARCH_HOME u.env)" == "../proj" ]] || exit 11\n'
            '[[ "$(stage_env_value QUOTED u.env)" == "a # b" ]] || exit 12\n'
            '[[ "$(stage_env_value URL u.env)" == "https://example.org/p#sec" ]] || exit 13\n'
            '[[ "$(stage_env_value ANON u.env 1)" == "true  # inline" ]] || exit 14\n'
            '[[ "$(stage_yml_value u_story.md cycle C)" == "cvpr_2027" ]] || exit 15\n'
            '[[ "$(LC_ALL=C awk "${STAGE_TEX_AWK}${STAGE_TODO_AWK}" u_todos.tex)" == "5" ]] || exit 16\n'
            'hits="$(LC_ALL=C awk "${STAGE_TEX_AWK}${STAGE_TODO_HITS_AWK}" u_todos.tex)"\n'
            '[[ "$(printf "%s\\n" "${hits}" | wc -l | tr -d " ")" == "5" ]] || exit 17\n'
            'printf "%s\\n" "${hits}" | grep -qF "u_todos.tex:13:" || exit 18\n'
        )
        res = self.run_cmd("bash", "-euo", "pipefail", "-c", script)
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)

    def test_fdb_absent_bib_ignored_until_created_while_present_bib_deletion_stales(self):
        self.copy("execs/scpts/inputs.sh")
        self.write("manus/main.tex", "\\documentclass{article}\n\\begin{document}Hi\\end{document}\n")
        self.write("wkdrs/builds/main.pdf", "%PDF-1.4\n")
        self.write(
            "wkdrs/builds/main.fls",
            f"PWD {self.paper / 'manus'}\nINPUT main.tex\nOUTPUT ../wkdrs/builds/main.pdf\n",
        )
        self.write(
            "wkdrs/builds/main.fdb_latexmk",
            '["bibtex main"] 0 "main.aux" "main.bbl" "main" 0 0\n'
            '  "bibs/reference.bib" 0 -1 0 ""\n',
        )
        now = time.time()
        os.utime(self.paper / "manus/main.tex", (now - 10, now - 10))
        os.utime(self.paper / "wkdrs/builds/main.pdf", (now, now))
        check_state = (
            'source execs/scpts/inputs.sh\n'
            'stage_collect_inputs manus/main.tex wkdrs/builds/main.fls\n'
            'stage_build_freshness wkdrs/builds/main.pdf\n'
            'printf "%s\\n" "${STAGE_BUILD_STATE}"\n'
        )
        # Still absent -> current
        res1 = self.run_cmd("bash", "-euo", "pipefail", "-c", check_state)
        self.assertEqual(res1.returncode, 0, res1.stderr)
        self.assertEqual(res1.stdout.strip(), "current")

        # Newly created after build -> stale
        self.write("manus/bibs/reference.bib", "@misc{a, title={A}}\n")
        os.utime(self.paper / "manus/bibs/reference.bib", (now + 10, now + 10))
        res2 = self.run_cmd("bash", "-euo", "pipefail", "-c", check_state)
        self.assertEqual(res2.returncode, 0, res2.stderr)
        self.assertEqual(res2.stdout.strip(), "stale")

        # Present at build time (size >= 0), then deleted -> stale
        self.write(
            "wkdrs/builds/main.fdb_latexmk",
            '["bibtex main"] 0 "main.aux" "main.bbl" "main" 0 0\n'
            '  "bibs/reference.bib" 1700000000 20 deadbeef ""\n',
        )
        (self.paper / "manus/bibs/reference.bib").unlink()
        res3 = self.run_cmd("bash", "-euo", "pipefail", "-c", check_state)
        self.assertEqual(res3.returncode, 0, res3.stderr)
        self.assertEqual(res3.stdout.strip(), "stale")


class RefsAndRekeyTests(Fixture):
    def setUp(self):
        super().setUp()
        self.copy("execs/scpts/inputs.sh")
        self.copy(".agents/scripts/refs.sh")
        self.copy(".agents/scripts/rekey.sh")

    def test_rekey_dry_run_swap_cascade_and_single_asset(self):
        self.write(
            "manus/main.tex",
            "\\documentclass{stys/stage}\n\\graphicspath{{figs/srcs/}}\n\\begin{document}\n"
            "\\input{secs/01_intro}\n\\input{secs/02_method}\n\\input{secs/03_eval}\n"
            "\\input{secs/10_appx}\n\\end{document}\n",
        )
        self.write("manus/secs/01_intro.tex", "\\section{Intro}\n")
        self.write("manus/secs/02_method.tex", "\\section{Method}\n\\input{figs/02_arch}\n\\input{tabs/02_params}\n")
        self.write("manus/secs/03_eval.tex", "\\section{Eval}\n\\input{figs/03_curve}\n\\input{tabs/03_scores}\n")
        self.write("manus/secs/10_appx.tex", "\\section{Appx}\n")
        self.write("manus/figs/02_arch.tex", "\\includegraphics{02_arch}\n\\includegraphics{figs/srcs/02_arch/layer.pdf}\n")
        self.write("manus/figs/srcs/02_arch.pdf", "arch pdf")
        self.write("manus/figs/srcs/02_arch.sources.md", "sources")
        self.write("manus/figs/srcs/02_arch/layer.pdf", "layer pdf")
        self.write("manus/figs/03_curve.tex", "\\includegraphics{figs/srcs/03_curve.pdf}\n")
        self.write("manus/figs/srcs/03_curve.pdf", "curve pdf")
        self.write("manus/tabs/02_params.tex", "params\n")
        self.write("manus/tabs/03_scores.tex", "scores\n")
        self.write(
            "notes/outline.md",
            "## Sections\n| # | File | Title | Status |\n| --- | --- | --- | --- |\n"
            "| 02 | 02_method.tex | Method | drafted |\n| 03 | 03_eval.tex | Eval | drafted |\n\n"
            "### 02_method\nUses `manus/figs/02_arch.tex` and `manus/tabs/02_params.tex`.\n\n"
            "### 03_eval\nUses `manus/figs/03_curve.tex` and `manus/tabs/03_scores.tex`.\n",
        )
        self.write("notes/claims.md", "| C1 | `manus/secs/02_method.tex` | drafted |\n| C2 | `03_eval.tex` | drafted |\n")
        self.write("notes/adopt.md", "Original `manus/secs/02_method.tex`.\n")
        self.write("notes/refs/refs_index.md", "| Citekey | Used in sections |\n| --- | --- |\n| k1 | manus/secs/02_method.tex |\n")
        self.write("tasks/cvpr_promises.md", "- [ ] Update `manus/secs/02_method.tex`\n- [x] Done `manus/secs/02_method.tex`\n")
        self.write("tasks/adopt.md", "- [ ] Historical `manus/secs/02_method.tex`\n")
        self.write("cycls/cvpr_2027/venue.yml", "venue: CVPR\nstatus: active\n")
        self.write("cycls/cvpr_2027/response/RESPONSE_2026-09-01.md", "Updated `manus/secs/02_method.tex`.\n")
        self.write("cycls/iclr_2026/venue.yml", "venue: ICLR\nstatus: completed\n")
        self.write("cycls/iclr_2026/response/RESPONSE_2026-01-01.md", "Frozen `manus/secs/02_method.tex`.\n")

        self.git("init", "-q", cwd=self.paper)
        self.git("add", "-A", cwd=self.paper)
        self.git("commit", "-qm", "init", cwd=self.paper)

        # --dry-run must not mutate anything
        dry = self.run_cmd("bash", ".agents/scripts/rekey.sh", "--dry-run", "map", "02=03", "03=02")
        self.assertEqual(dry.returncode, 0, dry.stdout + dry.stderr)
        self.assertIn("Dry run", dry.stdout)
        self.assertEqual(self.git("status", "--porcelain", cwd=self.paper), "")

        # Overlapping swap 02=03 03=02
        swap = self.run_cmd("bash", ".agents/scripts/rekey.sh", "map", "02=03", "03=02")
        self.assertEqual(swap.returncode, 0, swap.stdout + swap.stderr)
        self.assertIn("refs.sh --sync-index", swap.stdout)
        self.assertTrue((self.paper / "manus/secs/03_method.tex").is_file())
        self.assertTrue((self.paper / "manus/secs/02_eval.tex").is_file())
        self.assertTrue((self.paper / "manus/figs/03_arch.tex").is_file())
        self.assertTrue((self.paper / "manus/figs/srcs/03_arch.sources.md").is_file())
        self.assertTrue((self.paper / "manus/figs/srcs/03_arch/layer.pdf").is_file())
        self.assertFalse((self.paper / "manus/secs/02_method.tex").exists())
        self.assertIn("\\input{secs/03_method}", (self.paper / "manus/main.tex").read_text())
        self.assertIn("\\input{secs/02_eval}", (self.paper / "manus/main.tex").read_text())
        self.assertIn("\\includegraphics{03_arch}", (self.paper / "manus/figs/03_arch.tex").read_text())
        self.assertIn("\\includegraphics{figs/srcs/03_arch/layer.pdf}", (self.paper / "manus/figs/03_arch.tex").read_text())
        outline = (self.paper / "notes/outline.md").read_text()
        self.assertIn("| 03 | 03_method.tex | Method | drafted |", outline)
        self.assertIn("| 02 | 02_eval.tex | Eval | drafted |", outline)
        self.assertIn("### 03_method", outline)
        self.assertIn("### 02_eval", outline)
        claims = (self.paper / "notes/claims.md").read_text()
        self.assertIn("`manus/secs/03_method.tex`", claims)
        self.assertIn("`02_eval.tex`", claims)
        # Protected historical files & ticked lines stay untouched
        self.assertIn("02_method.tex", (self.paper / "notes/adopt.md").read_text())
        self.assertIn("02_method.tex", (self.paper / "tasks/adopt.md").read_text())
        self.assertIn("- [ ] Update `manus/secs/03_method.tex`", (self.paper / "tasks/cvpr_promises.md").read_text())
        self.assertIn("- [x] Done `manus/secs/02_method.tex`", (self.paper / "tasks/cvpr_promises.md").read_text())
        self.assertIn("03_method.tex", (self.paper / "cycls/cvpr_2027/response/RESPONSE_2026-09-01.md").read_text())
        self.assertIn("02_method.tex", (self.paper / "cycls/iclr_2026/response/RESPONSE_2026-01-01.md").read_text())

        # Single figure move renames figs/srcs companions too
        mv_fig = self.run_cmd("bash", ".agents/scripts/rekey.sh", "move", "manus/figs/03_arch.tex", "manus/figs/03_pipeline.tex")
        self.assertEqual(mv_fig.returncode, 0, mv_fig.stdout + mv_fig.stderr)
        self.assertTrue((self.paper / "manus/figs/03_pipeline.tex").is_file())
        self.assertTrue((self.paper / "manus/figs/srcs/03_pipeline.sources.md").is_file())
        self.assertTrue((self.paper / "manus/figs/srcs/03_pipeline/layer.pdf").is_file())
        self.assertIn("\\input{figs/03_pipeline}", (self.paper / "manus/secs/03_method.tex").read_text())

    def test_refs_scan_sync_index_and_rename(self):
        self.write("manus/main.tex", "\\documentclass{stys/stage}\n\\begin{document}\n\\input{secs/01_intro}\n\\input{secs/02_method}\n\\end{document}\n")
        self.write(
            "manus/secs/01_intro.tex",
            "See \\cite{wang2024}, \\citep[p.~2]{wang2024b,missing2026}, \\citetext{notkey}, and \\url{https://a/b%20c} \\cite{dup2024a}.\n"
            "% \\cite{commented2026}\nIgnore \\verb|\\cite{verb2026}|.\n"
            "\\begin{verbatim}\n\\cite{inverb2026}\n\\end{verbatim}\n",
        )
        self.write("manus/secs/02_method.tex", "Build on \\citet{wang2024} and \\cite{dup2024b}.\n")
        self.write(
            "manus/bibs/reference.bib",
            "@article{wang2024, title={A}, doi={10.1000/primary}}\n"
            "@article{wang2024b, title={B}, doi={10.1000/followup}}\n"
            "@article{dup2024a, title={C}, doi={https://doi.org/10.1000/SHARED}}\n"
            "@article{dup2024b, title={D}, doi={10.1000/shared}}\n"
            "@article{unused2023, title={U}}\n",
        )
        self.write(
            "notes/refs/refs_index.md",
            "---\nupdated: 2026-09-01\n---\n"
            "## 2. Papers with notes\n"
            "| Citekey | Note | Used in sections |\n| --- | --- | --- |\n"
            "| `wang2024`† | [WANG.md](WANG.md) | 01 |\n"
            "| `wang2024b` | [wang2024b.md](wang2024b.md) | |\n"
            "| `dup2024a` | — | 01 |\n"
            "| `dup2024b` | — | 02 |\n",
        )
        self.write("notes/refs/WANG.md", "---\nbibkey: wang2024\n---\n# WANG\n")
        self.write("notes/refs/wang2024b.md", "# wang2024b\n- Bibkey: wang2024b\n")
        self.write("tasks/cites_followups.md", "- [ ] Check wang2024 vs wang2024b\n- [x] Closed wang2024\n")
        self.write("wkdrs/builds/main.fls", f"PWD {self.paper}/manus\nINPUT main.tex\nINPUT secs/01_intro.tex\nINPUT secs/02_method.tex\n")

        scan = self.run_cmd("bash", ".agents/scripts/refs.sh", "--scan")
        self.assertEqual(scan.returncode, 0, scan.stdout + scan.stderr)
        self.assertIn("cited_keys: 5", scan.stdout)
        self.assertIn("missing_from_bib: missing2026", scan.stdout)
        self.assertIn("unused_in_manus: unused2023", scan.stdout)
        self.assertIn("duplicate_dois: 10.1000/shared (dup2024a, dup2024b)", scan.stdout)
        self.assertIn("missing_reading_notes: dup2024a, dup2024b, missing2026", scan.stdout)
        self.assertNotIn("wang2024,", scan.stdout)
        for ign in ("commented2026", "verb2026", "inverb2026", "notkey"):
            self.assertNotIn(ign, scan.stdout)

        sync = self.run_cmd("bash", ".agents/scripts/refs.sh", "--sync-index")
        self.assertEqual(sync.returncode, 0, sync.stdout + sync.stderr)
        idx_txt = (self.paper / "notes/refs/refs_index.md").read_text()
        self.assertIn("| `wang2024`† | [WANG.md](WANG.md) | manus/secs/01_intro.tex, manus/secs/02_method.tex |", idx_txt)
        scan2 = self.run_cmd("bash", ".agents/scripts/refs.sh", "--scan")
        self.assertIn("used_in_sections_drift: 0", scan2.stdout)

        # Collision refused
        col = self.run_cmd("bash", ".agents/scripts/refs.sh", "--rename", "wang2024", "wang2024b")
        self.assertEqual(col.returncode, 1, col.stdout + col.stderr)

        # Boundary-safe rename updates tex, bib, refs_index (keeping †), WANG.md bibkey, and open task lines
        ren = self.run_cmd("bash", ".agents/scripts/refs.sh", "--rename", "wang2024", "smith2024")
        self.assertEqual(ren.returncode, 0, ren.stdout + ren.stderr)
        self.assertIn("\\cite{smith2024}", (self.paper / "manus/secs/01_intro.tex").read_text())
        self.assertIn("wang2024b", (self.paper / "manus/secs/01_intro.tex").read_text())
        self.assertIn("@article{smith2024,", (self.paper / "manus/bibs/reference.bib").read_text())
        self.assertIn("`smith2024`†", (self.paper / "notes/refs/refs_index.md").read_text())
        self.assertIn("bibkey: smith2024", (self.paper / "notes/refs/WANG.md").read_text())
        tasks_txt = (self.paper / "tasks/cites_followups.md").read_text()
        self.assertIn("- [ ] Check smith2024 vs wang2024b", tasks_txt)
        self.assertIn("- [x] Closed wang2024", tasks_txt)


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
        self.assertNotIn("main-zh.tex", raw)
        self.assertFalse(data["[latex]"]["editor.formatOnSave"])
        self.assertNotIn("**/.*/**", data["files.exclude"])
        self.assertEqual(data["latex-workshop.latex.outDir"], "%WORKSPACE_FOLDER%/wkdrs/builds")
        ext_args = data["latex-workshop.latex.external.build.args"]
        self.assertIn("%WORKSPACE_FOLDER%/execs/run.sh", ext_args)
        self.assertIn("--outdir", ext_args)
        self.assertIn("%OUTDIR%", ext_args)
        self.assertIn("-recorder", data["latex-workshop.latex.magic.args"])
        self.assertIn("**/manus/main.tex", data["latex-workshop.latex.search.rootFiles.include"])
        self.assertIn("**/cycls/**", data["latex-workshop.latex.search.rootFiles.exclude"])
        self.assertIn("**/wkdrs/**", data["latex-workshop.latex.search.rootFiles.exclude"])
        indent_args = data["latex-workshop.formatting.latexindent.args"]
        self.assertNotIn("-m", indent_args)
        self.assertFalse(any(a.startswith("-l") for a in indent_args))
        for tool in data["latex-workshop.latex.tools"]:
            self.assertIn("-recorder", tool["args"])
            self.assertIn("stys//", tool["env"]["TEXINPUTS"])
            self.assertIn("stys//", tool["env"]["BSTINPUTS"])

    def test_gitignore_cursorignore_editorconfig_and_latexmkrc(self):
        gi = (ROOT / ".gitignore").read_text(encoding="utf-8").splitlines()
        for pat in ("*.xdv", "*.synctex(busy)", "*.bcf", "*.run.xml", "!/mates/**", ".build/", ".env.*", "!.env.example", ".claude/settings.local.json", ".pi/npm/", ".pi/git/", ".pi/sessions/"):
            self.assertIn(pat, gi)
        ci = (ROOT / ".cursorignore").read_text(encoding="utf-8").splitlines()
        for pat in ("!/mates/**", ".build/", ".env.*", "!.env.example", ".claude/settings.local.json", ".pi/npm/", ".pi/git/", ".pi/sessions/"):
            self.assertIn(pat, ci)
        ec = (ROOT / ".editorconfig").read_text(encoding="utf-8")
        self.assertIn("[manus/figs/srcs/**]", ec)
        self.assertIn("insert_final_newline = unset", ec)
        self.assertNotIn("insert_final_newline = false", ec)
        rc = (ROOT / "latexmkrc").read_text(encoding="utf-8")
        self.assertIn("defined &set_tex_cmds", rc)


@unittest.skipUnless(shutil.which("latexmk"), "latexmk unavailable; build CI runs this fixture")
class BuildTests(Fixture):
    def test_editor_build_retains_inputs_for_read_only_lint(self):
        shutil.copytree(ROOT / "manus", self.paper / "manus")
        for rel in ("execs/run.sh", "execs/scpts/inputs.sh", "execs/scpts/lint.sh", "execs/scpts/fmt.sh", "latexmkrc", ".latexindent.yaml"):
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
        for rel in ("execs/run.sh", "execs/scpts/inputs.sh", "latexmkrc"):
            self.copy(rel)
        self.write(".env", "LATEX_ENGINE=pdflatex\nANON=false\n")
        built = self.run_cmd("bash", "../execs/run.sh", cwd=self.paper / "manus")
        self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
        self.assertTrue((self.paper / "wkdrs/builds/main.pdf").is_file())
        self.assertTrue((self.paper / "wkdrs/builds/main.synctex.gz").is_file())

    def test_run_sh_preserves_texinputs_trailing_colon_and_xelatex_lualatex_clean(self):
        shutil.copytree(ROOT / "manus", self.paper / "manus")
        for rel in ("execs/run.sh", "execs/scpts/inputs.sh", "latexmkrc"):
            self.copy(rel)
        # Caller TEXINPUTS / BSTINPUTS without trailing colon must not drop TeX Live defaults
        env_custom = self.env.copy()
        env_custom["TEXINPUTS"] = str(self.base / "custom-tex")
        env_custom["BSTINPUTS"] = str(self.base / "custom-bst")
        env_custom["LATEX_ENGINE"] = "pdflatex"
        built = subprocess.run(["bash", "execs/run.sh"], cwd=self.paper, env=env_custom, text=True, capture_output=True, timeout=60)
        self.assertEqual(built.returncode, 0, built.stdout + built.stderr)

        for engine in ("xelatex", "lualatex"):
            if not shutil.which(engine):
                continue
            with self.subTest(engine=engine):
                env_eng = self.env.copy()
                env_eng["LATEX_ENGINE"] = engine
                res = subprocess.run(["bash", "execs/run.sh", "-gg"], cwd=self.paper, env=env_eng, text=True, capture_output=True, timeout=120)
                self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
                log_text = (self.paper / "wkdrs/builds/main.log").read_text(encoding="utf-8", errors="replace")
                self.assertNotIn("TU/phv", log_text)

    def test_real_build_clearpage_refs_and_appx_page_limit(self):
        shutil.copytree(ROOT / "manus/stys", self.paper / "manus/stys")
        for rel in ("execs/run.sh", "execs/scpts/inputs.sh", "execs/scpts/lint.sh", "execs/scpts/fmt.sh", "latexmkrc", ".latexindent.yaml"):
            self.copy(rel)
        self.write(".env", "LATEX_ENGINE=pdflatex\nANON=false\n")
        self.write("notes/story.md", "---\ncycle: conf_2027\n---\n")
        self.write("cycls/conf_2027/venue.yml", "page_limit_main: 1\nreferences_in_limit: false\nconfirmed: 2026-08-01\n")

        # 1 page of content + \clearpage + References on page 2 -> 1 content page <= limit 1
        self.write(
            "manus/main.tex",
            "\\documentclass[twocolumn]{stys/stage}\n"
            "\\usepackage{stys/stage}\n"
            "\\title{Boundary Test}\n"
            "\\author{Anonymous Authors}\n"
            "\\begin{document}\n"
            "\\maketitle\n"
            "\\section{Introduction}\n"
            "Main body text on page one.\n"
            "\\clearpage\n"
            "\\begin{thebibliography}{1}\n"
            "\\bibitem{a} Author. Paper. 2026.\n"
            "\\end{thebibliography}\n"
            "\\end{document}\n",
        )
        built = self.run_cmd("bash", "execs/run.sh", "-gg")
        self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
        checked = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(checked.returncode, 0, checked.stdout + checked.stderr)
        self.assertIn("1 content pages", checked.stdout)

        # Appendix before references -> 1 content page <= limit 1
        self.write(
            "manus/main.tex",
            "\\documentclass[twocolumn]{stys/stage}\n"
            "\\usepackage{stys/stage}\n"
            "\\title{Appendix Boundary Test}\n"
            "\\author{Anonymous Authors}\n"
            "\\begin{document}\n"
            "\\maketitle\n"
            "\\section{Introduction}\n"
            "Main body text on page one.\n"
            "\\beginappendix\n"
            "\\section{Details}\n"
            "Appendix text.\n"
            "\\begin{thebibliography}{1}\n"
            "\\bibitem{a} Author. Paper. 2026.\n"
            "\\end{thebibliography}\n"
            "\\end{document}\n",
        )
        built2 = self.run_cmd("bash", "execs/run.sh", "-gg")
        self.assertEqual(built2.returncode, 0, built2.stdout + built2.stderr)
        checked2 = self.run_cmd("bash", "execs/scpts/lint.sh", "--no-build")
        self.assertEqual(checked2.returncode, 0, checked2.stdout + checked2.stderr)
        self.assertIn("1 content pages (before the appendix on page 2", checked2.stdout)

    def test_run_sh_engine_flags_magic_comment_clean_and_stage_bst(self):
        shutil.copytree(ROOT / "manus/stys", self.paper / "manus/stys")
        for rel in ("execs/run.sh", "execs/scpts/inputs.sh", "latexmkrc"):
            self.copy(rel)
        # Info passthrough
        info = self.run_cmd("bash", "execs/run.sh", "-v")
        self.assertEqual(info.returncode, 0, info.stdout + info.stderr)
        self.assertIn("Latexmk", info.stdout)

        # External entry with % !TeX program magic comment auto-writes .build/.gitignore
        self.write(".env", "LATEX_ENGINE=xelatex\n")
        self.write(
            "ext/deck.tex",
            "% !TeX program = pdflatex\n"
            "\\documentclass{article}\n\\begin{document}\nHello.\n\\end{document}\n",
        )
        built_ext = self.run_cmd("bash", "execs/run.sh", "--main=ext/deck.tex")
        self.assertEqual(built_ext.returncode, 0, built_ext.stdout + built_ext.stderr)
        self.assertIn("engine: pdflatex;", built_ext.stdout)
        self.assertTrue((self.paper / "ext/.build/deck.pdf").is_file())
        self.assertTrue((self.paper / "ext/.build/deck.fls").is_file())
        self.assertEqual((self.paper / "ext/.build/.gitignore").read_text(encoding="utf-8"), "*\n")

        # Clean removes .failed marker
        (self.paper / "ext/.build/deck.failed").write_text("failed\n")
        cleaned = self.run_cmd("bash", "execs/run.sh", "--main=ext/deck.tex", "-C")
        self.assertEqual(cleaned.returncode, 0, cleaned.stdout + cleaned.stderr)
        self.assertFalse((self.paper / "ext/.build/deck.failed").exists())

        # stage.bst: @misc URL retention when eprint empty, arXiv: dedup, article/unpublished eprint
        self.write(
            "manus/bibs/reference.bib",
            "@misc{webtool, author={Ada}, title={Tool}, year={2026}, url={https://example.org/tool}}\n"
            "@misc{preprint, author={Bob}, title={Pre}, year={2026}, eprint={arXiv:2601.12345}, archiveprefix={arXiv}, primaryclass={cs.CV}, url={https://arxiv.org/abs/2601.12345}}\n"
            "@article{artep, author={Cat}, title={Art}, journal={JMLR}, year={2026}, eprint={2602.00001}, archiveprefix={arXiv}}\n"
            "@unpublished{unpub, author={Dan}, title={Draft}, note={Working paper}, year={2026}, eprint={hal-01234}, archiveprefix={HAL}}\n",
        )
        self.write(
            "manus/main.tex",
            "\\documentclass[twocolumn]{stys/stage}\n\\usepackage{stys/stage}\n"
            "\\title{BST Test}\n\\author{Anonymous Authors}\n\\begin{document}\n\\maketitle\n"
            "Refs: \\citep{webtool,preprint,artep,unpub}.\n"
            "\\bibliographystyle{stage}\n\\bibliography{bibs/reference}\n\\end{document}\n",
        )
        built_bst = self.run_cmd("bash", "execs/run.sh", "--engine=pdflatex", "-gg")
        self.assertEqual(built_bst.returncode, 0, built_bst.stdout + built_bst.stderr)
        bbl = (self.paper / "wkdrs/builds/main.bbl").read_text(encoding="utf-8")
        self.assertIn("URL \\url{https://example.org/tool}", bbl)
        self.assertIn("arXiv preprint arXiv:2601.12345 [cs.CV]", bbl)
        self.assertNotIn("arXiv:arXiv:", bbl)
        self.assertNotIn("https://arxiv.org/abs/2601.12345", bbl)
        self.assertIn("arXiv:2602.00001", bbl)
        self.assertIn("HAL:hal-01234", bbl)


if __name__ == "__main__":
    unittest.main(verbosity=2)
