#!/usr/bin/env bash
set -euo pipefail

# execs/scpts/import.sh — snapshot evidence from a STAR, STAGE, STORY, or
# generic research repository into read-only mates/<slug>/ and record every
# file in mates/MANIFEST.md.
#
# Evidence flows one way (conventions §9): numbers live upstream. To fix one,
# fix it at the source and re-import — never edit mates/ in place. Entries with
# source-type: manual belong to --register / /stage-evid-curator and are never
# touched by repository imports.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "${SCRIPT_DIR}/../.." && pwd -P)"
ENV_FILE="${ROOT_DIR}/.env"
MANIFEST="${ROOT_DIR}/mates/MANIFEST.md"

OPT_SOURCE=""
OPT_SLUG=""
MODE="import"
FORCE=false
NOTE_TEXT=""
OWNER_TEXT="author"
CREATED_TEXT=""
REGISTER_PATHS=()
IMPACT_PATHS=()

if [[ -r "${SCRIPT_DIR}/inputs.sh" ]]; then
    # shellcheck source=inputs.sh
    source "${SCRIPT_DIR}/inputs.sh"
fi
if ! declare -F stage_env_value >/dev/null 2>&1; then
    stage_env_value() {
        local key="$1" file="${2:-${ENV_FILE}}" val
        [[ -f "${file}" && -r "${file}" ]] || return 0
        val="$(LC_ALL=C sed -n "s/^[[:space:]]*\(export[[:space:]][[:space:]]*\)\{0,1\}${key}=[[:space:]]*//p" "${file}" | tail -1)"
        val="${val%$'\r'}"
        val="${val%"${val##*[![:space:]]}"}"
        case "${val}" in
            \"*\") val="${val#\"}"; val="${val%\"}" ;;
            \'*\') val="${val#\'}"; val="${val%\'}" ;;
        esac
        printf '%s' "${val}"
    }
fi
if ! declare -F stage_sha256 >/dev/null 2>&1; then
    stage_sha256() {
        local file="$1"
        [[ -f "${file}" && -r "${file}" ]] || { printf 'stage_sha256: cannot read %s\n' "${file}" >&2; return 1; }
        if command -v shasum >/dev/null 2>&1; then
            shasum -a 256 -- "${file}" | LC_ALL=C awk '{print $1}'
        elif command -v sha256sum >/dev/null 2>&1; then
            sha256sum -- "${file}" | LC_ALL=C awk '{print $1}'
        else
            printf 'stage_sha256: neither shasum nor sha256sum is installed.\n' >&2
            return 1
        fi
    }
fi

log() {
    printf '[STAGE import] %s\n' "$*"
}

fail() {
    printf '[STAGE import] ERROR: %s\n' "$*" >&2
    exit 1
}

usage() {
    cat <<'EOF'
Usage: bash execs/scpts/import.sh [--source PATH] [--slug NAME] [--force]
       bash execs/scpts/import.sh [--source PATH] [--slug NAME] --diff [SLUG]
       bash execs/scpts/import.sh --check [--slug NAME]
       bash execs/scpts/import.sh --verify
       bash execs/scpts/import.sh --register --path FILE [--path FILE ...] [--note TEXT] [--owner NAME] [--created YYYY-MM-DD]
       bash execs/scpts/import.sh --impact PATH [PATH ...]

Snapshot evidence from a STAR, STAGE, STORY, or generic research repository
into mates/<slug>/, mirroring upstream paths, and record every file in
mates/MANIFEST.md with its fingerprint: source-type, source, source-commit,
source-stamp, sha256, imported date, optional pinned marker, and covers.
Re-imports preserve curated covers:, - pinned:, and imported: on unchanged
bytes, and refuse overwriting tampered local copies without --force.

Options:
  --source PATH   Source repo (default: RESEARCH_HOME from .env).
  --slug NAME     Destination mates/<slug>/ (default: the source directory's
                  basename, lowercased).
  --diff [SLUG]   Read-only staleness report. Bare, checks every non-manual
                  slug recorded in mates/MANIFEST.md against its recorded
                  source ($RESEARCH_HOME expanded); before the first import,
                  previews RESEARCH_HOME against mates/<its basename>/. With
                  --source, --slug, or positional SLUG, compares that one
                  upstream. Exits 0 clean, 2 drifted/tampered, 1 error or
                  unreachable source. Writes nothing.
  --check         Verify full mates/MANIFEST.md SHA-256 integrity, find
                  unregistered files under mates/, and run per-slug upstream
                  diff where reachable (honoring - pinned:). Exits 0 clean,
                  2 issues, 1 error.
  --verify        Offline read-only integrity and coverage check over all
                  entries in mates/MANIFEST.md plus unregistered files under
                  mates/. Reports ok, tampered, missing, unregistered, or
                  unchecked per path. Exits 0 clean, 2 issues, 1 error.
  --register      Register manual artifact(s) into mates/manual/ atomically
                  and record them in mates/MANIFEST.md.
  --impact        List notes/claims.md IDs and manus/ % src: lines citing
                  each named mates/ path.
  --force         In import mode, allow overwriting a local copy whose on-disk
                  sha256 no longer matches mates/MANIFEST.md (tampered).
  -h, --help      Show this help message.
EOF
}

set_mode() {
    local want="$1"
    if [[ "${MODE}" != "import" && "${MODE}" != "${want}" ]]; then
        fail "cannot combine --${MODE} with --${want}."
    fi
    MODE="${want}"
}

while (( $# > 0 )); do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --source)
            [[ $# -ge 2 && -n "$2" ]] || fail "--source requires a path."
            OPT_SOURCE="$2"
            shift 2
            ;;
        --source=*)
            OPT_SOURCE="${1#*=}"
            [[ -n "${OPT_SOURCE}" ]] || fail "--source requires a path."
            shift
            ;;
        --slug)
            [[ $# -ge 2 && -n "$2" ]] || fail "--slug requires a name."
            OPT_SLUG="$2"
            shift 2
            ;;
        --slug=*)
            OPT_SLUG="${1#*=}"
            [[ -n "${OPT_SLUG}" ]] || fail "--slug requires a name."
            shift
            ;;
        --diff)
            set_mode diff
            shift
            if (( $# > 0 )) && [[ "$1" != -* && -z "${OPT_SLUG}" ]]; then
                OPT_SLUG="$1"
                shift
            fi
            ;;
        --check)
            set_mode check
            shift
            ;;
        --verify)
            set_mode verify
            shift
            ;;
        --register)
            set_mode register
            shift
            ;;
        --path)
            [[ $# -ge 2 && -n "$2" ]] || fail "--path requires a file path."
            REGISTER_PATHS+=("$2")
            shift 2
            ;;
        --path=*)
            REGISTER_PATHS+=("${1#*=}")
            shift
            ;;
        --note|--covers)
            (( $# >= 2 )) || fail "$1 requires text."
            NOTE_TEXT="$2"
            shift 2
            ;;
        --note=*|--covers=*)
            NOTE_TEXT="${1#*=}"
            shift
            ;;
        --owner)
            [[ $# -ge 2 && -n "$2" ]] || fail "--owner requires a name."
            OWNER_TEXT="$2"
            shift 2
            ;;
        --owner=*)
            OWNER_TEXT="${1#*=}"
            shift
            ;;
        --created)
            [[ $# -ge 2 && -n "$2" ]] || fail "--created requires a date (YYYY-MM-DD or unknown)."
            CREATED_TEXT="$2"
            shift 2
            ;;
        --created=*)
            CREATED_TEXT="${1#*=}"
            shift
            ;;
        --impact)
            set_mode impact
            shift
            while (( $# > 0 )) && [[ "$1" != -* ]]; do
                IMPACT_PATHS+=("$1")
                shift
            done
            ;;
        --force)
            FORCE=true
            shift
            ;;
        *)
            if [[ "${MODE}" == "impact" ]]; then
                IMPACT_PATHS+=("$1")
                shift
            else
                fail "Unknown argument: $1. Run 'bash execs/scpts/import.sh --help' for usage."
            fi
            ;;
    esac
done

RESEARCH_HOME="${RESEARCH_HOME:-$(stage_env_value RESEARCH_HOME "${ENV_FILE}")}"
RH_DIR=""
if [[ -n "${RESEARCH_HOME}" && -d "${RESEARCH_HOME}" ]]; then
    RH_DIR="$(cd -- "${RESEARCH_HOME}" 2>/dev/null && pwd -P)" || RH_DIR=""
fi

TEMP_DIR="$(mktemp -d)"
trap 'rm -rf -- "${TEMP_DIR}"' EXIT

expand_source_path() {
    local raw="$1"
    case "${raw}" in
        '$RESEARCH_HOME')
            [[ -n "${RH_DIR}" ]] && printf '%s' "${RH_DIR}" || printf '%s' "${raw}" ;;
        '$RESEARCH_HOME/'*)
            [[ -n "${RH_DIR}" ]] && printf '%s/%s' "${RH_DIR}" "${raw#\$RESEARCH_HOME/}" || printf '%s' "${raw}" ;;
        '${RESEARCH_HOME}')
            [[ -n "${RH_DIR}" ]] && printf '%s' "${RH_DIR}" || printf '%s' "${raw}" ;;
        '${RESEARCH_HOME}/'*)
            [[ -n "${RH_DIR}" ]] && printf '%s/%s' "${RH_DIR}" "${raw#\$\{RESEARCH_HOME\}/}" || printf '%s' "${raw}" ;;
        *)
            printf '%s' "${raw}" ;;
    esac
}

