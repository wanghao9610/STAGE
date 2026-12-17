#!/usr/bin/env bash
# STAGE PreToolUse edit gate (Claude Code) — skip edit prompts at involve=low (§7.7).
set -uo pipefail
here="$(dirname -- "${BASH_SOURCE[0]}")"
source "${here}/../../.agents/scripts/involve.sh" || { echo "${0##*/}: cannot load .agents/scripts/involve.sh; run execs/update.sh" >&2; exit 1; }

stage_involve_init_root "${CLAUDE_PROJECT_DIR:-${PWD}}"
input=$(cat)
transcript="" path=""
stage_json_read "${input}" transcript 'transcript_path' path 'tool_input.file_path|tool_input.notebook_path'

stage_involve_path_ok "${path}" || exit 0
[[ "$(stage_resolve_involve_level claude "${transcript}" "${STAGE_ROOT}")" == "low" ]] || exit 0

printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"involve=low"}}\n'
