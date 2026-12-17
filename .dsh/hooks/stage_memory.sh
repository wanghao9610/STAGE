#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/memory_index.sh" || { echo "${0##*/}: cannot load .agents/scripts/memory_index.sh; run execs/update.sh" >&2; exit 1; }
# STAGE SessionStart hook (DeepSeek Harness) — thin adapter over memory_index.sh.
# Registered under hooks.SessionStart in .dsh/hooks.json.

list=false
[ "${1:-}" = "--list" ] && list=true
$list || cat >/dev/null 2>&1

root="$(cd -- "$(dirname -- "$0")/../.." 2>/dev/null && pwd -P)" || exit 0

if $list; then
    stage_memory_list "${root}" || true
    exit 0
fi

ctx="$(stage_memory_context "${root}")" || exit 0
stage_json_context hook SessionStart "${ctx}"
