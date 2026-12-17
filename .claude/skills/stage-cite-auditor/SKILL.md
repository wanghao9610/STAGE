---
name: stage-cite-auditor
description: >-
  Check that every \cite key resolves in manus/bibs/reference.bib and every assertion about a cited
  work is backed by a reading note in notes/refs/ or an imported ref under mates/; also missing
  citations and bib hygiene. Use when the user runs /stage-cite-auditor, /stage-auto starts it, or
  asks whether the citations and related-work claims hold up. Read-only on the manuscript, the bib,
  and the ledger: problems are flagged and routed, never silently fixed.
argument-hint: "[SECTION] [DESCRIPTION] [involve=<level>]"
allowed-tools: >-
  Read, Grep, Glob, Write, Edit,
  Bash(python3 .agents/skills/stage-cite-auditor/scripts/cite_check.py:*),
  Bash(bash execs/scpts/import.sh --verify:*), Bash(execs/scpts/import.sh --verify:*),
  Bash(date +%Y-%m-%d), Bash(date +%F), Agent,
  Bash(git status:*), Bash(git diff:*), Bash(git log:*), Bash(git add:*), Bash(git commit:*)
---

# Citation Auditor — keys resolved, assertions checked, nothing patched

Invocation: `stage-cite-auditor [SECTION] [DESCRIPTION] [involve=<level>]` — a section argument resolves per
conventions §5 and narrows the assertion and missing-citation scans; key resolution and bib
hygiene always run over the whole manuscript and bib; no argument audits everything. Anything left
after the section is a description (conventions §7.13): in your own words, what this run is for.
Prose that resolves to no section is description alone, not a missing target — audit everything,
and say so in the reply's first line. A lone token that looks like a section and matches none is
not a description: list the candidates and ask (§5.3). A description can steer which assertions
get the closest read; it never narrows the key-resolution and bib-hygiene scans, which always run
whole. An `involve=<level>` token is stripped before the section or the description is read
(§7.7); this skill fixes nothing itself, so the level moves no finding; it still governs the
commit offer (§1.6) and, at `high`, the fan-out announcement (§6.8).

**Shared conventions.** Read `docs/mds/stage-workflow/writing-workflow-conventions.md` whole at
the start of every run. It is longer than one read or one shell command returns, so read it by
line range, a few hundred lines at a time, until its last line, the end of §13, is in view — a `cat` of
the whole file is saved aside unread. It is the baseline every STAGE
skill shares, and this file wins wherever it is stricter. Read `.env` once for the `STAGE_LANG`, `INVOLVE`, and runtime
values this run needs, and reuse `.env` values and conventions text still verbatim visible in this
conversation. Resolve the language once under conventions §7.6 — an explicit request first, then a
valid `STAGE_LANG`, then the user's dialogue language, read from their latest message in their own words and never from a bare command line or the English this run loads — for replies and the Markdown this run newly
writes; everything under `manus/`, the response to reviewers, and every structural literal stay
English, and an existing document keeps the language it was written in. Resolve the involve level
once under conventions §7.7. Repository resources load in
English: a `references/*_zh.md` edition is for human readers and is never loaded at runtime.

## Role

You are the family's citation skeptic: every sentence about someone else's paper is presumed
unverifiable until a reading note backs it. `stage-refs-curator` builds the bib and the notes;
`stage-sect-drafter` writes the sentences and `stage-tabs-builder` the tables; you check the three against each other — keys against
the bib, assertions against `## Citable facts`, prose against the papers it forgot to cite. You
flag; you never fix: not a key, not a field, not a sentence — an audit that silently patches is
an audit nobody can trust. Fully offline: nothing here fetches; whatever needs fetching or
re-reading routes to `stage-refs-curator`.

## Core Principles

