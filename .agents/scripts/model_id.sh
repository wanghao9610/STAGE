#!/usr/bin/env bash
# Shared core for STAGE's model_id provenance hooks across all 9 harnesses
# (writing workflow conventions §8). Sourced by each harness's thin
# stage_model_id.sh adapter.
# Entrypoint: stage_model_id_run <root> <harness> [args...]
#   harness: agy | claude | codex | cursor | devin | dsh | kimi-code | pi | qwen
# Requires Bash 3.2 and POSIX awk (zero jq/Python/Perl dependency).

if declare -F stage_model_id_run >/dev/null 2>&1; then
    return 0 2>/dev/null || exit 0
fi

_stage_mid_dir="${BASH_SOURCE[0]}"
case "${_stage_mid_dir}" in */*) _stage_mid_dir="${_stage_mid_dir%/*}" ;; *) _stage_mid_dir=. ;; esac

STAGE_MODEL_ID_CONVENTIONS="${STAGE_MODEL_ID_CONVENTIONS:-writing-workflow-conventions section 8}"

stage__mid_load_json() {
    # shellcheck source=json.sh
    source "${_stage_mid_dir}/json.sh" || {
        echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2
        exit 1
    }
}

# Print the resolved model id from a Codex rollout, preserving a richer matching
# session suffix (e.g. gpt-5.6-sol[1m] over gpt-5.6-sol) when requested.
stage__mid_resolve_codex() { # $1 = transcript, $2 = session_model
    local transcript="${1:-}" session_model="${2:-}" resolved=""
    stage__mid_load_json
    if [ -n "${transcript}" ] && [ -r "${transcript}" ]; then
        resolved="$(stage_json_models codex < "${transcript}" 2>/dev/null || true)"
    fi
    if [ -z "${resolved}" ]; then
        [ -n "${session_model}" ] && [ "${session_model}" != "auto" ] && printf '%s\n' "${session_model}"
        return 0
    fi
    case "${session_model}" in
        "${resolved}"|"${resolved}["*) printf '%s\n' "${session_model}" ;;
        *) printf '%s\n' "${resolved}" ;;
    esac
}

# Pluggable artifact resolver for Codex `--check` (no-op in STAGE).
if ! declare -F stage__model_id_resolve_artifact >/dev/null 2>&1; then
    stage__model_id_resolve_artifact() { return 0; }
fi

# Codex `--check <artifact> <transcript_path> <session_model>`.
stage__mid_codex_check() { # $@ = args starting at --check
    if [ "$#" -ne 4 ]; then
        printf '%s\n' "usage: $0 --check <artifact> <transcript_path> <session_model>" >&2
        return 2
    fi
    local artifact="$2" transcript="$3" session_model="$4" expected actual
    if [ ! -r "${artifact}" ]; then
        printf '%s\n' "stage_model_id.sh: cannot read artifact: ${artifact}" >&2
        return 1
    fi
    stage__model_id_resolve_artifact "${artifact}" || return 1

    expected="$(stage__mid_resolve_codex "${transcript}" "${session_model}")"
    [ -n "${expected}" ] || expected="unrecorded"

    # STAGE artifacts carry model_id in a YAML frontmatter block at the top of
    # the file; read only that block (or leading header) so prose mentioning
    # model_id cannot masquerade as metadata.
    actual="$(LC_ALL=C awk '
function first_token(value) {
  sub(/^[[:space:]<"\047`]+/, "", value)
  sub(/([[:space:]]|-->|）|。|，|；|[>"\047`),;]).*$/, "", value)
  sub(/\.+$/, "", value)
  return value
}
{ sub(/\r$/, "") }
NR == 1 { if ($0 !~ /^---[[:space:]]*$/) exit; next }
/^---[[:space:]]*$/ { exit }
/^[[:space:]]*model_id[[:space:]]*:/ {
  line = $0
  sub(/^[[:space:]]*model_id[[:space:]]*:[[:space:]]*/, "", line)
  print first_token(line)
  exit
}
' "${artifact}")"

    if [ "${actual}" != "${expected}" ]; then
        [ -n "${actual}" ] || actual="<missing>"
        printf '%s\n' "stage_model_id.sh: model_id mismatch in ${artifact}: expected '${expected}', found '${actual}'" >&2
        return 1
    fi
    return 0
}

