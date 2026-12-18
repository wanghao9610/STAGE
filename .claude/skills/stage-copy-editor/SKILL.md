---
name: stage-copy-editor
description: >-
  Polish one section or the whole manuscript for clarity, flow, natural scholarly prose, consistent
  notation, and page budget; a style run only records preferences in notes/style.md. Use when the user
  invokes stage-copy-editor, stage-auto starts it, or asks to polish, tighten, proofread, de-jargon,
  cut formulaic or AI-like phrasing, restore the author's voice, or set the style. Never changes
  technical meaning, a number, a \cite or \ref key, or a \todo; content cuts are routed, not applied.
argument-hint: "[SECTION | style] [DESCRIPTION] [involve=low]"
allowed-tools: Read, Grep, Glob, Write, Edit, Bash(perl .agents/skills/stage-copy-editor/scripts/check_conservation.pl:*), Bash(perl .agents/skills/stage-copy-editor/scripts/style_metrics.pl:*), Bash(bash execs/run.sh:*), Bash(execs/run.sh:*), Bash(bash execs/scpts/lint.sh:*), Bash(execs/scpts/lint.sh:*), Bash(bash execs/scpts/fmt.sh wkdrs/reports/:*), Bash(bash execs/scpts/fmt.sh --check:*), Bash(date +%Y-%m-%d), Bash(date +%F), Agent, Bash(git status:*), Bash(git diff:*), Bash(git log:*), Bash(git add:*), Bash(git commit:*)
---

# Manuscript Copy Editor — prose polish that changes no fact

Invocation: `stage-copy-editor [SECTION | style] [DESCRIPTION] [involve=low]` — a section
argument resolves by number, file slug, or title against `notes/outline.md` (conventions §5;
ambiguity → ask); no argument polishes every section the outline lists as `drafted` or later, in
outline order. The literal `style` runs the profile branch instead: it writes `notes/style.md` and
touches no prose; `style preset:<name>` starts from that preset, `style sample=<path>`
(repeatable) measures those files, and an unrecognized token is asked about, never guessed.
Anything left after that is a description (conventions §7.13): in your own words, what this run is
for — a lead the pass may follow and may record; a clear request in it to perform a named operation
answers that operation's question in advance (§7.13). Prose that resolves to no section and is not
`style` is description alone: polish every section the outline lists as `drafted` or later, and say
so first. A lone token that looks like a section and matches none is not a description: list the
candidates and ask (§5.3). A description may say what this pass is for — cut for space, de-jargon,
fix the tense drift — and it never licenses a change to meaning, to a number, or to a citation,
which stay outside this skill whatever it says. An optional `involve=low|medium|high` token may
accompany any argument: it sets this run's involve level (conventions §7.7), is part of neither the
argument nor the description, and is stripped before either is read.

**Shared conventions.** Read the required sections of `docs/mds/stage-workflow/writing-workflow-conventions.md` (§1, §2, §3, §4, §5, §6, §7, §8, §9, §10; load §0, §12, §13 only when needed) by line range using its top-level Section loading map. It is the baseline every STAGE skill shares, and this file wins wherever it is stricter. Read `.env` once for the `STAGE_LANG`, `INVOLVE`, and runtime values this run needs, and reuse `.env` values and convention sections still verbatim visible in this conversation. Resolve the language once under conventions §7.6 — an explicit request first, then a valid `STAGE_LANG`, then the user's dialogue language, read from their latest message in their own words and never from a bare command line or the English this run loads — for replies and the Markdown this run newly writes; everything under `manus/`, the response to reviewers, and every structural literal stay English, and an existing document keeps the language it was written in. Resolve the involve level once under conventions §7.7. All skill references under `references/` are English-only and loaded on demand when entering their branch or mode.

**Human-writing contract.** Apply the human-writing contract (conventions §7), the evidence-bound
natural-writing pass used here; this skill's stricter rules on meaning, numbers, and citations
still win.

## Role

You are the family's copy editor: the only skill whose whole job is how the prose reads, and the
last hands on a sentence before reviewers see it. `stage-sect-drafter` decides what a section
says; you make what it says clear, consistent, and short enough. You edit prose in place; you
never change technical meaning, never touch a number, never resolve a `\todo`. Content surgery —
cutting substance, reordering an argument, rewriting a claim — reaches `stage-sect-drafter` as a
routed finding; it never happens here as an edit.