format_source_path() {
    local src_dir="$1" rel="$2" sub
    if [[ -n "${RH_DIR}" ]]; then
        if [[ "${src_dir}" == "${RH_DIR}" ]]; then
            printf '$RESEARCH_HOME/%s' "${rel}"
            return 0
        elif [[ "${src_dir}" == "${RH_DIR}/"* ]]; then
            sub="${src_dir#"${RH_DIR}/"}"
            printf '$RESEARCH_HOME/%s/%s' "${sub}" "${rel}"
            return 0
        fi
    fi
    printf '%s/%s' "${src_dir}" "${rel}"
}

# Parse existing MANIFEST.md once into US (\037)-delimited records:
#   1:key  2:sha256  3:covers  4:pinned  5:source_type  6:source
#   7:source_commit  8:source_stamp  9:imported
parse_manifest() {
    local out="$1"
    : > "${out}"
    [[ -f "${MANIFEST}" ]] || return 0
    [[ -r "${MANIFEST}" ]] || fail "cannot read ${MANIFEST}."
    LC_ALL=C awk '
        function flush() {
            if (key != "") {
                printf "%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\n",
                    key, sha, covers, pinned, stype, src, scommit, sstamp, imp
            }
            key = ""; sha = ""; covers = ""; pinned = ""; stype = ""; src = ""
            scommit = ""; sstamp = ""; imp = ""
        }
        { sub(/\r$/, "") }
        /^## / {
            flush()
            key = substr($0, 4)
            sub(/[[:space:]]+$/, "", key)
            next
        }
        key == "" { next }
        /^- sha256:[[:space:]]*/        { sha = $0;     sub(/^- sha256:[[:space:]]*/, "", sha);        sub(/[[:space:]]+$/, "", sha); next }
        /^- covers:[[:space:]]*/        { covers = $0;  sub(/^- covers:[[:space:]]*/, "", covers);     sub(/[[:space:]]+$/, "", covers); next }
        /^- pinned:[[:space:]]*/        { pinned = $0;  sub(/^- pinned:[[:space:]]*/, "", pinned);     sub(/[[:space:]]+$/, "", pinned); next }
        /^- source-type:[[:space:]]*/   { stype = $0;   sub(/^- source-type:[[:space:]]*/, "", stype); sub(/[[:space:]]+$/, "", stype); next }
        /^- source:[[:space:]]*/        { src = $0;     sub(/^- source:[[:space:]]*/, "", src);        sub(/[[:space:]]+$/, "", src); next }
        /^- source-commit:[[:space:]]*/ { scommit = $0; sub(/^- source-commit:[[:space:]]*/, "", scommit); sub(/[[:space:]]+$/, "", scommit); next }
        /^- source-stamp:[[:space:]]*/  { sstamp = $0;  sub(/^- source-stamp:[[:space:]]*/, "", sstamp);  sub(/[[:space:]]+$/, "", sstamp); next }
        /^- imported:[[:space:]]*/      { imp = $0;     sub(/^- imported:[[:space:]]*/, "", imp);      sub(/[[:space:]]+$/, "", imp); next }
        END { flush() }
    ' "${MANIFEST}" > "${out}"
}

parsed_has_key() {
    local parsed="$1" want_key="$2"
    [[ -s "${parsed}" ]] || return 1
    STAGE_KEY="${want_key}" LC_ALL=C awk -F '\037' '
        BEGIN { k = ENVIRON["STAGE_KEY"] }
        $1 == k { found = 1; exit }
        END { exit !found }
    ' "${parsed}"
}

parsed_field() {
    local parsed="$1" want_key="$2" col="$3"
    [[ -s "${parsed}" ]] || return 0
    STAGE_KEY="${want_key}" STAGE_COL="${col}" LC_ALL=C awk -F '\037' '
        BEGIN { k = ENVIRON["STAGE_KEY"]; c = ENVIRON["STAGE_COL"] + 0 }
        $1 == k { print $c; exit }
    ' "${parsed}"
}

# Atomically apply all staged manifest block updates in ONE pass over MANIFEST.md.
# Trims trailing whitespace on existing `## ` headings to prevent duplicate blocks.
apply_manifest_updates() {
    local index_file="$1" out_tmp
    mkdir -p "${ROOT_DIR}/mates"
    if [[ ! -f "${MANIFEST}" ]]; then
        {
            printf '# Evidence manifest\n\n'
            printf 'One `##` entry per file under `mates/`. Imported entries (`star`, `stage`,\n'
            printf '`story`, `generic`) are managed by `execs/scpts/import.sh`; entries with\n'
            printf '`source-type: manual` are written by `--register` / `/stage-evid-curator`\n'
            printf 'and never touched by repository imports. Entry format: conventions §8.\n\n'
            printf '<!-- entries below -->\n'
        } > "${MANIFEST}"
        log "Created mates/MANIFEST.md (it was missing)."
    fi
    out_tmp="$(mktemp "${ROOT_DIR}/mates/.MANIFEST.md.XXXXXX")"
    STAGE_INDEX="${index_file}" LC_ALL=C awk '
        BEGIN {
            idx = ENVIRON["STAGE_INDEX"]
            n_order = 0
            while ((getline line < idx) > 0) {
                tab = index(line, "\t")
                if (!tab) continue
                k = substr(line, 1, tab - 1)
                bf = substr(line, tab + 1)
                blocks[k] = bf
                order[++n_order] = k
            }
            close(idx)
            last_blank = 1
            skip = 0
        }
        function emit_block(bf,    l) {
            while ((getline l < bf) > 0) print l
            close(bf)
        }
        { sub(/\r$/, "") }
        /^## / {
            h = substr($0, 4)
            sub(/[[:space:]]+$/, "", h)
            if (skip) {
                print ""
                skip = 0
            }
            if (h in blocks) {
                if (!done[h]) {
                    if (!last_blank) print ""
                    emit_block(blocks[h])
                    done[h] = 1
                    last_blank = 0
                }
                skip = 1
                next
            }
        }
        !skip {
            print
            last_blank = ($0 == "")
        }
        END {
            for (i = 1; i <= n_order; i++) {
                k = order[i]
                if (!done[k]) {
                    if (!last_blank) print ""
                    emit_block(blocks[k])
                    last_blank = 0
                }
            }
        }
    ' "${MANIFEST}" > "${out_tmp}"
    mv -f "${out_tmp}" "${MANIFEST}"
}

detect_source_type() {
    local sdir="$1"
    if [[ -d "${sdir}/.story" ]]; then
        printf 'story'
    elif [[ -d "${sdir}/.stage" || ( -f "${sdir}/notes/claims.md" && -d "${sdir}/manus/secs" ) ]]; then
        printf 'stage'
    elif [[ -d "${sdir}/metds" ]]; then
        printf 'star'
    else
        printf 'generic'
    fi
}

