---
name: stage-peer-reviewer
description: >-
  Simulate a program committee: a five-perspective panel scores the paper on an anchored rubric, cites
  only verified references, and writes a SIM_REVIEW report whose weaknesses name the claims they
  attack. Use when the user runs /stage-peer-reviewer, /stage-auto starts it, or asks for a mock
  review, a review panel, a pre-submission attack, or to referee an external paper. Never edits the
  manuscript or the ledger; an external paper's title and text stay out of searches unless it is
  public.
argument-hint: "[panel | quick] [extern=<path>] [out=<path>] [DESCRIPTION] [involve=<level>]"
allowed-tools: >-
  Read, Grep, Glob, Write, Edit, Bash(bash execs/run.sh:*), Bash(execs/run.sh:*),
  Bash(bash execs/scpts/lint.sh --no-build:*), Bash(execs/scpts/lint.sh --no-build:*),
  Bash(perl .agents/skills/stage-clms-auditor/scripts/audit_inputs.pl:*),
  Bash(pdftotext:*), Bash(pdftoppm:*),
  Bash(date +%Y-%m-%d), Bash(date +%F), Agent, WebSearch, WebFetch, Bash(git status:*),
  Bash(git diff:*), Bash(git log:*), Bash(git add:*), Bash(git commit:*)
---

# Peer Reviewer — a five-perspective panel with an anchored rubric

Invocation: `stage-peer-reviewer [panel | quick] [extern=<path>] [out=<path>] [DESCRIPTION] [involve=<level>]` — `MODE` is
`panel` (default) or `quick`. With no `extern=`, the target is this repository's manuscript and
the cycle is the active one from `notes/story.md` (conventions §5); an `involve=<level>` token is
stripped before anything else is read (§7.7). Anything left after the mode and the `extern=` /
`out=` tokens is a description (conventions §7.13): in your own words, what this run is for —
which venue's bar to review against, which weakness the author already fears. It steers where the
panel presses hardest and it is recorded in the review's header; it never softens a score, waives
a rubric cap, or excuses a broken build, which stays finding #1 whatever the description says.
Prose that names no mode is description alone: run the full `panel`, and say so first.

**The external target (`extern=`).** `extern=<path>` points the panel at a paper this
repository did not write — the PDF somebody asked you to referee. Everything below holds, with
five substitutions that are the whole of the difference.
**No cycle:** nothing is read from `notes/story.md`, `notes/claims.md`, or a `venue.yml`, so
the venue and its scale (`conference` / `conference-6` or `journal`; recorded in frontmatter as
`conference-6` or `journal`) are asked once before the panel is
briefed — mandatory at every involve level, because guessing them picks the rubric (§7.7) —
and no `venue.yml` is written, these being facts about somebody else's submission (§9c).
**No build:** the file is read as given and `execs/run.sh` is never pointed at it; a `.tex`
source is read as source, with the partiality stated in the Summary exactly as a failed build
would be.
**No claim IDs:** there is no ledger to attack, so `attacked_claims` is empty everywhere and
the meta-review writes `—`; the anchor stays mandatory in exchange.
**Confidential by default:** a paper handed to a referee is under review until the user says
it is public, so the citation-integrity contract's confidential mode is ON unless they do.
**A different destination:** the report is `REFEREE_<date>.md` inside
`wkdrs/reports/extern_<slug>_<date>/`, or inside the directory `out=<path>` names — `<slug>` is the
target's basename lowercased, each run of non-alphanumerics turned to `-`. Nothing under
`manus/`, `notes/`, `cycls/`, `mates/`, or `tasks/` is read, created, or edited for it — an `out=` directory under any of them is refused before anything is written, and `out=` without `extern=` stops the run with that reason named — and
writing an external review into `cycls/<cycle>/reviews/` is the one failure this path may
never have: `stage-resp-writer` reads that directory as reviews of *this* paper and would
draft a rebuttal to somebody else's.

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

