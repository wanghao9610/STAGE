---
name: stage-auto
description: Pursue the paper goal an explicitly invoked /stage-auto request states, starting each next STAGE skill (including the six marked †) under that invocation's explicit grant. Do not use unless the user typed /stage-auto.
disableModelInvocation: true
---

# Pursue a paper goal

Read `.agents/commands/stage-auto.md` from the current project root and follow it as the authoritative procedure.
Write the user-facing wording in the language the workflow conventions §7.6 resolve: an explicit request in the conversation first, then `STAGE_LANG=en|zh` in `.env`, then the conversation's language. `.agents/commands/stage-auto.md` is the only procedure; its decisions do not change with the language.

Adapt only its invocation spelling for Kimi Code:

- `/stage-auto` (shorthand for `/skill:stage-auto`) `<goal> [involve=<level>]` is this command.
- `/skill:stage-<name> <argument>` is the spelling where the shared file writes `/stage-<name> <argument>`.

For an unmarked skill, start it with the Skill tool and follow the Kimi-owned copy from the current project's available skills.
For a skill marked †, this `/stage-auto` invocation grants starting it: announce one line first (what matched, which target), then dispatch one subagent (`Agent`) that reads `.kimi-code/skills/<name>/SKILL.md` in full and follows it with the resolved `involve=<level>` token, and log `what matched → what ran → what it wrote` in the decisions record, as the shared file says. Spell any printed command as `/skill:stage-<name> <argument>`.

In an `AgentSwarm` session or when the goal splits across independent disjoint sections, figures, tables, references, or audits, coordinate parallel workers under `writing-workflow-conventions.md` §6 and §13 while keeping shared ledgers, build/lint verification, mandatory confirmations, and the single commit with the coordinator, and running blind reviews/audits in clean, unshared contexts.

If `.agents/commands/stage-auto.md` is missing, report that the project does not contain the STAGE goal-run procedure instead of guessing from the plugin package.