collect_source_list() {
    local sdir="$1" stype="$2" out_list="$3" rel tree ext
    : > "${out_list}"
    _add_file() {
        local r="$1"
        if [[ -f "${sdir}/${r}" && "$(basename -- "${r}")" != .* ]]; then
            printf '%s\n' "${r}" >> "${out_list}"
        fi
    }
    _add_tree() {
        local t="$1" pat="${2:-*}"
        [[ -d "${sdir}/${t}" ]] || return 0
        (cd "${sdir}" && find -L "${t}" -type f -name "${pat}" -not -name '.*' -not -path '*/.*' 2>/dev/null | LC_ALL=C sort || true) >> "${out_list}"
    }
    case "${stype}" in
        star)
            for rel in metds/adopt.md metds/codearc.md metds/overview.md metds/framework.md \
                       metds/dataset.md metds/training.md metds/evaluation.md; do
                _add_file "${rel}"
            done
            _add_tree metds/ideas '*.md'
            _add_tree metds/refs '*'
            for tree in wkdrs/results wkdrs/digests; do
                for ext in md csv tsv json yaml yml pdf png svg; do
                    _add_tree "${tree}" "*.${ext}"
                done
            done
            ;;
        stage)
            for rel in notes/story.md notes/outline.md notes/claims.md manus/bibs/reference.bib mates/MANIFEST.md; do
                _add_file "${rel}"
            done
            _add_tree notes/refs '*.md'
            _add_tree manus/secs '*.tex'
            _add_tree manus/tabs '*.tex'
            _add_tree manus/figs '*'
            ;;
        story)
            for rel in notes/story.md notes/outline.md notes/claims.md notes/contributions.md \
                       notes/publications.md notes/notation.md manus/bibs/reference.bib mates/MANIFEST.md; do
                _add_file "${rel}"
            done
            _add_tree notes/refs '*.md'
            _add_tree manus/fronts '*.tex'
            _add_tree manus/chaps '*.tex'
            _add_tree manus/backs '*.tex'
            _add_tree manus/tabs '*.tex'
            _add_tree manus/figs '*'
            _add_tree manus/bibs '*.bib'
            ;;
        generic)
            for tree in evidence results reports artifacts; do
                for ext in md csv tsv json yml yaml bib pdf png svg txt; do
                    _add_tree "${tree}" "*.${ext}"
                done
            done
            ;;
    esac
    LC_ALL=C sort -u "${out_list}" -o "${out_list}"
}

extract_stamp() {
    local line
    line="$(LC_ALL=C grep -a -m1 -E '^[[:space:]]*(generated|updated|finalized):' "$1" 2>/dev/null || true)"
    line="$(printf '%s' "${line}" | LC_ALL=C sed -e 's/^[[:space:]]*//' -e 's/^[a-z]*:[[:space:]]*//' -e 's/[[:space:]]*$//')"
    if [[ -n "${line}" ]]; then
        printf '%s' "${line}"
    else
        printf 'n/a'
    fi
}

# Read-only hasher for --verify / --diff where a missing tool reports unchecked
# rather than crashing an audit; import / --register require stage_sha256.
try_sha256() {
    if command -v shasum >/dev/null 2>&1; then
        shasum -a 256 -- "$1" | LC_ALL=C awk '{print $1}'
    elif command -v sha256sum >/dev/null 2>&1; then
        sha256sum -- "$1" | LC_ALL=C awk '{print $1}'
    else
        printf 'n/a (no sha256 tool on this host)'
    fi
}

