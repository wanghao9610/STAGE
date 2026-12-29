# Route a STAGE request

Use the roster below to route a paper-writing request to exactly one workflow skill.

| Skill | | Purpose |
| --- | --- | --- |
| `stage-proj-adopt` | † | Adopt an existing paper repository |
| `stage-evid-curator` | | Import and register evidence; check the files on disk against the manifest (`check`, the default) |
| `stage-stry-coach` | † | Shape the story and seed claims; pick the venue and open a submission cycle |
| `stage-outl-planner` | † | Plan sections, budgets, figures, tables, and notation |
| `stage-sect-drafter` | | Draft or revise one section |
| `stage-tabs-builder` | | Build one evidence-traced table |
| `stage-figs-designer` | | Audit the figure inventory; plan it (`plan`); build or revise one figure, or the teaser (`teaser`); run studio modes (`explore` / `refine` / `proof`); export or adopt editable PPTX (`pptx` / `adopt-pptx`) |
| `stage-refs-curator` | | Curate bibliography records and reading notes; seed from imported STAR refs (`seed`); find work worth citing (`discover`); offline bib hygiene (`tidy`); cluster the base for related work (`position`); re-check every bib entry against its source and diff it (`verify`); refresh impact metrics (`score`) |
| `stage-copy-editor` | | Restore natural scholarly prose without changing claims or evidence; record the author's style profile (`style`) |
| `stage-clms-auditor` | | Trace every manuscript number |
| `stage-cite-auditor` | | Verify every citation assertion |
| `stage-peer-reviewer` | | Simulate a five-perspective review, or a single pass (`quick`); referee an external paper (`extern=<path>`) |
| `stage-resp-writer` | † | Draft the response and promise list |
| `stage-subm-packer` | † | Preflight and package the submission, or the camera-ready (`camera`); convert the paper into the venue template (`convert`) |
| `stage-pstr-builder` | † | Plan, build, or check the poster |
| `stage-flow-status` | | Report status and the single next action |

The six skills marked † are explicit-only because each controls an author-owned decision. This generic `/stage` router never starts one: ask for explicit confirmation, give the exact `/stage-<name> <argument>` command, and wait (conventions §11.1, §11.4). The other ten may be selected when the request plainly matches; selection authorizes only what the user requested.

A request to pursue a goal across several steps, running whatever the paper needs next until something is reached, is not routed to one skill: give the exact `/stage-auto <goal>` command and wait. Typing it is the explicit grant that lets that goal run start any needed skill — including the six marked † — while preserving every mandatory confirmation point and safety boundary (conventions §11.5).

If the request is empty, select `stage-flow-status`. Otherwise, name the chosen skill, give the one-line reason, and pass through the request as its argument. Start an unmarked skill through the active harness's native skill mechanism and use that harness's owned copy. If two skills are equally plausible, ask one concise question instead of blending their scopes. Never bypass a skill by producing its owned artifact from general knowledge.

A status, explanation, or review-only request authorizes only that deliverable. Preserve it through routing: the chosen skill ends with its report and the exact next command, and nothing starts drafting, polishing, an import, a ledger-writing audit such as `stage-clms-auditor`, or any other skill merely because that report recommends one. Follow-through happens only when the user's own request already names the further work, within its scope, or through `/stage-auto`; `INVOLVE=low` is not such a request (conventions §11.4).