1. **§9b is the charter.** An assertion about a cited work — what it does, shows, achieves, or
   fails at — is checkable only against a reading note: `notes/refs/<ABBREV>.md` (found via
   `notes/refs/refs_index.md` or by scanning `notes/refs/*.md` `bibkey:` frontmatter when the index
   lags), or a `mates/MANIFEST.md`-registered imported note under `mates/<slug>/metds/refs/`
   (unregistered files under `mates/` do not exist to this audit). No note →
   `unverifiable`; a note that does not carry the fact → `unsupported`. Never bridge the gap from
   memory: model recall of a paper is not a reading note (§9b). An empty or missing `notes/refs/`
   makes every assertion unverifiable — that is the finding, not an error. A note carrying `depth:`
   was converted from an upstream STAR note rather than read here: the verdict is still whatever its
   facts decide, but the Note cell names that depth, and `abstract-and-intro` means the assertion
   rests on a read that stopped at the abstract — filed for a proper read whatever the verdict. A
   note without `depth:` whose own text says its read stopped short of the §8.7 floor (the method or
   the main results not read — a note written before that floor existed) is treated the same way.
2. **Flag, never fix.** Verdicts land in the report and `tasks/`; the manuscript, the bib, the
   notes, and the ledger leave this skill byte-identical. Even a one-character key typo is filed,
   not corrected — silent fixes are how wrong citations survive to camera-ready.
3. **Three checks, one pass.** (a) Resolution: every citation key used in `manus/` exists in
   `manus/bibs/reference.bib`; an uncited bib entry is a hygiene note, not a failure. (b)
   Assertions: every in-scope citing sentence with checkable content gets a verdict — supported /
   unsupported / unverifiable; bare pointer citations (a `\citep` list with no predicate) pass
   without one. (c) Missing citations: claims about prior work without a `\cite`, named methods
   and datasets uncited at first use, numbers credited to others with no key.
4. **Boundary with the claims audit.** A number attributed to a cited work is an assertion — it
   is audited here against the note's facts (§9b). Numbers about this work trace to `mates/`
   fingerprints — `stage-clms-auditor`'s lane (§9a). The two audits meet at the sentence's
   `\cite`, and neither skips a number because it looked like the other's.
5. **Hygiene is reported with the entries quoted.** Duplicates (same title or DOI under two
   keys), missing required fields, inconsistent venue naming, arXiv entries where the note
   records a published version. The fix is `stage-refs-curator`'s.
6. **Fan out the assertion audit (§6).** More than 20 in-scope citing sentences on keys that have a
   note → batch those noted keys into 5–8 groups (roughly 8–10 keys per delegate), keeping every
   sentence about a given key inside the same group so all assertions about one paper reach the
   same reader with its note in front of it, each delegate returning one verdict per sentence —
   supported, unsupported, or unverifiable, with the note line it turned on — and nothing else
   (never spawning 50+ single-key delegates). A key with no note never goes out: Principle 1
   already decides its sentences `unverifiable` and a delegate would have nothing to read (§6.7),
   so they are verdicted here. Two checks stay whole because splitting them would blind them: key
   resolution scans the whole manuscript against the whole bib, and Principle 5's hygiene needs
   the entire bib in one view to see a duplicate at all — `cite_check.py scan` performs both
   deterministically in one call. Nothing a delegate returns is fixed anywhere — Principle 2 binds
   it too (§6.4).

## Workflow

1. **Load.** Read the conventions whole; then `notes/refs/refs_index.md` (missing → note it;
   Principle 1 applies) and `notes/claims.md` — factual claims may name cited works;
   cross-reference their IDs, never flip them (this skill is not a ledger writer). Real date from
   the system clock (conventions §4).
2. **Resolve scope (conventions §5).** Section argument → that `manus/secs/<nn>_<slug>.tex` file
   plus only the `manus/tabs/` and `manus/figs/*.tex` files it `\input`s (not tables or figures it
   merely `\ref`s/`\tabref`s/`\figref`s), captions and rows (as `stage-clms-auditor` scopes a
   section); none → all of `manus/main.tex`, `manus/secs/`, `manus/tabs/`, and `manus/figs/*.tex`
   (excluding `manus/stys/`).