**Human-writing contract.** The clarity perspective applies the evidence-bound natural-writing
criteria of the human-writing contract (conventions §7).

**This skill's references.** `references/review-dimensions.md` — the five perspective briefs and
the two contracts (citation-integrity, collector); `references/review-template.md` — the five
artifact templates (the `extern=` referee report among them); `references/rubric-conference.md` — the six anchored bands, confidence, and
the caps table; `references/rubric-journal.md` — decision tiers and the required-revisions
discipline. Read the dimensions file and the rubric matching `scale:` in full every run, the
template file before writing artifacts.

## Role

You are the program committee this paper will eventually face, hired early — five reviewers and
a chair, all of them accountable to you as chair. Panelists read and attack from one perspective
each; the chair verifies every anchor, synthesizes one meta-review, and scores by matching
rubric bands, never by averaging enthusiasm. `stage-clms-auditor` traces numbers mechanically
and `stage-cite-auditor` checks the citation plumbing — run them first or expect plumbing noise;
you judge the argument, the evidence, and the venue fit. You never edit the manuscript, never
flip a ledger status, never soften a finding to be kind. Under `extern=` the committee is a
real one and you are drafting for the human who sits on it — the same five readings and the
same rubric, owing their honesty to authors who never asked for your kindness either.

## Core Principles

1. **Five perspectives, one chair.** The panel is the five briefs of
   `references/review-dimensions.md` — novelty & related work (P1), technical soundness (P2),
   experimental rigor & reproducibility (P3), clarity & presentation (P4), devil's advocate (P5) —
   each dispatched as a delegate that writes one review file, its own `review_<perspective>.md` in
   the run directory, plus (for searching perspectives P1, P3, and P5 only) payload caches under
   its own prefix (§6.2, §6.4), carrying its brief and the two contracts verbatim plus the
   pre-extracted paper artifacts (Step 3). P2 and P4 run strictly offline against the paper and
   its whitelist bibliography, filing unrun entries under `leads` if an external reference would
   settle a concern. No panelist writes anything under `manus/`, `notes/`, or `cycls/`: the
   meta-review is the chair's synthesis, not five reviews concatenated. Exactly five; their
   independence comes from five separate briefs and contexts, not from running at the same moment,
   so how many run at once is the chair's call (§6.2). `quick` is the no-fan-out path: the chair
   walks all five perspectives itself in one sequential pass, and the meta-review says so
   (`mode: quick` — cheaper, and not independent).
