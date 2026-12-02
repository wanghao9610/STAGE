#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
# STAGE PermissionRequest hook (Codex CLI) — skip the approval prompt for a file
# edit while the project runs at INVOLVE=low (.env, writing workflow conventions
# §7.7). Confirmation points are untouched: the STOP line, deletions and
# overwrites, and every venue.yml value entering as confirmed are questions a
# skill asks, not prompts a hook can answer.
#
# Codex's counterpart to Claude's PreToolUse gate, written to Codex's own shapes.
# PermissionRequest is the event that fires just before the CLI waits on the
# user, and it is the one that takes decision.behavior; PreToolUse also documents
# an allow, but a released codex-cli rejected it, so approval goes through the
# event built for it. Registered under [hooks.PermissionRequest] in
# .codex/hooks.json, matching apply_patch. Codex offers no project-directory
# variable and runs hooks with the session cwd as their working directory, which
# is the project root a skill also runs in.
#
# Silence means "no decision", so every other level, every patch this declines,
# and a project with no .env fall through to the normal approval prompt.
set -uo pipefail

root="${PWD}"

# The payload is read before the level is tested: the runtime writes it to this
# hook's stdin, and a hook that exits without reading leaves that write to fail.
input=$(cat)

involve="$(stage_env_involve "${root}")"
[[ "${involve}" == "low" ]] || exit 0

# apply_patch arrives as the shell command that carries the patch envelope, so
# the paths are the envelope's own headers rather than a field.
patch_text() { printf '%s' "$input" | stage_json_field tool_input.command 2>/dev/null; }

# Every path the patch names must sit in the project, outside the dot-directories
# at its root — .git, .codex, .stage, the other tool trees — whose contents are
# project machinery rather than the manuscript, the notes, or the cycle files a
# run is writing, outside mates/, the read-only evidence that only
# execs/scpts/import.sh and stage-evid-curator write, and outside a venue kit
# under cycls/<cycle>/template/, poster kits included, unpacked whole and never
# edited (§10.4).
path_ok() { # $1 = path as the header writes it, relative to cwd or absolute
    local rel="$1"
    case "$1" in
        /*) case "$1" in
                "${root}"/*) rel="${1#"${root}"/}" ;;
                *) return 1 ;;
            esac ;;
    esac
    # A doubled slash hides mates/ from the patterns (`<root>//mates/x`).
    case "${rel}" in
        .*|mates|mates/*|cycls/*/template/*|*/..|*/../*|/*|*//*) return 1 ;;
    esac
    return 0
}

headers="$(patch_text | grep -E '^\*\*\* (Add|Update|Delete) File: |^\*\*\* Move to: ')"

# No envelope, no decision. A Bash command reaching this hook by a mis-set
# matcher carries no headers either, so it declines rather than admitting a shell
# command through the gate meant for edits.
[[ -n "${headers}" ]] || exit 0

# The gate covers what Claude's covers: files added and files updated. A patch
# that deletes or renames keeps its prompt, deletion being asked at every level.
printf '%s\n' "${headers}" | grep -qE '^\*\*\* Delete File: |^\*\*\* Move to: ' && exit 0

while IFS= read -r header; do
    path_ok "${header#*: }" || exit 0
done <<< "${headers}"

printf '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}\n'
