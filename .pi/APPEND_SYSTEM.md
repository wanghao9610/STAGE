# STAGE skill roots (Pi)

Pi can discover the same sixteen `stage-*` skills from `.pi/skills/` and `.agents/skills/`. `.pi/settings.json` excludes the shared root so only the Pi-native copy is loaded and no name collision is reported.

If that exclusion is removed, follow `.pi/skills/`. The shared `.agents/skills/` root is deliberately tool-neutral; the Pi copy names Pi's own tools and the extensions below.

Skills are invoked as `/stage-<name>` through `.pi/prompts/`, beside `/stage` to route a request and `/stage-auto <goal>` to pursue a stated paper goal across the STAGE workflow skills (including the six marked † under that invocation's explicit grant). `enableSkillCommands` is false, so there is no duplicate `/skill:stage-<name>` command. This keeps the six explicit-only skills reachable only through their prompt templates or a user-typed `/stage-auto` run.

## What `.pi/extensions/` adds

- `stage-hooks`: injects model-id provenance and the `.stage/memory/` index before the first agent run (and after a model switch), and blocks git commands forbidden by conventions §1.
- `stage_subagent`: delegates to `.pi/agents/` as `stage-collector`, `stage-implementer`, or `stage-auditor`.
- `stage_questionnaire`: asks one structured question with the recommended option marked.
- A confirmation gate for `rm -rf`, `sudo`, and `chmod 777`.

Pi's core has no plan mode, and this repository ships none. One the user installed is their switch; a skill cannot turn it on for them. While `edit` and `write` are both disabled, as such a mode leaves them, `stage_subagent` refuses any agent that has `edit`, `write`, or `bash`; of the roster above only `stage-auditor` still runs.

These extensions load only after the project is trusted. If one is unavailable, follow the skill's stated fallback without weakening any confirmation or evidence rule.
