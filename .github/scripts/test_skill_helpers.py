#!/usr/bin/env python3
"""Comprehensive stdlib unittest suite for STAGE Batch 4 deterministic skill helpers."""

import datetime
import hashlib
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
CITE_CHECK = ROOT / ".agents/skills/stage-cite-auditor/scripts/cite_check.py"
CONSERVATION = ROOT / ".agents/skills/stage-copy-editor/scripts/check_conservation.py"
STYLE_METRICS = ROOT / ".agents/skills/stage-copy-editor/scripts/style_metrics.py"
AUDIT_FIGS = ROOT / ".agents/skills/stage-figs-designer/scripts/audit_figs.py"
POSTER_CHECK = ROOT / ".agents/skills/stage-pstr-builder/scripts/poster_check.py"
PREFLIGHT = ROOT / ".agents/skills/stage-subm-packer/scripts/preflight.py"


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


class HelperFixture(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="stage-helpers-")
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.paper = self.base / "paper"
        self.paper.mkdir()
        (self.paper / "manus").mkdir()
        self.env = os.environ.copy()
        for key in ("RESEARCH_HOME", "STAGE_REPOSITORY", "STAGE_HARNESSES", "LATEX_ENGINE", "ANON", "TEXINPUTS", "BSTINPUTS"):
            self.env.pop(key, None)
        self.env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")

    def write(self, rel, text):
        path = self.paper / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        return path

    def write_bytes(self, rel, data):
        path = self.paper / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return path

    def run_py(self, script, *args, cwd=None, env=None):
        return subprocess.run(
            [sys.executable, str(script), *args],
            cwd=cwd or self.paper,
            env=env or self.env,
            text=True,
            capture_output=True,
            timeout=120,
        )

    def git(self, *args, cwd=None):
        res = subprocess.run(
            [
                "git",
                "-c", "core.hooksPath=" + os.devnull,
                "-c", "user.name=STAGE Test",
                "-c", "user.email=test@example.invalid",
                *args,
            ],
            cwd=cwd or self.paper,
            env=self.env,
            text=True,
            capture_output=True,
            timeout=30,
            check=True,
        )
        return res.stdout.strip()

    def make_stub_bin(self, name, body):
        bindir = self.base / "stubbin"
        bindir.mkdir(exist_ok=True)
        stub = bindir / name
        stub.write_text("#!/usr/bin/env bash\n" + body, encoding="utf-8")
        os.chmod(stub, os.stat(stub).st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
        return bindir


class CiteCheckTests(HelperFixture):
    def _seed_clean_repo(self):
        self.write("manus/main.tex", "\\documentclass{stys/stage}\n\\input{secs/01_intro}\n\\input{secs/02_related}\n")
        self.write(
            "manus/secs/01_intro.tex",
            "% \\cite{commented_ghost}\n"
            "Vision encoders \\citep[see][p.~3]{2021_CLIP_Radford, 2023_SAM_Kirillov} work well.\n"
            "Line break \\\\cite{not_a_citation} stays literal, while 50\\% \\citet*{2021_CLIP_Radford} is cited.\n"
            "\\nocite{2022_Mask_Cheng}\n"
            "\\nocite{*}\n"
            "\\input{tabs/01_compare}\n",
        )
        self.write(
            "manus/secs/02_related.tex",
            "Multiline citation \\citealt{\n  2023_SAM_Kirillov,\n  2024_Imported_Doe\n} builds on masks.\n",
        )
        self.write(
            "manus/tabs/01_compare.tex",
            "\\begin{table}\\caption{Compared with \\citeauthor{2021_CLIP_Radford}.}\\label{tab:cmp}\\end{table}\n",
        )
        self.write("manus/stys/stage.sty", "% \\cite{should_never_scan}\n\\newcommand{\\foo}{\\cite{sty_ghost}}\n")
        self.write(
            "manus/bibs/reference.bib",
            "@string{icml = {ICML}}\n"
            "@preamble{\"ok\"}\n"
            "@comment{ignored entry}\n"
            "@inproceedings{2021_CLIP_Radford,\n"
            "  author = {Alec Radford},\n"
            "  title = {Learning Transferable Visual Models},\n"
            "  booktitle = icml,\n"
            "  year = {2021},\n"
            "  doi = {10.1000/clip}\n"
            "}\n"
            "@inproceedings{2023_SAM_Kirillov,\n"
            "  author = {Alexander Kirillov},\n"
            "  title = {Segment Anything},\n"
            "  booktitle = {ICCV},\n"
            "  year = {2023},\n"
            "  doi = {10.1000/sam}\n"
            "}\n"
            "@article{2022_Mask_Cheng,\n"
            "  author = {Bowen Cheng},\n"
            "  title = {Mask2Former},\n"
            "  journal = {CVPR},\n"
            "  year = {2022}\n"
            "}\n"
            "@inproceedings{2024_Imported_Doe,\n"
            "  author = {Jane Doe},\n"
            "  title = {Imported Method},\n"
            "  booktitle = {NeurIPS},\n"
            "  year = {2024}\n"
            "}\n",
        )
        self.write(
            "notes/refs/refs_index.md",
            "---\nupdated: 2026-08-01\n---\n"
            "## 2. Papers with notes\n"
            "| Citekey | Note | Venue | Why | Depth | Score | Model |\n"
            "| --- | --- | --- | --- | --- | --- | --- |\n"
            "| `2021_CLIP_Radford` | [CLIP.md](CLIP.md) | ICML 2021 | baseline | — | 9.5 | m |\n",
        )
        self.write("notes/refs/CLIP.md", "---\ntitle: CLIP\nbibkey: 2021_CLIP_Radford\n---\n## Citable facts\n- Zero-shot.\n")
        # Resolved via fallback frontmatter scan (not in refs_index.md)
        self.write("notes/refs/SAM.md", "---\ntitle: SAM\nbibkey: 2023_SAM_Kirillov\n---\n## Citable facts\n- Prompts.\n")
        # Registered mates note
        imp_path = self.write(
            "mates/proj/metds/refs/Imported.md",
            "---\ntitle: Imported\nbibkey: 2024_Imported_Doe\ndepth: method-and-results\n---\n## Citable facts\n- Fact.\n",
        )
        imp_sha = sha256_bytes(imp_path.read_bytes())
        self.write(
            "mates/MANIFEST.md",
            f"# Manifest\n\n## proj/metds/refs/Imported.md\n- source-type: star\n- sha256: {imp_sha}\n",
        )

    def test_clean_scan_and_resolution_paths(self):
        self._seed_clean_repo()
        res = self.run_py(CITE_CHECK, "scan")
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertIn("2021_CLIP_Radford (note=notes/refs/CLIP.md | origin=notes/refs (refs_index) | depth=native)", res.stdout)
        self.assertIn("2023_SAM_Kirillov (note=notes/refs/SAM.md | origin=notes/refs (frontmatter) | depth=native)", res.stdout)
        self.assertIn("2024_Imported_Doe (note=mates/proj/metds/refs/Imported.md | origin=mates (MANIFEST-registered) | depth=method-and-results)", res.stdout)
        self.assertIn("4 cited key(s), 4 bib entry/entries, 0 undefined, 0 uncited", res.stdout)
        self.assertNotIn("commented_ghost", res.stdout)
        self.assertNotIn("### not_a_citation", res.stdout)
        self.assertNotIn("- not_a_citation", res.stdout)
        self.assertNotIn("sty_ghost", res.stdout)
        self.assertIn("\\nocite{*}", res.stdout)

    def test_multiline_comment_in_cite_paren_bib_and_ref_scoping(self):
        self.write("manus/secs/01_intro.tex", "See \\tabref{tab:res}.\n")
        self.write(
            "manus/tabs/01_res.tex",
            "\\begin{table}\\label{tab:res}\\caption{Uses \\citep[see\n"
            "  also][p.~2]{paren_key, % ignored_mid_cite\n"
            "  concat_key}.}\\end{table}\n",
        )
        self.write(
            "manus/bibs/reference.bib",
            "@string{cvpr = {CVPR}}\n"
            "@inproceedings(paren_key,\n"
            "  author = {Ada},\n"
            "  title = {Paren Delimited},\n"
            "  booktitle = cvpr # \" Workshop\",\n"
            "  year = 2025\n"
            ")\n"
            "@article{concat_key,\n"
            "  author = {Ben},\n"
            "  title = {Concat Title},\n"
            "  journal = {JMLR},\n"
            "  year = {2024}\n"
            "}\n",
        )
        self.write("notes/refs/Paren.md", "---\nbibkey: paren_key\n---\n")
        self.write("notes/refs/Concat.md", "---\nbibkey: concat_key\n---\n")
        res = self.run_py(CITE_CHECK, "scan", "--section", "manus/secs/01_intro.tex")
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertIn("### paren_key", res.stdout)
        self.assertIn("### concat_key", res.stdout)
        self.assertNotIn("ignored_mid_cite", res.stdout)

    def test_unclosed_bib_broken_index_and_unreadable_dir(self):
        self.write("manus/secs/01_intro.tex", "Ref \\cite{good_k}.\n")
        self.write("manus/bibs/reference.bib", "@article{good_k, author={A}, title={T}, journal={J}, year={2024}\n")
        self.write(
            "notes/refs/refs_index.md",
            "| Citekey | Note |\n|---|---|\n| `good_k` | [Missing.md](Missing.md) |\n",
        )
        res = self.run_py(CITE_CHECK, "scan")
        self.assertEqual(res.returncode, 2, res.stdout + res.stderr)
        self.assertIn("[parse-error]", res.stdout)
        self.assertIn("[broken-note-link]", res.stdout)

        if os.geteuid() != 0:
            locked = self.paper / "manus/secs/locked"
            locked.mkdir(parents=True)
            os.chmod(locked, 0)
            self.addCleanup(lambda: os.chmod(locked, 0o755))
            r_lock = self.run_py(CITE_CHECK, "snapshot")
            self.assertEqual(r_lock.returncode, 1, r_lock.stdout + r_lock.stderr)
            self.assertNotIn("Traceback", r_lock.stderr)

    def test_unregistered_mates_note_ignored_until_registered(self):
        self._seed_clean_repo()
        self.write("mates/MANIFEST.md", "# Manifest\n")
        res = self.run_py(CITE_CHECK, "scan")
        self.assertEqual(res.returncode, 2, res.stdout + res.stderr)
        self.assertIn("2024_Imported_Doe (note=MISSING | depth=none)", res.stdout)

    def test_shallow_depth_and_section_scope(self):
        self._seed_clean_repo()
        self.write(
            "notes/refs/SAM.md",
            "---\ntitle: SAM\nbibkey: 2023_SAM_Kirillov\ndepth: abstract-and-intro\n---\n",
        )
        self.write("manus/secs/01_intro.tex", "Undefined \\cite{missing_in_intro} here.\n\\cite{2021_CLIP_Radford}\n")
        # Scoping to 02_related still checks global undefined keys from 01_intro, while limiting sentences to 02_related.
        res = self.run_py(CITE_CHECK, "scan", "--section", "manus/secs/02_related.tex")
        self.assertEqual(res.returncode, 2, res.stdout + res.stderr)
        self.assertIn("- missing_in_intro: manus/secs/01_intro.tex:1", res.stdout)
        self.assertIn("depth=abstract-and-intro", res.stdout)
        self.assertNotIn("### 2021_CLIP_Radford", res.stdout)

    def test_bib_hygiene_defects(self):
        self.write("manus/secs/01_intro.tex", "See \\cite{dup_key, arx2025, undef_key}.\n")
        self.write(
            "manus/bibs/reference.bib",
            "% src: https://api.crossref.org/works/1?mailto=a@b.com\n"
            "@article{dup_key,\n"
            "  author = {Alice},\n"
            "  title = {Exact Same Title!},\n"
            "  year = {2024},\n"
            "  doi = {https://doi.org/10.1000/ABC}\n"
            "}\n"
            "@article{dup_key,\n"
            "  author = {Alice},\n"
            "  title = {Exact {Same} Title},\n"
            "  journal = {TPAMI},\n"
            "  year = {2024},\n"
            "  doi = {10.1000/abc}\n"
            "}\n"
            "@misc{arx2025,\n"
            "  author = {Bob},\n"
            "  title = {Preprint Paper},\n"
            "  year = {2025},\n"
            "  eprint = {2501.00001},\n"
            "  archivePrefix = {arXiv}\n"
            "}\n"
            "@inproceedings{uncited_entry,\n"
            "  author = {Carol},\n"
            "  title = {Unused Work},\n"
            "  booktitle = {CVPR},\n"
            "  year = {2023}\n"
            "}\n"
            "%% Needs manual check — 1 paper\n"
            "% \"Preprint Paper\" — overlaps active entry\n",
        )
        res = self.run_py(CITE_CHECK, "scan")
        self.assertEqual(res.returncode, 2, res.stdout + res.stderr)
        for marker in (
            "- undef_key:",
            "- uncited_entry",
            "[duplicate-key] dup_key",
            "[duplicate-title]",
            "[duplicate-doi]",
            "[missing-required-fields] dup_key",
            "[at-in-comment]",
            "[manual-check-overlap]",
            "- arx2025 (@misc",
        ):
            self.assertIn(marker, res.stdout)

    def test_snapshot_and_check_protocol_with_has_current_all(self):
        self._seed_clean_repo()
        snap = self.run_py(CITE_CHECK, "snapshot")
        self.assertEqual(snap.returncode, 0, snap.stdout + snap.stderr)
        digest_line = snap.stdout.strip()
        self.assertRegex(digest_line, r"^inputs_sha256: v1:[0-9a-f]{64}$")

        # Report with YAML inline # comments and trailing spaces/tabs on --- delimiters
        r_cur = self.write(
            "wkdrs/reports/CITES_2026-08-02.md",
            f"---  \nscope: all  # whole manuscript\n{digest_line}  # generated\n---\t \nOK\n",
        )
        r_stale = self.write(
            "wkdrs/reports/CITES_2026-08-01.md",
            "---\nscope: all\ninputs_sha256: v1:" + ("0" * 64) + "\n---\nOld\n",
        )
        r_legacy = self.write("wkdrs/reports/CITES_2026-07-01.md", "---\nscope: all\n---\nLegacy\n")

        # Single current report passes
        chk1 = self.run_py(CITE_CHECK, "check", str(r_cur))
        self.assertEqual(chk1.returncode, 0, chk1.stdout + chk1.stderr)

        # --has-current-all succeeds despite stale & legacy siblings
        chk_all = self.run_py(CITE_CHECK, "check", "--has-current-all")
        self.assertEqual(chk_all.returncode, 0, chk_all.stdout + chk_all.stderr)
        self.assertIn("has-current-all: yes", chk_all.stdout)

        # Partial scope alone fails --has-current-all with exit 2
        r_cur.write_text(f"---\nscope: 02_related\n{digest_line}\n---\n", encoding="utf-8")
        chk_partial = self.run_py(CITE_CHECK, "check", "--has-current-all")
        self.assertEqual(chk_partial.returncode, 2, chk_partial.stdout + chk_partial.stderr)
        self.assertIn("has-current-all: no", chk_partial.stdout)

        # Restoring scope: all and mutating registered mates ref with restored mtime invalidates it
        r_cur.write_text(f"---\nscope: all\n{digest_line}\n---\n", encoding="utf-8")
        r_stale.unlink()
        r_legacy.unlink()
        imp = self.paper / "mates/proj/metds/refs/Imported.md"
        st = imp.stat()
        imp.write_text("---\nbibkey: 2024_Imported_Doe\n---\nChanged!\n", encoding="utf-8")
        os.utime(imp, ns=(st.st_atime_ns, st.st_mtime_ns))
        chk_mut = self.run_py(CITE_CHECK, "check")
        self.assertEqual(chk_mut.returncode, 2, chk_mut.stdout + chk_mut.stderr)
        self.assertIn(": stale", chk_mut.stdout)

    def test_fifo_and_manifest_traversal_fail_fast(self):
        self._seed_clean_repo()
        bib = self.paper / "manus/bibs/reference.bib"
        bib.unlink()
        os.mkfifo(bib)
        res = self.run_py(CITE_CHECK, "scan")
        self.assertEqual(res.returncode, 1, res.stdout + res.stderr)
        bib.unlink()
        bib.write_text("", encoding="utf-8")
        self.write("mates/MANIFEST.md", "# Manifest\n\n## ../escape.md\n- sha256: deadbeef\n")
        snap = self.run_py(CITE_CHECK, "snapshot")
        self.assertEqual(snap.returncode, 1, snap.stdout + snap.stderr)


class CheckConservationTests(HelperFixture):
    def test_conserved_prose_edit_and_cite_form_swap(self):
        before = self.write(
            "manus/secs/01_intro.tex",
            "% src: mates/exp/res.md#tab1\n"
            "Our method achieves 54.6 mIoU (+1.3) at \\$5 cost with $x_i + 1$ as in \\citep{2021_CLIP_Radford}.\n"
            "See \\figref{fig:arch} and \\algref{alg:train}{ln:step} for details \\todo{add runtime}.\n"
            "\\begin{equation*}\n"
            "y = W x + b \\label{eq:lin}\n"
            "\\end{equation*}\n",
        )
        after = self.write(
            "manus/secs/01_intro_after.tex",
            "Details appear in \\figref{fig:arch} and \\algref{alg:train}{ln:step} \\todo{add runtime}.\n"
            "% src: mates/exp/res.md#tab1\n"
            "Following \\citet{2021_CLIP_Radford}, our approach reaches 54.6 mIoU (+1.3) for \\$5 using $x_i + 1$.\n"
            "\\begin{equation*}\n"
            "y = W x + b \\label{eq:lin}\n"
            "\\end{equation*}\n",
        )
        res = self.run_py(CONSERVATION, str(before), str(after))
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)

    def test_detects_each_protected_violation(self):
        base_tex = (
            "% src: mates/exp/res.md#tab1\n"
            "We reach 54.6 mIoU using $x + 1$ and \\[a = b\\] in \\citep{k1}, \\ref{sec:m}, \\algref{alg:a}{ln:1}.\n"
            "\\begin{align*} z &= 2 \\label{eq:z} \\end{align*}\n"
            "Pending \\todo{import delta}.\n"
        )
        cases = [
            ("numeric", base_tex.replace("54.6", "54.7"), "numeric tokens"),
            ("inline-math", base_tex.replace("$x + 1$", "$x + 2$"), "math spans"),
            ("bracket-math", base_tex.replace("\\[a = b\\]", "\\[a = c\\]"), "math spans"),
            ("align-math", base_tex.replace("z &= 2", "z &= 3"), "math spans"),
            ("cite-key", base_tex.replace("\\citep{k1}", "\\citep{k2}"), "citation/ref/label keys"),
            ("cite-page-opt", base_tex.replace("\\citep{k1}", "\\citep[p.~12]{k1}"), "numeric tokens"),
            ("ref-key", base_tex.replace("\\ref{sec:m}", "\\ref{sec:n}"), "citation/ref/label keys"),
            ("algref-line", base_tex.replace("\\algref{alg:a}{ln:1}", "\\algref{alg:a}{ln:2}"), "citation/ref/label keys"),
            ("label-key", base_tex.replace("\\label{eq:z}", "\\label{eq:w}"), "citation/ref/label keys"),
            ("src-comment", base_tex.replace("#tab1", "#tab2"), "% src: comment lines"),
            ("todo-arg", base_tex.replace("import delta", "import gain"), "\\todo{...} markers"),
        ]
        b = self.write("before.tex", base_tex)
        for name, mutated, expected in cases:
            with self.subTest(case=name):
                a = self.write(f"after_{name}.tex", mutated)
                res = self.run_py(CONSERVATION, str(b), str(a))
                self.assertEqual(res.returncode, 2, res.stdout + res.stderr)
                self.assertIn(expected, res.stdout)

    def test_float_non_caption_byte_identity(self):
        table_before = (
            "\\begin{table}[t]\n"
            "\\caption{Main results.\n"
            "% src: mates/exp/res.md#t1\n"
            "Our method gets 54.6 mIoU.}\n"
            "\\label{tab:main}\n"
            "\\begin{tabular}{lc}\n"
            "OVSeg & 53.3 \\\\ % src: mates/exp/res.md#t1\n"
            "Ours & 54.6 \\\\[2pt] % src: mates/exp/res.md#t1\n"
            "\\end{tabular}\n"
            "\\end{table}\n"
        )
        table_caption_edit = table_before.replace("Our method gets 54.6 mIoU.", "Our model attains 54.6 mIoU.")
        table_body_edit = table_before.replace("OVSeg & 53.3", "OV-Seg & 53.3")

        p_orig = self.write("manus/tabs/04_main.tex", table_before)
        p_ok = self.write("manus/tabs/04_main_ok.tex", table_caption_edit)
        p_bad = self.write("manus/tabs/04_main_bad.tex", table_body_edit)

        ok = self.run_py(CONSERVATION, str(p_orig), str(p_ok))
        self.assertEqual(ok.returncode, 0, ok.stdout + ok.stderr)

        bad = self.run_py(CONSERVATION, str(p_orig), str(p_bad))
        self.assertEqual(bad.returncode, 2, bad.stdout + bad.stderr)
        self.assertIn("non-\\caption lines are not byte-identical", bad.stdout)

    def test_git_mode(self):
        self.git("init", "-q")
        sec = self.write("manus/secs/01_intro.tex", "We achieve 54.6 mIoU \\citep{k1}.\n")
        tab = self.write("manus/tabs/04_main.tex", "\\begin{table}\\caption{Gain is 1.2.}\\label{tab:m}\nA & 1.2 \\\\\n\\end{table}\n")
        self.git("add", "--", "manus/secs/01_intro.tex", "manus/tabs/04_main.tex")
        self.git("commit", "-qm", "init")

        # Meaning-preserving edit passes --git
        sec.write_text("Our approach achieves 54.6 mIoU \\citet{k1}.\n", encoding="utf-8")
        ok = self.run_py(CONSERVATION, "--git")
        self.assertEqual(ok.returncode, 0, ok.stdout + ok.stderr)

        # Non-caption edit in table fails --git
        tab.write_text("\\begin{table}\\caption{Gain is 1.2.}\\label{tab:m}\nB & 1.2 \\\\\n\\end{table}\n", encoding="utf-8")
        bad = self.run_py(CONSERVATION, "--git")
        self.assertEqual(bad.returncode, 2, bad.stdout + bad.stderr)
        self.assertIn("manus/tabs/04_main.tex", bad.stdout)

    def test_duplicate_number_deletion_and_fig_caption(self):
        b = self.write("b.tex", "Scores are 54.6 and 54.6 on ResNet-50 across 10--20 runs.\n")
        a_drop = self.write("a_drop.tex", "Score is 54.6 on ResNet-50 across 10--20 runs.\n")
        r1 = self.run_py(CONSERVATION, str(b), str(a_drop))
        self.assertEqual(r1.returncode, 2, r1.stdout + r1.stderr)
        self.assertIn("- 54.6", r1.stdout)

        a_rn = self.write("a_rn.tex", "Scores are 54.6 and 54.6 on ResNet-101 across 10--20 runs.\n")
        r2 = self.run_py(CONSERVATION, str(b), str(a_rn))
        self.assertEqual(r2.returncode, 2, r2.stdout + r2.stderr)
        self.assertIn("- 50", r2.stdout)
        self.assertIn("+ 101", r2.stdout)

        fig_b = self.write(
            "manus/figs/03_arch.tex",
            "\\begin{figure}[t]\n\\includegraphics[width=\\linewidth]{figs/srcs/03_arch}\n"
            "\\caption[Short]{Original caption with 3 layers.}\\label{fig:arch}\n\\end{figure}\n",
        )
        fig_ok = self.write(
            "manus/figs/03_arch_ok.tex",
            "\\begin{figure}[t]\n\\includegraphics[width=\\linewidth]{figs/srcs/03_arch}\n"
            "\\caption[Brief]{Polished caption with 3 layers.}\\label{fig:arch}\n\\end{figure}\n",
        )
        fig_bad = self.write(
            "manus/figs/03_arch_bad.tex",
            "\\begin{figure}[t]\n\\includegraphics[width=0.9\\linewidth]{figs/srcs/03_arch}\n"
            "\\caption[Short]{Original caption with 3 layers.}\\label{fig:arch}\n\\end{figure}\n",
        )
        self.assertEqual(self.run_py(CONSERVATION, str(fig_b), str(fig_ok)).returncode, 0)
        self.assertEqual(self.run_py(CONSERVATION, str(fig_b), str(fig_bad)).returncode, 2)

    def test_fifo_input_exits_1(self):
        fifo = self.paper / "p.tex"
        os.mkfifo(fifo)
        a = self.write("a.tex", "Clean.\n")
        res = self.run_py(CONSERVATION, str(fifo), str(a))
        self.assertEqual(res.returncode, 1, res.stdout + res.stderr)


