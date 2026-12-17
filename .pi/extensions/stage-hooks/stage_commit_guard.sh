#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../../.agents/scripts/commit_guard_core.sh" || { echo "${0##*/}: cannot load .agents/scripts/commit_guard_core.sh; run execs/update.sh" >&2; exit 1; }
# STAGE tool_call hook (Pi) — thin adapter over commit_guard_core.sh.
# Called by .pi/extensions/stage-hooks/index.ts with (<command>, [cwd]).
set -uo pipefail

root="$(cd -- "$(dirname -- "$0")/../../.." 2>/dev/null && pwd -P)" || exit 0
cmd="${1:-}"
cwd_arg="${2:-}"

payload_cwd() { printf '%s' "${cwd_arg}"; }
deny() { # $1 = one-line reason
    printf '%s (declined by .pi/extensions/stage-hooks/stage_commit_guard.sh — hand it to the user to run)\n' "$1"
    exit 1
}

stage_commit_guard_run
exit 0
