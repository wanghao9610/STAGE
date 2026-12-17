#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
# STAGE PermissionRequest hook (Codex CLI) — skip the approval prompt for a file
# edit while the project runs at INVOLVE=low (.env, writing workflow conventions
# §7.7). Confirmation points are untouched: the STOP line, deletions and
# overwrites, and every venue.yml value entering as confirmed are questions a
# skill asks, not prompts a hook can answer.
#
# Registered under [hooks.PermissionRequest] in .codex/hooks.json, matching
# apply_patch. Resolves the project root from its own script path rather than
# ${PWD} so running from a subdirectory cannot mis-resolve .env or protected
# paths, and requires tool_input.command to be a pure apply_patch envelope with
# no chained shell commands before or after `*** End Patch`.
set -uo pipefail

root_logical="$(cd -- "$(dirname -- "$0")/../.." 2>/dev/null && pwd -L)" || exit 0
root_physical="$(cd -- "$(dirname -- "$0")/../.." 2>/dev/null && pwd -P)" || exit 0
root="${root_physical}"
pwd_physical="$(pwd -P 2>/dev/null)" || pwd_physical=""

# The payload is read before the level is tested: the runtime writes it to this
# hook's stdin, and a hook that exits without reading leaves that write to fail.
input=$(cat)

involve="$(stage_env_involve "${root}")"
[[ "${involve}" == "low" ]] || exit 0

# apply_patch arrives as the shell command that carries the patch envelope, so
# the paths are the envelope's own headers rather than a field.
patch_text() { printf '%s' "$input" | stage_json_field tool_input.command 2>/dev/null; }

# Every path the patch names must sit in the project, outside dot-directories
# (.git, .codex, .stage, .env), outside mates/, and outside a venue/poster kit
# under cycls/<cycle>/[poster/]template — matched case-insensitively so macOS
# APFS spellings such as Mates/MANIFEST.md stay protected.
path_ok() { # $1 = path as the header writes it, relative to cwd or absolute
    local rel="$1" rel_lc
    case "$1" in
        /*)
            case "$1" in
                "${root_physical}"/*) rel="${1#"${root_physical}"/}" ;;
                "${root_logical}"/*) rel="${1#"${root_logical}"/}" ;;
                *) return 1 ;;
            esac ;;
        *)
            if [[ "${pwd_physical}" == "${root_physical}" ]]; then
                rel="$1"
            elif [[ "${pwd_physical}" == "${root_physical}"/* ]]; then
                rel="${pwd_physical#"${root_physical}"/}/$1"
            else
                return 1
            fi ;;
    esac
    [[ -z "${rel}" || "${rel}" == /* || "${rel}" == *//* || "${rel}" == .. || "${rel}" == ../* || "${rel}" == */../* || "${rel}" == */.. ]] && return 1
    rel_lc="${rel}"
    case "${rel_lc}" in *[A-Z]*) rel_lc="$(printf '%s' "${rel_lc}" | LC_ALL=C tr 'A-Z' 'a-z')" ;; esac
    case "${rel_lc}" in
        .*|mates|mates/*|cycls/*/template|cycls/*/template/*) return 1 ;;
    esac
    return 0
}

# Require a pure apply_patch envelope: starts on line 1 with `*** Begin Patch`,
# ends on the last non-blank line with `*** End Patch`, has no nested patch
# boundaries (preventing chained shell commands after `*** End Patch`), contains
# no Delete File or Move to headers, and names at least one added/updated file.
paths="$(patch_text | LC_ALL=C awk '
    {
        sub(/\r$/, "")
        lines[++n] = $0
    }
    END {
        while (n > 0 && lines[n] ~ /^[[:space:]]*$/) n--
        if (n < 3) exit 1
        if (lines[1] != "*** Begin Patch") exit 1
        if (lines[n] != "*** End Patch") exit 1
        count = 0
        for (i = 2; i < n; i++) {
            line = lines[i]
            if (line == "*** Begin Patch" || line == "*** End Patch") exit 1
            if (line ~ /^\*\*\* (Delete File|Move to): /) exit 1
            if (line ~ /^\*\*\* (Add|Update) File: /) {
                sub(/^\*\*\* (Add|Update) File: /, "", line)
                if (line == "") exit 1
                print line
                count++
            }
        }
        if (count == 0) exit 1
    }
')" || exit 0
[[ -n "${paths}" ]] || exit 0

while IFS= read -r p; do
    path_ok "${p}" || exit 0
done <<< "${paths}"

printf '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}\n'