class StyleMetricsTests(HelperFixture):
    def test_all_six_bugs_fixed(self):
        self.write(
            "notes/style.md",
            "---\nupdated: 2026-08-01\nsource: preset:terse\n---\n"
            "## Dials\n"
            "| Dial | Setting | Notes |\n"
            "|---|---|---|\n"
            "| sentence length | short | |\n"
            "| voice | active, first-person plural | |\n"
            "\n"
            "## Never\n"
            "| Never | Use instead |\n"
            "|---|---|\n"
            "| Never before | rarely |\n"
            "| novel | drop |\n"
            "| delve into | examine |\n",
        )
        self.write(
            "notes/notation.md",
            "---\nupdated: 2026-08-01\n---\n"
            "## Terminology canon\n"
            "| Use | Never | Notes |\n"
            "|---|---|---|\n"
            "| bounding box | bbox, bounding-box | |\n",
        )
        # Sec 1 tests comments, parahead/item preservation, inline math/key stripping, and clean LaTeX keys
        sec1 = self.write(
            "manus/secs/01_intro.tex",
            "% \\parahead{Commented} \\begin{itemize} \\begin{equation} delve into bbox Never before\n"
            "\\parahead{Setup.} We train models fast.\n"
            "\\item Our loss improves recall.\n"
            "The value $a + b + c + d = e$ matches \\citep{us2024_NovelNet_Lee} in \\label{sec:novel}.\n"
            "However, it seems this works.\n",
        )
        sec2 = self.write(
            "manus/secs/02_method.tex",
            "Never before has a bbox looked so novel.\n"
            "\\begin{equation}\nx = 1\n\\end{equation}\n",
        )

        # Scoped run on sec1 alone: 0 Never hits (keys & comments skipped!), math density not divided by whole PDF
        r1 = self.run_py(STYLE_METRICS, str(sec1))
        self.assertEqual(r1.returncode, 0, r1.stdout + r1.stderr)
        self.assertIn("Prose lines measured: 4", r1.stdout)
        # Voice: 2 of 4 sentences ("We train...", "Our loss...") — NOT the 3rd line with \citep{us2024_...}!
        self.assertIn("50.0 per 100 sentences (2/4 we/our/us)", r1.stdout)
        self.assertIn("25.0 per 100 sentences (1/4 hedged sentences)", r1.stdout)
        self.assertIn("25.0 per 100 sentences (1/4 explicit connectives", r1.stdout)
        self.assertIn("\\parahead=1, lists=0", r1.stdout)
        self.assertIn("not measured per page — scoped run", r1.stdout)

        # Whole-manuscript run (no file args) with stub pdfinfo -> catches "Never before", "novel", and "bbox"!
        bindir = self.make_stub_bin("pdfinfo", 'echo "Pages:          2"\n')
        self.write("wkdrs/builds/main.pdf", "%PDF-1.4\n")
        env = self.env.copy()
        env["PATH"] = f"{bindir}:{env.get('PATH', '')}"
        r_all = self.run_py(STYLE_METRICS, env=env)
        self.assertEqual(r_all.returncode, 2, r_all.stdout + r_all.stderr)
        self.assertIn('"Never before"', r_all.stdout)
        self.assertIn('"novel"', r_all.stdout)
        self.assertIn('"bbox"', r_all.stdout)
        self.assertIn("0.50 per page (1 display-math env(s) / 2 page(s)", r_all.stdout)
        # Never did not match commented delve into or \citep{us2024_NovelNet_Lee}
        self.assertNotIn('"delve into"', r_all.stdout)
        self.assertNotIn("01_intro.tex", r_all.stdout.split("## Never violations")[1])
        self.assertTrue(sec2.exists())

    def test_missing_pdf_degrades_cleanly_and_missing_explicit_style_errors(self):
        self.write("manus/secs/01_intro.tex", "Simple direct sentence.\n")
        r = self.run_py(STYLE_METRICS)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("not measured — PDF not found", r.stdout)

        bad = self.run_py(STYLE_METRICS, "--style", "notes/no_such_style.md")
        self.assertEqual(bad.returncode, 1, bad.stdout + bad.stderr)

    def test_skeleton_zero_prose_display_math_and_fifo(self):
        skel = self.write(
            "manus/secs/01_skel.tex",
            "\\section{Introduction}\n"
            "\\todo{Draft intro.}\n"
            "\\[ a + b = c \\]\n"
            "$$ d = e $$\n"
            "\\begin{itemize}\\end{itemize}\n"
            "\\begin{enumerate}\\end{enumerate}\n",
        )
        r = self.run_py(STYLE_METRICS, str(skel))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("not measured — 0 prose lines", r.stdout)
        self.assertIn("lists=2 (itemize=1, enumerate=1)", r.stdout)
        self.assertIn("2 display-math env(s)", r.stdout)

        # Regression: multi-line $$ ... $$ must not count inner equation lines as prose
        ml = self.write(
            "manus/secs/02_multiline_math.tex",
            "One real sentence here.\n$$\nx + y = z\n$$\n",
        )
        r_ml = self.run_py(STYLE_METRICS, str(ml))
        self.assertEqual(r_ml.returncode, 0, r_ml.stdout + r_ml.stderr)
        self.assertIn("Prose lines measured: 1", r_ml.stdout)
        self.assertIn("1 display-math env(s)", r_ml.stdout)

        fifo = self.paper / "manus/secs/02_fifo.tex"
        os.mkfifo(fifo)
        rf = self.run_py(STYLE_METRICS, str(fifo))
        self.assertEqual(rf.returncode, 1, rf.stdout + rf.stderr)


