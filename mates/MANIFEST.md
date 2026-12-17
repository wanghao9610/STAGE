# Evidence manifest

Ledger of everything under `mates/`. One `##` entry per file. Imported entries
(`source-type: star`, `stage`, `story`, or `generic`) are managed by
`execs/scpts/import.sh`; entries with `source-type: manual` are written by
`execs/scpts/import.sh --register` or `/stage-evid-curator` when registering
hand-dropped evidence, and repository imports never touch them. Entry format —
see `docs/mds/stage-workflow/writing-workflow-conventions.md` §8.

Evidence files are read-only: to fix a number, fix it at the source and re-import
(conventions §9). An evidence file with no entry here does not exist as far as the
writing skills are concerned.

<!-- entries below -->
