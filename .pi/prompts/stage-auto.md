---
description: Pursue a stated paper goal, starting each needed STAGE skill (including † skills) under this explicit grant
argument-hint: "GOAL [involve=low]"
---

Read `.agents/commands/stage-auto.md` and follow it with this invocation: [$@]

For an unmarked skill, read the Pi-owned copy under `.pi/skills/` in full and follow it. For a skill marked †, this `/stage-auto` invocation grants starting it: announce one line first (what matched, which target), then dispatch one subagent (`stage_subagent` with `agent: "stage-implementer"`, or run locally if the extension is unavailable) that reads `.pi/skills/<name>/SKILL.md` in full and follows it with the resolved `involve=<level>` token, and log `what matched → what ran → what it wrote` in the decisions record, as the shared file says. Empty brackets mean no goal: ask for one.
