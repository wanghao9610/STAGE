---
description: Pursue a stated paper goal, starting each needed STAGE skill (including † skills) under this explicit grant
argument-hint: "GOAL [involve=low]"
disable-model-invocation: true
---

Read `.agents/commands/stage-auto.md` and follow it with this invocation: [$ARGUMENTS]

Start an unmarked skill with the Skill tool, so the Claude-owned copy's model, effort, and fork settings apply. For a skill marked †, this `/stage-auto` invocation grants starting it: announce one line first (what matched, which target), then dispatch one subagent (`Agent` with `subagent_type: general-purpose`) that reads `.claude/skills/<name>/SKILL.md` in full and follows it with the resolved `involve=<level>` token (never passing the parent session's `--resolve` command, since `SubagentStart` supplies the delegate's own), and log `what matched → what ran → what it wrote` in the decisions record, as the shared file says. In an Agent Teams session or when independent disjoint sections, figures, tables, references, or audits can proceed concurrently, coordinate parallel `Agent` workers under `writing-workflow-conventions.md` §6 and §13 while keeping shared ledgers, build/lint verification, mandatory confirmations, and the single commit with the coordinator, and running `stage-peer-reviewer` or audits in fresh contexts. Empty brackets mean no goal: ask for one.
