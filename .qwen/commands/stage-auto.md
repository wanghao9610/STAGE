---
description: Pursue a stated paper goal, starting each needed STAGE skill (including † skills) under this explicit grant
---

Read `.agents/commands/stage-auto.md` and follow it with this invocation: [{{args}}]

For an unmarked skill, read the Qwen-owned copy under `.qwen/skills/` in full and follow it. For a skill marked †, this `/stage-auto` invocation grants starting it: announce one line first (what matched, which target), then dispatch one subagent (`agent`) that reads `.qwen/skills/<name>/SKILL.md` in full and follows it with the resolved `involve=<level>` token, and log `what matched → what ran → what it wrote` in the decisions record, as the shared file says. Empty brackets mean no goal: ask for one.
