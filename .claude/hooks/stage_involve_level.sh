#!/usr/bin/env bash
# Resolve the involve level for Claude Code's permission gates (§7.7).
# Prints low / medium / high / empty.
_stage_il_here="$(dirname -- "${BASH_SOURCE[0]}")"
source "${_stage_il_here}/../../.agents/scripts/involve.sh" || { echo "${0##*/}: cannot load .agents/scripts/involve.sh; run execs/update.sh" >&2; exit 1; }

stage_involve_level() { # $1 = hook payload, $2 = project root
    local transcript
    transcript="$(printf '%s' "$1" | stage_json_field transcript_path 2>/dev/null || true)"
    stage_resolve_involve_level claude "${transcript}" "$2"
}
