#!/usr/bin/env bash
set -euo pipefail

# .agents/scripts/refs.sh — deterministic citation scanner, refs_index.md
# Used-in-sections synchronizer, and boundary-safe citekey renamer.
# Uses STAGE_TEX_AWK from execs/scpts/inputs.sh so comments and \verb are ignored.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "${SCRIPT_DIR}/../.." && pwd -P)"
CLI_MAIN=""
MODE=""
RENAME_OLD=""
RENAME_NEW=""

# shellcheck source=../../execs/scpts/inputs.sh
source "${ROOT_DIR}/execs/scpts/inputs.sh"

log() { printf '[STAGE refs] %s\n' "$*"; }
fail() { printf '[STAGE refs] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Usage: bash .agents/scripts/refs.sh [--main PATH] --scan
       bash .agents/scripts/refs.sh [--main PATH] --sync-index
       bash .agents/scripts/refs.sh [--main PATH] --rename <old> <new>

Options:
  --main PATH         Override the manuscript entry point (default manus/main.tex).
  --scan              Scan active manus/ \cite* keys against reference.bib,
                      notes/refs/refs_index.md, and notes/refs/*.md; report
                      missing keys, unused entries, missing reading notes,
                      duplicate DOIs, and Used-in-sections drift.
  --sync-index        Deterministically recompute and update the `Used in sections`
                      column of notes/refs/refs_index.md.
  --rename OLD NEW    Rename citekey OLD to NEW at whole citekey boundaries across
                      manus/, manus/bibs/reference.bib, notes/refs/refs_index.md,
                      notes/refs/*.md, and active tasks/*.md.
  -h, --help          Show this help message.
EOF
}

while (( $# > 0 )); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --main)
            (( $# >= 2 )) || fail '--main requires a .tex path.'
            CLI_MAIN="$2"; shift 2 ;;
        --main=*)
            CLI_MAIN="${1#*=}"
            [[ -n "${CLI_MAIN}" ]] || fail '--main requires a .tex path.'
            shift ;;
        --scan)
            [[ -z "${MODE}" ]] || fail "cannot combine --${MODE} with --scan."
            MODE='scan'; shift ;;
        --sync-index)
            [[ -z "${MODE}" ]] || fail "cannot combine --${MODE} with --sync-index."
            MODE='sync'; shift ;;
        --rename)
            [[ -z "${MODE}" ]] || fail "cannot combine --${MODE} with --rename."
            (( $# >= 3 )) || fail '--rename requires <old> <new>.'
            MODE='rename'
            RENAME_OLD="$2"
            RENAME_NEW="$3"
            shift 3 ;;
        *) fail "unknown argument: $1" ;;
    esac
done

[[ -n "${MODE}" ]] || fail 'specify one of --scan, --sync-index, or --rename <old> <new>.'

stage_resolve_main_and_build "${ROOT_DIR}" "${CLI_MAIN}" ""
MAIN_TEX="${STAGE_MAIN_TEX}"
MAIN_BASE="${STAGE_MAIN_BASE}"
BUILD_DIR="${STAGE_BUILD_DIR}"

cd "${ROOT_DIR}"

TEMP_DIR="$(mktemp -d)"
trap 'rm -rf -- "${TEMP_DIR}"' EXIT

collect_active_tex_files() {
    local retired
    stage_collect_inputs "${MAIN_TEX}" "${BUILD_DIR}/${MAIN_BASE}.fls"
    retired="$(stage_retired_files "${ROOT_DIR}")"

    _emit_active_tex() {
        local p
        if [[ "${STAGE_INPUTS_OK}" == true ]]; then
            for p in ${STAGE_RECORDED_TEX_FILES[@]+"${STAGE_RECORDED_TEX_FILES[@]}"}; do
                [[ -f "${p}" && -r "${p}" ]] && printf '%s\n' "${p}"
            done
        else
            [[ -f "${MAIN_TEX}" && -r "${MAIN_TEX}" ]] && printf '%s\n' "${MAIN_TEX#"${ROOT_DIR}/"}"
        fi
        for p in manus/secs/*.tex manus/figs/*.tex manus/tabs/*.tex; do
            [[ -f "${p}" && -r "${p}" ]] || continue
            if [[ -n "${retired}" ]]; then
                case $'\n'"${retired}"$'\n' in
                    *$'\n'"${p}"$'\n'*) continue ;;
                esac
            fi
            printf '%s\n' "${p}"
        done
    }
    _emit_active_tex | LC_ALL=C sort -u
}

scan_citations() {
    local out="$1"
    local -a tex_files=()
    local f
    while IFS= read -r f; do
        [[ -n "${f}" && -f "${f}" && -r "${f}" ]] && tex_files+=("${f}")
    done < <(collect_active_tex_files)

    : > "${out}"
    (( ${#tex_files[@]} > 0 )) || return 0

    LC_ALL=C awk "${STAGE_TEX_AWK}"'
        BEGIN {
            non_key["citetext"] = 1; non_key["citestyle"] = 1; non_key["citesetup"] = 1
            non_key["citeform"] = 1; non_key["citeleft"] = 1; non_key["citeright"] = 1
            non_key["citemid"] = 1; non_key["citepunct"] = 1; non_key["citecolor"] = 1
            non_key["citenumber"] = 1; non_key["citeindex"] = 1
        }
        function extract_cites(s,    before, cmd, cname, grp, n, arr, i, k, pair) {
            while (match(s, /(^|[^\\])(\\\\)*\\([a-zA-Z]*[Cc]ite[a-zA-Z]*|nocite)\*?([[:space:]]*\[([^]{}]|\{[^}]*\})*\])*[[:space:]]*\{[^}]*\}/)) {
                before = substr(s, 1, RSTART - 1)
                cmd = substr(s, RSTART, RLENGTH)
                s = substr(s, RSTART + RLENGTH)
                if (before ~ /\\((re|provide)?new)?command\*?[[:space:]]*\{?[[:space:]]*$/ || before ~ /\\Declare(Robust)?Command\*?[[:space:]]*\{?[[:space:]]*$/ || before ~ /\\[gex]?def[[:space:]]*$/ || before ~ /\\let[[:space:]]*$/) continue
                cname = cmd
                sub(/^.*\\/, "", cname)
                sub(/[^a-zA-Z].*$/, "", cname)
                if (tolower(cname) in non_key) continue
                match(cmd, /\{[^}]*\}$/)
                grp = substr(cmd, RSTART + 1, RLENGTH - 2)
                n = split(grp, arr, ",")
                for (i = 1; i <= n; i++) {
                    k = arr[i]
                    gsub(/^[[:space:]]+|[[:space:]]+$/, "", k)
                    if (k != "" && k != "*") {
                        pair = k "\t" FILENAME
                        if (!(pair in seen)) {
                            seen[pair] = 1
                            print pair
                        }
                    }
                }
            }
        }
        FNR == 1 { in_verb = "" }
        {
            count = physical_lines($0, parts)
            for (pi = 1; pi <= count; pi++) {
                raw = parts[pi]
                if (in_verb != "") {
                    if (index(raw, "\\end{" in_verb "}") > 0) in_verb = ""
                    continue
                }
                tl = tex_line(raw)
                if (match(tl, /(^|[^\\])(\\\\)*\\begin[[:space:]]*\{[[:space:]]*(verbatim\*?|Verbatim|BVerbatim|LVerbatim|SaveVerbatim|lstlisting|minted|alltt)[[:space:]]*\}/)) {
                    m_start = RSTART; m_len = RLENGTH
                    extract_cites(substr(tl, 1, m_start - 1))
                    env = substr(tl, m_start, m_len)
                    sub(/^.*\\begin[[:space:]]*\{[[:space:]]*/, "", env)
                    sub(/[[:space:]]*\}$/, "", env)
                    if (index(raw, "\\end{" env "}") == 0) in_verb = env
                    continue
                }
                extract_cites(tl)
            }
        }
    ' "${tex_files[@]}" | LC_ALL=C sort -u > "${out}"
}