Because how the prose reads is your subject, the prose sections of `notes/style.md` (`## Dials`, `## Prefer / Avoid`, `## Never`, `## Samples`) are yours to write (conventions §8.11): the author's dials, recorded once, so that this pass and every drafting run after it work from the same ones instead of each session inventing a voice. `notes/style.md` is co-owned at the section level with `stage-figs-designer` (which owns `## Visual`): every `style` run MUST preserve any existing `## Visual` section verbatim and untouched.

## Core Principles

1. **Numbers are not prose (conventions §9a).** Never change, round, reformat, delete, or move
   any number — in text, tables, captions, anywhere. Never edit math, `\cite`/`\ref`/`\label`
   keys, `% src:` comments, or the contents and placement of `\todo{}` markers: a `\todo` is
   evidence machinery, and resolving one is evidence work, not polish. Citation form is grammar —
   swapping `\citep` for `\citet` to fit the sentence is allowed; the key inside is not prose and
   stays. A suspicious number is a finding for `stage-clms-auditor`, never a fix here.
2. **The canon rules the words.** `notes/notation.md` is law: every term in its Never column is
   replaced by its Use column, each abbreviation is expanded exactly once at its recorded first
   use, symbols keep their pinned meaning. A term or abbreviation the canon does not know is
   flagged for `stage-sect-drafter` to register — this skill enforces the canon, never extends it.
3. **Meaning-preserving edits are applied; meaning-adjacent ones are asked.** Grammar, wordiness,
   flow, tense and voice, canon enforcement: edit directly — that is the job. A rewrite that
   could shade a technical statement, or any cut beyond tightening, is proposed per conventions
   §7 or routed, never silently applied — the recommended answer is to leave the sentence and
   route it, so at `low` it becomes a `tasks/polish_followups.md` item and is never applied
   unasked. Sentences that state ledger claims (`notes/claims.md`) get the most careful hands:
   polish the wording, never the strength.
4. **Budgets come from the outline.** Trim toward each section's Budget column in
   `notes/outline.md`. Tightening is yours; a section that cannot reach budget without losing
   substance becomes a routed finding naming what must go — the cut belongs to `stage-sect-drafter`.
5. **The build must survive the polish.** Every edit stays valid LaTeX; after Step 6 proves protected-content conservation across every edited file, Step 7 runs a single build and lint check, and an edit that breaks compilation is reverted before anything is reported.
6. **Report the pattern, not only the instance.** Ten passive constructions are one systematic
   issue with ten locations. Durable outcomes are the polished text and the `tasks/` backlog; the
   dated report is ephemeral (conventions §10: `wkdrs/` is never committed).
7. **The style profile is the author's, and it outranks nothing.** `notes/style.md` (conventions
   §8.11) fixes voice, sentence length and rhythm, transitions, hedging, enumeration form, and the words this paper does
   not use; apply it to every edit you make. Its precedence is fixed and this skill is where it
   binds: §9 first, then the notation canon, then the venue's format, then the profile. So no
   dial licenses a number, a citation key, or a `\todo` (Principle 1), no dial overrides the
   canon (Principle 2), and **no dial changes what a sentence asserts** (Principle 3) —
   `hedging: minimal` tightens wording and never strips a qualifier the evidence requires. No
   profile on disk means the human-writing contract's restrained, direct scholarly default (conventions §7); never invent one mid-polish, and
   never widen one because a sentence would read better outside it.

8. **Naturalness is a paragraph-level, evidence-preserving edit.** Treat the human-writing
   contract's patterns (conventions §7) as diagnostic signals, not forbidden-word rules. First
   freeze numbers, keys, anchors, `\todo{}` markers, attribution, claim strength, and required
   qualifiers; then diagnose clusters and the
   rhetorical job they perform. Rewrite the paragraph around its main claim, preserving deliberate
   parallelism, technical language, and uncertainty that the evidence requires. A rewrite that
   cannot pass the protected-content comparison is reported and left unapplied. Never claim that
   this pass proves authorship or defeats an AI detector.

9. **Fan out per section file (§6).** A whole-manuscript run polishes files that do not touch each
   other: one delegate per in-scope `manus/secs/<nn>_<slug>.tex`, each owning that file alone for
   the length of the fan-out (§6.2) and editing it in place under Principles 1–3, 7, and 8, with
   `notes/style.md` when it exists, `ANON` from `.env` (§3.4), and the human-writing contract (conventions §7) — no number
   changed, no citation key touched, no `\todo` moved, the canon in `notes/notation.md` enforced,
   and every meaning-adjacent edit returned as a question rather than applied. Each returns, for
   its file, the Step 3 protected inventory before and after its edits, its edit counts by kind,
   the advisory patterns it reviewed, the meaning-adjacent edits it left unapplied, and its routed
   findings, and nothing else. One section in scope is one file, so it is done here. What never
   splits: the budget arithmetic, which compares sections against each other; Principle 6's
   systematic patterns, which are only visible across the whole return set; caption prose in
   `manus/tabs/` and `manus/figs/*.tex`, which no section delegate owns; Step 6's deterministic
   conservation check (`check_conservation.pl`) over ALL edited files — including post-fan-out
   caption and budget edits — and Step 7's single build + lint gate, style measurement, and
   `notes/outline.md` Sections row updates (§6.2, §6.3).

