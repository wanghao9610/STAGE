#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
# Skip Qwen Code's permission prompt for file edits while the project runs at
# INVOLVE=low (.env, workflow conventions §7.7). Confirmation points are
# untouched: the STOP line, deletions and overwrites, and every venue.yml value
# entering as confirmed are questions a skill asks, not permission prompts a
# hook can answer.
#
# Silence means "no decision", so every other level, every path this declines,
# and a project with no .env fall through to the normal permission flow. INVOLVE
# is read on each call, so editing .env takes effect without a restart.
set -uo pipefail

root_raw="${QWEN_PROJECT_DIR:-${PWD}}"
root_logical="$(cd -- "${root_raw}" 2>/dev/null && pwd -L)" || root_logical="${root_raw%/}"
root_physical="$(cd -- "${root_raw}" 2>/dev/null && pwd -P)" || root_physical="${root_raw%/}"
root="${root_physical}"

# The payload is read before the level is tested: the runtime writes it to this
# hook's stdin, and a hook that exits without reading leaves that write to fail.
input=$(cat)

involve="$(stage_env_involve "${root}")"
[[ "${involve}" == "low" ]] || exit 0

# The edited path, from edit/write_file (file_path) or notebook_edit
# (notebook_path).
edited_path() { printf '%s' "$input" | stage_json_eval 'x=at(r,"tool_input.file_path"); if(type(x)=="null" || !x) x=at(r,"tool_input.notebook_path"); if(type(x)=="string") raw(x)' 2>/dev/null; }

path="$(edited_path)"
case "${path}" in
    "${root_physical}"/*) rel="${path#"${root_physical}"/}" ;;
    "${root_logical}"/*) rel="${path#"${root_logical}"/}" ;;
    *) exit 0 ;;
esac

# Dot-directories at the project root (.git, .qwen, .stage, .env), mates/
# (read-only evidence), and venue/poster kits under cycls/<cycle>/[poster/]template
# keep their prompt — matched case-insensitively so macOS APFS spellings such as
# Mates/MANIFEST.md stay protected. Traversal segments and doubled slashes also
# keep their prompt.
[[ -z "${rel}" || "${rel}" == /* || "${rel}" == *//* || "${rel}" == .. || "${rel}" == ../* || "${rel}" == */../* || "${rel}" == */.. ]] && exit 0
rel_lc="${rel}"
case "${rel_lc}" in *[A-Z]*) rel_lc="$(printf '%s' "${rel_lc}" | LC_ALL=C tr 'A-Z' 'a-z')" ;; esac
case "${rel_lc}" in
    .*|mates|mates/*|cycls/*/template|cycls/*/template/*) exit 0 ;;
esac

printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"INVOLVE=low"}}\n'
