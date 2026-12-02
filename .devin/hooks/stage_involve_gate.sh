#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
# Skip Devin's permission prompt for file edits while the project runs at
# INVOLVE=low (.env, workflow conventions §7.7). Confirmation points are
# untouched: the STOP line and deletions are questions a skill asks, not
# permission prompts a hook can answer.
#
# Devin's hook payload names the tool call and its input but no transcript
# path, so the `involve=` token of the most recent STAGE command cannot reach
# this hook the way Claude Code's can: the level is .env's INVOLVE, resolved
# on each call so an edit to .env takes effect without a restart. Silence
# means "no decision", so every other level, every path this declines, and a
# project that sets none fall through to the normal permission flow.
#
# Registered under PreToolUse matching ^(edit|write|notebook_edit)$ in
# .devin/hooks.v1.json — anchored, because Devin matches a regex anywhere in the
# tool name, and todo_write or an MCP tool such as mcp__<server>__write_file must
# not inherit this approve. apply_patch is left out: its input field is not
# documented, so its edits keep their prompt at every level.
set -uo pipefail

root="${DEVIN_PROJECT_DIR:-${PWD}}"

# The payload is read before the level is tested: a hook that exits without
# reading stdin leaves the runtime's write to fail.
input=$(cat)

involve="$(stage_env_involve "${root}")"
[[ "${involve}" == "low" ]] || exit 0

# The edited path, from edit/write (file_path) or notebook_edit (notebook_path).
edited_path() { printf '%s' "$input" | stage_json_eval 'x=at(r,"tool_input.file_path"); if(type(x)=="null" || !x) x=at(r,"tool_input.notebook_path"); if(type(x)=="string") raw(x)' 2>/dev/null; }

path="$(edited_path)"
case "${path}" in
    "${root}"/*) rel="${path#"${root}"/}" ;;
    *) exit 0 ;;
esac

# Dot-directories at the project root — .git, .devin, .stage, the other tool
# trees — keep their prompt, the way auto-edit mode keeps one for protected
# paths. Their contents are project machinery, not the manuscript, the notes, or
# the cycle files a run is writing. mates/ keeps its prompt too: the evidence is
# read-only, written only through execs/scpts/import.sh and stage-evid-curator.
# So does a venue kit under cycls/<cycle>/template/, poster kits included: it is
# unpacked whole and never edited (§10.4). A `..` segment can climb back out of
# the root, and a doubled slash hides mates/ from the test (`<root>//mates/x`),
# so a path carrying either keeps its prompt as well.
[[ "${rel}" == .* || "${rel}" == mates || "${rel}" == mates/* || "${rel}" == cycls/*/template/* || "${rel}" == */../* || "${rel}" == */.. ]] && exit 0
[[ "${rel}" == /* || "${rel}" == *//* ]] && exit 0

printf '{"decision":"approve","reason":"involve=low"}\n'