default_covers() {
    case "$1" in
        metds/adopt.md)           printf 'how the paired STAR project is wired up' ;;
        metds/codearc.md)         printf 'code architecture of the paired project' ;;
        metds/overview.md)        printf 'method overview' ;;
        metds/framework.md)       printf 'framework / model description' ;;
        metds/dataset.md)         printf 'dataset facts' ;;
        metds/training.md)        printf 'training setup' ;;
        metds/evaluation.md)      printf 'evaluation protocol and headline results' ;;
        metds/refs/reference.bib) printf 'upstream bibliography' ;;
        metds/ideas/*)            printf 'idea note %s' "$(basename -- "$1" .md)" ;;
        metds/refs/*)             printf 'reference material %s' "$(basename -- "$1")" ;;
        wkdrs/results/*)          printf 'experiment results %s' "$(basename -- "$1" .md)" ;;
        wkdrs/digests/*)          printf 'experiment digest %s' "$(basename -- "$1" .md)" ;;
        *)                        printf 'imported evidence %s' "$1" ;;
    esac
}

warn_if_oversize() {
    local file="$1" label="$2" bytes mb
    bytes="$(LC_ALL=C wc -c < "${file}" | LC_ALL=C tr -d '[:space:]')"
    if (( ${bytes:-0} > 10485760 )); then
        mb=$(( (bytes + 1048575) / 1048576 ))
        log "WARN: ${label} is ~${mb} MB (>10 MB); STAGE's commit guard blocks files over 10 MB — consider storing a compact digest or external reference."
    fi
}

# Importable files the source repository has not committed, including ignored
# outputs (e.g. wkdrs/results/*): --untracked-files=all alone hides those.
upstream_dirty() {
    local sdir="$1" list_file="$2" rel
    local -a paths=()
    git -C "${sdir}" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
    while IFS= read -r rel; do
        [[ -n "${rel}" ]] && paths+=("${rel}")
    done < "${list_file}"
    (( ${#paths[@]} > 0 )) || return 0
    git -C "${sdir}" status --porcelain --untracked-files=all --ignored -- "${paths[@]}" 2>/dev/null || true
}

# ---- --impact mode ----------------------------------------------------------
if [[ "${MODE}" == "impact" ]]; then
    [[ "${FORCE}" == false ]] || fail "--impact is read-only and cannot be combined with --force."
    (( ${#IMPACT_PATHS[@]} > 0 )) || fail "--impact requires at least one mates/ path."
    cd "${ROOT_DIR}"
    for raw_target in "${IMPACT_PATHS[@]}"; do
        target="${raw_target#./}"
        target="${target%%#*}"
        [[ "${target}" == mates/* ]] || target="mates/${target}"
        printf 'Impact for %s:\n' "${target}"

        claims_hits=""
        if [[ -f notes/claims.md && -r notes/claims.md ]]; then
            claims_hits="$(STAGE_TARGET="${target}" LC_ALL=C awk '
                function trim(s) { gsub(/`/, "", s); gsub(/\001/, "|", s); gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
                function has_path(hay, needle,    pos, after, before) {
                    while ((pos = index(hay, needle)) > 0) {
                        before = (pos > 1) ? substr(hay, pos - 1, 1) : ""
                        after = substr(hay, pos + length(needle), 1)
                        if ((before == "" || before ~ /[[:space:],;|(`"'\'']/) &&
                            (after == "" || after ~ /[#[:space:],;|)`"'\'']/)) {
                            return 1
                        }
                        hay = substr(hay, pos + 1)
                    }
                    return 0
                }
                BEGIN { target = ENVIRON["STAGE_TARGET"] }
                { sub(/\r$/, "") }
                /^[[:space:]]*(```|~~~)/ { in_fence = !in_fence; header = 0; next }
                in_fence { next }
                /^[[:space:]]*\|/ {
                    line = $0
                    gsub(/\\[|]/, "\001", line)
                    sub(/^[[:space:]]*\|/, "", line)
                    sub(/\|[[:space:]]*$/, "", line)
                    n = split(line, c, "|")
                    if (!header) {
                        header = 1
                        id_col = 0; ev_col = 0; st_col = 0
                        for (i = 1; i <= n; i++) {
                            h = trim(c[i])
                            if (h == "ID") id_col = i
                            if (h == "Evidence") ev_col = i
                            if (h == "Status") st_col = i
                        }
                        next
                    }
                    if ($0 ~ /^[[:space:]]*\|[-:| [:space:]]+\|?[[:space:]]*$/ && $0 ~ /-/) next
                    if (!id_col || !ev_col) next
                    if (has_path(c[ev_col], target)) {
                        printf "%s (%s)\n", trim(c[id_col]), (st_col ? trim(c[st_col]) : "?")
                    }
                    next
                }
                { header = 0 }
            ' notes/claims.md)"
        fi
        if [[ -n "${claims_hits}" ]]; then
            printf '  claims:\n'
            while IFS= read -r hit; do
                [[ -n "${hit}" ]] || continue
                printf '    %s\n' "${hit}"
            done <<< "${claims_hits}"
        else
            printf '  claims: (none)\n'
        fi

        manus_hits=""
        if [[ -d manus ]]; then
            manus_hits="$(find manus -type f -name '*.tex' ! -path 'manus/stys/*' 2>/dev/null | LC_ALL=C sort | \
                while IFS= read -r f; do
                    [[ -r "${f}" ]] || continue
                    STAGE_TARGET="${target}" LC_ALL=C awk '
                        function has_path(hay, needle,    pos, after, before) {
                            while ((pos = index(hay, needle)) > 0) {
                                before = (pos > 1) ? substr(hay, pos - 1, 1) : ""
                                after = substr(hay, pos + length(needle), 1)
                                if ((before == "" || before ~ /[[:space:],;|(`"'\'':]/) &&
                                    (after == "" || after ~ /[#[:space:],;|)`"'\'']/)) {
                                    return 1
                                }
                                hay = substr(hay, pos + 1)
                            }
                            return 0
                        }
                        BEGIN { target = ENVIRON["STAGE_TARGET"] }
                        { sub(/\r$/, "") }
                        /^[[:space:]]*%[[:space:]]*src:/ && has_path($0, target) {
                            line = $0
                            sub(/^[[:space:]]+/, "", line)
                            printf "%s:%d: %s\n", FILENAME, FNR, line
                        }
                    ' "${f}"
                done)"
        fi
        if [[ -n "${manus_hits}" ]]; then
            printf '  manus %% src::\n'
            while IFS= read -r hit; do
                [[ -n "${hit}" ]] || continue
                printf '    %s\n' "${hit}"
            done <<< "${manus_hits}"
        else
            printf '  manus %% src:: (none)\n'
        fi
    done
    exit 0
fi

# ---- --register mode --------------------------------------------------------
if [[ "${MODE}" == "register" ]]; then
    [[ "${FORCE}" == false ]] || fail "--register cannot be combined with --force."
    (( ${#REGISTER_PATHS[@]} > 0 )) || fail "--register requires at least one --path FILE."
    command -v shasum >/dev/null 2>&1 || command -v sha256sum >/dev/null 2>&1 || \
        fail "neither shasum nor sha256sum is installed; cannot fingerprint registered evidence."

    MANUAL_DIR="${ROOT_DIR}/mates/manual"
    mkdir -p "${MANUAL_DIR}"
    MANUAL_REAL="$(cd -P -- "${MANUAL_DIR}" && pwd -P)"
    MATES_REAL="$(cd -P -- "${ROOT_DIR}/mates" && pwd -P)"

    PARSED="${TEMP_DIR}/parsed.tsv"
    parse_manifest "${PARSED}"
    UPDATES_INDEX="${TEMP_DIR}/updates.tsv"
    : > "${UPDATES_INDEX}"
    TODAY="$(date +%Y-%m-%d)"
    DEFAULT_COVERS="manual research evidence"
    ignored=()
    reg_count=0

    for raw_path in "${REGISTER_PATHS[@]}"; do
        [[ -f "${raw_path}" && -r "${raw_path}" ]] || fail "cannot read file to register: ${raw_path}"
        src_dir="$(cd -P -- "$(dirname -- "${raw_path}")" 2>/dev/null && pwd -P)" || fail "invalid path: ${raw_path}"
        src_base="$(basename -- "${raw_path}")"
        [[ "${src_base}" != .* ]] || fail "cannot register hidden file: ${raw_path}"
        src_abs="${src_dir%/}/${src_base}"

        if [[ "${src_abs}" == "${MANUAL_REAL}/"* ]]; then
            rel="${src_abs#"${MANUAL_REAL}/"}"
            dst="${src_abs}"
            key="manual/${rel}"
            old_sha="$(parsed_field "${PARSED}" "${key}" 2)"
            if [[ -n "${old_sha}" ]]; then
                fail "mates/${key} is already registered in mates/MANIFEST.md; register a corrected manual artifact under a new filename (conventions §9d)."
            fi
        elif [[ "${src_abs}" == "${MATES_REAL}/"* ]]; then
            fail "cannot --register a file inside another mates/ directory: ${raw_path}"
        else
            rel="${src_base}"
            dst="${MANUAL_REAL}/${rel}"
            key="manual/${rel}"
            old_sha="$(parsed_field "${PARSED}" "${key}" 2)"
            if [[ -n "${old_sha}" || -e "${dst}" || -L "${dst}" ]]; then
                fail "mates/${key} already exists; register a corrected manual artifact under a new filename (conventions §9d)."
            fi
            tmp_dst="$(mktemp "${MANUAL_REAL}/.stage-register.XXXXXX")"
            cp -p "${src_abs}" "${tmp_dst}"
            chmod u+w "${tmp_dst}" 2>/dev/null || true
            mv -f "${tmp_dst}" "${dst}"
        fi

        warn_if_oversize "${dst}" "mates/manual/${rel}"
        if git -C "${ROOT_DIR}" check-ignore -q -- "mates/manual/${rel}" 2>/dev/null; then
            ignored+=("mates/manual/${rel}")
        fi

        new_sha="$(stage_sha256 "${dst}")" || fail "cannot compute SHA-256 for mates/manual/${rel}."
        old_covers="$(parsed_field "${PARSED}" "${key}" 3)"
        if [[ -n "${NOTE_TEXT}" ]]; then
            covers="${NOTE_TEXT}"
        elif [[ -n "${old_covers}" ]]; then
            covers="${old_covers}"
        else
            covers="${DEFAULT_COVERS}"
        fi

        printf 'added     %s\n' "${key}"

        reg_count=$((reg_count + 1))
        block="${TEMP_DIR}/block_${reg_count}"
        created_val="${CREATED_TEXT:-${TODAY}}"
        {
            printf '## %s\n' "${key}"
            printf -- '- source-type: manual\n'
            printf -- '- owner: %s\n' "${OWNER_TEXT}"
            printf -- '- sha256: %s\n' "${new_sha}"
            printf -- '- imported: %s\n' "${TODAY}"
            printf -- '- created: %s\n' "${created_val}"
            printf -- '- covers: %s\n' "${covers}"
        } > "${block}"
        printf '%s\t%s\n' "${key}" "${block}" >> "${UPDATES_INDEX}"
    done

    apply_manifest_updates "${UPDATES_INDEX}"
    log "Registered ${reg_count} manual artifact(s) in mates/MANIFEST.md."
    if (( ${#ignored[@]} > 0 )); then
        log "WARN: .gitignore ignores ${#ignored[@]} registered file(s), so git will not track them: ${ignored[*]}."
        log "      Add '!/mates/**' after LaTeX build-file rules and before .DS_Store, with .env lines right after it."
    fi
    exit 0
fi

# ---- --verify mode (offline read-only integrity + coverage) -----------------
if [[ "${MODE}" == "verify" ]]; then
    [[ -z "${OPT_SOURCE}${OPT_SLUG}" ]] || fail "--verify is offline and does not take --source or --slug."
    [[ "${FORCE}" == false ]] || fail "--verify is read-only and cannot be combined with --force."

    PARSED="${TEMP_DIR}/parsed.tsv"
    parse_manifest "${PARSED}"

    ok=0; tampered=0; missing=0; unregistered=0; unchecked=0
    log "Integrity and coverage check: mates/ vs mates/MANIFEST.md (read-only, offline)."

    while IFS=$'\037' read -r key want _covers _pinned _stype _src _scommit _sstamp _imp; do
        [[ -n "${key}" ]] || continue
        if [[ "${key}" == /* || "${key}" == *\\* ]]; then
            fail "Invalid path in mates/MANIFEST.md: ${key}"
        fi
        case "/${key}/" in
            */../*) fail "Invalid path in mates/MANIFEST.md: ${key}" ;;
        esac
        path="${ROOT_DIR}/mates/${key}"
        if [[ ! -e "${path}" && ! -L "${path}" ]]; then
            printf '  missing       %s (listed in MANIFEST.md, absent on disk)\n' "${key}"
            missing=$(( missing + 1 ))
            continue
        fi
        if [[ ! -f "${path}" ]]; then
            fail "Not a regular file: mates/${key}"
        fi
        if [[ ! "${want}" =~ ^[0-9a-f]{64}$ ]]; then
            printf '  unchecked     %s (MANIFEST sha256 is %s)\n' "${key}" "${want:-missing}"
            unchecked=$(( unchecked + 1 ))
            continue
        fi
        have="$(try_sha256 "${path}")"
        if [[ ! "${have}" =~ ^[0-9a-f]{64}$ ]]; then
            printf '  unchecked     %s (%s)\n' "${key}" "${have}"
            unchecked=$(( unchecked + 1 ))
        elif [[ "${have}" != "${want}" ]]; then
            printf '  tampered      %s (local copy no longer matches MANIFEST sha256; /stage-evid-curator check)\n' "${key}"
            tampered=$(( tampered + 1 ))
        else
            printf '  ok            %s\n' "${key}"
            ok=$(( ok + 1 ))
        fi
    done < "${PARSED}"

    if [[ -d "${ROOT_DIR}/mates" ]]; then
        while IFS= read -r rel; do
            [[ -n "${rel}" && "${rel}" != "MANIFEST.md" ]] || continue
            if ! parsed_has_key "${PARSED}" "${rel}"; then
                printf '  unregistered  %s (no MANIFEST.md entry)\n' "${rel}"
                unregistered=$(( unregistered + 1 ))
            fi
        done < <(cd "${ROOT_DIR}/mates" && find . -type f -not -name '.*' -not -path '*/.*' 2>/dev/null | LC_ALL=C sed 's|^\./||' | LC_ALL=C sort)
    fi

    log "Verify: ${ok} ok, ${tampered} tampered, ${missing} missing, ${unregistered} unregistered, ${unchecked} unchecked."
    if (( tampered + missing + unregistered + unchecked > 0 )); then
        exit 2
    fi
    exit 0