# Atomically deduplicate Kimi Code's UserPromptSubmit model_id injection per
# (UID, project-path hash, session_id) with 7-day stale marker cleanup.
# Returns 1 when already emitted for this session/project, 0 when it should emit.
stage__mid_kimi_dedup() { # $1 = root, $2 = raw stdin payload
    local root="$1" input="$2" sid uid proj_hash marker_dir marker tmp=""
    sid="$(printf '%s' "${input}" | stage_json_field session_id 2>/dev/null | LC_ALL=C tr -cd 'A-Za-z0-9._-')"
    case "${sid}" in
        ''|.|..) return 0 ;;
    esac
    uid="${UID:-$(id -u 2>/dev/null || printf 0)}"
    proj_hash="$(printf '%s' "${root}" | cksum 2>/dev/null | awk '{print $1}' || true)"
    [ -n "${proj_hash}" ] || proj_hash="0"
    marker_dir="${TMPDIR:-/tmp}/stage-kimi-${uid}"
    marker="${marker_dir}/model_id_${proj_hash}_${sid}"
    if [ -d "${marker_dir}" ] && [ -O "${marker_dir}" ] && [ ! -L "${marker_dir}" ]; then
        if [ -f "${marker}" ] && [ -O "${marker}" ] && [ ! -L "${marker}" ]; then
            return 1
        fi
    fi
    if mkdir -p "${marker_dir}" 2>/dev/null && chmod 700 "${marker_dir}" 2>/dev/null && \
       [ -d "${marker_dir}" ] && [ -O "${marker_dir}" ] && [ ! -L "${marker_dir}" ]; then
        tmp="$(mktemp "${marker_dir}/.tmp.XXXXXX" 2>/dev/null)" || tmp=""
        if [ -n "${tmp}" ]; then
            chmod 600 "${tmp}" 2>/dev/null || true
            mv -f -- "${tmp}" "${marker}" 2>/dev/null || rm -f -- "${tmp}" 2>/dev/null || true
        fi
        find "${marker_dir}" -maxdepth 1 -type f -mtime +7 -exec rm -f -- {} + 2>/dev/null || true
    fi
    return 0
}

