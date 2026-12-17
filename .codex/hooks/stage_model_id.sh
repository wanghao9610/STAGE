#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
# STAGE SessionStart hook (Codex CLI) — inject the runtime-reported model id into
# session context so skills record a real model_id instead of "unrecorded".
#
# Codex puts a `model` field (active model slug) on the SessionStart payload and
# accepts the same output shape as Claude Code: hookSpecificOutput.additionalContext.
# That field describes the moment the session opened; /model changes the model
# afterwards with no hook firing, so a session can write with one model while
# still holding the name of another.
#
# Codex also keeps a rollout file per session and stamps a `turn_context` record
# with the model of each turn. The injected context always states SessionStart's
# exact id directly, including when that rollout exists, and also hands the skill
# commands that resolve the live value before a write and verify the artifact
# afterwards. When `model` is absent, the honest SessionStart fallback per
# writing-workflow-conventions §8 is "unrecorded". Registered under
# [hooks.SessionStart] in .codex/hooks.json.

# --resolve <transcript_path> [session_model]: print the model of the last turn
# recorded in a rollout, or nothing at all. Run on demand by skills, per the line
# injected below. Prints nothing rather than failing, so "unrecorded" stays the
# fallback.
#
# session_model is what SessionStart reported. It stands in when the rollout
# names nothing yet, and is preferred over an identical id so that a suffix the
# rollout drops survives. It never wins over a different id — that difference is
# a mid-session switch, and the rollout is the one that saw it.
if [ "${1:-}" = "--resolve" ]; then
  transcript="${2:-}"
  session_model="${3:-}"
  resolved=""
  if [ -n "${transcript}" ] && [ -r "${transcript}" ]; then
    resolved=$(stage_json_models codex < "${transcript}" 2>/dev/null)
  fi

  if [ -z "${resolved}" ]; then
    [ -n "${session_model}" ] && [ "${session_model}" != "auto" ] && printf '%s\n' "${session_model}"
    exit 0
  fi
  case "${session_model}" in
    "${resolved}"|"${resolved}["*) printf '%s\n' "${session_model}" ;;
    *) printf '%s\n' "${resolved}" ;;
  esac
  exit 0
fi

# --check <artifact> <transcript_path> <session_model>: verify that the
# artifact's model_id matches what --resolve prints for the same rollout and
# session model, that is the rollout's last recorded model, falling back to
# SessionStart's exact id and finally to "unrecorded". A mismatch is a hard
# failure: producer skills must not report completion or commit the artifact.
# The check filters nothing, so skills run it only on a file that
# writing-workflow-conventions §8 requires to carry model_id in its frontmatter.
# A file under manus/ or mates/, a venue.yml, poster.tex or a template kit carries
# none, and a failure on one is never fixed by adding it.
if [ "${1:-}" = "--check" ]; then
  if [ "$#" -ne 4 ]; then
    printf '%s\n' \
      "usage: $0 --check <artifact> <transcript_path> <session_model>" >&2
    exit 2
  fi

  artifact="${2}"
  transcript="${3}"
  session_model="${4}"
  if [ ! -r "${artifact}" ]; then
    printf '%s\n' "stage_model_id.sh: cannot read artifact: ${artifact}" >&2
    exit 1
  fi

  # The session model goes along so the check expects exactly what the resolver
  # told the skill to write, suffix included.
  expected=$(bash "$0" --resolve "${transcript}" "${session_model}")
  if [ -z "${expected}" ] && [ -n "${session_model}" ] && [ "${session_model}" != "auto" ]; then
    expected="${session_model}"
  fi
  [ -n "${expected}" ] || expected="unrecorded"

  # STAGE artifacts carry model_id in one registered shape, a YAML frontmatter
  # key; refs_index.md gains a frontmatter block for it. Read only that block so
  # prose mentioning model_id cannot masquerade as metadata.
  actual=$(awk '
NR == 1 { if ($0 !~ /^---[[:space:]]*$/) exit; next }
/^---[[:space:]]*$/ { exit }
/^[[:space:]]*model_id[[:space:]]*:/ {
  line = $0
  sub(/^[[:space:]]*model_id[[:space:]]*:[[:space:]]*/, "", line)
  split(line, fields, /[[:space:]]+/)
  value = fields[1]
  gsub(/^[<"\047`]+/, "", value)
  gsub(/[>"\047`),.;]+$/, "", value)
  print value
  exit
}
' "${artifact}")

  if [ "${actual}" != "${expected}" ]; then
    [ -n "${actual}" ] || actual="<missing>"
    printf '%s\n' \
      "stage_model_id.sh: model_id mismatch in ${artifact}: expected '${expected}', found '${actual}'" >&2
    exit 1
  fi
  exit 0
fi

input=$(cat)

# Read one top-level string field from the payload.
payload_field() { printf '%s' "$input" | stage_json_field "$1" 2>/dev/null; }

model=$(payload_field model)
[ "${model}" = "auto" ] && model=""
transcript=$(payload_field transcript_path)
# Codex offers no project-directory variable, and registers this hook by the same
# relative path, which resolves from the project root a skill also runs in.
self=".codex/hooks/stage_model_id.sh"
printf -v transcript_arg '%q' "${transcript:-}"
printf -v model_arg '%q' "${model:-}"
ctx="STAGE provenance: session_model_id = ${model:-unrecorded}. This is the exact id SessionStart reported, stated directly even when a rollout exists. Before a STAGE skill records a model_id or a model_trail entry (writing-workflow-conventions section 8), run: bash ${self} --resolve ${transcript_arg} ${model_arg} — then copy its output verbatim; if it prints nothing, use session_model_id, and use 'unrecorded' only when both are absent. Never infer an id from a family description such as 'GPT-5 family'. After writing each file that section 8 requires to carry a model_id (never one under manus/ or mates/, a venue.yml, poster.tex, or a template kit), run: bash ${self} --check <artifact> ${transcript_arg} ${model_arg} — replacing <artifact> with its path. A nonzero result blocks reporting completion or committing."

# Encode context without losing quotes, backslashes or line breaks.
stage_json_context hook SessionStart "${ctx}"
