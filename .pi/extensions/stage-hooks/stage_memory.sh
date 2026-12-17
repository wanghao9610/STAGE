#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../../.agents/scripts/memory_index.sh" || { echo "${0##*/}: cannot load .agents/scripts/memory_index.sh; run execs/update.sh" >&2; exit 1; }
# STAGE session hook (Pi) — thin adapter over memory_index.sh.
# Lives three levels deep (.pi/extensions/stage-hooks/) beside index.ts.

list=false
[ "${1:-}" = "--list" ] && list=true

root="$(cd -- "$(dirname -- "$0")/../../.." 2>/dev/null && pwd -P)" || exit 0

if $list; then
    stage_memory_list "${root}" || true
    exit 0
fi

ctx="$(stage_memory_context "${root}")" || exit 0
printf '%s\n' "${ctx}"
exit 0