class AuditFigsTests(HelperFixture):
    def _seed_clean_figs(self):
        ev = self.write("mates/exp/results.md", "# Results\nmIoU: 54.6\n")
        ev_sha = sha256_bytes(ev.read_bytes())
        imp_fig = self.write_bytes("mates/exp/ext_plot.pdf", b"%PDF-1.4 ext\n")
        imp_sha = sha256_bytes(imp_fig.read_bytes())
        self.write(
            "mates/MANIFEST.md",
            f"# Manifest\n\n## exp/results.md\n- sha256: {ev_sha}\n\n"
            f"## exp/ext_plot.pdf\n- sha256: {imp_sha}\n",
        )

        # F1: PPTX figure (00_teaser, Section main.tex)
        pptx = self.write_bytes("manus/figs/srcs/00_teaser.pptx", b"PK-pptx-v1")
        pdf1 = self.write_bytes("manus/figs/srcs/00_teaser.pdf", b"%PDF-1.4 teaser")
        self.write(
            "manus/figs/srcs/00_teaser.sources.md",
            f"- Headline bar: % src: mates/exp/results.md#main sha256: {ev_sha}\n",
        )
        self.write(
            "manus/figs/srcs/00_teaser.render.yml",
            f"source_sha256: {sha256_bytes(pptx.read_bytes())}\n"
            f"output_sha256: {sha256_bytes(pdf1.read_bytes())}\n"
            "renderer: soffice\nrendered: 2026-08-01\n",
        )
        self.write(
            "manus/figs/00_teaser.tex",
            "\\begin{figure}[htb]\n\\includegraphics{figs/srcs/00_teaser}\n"
            "% src: mates/exp/results.md#main\n"
            "\\caption{Teaser shows 54.6.}\\label{fig:teaser}\n\\end{figure}\n",
        )

        # F2: Python figure with .render.yml (03_curve, Section 03_method)
        py_src = self.write(
            "manus/figs/srcs/03_curve.py",
            f"# src: mates/exp/results.md#curve sha256: {ev_sha}\nprint('plot')\n",
        )
        pdf2 = self.write_bytes("manus/figs/srcs/03_curve.pdf", b"%PDF-1.4 curve")
        self.write(
            "manus/figs/srcs/03_curve.render.yml",
            f"source_sha256: {sha256_bytes(py_src.read_bytes())}\n"
            f"output_sha256: {sha256_bytes(pdf2.read_bytes())}\n",
        )
        self.write(
            "manus/figs/03_curve.tex",
            "\\begin{figure}\\includegraphics{figs/srcs/03_curve}\\caption{Curve.}\\label{fig:curve}\\end{figure}\n",
        )

        # F3: Draw.io figure with inline XML <!-- src: ... --> (04_flow, Section 04_experiments)
        self.write(
            "manus/figs/srcs/04_flow.drawio",
            f"<mxfile><!-- src: mates/exp/results.md#flow sha256: {ev_sha} --><diagram/></mxfile>\n",
        )
        self.write_bytes("manus/figs/srcs/04_flow.pdf", b"%PDF-1.4 flow")
        self.write(
            "manus/figs/04_flow.tex",
            "\\begin{figure}\\includegraphics{figs/srcs/04_flow}\\caption{Flow.}\\label{fig:flow}\\end{figure}\n",
        )

        # F4: Imported mates graphic (04_imported)
        self.write_bytes("manus/figs/srcs/04_imported.pdf", b"%PDF-1.4 ext\n")
        self.write(
            "manus/figs/04_imported.tex",
            "\\begin{figure}\\includegraphics{figs/srcs/04_imported}\\caption{Imp.}\\label{fig:imp}\\end{figure}\n",
        )

        self.write(
            "notes/outline.md",
            "---\nfinalized: 2026-08-01\n---\n"
            "## Sections\n"
            "| # | File | Title | Budget (pages) | Claims | Status |\n"
            "|---|---|---|---|---|---|\n"
            "| 03 | 03_method.tex | Method | 2 | C1 | drafted |\n"
            "| 04 | 04_experiments.tex | Experiments | 3 | C2 | drafted |\n"
            "\n"
            "## Figures\n"
            "| ID | File | Purpose | Section | Source | Status |\n"
            "|---|---|---|---|---|---|\n"
            "| F1 | manus/figs/00_teaser.tex | Teaser | main.tex | manus/figs/srcs/00_teaser.pptx | final |\n"
            "| F2 | manus/figs/03_curve.tex | Curve | 03_method | manus/figs/srcs/03_curve.py | final |\n"
            "| F3 | manus/figs/04_flow.tex | Flow | Experiments | manus/figs/srcs/04_flow.drawio | final |\n"
            "| F4 | manus/figs/04_imported.tex | Imported | 04 | mates/exp/ext_plot.pdf | final |\n",
        )
        self.write("manus/main.tex", "\\input{figs/00_teaser}\n\\input{secs/03_method}\n\\input{secs/04_experiments}\n")
        self.write("manus/secs/03_method.tex", "\\input{figs/03_curve}\n")
        self.write("manus/secs/04_experiments.tex", "\\input{figs/04_flow}\n\\input{figs/04_imported}\n")

    def test_clean_audit(self):
        self._seed_clean_figs()
        res = self.run_py(AUDIT_FIGS)
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertIn("0 finding(s)", res.stdout)

    def test_detects_orphans_hash_mismatches_unplanned_and_key_drift(self):
        self._seed_clean_figs()
        # 1. Orphan graphic
        self.write_bytes("manus/figs/srcs/03_orphan.pdf", b"%PDF-1.4 orphan")
        # 2. Mutate PPTX without re-rendering + mutate .py source
        self.write_bytes("manus/figs/srcs/00_teaser.pptx", b"PK-pptx-v2-edited")
        self.write("manus/figs/srcs/03_curve.py", "# src: mates/exp/results.md#curve sha256: " + ("a" * 64) + "\n")
        # 3. Tamper disk evidence file
        self.write("mates/exp/results.md", "# Results\nmIoU: 99.9\n")
        # 4. Unplanned \input and \includegraphics + includer key mismatch
        self.write(
            "manus/secs/03_method.tex",
            "\\input{figs/03_curve}\n\\input{figs/04_flow}\n\\input{figs/03_ghost}\n\\includegraphics{figs/srcs/03_orphan}\n",
        )
        # 5. Section key mismatch in outline
        outline = (self.paper / "notes/outline.md").read_text(encoding="utf-8")
        outline += "| F5 | manus/figs/03_wrong-sec.tex | Wrong | 04_experiments | manus/figs/srcs/03_wrong-sec.pptx | draft |\n"
        (self.paper / "notes/outline.md").write_text(outline, encoding="utf-8")

        res = self.run_py(AUDIT_FIGS)
        self.assertEqual(res.returncode, 2, res.stdout + res.stderr)
        for marker in (
            "[orphan-graphic]",
            "[render-source-hash-mismatch]",
            "[evidence-sha-mismatch]",
            "[tampered-evidence]",
            "[unplanned-input]",
            "[unplanned-includegraphics]",
            "[includer-key-mismatch]",
            "[section-key-mismatch]",
            "[missing-file]",
        ):
            self.assertIn(marker, res.stdout)

    def test_legacy_leftover_pptx_and_planned_row_ok(self):
        self._seed_clean_figs()
        # Add a planned row with no files yet -> stays clean (0 findings)
        outline = (self.paper / "notes/outline.md").read_text(encoding="utf-8")
        outline += "| F5 | manus/figs/03_future.tex | Future | 03_method | manus/figs/srcs/03_future.pptx | planned |\n"
        (self.paper / "notes/outline.md").write_text(outline, encoding="utf-8")
        self.assertEqual(self.run_py(AUDIT_FIGS).returncode, 0)

        # Add leftover .pptx beside legacy .py source -> reports [leftover-pptx], NOT [render-source-hash-mismatch]
        self.write_bytes("manus/figs/srcs/03_curve.pptx", b"old-pptx")
        res = self.run_py(AUDIT_FIGS)
        self.assertEqual(res.returncode, 2, res.stdout + res.stderr)
        self.assertIn("[leftover-pptx]", res.stdout)
        self.assertNotIn("[render-source-hash-mismatch]", res.stdout)

    def test_fifo_exits_1(self):
        self._seed_clean_figs()
        fifo = self.paper / "manus/figs/srcs/03_fifo.pdf"
        os.mkfifo(fifo)
        res = self.run_py(AUDIT_FIGS)
        self.assertEqual(res.returncode, 1, res.stdout + res.stderr)


