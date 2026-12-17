#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/bash_gate_core.sh" || { echo "${0##*/}: cannot load .agents/scripts/bash_gate_core.sh; run execs/update.sh" >&2; exit 1; }
# STAGE PreToolUse Bash gate (Claude Code) — thin adapter over bash_gate_core.sh.
# Skips Claude's permission prompt for ordinary shell commands at involve=low
# (writing workflow conventions §7.7) while keeping prompts for STAGE's red lines.
set -uo pipefail

root="${CLAUDE_PROJECT_DIR:-${PWD}}"

# Read stdin before checking the level so the runtime's write never fails.
input=$(cat)

. "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/stage_involve_level.sh"
involve="$(stage_involve_level "${input}" "${root}")"
[[ "${involve}" == "low" ]] || exit 0

cmd="$(printf '%s' "$input" | stage_json_field 'tool_input.command' 2>/dev/null)"
[[ -n "${cmd}" ]] || exit 0

base="$(printf '%s' "$input" | stage_json_field 'cwd' 2>/dev/null)"
[[ -n "${base}" && -d "${base}" ]] || base="${root}"

if stage_bash_gate_allow "${cmd}" "${base}" "${root}" "CLAUDE_PROJECT_DIR"; then
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"involve=low (stage_bash_gate.sh)"}}\n'
fi
