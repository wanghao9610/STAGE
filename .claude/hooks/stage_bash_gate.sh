#!/usr/bin/env bash
# STAGE PreToolUse shell gate (Claude Code) — skip non-red-line Bash prompts at involve=low (§7.7).
set -uo pipefail
here="$(dirname -- "${BASH_SOURCE[0]}")"
source "${here}/../../.agents/scripts/involve.sh" || { echo "${0##*/}: cannot load .agents/scripts/involve.sh; run execs/update.sh" >&2; exit 1; }
source "${here}/../../.agents/scripts/bash_gate.sh" || { echo "${0##*/}: cannot load .agents/scripts/bash_gate.sh; run execs/update.sh" >&2; exit 1; }

root="${CLAUDE_PROJECT_DIR:-${PWD}}"
input=$(cat)
transcript="" cmd="" cwd=""
stage_json_read "${input}" transcript 'transcript_path' cmd 'tool_input.command' cwd 'cwd'

stage_bash_gate_allow "${cmd}" "${cwd}" "${root}" "CLAUDE_PROJECT_DIR" || exit 0
[[ "$(stage_resolve_involve_level claude "${transcript}" "${root}")" == "low" ]] || exit 0

printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"involve=low (stage_bash_gate.sh); red-line commands keep their prompt"}}\n'