class PosterCheckTests(HelperFixture):
    def _seed_poster(self):
        ev = self.write("mates/exp/results.md", "mIoU: 54.6\n")
        ev_sha = sha256_bytes(ev.read_bytes())
        self.write("mates/MANIFEST.md", f"# Manifest\n\n## exp/results.md\n- sha256: {ev_sha}\n")
        self.write("notes/story.md", "---  \ncycle: cvpr_2027\n---\t\n# Story\n")
        self.write_bytes("manus/figs/srcs/00_teaser.pdf", b"%PDF-1.4 teaser\n")
        self.write_bytes("manus/figs/srcs/03_arch.png", b"\x89PNG\r\n\x1a\n")
        self.write(
            "cycls/cvpr_2027/poster/POSTER_PLAN.md",
            "--- \n"
            "cycle: cvpr_2027\n"
            "size: A0\n"
            "orientation: portrait\n"
            "size_confirmed: 2026-08-01\n"
            "layout: billboard\n"
            "state: drafted\n"
            "---  \n"
            "## Evidence\n"
            f"- mates/exp/results.md — sha256: {ev_sha}\n",
        )
        self.write(
            "cycls/cvpr_2027/poster/poster.tex",
            "\\documentclass[a0paper, portrait, 25pt]{tikzposter}\n"
            "\\begin{document}\n"
            "\\maketitle\n"
            "% \\todo{commented out is fine}\n"
            "\\begin{columns}\n"
            "  \\column{0.46}\n"
            "  \\block{Takeaway}{\n"
            "    % src: mates/exp/results.md#main\n"
            "    Our method reaches 54.6 mIoU.\n"
            "    \\includegraphics[width=0.9\\linewidth]{../../../manus/figs/srcs/00_teaser}\n"
            "    \\includegraphics[width=0.8\\linewidth]{../../../manus/figs/srcs/03_arch.png}\n"
            "  }\n"
            "\\end{columns}\n"
            "\\end{document}\n",
        )
        self.write("wkdrs/builds/poster/poster.pdf", "%PDF-1.4 dummy\n")
        return ev_sha

    def test_clean_poster_with_stub_tools(self):
        self._seed_poster()
        bindir = self.make_stub_bin(
            "pdfinfo",
            'echo "Pages:           1"\n'
            'echo "Page size:       2383.94 x 3370.39 pts (A0)"\n'
            'echo "Page rot:        0"\n',
        )
        self.make_stub_bin(
            "pdftotext",
            'cat <<\'EOF\'\n'
            '<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "x">\n'
            '<html xmlns="http://www.w3.org/1999/xhtml"><body><doc><page width="2383" height="3370">\n'
            '  <word xMin="10" yMin="100" xMax="200" yMax="176">Takeaway</word>\n'
            '  <word xMin="10" yMin="200" xMax="80" yMax="228">BodyWord</word>\n'
            '  <word xMin="10" yMin="300" xMax="60" yMax="322">Footnote</word>\n'
            '</page></doc></body></html>\n'
            'EOF\n',
        )
        env = self.env.copy()
        env["PATH"] = f"{bindir}:{env.get('PATH', '')}"
        res = self.run_py(POSTER_CHECK, env=env)
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertIn("22.00 pt  'Footnote'", res.stdout)
        self.assertNotIn("<word", res.stdout)
        self.assertNotIn("<!DOCTYPE", res.stdout)

    def test_catches_todo_unsourced_tamper_size_and_legibility(self):
        self._seed_poster()
        # Tamper disk evidence
        self.write("mates/exp/results.md", "mIoU: 59.9\n")
        # Inject typeset \todo, unsourced number, and missing graphic
        tex = self.paper / "cycls/cvpr_2027/poster/poster.tex"
        tex.write_text(
            "\\documentclass[a0paper, portrait, 25pt]{tikzposter}\n"
            "\\begin{document}\n"
            "\\block{Bad}{\n"
            "  Naked gain 12.3 here and \\todo{fix me}.\n"
            "  \\includegraphics{../../../manus/figs/srcs/99_missing}\n"
            "}\n"
            "\\end{document}\n",
            encoding="utf-8",
        )
        bindir = self.make_stub_bin(
            "pdfinfo",
            'echo "Pages:           2"\n'
            'echo "Page size:       2000.0 x 3000.0 pts"\n',
        )
        self.make_stub_bin(
            "pdftotext",
            'cat <<\'EOF\'\n'
            '<html xmlns="http://www.w3.org/1999/xhtml"><body><doc><page width="2000" height="3000">\n'
            '  <word xMin="10" yMin="10" xMax="50" yMax="24.5">TinyAxis</word>\n'
            '</page></doc></body></html>\n'
            'EOF\n',
        )
        env = self.env.copy()
        env["PATH"] = f"{bindir}:{env.get('PATH', '')}"
        res = self.run_py(POSTER_CHECK, env=env)
        self.assertEqual(res.returncode, 2, res.stdout + res.stderr)
        for marker in (
            "[tampered-evidence]",
            "[evidence-disk-sha-mismatch]",
            "[todo-found]",
            "[unsourced-number]",
            "[missing-poster-graphic]",
            "[pdf-page-count]",
            "[pdf-size-mismatch]",
            "[legibility-below-floor]",
            "14.50 pt  'TinyAxis'",
        ):
            self.assertIn(marker, res.stdout)

    def test_explicit_cycle_landscape_rotation_and_outlined_pdf(self):
        self._seed_poster()
        # Remove notes/story.md and override with --cycle; use explicit landscape inches + 90 deg rotation
        (self.paper / "notes/story.md").unlink()
        plan = self.paper / "cycls/cvpr_2027/poster/POSTER_PLAN.md"
        plan.write_text(
            plan.read_text(encoding="utf-8")
            .replace("size: A0", "size: 48 x 36 in")
            .replace("orientation: portrait", "orientation: landscape"),
            encoding="utf-8",
        )
        # 36 in x 48 in rotated 90 deg -> 48 x 36 in (1219.2 x 914.4 mm)
        bindir = self.make_stub_bin(
            "pdfinfo",
            'echo "Pages:           1"\n'
            'echo "Page size:       2592.0 x 3456.0 pts"\n'
            'echo "Page rot:        90"\n',
        )
        self.make_stub_bin("pdftotext", 'echo "<html><body><doc><page width=\\"3456\\" height=\\"2592\\"></page></doc></body></html>"\n')
        env = self.env.copy()
        env["PATH"] = f"{bindir}:{env.get('PATH', '')}"
        res = self.run_py(POSTER_CHECK, "--cycle", "cvpr_2027", env=env)
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertIn("DEGRADED: pdftotext -bbox extracted 0 words", res.stdout)

    def test_degrades_gracefully_without_pdf_tools(self):
        self._seed_poster()
        env = self.env.copy()
        env["PATH"] = "/nonexistent-bin-only"
        res = self.run_py(POSTER_CHECK, env=env)
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertIn("DEGRADED: pdfinfo not installed", res.stdout)
        self.assertIn("DEGRADED: pdftotext not installed", res.stdout)

    @unittest.skipUnless(
        shutil.which("pdflatex") and shutil.which("pdfinfo") and shutil.which("pdftotext"),
        "pdflatex/pdfinfo/pdftotext required for real PDF integration test",
    )
    def test_real_compiled_pdf_check(self):
        self._seed_poster()
        tmp_tex = self.base / "real_poster.tex"
        tmp_tex.write_text(
            "\\documentclass{article}\n"
            "\\usepackage[paperwidth=841mm,paperheight=1189mm]{geometry}\n"
            "\\pagestyle{empty}\n"
            "\\begin{document}\n"
            "\\fontsize{72}{84}\\selectfont BigTitle\n"
            "\\fontsize{12}{14}\\selectfont tinyword\n"
            "\\end{document}\n",
            encoding="utf-8",
        )
        subprocess.run(
            ["pdflatex", "-interaction=nonstopmode", str(tmp_tex)],
            cwd=str(self.base),
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=True,
            timeout=60,
        )
        res = self.run_py(POSTER_CHECK, "--pdf", str(self.base / "real_poster.pdf"))
        self.assertEqual(res.returncode, 2, res.stdout + res.stderr)
        self.assertIn("[legibility-below-floor]", res.stdout)
        self.assertIn("tinyword", res.stdout)
        self.assertNotIn("[pdf-size-mismatch]", res.stdout)
        self.assertNotIn("[pdf-page-count]", res.stdout)


