#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/bash_gate_core.sh" || { echo "${0##*/}: cannot load .agents/scripts/bash_gate_core.sh; run execs/update.sh" >&2; exit 1; }
# STAGE PreToolUse Bash gate (Devin) — thin adapter over bash_gate_core.sh.
# Skips Devin's permission prompt for ordinary shell commands at INVOLVE=low
# (writing workflow conventions §7.7) while keeping prompts for STAGE's red lines.
# Registered under PreToolUse matching ^exec$ in .devin/hooks.v1.json.
set -uo pipefail

root="${DEVIN_PROJECT_DIR:-${PWD}}"

# Read stdin before checking the level so the runtime's write never fails.
input=$(cat)

involve="$(stage_env_involve "${root}")"
[[ "${involve}" == "low" ]] || exit 0

cmd="$(printf '%s' "$input" | stage_json_field 'tool_input.command' 2>/dev/null)"
[[ -n "${cmd}" ]] || exit 0

base="$(printf '%s' "$input" | stage_json_eval 'x=at(r,"tool_input.workdir"); if(type(x)!="string") x=at(r,"cwd"); if(type(x)=="string") raw(x)' 2>/dev/null)"
[[ -n "${base}" && -d "${base}" ]] || base="${root}"

if stage_bash_gate_allow "${cmd}" "${base}" "${root}" "DEVIN_PROJECT_DIR"; then
    printf '{"decision":"approve","reason":"involve=low (stage_bash_gate.sh)"}\n'
fi
