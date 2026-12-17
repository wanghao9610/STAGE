#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/memory_index.sh" || { echo "${0##*/}: cannot load .agents/scripts/memory_index.sh; run execs/update.sh" >&2; exit 1; }
# STAGE UserPromptSubmit hook (Kimi Code) — thin adapter over memory_index.sh.
# Deduplicates per session via session_id because Kimi injects context on
# UserPromptSubmit rather than SessionStart.

list=false
[ "${1:-}" = "--list" ] && list=true
input=""
$list || input=$(cat)

root="$(cd -- "$(dirname -- "$0")/../.." 2>/dev/null && pwd -P)" || exit 0

if $list; then
    stage_memory_list "${root}" || true
    exit 0
fi

ctx="$(stage_memory_context "${root}")" || exit 0

sid=$(printf '%s' "$input" | stage_json_field session_id 2>/dev/null)
if [ -n "${sid}" ]; then
    sid_safe="${sid//[^A-Za-z0-9._-]/_}"
    marker="${TMPDIR:-/tmp}/stage_kimi_memory_${sid_safe}"
    [ -e "$marker" ] && exit 0
    : > "$marker" 2>/dev/null || true
fi

printf '%s\n' "${ctx}"
exit 0
