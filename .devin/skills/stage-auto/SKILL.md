---
name: stage-auto
description: Pursue the goal an explicitly invoked /stage-auto request states, starting each next STAGE skill (including the six marked †) under that invocation's explicit grant. Do not use unless the user typed /stage-auto.
argument-hint: "<goal> [involve=<level>]"
triggers:
  - user
---

# Pursue a goal

Read `.agents/commands/stage-auto.md` from the current project root and follow it as the authoritative procedure.
Write the user-facing wording in the language the workflow conventions §7.6 resolve: an explicit request in the conversation first, then `STAGE_LANG=en|zh` in `.env`, then the conversation's language. `.agents/commands/stage-auto.md` is the only procedure; its decisions do not change with the language.

Devin spells the shared file's invocations as written: `/stage-auto <goal> [involve=<level>]` is this command, and `/stage-<name> <argument>` starts a project skill from `.agents/skills/`.

For an unmarked skill, load and follow that `stage-*` skill from the current project's `.agents/skills/`.
For a skill marked †, this `/stage-auto` invocation grants starting it: announce one line first (what matched, which target), then dispatch one subagent (`run_subagent` with `subagent_general`) that reads `.agents/skills/<name>/SKILL.md` in full and follows it with the resolved `involve=<level>` token, and log `what matched → what ran → what it wrote` in the decisions record, as the shared file says.

If `.agents/commands/stage-auto.md` is missing, report that the project does not contain the STAGE goal-run procedure instead of guessing from this wrapper.
