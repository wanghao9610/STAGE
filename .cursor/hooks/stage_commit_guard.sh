#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/commit_guard_core.sh" || { echo "${0##*/}: cannot load .agents/scripts/commit_guard_core.sh; run execs/update.sh" >&2; exit 1; }
# STAGE beforeShellExecution hook (Cursor) — thin adapter over commit_guard_core.sh.
# Registered under beforeShellExecution in .cursor/hooks.json.
set -uo pipefail

root="$(cd -- "$(dirname -- "$0")/../.." 2>/dev/null && pwd -P)" || exit 0
input=$(cat)

command_text() { printf '%s' "$input" | stage_json_field 'command' 2>/dev/null; }
payload_cwd() { printf '%s' "$input" | stage_json_field 'cwd' 2>/dev/null; }

cmd="$(command_text)"
deny() { # $1 = one-line reason
    local msg
    msg="$(stage_json_string "$1 (declined by .cursor/hooks/stage_commit_guard.sh — hand it to the user to run)")"
    printf '{"permission":"deny","user_message":%s,"agent_message":%s}\n' "${msg}" "${msg}"
    exit 2
}

stage_commit_guard_run
exit 0