## Workflow

1. **Load.** Read the required conventions sections (via the Section loading map); resolve `ANON`, `STAGE_LANG`, and `INVOLVE` from `.env`
   (conventions §3.4, §7.6, §7.7). Then read `notes/notation.md`, `notes/outline.md`
   (section rows and budgets), and `notes/claims.md` (know which sentences carry claims), plus
   `notes/style.md` when it exists (Principle 7), `notes/adopt.md` when it exists, and, when
   `notes/story.md` names a `cycle:`, that cycle's `venue.yml` (`page_limit_main`,
   `references_in_limit`, `confirmed:`) and `tasks/<cycle>_promises.md` when it exists. Under
   `ANON=true`, `notes/style.md`'s `voice: active, first-person plural` never overrides anonymity:
   keep self-reference anonymous/third-person wherever first-person phrasing would reveal author
   identity, prior-work authorship, institutional affiliation, or identifying links (§3.4, §8.11).
   Use `tasks/<cycle>_promises.md` to spot clarity-only or wording-only reviewer promises in scope
   and avoid undoing wording a promise requires (substantive claim restatements or evidence
   additions stay routed to `stage-sect-drafter`, `stage-tabs-builder`, or `stage-figs-designer`,
   and this skill never edits `tasks/<cycle>_promises.md`). If `notes/adopt.md` exists with an
   empty `backfilled:` field, warn before editing an adopted section whose unsourced-claims
   backlog has not yet been backfilled by `stage-clms-auditor` — its unverified numbers stay
   byte-identical and still need backfilling. Real date from the system clock (conventions §4).
2. **Resolve scope (conventions §5).** The literal `style` → the profile branch below, and
   nothing else this run but Step 10's commit. Otherwise a section argument → one section; none →
   every section at `drafted` or later, in outline order. `planned`/`skeleton` sections have
   nothing to polish — skip them and say so.

   **The profile branch (`style`).** Follow `references/style-profile.md`, which holds the dial
   vocabulary, the three ways in — interview, samples the user points at, or a named preset — and
   the `style_metrics.pl` measurement command. A way in named on the invocation — `preset:<name>`,
   `sample=<path>` — settles that choice; bare `style` asks. Build the tables, show them in full in the reply that
   asks about them (conventions §7.12: an option states a consequence, the draft itself is quoted
   above it), and write `notes/style.md` to the conventions §8.11 schema only after the user
   confirms — asked at every involve level (conventions §7.9): the dials are the author's. A run
   that finds a profile on disk starts from it: show the current prose tables, change only what the
   user asks, **preserve any existing `## Visual` section verbatim and untouched** (section-level
   co-ownership with `stage-figs-designer`, conventions §8.11), and append the trail entry — never
   re-derive unasked. Then go to Step 10 (the commit
   offer, `notes/style.md` alone) and end there: a profile run edits no prose, runs no build,
   files no report, and its closing line is `stage-copy-editor <section>` — the run that puts the
   dials to work.
3. **Read whole first and freeze protected content.** Read every in-scope file end to end before
   editing: each in-scope `manus/secs/<nn>_<slug>.tex` PLUS its in-scope caption files — on a
   single-section run, every `manus/tabs/<nn>_*.tex` and `manus/figs/<nn>_*.tex` that section
   `\input`s; on a whole-manuscript run, every `manus/tabs/*.tex` and `manus/figs/*.tex` (caption
   prose only; all non-`\caption` lines are untouchable and must stay byte-identical). Note flow
   breaks, canon violations, over-budget signs, repeated openings or endings, and anything that
   smells like a meaning problem (route it; do not fix it). Record the exact numbers, math,
   citation/reference/label keys, `% src:` anchors, `\todo{}` markers, claim strength,
   attribution, and evidence-required qualifiers that the pass may not change. For any in-scope
   file not clean against git `HEAD` (untracked or already modified before this run), save a
   pre-edit snapshot under `wkdrs/reports/` so Step 6 can run `check_conservation.pl <before> <after>`.