class PreflightTests(HelperFixture):
    def _seed_clean_git_repo(self, anon="true", mode="review"):
        self.git("init", "-q")
        self.write(".gitignore", ".env\nwkdrs/\n")
        self.write(
            "manus/main.tex",
            "\\documentclass[twocolumn]{stys/stage}\n"
            "\\title{Real Paper Title}\n"
            "\\author{Alice Smith}\n"
            "\\begin{document}\n\\input{secs/01_intro}\n\\end{document}\n",
        )
        self.write("manus/secs/01_intro.tex", "Intro prose.\n")
        self.write("notes/story.md", "---  \ncycle: cvpr_2027\n---\t \n# Story\n")
        self.write("notes/adopt.md", "--- \nadopted: 2026-07-01\nbackfilled: 2026-08-01\n---  \n")
        self.write(
            "notes/claims.md",
            "---\nupdated: 2026-08-01\n---\n"
            "| ID | Claim | Type | Stated in | Evidence | Status |\n"
            "|---|---|---|---|---|---|\n"
            "| C1 | Main claim | performance | `01_intro` | `mates/exp/r.md#t1` | verified |\n",
        )
        ev = self.write("mates/exp/r.md", "score: 1.0\n")
        self.write("mates/MANIFEST.md", f"# Manifest\n\n## exp/r.md\n- sha256: {sha256_bytes(ev.read_bytes())}\n")
        self.write(
            "cycls/cvpr_2027/venue.yml",
            "venue: CVPR\n"
            "year: 2027\n"
            "cycle: cvpr_2027\n"
            "template: arxiv\n"
            "page_limit_main: 8\n"
            "references_in_limit: false\n"
            "anonymized: true\n"
            "response_type: rebuttal\n"
            "checklist: none\n"
            "confirmed: 2026-08-01\n",
        )
        self.write("tasks/cvpr_2027_promises.md", "---\ncycle: cvpr_2027\n---\n- [x] P1 kept\n")
        self.write("tasks/claims_followups.md", "---\nupdated: 2026-08-01\n---\n- [x] Fixed\n")
        self.write("tasks/cites_followups.md", "---\nupdated: 2026-08-01\n---\n- [x] Fixed\n")
        self.write(".env", f"ANON={anon}\nLATEX_ENGINE=pdflatex\n")
        self.git(
            "add", "--",
            ".gitignore", "manus/main.tex", "manus/secs/01_intro.tex",
            "notes/story.md", "notes/adopt.md", "notes/claims.md",
            "mates/exp/r.md", "mates/MANIFEST.md",
            "cycls/cvpr_2027/venue.yml",
            "tasks/cvpr_2027_promises.md", "tasks/claims_followups.md", "tasks/cites_followups.md",
        )
        self.git("commit", "-qm", "clean repo")

    def test_gate_clean_review_and_camera(self):
        self._seed_clean_git_repo(anon="true")
        r_rev = self.run_py(PREFLIGHT, "gate", "--mode", "review")
        self.assertEqual(r_rev.returncode, 0, r_rev.stdout + r_rev.stderr)
        self.assertIn("0 blocker(s), 0 soft finding(s)", r_rev.stdout)

        self.write(".env", "ANON=false\nLATEX_ENGINE=pdflatex\n")
        r_cam = self.run_py(PREFLIGHT, "gate", "--mode", "camera")
        self.assertEqual(r_cam.returncode, 0, r_cam.stdout + r_cam.stderr)

    def test_gate_detects_all_blockers_and_soft_findings(self):
        self._seed_clean_git_repo(anon="false")  # mismatch for review (venue anonymized: true)
        today = datetime.date.today().isoformat()
        self.git("tag", f"freeze/cvpr_2027_{today}")

        # Dirty tracked file + unconfirmed venue + empty backfilled + open promises/followups + claim statuses
        self.write("manus/secs/01_intro.tex", "Dirty edit.\n")
        self.write("tasks/cvpr_2027_venue.md", "- [ ] V1 pending\n")
        self.write(
            "cycls/cvpr_2027/venue.yml",
            "venue: CVPR\npage_limit_main: \nanonymized: true\nresponse_type: response-letter\nchecklist: \nconfirmed: \n",
        )
        self.write(
            "cycls/cvpr_2027/response/RESPONSE_2026-08-02.md",
            "---\ncycle: cvpr_2027\nsources: received_r1.md\n---\n",
        )
        self.write("notes/adopt.md", "---\nadopted: 2026-07-01\nbackfilled:\n---\n")
        self.write("tasks/cvpr_2027_promises.md", "---\ncycle: cvpr_2027\n---\n- [ ] R1.W1 add ablation\n")
        self.write(
            "notes/claims.md",
            "| ID | Claim | Type | Stated in | Evidence | Status |\n"
            "|---|---|---|---|---|---|\n"
            "| C1 | Unsourced | performance | `01_intro` | — | unsourced |\n"
            "| C2 | Weakened | performance | `01_intro` | `mates/exp/r.md` | weakened |\n"
            "| C3 | Dropped | factual | `01_intro` | `mates/exp/r.md` | dropped |\n"
            "| C4 | Drafted | performance | `01_intro` | `mates/exp/r.md` | drafted |\n",
        )
        self.write(
            "tasks/claims_followups.md",
            "- [ ] manus/secs/01_intro.tex:5 naked value (unsourced)\n"
            "- [ ] manus/tabs/04_main.tex:3 54.6 vs 54.3 (mismatched)\n",
        )
        self.write("tasks/cites_followups.md", "- [ ] missing note for 2021_CLIP_Radford\n")

        res = self.run_py(PREFLIGHT, "gate", "--mode", "review")
        self.assertEqual(res.returncode, 2, res.stdout + res.stderr)
        for marker in (
            "[dirty-tree]",
            "tasks/cvpr_2027_venue.md",
            "[freeze-tag-exists]",
            "[venue-unconfirmed]",
            "[venue-missing-field]",
            "[anon-mismatch]",
            "[adopt-not-backfilled]",
            "[open-promise]",
            "[claim-unsourced]",
            "[claim-weakened]",
            "[claim-dropped]",
            "[claim-unverified]",
            "[claims-followup-unsourced]",
            "[claims-followup-mismatched]",
            "[cites-followup]",
        ):
            self.assertIn(marker, res.stdout)

    def test_convert_scan_all_packages_and_graphics(self):
        self.write_bytes("manus/figs/srcs/00_teaser.pdf", b"%PDF-1.4\n")
        self.write_bytes("manus/figs/srcs/03_arch.png", b"\x89PNG\r\n\x1a\n")
        self.write(
            "manus/main.tex",
            "\\documentclass{stys/stage}\n"
            "\\paperstyle{fancy}\\keywords{vision}\n"
            "\\begin{document}\n"
            "\\includegraphics{00_teaser}\n"
            "\\end{document}\n",
        )
        self.write(
            "manus/secs/01_intro.tex",
            "% \\FloatBarrier commented out should not trigger if absent elsewhere\n"
            "Cite \\citep{k1}, link \\href{https://example.org}{site} and \\url{https://example.org}.\n"
            "Math $x \\coloneqq \\bm{w}$ and \\cref{fig:arch}.\n"
            "\\begin{itemize}[leftmargin=*]\\item A\\end{itemize}\n"
            "\\begin{algorithm}\\State $x \\leftarrow 1$\\end{algorithm}\n"
            "\\begin{tcolorbox}Box\\end{tcolorbox}\n"
            "\\FloatBarrier\n",
        )
        self.write(
            "manus/tabs/04_main.tex",
            "\\begin{NiceTabular}{cc}\\SI{12}{ms} & \\num{1000}\\end{NiceTabular}\n",
        )
        self.write(
            "manus/figs/03_arch.tex",
            "\\begin{figure}\\includegraphics[width=\\linewidth]{figs/srcs/03_arch}\\end{figure}\n",
        )

        res = self.run_py(PREFLIGHT, "convert-scan")
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        for pkg in (
            "algorithm", "bm", "cleveref", "enumitem", "hyperref", "mathtools",
            "natbib", "nicematrix", "placeins", "siunitx", "tcolorbox", "url",
        ):
            self.assertIn(f"- {pkg}:", res.stdout)
        self.assertIn("- manus/figs/srcs/00_teaser.pdf", res.stdout)
        self.assertIn("- manus/figs/srcs/03_arch.png", res.stdout)

        # Missing graphic triggers exit 2
        self.write("manus/figs/04_missing.tex", "\\includegraphics{figs/srcs/04_missing}\n")
        res2 = self.run_py(PREFLIGHT, "convert-scan")
        self.assertEqual(res2.returncode, 2, res2.stdout + res2.stderr)
        self.assertIn("MISSING manus/figs/04_missing.tex:1: figs/srcs/04_missing", res2.stdout)

    def test_verify_pkg_forbidden_leaks_and_anon(self):
        pkg = self.base / "pkg_clean"
        pkg.mkdir()
        (pkg / "main.tex").write_text(
            "\\documentclass[anon]{stys/stage}\n"
            "% \\author{Alice Smith}\n"
            "% src: mates/exp/results.md#tab1\n"
            "\\begin{document}\nHello.\n\\end{document}\n",
            encoding="utf-8",
        )
        (pkg / "main.bbl").write_text("\\begin{thebibliography}{1}\\end{thebibliography}\n", encoding="utf-8")

        # Clean package with --anon: warnings only -> exit 0!
        ok = self.run_py(PREFLIGHT, "verify-pkg", str(pkg), "--anon")
        self.assertEqual(ok.returncode, 0, ok.stdout + ok.stderr)
        self.assertIn("WARN [anon-comment]", ok.stdout)
        self.assertIn("WARN [anon-src-comment]", ok.stdout)

        # Now add forbidden files/dirs, path leaks, and typeset anon leak
        (pkg / ".build").mkdir()
        (pkg / ".build/x.log").write_text("log\n", encoding="utf-8")
        (pkg / "01_plot.assets").mkdir()
        (pkg / "01_plot.assets/bg.png").write_bytes(b"\x89PNG\x00\x00")
        for bad_file in ("a.aux", "a.log", "a.fls", "f.pptx", "f.py", "f.drawio", "f.sources.md", "f.render.yml"):
            (pkg / bad_file).write_text("bad\n", encoding="utf-8")
        (pkg / "secs").mkdir()
        (pkg / "secs/01.tex").write_text(
            "\\author{Real Person}\nPath /Users/alice/secret and /home/bob/data.\n",
            encoding="utf-8",
        )

        bad = self.run_py(PREFLIGHT, "verify-pkg", str(pkg), "--anon")
        self.assertEqual(bad.returncode, 2, bad.stdout + bad.stderr)
        for marker in (
            "[forbidden-dir] .build/",
            "[forbidden-dir] 01_plot.assets/",
            "[forbidden-file] a.aux",
            "[forbidden-file] a.log",
            "[forbidden-file] a.fls",
            "[forbidden-file] f.pptx",
            "[forbidden-file] f.py",
            "[forbidden-file] f.drawio",
            "[forbidden-file] f.sources.md",
            "[forbidden-file] f.render.yml",
            "[path-leak] secs/01.tex:2: local path '/Users/alice/secret'",
            "[anon-leak] secs/01.tex:1:",
        ):
            self.assertIn(marker, bad.stdout)

    def test_gate_camera_placeholders_manifest_tamper_and_template(self):
        self._seed_clean_git_repo(anon="false")
        self.write(
            "manus/main.tex",
            "\\documentclass[anon]{stys/stage}\n"
            "\\title{Untitled STAGE Manuscript}\n"
            "\\author{Anonymous Authors}\n"
            "\\begin{document}\\end{document}\n",
        )
        self.write("mates/exp/r.md", "tampered: 9.9\n")
        venue = (self.paper / "cycls/cvpr_2027/venue.yml").read_text(encoding="utf-8")
        self.write("cycls/cvpr_2027/venue.yml", venue.replace("template: arxiv", "template: cvpr"))
        self.git("add", "--", "manus/main.tex", "mates/exp/r.md", "cycls/cvpr_2027/venue.yml")
        self.git("commit", "-qm", "camera issues")

        res = self.run_py(PREFLIGHT, "gate", "--mode", "camera")
        self.assertEqual(res.returncode, 2, res.stdout + res.stderr)
        for marker in (
            "[camera-placeholder]",
            "[camera-anon-option]",
            "[manifest-tampered]",
            "[template-missing]",
        ):
            self.assertIn(marker, res.stdout)

    def test_verify_pkg_anon_no_false_positives_and_fifo(self):
        pkg = self.base / "pkg_anon_ok"
        pkg.mkdir()
        (pkg / "main.tex").write_text(
            "\\documentclass[anon]{stys/stage}\n"
            "% \\author{Anonymous Authors}\n"
            "\\begin{document}\n"
            "\\includegraphics{figs/srcs/01_teaser@2x.png}\n"
            "\\end{document}\n",
            encoding="utf-8",
        )
        ok = self.run_py(PREFLIGHT, "verify-pkg", str(pkg), "--anon")
        self.assertEqual(ok.returncode, 0, ok.stdout + ok.stderr)
        self.assertNotIn("WARN", ok.stdout)

        # Missing anon option in \documentclass{stys/stage} fails under --anon
        (pkg / "main.tex").write_text(
            "\\documentclass[twocolumn]{stys/stage}\n\\begin{document}Hi\\end{document}\n",
            encoding="utf-8",
        )
        bad_doc = self.run_py(PREFLIGHT, "verify-pkg", str(pkg), "--anon")
        self.assertEqual(bad_doc.returncode, 2, bad_doc.stdout + bad_doc.stderr)
        self.assertIn("lacks 'anon' option", bad_doc.stdout)

        # Regression: independent macro/email checks (no elif masking) + \parahead{Acknowledgments.}
        (pkg / "main.tex").write_text(
            "\\documentclass[anon]{stys/stage}\n"
            "\\author{Anonymous Authors} \\email{alice@uni.edu}\n"
            "\\begin{document}\n"
            "\\parahead{Acknowledgments.} We thank collaborators.\n"
            "% \\author{Anonymous Authors} \\email{bob@uni.edu}\n"
            "% \\parahead{Acknowledgments.}\n"
            "\\end{document}\n",
            encoding="utf-8",
        )
        bad_multi = self.run_py(PREFLIGHT, "verify-pkg", str(pkg), "--anon")
        self.assertEqual(bad_multi.returncode, 2, bad_multi.stdout + bad_multi.stderr)
        self.assertIn("typeset \\email without 'anonymous'", bad_multi.stdout)
        self.assertIn("typeset email address (alice@uni.edu)", bad_multi.stdout)
        self.assertIn("typeset acknowledgments heading (\\parahead)", bad_multi.stdout)
        self.assertIn("WARN [anon-comment] main.tex:5:", bad_multi.stdout)
        self.assertIn("WARN [anon-comment] main.tex:6:", bad_multi.stdout)

        # FIFO inside pkg_dir fails fast with exit 1
        os.mkfifo(pkg / "fifo.tex")
        res_fifo = self.run_py(PREFLIGHT, "verify-pkg", str(pkg))
        self.assertEqual(res_fifo.returncode, 1, res_fifo.stdout + res_fifo.stderr)

    @unittest.skipUnless(shutil.which("latexmk"), "latexmk required for --compile integration test")
    def test_verify_pkg_compile_catches_stys_texinputs_bug(self):
        # Package that relies on TEXINPUTS=stys (breaks on arXiv/portal when TEXINPUTS="")
        pkg_bad = self.base / "pkg_texinputs_bad"
        (pkg_bad / "stys").mkdir(parents=True)
        (pkg_bad / "stys/custompkg.sty").write_text(
            "\\ProvidesPackage{custompkg}\n\\newcommand{\\myhello}{Hello}\n",
            encoding="utf-8",
        )
        (pkg_bad / "main.tex").write_text(
            "\\documentclass{article}\n\\usepackage{custompkg}\n\\begin{document}\\myhello\\end{document}\n",
            encoding="utf-8",
        )
        res_bad = self.run_py(PREFLIGHT, "verify-pkg", str(pkg_bad), "--compile")
        self.assertEqual(res_bad.returncode, 2, res_bad.stdout + res_bad.stderr)
        self.assertIn("[compile-failed]", res_bad.stdout)
        # Ensure verify-pkg did NOT pollute pkg_bad with build files
        self.assertEqual(sorted(p.name for p in pkg_bad.iterdir()), ["main.tex", "stys"])

        # Self-contained package referencing stys/custompkg passes with empty TEXINPUTS="" BSTINPUTS=""
        pkg_ok = self.base / "pkg_texinputs_ok"
        (pkg_ok / "stys").mkdir(parents=True)
        (pkg_ok / "stys/custompkg.sty").write_text(
            "\\ProvidesPackage{stys/custompkg}\n\\newcommand{\\myhello}{Hello}\n",
            encoding="utf-8",
        )
        (pkg_ok / "main.tex").write_text(
            "\\documentclass{article}\n\\usepackage{stys/custompkg}\n\\begin{document}\\myhello\\end{document}\n",
            encoding="utf-8",
        )
        res_ok = self.run_py(PREFLIGHT, "verify-pkg", str(pkg_ok), "--compile")
        self.assertEqual(res_ok.returncode, 0, res_ok.stdout + res_ok.stderr)
        self.assertIn("compile=ok", res_ok.stdout)
        self.assertEqual(sorted(p.name for p in pkg_ok.iterdir()), ["main.tex", "stys"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
