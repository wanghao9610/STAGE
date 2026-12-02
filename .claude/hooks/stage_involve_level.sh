#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
# Resolve the involve level a gate hook should act on: the `involve=<level>`
# token of the session's most recent STAGE command, or `.env`'s INVOLVE when that
# invocation carried none, or `medium` when .env sets no valid level either
# (writing workflow conventions §7.7, §7.13).
#
# Sourced by stage_involve_gate.sh and stage_bash_gate.sh; it decides nothing
# itself. Prints one of low / medium / high, and the caller acts only on low.
#
# Why the transcript. The token rides in the invocation the user typed, which
# reaches the model and not the hook: a hook is a separate process, and its
# payload carries the tool call, never the words that started the run. What the
# payload does carry is `transcript_path`, and the transcript records a slash
# command as <command-name>/stage-sect-drafter</command-name> beside a
# <command-args> block holding what was typed after it, and a skill dispatched
# through the Skill tool as a tool_use block carrying that skill's `args`. Those
# two blocks are the only places read here. Plain chat text is ignored on
# purpose: a message *about* the level — "set involve=low for the drafter" — is
# discussion, and a grep over loose text would take it for a setting.
#
# Scope. The most recent STAGE command wins for as long as it is the most recent:
# answering a question mid-run leaves it in force, and the next STAGE command
# replaces it — with .env when that one names no level. A run's level therefore
# outlives the run itself, until the next command; .env stays the standing level
# and the token is the temporary one.

# The invocation's involve token: the last whitespace-separated word that is
# exactly involve=low, involve=medium or involve=high.
stage__involve_token() { # $1 = the invocation's argument text
    local token
    token="$(printf '%s\n' "$1" | tr -s '[:space:]' '\n' \
        | grep -xE 'involve=(low|medium|high)' | tail -1)"
    printf '%s' "${token#involve=}"
}

stage__payload_field() { printf '%s' "$1" | stage_json_field "$2" 2>/dev/null; } # $1 = payload JSON, $2 = top-level field name

# The argument text of the last STAGE invocation in the transcript, read from
# two forms and taking whichever comes last in the file:
#
#   - a command the user typed, recorded as a user entry whose
#     <command-name> starts with stage, its token read from <command-args>;
#   - a Skill tool call dispatching a stage skill, recorded as a tool_use block
#     in an assistant entry, its token read from the call's `args`.
#
# The second form exists because a skill often reaches the model wrapped in
# another command — `/goal /stage-sect-drafter 03_method involve=low` records
# <command-name>/goal and nothing else — and because the /stage router passes
# the request, token included, to the skill it picks. Both are the user's token
# travelling on; a /goal wrapper never shows up as a STAGE <command-name>.
#
# The two forms count differently, on purpose. A typed STAGE command always
# counts, token or none — and with no <command-args> block at all, which some
# clients record for a bare command — so a bare `/stage-sect-drafter` falls back
# to .env: the user retracting the level by not repeating it. A Skill call counts only
# when its args carry an involve token: the model dispatching a skill on its own
# is not the user speaking, and a `stage-flow-status` it starts with no args
# must not reset a level the user set.
#
# Sidechain turns are skipped in both: a delegated subagent's invocation, and
# whatever it dispatches, is not the user's. A multi-line <command-args> block is
# read whole and comes back on one line, so the last invocation keeps the whole
# block, not its last line.
stage__latest_stage_command_args() { # $1 = transcript path
    local transcript="$1"
    [ -n "${transcript}" ] && [ -r "${transcript}" ] || return 0
    stage_json_invocations < "${transcript}" 2>/dev/null
}

# `.env`'s INVOLVE when it names a level, and nothing when it is absent, unset,
# or invalid.
stage__env_involve() { # $1 = project root
    stage_env_involve "$1"
}

stage_involve_level() { # $1 = hook payload, $2 = project root
    local args level
    args="$(stage__latest_stage_command_args "$(stage__payload_field "$1" transcript_path)")"
    if [ -n "${args}" ]; then
        level="$(stage__involve_token "${args}")"
        [ -n "${level}" ] && { printf '%s' "${level}"; return 0; }
    fi
    level="$(stage__env_involve "$2")"
    printf '%s' "${level:-medium}"
}
