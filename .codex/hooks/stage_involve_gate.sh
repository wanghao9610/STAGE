#!/usr/bin/env bash
# STAGE PermissionRequest edit gate (Codex CLI) — skip pure apply_patch prompts at involve=low (§7.7).
set -uo pipefail
here="$(dirname -- "${BASH_SOURCE[0]}")"
source "${here}/../../.agents/scripts/involve.sh" || { echo "${0##*/}: cannot load .agents/scripts/involve.sh; run execs/update.sh" >&2; exit 1; }

stage_involve_init_root "${here}/../.."
input=$(cat)
transcript="" patch="" cwd=""
stage_json_read "${input}" transcript 'transcript_path' patch 'tool_input.command' cwd 'cwd'

[[ "$(stage_resolve_involve_level codex "${transcript}" "${STAGE_ROOT}")" == "low" ]] || exit 0

paths="$(stage_involve_codex_patch_paths "${patch}")" || exit 0
[[ -n "${paths}" ]] || exit 0

cwd_rel=""
cwd_checked=false
while IFS= read -r p; do
    case "${p}" in
        /*) stage_involve_path_ok "${p}" || exit 0 ;;
        *)
            if [[ "${cwd_checked}" != true ]]; then
                cwd_rel="$(stage_involve_cwd_rel "${cwd:-${PWD}}")" || exit 0
                cwd_checked=true
            fi
            stage_involve_path_ok "${cwd_rel:+${cwd_rel}/}${p}" || exit 0 ;;
    esac
done <<< "${paths}"

printf '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}\n'