parse_bib() {
    local bib="manus/bibs/reference.bib" out="$1"
    : > "${out}"
    [[ -f "${bib}" && -r "${bib}" ]] || return 0
    LC_ALL=C awk '
        function flush() {
            if (cur_key != "") print cur_key "\t" cur_doi
            cur_key = ""; cur_doi = ""
        }
        function extract_doi(text,    low_t, rest, c, depth, i, end, d) {
            low_t = tolower(text)
            if (!match(low_t, /(^|[,{[:space:]])doi[[:space:]]*=[[:space:]]*/)) return ""
            rest = substr(text, RSTART + RLENGTH)
            c = substr(rest, 1, 1)
            if (c == "{") {
                depth = 1; end = 0
                for (i = 2; i <= length(rest); i++) {
                    ch = substr(rest, i, 1)
                    if (ch == "{") depth++
                    else if (ch == "}") { depth--; if (depth == 0) { end = i; break } }
                }
                d = (end > 0) ? substr(rest, 2, end - 2) : substr(rest, 2)
            } else if (c == "\"") {
                end = index(substr(rest, 2), "\"")
                d = (end > 0) ? substr(rest, 2, end - 1) : substr(rest, 2)
            } else {
                d = rest
                sub(/[,})[:space:]].*$/, "", d)
            }
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", d)
            d = tolower(d)
            sub(/^https?:\/\/(dx\.)?doi\.org\//, "", d)
            sub(/^doi:[[:space:]]*/, "", d)
            return d
        }
        {
            line = $0; sub(/\r$/, "", line); low = tolower(line)
            rem = line
            if (match(low, /^[[:space:]]*@[a-z]+[[:space:]]*[{(][[:space:]]*[^,[:space:]})]+/)) {
                raw = substr(line, RSTART, RLENGTH)
                etype = tolower(raw)
                sub(/^[[:space:]]*@/, "", etype); sub(/[[:space:]]*[{(].*$/, "", etype)
                if (etype == "comment" || etype == "string" || etype == "preamble") { flush(); next }
                flush()
                k = raw
                sub(/^[[:space:]]*@[A-Za-z]+[[:space:]]*[{(][[:space:]]*/, "", k)
                sub(/[[:space:]]*$/, "", k)
                cur_key = k
                rem = substr(line, RSTART + RLENGTH)
            }
            if (cur_key != "" && cur_doi == "") {
                d_val = extract_doi(rem)
                if (d_val != "") cur_doi = d_val
            }
        }
        END { flush() }
    ' "${bib}" > "${out}"
}

# Parse notes/refs/refs_index.md across both flat and multi-section STAGE
# tables. Deduplicates keys across sections (§2, §4, §5) and strips backticks
# and trailing †/‡ markers from citekeys. Output fields (\037-delimited):
#   key \037 status \037 note \037 has_used_col \037 used_in_sections
parse_refs_index() {
    local idx="notes/refs/refs_index.md" out="$1"
    : > "${out}"
    [[ -f "${idx}" && -r "${idx}" ]] || return 0
    LC_ALL=C awk '
        function trim(s) { gsub(/`/, "", s); gsub(/\001/, "|", s); gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
        function clean_key(s) {
            s = trim(s)
            sub(/[[:space:]].*$/, "", s)
            # Strip trailing UTF-8 dagger (\342\200\240) and double-dagger (\342\200\241).
            while (sub(/(\342\200\240|\342\200\241)$/, "", s)) {}
            return s
        }
        { sub(/\r$/, "") }
        NR == 1 && $0 ~ /^---[[:space:]]*$/ { in_fm = 1; next }
        in_fm && $0 ~ /^---[[:space:]]*$/ { in_fm = 0; next }
        in_fm { next }
        /^[[:space:]]*(```|~~~)/ { in_fence = !in_fence; header = 0; next }
        in_fence { next }
        /^[[:space:]]*\|/ {
            line = $0; gsub(/\\[|]/, "\001", line); sub(/^[[:space:]]*\|/, "", line); sub(/\|[[:space:]]*$/, "", line)
            n = split(line, c, "|")
            if (!header) {
                header = 1; k_col = 0; s_col = 0; r_col = 0; u_col = 0
                for (i = 1; i <= n; i++) {
                    h = trim(c[i])
                    if (h == "Bibkey" || h == "Citekey") k_col = i
                    if (h == "Verification status") s_col = i
                    if (h == "Reading note" || h == "Note") r_col = i
                    if (h == "Used in sections") u_col = i
                }
                next
            }
            if ($0 ~ /^[[:space:]]*\|[-:| [:space:]]+\|?[[:space:]]*$/ && $0 ~ /-/) next
            if (!k_col) next
            k = clean_key(c[k_col])
            if (k == "") next
            if (!(k in seen)) {
                seen[k] = 1
                order[++n_keys] = k
                st[k] = ""; nt[k] = ""; hu[k] = 0; us[k] = ""
            }
            if (s_col && st[k] == "") st[k] = trim(c[s_col])
            if (r_col && nt[k] == "") nt[k] = trim(c[r_col])
            if (u_col) { hu[k] = 1; us[k] = trim(c[u_col]) }
            next
        }
        { header = 0 }
        END {
            for (i = 1; i <= n_keys; i++) {
                k = order[i]
                printf "%s\037%s\037%s\037%d\037%s\n", k, st[k], nt[k], hu[k], us[k]
            }
        }
    ' "${idx}" > "${out}"
}

# Map citekey -> reading note path under notes/refs/*.md (handles both
# notes/refs/<key>.md and STAGE's notes/refs/<ABBREV>.md with bibkey: frontmatter).
scan_reading_notes() {
    local out="$1" f base bk
    : > "${out}"
    [[ -d notes/refs ]] || return 0
    while IFS= read -r f; do
        [[ -n "${f}" && -f "${f}" && -r "${f}" ]] || continue
        base="$(basename -- "${f}" .md)"
        printf '%s\t%s\n' "${base}" "${f}" >> "${out}"
        bk="$(stage_yml_value "${f}" bibkey C)"
        if [[ -z "${bk}" ]]; then
            bk="$(LC_ALL=C awk '
                { sub(/\r$/, "") }
                /^- (Bibkey|Citekey):[[:space:]]*/ {
                    v = $0; sub(/^- (Bibkey|Citekey):[[:space:]]*/, "", v)
                    gsub(/`/, "", v); gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
                    if (v != "") { print v; exit }
                }
            ' "${f}")"
        fi
        if [[ -n "${bk}" && "${bk}" != "${base}" ]]; then
            printf '%s\t%s\n' "${bk}" "${f}" >> "${out}"
        fi
    done < <(find notes/refs -maxdepth 1 -type f -name '*.md' ! -name 'refs_index.md' ! -name '.*' 2>/dev/null | LC_ALL=C sort)
    LC_ALL=C sort -u "${out}" -o "${out}"
}

normalize_used_list() {
    local raw="$1"
    if [[ -z "${raw}" || "${raw}" == none || "${raw}" == "(none)" || "${raw}" == "-" ]]; then
        printf 'none'
        return 0
    fi
    printf '%s\n' "${raw}" | LC_ALL=C tr ',' '\n' | LC_ALL=C awk '
        { gsub(/`/, ""); gsub(/^[[:space:]]+|[[:space:]]+$/, ""); while (sub(/^\.\//, "")) {} }
        NF && $0 != "none" { print }
    ' | LC_ALL=C sort -u | LC_ALL=C awk '
        { out = out (NR > 1 ? ", " : "") $0 }
        END { print (out != "" ? out : "none") }
    '
}

build_actual_used_map() {
    local cites_tsv="$1" out="$2"
    LC_ALL=C awk -F '\t' '
        {
            if ($1 in map) map[$1] = map[$1] ", " $2
            else map[$1] = $2
        }
        END { for (k in map) printf "%s\t%s\n", k, map[k] }
    ' "${cites_tsv}" | LC_ALL=C sort > "${out}"
}

# ---- --scan mode ------------------------------------------------------------
if [[ "${MODE}" == 'scan' ]]; then
    CITES_TSV="${TEMP_DIR}/cites.tsv"
    USED_TSV="${TEMP_DIR}/used.tsv"
    BIB_TSV="${TEMP_DIR}/bib.tsv"
    IDX_TSV="${TEMP_DIR}/idx.tsv"
    NOTES_TSV="${TEMP_DIR}/notes.tsv"
    scan_citations "${CITES_TSV}"
    build_actual_used_map "${CITES_TSV}" "${USED_TSV}"
    parse_bib "${BIB_TSV}"
    parse_refs_index "${IDX_TSV}"
    scan_reading_notes "${NOTES_TSV}"

    cited_n="$(LC_ALL=C wc -l < "${USED_TSV}" | LC_ALL=C tr -d '[:space:]')"
    bib_n="$(LC_ALL=C wc -l < "${BIB_TSV}" | LC_ALL=C tr -d '[:space:]')"
    idx_n="$(LC_ALL=C wc -l < "${IDX_TSV}" | LC_ALL=C tr -d '[:space:]')"
    notes_n=0
    if [[ -d notes/refs ]]; then
        notes_n="$(find notes/refs -maxdepth 1 -type f -name '*.md' ! -name 'refs_index.md' ! -name '.*' 2>/dev/null | LC_ALL=C wc -l | LC_ALL=C tr -d '[:space:]')"
    fi

    printf 'cited_keys: %s\n' "${cited_n}"
    if [[ -f manus/bibs/reference.bib ]]; then
        printf 'bib_entries: %s\n' "${bib_n}"
    else
        printf 'bib_entries: absent\n'
    fi
    if [[ -f notes/refs/refs_index.md ]]; then
        printf 'indexed_entries: %s\n' "${idx_n}"
    else
        printf 'indexed_entries: absent\n'
    fi
    printf 'reading_notes: %s\n' "${notes_n}"

    STAGE_USED="${USED_TSV}" STAGE_BIB="${BIB_TSV}" STAGE_IDX="${IDX_TSV}" LC_ALL=C awk -F '\t' '
        function join_sorted(arr, n,    i, j, tmp, s) {
            if (n == 0) return "none"
            for (i = 2; i <= n; i++) {
                tmp = arr[i]; j = i - 1
                while (j > 0 && arr[j] > tmp) { arr[j+1] = arr[j]; j-- }
                arr[j+1] = tmp
            }
            s = ""
            for (i = 1; i <= n; i++) s = s (i > 1 ? ", " : "") arr[i]
            return s
        }
        BEGIN {
            f = ENVIRON["STAGE_USED"]
            while ((getline l < f) > 0) {
                t = index(l, "\t"); if (!t) continue
                used[substr(l, 1, t - 1)] = substr(l, t + 1)
            }
            close(f)
            f = ENVIRON["STAGE_BIB"]
            while ((getline l < f) > 0) {
                t = index(l, "\t"); if (!t) continue
                k = substr(l, 1, t - 1); d = substr(l, t + 1)
                bib[k] = 1
                if (d != "") {
                    if (d in doi_keys) doi_keys[d] = doi_keys[d] ", " k
                    else doi_keys[d] = k
                    doi_count[d]++
                }
            }
            close(f)
            f = ENVIRON["STAGE_IDX"]
            while ((getline l < f) > 0) {
                m = split(l, c, "\037")
                if (m >= 1 && c[1] != "") idx[c[1]] = 1
            }
            close(f)

            n_mb = 0; n_mi = 0; n_un = 0; n_dd = 0
            for (k in used) {
                if (!(k in bib)) miss_bib[++n_mb] = k
                if (!(k in idx)) miss_idx[++n_mi] = k
            }
            for (k in bib) {
                if (!(k in used)) unused[++n_un] = k
                if (!(k in idx) && !(k in used)) miss_idx[++n_mi] = k
            }
            for (d in doi_count) {
                if (doi_count[d] > 1) dup_dois[++n_dd] = d " (" doi_keys[d] ")"
            }

            printf "missing_from_bib: %s\n", join_sorted(miss_bib, n_mb)
            printf "missing_from_index: %s\n", join_sorted(miss_idx, n_mi)
            printf "unused_in_manus: %s\n", join_sorted(unused, n_un)
            printf "duplicate_dois: %s\n", join_sorted(dup_dois, n_dd)
        }
    ' </dev/null

    miss_notes=()
    while IFS= read -r k; do
        [[ -n "${k}" ]] || continue
        if ! STAGE_K="${k}" LC_ALL=C awk -F '\t' 'BEGIN { k = ENVIRON["STAGE_K"] } $1 == k { f = 1; exit } END { exit !f }' "${NOTES_TSV}"; then
            miss_notes+=("${k}")
        fi
    done < <({
        LC_ALL=C cut -f1 "${USED_TSV}"
        LC_ALL=C awk -F '\037' '$2 == "content-verified" { print $1 }' "${IDX_TSV}"
    } | LC_ALL=C sort -u)
    if (( ${#miss_notes[@]} > 0 )); then
        printf 'missing_reading_notes: %s\n' "$(printf '%s\n' "${miss_notes[@]}" | LC_ALL=C awk '{ s = s (NR > 1 ? ", " : "") $0 } END { print s }')"
    else
        printf 'missing_reading_notes: none\n'
    fi

    drift_lines=()
    while IFS=$'\037' read -r ikey _ist _inote ihas_used iused; do
        [[ -n "${ikey}" ]] || continue
        [[ "${ihas_used}" == 1 ]] || continue
        rec_norm="$(normalize_used_list "${iused}")"
        act_raw="$(STAGE_K="${ikey}" LC_ALL=C awk -F '\t' 'BEGIN { k = ENVIRON["STAGE_K"] } $1 == k { print $2; exit }' "${USED_TSV}")"
        act_norm="$(normalize_used_list "${act_raw}")"
        if [[ "${rec_norm}" != "${act_norm}" ]]; then
            drift_lines+=("  drift ${ikey}: recorded=${rec_norm} actual=${act_norm}")
        fi
    done < "${IDX_TSV}"
    printf 'used_in_sections_drift: %d\n' "${#drift_lines[@]}"
    for dl in ${drift_lines[@]+"${drift_lines[@]}"}; do
        printf '%s\n' "${dl}"
    done
    exit 0
fi

# ---- --sync-index mode ------------------------------------------------------
if [[ "${MODE}" == 'sync' ]]; then
    IDX_FILE="notes/refs/refs_index.md"
    [[ -f "${IDX_FILE}" && -r "${IDX_FILE}" ]] || fail "${IDX_FILE} not found."

    CITES_TSV="${TEMP_DIR}/cites.tsv"
    USED_TSV="${TEMP_DIR}/used.tsv"
    scan_citations "${CITES_TSV}"
    build_actual_used_map "${CITES_TSV}" "${USED_TSV}"

    OUT_TMP="$(mktemp "$(dirname -- "${IDX_FILE}")/.refs_index.md.XXXXXX")"
    STAGE_USED="${USED_TSV}" LC_ALL=C awk '
        function trim(s) { gsub(/`/, "", s); gsub(/\001/, "|", s); gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
        function clean_key(s) {
            s = trim(s)
            sub(/[[:space:]].*$/, "", s)
            while (sub(/(\342\200\240|\342\200\241)$/, "", s)) {}
            return s
        }
        BEGIN {
            f = ENVIRON["STAGE_USED"]
            while ((getline l < f) > 0) {
                t = index(l, "\t"); if (!t) continue
                actual[substr(l, 1, t - 1)] = substr(l, t + 1)
            }
            close(f)
            updated = 0
        }
        {
            raw = $0; cr = ""
            if (substr(raw, length(raw), 1) == "\r") { cr = "\r"; raw = substr(raw, 1, length(raw) - 1) }
        }
        NR == 1 && raw ~ /^---[[:space:]]*$/ { in_fm = 1; print raw cr; next }
        in_fm && raw ~ /^---[[:space:]]*$/ { in_fm = 0; print raw cr; next }
        in_fm { print raw cr; next }
        /^[[:space:]]*(```|~~~)/ { in_fence = !in_fence; header = 0; print raw cr; next }
        in_fence { print raw cr; next }
        /^[[:space:]]*\|/ {
            work = raw
            has_trail = (work ~ /\|[[:space:]]*$/)
            gsub(/\\[|]/, "\001", work)
            sub(/^[[:space:]]*\|/, "", work)
            if (has_trail) sub(/\|[[:space:]]*$/, "", work)
            n = split(work, c, "|")
            if (!header) {
                header = 1; k_col = 0; u_col = 0
                for (i = 1; i <= n; i++) {
                    h = trim(c[i])
                    if (h == "Bibkey" || h == "Citekey") k_col = i
                    if (h == "Used in sections") u_col = i
                }
                print raw cr; next
            }
            if (raw ~ /^[[:space:]]*\|[-:| [:space:]]+\|?[[:space:]]*$/ && raw ~ /-/) { print raw cr; next }
            if (!k_col || !u_col) { print raw cr; next }
            k = clean_key(c[k_col])
            want = (k in actual) ? actual[k] : "none"
            cur = trim(c[u_col])
            if (cur != want) {
                c[u_col] = " " want " "
                updated++
            }
            rebuilt = "|"
            for (i = 1; i <= n; i++) {
                cell = c[i]; gsub(/\001/, "\\|", cell)
                rebuilt = rebuilt cell (i < n || has_trail ? "|" : "")
            }
            print rebuilt cr; next
        }
        { header = 0; print raw cr }
        END { printf "%d\n", updated > "/dev/stderr" }
    ' "${IDX_FILE}" > "${OUT_TMP}" 2> "${TEMP_DIR}/sync_count"

    UPDATED_N="$(cat "${TEMP_DIR}/sync_count")"
    if (( ${UPDATED_N:-0} > 0 )); then
        mv -f "${OUT_TMP}" "${IDX_FILE}"
        log "Updated Used in sections for ${UPDATED_N} row(s) in ${IDX_FILE}."
    else
        rm -f -- "${OUT_TMP}"
        log "${IDX_FILE} Used in sections is already in sync."
    fi
    exit 0
fi

# ---- --rename mode ----------------------------------------------------------
if [[ "${MODE}" == 'rename' ]]; then
    KEY_RE='^[A-Za-z0-9_.:/-]+$'
    [[ "${RENAME_OLD}" =~ ${KEY_RE} ]] || fail "invalid old citekey '${RENAME_OLD}'."
    [[ "${RENAME_NEW}" =~ ${KEY_RE} ]] || fail "invalid new citekey '${RENAME_NEW}'."
    [[ "${RENAME_OLD}" != "${RENAME_NEW}" ]] || fail "old and new citekeys are identical: '${RENAME_OLD}'."

    if [[ -f "notes/refs/${RENAME_NEW}.md" ]]; then
        fail "target reading note already exists: notes/refs/${RENAME_NEW}.md."
    fi
    if [[ -f manus/bibs/reference.bib ]]; then
        BIB_TSV="${TEMP_DIR}/bib.tsv"
        parse_bib "${BIB_TSV}"
        if STAGE_K="${RENAME_NEW}" LC_ALL=C awk -F '\t' 'BEGIN { k = ENVIRON["STAGE_K"] } $1 == k { f = 1; exit } END { exit !f }' "${BIB_TSV}"; then
            fail "target citekey '${RENAME_NEW}' already exists in manus/bibs/reference.bib."
        fi
    fi
    if [[ -f notes/refs/refs_index.md ]]; then
        IDX_TSV="${TEMP_DIR}/idx.tsv"
        parse_refs_index "${IDX_TSV}"
        if STAGE_K="${RENAME_NEW}" LC_ALL=C awk -F '\037' 'BEGIN { k = ENVIRON["STAGE_K"] } $1 == k { f = 1; exit } END { exit !f }' "${IDX_TSV}"; then
            fail "target citekey '${RENAME_NEW}' already exists in notes/refs/refs_index.md."
        fi
    fi

    TOUCHED=0
    commit_tmp() {
        local dst="$1" tmp="$2"
        if ! cmp -s "${dst}" "${tmp}"; then
            mv -f "${tmp}" "${dst}"
            printf '  updated  %s\n' "${dst#"${ROOT_DIR}/"}"
            TOUCHED=$((TOUCHED + 1))
        else
            rm -f -- "${tmp}"
        fi
    }

    # 1. Rename inside \cite* / \nocite brace groups in TeX files (respecting
    #    comments, \verb, \url, \href, verbatim environments, and whole boundaries).
    TEX_TARGETS=()
    while IFS= read -r f; do
        [[ -n "${f}" && -f "${f}" && -r "${f}" ]] && TEX_TARGETS+=("${f}")
    done < <({
        [[ -f "${MAIN_TEX}" ]] && printf '%s\n' "${MAIN_TEX#"${ROOT_DIR}/"}"
        find manus -maxdepth 2 -type f -name '*.tex' ! -path 'manus/stys/*' ! -path 'manus/figs/srcs/*' 2>/dev/null || true
    } | LC_ALL=C sort -u)

    for tf in ${TEX_TARGETS[@]+"${TEX_TARGETS[@]}"}; do
        tmp="$(mktemp "${TEMP_DIR}/tex.XXXXXX")"
        STAGE_OLD="${RENAME_OLD}" STAGE_NEW="${RENAME_NEW}" LC_ALL=C awk '
            BEGIN {
                old = ENVIRON["STAGE_OLD"]; nw = ENVIRON["STAGE_NEW"]
                non_key["citetext"] = 1; non_key["citestyle"] = 1; non_key["citesetup"] = 1
                non_key["citeform"] = 1; non_key["citeleft"] = 1; non_key["citeright"] = 1
                non_key["citemid"] = 1; non_key["citepunct"] = 1; non_key["citecolor"] = 1
                non_key["citenumber"] = 1; non_key["citeindex"] = 1
                in_verb = ""
            }
            function rename_group(grp,    n, arr, i, part, lead, trail, k, res) {
                n = split(grp, arr, ",")
                res = ""
                for (i = 1; i <= n; i++) {
                    part = arr[i]; lead = ""; trail = ""
                    if (match(part, /^[[:space:]]+/)) { lead = substr(part, 1, RLENGTH); part = substr(part, RLENGTH + 1) }
                    if (match(part, /[[:space:]]+$/)) { trail = substr(part, RSTART); part = substr(part, 1, RSTART - 1) }
                    k = (part == old) ? nw : part
                    res = res (i > 1 ? "," : "") lead k trail
                }
                return res
            }
            {
                line = $0; cr = ""
                if (substr(line, length(line), 1) == "\r") { cr = "\r"; line = substr(line, 1, length(line) - 1) }
                if (in_verb != "") {
                    if (index(line, "\\end{" in_verb "}") > 0) in_verb = ""
                    print $0; next
                }
                if (line ~ /^[[:space:]]*%/) { print $0; next }
                if (match(line, /(^|[^\\])(\\\\)*\\begin[[:space:]]*\{[[:space:]]*(verbatim\*?|Verbatim|BVerbatim|LVerbatim|SaveVerbatim|lstlisting|minted|alltt)[[:space:]]*\}/)) {
                    env = substr(line, RSTART, RLENGTH)
                    sub(/^.*\\begin[[:space:]]*\{[[:space:]]*/, "", env)
                    sub(/[[:space:]]*\}$/, "", env)
                    if (index(line, "\\end{" env "}") == 0) in_verb = env
                    print $0; next
                }
                out = ""; rest = line
                while (length(rest) > 0) {
                    if (substr(rest, 1, 1) == "%") { out = out rest; break }
                    if (match(rest, /(^|[^\\])(\\\\)*(%|\\verb[*]?[^*[:alpha:][:space:]]|\\(url|href)[[:space:]]*\{|\\([a-zA-Z]*[Cc]ite[a-zA-Z]*|nocite)\*?([[:space:]]*\[([^]{}]|\{[^}]*\})*\])*[[:space:]]*\{[^}]*\})/)) {
                        pre = substr(rest, 1, RSTART - 1)
                        tok = substr(rest, RSTART, RLENGTH)
                        after_tok = substr(rest, RSTART + RLENGTH)
                        if (substr(tok, length(tok), 1) == "%" && tok !~ /\\verb[*]?%$/) {
                            out = out pre tok after_tok
                            break
                        }
                        if (tok ~ /\\verb[*]?[^*[:alpha:][:space:]]$/) {
                            delim = substr(tok, length(tok), 1)
                            end = index(after_tok, delim)
                            if (end > 0) {
                                out = out pre tok substr(after_tok, 1, end)
                                rest = substr(after_tok, end + 1)
                            } else {
                                out = out pre tok after_tok; rest = ""
                            }
                            continue
                        }
                        if (tok ~ /\\(url|href)[[:space:]]*\{$/) {
                            depth = 1; end = 0
                            for (i = 1; i <= length(after_tok); i++) {
                                ch = substr(after_tok, i, 1)
                                if (ch == "\\" && i < length(after_tok)) { i++; continue }
                                if (ch == "{") depth++
                                else if (ch == "}") { depth--; if (depth == 0) { end = i; break } }
                            }
                            if (end > 0) {
                                out = out pre tok substr(after_tok, 1, end)
                                rest = substr(after_tok, end + 1)
                            } else {
                                out = out pre tok after_tok; rest = ""
                            }
                            continue
                        }
                        cname = tok
                        sub(/^.*\\/, "", cname)
                        sub(/[^a-zA-Z].*$/, "", cname)
                        if (tolower(cname) in non_key) {
                            out = out pre tok
                            rest = after_tok
                            continue
                        }
                        match(tok, /\{[^}]*\}$/)
                        prefix = substr(tok, 1, RSTART)
                        grp = substr(tok, RSTART + 1, RLENGTH - 2)
                        out = out pre prefix rename_group(grp) "}"
                        rest = after_tok
                    } else {
                        out = out rest
                        break
                    }
                }
                print out cr
            }
        ' "${tf}" > "${tmp}"
        commit_tmp "${tf}" "${tmp}"
    done

    # 2. Rename BibTeX entry header in manus/bibs/reference.bib.
    if [[ -f manus/bibs/reference.bib ]]; then
        tmp="$(mktemp "${TEMP_DIR}/bib.XXXXXX")"
        STAGE_OLD="${RENAME_OLD}" STAGE_NEW="${RENAME_NEW}" LC_ALL=C awk '
            BEGIN { old = ENVIRON["STAGE_OLD"]; nw = ENVIRON["STAGE_NEW"] }
            {
                line = $0; cr = ""
                if (substr(line, length(line), 1) == "\r") { cr = "\r"; line = substr(line, 1, length(line) - 1) }
                if (match(line, /^[[:space:]]*@[A-Za-z]+[[:space:]]*[{(][[:space:]]*/)) {
                    pre = substr(line, 1, RLENGTH)
                    rest = substr(line, RLENGTH + 1)
                    if (index(rest, old) == 1) {
                        after = substr(rest, length(old) + 1, 1)
                        if (after == "," || after == " " || after == "\t" || after == "}" || after == ")" || after == "") {
                            print pre nw substr(rest, length(old) + 1) cr
                            next
                        }
                    }
                }
                print $0
            }
        ' manus/bibs/reference.bib > "${tmp}"
        commit_tmp manus/bibs/reference.bib "${tmp}"
    fi

    # 3. Rename Citekey/Bibkey and Reading note cells across all tables in notes/refs/refs_index.md.
    if [[ -f notes/refs/refs_index.md ]]; then
        tmp="$(mktemp "${TEMP_DIR}/idx.XXXXXX")"
        STAGE_OLD="${RENAME_OLD}" STAGE_NEW="${RENAME_NEW}" LC_ALL=C awk '
            function trim(s) { gsub(/`/, "", s); gsub(/\001/, "|", s); gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
            function clean_key(s) {
                s = trim(s)
                sub(/[[:space:]].*$/, "", s)
                while (sub(/(\342\200\240|\342\200\241)$/, "", s)) {}
                return s
            }
            BEGIN { old = ENVIRON["STAGE_OLD"]; nw = ENVIRON["STAGE_NEW"] }
            {
                raw = $0; cr = ""
                if (substr(raw, length(raw), 1) == "\r") { cr = "\r"; raw = substr(raw, 1, length(raw) - 1) }
            }
            NR == 1 && raw ~ /^---[[:space:]]*$/ { in_fm = 1; print raw cr; next }
            in_fm && raw ~ /^---[[:space:]]*$/ { in_fm = 0; print raw cr; next }
            in_fm { print raw cr; next }
            /^[[:space:]]*(```|~~~)/ { in_fence = !in_fence; header = 0; print raw cr; next }
            in_fence { print raw cr; next }
            /^[[:space:]]*\|/ {
                work = raw
                has_trail = (work ~ /\|[[:space:]]*$/)
                gsub(/\\[|]/, "\001", work)
                sub(/^[[:space:]]*\|/, "", work)
                if (has_trail) sub(/\|[[:space:]]*$/, "", work)
                n = split(work, c, "|")
                if (!header) {
                    header = 1; k_col = 0; r_col = 0
                    for (i = 1; i <= n; i++) {
                        h = trim(c[i])
                        if (h == "Bibkey" || h == "Citekey") k_col = i
                        if (h == "Reading note" || h == "Note") r_col = i
                    }
                    print raw cr; next
                }
                if (raw ~ /^[[:space:]]*\|[-:| [:space:]]+\|?[[:space:]]*$/ && raw ~ /-/) { print raw cr; next }
                if (k_col && clean_key(c[k_col]) == old) {
                    pos = index(c[k_col], old)
                    if (pos > 0) {
                        c[k_col] = substr(c[k_col], 1, pos - 1) nw substr(c[k_col], pos + length(old))
                    }
                    if (r_col && index(c[r_col], "notes/refs/" old ".md") > 0) {
                        pos = index(c[r_col], "notes/refs/" old ".md")
                        c[r_col] = substr(c[r_col], 1, pos - 1) "notes/refs/" nw ".md" substr(c[r_col], pos + length("notes/refs/" old ".md"))
                    }
                }
                rebuilt = "|"
                for (i = 1; i <= n; i++) {
                    cell = c[i]; gsub(/\001/, "\\|", cell)
                    rebuilt = rebuilt cell (i < n || has_trail ? "|" : "")
                }
                print rebuilt cr; next
            }
            { header = 0; print raw cr }
        ' notes/refs/refs_index.md > "${tmp}"
        commit_tmp notes/refs/refs_index.md "${tmp}"
    fi

    # 4. Move notes/refs/<old>.md -> notes/refs/<new>.md OR update bibkey: in
    #    STAGE <ABBREV>.md reading note frontmatter/headers.
    if [[ -f "notes/refs/${RENAME_OLD}.md" ]]; then
        if command -v git >/dev/null 2>&1 && git rev-parse --is-inside-work-tree >/dev/null 2>&1 && \
           git ls-files --error-unmatch -- "notes/refs/${RENAME_OLD}.md" >/dev/null 2>&1; then
            git mv -- "notes/refs/${RENAME_OLD}.md" "notes/refs/${RENAME_NEW}.md"
        else
            mv -- "notes/refs/${RENAME_OLD}.md" "notes/refs/${RENAME_NEW}.md"
        fi
        printf '  moved    notes/refs/%s.md -> notes/refs/%s.md\n' "${RENAME_OLD}" "${RENAME_NEW}"
        TOUCHED=$((TOUCHED + 1))
        tmp="$(mktemp "${TEMP_DIR}/note.XXXXXX")"
        STAGE_OLD="${RENAME_OLD}" STAGE_NEW="${RENAME_NEW}" LC_ALL=C awk '
            BEGIN { old = ENVIRON["STAGE_OLD"]; nw = ENVIRON["STAGE_NEW"] }
            {
                line = $0; cr = ""
                if (substr(line, length(line), 1) == "\r") { cr = "\r"; line = substr(line, 1, length(line) - 1) }
                if (NR == 1 && line == "# " old) { print "# " nw cr; next }
                if (NR == 1 && line ~ /^---[[:space:]]*$/) { in_fm = 1; print $0; next }
                if (in_fm && line ~ /^---[[:space:]]*$/) { in_fm = 0; print $0; next }
                if (in_fm && match(line, /^bibkey:[[:space:]]*/)) {
                    pre = substr(line, 1, RLENGTH)
                    val = substr(line, RLENGTH + 1)
                    if (val == old || val == "\"" old "\"" || val == "\047" old "\047") {
                        sub(old, nw, val); print pre val cr; next
                    }
                }
                if (line == "- Bibkey: " old || line == "- Bibkey: `" old "`" ||
                    line == "- Citekey: " old || line == "- Citekey: `" old "`") {
                    sub(old, nw, line); print line cr; next
                }
                print $0
            }
        ' "notes/refs/${RENAME_NEW}.md" > "${tmp}"
        commit_tmp "notes/refs/${RENAME_NEW}.md" "${tmp}"
    elif [[ -d notes/refs ]]; then
        for nfile in notes/refs/*.md; do
            [[ -f "${nfile}" && -r "${nfile}" && "${nfile}" != "notes/refs/refs_index.md" ]] || continue
            tmp="$(mktemp "${TEMP_DIR}/note.XXXXXX")"
            STAGE_OLD="${RENAME_OLD}" STAGE_NEW="${RENAME_NEW}" LC_ALL=C awk '
                BEGIN { old = ENVIRON["STAGE_OLD"]; nw = ENVIRON["STAGE_NEW"] }
                {
                    line = $0; cr = ""
                    if (substr(line, length(line), 1) == "\r") { cr = "\r"; line = substr(line, 1, length(line) - 1) }
                    if (NR == 1 && line ~ /^---[[:space:]]*$/) { in_fm = 1; print $0; next }
                    if (in_fm && line ~ /^---[[:space:]]*$/) { in_fm = 0; print $0; next }
                    if (in_fm && match(line, /^bibkey:[[:space:]]*/)) {
                        pre = substr(line, 1, RLENGTH)
                        val = substr(line, RLENGTH + 1)
                        if (val == old || val == "\"" old "\"" || val == "\047" old "\047") {
                            sub(old, nw, val); print pre val cr; next
                        }
                    }
                    if (line == "- Bibkey: " old || line == "- Bibkey: `" old "`" ||
                        line == "- Citekey: " old || line == "- Citekey: `" old "`") {
                        sub(old, nw, line); print line cr; next
                    }
                    print $0
                }
            ' "${nfile}" > "${tmp}"
            commit_tmp "${nfile}" "${tmp}"
        done
    fi

    # 5. Rename whole citekey boundaries in active tasks/*.md (skipping
    #    tasks/adopt.md and completed `- [x]` history lines).
    if [[ -d tasks ]]; then
        for tfile in tasks/*.md; do
            [[ -f "${tfile}" && -r "${tfile}" && "${tfile}" != "tasks/adopt.md" ]] || continue
            tmp="$(mktemp "${TEMP_DIR}/task.XXXXXX")"
            STAGE_OLD="${RENAME_OLD}" STAGE_NEW="${RENAME_NEW}" LC_ALL=C awk '
                BEGIN { old = ENVIRON["STAGE_OLD"]; nw = ENVIRON["STAGE_NEW"] }
                function is_word_char(ch) { return (ch != "" && ch ~ /[A-Za-z0-9_-]/) }
                function ok_before(s, abs,    b1, b2) {
                    if (abs <= 1) return 1
                    b1 = substr(s, abs - 1, 1)
                    if (is_word_char(b1)) return 0
                    if (b1 ~ /[.:\/]/ && abs > 2) {
                        b2 = substr(s, abs - 2, 1)
                        if (is_word_char(b2)) return 0
                    }
                    return 1
                }
                function ok_after(s, endpos,    a1, a2) {
                    if (endpos > length(s)) return 1
                    a1 = substr(s, endpos, 1)
                    if (is_word_char(a1)) return 0
                    if (a1 ~ /[.:\/]/ && endpos < length(s)) {
                        a2 = substr(s, endpos + 1, 1)
                        if (is_word_char(a2)) return 0
                    }
                    return 1
                }
                {
                    line = $0; cr = ""
                    if (substr(line, length(line), 1) == "\r") { cr = "\r"; line = substr(line, 1, length(line) - 1) }
                    if (line ~ /^[[:space:]]*-[[:space:]]*\[[xX]\]/) { print $0; next }
                    note_old = "notes/refs/" old ".md"
                    note_new = "notes/refs/" nw ".md"
                    out = ""; rest = line
                    while ((p = index(rest, note_old)) > 0) {
                        out = out substr(rest, 1, p - 1) note_new
                        rest = substr(rest, p + length(note_old))
                    }
                    line = out rest
                    out = ""; pos = 1; len = length(line)
                    while (pos <= len) {
                        rel = index(substr(line, pos), old)
                        if (!rel) { out = out substr(line, pos); break }
                        abs = pos + rel - 1
                        if (ok_before(line, abs) && ok_after(line, abs + length(old))) {
                            out = out substr(line, pos, abs - pos) nw
                        } else {
                            out = out substr(line, pos, abs - pos) old
                        }
                        pos = abs + length(old)
                    }
                    print out cr
                }
            ' "${tfile}" > "${tmp}"
            commit_tmp "${tfile}" "${tmp}"
        done
    fi

    log "Renamed citekey '${RENAME_OLD}' -> '${RENAME_NEW}' (${TOUCHED} change(s))."
    exit 0
fi
