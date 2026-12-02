#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
# Skip Antigravity's permission prompt for file edits while the run resolves to
# involve=low — from the session's most recent /stage* invocation token, falling
# back to INVOLVE in .env (workflow conventions §7.7).
#
# Registered under PreToolUse matching Antigravity's CLI and IDE file tools
# (write_file|edit_file|write_to_file|replace_file_content|multi_replace_file_content)
# in .agents/hooks.json pointing to .agy/hooks/stage_involve_gate.sh.
set -uo pipefail

root_logical="$(cd -- "$(dirname -- "$0")/../.." 2>/dev/null && pwd)" || exit 0
root_physical="$(cd -- "$(dirname -- "$0")/../.." 2>/dev/null && pwd -P)" || exit 0
root="${root_physical}"

input=$(cat)

involve_token() { # $1 = STAGE command args text -> low / medium / high / empty
    local token
    token="$(printf '%s\n' "$1" | tr -s '[:space:]' '\n' \
        | grep -xE 'involve=(low|medium|high)' | tail -1)"
    printf '%s' "${token#involve=}"
}

resolve_involve() {
    local transcript args level
    transcript="$(printf '%s' "$input" | stage_json_field 'transcriptPath' 2>/dev/null)"
    if [[ -n "${transcript}" && -r "${transcript}" ]]; then
        args="$(stage_json_invocations agy < "${transcript}" 2>/dev/null)"
        if [[ -n "${args}" ]]; then
            level="$(involve_token "${args}")"
            [[ -n "${level}" ]] && { printf '%s' "${level}"; return 0; }
        fi
    fi
    stage_env_involve "${root}"
}

involve="$(resolve_involve)"
[[ "${involve}" == "low" ]] || exit 0

# Antigravity CLI file tools pass Path; Antigravity IDE/App tools pass TargetFile.
edited_path() { printf '%s' "$input" | stage_json_eval 'x=at(r,"toolCall.args.Path"); if(type(x)!="string") x=at(r,"toolCall.args.TargetFile"); if(type(x)=="string") raw(x)' 2>/dev/null; }

path="$(edited_path)"
while [[ "${path}" == *//* ]]; do path="${path//\/\///}"; done
case "${path}" in
    "${root_physical}"/*) rel="${path#"${root_physical}"/}" ;;
    "${root_logical}"/*) rel="${path#"${root_logical}"/}" ;;
    *) exit 0 ;;
esac

# Dot-directories at the project root — .git, .agy, .stage, the other tool
# trees — keep their prompt, the way auto-edit mode keeps one for protected
# paths. Their contents are project machinery, not the manuscript, the notes, or
# the cycle files a run is writing. mates/ keeps its prompt too: the evidence is
# read-only, written only through execs/scpts/import.sh and stage-evid-curator.
# So does a venue kit under cycls/<cycle>/template/, poster kits included: it is
# unpacked whole and never edited (§10.4). A `..` segment can climb back out of
# the root, so a path carrying one keeps its prompt as well.
[[ "${rel}" == .* || "${rel}" == mates || "${rel}" == mates/* || "${rel}" == cycls/*/template/* || "${rel}" == */../* || "${rel}" == */.. || "${rel}" == /* ]] && exit 0

printf '{"decision":"auto_approve","reason":"involve=low"}\n'