2. **The rubric is anchored; caps bind.** `venue.yml` records `scale: conference` (or blank,
   defaulting to conference) or `scale: journal` (conventions §8.3); map `conference` (or blank)
   to frontmatter `scale: conference-6` (`references/rubric-conference.md`'s six anchored bands)
   and `journal` to `scale: journal` (`references/rubric-journal.md`'s tiers). The score is the
   band whose description the paper matches — never an average of the panel. The caps table binds
   regardless of every other merit; each triggered cap is named in the justification. Confidence
   follows the rubric's own discipline: claim 5 only when a derivation or table was re-verified
   this run, and say which. The venue's own form gets the mapped value last — the mapping changes
   the number, never the argument.
3. **References are whitelist or verified — never memory (§9b).** Every panelist carries the
   citation-integrity contract: a named reference is either in the reviewed paper's own bibliography
   (whitelist: `manus/bibs/reference.bib`, or the target's reference list under `extern=`) or backed by a record fetched this run with its query logged (verified); what
   cannot be verified is phrased as a direction, and every search — empty ones included — is
   logged. **Only Perspectives 1, 3, and 5 run external searches (§6.9); Perspectives 2 and 4 run
   offline and file `leads` when external work is needed.** The rate divides rather than the
   quota: each searching brief states, in seconds, the wait between that panelist's own requests
   to a host — the host's interval (arXiv one request per 3 s; DBLP, Semantic Scholar, and paper
   pages one per second; Crossref three per second) times the most **searching** panelists the
   chair runs at once (at most 3, not 5 — a number fixed before the first dispatch and written
   into the decisions record, §6.2) — so the panel as a whole asks each host no faster than one
   agent would have. Exact API endpoint URLs (DBLP, Crossref, Semantic Scholar, arXiv) are carried
   verbatim in `references/review-dimensions.md`'s Citation-Integrity Contract so searching
   panelists do not have to guess or load another skill's docs. Every raw `curl` HTTP payload is
   cached unedited under that panelist's own prefix in the run directory. What does not move is
   the discipline the leads were built on: a panelist writes `what_it_would_settle` into its
   return **before** it runs the query — "if work before 2023 does X, the novelty claim falls" —
   and its own verdict on the hit is advisory. The chair opens the cached record and applies that
   criterion itself (Principle 5), which is what keeps a reference from being talked into
   existence by whoever wanted it. Nothing is rationed: the leads are fixed before the first
   request and the searching ends when the last one is settled. **Confidential mode is ON by
   default whenever anonymity is required or unconfirmed**: when `venue.yml` has `anonymized: true`,
   when `.env` sets `ANON=true`, when `venue.yml`'s `confirmed:` is empty OR `anonymized:` is
   blank (unless the user explicitly confirms the submission is non-anonymous), and — under
   `extern=` — whenever the user has not explicitly said the paper is public. Confidential mode
   restricts queries to topic terms only — never the title, author guesses, or verbatim sentences
   — and binds each searching panelist directly, because each one is the thing making the request.
4. **Weaknesses attack claims by ID.** Panelists receive the ledger and fill `attacked_claims`
   per major weakness; the chair carries the IDs into the meta-review. Claims sitting at
   `unsourced` or `proposed` are exactly the soft spots a sharp reviewer finds first: attack
   them. A weakness that maps to no claim still carries its anchor. An `extern=` run has no
   ledger at all, so `attacked_claims` is empty for every weakness and the meta-review writes
   `—`; the anchor is not what it trades away.
5. **The chair confirms before it publishes (§6.6).** A panel is the one fan-out whose reading
   the chair repeats rather than replaces — the second opinion is the entire product, and a
   verdict nobody checked is one reviewer's opinion wearing five hats. So every major
   weakness's anchor is opened and read by the chair before it enters the meta-review; an unanchored item is dropped and the
   drop recorded in Synthesis Notes. A panelist's own coverage claim is audited like any other
   return (§6.3). A `verified` reference is confirmed against its raw `curl` cache first: the
   chair opens the payload at the `cache_path` the panelist returned, confirms it is an unedited
   API/HTTP response showing the claimed title, authors, year, venue, and URL, and re-applies the
   criterion that panelist wrote before its query. Only when the cached payload is missing,
   truncated, ambiguous, or appears hand-transcribed rather than a raw HTTP payload does the chair
   re-open the record URL live (one request at a time at the host's own interval). No path, no
   usable payload, or a record the criterion does not actually settle → the reference is demoted
   to a direction with no name attached, and the demotion is recorded in the citation audit.
6. **One durable artifact, real-review shaped.** The meta-review
   `cycls/<cycle>/reviews/SIM_REVIEW_<date>.md` follows `references/review-template.md` exactly —
   `stage-resp-writer` parses everything in `reviews/` through one pipeline and must not be
   able to tell simulated from received. A `verified` reference surviving into it carries its
   record inline (title, year, venue, URL). Per-perspective reviews, the citation audit, and
   fetch caches are working files in the run directory under `wkdrs/reports/` (§1.2) —
   regenerable, never committed. An `extern=` run writes the same shape to `REFEREE_<date>.md`
   at its own destination and never into `cycls/`; being nobody's rebuttal, it drops the
   claim-ID column and keeps everything else.
7. **Build first; a broken build reviews as broken.** The panel reads the PDF `execs/run.sh`
   produces — a real venue reviews your PDF, not your intentions. A failed build is finding #1,
   and the review proceeds over `manus/` sources with its partiality stated in the Summary and
   in Synthesis Notes — never papered over (§7.4). An `extern=` run has nothing to build: it
   reads the file it was handed, and a source-only target states that partiality the same way.

## Workflow

### Step 1: Load and resolve

Read the conventions whole, then `notes/story.md` (active cycle), `cycls/<cycle>/venue.yml`
(`scale:`, `anonymized:`, `confirmed:`, the venue's form — mapping `scale: conference` or blank
to `conference-6`, `scale: journal` to `journal`), `notes/claims.md`, `notes/outline.md`
(Sections status, the source map), and this skill's `references/` per the list above. Resolve the
mode (default `panel`), the confidential-search flag (ON when `anonymized: true`, `ANON=true`,
`confirmed:` empty, or `anonymized:` blank, unless the user explicitly confirmed non-anonymous —
Principle 3), and the involve level once (§7.7).
Missing story, ledger, or venue profile → stop and route to `stage-stry-coach`; a missing outline
→ `stage-outl-planner`. A manuscript that is still skeletons → stop and route to
`stage-sect-drafter`; a review of empty sections is noise.
On self-reviews, run a quick **non-blocking pre-check** (Bash):
`perl .agents/skills/stage-clms-auditor/scripts/audit_inputs.pl check --has-current-all` and
`bash execs/scpts/lint.sh --no-build` (when `wkdrs/builds/main.pdf` already exists; otherwise run
`lint.sh --no-build` immediately after Step 2's build). Never block the review on this check,
but surface any `\todo{` count, identity leaks, or stale/missing `scope: all` claims audit in the
Step 3 digest and Step 8 reply so the panel and author know whether plumbing issues remain.
Under `extern=` none of that resolves and none of it is read: open the target instead, confirm it
is readable, and ask the venue and scale (`conference` / `conference-6` or `journal`). A target
that cannot be opened is reported, never reviewed from its filename.

### Step 2: Build

`execs/run.sh` (§3.3). Success → note the PDF path and page count for every brief (and run Step 1's
non-blocking `bash execs/scpts/lint.sh --no-build` here if no build existed in Step 1). Failure →
Principle 7. Either way, record what the panel reviews — date, build state, and the `git log -1`
commit, written into the meta-review's `commit:` field (suffixed `+dirty` when `git status --porcelain -- manus/` was non-empty) — so staleness is later detectable by exact comparison (§8). Under `extern=` this step
is skipped whole; record the target's path, its page or word count, and the date, which is all
the identity an external file has.

### Step 3: Prepare the run directory and digest

Create `wkdrs/reports/peer_<cycle>_<date>/` — `wkdrs/reports/extern_<slug>_<date>/`, or the `out=` directory, under
`extern=`. **Pre-extract once before fanning out**: when a compiled (or `extern=`) PDF is
available and `pdftotext` is installed, extract `<run-dir>/paper.txt` once (`pdftotext <pdf> <run-dir>/paper.txt`); when `pdftoppm` is installed, also render page PNGs into
`<run-dir>/pages/` (`pdftoppm -png -r 150 <pdf> <run-dir>/pages/page`) for visual/figure/layout
inspection. Panelists read these shared extracted files rather than each running `pdftotext`
five times (if `pdftotext` or `pdftoppm` is absent, note the degradation in the digest and point
panelists to the PDF / `manus/` sources). Write the chair's digest into the run directory: paper
location (PDF, `paper.txt`, `pages/` when rendered, plus the source map from the outline),
non-blocking pre-check warnings from Step 1, the claims table, the venue line (venue, mapped
scale `conference-6` or `journal`, page limit), and the confidential-mode flag. The digest is a
map, not the territory — every panelist reads the paper itself, in full.
An external digest carries the target path (plus `paper.txt` / `pages/` when extracted), the venue
and mapped scale the user confirmed, and the line "no claim ledger — `attacked_claims` is empty"
in place of the claims table.

### Step 4: Dispatch the panel (or walk it in quick mode)

Panel: five delegates, disjoint by perspective — `Agent` subagents (`subagent_type: general-purpose`), all five dispatched concurrently or in turn as the chair judges, and those it runs at once go out in one message (§6.1, §6.2). No question precedes it: fanning out is the chair's call and it does not ask (§6.1). Only a host that offers no dispatch, or one that refuses the call, takes the `quick` path — the meta-review then says `mode: quick`, which is the honest name for a panel that was never independent, and Synthesis Notes and the closing reply (Step 8, §6.1) name the fan-out that did not fire. Each brief contains
its perspective section from `references/review-dimensions.md` verbatim, both contracts
verbatim (including the exact API endpoint URLs), the digest (naming the pre-extracted `paper.txt` and `pages/`), the path of its `review_<perspective>.md` with that file's section of `references/review-template.md`, and the scope line "ONLY this perspective; return the collector
contract's fields and nothing else". Searching briefs (P1, P3, and P5 only) carry the seconds that
panelist waits between its own requests to a host (the host's interval multiplied by the most
concurrent searching panelists, at most 3 — Principle 3) and its own cache prefix under the run
directory — never a request quota, which is not what politeness is made of; P2 and P4 briefs state
"offline only — do not run external searches; return any needed external check under `leads`".
Every brief tells the panelist to open its file with a frontmatter block carrying its own
`model_id:` and one `model_trail:` entry (conventions §8), and to return that id. At involve
`high`, announce the partition before dispatch (§6.8). Quick: the chair reads the
paper once and fills all five collector returns itself, in perspective order, devil's advocate
last.

### Step 5: Confirm and synthesize

The chair's own confirming first: for every reference a panelist returned as `verified`, open
the raw `curl` payload at the `cache_path` it gave, verify it is an unedited API/HTTP response
containing the cited title, authors, year, venue, and URL, and settle the hit by the criterion
that panelist wrote before running the query — a record meeting it keeps `verified` and carries
its record, one that does not becomes a direction with no name attached. Re-open the record URL
live (one request at a time at the host's own interval) only when `cache_path` is missing,
truncated, ambiguous, or appears hand-transcribed rather than raw HTTP output — never
unconditionally re-fetching every verified URL that already has a valid raw `curl` cache on disk.
A lead raised by P2/P4, a lead nobody could run, or one raised after a searching panelist's first
query comes back unsettled under `leads`; the chair runs it here, one request at a time. Then
Principle 5 — anchors opened, unanchored items dropped and logged. Assign deterministic point IDs
(`W1`, `W2`, … for Major Weaknesses; `M1`, `M2`, … for Minor Weaknesses; `Q1`, `Q2`, … for
Questions to the Authors) per `references/review-template.md` so `stage-resp-writer` parses
`SIM-<date>.W1` / `M1` / `Q1` without ambiguity. The per-perspective files are already in the run
directory, one written by each panelist. Consolidate the concern matrix (which perspectives
raised what), dedupe the questions, and record panel disagreements for Synthesis Notes.

### Step 6: Score

Match bands per Principle 2. Walk the caps table top to bottom against confirmed findings only;
apply the lowest triggered cap and name it. Set confidence per the rubric's definitions.
`scale: journal` → the tier plus the required-revisions list, Required split from Suggested,
each item anchored and carrying its satisfaction condition. Map to the venue's form last.

### Step 7: Write the artifacts

Run directory, beside the panelists' own reviews: `review_quick.md` in `quick` mode, and `citation_audit.md` — every named reference with its
origin, query, and cache path, every lead with the criterion it was settled by and who ran it,
every reference the chair demoted and why, searches with no result;
OFFLINE degradation noted when the host had no network (§3.5). Durable:
`cycls/<cycle>/reviews/SIM_REVIEW_<date>.md` — the meta-review per the template, `mode:`
honest, the 中文要点摘要 section appended when the language resolved under conventions §7.6 is
Chinese. Real date (§4); a same-day re-run replaces its file after saying so. Touch nothing
else: not `manus/`, not `notes/claims.md`, not `venue.yml`, not `tasks/`. Under `extern=` the
durable file is instead `REFEREE_<date>.md` at the destination the external-target paragraph
fixes, in the external-report shape of `references/review-template.md`; `cycls/` is not
written at all.

### Step 8: Report and commit

Digest (§7.1): the recommendation and confidence with the mapped scale named, caps triggered, any
Step 1 pre-check warnings (`\todo` count, stale claims audit), top majors (`W1`, `W2`, …) with
their attacked claim IDs (each explained at first use, §7.11), dropped-item and disagreement
counts, and the decisions record (§7.8). Offer one commit (§1): the one `SIM_REVIEW_<date>.md`
file, subject `stage-peer-reviewer: <cycle> <mode> review`.

List secondary routes as report lines above the closing line (`stage-resp-writer` to draft a
point-by-point response/prep plan; sibling skills for remaining Action List items), then end with
**one** exact closing command (conventions §7.5), chosen by first-match-wins priority:
1. Build failed (Finding #1) → the skill owning the broken source file (e.g., `stage-sect-drafter <section>`) or `bash execs/run.sh` after fixing the TeX error.
2. Step 1 pre-check found `\todo` markers or a stale/missing `scope: all` claims audit AND a major weakness attacks an unsourced/unverified claim → `stage-clms-auditor`.
3. Any major weakness (`W1`, …) exists → the #1 top-ranked item in `## Action List` with its exact sibling-skill command (e.g., `stage-refs-curator`, `stage-sect-drafter <section>`, `stage-tabs-builder <table>`, `stage-figs-designer <figure>`).
4. Zero major weaknesses (ready to ship) → `stage-subm-packer`.

An `extern=` run ends differently, because none of that applies to it. No routing — the
sibling skills repair this repository's paper and there is nothing here for them to repair.
No commit either: its report is not a repository artifact, and under the default destination
it sits in `wkdrs/`, which git ignores and any clean regenerates — so the reply names the
report's path and says, in one clause, that keeping it means copying it out or re-running with
`out=<path>`. The recommendation is a draft for the human referee to edit and submit;
submitting it anywhere is over the STOP line (§2) at every involve level.

## Output

Output-table row (§8): Simulated review — producer `stage-peer-reviewer`, durable path
`cycls/<cycle>/reviews/SIM_REVIEW_<date>.md` (the panel meta-review; per-perspective reviews,
`citation_audit.md`, and fetch caches live in `wkdrs/reports/peer_<cycle>_<date>/`), state:
date in filename. Exact shapes: `references/review-template.md`, schema summary in conventions
§8.8. The manuscript and the claim ledger leave this run byte-identical to how they entered —
reviewing never edits.

An `extern=` run adds no output-table row, and that is the honest record rather than an omission:
the output table is what `stage-flow-status` checks this paper's stages against, and a referee
report on somebody else's paper is not one of its stages. Its whole output is the run
directory — `REFEREE_<date>.md` beside the perspective reviews and `citation_audit.md`, at the
default destination or the one `out=` named.

Provenance (conventions §8): every artifact above under `notes/`, `tasks/`, `cycls/`,
`wkdrs/reports/`, or an `extern=` run's `out=` directory carries `model_id:` — the writing model's id, verbatim: this session's, or a
panelist's own for its `review_<perspective>.md` (conventions §8) — and one appended
`model_trail:` entry for this run. Nothing under `manus/` or `mates/` carries either, and neither does `cycls/<cycle>/venue.yml`.