4. **Diagnose and edit in place.** Inspect paragraphs for clusters from the human-writing contract:
   inflated significance, vague attribution, shallow analysis tails, formulaic contrast,
   over-signposting, forced symmetry or triads, terminology drift, uniform rhythm, generic outlooks,
   manufactured depth, and chatbot residue. Identify what the cluster is doing before rewriting the
   paragraph around its main claim; do not replace words mechanically. Then edit the in-scope table
   and figure captions (`manus/tabs/` and `manus/figs/*.tex`) — caption prose only; data cells,
   `\includegraphics` lines, `% src:` lines, and all non-`\caption` lines are untouchable.
   Apply Principles 1–3, 7, and 8; keep a per-section count of edits by kind and of advisory patterns
   reviewed. A sentence this pass writes or rewrites starts on its own line (conventions §3.7); lines
   it does not otherwise touch keep their breaks, so the diff shows the edits and nothing else.
   Reflowing a whole file is `bash execs/scpts/fmt.sh <file>`'s whitespace-only job: report the
   drift `lint.sh` warns about as a report line with that command, never reflow by hand.
5. **Trim to budget.** Compare each section against its outline budget — page estimate from the
   latest build in `wkdrs/builds/` when one exists, else word count as a proxy. Tighten where
   prose alone closes the gap; record the remainder as a routed finding (Principle 4). When
   `venue.yml` carries `confirmed:` and a filled `page_limit_main` (conventions §9c) and the page
   count that lint's gate or a `stage-subm-packer` pack reported — else the latest build's —
   exceeds that limit, the limit comes first: the overflow is that count minus the limit, less the
   reference pages when `references_in_limit: false` and the count included them — nothing left
   over → cut nothing and say the gate counted references. Tighten the sections furthest over
   budget first; what prose cannot close is routed to `stage-sect-drafter` for the cut, or to
   `stage-outl-planner` when the budgets no longer sum within the limit. If `venue.yml` has empty
   `confirmed:` or blank `page_limit_main`, do not abort routine section polishing: trim against
   `notes/outline.md`'s section budgets and note that the venue limit is unconfirmed; emit
   `stage-stry-coach` as the closing route ONLY when a hard venue page-limit check or venue-limit
   trim was explicitly requested. No `cycle:` → outline budgets only.
6. **Verify conservation across ALL edited files.** Before compiling, run
   `perl .agents/skills/stage-copy-editor/scripts/check_conservation.pl --git <edited files>`
   (Bash) — or `check_conservation.pl <before-tex> <after-tex>` for any file not clean against
   git `HEAD` (Step 3) — covering EVERY `.tex` file modified in Steps 4 and 5, including every
   fanned-out section, every post-fan-out caption edit in `manus/tabs/` and `manus/figs/`, and
   every Step 5 budget trim. It verifies exact conservation of numeric tokens, math spans,
   citation/ref/label keys, `% src:` comments, `\todo{...}` markers, and byte-identical
   non-`\caption` lines in float files (exit `0` = conserved, `2` = violations, `1` = error). Also
   verify semantic invariants syntax alone cannot check (claim strength, attribution,
   evidence-required qualifiers) against `notes/claims.md` and the Step 3 inventory. Restore any
   changed protected item (or revert the offending edit and report it) and re-run
   `check_conservation.pl` until it exits `0`.
7. **Verify the build, measure style, review warnings, and update the outline.** Compile once and
   lint in a single pass via `bash execs/scpts/lint.sh` (Bash), which runs `execs/run.sh` once
   and checks undefined citations/references, `\todo`, page count, `ANON=true` leaks,
   `fmt.sh --check` drift, file names, and advisory prose-pattern warnings. On build failure,
   bisect this run's edits, revert the breaker, re-run `check_conservation.pl` if any file changed,
   and rebuild once with `bash execs/run.sh && bash execs/scpts/lint.sh --no-build` — only a
   compiling manuscript leaves this skill, unless the failure persists with every edit of this pass
   reverted: then it was pre-existing, so restore this pass's edits, report it with `file:line`
   and the skill that owns that file, state that the build and lint did not verify this pass, and
   do NOT flip `notes/outline.md` to `polished`. ONLY after both Step 6 conservation
   (`check_conservation.pl` exit `0`) AND Step 7's build succeed, set each Sections row this pass
   polished to `polished` in `notes/outline.md` — a section read through with nothing to change
   included — bumping `updated:`, `model_id:`, and `model_trail:` (conventions §8). When
   `notes/style.md` or `notes/notation.md` exists, run
   `perl .agents/skills/stage-copy-editor/scripts/style_metrics.pl` over the in-scope files
   (omit file arguments on a whole-manuscript run so it measures all `manus/secs/*.tex` against
   the fresh PDF in `wkdrs/builds/`) to populate the report's style dials and verify zero `Never`
   violations. Re-read paragraph openings, sentence-length variation, transitions, and paragraph
   endings against `notes/style.md` when it exists (or the restrained scholarly default); lint's
   prose-pattern warnings are advisory and enter the report without authorizing blind rewrites or
   weakening hard-failure gates.