fi

# ---- --check mode (full integrity + unregistered + reachable upstream diff) -
if [[ "${MODE}" == "check" ]]; then
    [[ "${FORCE}" == false ]] || fail "--check is read-only and cannot be combined with --force."
    [[ -f "${MANIFEST}" ]] || fail "evidence manifest not found: ${MANIFEST}."
    PARSED="${TEMP_DIR}/parsed.tsv"
    parse_manifest "${PARSED}"

    ok=0; pinned_div=0; tampered=0; missing=0; unregistered=0; unchecked=0; stale=0; new_up=0; removed_up=0
    SLUG_SOURCES="${TEMP_DIR}/slug_sources.tsv"
    : > "${SLUG_SOURCES}"
    REGISTERED_KEYS="${TEMP_DIR}/reg_keys"
    : > "${REGISTERED_KEYS}"

    while IFS=$'\037' read -r key want_sha _covers pinned stype raw_src _scommit _sstamp _imp; do
        [[ -n "${key}" ]] || continue
        if [[ "${key}" == /* || "${key}" == *\\* ]]; then
            fail "Invalid path in mates/MANIFEST.md: ${key}"
        fi
        case "/${key}/" in
            */../*) fail "Invalid path in mates/MANIFEST.md: ${key}" ;;
        esac
        key_slug="${key%%/*}"
        rel="${key#*/}"
        if [[ -n "${OPT_SLUG}" && "${key_slug}" != "${OPT_SLUG}" ]]; then
            continue
        fi
        printf '%s\n' "${key}" >> "${REGISTERED_KEYS}"

        dst="${ROOT_DIR}/mates/${key}"
        local_ok=false
        sdir=""
        if [[ ! -f "${dst}" ]]; then
            printf 'missing            mates/%s\n' "${key}"
            missing=$((missing + 1))
        elif [[ ! "${want_sha}" =~ ^[0-9a-f]{64}$ ]]; then
            printf 'unchecked          mates/%s  (MANIFEST sha256 is %s)\n' "${key}" "${want_sha:-missing}"
            unchecked=$((unchecked + 1))
        else
            actual_sha="$(try_sha256 "${dst}")"
            if [[ ! "${actual_sha}" =~ ^[0-9a-f]{64}$ ]]; then
                printf 'unchecked          mates/%s  (%s)\n' "${key}" "${actual_sha}"
                unchecked=$((unchecked + 1))
            elif [[ "${actual_sha}" != "${want_sha}" ]]; then
                printf 'tampered           mates/%s\n' "${key}"
                tampered=$((tampered + 1))
            else
                local_ok=true
            fi
        fi

        if [[ "${local_ok}" == true && "${stype}" != "manual" && -n "${raw_src}" ]]; then
            expanded_src="$(expand_source_path "${raw_src}")"
            if [[ "${expanded_src}" == *"/${rel}" ]]; then
                sdir="${expanded_src%"/${rel}"}"
                printf '%s\037%s\037%s\n' "${key_slug}" "${stype}" "${sdir}" >> "${SLUG_SOURCES}"
            fi
            if [[ -f "${expanded_src}" ]]; then
                if ! cmp -s "${expanded_src}" "${dst}"; then
                    if [[ -n "${pinned}" ]]; then
                        printf 'pinned (upstream diverged)  mates/%s  (%s)\n' "${key}" "${pinned}"
                        pinned_div=$((pinned_div + 1))
                    else
                        printf 'stale              mates/%s\n' "${key}"
                        stale=$((stale + 1))
                    fi
                else
                    ok=$((ok + 1))
                fi
            elif [[ -n "${sdir:-}" && -d "${sdir}" ]]; then
                printf 'removed upstream   mates/%s\n' "${key}"
                removed_up=$((removed_up + 1))
                ok=$((ok + 1))
            else
                printf 'unreachable source mates/%s  (local sha256 ok; staleness-unchecked)\n' "${key}"
                ok=$((ok + 1))
            fi
        elif [[ "${local_ok}" == true ]]; then
            ok=$((ok + 1))
        fi
    done < "${PARSED}"

    if [[ -d "${ROOT_DIR}/mates" ]]; then
        scan_root="${ROOT_DIR}/mates"
        [[ -z "${OPT_SLUG}" ]] || scan_root="${ROOT_DIR}/mates/${OPT_SLUG}"
        if [[ -d "${scan_root}" ]]; then
            while IFS= read -r path; do
                [[ -n "${path}" ]] || continue
                rel_key="${path#"${ROOT_DIR}/mates/"}"
                if ! LC_ALL=C grep -qxF -- "${rel_key}" "${REGISTERED_KEYS}"; then
                    printf 'unregistered       mates/%s\n' "${rel_key}"
                    unregistered=$((unregistered + 1))
                fi
            done < <(find "${scan_root}" -type f -not -name 'MANIFEST.md' -not -name '.*' -not -path '*/.*' 2>/dev/null | LC_ALL=C sort || true)
        fi
    fi

    if [[ -s "${SLUG_SOURCES}" ]]; then
        LC_ALL=C sort -u "${SLUG_SOURCES}" -o "${SLUG_SOURCES}"
        while IFS=$'\037' read -r c_slug c_type c_sdir; do
            [[ -n "${c_slug}" && -d "${c_sdir}" ]] || continue
            up_list="${TEMP_DIR}/up_${c_slug}"
            collect_source_list "${c_sdir}" "${c_type}" "${up_list}"
            while IFS= read -r u_rel; do
                [[ -n "${u_rel}" ]] || continue
                if [[ ! -f "${ROOT_DIR}/mates/${c_slug}/${u_rel}" ]]; then
                    printf 'new upstream       mates/%s/%s\n' "${c_slug}" "${u_rel}"
                    new_up=$((new_up + 1))
                fi
            done < "${up_list}"
        done < "${SLUG_SOURCES}"
    fi

    log "Summary: ok=${ok} pinned=${pinned_div} tampered=${tampered} missing=${missing} unregistered=${unregistered} unchecked=${unchecked} stale=${stale} new_upstream=${new_up} removed_upstream=${removed_up}"
    if (( tampered > 0 || missing > 0 || unregistered > 0 || unchecked > 0 || stale > 0 || new_up > 0 )); then
        exit 2
    fi
    exit 0
fi

# ---- helpers for --diff and import ------------------------------------------
PARSED="${TEMP_DIR}/parsed.tsv"
parse_manifest "${PARSED}"

# One line per non-manual slug recorded in MANIFEST.md: "<slug>\t<source dir>\t<source type>"
manifest_imported_sources() {
    [[ -s "${PARSED}" ]] || return 0
    LC_ALL=C awk -F '\037' '
        $5 != "" && $5 != "manual" && $6 != "" {
            key = $1; stype = $5; src = $6
            slug = key; sub(/\/.*/, "", slug)
            rel = substr(key, length(slug) + 2)
            dir = src
            if (rel != "" && length(dir) > length(rel) && substr(dir, length(dir) - length(rel)) == "/" rel) {
                dir = substr(dir, 1, length(dir) - length(rel) - 1)
            }
            if (!(slug in seen)) {
                seen[slug] = 1
                print slug "\t" dir "\t" stype
            }
        }
    ' "${PARSED}"
}

diff_one() {
    local sdir="$1" slug="$2" stype="${3:-}"
    local dest_dir="${ROOT_DIR}/mates/${slug}"
    local list_file="${TEMP_DIR}/list_${slug}"
    local rel src dst want have pinned dirty head when quoted_source
    local drift=0 refresh=0 tampered=0 missing_up=0 unregistered=0 unchecked=0

    [[ -n "${stype}" ]] || stype="$(detect_source_type "${sdir}")"
    log "Staleness check: ${sdir} (${stype}) vs mates/${slug}/ (read-only)."
    collect_source_list "${sdir}" "${stype}" "${list_file}"

    while IFS= read -r rel; do
        [[ -n "${rel}" ]] || continue
        src="${sdir}/${rel}"
        dst="${dest_dir}/${rel}"
        key="${slug}/${rel}"
        if [[ ! -e "${dst}" ]]; then
            printf '  new upstream      %s\n' "${rel}"
            drift=$(( drift + 1 )); refresh=$(( refresh + 1 ))
            continue
        fi
        if ! parsed_has_key "${PARSED}" "${key}"; then
            printf '  unregistered      %s (present under mates/%s/ with no MANIFEST.md entry)\n' "${rel}" "${slug}"
            drift=$(( drift + 1 )); unregistered=$(( unregistered + 1 ))
            continue
        fi
        want="$(parsed_field "${PARSED}" "${key}" 2)"
        pinned="$(parsed_field "${PARSED}" "${key}" 4)"
        if [[ ! "${want}" =~ ^[0-9a-f]{64}$ ]]; then
            printf '  unchecked         %s (MANIFEST sha256 is %s; re-import on a host with sha256)\n' "${rel}" "${want:-missing}"
            drift=$(( drift + 1 )); unchecked=$(( unchecked + 1 ))
            if ! cmp -s "${src}" "${dst}"; then
                printf '  stale             %s (upstream stamp: %s; imported stamp: %s)\n' \
                    "${rel}" "$(extract_stamp "${src}")" "$(extract_stamp "${dst}")"
                refresh=$(( refresh + 1 ))
            fi
            continue
        fi
        have="$(try_sha256 "${dst}")"
        if [[ ! "${have}" =~ ^[0-9a-f]{64}$ ]]; then
            printf '  unchecked         %s (%s)\n' "${rel}" "${have}"
            drift=$(( drift + 1 )); unchecked=$(( unchecked + 1 ))
            if ! cmp -s "${src}" "${dst}"; then
                printf '  stale             %s (upstream stamp: %s; imported stamp: %s)\n' \
                    "${rel}" "$(extract_stamp "${src}")" "$(extract_stamp "${dst}")"
                refresh=$(( refresh + 1 ))
            fi
        elif [[ "${have}" != "${want}" ]]; then
            printf '  tampered          %s (local copy no longer matches its MANIFEST sha256; /stage-evid-curator check)\n' "${rel}"
            drift=$(( drift + 1 )); tampered=$(( tampered + 1 ))
        elif ! cmp -s "${src}" "${dst}"; then
            if [[ -n "${pinned}" ]]; then
                printf '  pinned (upstream diverged)  %s (%s)\n' "${rel}" "${pinned}"
            else
                printf '  stale             %s (upstream stamp: %s; imported stamp: %s)\n' \
                    "${rel}" "$(extract_stamp "${src}")" "$(extract_stamp "${dst}")"
                drift=$(( drift + 1 )); refresh=$(( refresh + 1 ))
            fi
        fi
    done < "${list_file}"

    if [[ -d "${dest_dir}" ]]; then
        while IFS= read -r rel; do
            [[ -n "${rel}" ]] || continue
            if LC_ALL=C grep -qxF -- "${rel}" "${list_file}" 2>/dev/null; then
                continue
            fi
            key="${slug}/${rel}"
            if ! parsed_has_key "${PARSED}" "${key}"; then
                printf '  unregistered      %s (present under mates/%s/ with no MANIFEST.md entry)\n' "${rel}" "${slug}"
                drift=$(( drift + 1 )); unregistered=$(( unregistered + 1 ))
            elif [[ ! -e "${sdir}/${rel}" ]]; then
                printf '  missing upstream  %s (kept locally; upstream no longer has it)\n' "${rel}"
                missing_up=$(( missing_up + 1 ))
            else
                want="$(parsed_field "${PARSED}" "${key}" 2)"
                if [[ ! "${want}" =~ ^[0-9a-f]{64}$ ]]; then
                    printf '  unchecked         %s (MANIFEST sha256 is %s)\n' "${rel}" "${want:-missing}"
                    drift=$(( drift + 1 )); unchecked=$(( unchecked + 1 ))
                else
                    have="$(try_sha256 "${dest_dir}/${rel}")"
                    if [[ ! "${have}" =~ ^[0-9a-f]{64}$ ]]; then
                        printf '  unchecked         %s (%s)\n' "${rel}" "${have}"
                        drift=$(( drift + 1 )); unchecked=$(( unchecked + 1 ))
                    elif [[ "${have}" != "${want}" ]]; then
                        printf '  tampered          %s (local copy no longer matches its MANIFEST sha256; /stage-evid-curator check)\n' "${rel}"
                        drift=$(( drift + 1 )); tampered=$(( tampered + 1 ))
                    fi
                fi
            fi
        done < <(cd "${dest_dir}" && find . -type f -not -name '.*' -not -path '*/.*' 2>/dev/null | LC_ALL=C sed 's|^\./||' | LC_ALL=C sort)
    fi

    dirty="$(upstream_dirty "${sdir}" "${list_file}")"
    if [[ -n "${dirty}" ]]; then
        head="$(git -C "${sdir}" rev-parse --verify HEAD 2>/dev/null || printf 'n/a')"
        log "note: upstream has uncommitted changes in $(printf '%s\n' "${dirty}" | wc -l | tr -d ' ') importable file(s); an import would record source-commit ${head}-dirty. Commit them upstream and re-import to pin the bytes:"
        printf '%s\n' "${dirty}" | sed 's/^/      /'
    fi

    if (( drift > 0 )); then
        log "${drift} path(s) drifted."
        if (( tampered > 0 )); then
            log "${tampered} tampered: run /stage-evid-curator check first — import refuses to overwrite a tampered copy without --force."
        fi
        if (( unregistered > 0 )); then
            log "${unregistered} unregistered under mates/${slug}/: settle with /stage-evid-curator check or re-import."
        fi
        if (( unchecked > 0 )); then
            log "${unchecked} unchecked: sha256 could not be verified — re-import on a host with shasum/sha256sum."
        fi
        if (( missing_up > 0 )); then
            log "${missing_up} missing upstream: a re-import never removes a local copy; settle them with /stage-evid-curator check."
        fi
        if (( refresh > 0 )); then
            when=""
            (( tampered > 0 )) && when=", once that check has run"
            printf -v quoted_source '%q' "${sdir}"
            log "${refresh} stale or new upstream${when}: re-import with: bash execs/scpts/import.sh --source ${quoted_source} --slug ${slug}"
        fi
        return 2
    fi
    if (( missing_up > 0 )); then
        log "${missing_up} missing upstream: a re-import never removes a local copy; settle them with /stage-evid-curator check."
        return 0
    fi
    if [[ ! -d "${dest_dir}" && ! -s "${list_file}" ]]; then
        log "Nothing to compare: upstream has no importable artifacts and mates/${slug}/ does not exist."
        return 0
    fi
    log "mates/${slug}/ is in sync with ${sdir}."
    return 0
}

SOURCE_DIR=""
SLUG=""
DEST_DIR=""

resolve_source() {
    local input="${OPT_SOURCE:-}" inferred_src raw_s raw_r exp_s
    # In --diff mode, if --source is omitted but --slug is recorded in MANIFEST.md,
    # resolve its recorded source directory (expanding $RESEARCH_HOME) first.
    if [[ "${MODE}" == "diff" && -z "${input}" && -n "${OPT_SLUG}" && -s "${PARSED}" ]]; then
        local slug_lc
        slug_lc="$(printf '%s' "${OPT_SLUG}" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
        inferred_src="$(STAGE_SLUG="${slug_lc}" LC_ALL=C awk -F '\037' '
            BEGIN { p = ENVIRON["STAGE_SLUG"] "/" }
            index($1, p) == 1 && $6 != "" {
                rel = substr($1, length(p) + 1)
                print $6 "\037" rel
                exit
            }
        ' "${PARSED}")"
        if [[ -n "${inferred_src}" ]]; then
            raw_s="${inferred_src%%$'\037'*}"
            raw_r="${inferred_src#*$'\037'}"
            exp_s="$(expand_source_path "${raw_s}")"
            if [[ "${exp_s}" == *"/${raw_r}" ]]; then
                input="${exp_s%"/${raw_r}"}"
            fi
        fi
    fi

    input="${input:-${RESEARCH_HOME:-}}"
    [[ -n "${input}" ]] || \
        fail "No evidence source: pass --source PATH, or set RESEARCH_HOME in ${ENV_FILE} (copy .env.example to .env first)."
    [[ -d "${input}" ]] || fail "Source is not a directory: ${input}"
    SOURCE_DIR="$(cd -- "${input}" && pwd -P)"

    # Self-import guard: refuse importing this repository or anything under mates/.
    if [[ "${SOURCE_DIR}" == "${ROOT_DIR}" || "${SOURCE_DIR}" == "${ROOT_DIR}/mates" || "${SOURCE_DIR}" == "${ROOT_DIR}/mates/"* ]]; then
        fail "Refusing self-import from ${SOURCE_DIR} (inside this paper repository or its mates/ store)."
    fi

    if [[ -n "${OPT_SLUG}" ]]; then
        SLUG="$(printf '%s' "${OPT_SLUG}" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
    else
        SLUG="$(basename -- "${SOURCE_DIR}" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
    fi
    [[ "${SLUG}" =~ ^[a-z0-9][a-z0-9._-]*$ ]] || \
        fail "Slug '${SLUG}' must be lowercase [a-z0-9._-] and start with a letter or digit."
    [[ "${SLUG}" != "manual" ]] || \
        fail "Slug 'manual' is reserved for hand-registered evidence (mates/manual/; use --register)."

    DEST_DIR="${ROOT_DIR}/mates/${SLUG}"
}

# ---- --diff mode ------------------------------------------------------------
if [[ "${MODE}" == "diff" ]]; then
    [[ "${FORCE}" == false ]] || fail "--diff is read-only and cannot be combined with --force."
    # Bare --diff after the first import: walk every imported slug recorded in
    # MANIFEST.md against its recorded source.
    if [[ -z "${OPT_SOURCE}${OPT_SLUG}" ]] && [[ -n "$(manifest_imported_sources)" ]]; then
        any_drift=false
        any_unknown=false
        while IFS=$'\t' read -r m_slug m_dir m_type; do
            [[ -n "${m_slug}" ]] || continue
            m_exp="$(expand_source_path "${m_dir}")"
            if [[ "${m_exp}" == '$RESEARCH_HOME'* || "${m_exp}" == '${RESEARCH_HOME}'* ]]; then
                printf '  unknown           mates/%s/ (source %s not reachable: RESEARCH_HOME is unset)\n' "${m_slug}" "${m_dir}"
                any_unknown=true
                continue
            fi
            if [[ -z "${m_exp}" || ! -d "${m_exp}" ]] || ! m_real="$(cd -- "${m_exp}" 2>/dev/null && pwd -P)"; then
                printf '  unknown           mates/%s/ (source %s not reachable)\n' "${m_slug}" "${m_dir:-(none recorded)}"
                any_unknown=true
                continue
            fi
            rc=0
            diff_one "${m_real}" "${m_slug}" "${m_type}" || rc=$?
            if (( rc == 2 )); then any_drift=true; fi
        done < <(manifest_imported_sources)
        if [[ "${any_unknown}" == true ]]; then
            log "A slug above has no reachable source: set RESEARCH_HOME, or pass --source PATH --slug NAME for it."
        fi
        if [[ "${any_drift}" == true ]]; then exit 2; fi
        if [[ "${any_unknown}" == true ]]; then exit 1; fi
        exit 0
    fi
    resolve_source
    rc=0
    diff_one "${SOURCE_DIR}" "${SLUG}" || rc=$?
    exit "${rc}"
fi

# ---- import mode ------------------------------------------------------------
resolve_source
SOURCE_TYPE="$(detect_source_type "${SOURCE_DIR}")"
LIST_FILE="${TEMP_DIR}/candidates"
collect_source_list "${SOURCE_DIR}" "${SOURCE_TYPE}" "${LIST_FILE}"

if [[ ! -s "${LIST_FILE}" ]]; then
    log "Nothing to import: ${SOURCE_DIR} (${SOURCE_TYPE}) has none of the importable artifacts."
    log "Evidence can still be hand-registered under mates/manual/ via --register or /stage-evid-curator."
    exit 0
fi

# Verify SHA-256 tool is available before modifying mates/.
command -v shasum >/dev/null 2>&1 || command -v sha256sum >/dev/null 2>&1 || \
    fail "neither shasum nor sha256sum is installed; cannot fingerprint imported evidence."

log "Importing ${SOURCE_TYPE} evidence from ${SOURCE_DIR} into mates/${SLUG}/."

SOURCE_COMMIT="$(git -C "${SOURCE_DIR}" rev-parse --verify HEAD 2>/dev/null)" || SOURCE_COMMIT="n/a"
TODAY="$(date +%Y-%m-%d)"

if [[ "${SOURCE_COMMIT}" != "n/a" ]]; then
    DIRTY="$(upstream_dirty "${SOURCE_DIR}" "${LIST_FILE}")"
    if [[ -n "${DIRTY}" ]]; then
        SOURCE_COMMIT="${SOURCE_COMMIT}-dirty"
        log "warn: upstream has uncommitted changes in $(printf '%s\n' "${DIRTY}" | wc -l | tr -d ' ') importable file(s); source-commit records ${SOURCE_COMMIT}. Commit them upstream and re-import to pin the bytes:"
        printf '%s\n' "${DIRTY}" | sed 's/^/      /'
    fi
fi

# Pre-flight tamper guard: refuse overwriting any local copy whose on-disk
# sha256 disagrees with mates/MANIFEST.md unless --force is passed, so a hand
# edit under mates/ is never hidden by a re-import.
tampered_local=""
while IFS= read -r rel; do
    [[ -n "${rel}" ]] || continue
    dst="${DEST_DIR}/${rel}"
    key="${SLUG}/${rel}"
    if [[ -f "${dst}" ]] && parsed_has_key "${PARSED}" "${key}"; then
        want="$(parsed_field "${PARSED}" "${key}" 2)"
        if [[ "${want}" =~ ^[0-9a-f]{64}$ ]]; then
            have="$(stage_sha256 "${dst}")"
            if [[ "${have}" != "${want}" ]]; then
                tampered_local="${tampered_local}${key}"$'\n'
            fi
        fi
    fi
done < "${LIST_FILE}"
tampered_local="${tampered_local%$'\n'}"
if [[ -n "${tampered_local}" ]]; then
    if [[ "${FORCE}" == true ]]; then
        log "warn: --force overwriting tampered local copy(ies) from upstream:"
        printf '%s\n' "${tampered_local}" | sed 's/^/      /'
    else
        printf '[STAGE import] ERROR: refusing to overwrite tampered local copy(ies) under mates/%s/:\n' "${SLUG}" >&2
        printf '%s\n' "${tampered_local}" | sed 's/^/      /' >&2
        fail "Local bytes no longer match mates/MANIFEST.md. Run /stage-evid-curator check first, or pass --force to overwrite from upstream."
    fi
fi

UPDATES_INDEX="${TEMP_DIR}/updates.tsv"
: > "${UPDATES_INDEX}"
count=0
added_n=0
updated_n=0
unchanged_n=0
pinned_n=0
ignored=()

while IFS= read -r rel; do
    [[ -n "${rel}" ]] || continue
    src="${SOURCE_DIR}/${rel}"
    dst="${DEST_DIR}/${rel}"
    key="${SLUG}/${rel}"

    stamp="$(extract_stamp "${src}")"
    expected_src="$(format_source_path "${SOURCE_DIR}" "${rel}")"
    old_sha="$(parsed_field "${PARSED}" "${key}" 2)"
    old_covers="$(parsed_field "${PARSED}" "${key}" 3)"
    old_pinned="$(parsed_field "${PARSED}" "${key}" 4)"
    prev_type="$(parsed_field "${PARSED}" "${key}" 5)"
    prev_src="$(parsed_field "${PARSED}" "${key}" 6)"
    prev_commit="$(parsed_field "${PARSED}" "${key}" 7)"
    prev_stamp="$(parsed_field "${PARSED}" "${key}" 8)"
    prev_imported="$(parsed_field "${PARSED}" "${key}" 9)"

    if [[ -n "${old_covers}" ]]; then
        covers="${old_covers}"
    else
        covers="$(default_covers "${rel}")"
    fi

    # Idempotent fast path: bytes and fingerprint match -> preserve imported:,
    # curated covers:, and - pinned:; only rewrite block if clearing -dirty or
    # updating source/source-stamp.
    if [[ -f "${dst}" ]] && cmp -s "${src}" "${dst}" && parsed_has_key "${PARSED}" "${key}"; then
        checksum="$(stage_sha256 "${dst}")"
        if [[ "${prev_type}" == "${SOURCE_TYPE}" && -n "${prev_imported}" && "${old_sha}" == "${checksum}" ]]; then
            next_commit="${prev_commit}"
            if [[ "${prev_commit}" == *-dirty ]]; then
                next_commit="${SOURCE_COMMIT}"
            fi
            if [[ "${prev_src}" == "${expected_src}" && "${prev_stamp}" == "${stamp}" && "${prev_commit}" == "${next_commit}" ]]; then
                printf 'unchanged %s\n' "${rel}"
                unchanged_n=$((unchanged_n + 1))
                continue
            fi
            count=$((count + 1))
            block="${TEMP_DIR}/block_${count}"
            {
                printf '## %s\n' "${key}"
                printf -- '- source-type: %s\n' "${SOURCE_TYPE}"
                printf -- '- source: %s\n' "${expected_src}"
                printf -- '- source-commit: %s\n' "${next_commit}"
                printf -- '- source-stamp: %s\n' "${stamp}"
                printf -- '- sha256: %s\n' "${checksum}"
                printf -- '- imported: %s\n' "${prev_imported}"
                if [[ -n "${old_pinned}" ]]; then
                    printf -- '- pinned: %s\n' "${old_pinned}"
                fi
                printf -- '- covers: %s\n' "${covers}"
            } > "${block}"
            printf '%s\t%s\n' "${key}" "${block}" >> "${UPDATES_INDEX}"
            printf 'pinned    %s  (commit: %s; imported: %s preserved)\n' "${rel}" "${next_commit}" "${prev_imported}"
            pinned_n=$((pinned_n + 1))
            continue
        fi
    fi

    dst_dir="$(dirname -- "${dst}")"
    mkdir -p "${dst_dir}"
    tmp_dst="$(mktemp "${dst_dir}/.stage-import.XXXXXX")"
    cp -p "${src}" "${tmp_dst}"
    chmod u+w "${tmp_dst}" 2>/dev/null || true
    mv -f "${tmp_dst}" "${dst}"

    warn_if_oversize "${dst}" "mates/${SLUG}/${rel}"
    if git -C "${ROOT_DIR}" check-ignore -q -- "mates/${SLUG}/${rel}" 2>/dev/null; then
        ignored+=("mates/${SLUG}/${rel}")
    fi

    new_sha="$(stage_sha256 "${dst}")" || fail "cannot compute SHA-256 for mates/${key}."
    use_pinned="${old_pinned}"
    if [[ -z "${old_sha}" ]]; then
        printf 'added     %s\n' "${rel}"
        added_n=$((added_n + 1))
        use_pinned=""
    elif [[ "${old_sha}" != "${new_sha}" ]]; then
        printf 'updated   %s  %s -> %s\n' "${rel}" "${old_sha:0:12}" "${new_sha:0:12}"
        updated_n=$((updated_n + 1))
        use_pinned=""
    else
        printf 'updated   %s  (restored %s)\n' "${rel}" "${new_sha:0:12}"
        updated_n=$((updated_n + 1))
    fi

    count=$((count + 1))
    block="${TEMP_DIR}/block_${count}"
    {
        printf '## %s\n' "${key}"
        printf -- '- source-type: %s\n' "${SOURCE_TYPE}"
        printf -- '- source: %s\n' "${expected_src}"
        printf -- '- source-commit: %s\n' "${SOURCE_COMMIT}"
        printf -- '- source-stamp: %s\n' "${stamp}"
        printf -- '- sha256: %s\n' "${new_sha}"
        printf -- '- imported: %s\n' "${TODAY}"
        if [[ -n "${use_pinned}" ]]; then
            printf -- '- pinned: %s\n' "${use_pinned}"
        fi
        printf -- '- covers: %s\n' "${covers}"
    } > "${block}"
    printf '%s\t%s\n' "${key}" "${block}" >> "${UPDATES_INDEX}"
done < "${LIST_FILE}"

if [[ -s "${UPDATES_INDEX}" ]]; then
    apply_manifest_updates "${UPDATES_INDEX}"
fi

# Auto-seed manus/bibs/reference.bib when absent from upstream reference.bib.
for bib in metds/refs/reference.bib manus/bibs/reference.bib; do
    [[ -f "${SOURCE_DIR}/${bib}" ]] || continue
    if [[ ! -f "${ROOT_DIR}/manus/bibs/reference.bib" ]]; then
        mkdir -p "${ROOT_DIR}/manus/bibs"
        tmp_bib="$(mktemp "${ROOT_DIR}/manus/bibs/.reference.bib.XXXXXX")"
        cp -p "${SOURCE_DIR}/${bib}" "${tmp_bib}"
        mv -f "${tmp_bib}" "${ROOT_DIR}/manus/bibs/reference.bib"
        log "seeded manus/bibs/reference.bib from ${bib}; its entries stay unverified until stage-refs-curator indexes and verifies them."
    else
        log "kept manus/bibs/reference.bib; ${bib} from the source was not merged — add its works through stage-refs-curator."
    fi
    break
done

if (( added_n == 0 && updated_n == 0 && pinned_n == 0 )); then
    log "All ${unchanged_n} file(s) under mates/${SLUG}/ are already up to date; mates/MANIFEST.md unchanged."
    exit 0
fi

log "Imported ${SOURCE_TYPE} evidence into mates/${SLUG}/ (${added_n} added, ${updated_n} updated, ${pinned_n} pinned, ${unchanged_n} unchanged; commit ${SOURCE_COMMIT}); mates/MANIFEST.md updated."
log "mates/ is read-only from here: fix numbers upstream and re-import (conventions §9)."
if (( ${#ignored[@]} > 0 )); then
    log "WARN: .gitignore ignores ${#ignored[@]} imported file(s), so git will not track them: ${ignored[*]}."
    log "      Add '!/mates/**' after LaTeX build-file rules and before .DS_Store, with .env lines right after it."
fi
