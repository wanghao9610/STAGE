#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/commit_guard_core.sh" || { echo "${0##*/}: cannot load .agents/scripts/commit_guard_core.sh; run execs/update.sh" >&2; exit 1; }
# STAGE PreToolUse hook (Devin) — thin adapter over commit_guard_core.sh.
# Registered under PreToolUse matching ^exec$ in .devin/hooks.v1.json.
set -uo pipefail

root="$(cd -- "$(dirname -- "$0")/../.." 2>/dev/null && pwd -P)" || exit 0
input=$(cat)

command_text() { printf '%s' "$input" | stage_json_field 'tool_input.command' 2>/dev/null; }
payload_cwd() { printf '%s' "$input" | stage_json_eval 'x=at(r,"tool_input.workdir"); if(type(x)!="string") x=at(r,"cwd"); if(type(x)=="string") raw(x)' 2>/dev/null; }

cmd="$(command_text)"
deny() { # $1 = one-line reason
    local msg
    msg="$(stage_json_string "$1 (declined by .devin/hooks/stage_commit_guard.sh — hand it to the user to run)")"
    printf '{"decision":"block","reason":%s}\n' "${msg}"
    printf '%s (declined by .devin/hooks/stage_commit_guard.sh — hand it to the user to run)\n' "$1" >&2
    exit 2
}

stage_commit_guard_run
exit 0