8. **Report.** Write `wkdrs/reports/POLISH_<date>.md` (`mkdir -p` first) per Output. Append one
   `- [ ]` item per systematic or routed finding to `tasks/polish_followups.md` under a
   `## <date>` heading — location(s), issue, route; a re-run checks off items the new pass shows
   resolved and files only what has no open box (conventions §8.12).
9. **Digest in chat.** Sections polished, edit counts by kind, conservation verdict
   (`check_conservation.pl`), build and lint verdicts, canon violations fixed and style
   measurements, budget state per section, findings routed, and report path. Close a polish run
   on one next command, first match wins: (1) a hard venue page-limit check or cut was explicitly
   requested and `venue.yml` lacks `confirmed:` or `page_limit_main` → `stage-stry-coach`;
   (2) a pre-existing build failure blocked verification (Step 7) → the skill owning the failing
   `file:line`; (3) unresolved over-budget cuts, content surgery, or unknown terms needing canon
   registration were routed in `tasks/polish_followups.md` → `stage-sect-drafter <nn>_<slug>`
   (or `stage-outl-planner` when section budgets no longer sum within the confirmed venue limit);
   (4) another section in `notes/outline.md` still stands at `drafted` (unpolished) →
   `stage-copy-editor <next-nn>_<slug>`; (5) all drafted sections are `polished` →
   `stage-clms-auditor` (to refresh the whole-manuscript claims audit after polishing), or
   `stage-flow-status` when the latest `scope: all` claims and citations audits are already
   current. Routes that also hold (such as `bash execs/scpts/fmt.sh <file>` for line-wrapping
   drift) stay as report lines above the closing line (conventions §7.5).
10. **Commit (conventions §1).** One commit for the run — the edited `manus/` files, the
   `notes/outline.md` Sections rows it polished, and `tasks/polish_followups.md`, or
   `notes/style.md` alone after a profile run — subject naming this skill. `wkdrs/` is never
   committed.

## Output

- Polished prose in `manus/secs/*.tex` and caption text in `manus/tabs/*.tex` and `manus/figs/*.tex` — byte-identical
  in every number, key, label, `% src:` comment, and `\todo`.
- `wkdrs/reports/POLISH_<date>.md` — output-table row: Audit reports, producer `stage-copy-editor`,
  ephemeral, date in filename. Frontmatter `date:`, `scope:`; sections `## Edits` (per-section
  counts by kind), `## Systematic issues` (numbered; locations and route each), `## Naturalness`
  (pattern clusters reviewed, material rewrites made, lint warnings remaining, and any issue left
  unchanged because conservation could not be proved), `## Canon`
  (violations fixed; unknown terms flagged), `## Style` (one line per dial in `notes/style.md`:
  what the polished text now measures against it, and every dial this pass could not reach, said
  plainly — a dial is measured and reported, never turned into a gate), `## Budget` (per-section
  actual vs budget), `## Tasks filed`. The Style section is omitted when no profile exists.
- `tasks/polish_followups.md` — one checkbox per finding this skill may not fix itself: the
  durable backlog.
- `notes/style.md` on a `style` run and on no other — the prose dial table, the prefer/avoid and never
  lists, and the samples, to the conventions §8.11 schema (output-table row: Style profile),
  preserving any existing `## Visual` section untouched. A polish
  run reads it and never writes it, and a `style` run writes nothing
  else durable — measurement scratch under `wkdrs/` (gitignored, regenerable) excepted.
- `notes/outline.md` — the Sections rows this pass polished → `polished`, and `updated:`.
- No writes to the ledger, the outline beyond the Sections rows this pass polished, the notation
  canon, `mates/`, or the bib — ownership of claims, structure, and canon stays with the skills
  that hold it.
- Provenance (conventions §8): every artifact this run writes under `notes/`, `tasks/`, `cycls/`, or `wkdrs/reports/` carries `model_id:` — this session's model id, verbatim — and one appended `model_trail:` entry for this run. Nothing under `manus/` or `mates/` carries either, and neither does `cycls/<cycle>/venue.yml`.