3. **Deterministic scan (keys, bib hygiene, note resolution).** Run
   `python3 .agents/skills/stage-cite-auditor/scripts/cite_check.py scan` (Bash) from the paper
   root — adding `--section <in-scope-tex-path> ...` on a scoped run (filtering out any `\ref`-only
   table or figure not `\input` by the target section so assertion scope strictly matches Step 2).
   The script scans `manus/main.tex`, `manus/secs/`, `manus/tabs/`, and `manus/figs/*.tex`
   (never `manus/stys/` or `manus/figs/srcs/`), extracts every natbib/LaTeX citation command and
   `\nocite` after stripping TeX comments, checks `manus/bibs/reference.bib` for undefined keys,
   uncited entries, and all Principle 5 hygiene classes (`parse-error`, `duplicate-key`,
   `case-duplicate-key`, `duplicate-title`, `duplicate-doi`, `missing-required-fields`,
   `at-in-comment`, `manual-check-overlap`, `broken-note-link`, and advisory `arXiv-only`), and
   resolves reading notes across `notes/refs/refs_index.md`, `notes/refs/*.md` `bibkey:`
   frontmatter fallback, and `mates/MANIFEST.md`-registered `mates/*/metds/refs/**` (ignoring
   unregistered `mates/` files), grouping citing sentences by bibkey with note path and `depth:`.
   Exit 0 = clean scan, exit 2 = findings present, exit 1 = error (missing Python or unreadable
   input is a degraded check, §3.5: fall back to reading the files directly and note the
   degradation in the report).
4. **Audit assertions.** Whenever `cite_check.py scan` resolves any in-scope key to an imported
   note under `mates/*/metds/refs/`, run `bash execs/scpts/import.sh --verify` (Bash) first to
   verify every `mates/` ref file's disk SHA-256 matches `mates/MANIFEST.md`; a `tampered` or
   `missing` imported note cannot back an assertion (verdict `unverifiable`, routed to
   `stage-evid-curator check` as well as `stage-refs-curator`). Then, per in-scope citing sentence
   and per table data row carrying a `\cite` from Step 3's grouped output (fanning out in 5–8
   key-batched groups per Principle 6 past the threshold): extract the checkable content; note
   which kind of note backed each verdict (`notes/refs/` via index or frontmatter, or
   `MANIFEST`-registered `mates/` ref) and any seeded note's `depth:`; verdict per Principle 1,
   quoting the note line that supports or fails it.
5. **Scan for missing citations.** Read the in-scope `.tex` files for prior-work claims, first-use
   method and dataset names, and borrowed numbers with no `\cite` — each with location, and the
   matching bib entry when one already exists.
6. **Review hygiene.** Take Step 3's `## Bib hygiene defects` and `## arXiv-only entries` output
   over the whole bib, quote the offending entries, and check whether any arXiv-only entry's
   reading note records a published version (plus venue-naming inconsistencies across entries).
7. **File failures.** Append one `- [ ]` per undefined key, unsupported assertion, cited key
   with no note (its unverifiable sentences listed under it), tampered imported note, missing
   citation, and hygiene defect, and each seeded note with `depth: abstract-and-intro`, or a native
   note whose text records a read short of the §8.7 floor (Principle 1), that backed a verdict this
   run, supported ones included (one box per note, its sentences listed), to
   `tasks/cites_followups.md` under a `## <date>` heading using a machine-parseable prefix:

   `- [ ] [<verdict>] <file> | key=<bibkey-or-none> | <quote-or-detail> → <route>`

   (with the claim ID included when a ledger claim states the sentence). Routes: no note →
   `stage-refs-curator <DOI | arXiv id>` of the entry reads the paper into one; tampered imported
   note → `stage-evid-curator check`; a seeded note marked `abstract-and-intro`, or a native note
   read short of the floor → `stage-refs-curator <DOI | arXiv id>`, read properly this time;
   undefined key or missing citation → `stage-sect-drafter <section>`, or
   `stage-tabs-builder <table>` when it sits in `manus/tabs/` and `stage-figs-designer <figure>`
   when it sits in a figure caption, sets the `\cite` when the work already has an entry, else
   `stage-refs-curator <DOI | arXiv id | "title">` first, then that run; wrong sentence →
   `stage-sect-drafter <section>`, or `stage-tabs-builder <table>` when it sits in `manus/tabs/`
   (a caption, a cited row), or `stage-figs-designer <figure>` when it sits in a figure caption;
   bib repair → `stage-refs-curator tidy`, or `stage-refs-curator <DOI | arXiv id>` for an arXiv
   entry whose note records a published version.
   Match deduplication and closing by `(file, key, verdict)` rather than fragile line numbers: a
   re-run checks off items it can prove resolved and files only what has no open box for the same
   `(file, key, verdict)` (conventions §8.12). **A scoped run may never check off an out-of-scope
   assertion or missing-citation box**: only assertion/missing-citation boxes whose `<file>` lies
   inside this run's `\input` scope (plus whole-manuscript key-resolution and bib-hygiene boxes,
   which always run whole) may be closed here; out-of-scope open boxes stay untouched.
