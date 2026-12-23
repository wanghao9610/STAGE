---
name: stage-auto
disable-model-invocation: true
description: Pursue the goal an explicitly invoked /stage-auto request states, starting each next STAGE skill (including the six marked †) under that invocation's explicit grant. Do not use unless the user typed /stage-auto.
---

# Pursue a goal

Read `.agents/commands/stage-auto.md` from the current project root and follow it as the authoritative procedure.
Write the user-facing wording in the language the workflow conventions §7.6 resolve: an explicit request in the conversation first, then `STAGE_LANG=en|zh` in `.env`, then the conversation's language. `.agents/commands/stage-auto.md` is the only procedure; its decisions do not change with the language.

Antigravity spells the shared file's invocations as written: `/stage-auto <goal> [involve=<level>]` is this command, and `/stage-<name> <argument>` starts a project skill from `.agents/skills/`.

For an unmarked skill, load and follow that `stage-*` skill from the current project's `.agents/skills/`.
For a skill marked †, this `/stage-auto` invocation grants starting it: announce one line first (what matched, which target), then dispatch one subagent (`invoke_subagent`) that reads `.agents/skills/<name>/SKILL.md` in full and follows it with the resolved `involve=<level>` token, and log `what matched → what ran → what it wrote` in the decisions record, as the shared file says. Default strictly to `Model: "inherit"` on `invoke_subagent`; pass a specific `Model` — a built-in tier or an exact enabled Gemini display name from the active session's `invoke_subagent` `Model` enum on `agy 1.6.2+` — only when the author explicitly requests it (falling back strictly to `inherit` with a one-line notice if unlisted, never guessing or silently downgrading), and never pass the parent session's model-resolver command so each subagent records its own slug `model_id` via `SessionStart` `--resolve`.

In an active `/swarm` or `/teamwork` session — or when the goal splits across independent disjoint sections, figures, tables, references, or audits — coordinate parallel workers under `writing-workflow-conventions.md` §6 and §13 (`workspace: "inherit"` by default so `run.sh`, `lint.sh`, and `mates/` work directly; land and verify any `share`/`branch` workspace before `kill`; keep shared ledgers and the single commit with the coordinator; use on-demand inline `run_workflow` only for schema-enforced bulk collection, per-host rate division, or context-isolated blind review without adding `.agy/workflows/*.py`).

If `.agents/commands/stage-auto.md` is missing, report that the project does not contain the STAGE goal-run procedure instead of guessing from this wrapper.