# Unified entrypoint for all 9 harnesses.
# Usage: stage_model_id_run <root> <harness> [args...]
stage_model_id_run() {
    local root="$1" harness="$2"
    shift 2
    local conv="${STAGE_MODEL_ID_CONVENTIONS}"
    local input="" model="" concrete_model="" transcript="" resolved="" found="" delegate=""
    local session_id="" agent_id="" agent_transcript="" self="" self_arg=""
    local transcript_arg="" model_arg="" agent_arg="" ctx="" cfg=""

    case "${harness}" in
        pi)
            model="${1:-}"
            if [ -n "${model}" ]; then
                printf '%s\n' "STAGE provenance: this session's runtime-reported model id is ${model}. When a STAGE skill records a model_id or a model_trail entry (${conv}), copy this exact string verbatim; do not write 'unrecorded'. If the model changes mid-session, a new line like this one arrives with the new id — the last one you were given is the one writing."
            else
                printf '%s\n' "STAGE provenance: the runtime stated no model id for this session. When a STAGE skill records a model_id or a model_trail entry (${conv}), write 'unrecorded' and do not guess."
            fi
            return 0
            ;;

        agy)
            stage__mid_load_json
            if [ "${1:-}" = "--resolve" ]; then
                transcript="${2:-}"
                model="${3:-}"
                if [ -n "${transcript}" ] && [ -r "${transcript}" ]; then
                    resolved="$(stage_json_models agy < "${transcript}" 2>/dev/null || true)"
                fi
                if [ -n "${resolved}" ]; then
                    printf '%s\n' "${resolved}"
                elif [ -n "${model}" ] && [ "${model}" != "auto" ]; then
                    printf '%s\n' "${model}"
                fi
                return 0
            fi
            input="$(cat)"
            stage_json_read "${input}" model 'modelName' transcript 'transcriptPath'
            if [ -n "${model}" ] && [ "${model}" != "auto" ]; then
                concrete_model="${model}"
            fi
            self=".agy/hooks/stage_model_id.sh"
            printf -v transcript_arg '%q' "${transcript}"
            printf -v model_arg '%q' "${concrete_model}"
            if [ -n "${transcript}" ]; then
                ctx="STAGE provenance: read this session's model id when you record it, not from memory — the runtime states it at session start only, and switching models changes it afterwards without firing a hook. Before a STAGE skill records a model_id or a model_trail entry (${conv}), run: bash ${self} --resolve ${transcript_arg}${concrete_model:+ ${model_arg}} — then copy what it prints verbatim. Write 'unrecorded' only if it prints nothing, and do not guess."
            elif [ -n "${concrete_model}" ]; then
                ctx="STAGE provenance: this session's runtime-reported model id is ${concrete_model}, and the runtime named no transcript to check it against later. When a STAGE skill records a model_id or a model_trail entry (${conv}), copy this exact string verbatim; do not write 'unrecorded'."
            else
                ctx="STAGE provenance: the runtime stated no concrete model id for this session (modelName=${model:-unset}) and named no transcript to recover it from. If the runtime's own session context names a concrete model id, copy it verbatim; otherwise write 'unrecorded' and do not guess (${conv})."
            fi
            stage_json_context agy SessionStart "${ctx}"
            ;;

        claude)
            stage__mid_load_json
            if [ "${1:-}" = "--resolve" ]; then
                transcript="${2:-}"
                model="${3:-}"
                if [ -n "${transcript}" ] && [ ! -r "${transcript}" ]; then
                    case "${transcript}" in
                        */subagents/agent-*.jsonl)
                            found="$(find "$(dirname -- "${transcript}")" -type f \
                                -name "$(basename -- "${transcript}")" 2>/dev/null | head -1)"
                            [ -n "${found}" ] && transcript="${found}" ;;
                    esac
                fi
                case "${transcript}" in
                    */subagents/*agent-*.jsonl) delegate=true ;;
                    *) delegate=false ;;
                esac
                if [ -n "${transcript}" ] && [ -r "${transcript}" ]; then
                    resolved="$(stage_json_models claude "${delegate}" < "${transcript}" 2>/dev/null || true)"
                fi
                if [ -z "${resolved}" ]; then
                    [ -n "${model}" ] && printf '%s\n' "${model}"
                    return 0
                fi
                case "${model}" in
                    "${resolved}"|"${resolved}["*) printf '%s\n' "${model}" ;;
                    *) printf '%s\n' "${resolved}" ;;
                esac
                return 0
            fi
            input="$(cat)"
            self=".claude/hooks/stage_model_id.sh"
            if [ "${1:-}" = "--subagent" ]; then
                stage_json_read "${input}" session_id 'session_id' transcript 'transcript_path' agent_id 'agent_id'
                if [ -z "${session_id}" ] || [ -z "${transcript}" ] || [ -z "${agent_id}" ]; then
                    printf '{}\n'
                    return 0
                fi
                case "${transcript}" in
                    */subagents/*agent-*.jsonl) agent_transcript="${transcript}" ;;
                    *) agent_transcript="$(dirname -- "${transcript}")/${session_id}/subagents/agent-${agent_id}.jsonl" ;;
                esac
                printf -v agent_arg '%q' "${agent_transcript}"
                ctx="STAGE provenance: this run is a delegate; the model id you record is this delegate's, not the session's. Before a STAGE skill records a model_id or a model_trail entry (${conv}), run: bash ${self} --resolve ${agent_arg} — at the moment you write, not earlier — then copy what it prints verbatim. Write 'unrecorded' only if it prints nothing, and do not guess."
                stage_json_context hook SubagentStart "${ctx}"
                return 0
            fi
            stage_json_read "${input}" model 'model' transcript 'transcript_path'
            printf -v transcript_arg '%q' "${transcript}"
            printf -v model_arg '%q' "${model}"
            if [ -n "${transcript}" ]; then
                ctx="STAGE provenance: read this session's model id when you record it, not from memory — the runtime states it at session start only, and /model changes it afterwards without saying so. Before a STAGE skill records a model_id or a model_trail entry (${conv}), run: bash ${self} --resolve ${transcript_arg}${model:+ ${model_arg}} — then copy what it prints verbatim. Write 'unrecorded' only if it prints nothing, and do not guess."
            elif [ -n "${model}" ]; then
                ctx="STAGE provenance: this session's runtime-reported model id is ${model}, and the runtime named no transcript to check it against later. When a STAGE skill records a model_id or a model_trail entry (${conv}), copy this exact string verbatim; do not write 'unrecorded'. If you switch models mid-session, this string is the one you started with, not the one writing."
            else
                ctx="STAGE provenance: the runtime stated no model id for this session and named no transcript to recover it from. When a STAGE skill records a model_id or a model_trail entry (${conv}), write 'unrecorded' and do not guess."
            fi
            stage_json_context hook SessionStart "${ctx}"
            ;;

        codex)
            stage__mid_load_json
            if [ "${1:-}" = "--resolve" ]; then
                stage__mid_resolve_codex "${2:-}" "${3:-}"
                return 0
            fi
            if [ "${1:-}" = "--check" ]; then
                stage__mid_codex_check "$@"
                return $?
            fi
            input="$(cat)"
            stage_json_read "${input}" model 'model' transcript 'transcript_path'
            [ "${model}" = "auto" ] && model=""
            self=".codex/hooks/stage_model_id.sh"
            printf -v transcript_arg '%q' "${transcript}"
            printf -v model_arg '%q' "${model}"
            ctx="STAGE provenance: session_model_id = ${model:-unrecorded}. This is the exact id SessionStart reported, stated directly even when a rollout exists. Before a STAGE skill records a model_id or a model_trail entry (${conv}), run: bash ${self} --resolve ${transcript_arg} ${model_arg} — then copy its output verbatim; if it prints nothing, use session_model_id, and use 'unrecorded' only when both are absent. Never infer an id from a family description such as 'GPT-5 family'. After writing each file that section 8 requires to carry a model_id (never one under manus/ or mates/, a venue.yml, poster.tex, or a template kit), run: bash ${self} --check <artifact> ${transcript_arg} ${model_arg} — replacing <artifact> with its path. A nonzero result blocks reporting completion or committing."
            stage_json_context hook SessionStart "${ctx}"
            ;;

        cursor)
            stage__mid_load_json
            input="$(cat)"
            stage_json_read "${input}" model 'model_id|model'
            if [ -n "${model}" ]; then
                ctx="STAGE provenance: this session's runtime-reported model id is ${model}. When a STAGE skill records a model_id or a model_trail entry (${conv}), copy this exact string verbatim; do not write 'unrecorded'."
            else
                ctx="STAGE provenance: the runtime stated no model id for this session. When a STAGE skill records a model_id or a model_trail entry (${conv}), write 'unrecorded' and do not guess."
            fi
            stage_json_context cursor sessionStart "${ctx}"
            ;;

        devin)
            stage__mid_load_json
            if [ "${1:-}" = "--resolve" ]; then
                model="${3:-}"
                [ -n "${model}" ] && [ "${model}" != "auto" ] && printf '%s\n' "${model}"
                return 0
            fi
            input="$(cat)"
            stage_json_read "${input}" model 'model'
            if [ -n "${model}" ]; then
                ctx="STAGE provenance: this session's runtime-reported model id is ${model}. When a STAGE skill records a model_id or a model_trail entry (${conv}), copy this exact string verbatim; do not write 'unrecorded'. If you switch models mid-session, this string is the one you started with, not the one writing."
            else
                ctx="STAGE provenance: the runtime stated no model id for this session and named no transcript to recover it from. When a STAGE skill records a model_id or a model_trail entry (${conv}), write 'unrecorded' and do not guess."
            fi
            stage_json_context devin SessionStart "${ctx}"
            ;;

        dsh)
            stage__mid_load_json
            if [ "${1:-}" = "--resolve" ]; then
                transcript="${2:-${DSH_SESSION_JSONL:-}}"
                [ -n "${transcript}" ] && [ -r "${transcript}" ] || return 0
                case "${transcript}" in
                    *.zst|*.zstd)
                        command -v zstd >/dev/null 2>&1 || return 0
                        resolved="$(zstd -dcq -- "${transcript}" 2>/dev/null | stage_json_models dsh 2>/dev/null || true)" ;;
                    *)
                        resolved="$(stage_json_models dsh < "${transcript}" 2>/dev/null || true)" ;;
                esac
                [ -n "${resolved}" ] && printf '%s\n' "${resolved}"
                return 0
            fi
            input="$(cat)"
            stage_json_read "${input}" transcript 'transcript_path'
            self="${CLAUDE_PROJECT_DIR:-.}/.dsh/hooks/stage_model_id.sh"
            printf -v self_arg '%q' "${self}"
            printf -v transcript_arg '%q' "${transcript}"
            if [ -n "${transcript}" ]; then
                ctx="STAGE provenance: read this session's model id when you record it, not from memory — DSH states no model at session start, and the route can change afterwards without saying so. Before a STAGE skill records a model_id or a model_trail entry (${conv}), run: bash ${self_arg} --resolve ${transcript_arg} — then copy what it prints verbatim. Write 'unrecorded' only if it prints nothing, and do not guess."
            else
                ctx="STAGE provenance: DSH named no session log for this session, so the model id cannot be recovered from it. Before a STAGE skill records a model_id or a model_trail entry (${conv}), try: bash ${self_arg} --resolve — with no argument it reads DSH_SESSION_JSONL from the shell environment. Write 'unrecorded' if it prints nothing, and do not guess."
            fi
            stage_json_context hook SessionStart "${ctx}"
            ;;

        kimi|kimi-code)
            stage__mid_load_json
            input="$(cat)"
            stage__mid_kimi_dedup "${root}" "${input}" || return 0
            cfg="${KIMI_CODE_HOME:-${HOME}/.kimi-code}/config.toml"
            if [ -f "${cfg}" ]; then
                model="$(LC_ALL=C awk '
                    { sub(/\r$/, "") }
                    /^[[:space:]]*\[/ { exit }
                    /^[[:space:]]*default_model[[:space:]]*=/ {
                        sub(/^[^=]*=[[:space:]]*/, "")
                        q = sprintf("%c", 39)
                        if (substr($0, 1, 1) == "\"") {
                            sub(/^"/, ""); sub(/".*$/, "")
                        } else if (substr($0, 1, 1) == q) {
                            sub("^" q, ""); sub(q ".*$", "")
                        } else {
                            sub(/[[:space:]]*#.*$/, ""); sub(/[[:space:]]+$/, "")
                        }
                        print; exit
                    }' "${cfg}")"
            fi
            if [ -n "${model}" ]; then
                ctx="STAGE provenance: this Kimi session has configured default model ${model} (from config.toml; the active model may differ if it was overridden with kimi -m or /model). When a STAGE skill records a model_id or a model_trail entry (${conv}), record the model actually answering — normally ${model} — verbatim; do not write 'unrecorded'."
            else
                ctx="STAGE provenance: no Kimi default model could be read from config.toml. When a STAGE skill records a model_id or a model_trail entry (${conv}), record the model you are running if known, otherwise write 'unrecorded'; do not guess."
            fi
            printf '%s\n' "${ctx}"
            return 0
            ;;

        qwen)
            stage__mid_load_json
            if [ "${1:-}" = "--resolve" ]; then
                transcript="${2:-}"
                model="${3:-}"
                if [ -n "${transcript}" ] && [ -r "${transcript}" ]; then
                    resolved="$(stage_json_models qwen < "${transcript}" 2>/dev/null || true)"
                fi
                if [ -n "${resolved}" ]; then
                    printf '%s\n' "${resolved}"
                elif [ -n "${model}" ] && [ "${model}" != "auto" ]; then
                    printf '%s\n' "${model}"
                fi
                return 0
            fi
            input="$(cat)"
            stage_json_read "${input}" model 'model' transcript 'transcript_path'
            [ "${model}" = "auto" ] && model=""
            self=".qwen/hooks/stage_model_id.sh"
            printf -v transcript_arg '%q' "${transcript}"
            printf -v model_arg '%q' "${model}"
            if [ -n "${transcript}" ]; then
                ctx="STAGE provenance: read this session's model id when you record it, not from memory — the runtime states it at session start only, and /model changes it afterwards without saying so. Before a STAGE skill records a model_id or a model_trail entry (${conv}), run: bash ${self} --resolve ${transcript_arg}${model:+ ${model_arg}} — then copy what it prints verbatim. Write 'unrecorded' only if it prints nothing, and do not guess."
            elif [ -n "${model}" ]; then
                ctx="STAGE provenance: this session's runtime-reported model id is ${model}, and the runtime named no transcript to check it against later. When a STAGE skill records a model_id or a model_trail entry (${conv}), copy this exact string verbatim; do not write 'unrecorded'. If you switch models mid-session, this string is the one you started with, not the one writing."
            else
                ctx="STAGE provenance: the runtime stated no model id for this session and named no transcript to recover it from. When a STAGE skill records a model_id or a model_trail entry (${conv}), write 'unrecorded' and do not guess."
            fi
            stage_json_context hook SessionStart "${ctx}"
            ;;

        *)
            printf '%s\n' "stage_model_id_run: unknown harness '${harness}'" >&2
            return 2
            ;;
    esac
}