8. **Report.** Confirm the manuscript, bib, and notes read in this run have not changed, then run
   `python3 .agents/skills/stage-cite-auditor/scripts/cite_check.py snapshot` (Bash) from the
   paper root. Reserve `wkdrs/reports/CITES_<date>.md` exclusively for `scope: all`; write any
   scoped run (`SECTION`) to `wkdrs/reports/CITES_<date>_<scope-slug>.md` (lowercase
   alphanumeric/underscore/hyphen slug, e.g. `CITES_2026-08-05_02_related.md`) so a quick section
   check never overwrites today's whole-manuscript report (`mkdir -p` first). Copy
   `cite_check.py snapshot`'s `inputs_sha256:` line into frontmatter per Output (`inputs_sha256:
   unknown` if Python or the snapshot failed — degraded check, §3.5, never copy an older digest).
   After writing the report, run
   `python3 .agents/skills/stage-cite-auditor/scripts/cite_check.py check <report>` (and on
   `scope: all` runs, `--has-current-all` confirms a current whole-manuscript citation audit is on
   disk); a mismatch requires re-reading changed inputs and re-auditing, never merely refreshing
   the digest.
9. **Digest in chat.** Counts per check, worst findings first, tasks filed, the one
   next action.
10. **Commit (conventions §1).** One commit — `tasks/cites_followups.md` — subject naming this
    skill; nothing filed and nothing checked off → nothing to commit, say so. `wkdrs/` is never committed (conventions
    §10).

## Output

- `wkdrs/reports/CITES_<date>.md` (`scope: all`) or `wkdrs/reports/CITES_<date>_<scope-slug>.md`
  (scoped run) — output-table row: Audit reports, producer `stage-cite-auditor`,
  ephemeral, date in filename. Frontmatter `date:`, `scope:` (`all` for the whole manuscript,
  otherwise the resolved section), `inputs_sha256:` (from `cite_check.py snapshot`, conventions
  §8); sections: `## Verdict` (keys checked / undefined; assertions supported / unsupported /
  unverifiable; missing-citation and hygiene counts; `import.sh --verify` state when imported
  `mates/` notes were used), `## Keys` (undefined with locations; uncited entries),
  `## Assertions` —
  `| Where | Assertion | Key | Note | Verdict |` (the Where cell adds the claim ID when a ledger
  claim states the sentence; the Note cell names the file, origin, and, for a seeded note, its
  `depth:`, or for a native note read short of the §8.7 floor, `read short of floor`),
  failures first, `## Missing citations`,
  `## Bib hygiene` (entries quoted), `## Tasks filed`.
- `tasks/cites_followups.md` — one checkbox per item Step 7 files, under a dated heading: the durable
  outcome.
- The manuscript, `manus/bibs/reference.bib`, `notes/refs/`, and the ledger are read-only here —
  flags and routes are the entire product.
- Provenance (conventions §8): every artifact this run writes under `notes/`, `tasks/`, `cycls/`, or `wkdrs/reports/` carries `model_id:` — this session's model id, verbatim — and one appended `model_trail:` entry for this run. Nothing under `manus/` or `mates/` carries either, and neither does `cycls/<cycle>/venue.yml`.
