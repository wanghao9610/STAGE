---
name: stage
description: Route an explicitly invoked /stage request to exactly one STAGE academic-writing workflow skill. With no request, show the current status. Do not use unless the user typed /stage, and not after a specific stage-* skill has already been selected.
argument-hint: "[request]"
triggers:
  - user
---

# Route a STAGE request

Read `.agents/commands/stage.md` from the current project root and follow it as the authoritative routing roster.
Write the user-facing wording in the language the workflow conventions §7.6 resolve: an explicit request in the conversation first, then `STAGE_LANG=en|zh` in `.env`, then the conversation's language. `.agents/commands/stage.md` is the only roster; its skill names and routing decisions do not change with the language.

Devin spells the roster's invocations as written: `/stage` is this generic router, `/stage-<name> <argument>` invokes the selected project skill from `.agents/skills/`, and `/stage-auto <goal>` is the goal-run entry, which the user types.

Do not reproduce a selected skill's workflow from this router.
For an unmarked skill, load and follow that `stage-*` skill from the current project's `.agents/skills/`.
For a skill marked `†`, show the exact `/stage-<name> <argument>` invocation and stop; the user typing it is the confirmation.

If `.agents/commands/stage.md` is missing, report that the project does not contain the STAGE routing roster instead of guessing from this wrapper.
