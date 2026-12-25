#!/usr/bin/env bash
set -euo pipefail

# execs/scpts/lint.sh — deterministic manuscript checks (conventions §3, §9).
# Judgment lives in skills; this script only reports what a grep can prove.
# Hard failures (exit 1): undefined citations/references, bibliography tool
# errors, todo markers, page count over the venue limit, identity leaks while
# ANON=true, and an ANON that is neither true nor false.
# Prose-pattern findings are advisory prompts for human review, never authorship
# classification and never a submission gate. File names off conventions §10.6
# are warnings too: a name cannot break the build, only the order a directory
# lists in and the tie between an asset and the file that includes it.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "${SCRIPT_DIR}/../.." && pwd -P)"
ENV_FILE="${ROOT_DIR}/.env"
MANU_DIR="${ROOT_DIR}/manus"

# shellcheck source=inputs.sh
source "${SCRIPT_DIR}/inputs.sh"

CLI_MAIN=""
CLI_OUTDIR=""
NO_BUILD=false
SKIP_PAGE_LIMIT=false
HARD=0
WARNS=0

log() {
    printf '[STAGE lint] %s\n' "$*"
}

warn() {
    log "warn: $*"
    WARNS=$(( WARNS + 1 ))
}

fail() {
    printf '[STAGE lint] ERROR: %s\n' "$*" >&2
    exit 1
}

usage() {
    cat <<'EOF'
Usage: bash execs/scpts/lint.sh [--main FILE.tex] [--outdir DIR] [--no-build] [--skip-page-limit]

Build the manuscript (execs/run.sh), then run the deterministic checks:

  hard failures (exit 1):
    - undefined citations or references in the latexmk log
    - bibliography tool (.blg) errors
    - visible todo markers anywhere under manus/ (§9a: an unsourced number
      stays a visible todo — lint fails until evidence lands; verbatim/code
      blocks and TeX comments are excluded)
    - page count over page_limit_main in the active cycle's venue.yml: pages
      through the one the references start on, or every page when its
      references_in_limit is true or the build has no reference list
    - identity leaks while ANON=true in .env
    - an ANON value other than true or false (an inline comment after it is
      part of the value), which runs no identity scan at all

  warnings and notes (reported, exit 0):
    - a *.tex, *.sty, or *.cls file under manus/ that cannot be read, or a
      broken symlink, which no check sees into
    - overfull hboxes, multiply-defined labels, unconverged cross-references,
      missing font characters, and empty-bibliography .blg notices
    - sources newer than a reused build (--no-build only, tracked via .fls
      and .fdb_latexmk when present)
    - manuscript sources that no longer read one sentence per line
      (execs/scpts/fmt.sh --check; where a line breaks cannot move a page)
    - file names in manus/secs, figs, figs/srcs, and tabs off conventions
      §10.6: a name off <nn>_<slug>, a directory that lists in a different
      order in git and ls than in VS Code, Overleaf, and Finder, a figure or
      table key no section carries, or an include whose key is not its
      includer's (00 for main.tex); stage-outl-planner renames
    - high-confidence chatbot residue or paragraphs containing multiple
      formulaic-prose patterns (advisory; not proof of AI authorship; scans
      secs/ prose and figs/tabs captions while skipping verbatim/math/tabular/
      quote blocks); a file that is not valid UTF-8 is left out of this scan
      with a warning naming it, while every other check still reads it
    - per-file word counts (when texcount is installed)

Options:
  --main FILE.tex    Override manuscript entry point (default manus/main.tex).
  --outdir DIR       Override build output directory (default wkdrs/builds/).
  --no-build         Reuse the latest build output instead of rebuilding;
                     a last build that failed is a hard error.
  --skip-page-limit  Skip the page_limit_main check with a note (used when a
                     venue template build, not the preprint, carries the gate).
  -h, --help         Show this help message.

The active cycle is `cycle:` in notes/story.md frontmatter; when it, its
venue.yml, `confirmed:`, or `page_limit_main` cannot be resolved, the
page-limit check is skipped with a note (conventions §9c).
EOF
}

while (( $# > 0 )); do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --no-build)
            NO_BUILD=true
            ;;
        --skip-page-limit)
            SKIP_PAGE_LIMIT=true
            ;;
        --main)
            [[ $# -ge 2 && -n "$2" ]] || fail "--main requires a .tex path."
            CLI_MAIN="$2"
            shift
            ;;
        --main=*)
            CLI_MAIN="${1#*=}"
            [[ -n "${CLI_MAIN}" ]] || fail "--main requires a .tex path."
            ;;
        --outdir)
            [[ $# -ge 2 && -n "$2" ]] || fail "--outdir requires a directory."
            CLI_OUTDIR="$2"
            shift
            ;;
        --outdir=*)
            CLI_OUTDIR="${1#*=}"
            [[ -n "${CLI_OUTDIR}" ]] || fail "--outdir requires a directory."
            ;;
        *)
            fail "Unknown argument: $1. Run 'bash execs/scpts/lint.sh --help' for usage."
            ;;
    esac
    shift
done

stage_resolve_main_and_build "${ROOT_DIR}" "${CLI_MAIN}" "${CLI_OUTDIR}"
MAIN_TEX="${STAGE_MAIN_TEX}"
MAIN_BASE="${STAGE_MAIN_BASE}"
BUILD_DIR="${STAGE_BUILD_DIR}"
LOG_FILE="${BUILD_DIR}/${MAIN_BASE}.log"
BLG_FILE="${BUILD_DIR}/${MAIN_BASE}.blg"
PDF_FILE="${BUILD_DIR}/${MAIN_BASE}.pdf"
AUX_FILE="${BUILD_DIR}/${MAIN_BASE}.aux"
FLS_FILE="${BUILD_DIR}/${MAIN_BASE}.fls"
FAILED_MARKER="${BUILD_DIR}/${MAIN_BASE}.failed"

# Byte-wise: a .env line saved in Latin-1 would stop tr under a UTF-8 locale.
# Keep inline comments (arg 3 = 1) so ANON=true # comment fails loudly rather
# than silently accepting or skipping the scan.
ANON="${ANON:-$(stage_env_value ANON "${ENV_FILE}" 1)}"
ANON="$(printf '%s' "${ANON:-false}" | LC_ALL=C tr '[:upper:]' '[:lower:]')"

count_lines() {
    if [[ -n "$1" ]]; then
        printf '%s\n' "$1" | wc -l | tr -d '[:space:]'
    else
        printf '0'
    fi
}

show_hits() {
    local line
    while IFS= read -r line; do
        printf '      %s\n' "${line#"${ROOT_DIR}"/}"
    done <<< "$1"
}

append_lines() {
    local var="$1"
    local add="$2"
    local cur
    [[ -n "${add}" ]] || return 0
    eval "cur=\"\${${var}}\""
    if [[ -n "${cur}" ]]; then
        eval "${var}=\"\${cur}
\${add}\""
    else
        eval "${var}=\"\${add}\""
    fi
}

# Lightweight TeX comment stripper for file-name and ANON scans (where verbatim
# environments do not change the comment rule and tex_code/tex_line semantics
# match conventions §10.6 and §3.4).
TEX_AWK='
function tex_code(s) {
    tex_comment = 0
    if (match(s, /^([^\\%]|\\.)*%/)) {
        tex_comment = 1
        return substr(s, 1, RLENGTH - 1)
    }
    return s
}
function tex_line(s) {
    sub(/[ \r]+$/, "", s)
    sub(/^[ \t]+/, "", s)
    s = tex_code(s)
    return tex_comment ? s : s " "
}
'

# 9-category EN+ZH prose review AWK program: one paragraph at a time, flagged
# when it holds chatbot residue or two or more formulaic patterns.
# Skips verbatim/code, quote/quotation, display-math, and tabular environments
# while still scanning secs/ prose and figs/ + tabs/ captions (table_file=1).
PROSE_AWK='
    function add_pattern(name) {
        if (patterns != "") patterns = patterns ","
        patterns = patterns name
        pattern_count++
    }
    function flush_paragraph(    lower, stock_text, stock_count, chatbot, excerpt) {
        if (paragraph == "") return

        lower = tolower(paragraph)
        patterns = ""
        pattern_count = 0
        chatbot = 0

        if (lower ~ /(i hope this helps|would you like me to|let me know if|up to my last training|let.s (dive|explore|break this down)|without further ado)/ ||
            paragraph ~ /(希望这对(您|你)有帮助|如果(您|你).*(请告诉我|告诉我)|让我们(深入探讨|来看看|分析一下)|根据我最后的训练)/) {
            add_pattern("chatbot-residue")
            chatbot = 1
        }
        if (lower ~ /(stands? as (a )?(testament|reminder)|pivotal (role|moment)|underscores? (the )?(importance|significance)|evolving landscape|lays? (a |the )?foundation|sets? the stage)/ ||
            paragraph ~ /(具有[^。；;.]*(重要|深远)[^。；;.]*意义|标志着[^。；;.]*(转折|转变|里程碑)|(彰显|凸显)[^。；;.]*(重要性|意义)|奠定[^。；;.]*基础|不断演变的[^。；;.]*格局)/) {
            add_pattern("inflated-significance")
        }
        if (lower ~ /((experts?|observers?|critics?) (argue|believe|suggest|note)|industry reports? (show|suggest|indicate)|studies have shown)/ ||
            paragraph ~ /((专家|学者|业内人士)(普遍)?(认为|指出|表示)|行业报告(显示|指出|表明)|已有研究(认为|指出|表明|显示)|一些批评者认为)/) {
            add_pattern("vague-attribution")
        }
        if (lower ~ /(not (only|merely|just)[^.;]*but( also)?|not just[^.;]*it is)/ ||
            paragraph ~ /(不仅[^。；;.]*而且|不仅[^。；;.]*还|不仅[^。；;.]*更|不只是[^。；;.]*而是|不是[^。；;.]*而是)/) {
            add_pattern("formulaic-contrast")
        }
        if (lower ~ /(it is (important to note|worth noting)|it should be noted|this (section|chapter) (delves into|explores|examines)|in order to|the following section)/ ||
            paragraph ~ /(值得注意的是|需要指出的是|不难发现|本(节|章|文)将(深入)?(探讨|分析|研究)|为了实现这一(目标|目的))/) {
            add_pattern("stock-signposting")
        }
        if (lower ~ /, (highlighting|underscoring|showcasing|ensuring|reflecting|demonstrating) / ||
            paragraph ~ /(从而(彰显|体现|确保|促进|说明)|进而(彰显|体现|推动|促进|说明)|这(充分)?(彰显|体现|凸显))/) {
            add_pattern("shallow-analysis")
        }
        if (lower ~ /(despite (these|the) challenges|future outlook|future looks bright|continues? to (thrive|flourish))/ ||
            paragraph ~ /(尽管[^。；;.]*(挑战|困难)|未来展望|前景(十分|非常)?(广阔|光明)|继续(蓬勃发展|迈向))/) {
            add_pattern("generic-outlook")
        }
        if (lower ~ /(at its core|what really matters|the real question is|the heart of the matter)/ ||
            paragraph ~ /(归根结底|从本质上说|真正重要的是|真正的问题是|问题的核心在于)/) {
            add_pattern("manufactured-depth")
        }

        stock_text = lower
        stock_count = gsub(/(crucial|pivotal|intricate|landscape|delve|underscore|showcase|foster|tapestry)/, "&", stock_text)
        stock_text = paragraph
        stock_count += gsub(/(至关重要|深入探讨|不断演变|格局|彰显|赋能|协同|多维度)/, "&", stock_text)
        if (stock_count >= 3) add_pattern("stock-diction")

        if (chatbot || pattern_count >= 2) {
            excerpt = paragraph
            gsub(/[[:space:]]+/, " ", excerpt)
            sub(/^[[:space:]]+/, "", excerpt)
            sub(/[[:space:]]+$/, "", excerpt)
            if (length(excerpt) > 140) excerpt = substr(excerpt, 1, 137) "..."
            printf "%s:%d\t%s\t%s\n", current_file, paragraph_start, patterns, excerpt
        }
        paragraph = ""
    }
    FNR == 1 {
        if (NR > 1) flush_paragraph()
        current_file = FILENAME
        paragraph = ""
        caption_active = 0
        caption_depth = 0
        skip_env = ""
    }
    {
        raw = $0
        gsub(/\r/, "", raw)
        if (skip_env != "") {
            if (index(raw, "\\end{" skip_env "}") > 0) {
                skip_env = ""
            }
            next
        }
        line = strip_comment(raw)

        trimmed = line
        sub(/^[[:space:]]+/, "", trimmed)
        sub(/[[:space:]]+$/, "", trimmed)

        if (!table_file && match(trimmed, /^\\begin[[:space:]]*\{[[:space:]]*(verbatim\*?|Verbatim|BVerbatim|LVerbatim|SaveVerbatim|lstlisting|minted|alltt|promptbox|quote|quotation|equation\*?|align\*?|gather\*?|multline\*?|flalign\*?|eqnarray\*?|tabular\*?|tabularx|longtable|array)[[:space:]]*\}/)) {
            flush_paragraph()
            env = substr(trimmed, RSTART, RLENGTH)
            sub(/^\\begin[[:space:]]*\{[[:space:]]*/, "", env)
            sub(/[[:space:]]*\}$/, "", env)
            if (index(trimmed, "\\end{" env "}") == 0) skip_env = env
            next
        }
        if (table_file && !caption_active && match(trimmed, /^\\begin[[:space:]]*\{[[:space:]]*(verbatim\*?|Verbatim|BVerbatim|LVerbatim|SaveVerbatim|lstlisting|minted|alltt|promptbox)[[:space:]]*\}/)) {
            env = substr(trimmed, RSTART, RLENGTH)
            sub(/^\\begin[[:space:]]*\{[[:space:]]*/, "", env)
            sub(/[[:space:]]*\}$/, "", env)
            if (index(trimmed, "\\end{" env "}") == 0) skip_env = env
            next
        }

        caption_ends = 0
        if (table_file) {
            if (!caption_active && line !~ /\\(sub)?caption(\[[^]]*\])?[[:space:]]*\{/) next
            if (!caption_active) {
                flush_paragraph()
                caption_active = 1
                caption_depth = 0
            }
            brace_text = line
            opens = gsub(/\{/, "", brace_text)
            brace_text = line
            closes = gsub(/\}/, "", brace_text)
            caption_depth += opens - closes
            if (caption_depth <= 0) {
                caption_active = 0
                caption_ends = 1
            }
        }

        if (trimmed ~ /^\\parahead[[:space:]]*\{/) {
            flush_paragraph()
            sub(/^[[:space:]]*\\parahead[[:space:]]*\{([^{}]|\{[^{}]*\})*\}[[:space:]]*/, "", line)
            trimmed = line
            sub(/^[[:space:]]+/, "", trimmed)
            sub(/[[:space:]]+$/, "", trimmed)
            if (trimmed == "") next
        }

        if (trimmed == "" || trimmed ~ /^\\(begin|end|chapter|section|subsection|subsubsection|paragraph|label|input|include|subfile|bibliography|bibliographystyle)[*]?[[:space:]]*\{/) {
            flush_paragraph()
            next
        }

        clean = line
        gsub(/\\([a-zA-Z]*[Cc]ite[a-zA-Z]*|nocite|ref|eqref|autoref|figref|tabref|eqnref|algref|chapref|appref|cref|Cref|crefrange|label|url)\*?([[:space:]]*\[[^]]*\])*\{[^}]*\}/, " ", clean)
        gsub(/\\href([[:space:]]*\[[^]]*\])*\{[^}]*\}/, " ", clean)
        gsub(/\$\$[^$]*\$\$/, " ", clean)
        gsub(/\$[^$]*\$/, " ", clean)
        gsub(/\\[[:alpha:]@]+[*]?/, " ", clean)
        gsub(/[{}]/, " ", clean)
        gsub(/[[:space:]]+/, " ", clean)
        sub(/^[[:space:]]+/, "", clean)
        sub(/[[:space:]]+$/, "", clean)
        if (clean == "") next

        if (paragraph == "") paragraph_start = FNR
        paragraph = paragraph " " clean
        if (caption_ends) flush_paragraph()
    }
    END { flush_paragraph() }
'

# One awk per file under a UTF-8 locale so Chinese patterns always work even
# when lint is invoked under LC_ALL=C. Non-UTF-8 files are skipped with a
# warning naming them while every other file is still read.
check_prose_patterns() {
    local file out rc table location patterns snippet prose_lc
    local prose_output="" prose_count=0 candidates=0 scanned=0 stopped=0

    prose_lc="$(stage_utf8_locale)"
    [[ -n "${prose_lc}" ]] || prose_lc="${LC_ALL-}"

    if (( ${#MANU_TEX[@]} > 0 )); then
        for file in "${MANU_TEX[@]}"; do
            case "${file}" in
                "${MANU_DIR}/secs/"*) table=0 ;;
                "${MANU_DIR}/tabs/"*) table=1 ;;
                "${MANU_DIR}/figs/srcs/"*) continue ;;
                "${MANU_DIR}/figs/"*) table=1 ;;
                *) continue ;;
            esac
            candidates=$(( candidates + 1 ))
            if ! stage_utf8_valid "${file}"; then
                warn "${file#"${ROOT_DIR}"/} is not valid UTF-8, so its prose was not checked for formulaic patterns — re-save it as UTF-8."
                continue
            fi
            rc=0
            out="$(LC_ALL="${prose_lc}" awk -v table_file="${table}" "${STAGE_TEX_AWK}${PROSE_AWK}" "${file}" 2>/dev/null)" || rc=$?
            scanned=$(( scanned + 1 ))
            if (( rc != 0 )); then
                warn "the prose review stopped in ${file#"${ROOT_DIR}"/} (awk exited ${rc}), so the rest of that file was not checked for formulaic patterns."
                stopped=1
            fi
            append_lines prose_output "${out}"
        done
    fi

    if (( candidates == 0 )); then
        log "note: prose review skipped — no readable section, figure, or table TeX files found."
        return
    fi
    (( scanned > 0 )) || return 0

    if [[ -z "${prose_output}" ]]; then
        if (( stopped == 0 )); then
            log "ok: prose review found no high-confidence chatbot residue or clustered formulaic prose."
        fi
        return
    fi

    while IFS=$'\t' read -r location patterns snippet; do
        [[ -n "${location}" ]] || continue
        location="${location#"${ROOT_DIR}"/}"
        warn "${location}: prose review (${patterns}); ${snippet}"
        prose_count=$(( prose_count + 1 ))
    done <<< "${prose_output}"
    log "prose review: ${prose_count} passage(s) need human review; findings are advisory, not proof of AI authorship."
}

natural_key_sort() {
    LC_ALL=C awk '{
        s = $0; k = ""
        while (match(s, /[0-9]+/)) {
            d = substr(s, RSTART, RLENGTH)
            while (length(d) < 20) d = "0" d
            k = k substr(s, 1, RSTART - 1) d
            s = substr(s, RSTART + RLENGTH)
        }
        printf "%s%s\t%s\n", k, s, $0
    }' | LC_ALL=C sort -t "$(printf '\t')" -k1,1 -k2,2 | LC_ALL=C cut -f2
}

natural_key_ties() {
    LC_ALL=C awk '{
        s = $0; k = ""
        while (match(s, /[0-9]+/)) {
            d = substr(s, RSTART, RLENGTH)
            while (length(d) < 20) d = "0" d
            k = k substr(s, 1, RSTART - 1) d
            s = substr(s, RSTART + RLENGTH)
        }
        k = k s
        if (!found && (k in seen)) { print seen[k] "\t" $0; found = 1 }
        seen[k] = $0
    }'
}

list_names() {
    local names ignored
    [[ -d "$1" ]] || return 0
    names="$(if [[ "$2" == fd ]]; then
            find "$1" -mindepth 1 -maxdepth 1 \( -type f -o -type d -o -type l \) ! -name '.*' -print
        else
            find "$1" -mindepth 1 -maxdepth 1 \( -type f -o -type l \) ! -name '.*' -print
        fi 2>/dev/null | LC_ALL=C sed 's|.*/||' | LC_ALL=C sort || true)"
    [[ -n "${names}" ]] || return 0
    if [[ "${IN_WORK_TREE}" == true ]]; then
        ignored="$(printf '%s\n' "${names}" | tr '\n' '\0' |
            git -C "$1" check-ignore -z --stdin 2>/dev/null | tr '\0' '\n' || true)"
        if [[ -n "${ignored}" ]]; then
            names="$(LC_ALL=C awk 'NR == FNR { skip[$0] = 1; next } !($0 in skip)' \
                <(printf '%s\n' "${ignored}") - <<< "${names}")"
        fi
    fi
    [[ -z "${names}" ]] || printf '%s\n' "${names}"
}

check_file_names() {
    local slug='[a-z][a-z0-9]*(-[a-z0-9]+)*'
    local spec rel kind pattern names bad name byte nat pair key keys asset
    local includer ikey stem hits target tkey graphicspath=0 unread=0
    local seen candidate found matches
    local -a preamble_files=()
    local secs_pattern="^[0-9]{2}_${slug}\\.tex\$"
    local before="${WARNS}"
    local -a specs=(
        "secs|f|${secs_pattern}"
        "figs|f|^[0-9]{2}_${slug}\\.tex\$"
        "figs/srcs|fd|^[0-9]{2}_${slug}(\\.[a-z0-9]+)*\$"
        "tabs|f|^[0-9]{2}_${slug}\\.tex\$"
    )

    for spec in "${specs[@]}"; do
        rel="${spec%%|*}"
        kind="${spec#*|}"; kind="${kind%%|*}"
        pattern="${spec##*|}"
        if [[ -d "${MANU_DIR}/${rel}" && ! ( -r "${MANU_DIR}/${rel}" && -x "${MANU_DIR}/${rel}" ) ]]; then
            warn "manus/${rel} cannot be read, so its file names went unchecked (conventions §10.6)."
            continue
        fi
        names="$(list_names "${MANU_DIR}/${rel}" "${kind}")"
        [[ -n "${names}" ]] || continue
        bad="$(printf '%s\n' "${names}" | LC_ALL=C grep -Ev -- "${pattern}" || true)"
        while IFS= read -r name; do
            [[ -n "${name}" ]] || continue
            warn "manus/${rel}/${name} is off the <nn>_<slug> grammar — a two-digit key, one '_', a lowercase kebab-case slug, lowercase extensions (conventions §10.6)."
        done <<< "${bad}"
        byte="$(printf '%s\n' "${names}" | LC_ALL=C sort)"
        nat="$(printf '%s\n' "${names}" | LC_ALL=C natural_key_sort)"
        if [[ "${byte}" != "${nat}" ]]; then
            # Drain paste's stdout instead of exiting early from awk, avoiding SIGPIPE
            # ("paste: Broken pipe") under set -o pipefail on GNU paste.
            pair="$(paste -d '\t' <(printf '%s\n' "${byte}") <(printf '%s\n' "${nat}") |
                LC_ALL=C awk -F '\t' '!found && $1 != $2 { print $1 "\t" $2; found = 1 }')"
            warn "manus/${rel} lists in a different order in git and ls than in VS Code, Overleaf, and Finder: ${pair%%$'\t'*} comes before ${pair#*$'\t'} in byte order but after it in natural order — use one key width and pad digit runs inside slugs (conventions §10.6)."
        else
            pair="$(printf '%s\n' "${byte}" | LC_ALL=C natural_key_ties)"
            if [[ -n "${pair}" ]]; then
                warn "manus/${rel} lists in a different order in git and ls than in Finder: ${pair%%$'\t'*} and ${pair#*$'\t'} differ only in a number's leading zeros — pad every number inside a slug to one width across the directory (conventions §10.6)."
            fi
        fi
    done

    keys="00"
    if [[ -d "${MANU_DIR}/secs" && ! ( -r "${MANU_DIR}/secs" && -x "${MANU_DIR}/secs" ) ]]; then
        keys=''
    fi
    while IFS= read -r name; do
        if [[ "${name}" =~ ^([0-9]+)_.*\.tex$ ]]; then
            keys="${keys} ${BASH_REMATCH[1]}"
        fi
    done <<< "$(list_names "${MANU_DIR}/secs" f)"
    for spec in "figs|f" "figs/srcs|fd" "tabs|f"; do
        [[ -n "${keys}" ]] || break
        rel="${spec%%|*}"
        while IFS= read -r name; do
            [[ "${name}" =~ ^([0-9]+)_ ]] || continue
            key="${BASH_REMATCH[1]}"
            case " ${keys} " in
                *" ${key} "*) ;;
                *) warn "manus/${rel}/${name} has key ${key}, but no manus/secs/${key}_*.tex exists and main.tex's key is 00 — an asset takes the key of the one file that includes it (conventions §10.6)." ;;
            esac
        done <<< "$(list_names "${MANU_DIR}/${rel}" "${spec#*|}")"
    done

    for name in "${MANU_DIR}/main.tex" "${MANU_DIR}"/stys/*.sty "${MANU_DIR}"/stys/*.cls; do
        [[ -f "${name}" ]] || continue
        if [[ -r "${name}" ]]; then
            preamble_files+=("${name}")
        else
            unread=1
        fi
    done
    if (( ${#preamble_files[@]} > 0 )); then
        graphicspath="$(LC_ALL=C awk "${TEX_AWK}"'
            FNR == 1 { text = text " " }
            { text = text tex_line($0) }
            END {
                gsub(/\\\\/, "\001", text)
                if (text ~ /\\graphicspath[[:space:]]*\{([[:space:]]*\{([^{}]|\{[^{}]*\})*\})*[[:space:]]*\{(\.\/)?figs\/srcs\/?\}/) print 1
                else print 0
            }' "${preamble_files[@]}" 2>/dev/null || true)"
    fi
    [[ "${graphicspath}" == 1 ]] || graphicspath=0
    for includer in "${MANU_DIR}/main.tex" "${MANU_DIR}"/secs/*.tex "${MANU_DIR}"/figs/*.tex; do
        [[ -f "${includer}" ]] || continue
        if [[ ! -r "${includer}" ]]; then
            unread=1
            continue
        fi
        name="${includer##*/}"
        stem=''
        if [[ "${includer}" == "${MANU_DIR}/main.tex" ]]; then
            ikey="00"
        elif [[ "${includer}" == "${MANU_DIR}/figs/"* ]]; then
            [[ "${name}" =~ ^([0-9]{2})_ ]] || continue
            ikey="${BASH_REMATCH[1]}"
            stem="${name%.tex}"
        elif [[ "${name}" =~ ^([0-9]{2})_ ]]; then
            ikey="${BASH_REMATCH[1]}"
        else
            continue
        fi
        hits="$(LC_ALL=C awk -v key="${ikey}" -v stem="${stem}" -v gp="${graphicspath}" "${TEX_AWK}"'
            { text = text tex_line($0) }
            END {
                gsub(/\\\\/, "\001", text)
                gsub(/\\%/, "\002", text)
                while (match(text, /\\(includegraphics|input)[*]?([[:space:]]*\[([^]{}]|\{[^}]*\})*\])*[[:space:]]*\{[^}]*\}/)) {
                    m = substr(text, RSTART, RLENGTH)
                    text = substr(text, RSTART + RLENGTH)
                    g = (m ~ /^\\includegraphics/)
                    match(m, /\{[^}]*\}$/)
                    t = substr(m, RSTART + 1, RLENGTH - 2)
                    gsub(/[[:space:]]+/, " ", t)
                    gsub(/^ | $/, "", t)
                    sub(/^\.\//, "", t)
                    dir = ""; base = t
                    if (index(t, "/")) { dir = t; sub(/\/[^\/]*$/, "", dir); sub(/.*\//, "", base) }
                    if (dir == "" && gp && g) { dir = "figs/srcs"; t = "figs/srcs/" t }
                    kind = g ? "g" : "i"
                    if (dir ~ /^figs\/srcs\//) {
                        base = substr(dir, 11); sub(/\/.*/, "", base)
                        dir = "figs/srcs"; t = dir "/" base; kind = "d"
                    }
                    if (dir != "figs" && dir != "figs/srcs" && dir != "tabs") continue
                    b = base; sub(/\..*/, "", b)
                    if (!match(b, /^[0-9]+_/)) continue
                    k = substr(b, 1, RLENGTH - 1)
                    if (stem != "" && dir == "figs/srcs") {
                        if (b != stem) print t "\t" k "\t" kind
                    } else if (k != key) print t "\t" k "\t" kind
                }
            }' "${includer}" 2>/dev/null || true)"
        seen=$'\n'
        while IFS=$'\t' read -r target tkey kind; do
            [[ -n "${target}" ]] || continue
            if [[ "${kind}" == i && "${target}" != *.tex && -f "${MANU_DIR}/${target}.tex" ]]; then
                target="${target}.tex"
            elif [[ "${kind}" == g && ! -f "${MANU_DIR}/${target}" ]]; then
                found=''; matches=0
                for candidate in "${MANU_DIR}/${target}".{pdf,png,jpg,jpeg,eps,mps,svg}; do
                    if [[ -f "${candidate}" ]]; then
                        matches=$(( matches + 1 )); found="${candidate#"${MANU_DIR}"/}"
                    fi
                done
                if (( matches == 1 )); then
                    target="${found}"
                fi
            fi
            case "${seen}" in
                *$'\n'"${target}"$'\n'*) continue ;;
            esac
            seen="${seen}${target}"$'\n'
            asset="${target##*/}"
            if [[ -n "${stem}" && "${target}" == figs/srcs/* ]]; then
                asset="${asset#"${asset%%.*}"}"
                warn "manus/${target} is included from ${includer#"${ROOT_DIR}"/}, whose graphic and sources share its name — expected ${stem}${asset}; rename it with stage-figs-designer (conventions §10.6)."
                continue
            fi
            warn "manus/${target} is included from ${includer#"${ROOT_DIR}"/} with key ${tkey}, where its includer's key is ${ikey} — expected ${ikey}_${asset#*_}; re-key it with stage-outl-planner (conventions §10.6)."
        done <<< "${hits}"
    done

    if (( WARNS == before && unread == 0 )); then
        log "ok: manuscript file names follow <nn>_<slug>, list in one order everywhere, and carry their includer's key."
    fi
}

# ---- manuscript sources (warning when one cannot be read) -------------------
MANU_SOURCES=()
MANU_TEX=()
while IFS= read -r -d '' file; do
    if [[ ! -r "${file}" ]]; then
        warn "${file#"${ROOT_DIR}"/} cannot be read, so no check read it — its todo markers, includes, identity leaks, and prose went unchecked; restore its read permission."
    elif [[ "${file}" == *.tex ]]; then
        MANU_SOURCES+=("${file}")
        MANU_TEX+=("${file}")
    elif [[ "${file}" == *.sty ]]; then
        MANU_SOURCES+=("${file}")
    fi
done < <(find "${MANU_DIR}" -type f \( -name '*.tex' -o -name '*.sty' -o -name '*.cls' \) -print0 2>/dev/null |
    LC_ALL=C sort -z)

# ---- 0. file names and keys (warning; §10.6) --------------------------------
IN_WORK_TREE=false
if git -C "${ROOT_DIR}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    IN_WORK_TREE=true
fi
check_file_names

# ---- build ------------------------------------------------------------------
if [[ "${NO_BUILD}" == true ]]; then
    # run.sh leaves this marker when latexmk fails; a PDF and log can outlive
    # that failure, so they alone do not prove the last build finished.
    [[ ! -f "${FAILED_MARKER}" ]] || \
        fail "--no-build: the last build failed (execs/run.sh exited non-zero; see ${LOG_FILE#"${ROOT_DIR}"/} and ${BLG_FILE#"${ROOT_DIR}"/}). Fix the source, then run 'bash execs/run.sh'."
    [[ -f "${LOG_FILE}" && -f "${PDF_FILE}" ]] || \
        fail "--no-build: no finished build under ${BUILD_DIR#"${ROOT_DIR}"/}. Run 'bash execs/run.sh' first."
    [[ -r "${LOG_FILE}" ]] || \
        fail "--no-build: ${LOG_FILE#"${ROOT_DIR}"/} cannot be read."
    if LC_ALL=C grep -a -q '^!' "${LOG_FILE}"; then
        fail "--no-build: the last build stopped on a LaTeX error (see ${LOG_FILE#"${ROOT_DIR}"/}). Fix the source, then run 'bash execs/run.sh'."
    fi
    log "Reusing the existing build in ${BUILD_DIR#"${ROOT_DIR}"/}/ (--no-build)."
else
    RUN_ARGS=()
    [[ -z "${CLI_MAIN}" ]] || RUN_ARGS+=(--main "${MAIN_TEX}")
    [[ -z "${CLI_OUTDIR}" ]] || RUN_ARGS+=(--outdir "${BUILD_DIR}")
    bash "${ROOT_DIR}/execs/run.sh" ${RUN_ARGS[@]+"${RUN_ARGS[@]}"} || \
        fail "build failed — fix the manuscript first (see ${LOG_FILE})."
fi

# Collect TeX recorder inputs (.fls + .fdb_latexmk) from project root.
(cd "${ROOT_DIR}" && true)
PREV_PWD="$(pwd)"
cd "${ROOT_DIR}"
stage_collect_inputs "${MAIN_TEX}" "${FLS_FILE}"

# Broken symlinks under manus/ cannot be read for \todo markers.
for bsym in ${STAGE_BROKEN_SYMLINKS[@]+"${STAGE_BROKEN_SYMLINKS[@]}"}; do
    [[ -n "${bsym}" ]] || continue
    warn "${bsym} is a broken symlink, so its todo markers could not be checked."
done

if [[ "${NO_BUILD}" == true ]]; then
    if [[ "${STAGE_INPUTS_OK}" == true ]]; then
        stage_build_freshness "${PDF_FILE}"
        if [[ "${STAGE_BUILD_STATE}" == "stale" ]]; then
            warn "these sources changed after the reused build (${STAGE_BUILD_REASON}) — the checks below describe an older PDF."
        fi
    else
        if [[ -e "${FLS_FILE}" ]]; then
            warn "${STAGE_INPUTS_ERROR}; falling back to directory mtime check."
        fi
        STALE_SRC="$(find "${MANU_DIR}" -type f \
            \( -name '*.tex' -o -name '*.sty' -o -name '*.cls' -o -name '*.bib' -o -name '*.bst' \
               -o \( -path "${MANU_DIR}/figs/srcs/*" \( -name '*.pdf' -o -name '*.png' -o -name '*.jpg' -o -name '*.jpeg' -o -name '*.eps' -o -name '*.svg' \) \) \) \
            -newer "${PDF_FILE}" 2>/dev/null || true)"
        if [[ -n "${STALE_SRC}" ]]; then
            log "warn: these sources changed after the reused build — the checks below describe an older PDF:"
            show_hits "${STALE_SRC}"
            WARNS=$(( WARNS + 1 ))
        fi
    fi
fi

# ---- 1. undefined citations / references & log/blg checks -------------------
UNDEF="$(LC_ALL=C grep -a -E '(LaTeX|Package natbib|Package biblatex) Warning: (Citation|Reference) .* undefined' "${LOG_FILE}" | LC_ALL=C sort -u || true)"
if [[ -z "${UNDEF}" ]]; then
    UNDEF="$(LC_ALL=C grep -a -E 'There were undefined|undefined citations' "${LOG_FILE}" || true)"
fi
n="$(count_lines "${UNDEF}")"
if (( n > 0 )); then
    log "FAIL: ${n} undefined citation/reference warning(s):"
    show_hits "${UNDEF}"
    HARD=$(( HARD + 1 ))
else
    log "ok: no undefined citations or references."
fi

if LC_ALL=C grep -a -Eq 'There were multiply-defined labels|Label .* multiply defined' "${LOG_FILE}"; then
    warn 'LaTeX log reports multiply-defined label(s); deduplicate duplicate \label keys.'
fi
if LC_ALL=C grep -a -qF 'Label(s) may have changed. Rerun to get cross-references right.' "${LOG_FILE}"; then
    warn 'LaTeX log reports "Label(s) may have changed"; rebuild with bash execs/run.sh to stabilize cross-references.'
fi
MISSING_CHARS="$(LC_ALL=C grep -a -c 'Missing character: There is no' "${LOG_FILE}" || true)"
MISSING_CHARS="${MISSING_CHARS:-0}"
if (( MISSING_CHARS > 0 )); then
    warn "the build log reports ${MISSING_CHARS} missing character(s): text in a script the fonts cannot typeset."
fi

if [[ -f "${BLG_FILE}" && -r "${BLG_FILE}" ]]; then
    if LC_ALL=C grep -a -Eqi 'There (was|were) [0-9]+ error message|^ERROR -|ERRORS: [1-9]|I couldn'\''t open database|I couldn'\''t open style|Repeated entry' "${BLG_FILE}"; then
        log "FAIL: bibliography log ${BLG_FILE#"${ROOT_DIR}"/} reports error(s); inspect it."
        HARD=$(( HARD + 1 ))
    elif LC_ALL=C grep -a -Eqi 'I found no \\citation|I found no \\bibdata|did not contain any citations|No data sources defined' "${BLG_FILE}"; then
        warn "bibliography log ${BLG_FILE#"${ROOT_DIR}"/} reports no citations or empty bibliography."
    fi
fi

# ---- 2. overfull hboxes (warning) -------------------------------------------
OVERFULL="$(LC_ALL=C grep -a -c '^Overfull \\hbox' "${LOG_FILE}" || true)"
OVERFULL="${OVERFULL:-0}"
if (( OVERFULL > 0 )); then
    log "warn: ${OVERFULL} overfull hbox(es) — see ${LOG_FILE}."
    WARNS=$(( WARNS + 1 ))
else
    log "ok: no overfull hboxes."
fi

# ---- 3. todo markers (hard; §9a, verbatim-safe via inputs.sh) ---------------
# Include readable manus/ sources plus any project-owned recorded .tex inputs
# outside manus/ (deduplicated by inode/path).
TODO_SCAN_FILES=()
for f in ${MANU_SOURCES[@]+"${MANU_SOURCES[@]}"}; do
    TODO_SCAN_FILES+=("${f}")
done
if [[ "${STAGE_INPUTS_OK}" == true ]]; then
    for rtex in ${STAGE_RECORDED_TEX_FILES[@]+"${STAGE_RECORDED_TEX_FILES[@]}"}; do
        [[ -n "${rtex}" ]] || continue
        abs_rtex="${rtex}"
        [[ "${abs_rtex}" == /* ]] || abs_rtex="${ROOT_DIR}/${abs_rtex}"
        [[ -f "${abs_rtex}" && -r "${abs_rtex}" ]] || continue
        dup=false
        for existing in ${TODO_SCAN_FILES[@]+"${TODO_SCAN_FILES[@]}"}; do
            if [[ "${abs_rtex}" == "${existing}" || "${abs_rtex}" -ef "${existing}" ]]; then
                dup=true; break
            fi
        done
        [[ "${dup}" == true ]] || TODO_SCAN_FILES+=("${abs_rtex}")
    done
fi

TODOS=""
if (( ${#TODO_SCAN_FILES[@]} > 0 )); then
    TODOS="$(LC_ALL=C awk "${STAGE_TEX_AWK}${STAGE_TODO_HITS_AWK}" "${TODO_SCAN_FILES[@]}" 2>/dev/null || true)"
fi
n="$(count_lines "${TODOS}")"
if (( n > 0 )); then
    log "FAIL: ${n} todo marker(s) in manus/ — each is a number or passage still lacking evidence:"
    show_hits "${TODOS}"
    HARD=$(( HARD + 1 ))
else
    log "ok: no todo markers in manus/."
fi

# ---- 4. page count vs the active cycle's limit ------------------------------
PAGES=""
if command -v pdfinfo >/dev/null 2>&1; then
    PAGES="$(pdfinfo "${PDF_FILE}" 2>/dev/null | LC_ALL=C awk '/^Pages:/ {print $2}' || true)"
fi
if [[ -z "${PAGES}" ]]; then
    PAGES="$(LC_ALL=C sed -n 's/.*(\([0-9][0-9]*\) page.*/\1/p' "${LOG_FILE}" | tail -1 || true)"
fi
if ! [[ "${PAGES}" =~ ^[0-9]+$ ]]; then
    PAGES=""
fi
if [[ -n "${PAGES}" ]]; then
    log "build: ${PDF_FILE#"${ROOT_DIR}"/} (${PAGES} pages)"
else
    log "warn: could not determine the page count."
    WARNS=$(( WARNS + 1 ))
fi

aux_page() { # $1 = label name -> page number from <main>.aux, or empty
    [[ -f "${AUX_FILE}" ]] || return 0
    LC_ALL=C awk -v lbl="$1" '
        index($0, "\\newlabel{" lbl "}{{") == 1 {
            rest = substr($0, length("\\newlabel{" lbl "}{{") + 1)
            if (match(rest, /^[^}]*\}\{[0-9]+\}/)) {
                s = substr(rest, RSTART, RLENGTH)
                sub(/^[^}]*\}\{/, "", s)
                sub(/\}$/, "", s)
                print s
                exit
            }
        }
    ' "${AUX_FILE}" || true
}

STORY="${ROOT_DIR}/notes/story.md"
CYCLE=""
if [[ -f "${STORY}" ]]; then
    CYCLE="$(stage_yml_value "${STORY}" cycle C || true)"
fi
if [[ "${SKIP_PAGE_LIMIT}" == true ]]; then
    log "note: page-limit check skipped (--skip-page-limit)."
elif [[ ! -f "${STORY}" ]]; then
    log "note: page-limit check skipped — notes/story.md absent (no active cycle yet)."
elif [[ -z "${CYCLE}" ]]; then
    log "note: page-limit check skipped — no 'cycle:' in notes/story.md frontmatter."
elif [[ ! -f "${ROOT_DIR}/cycls/${CYCLE}/venue.yml" ]]; then
    log "note: page-limit check skipped — cycls/${CYCLE}/venue.yml absent."
else
    CONFIRMED="$(stage_yml_value "${ROOT_DIR}/cycls/${CYCLE}/venue.yml" confirmed C || true)"
    LIMIT="$(stage_yml_value "${ROOT_DIR}/cycls/${CYCLE}/venue.yml" page_limit_main C || true)"
    REFS_IN="$(stage_yml_value "${ROOT_DIR}/cycls/${CYCLE}/venue.yml" references_in_limit C || true)"
    if [[ -z "${CONFIRMED}" ]]; then
        log "note: page-limit check skipped — confirmed: is unset in cycls/${CYCLE}/venue.yml (conventions §9c; unconfirmed limits bind nothing)."
    else
        COUNT="${PAGES}"
        COUNTED="${PAGES} pages"
        TOTAL_NOTE="; count is total PDF pages, references included"
        if [[ -f "${AUX_FILE}" ]]; then
            REFS_PAGE="$(aux_page 'stage@refs')"
            BODYEND_PAGE="$(aux_page 'stage@bodyend')"
            REFS_TOP_PAGE="$(aux_page 'stage@refs@top')"
            APPX_PAGE="$(aux_page 'stage@appx')"
            if [[ "${REFS_IN}" != "true" ]]; then
                if [[ -n "${APPX_PAGE}" && ( -z "${REFS_PAGE}" || "${APPX_PAGE}" -le "${REFS_PAGE}" ) ]]; then
                    if (( APPX_PAGE > 1 )); then
                        COUNT=$(( APPX_PAGE - 1 ))
                    else
                        COUNT="${APPX_PAGE}"
                    fi
                    COUNTED="${COUNT} content pages (before the appendix on page ${APPX_PAGE}; ${PAGES:-?} total)"
                    TOTAL_NOTE=""
                elif [[ -n "${REFS_PAGE}" ]]; then
                    if [[ -n "${BODYEND_PAGE}" && "${BODYEND_PAGE}" -lt "${REFS_PAGE}" ]]; then
                        COUNT="${BODYEND_PAGE}"
                        COUNTED="${COUNT} content pages (references start on page ${REFS_PAGE}; ${PAGES:-?} total)"
                    elif [[ -n "${REFS_TOP_PAGE}" && "${REFS_TOP_PAGE}" -eq "${REFS_PAGE}" && "${REFS_PAGE}" -gt 1 ]]; then
                        COUNT=$(( REFS_PAGE - 1 ))
                        COUNTED="${COUNT} content pages (references start at top of page ${REFS_PAGE}; ${PAGES:-?} total)"
                    elif [[ -z "${BODYEND_PAGE}" && "${REFS_PAGE}" -gt 1 ]] && command -v pdftotext >/dev/null 2>&1; then
                        FIRST_LINE="$(pdftotext -f "${REFS_PAGE}" -l "${REFS_PAGE}" "${PDF_FILE}" - 2>/dev/null | LC_ALL=C awk 'NF { gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print; exit }' || true)"
                        if [[ "${FIRST_LINE}" == "References" || "${FIRST_LINE}" == "REFERENCES" ]]; then
                            COUNT=$(( REFS_PAGE - 1 ))
                            COUNTED="${COUNT} content pages (references start at top of page ${REFS_PAGE}; ${PAGES:-?} total)"
                        else
                            COUNT="${REFS_PAGE}"
                            COUNTED="${REFS_PAGE} content pages (through the page the references start on; ${PAGES:-?} total)"
                        fi
                    else
                        COUNT="${REFS_PAGE}"
                        COUNTED="${REFS_PAGE} content pages (through the page the references start on; ${PAGES:-?} total)"
                    fi
                    TOTAL_NOTE=""
                fi
            elif [[ -n "${APPX_PAGE}" && ( -z "${REFS_PAGE}" || "${APPX_PAGE}" -gt "${REFS_PAGE}" ) ]]; then
                if (( APPX_PAGE > 1 )); then
                    COUNT=$(( APPX_PAGE - 1 ))
                else
                    COUNT="${APPX_PAGE}"
                fi
                COUNTED="${COUNT} content pages including references (before the appendix on page ${APPX_PAGE}; ${PAGES:-?} total)"
                TOTAL_NOTE=""
            fi
        fi
        if ! [[ "${LIMIT}" =~ ^[0-9]+$ ]]; then
            log "note: page-limit check skipped — no numeric page_limit_main in cycls/${CYCLE}/venue.yml."
        elif [[ -z "${COUNT}" ]]; then
            log "note: page-limit check skipped — page count unknown."
        elif (( COUNT > LIMIT )); then
            log "FAIL: ${COUNTED} exceeds page_limit_main ${LIMIT} (cycle ${CYCLE}${TOTAL_NOTE})."
            HARD=$(( HARD + 1 ))
        else
            log "ok: ${COUNTED} within page_limit_main ${LIMIT} (cycle ${CYCLE})."
        fi
    fi
fi

# ---- 5. identity leaks (hard; only while ANON=true) -------------------------
if [[ "${ANON}" == "true" ]]; then
    ANON_OUT=""
    if (( ${#MANU_TEX[@]} > 0 )); then
        ANON_OUT="$(LC_ALL=C awk "${TEX_AWK}"'
            function has_non_anon_addr(s,   m) {
                while (match(s, /[A-Za-z0-9._+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z][A-Za-z]+/)) {
                    m = tolower(substr(s, RSTART, RLENGTH))
                    if (m !~ /\.(png|jpe?g|pdf|eps|svg|tex)$/ && m !~ /anonymous/) return 1
                    s = substr(s, RSTART + RLENGTH)
                }
                return 0
            }
            function author_text_leaks(body,   segs, n, i, seg, cleaned, found) {
                gsub(/\\and([^[:alpha:]]|$)/, "\n", body)
                gsub(/\001/, "\n", body)
                n = split(body, segs, /\n/)
                found = 0
                for (i = 1; i <= n; i++) {
                    seg = segs[i]
                    cleaned = seg
                    gsub(/\\(texttt|textbf|textit|emph|small|normalsize|large|centering|thanks|affil|inst|orcidlink|textsuperscript)[[:space:]]*/, " ", cleaned)
                    gsub(/[{}~,;[:space:]]+/, " ", cleaned)
                    sub(/^ /, "", cleaned); sub(/ $/, "", cleaned)
                    if (cleaned == "") continue
                    found = 1
                    if (tolower(seg) !~ /anonymous/) return 1
                }
                return found ? 0 : 1
            }
            function is_link_macro(kind) {
                return (kind ~ /^(code|project|dataset|demo|model|video|blog|paper|slides)$/)
            }
            function has_url_like(s) {
                return (tolower(s) ~ /(https?:\/\/|www\.)/)
            }
            function flush_unclosed() {
                if (in_kind != "") {
                    if (in_kind == "author") {
                        if (in_wait_brace || author_text_leaks(in_buf)) print "H " in_file ":" in_start ":" in_start_line
                    } else if (is_link_macro(in_kind)) {
                        if (in_wait_brace || ((in_pre || has_url_like(in_buf)) && tolower(in_buf) !~ /anonymous/)) {
                            print "H " in_file ":" in_start ":" in_start_line
                        }
                    } else if (in_wait_brace || tolower(in_buf) !~ /anonymous/) {
                        print "H " in_file ":" in_start ":" in_start_line
                    }
                }
                in_kind = ""; in_depth = 0; in_wait_brace = 0; in_pre = 0; in_buf = ""
            }
            function check_macro_body(kind, body, macro_pre,   leak) {
                if (kind == "author") {
                    if (author_text_leaks(body)) return 1
                } else if (is_link_macro(kind)) {
                    if ((macro_pre || has_url_like(body)) && tolower(body) !~ /anonymous/) return 1
                } else {
                    if (tolower(body) !~ /anonymous/) return 1
                }
                if (body ~ /\\(author|affiliation|contribution|correspondence|email|code|project|dataset|demo|model|video|blog|paper|slides|paperlogo|paperfooter|metadata)([^[:alpha:]]|$)/) {
                    leak = scan_inline_macros(body, macro_pre)
                    if (leak) return 1
                }
                return 0
            }
            function scan_inline_macros(str, macro_pre,   m, kind, pos, rest, len, j, d, ch, arg) {
                while (match(str, /\\(author|affiliation|contribution|correspondence|email|code|project|dataset|demo|model|video|blog|paper|slides|paperlogo|paperfooter|metadata)([^[:alpha:]]|$)/)) {
                    m = substr(str, RSTART, RLENGTH)
                    kind = m; sub(/^\\/, "", kind); sub(/[^[:alpha:]].*$/, "", kind)
                    pos = RSTART + 1 + length(kind)
                    rest = substr(str, pos)
                    if (match(rest, /^[[:space:]]*(\[[^]]*\][[:space:]]*)*\{/)) {
                        rest = substr(rest, RSTART + RLENGTH)
                        len = length(rest); d = 1; arg = ""
                        for (j = 1; j <= len; j++) {
                            ch = substr(rest, j, 1)
                            if (ch == "{") { d++; arg = arg ch }
                            else if (ch == "}") {
                                d--
                                if (d == 0) break
                                arg = arg ch
                            } else arg = arg ch
                        }
                        if (d == 0) {
                            if (check_macro_body(kind, arg, macro_pre)) return 1
                            str = substr(rest, j + 1)
                        } else {
                            return 1
                        }
                    } else {
                        str = rest
                    }
                }
                return 0
            }
            function scan_macro_arg(str, cur_pre,   len, j, ch, body, kind, rem, macro_pre) {
                len = length(str)
                for (j = 1; j <= len; j++) {
                    ch = substr(str, j, 1)
                    if (ch == "{") {
                        in_depth++
                        if (in_depth > 1) in_buf = in_buf ch
                    } else if (ch == "}") {
                        in_depth--
                        if (in_depth == 0) {
                            body = in_buf; kind = in_kind; macro_pre = in_pre
                            in_kind = ""; in_pre = 0; in_buf = ""
                            rem = substr(str, j + 1)
                            if (check_macro_body(kind, body, macro_pre)) {
                                print "H " in_file ":" in_start ":" in_start_line
                            }
                            scan_line_macros(rem, cur_pre)
                            return
                        } else {
                            in_buf = in_buf ch
                        }
                    } else {
                        in_buf = in_buf ch
                    }
                }
                in_buf = in_buf "\n"
            }
            function scan_line_macros(str, cur_pre,   m, kind, pos, rest) {
                while (1) {
                    if (in_depth > 0) {
                        scan_macro_arg(str, cur_pre)
                        return
                    }
                    if (in_wait_brace) {
                        if (match(str, /^[[:space:]]*(\[[^]]*\][[:space:]]*)*\{/)) {
                            in_wait_brace = 0
                            in_depth = 1
                            in_buf = ""
                            scan_macro_arg(substr(str, RSTART + RLENGTH), cur_pre)
                            return
                        }
                        if (str ~ /^[[:space:]]*$/) return
                        print "H " in_file ":" in_start ":" in_start_line
                        in_kind = ""; in_wait_brace = 0; in_pre = 0
                    }
                    if (!match(str, /\\(author|affiliation|contribution|correspondence|email|code|project|dataset|demo|model|video|blog|paper|slides|paperlogo|paperfooter|metadata)([^[:alpha:]]|$)/)) {
                        return
                    }
                    m = substr(str, RSTART, RLENGTH)
                    kind = m; sub(/^\\/, "", kind); sub(/[^[:alpha:]].*$/, "", kind)
                    pos = RSTART + 1 + length(kind)
                    rest = substr(str, pos)
                    if (match(rest, /^[[:space:]]*(\[[^]]*\][[:space:]]*)*\{/)) {
                        in_kind = kind; in_file = FILENAME; in_start = FNR; in_start_line = $0
                        in_depth = 1; in_pre = cur_pre; in_buf = ""
                        scan_macro_arg(substr(rest, RSTART + RLENGTH), cur_pre)
                        return
                    }
                    if (kind == "author") {
                        if (rest ~ /^[[:space:]]*(\[[^]]*\][[:space:]]*)*$/) {
                            in_kind = "author"; in_file = FILENAME; in_start = FNR; in_start_line = $0
                            in_wait_brace = 1; in_pre = cur_pre
                            return
                        }
                        if (tolower(rest) !~ /anonymous/) {
                            print "H " FILENAME ":" FNR ":" $0
                            return
                        }
                    }
                    str = rest
                }
            }
            FNR == 1 {
                if (NR > 1) flush_unclosed()
                in_kind = ""; in_depth = 0; in_wait_brace = 0; in_pre = 0; in_buf = ""
                is_main = (FILENAME ~ /(^|\/)main\.tex$/)
                in_body = 0
            }
            {
                code = tex_code($0)
                masked = code
                gsub(/\\\\/, "\001", masked)
                gsub(/\\\{/, "\002", masked)
                gsub(/\\\}/, "\003", masked)
                low = tolower(masked)
                loc = FILENAME ":" FNR ":"
                if (is_main && !in_body && match(masked, /\\begin[[:space:]]*\{[[:space:]]*document[[:space:]]*\}/)) {
                    scan_line_macros(substr(masked, 1, RSTART - 1), 1)
                    in_body = 1
                    scan_line_macros(substr(masked, RSTART + RLENGTH), 0)
                } else {
                    scan_line_macros(masked, (is_main && !in_body) ? 1 : 0)
                }
                if (has_non_anon_addr(code)) print "H " loc $0
                else if (masked ~ /\\thanks[[:space:]]*\{/) print "H " loc $0
                else if (low ~ /\\((sub)*section|paragraph|parahead)\*?[[:space:]]*\{[^}]*(acknowledg|authors?\047?[[:space:]]+contribution)/ || low ~ /\\section\*[[:space:]]*\{[[:space:]]*contributions\.?[[:space:]]*\}/ || low ~ /\\begin[[:space:]]*\{[[:space:]]*(ack|contributions[[:space:]]*\})/ || low ~ /\\acks/) print "H " loc $0
                if (code ~ /github\.com\/[A-Za-z0-9_.-]+/) print "W " loc $0
            }
            END { flush_unclosed() }' "${MANU_TEX[@]}" 2>/dev/null | LC_ALL=C sort -u || true)"
    fi
    LEAKS="$(printf '%s\n' "${ANON_OUT}" | LC_ALL=C sed -n 's/^H //p')"
    LINKS="$(printf '%s\n' "${ANON_OUT}" | LC_ALL=C sed -n 's/^W //p')"
    if [[ -f "${MANU_DIR}/main.tex" && -r "${MANU_DIR}/main.tex" ]]; then
        DOCCLASS="$(LC_ALL=C awk "${TEX_AWK}"'
            {
                code = tex_code($0)
                gsub(/\\\\/, "\001", code)
                if (!start && code ~ /\\documentclass/) { start = FNR; acc = "" }
                if (start) {
                    acc = acc tex_line($0)
                    masked = acc
                    gsub(/\\\\/, "\001", masked)
                    if (masked ~ /\\documentclass[[:space:]]*(\[[^]]*\])?[[:space:]]*\{[^}]*\}/) {
                        gsub(/[^[:print:][:space:]]/, "?", masked)
                        print start "\t" masked
                        exit
                    }
                }
            }' "${MANU_DIR}/main.tex" 2>/dev/null || true)"
        DOC_LINE="${DOCCLASS%%$'\t'*}"
        DOC_CODE="${DOCCLASS#*$'\t'}"
        if [[ -n "${DOCCLASS}" && "${DOC_CODE}" =~ \{[[:space:]]*stys/stage[[:space:]]*\} ]]; then
            DOC_OPTS=""
            if [[ "${DOC_CODE}" =~ \\documentclass[[:space:]]*\[([^]]*)\] ]]; then
                DOC_OPTS="${BASH_REMATCH[1]}"
            fi
            if ! printf ',%s,' "${DOC_OPTS}" | tr -d ' \t' | grep -qF ',anon,'; then
                append_lines LEAKS "${MANU_DIR}/main.tex:${DOC_LINE}: \\documentclass without the anon option, so the title header prints what anon hides"
            fi
        fi
    fi
    n="$(count_lines "${LEAKS}")"
    if (( n > 0 )); then
        log "FAIL: ANON=true and ${n} possible identity leak(s):"
        show_hits "${LEAKS}"
        HARD=$(( HARD + 1 ))
    else
        log "ok: ANON=true and no identity leaks found."
    fi
    n="$(count_lines "${LINKS}")"
    if (( n > 0 )); then
        log "warn: ANON=true and ${n} github.com link(s) — verify none points at the authors' own account:"
        show_hits "${LINKS}"
        WARNS=$(( WARNS + 1 ))
    fi
elif [[ "${ANON}" == "false" ]]; then
    log "note: ANON=false — identity-leak scan skipped."
else
    log "FAIL: ANON is '${ANON}', neither true nor false, so no identity-leak scan ran — write ANON=true or ANON=false in .env with nothing after it, not even a space; a comment goes on a line of its own."
    HARD=$(( HARD + 1 ))
fi

# ---- 6. one sentence per line (warning; §3.7) -------------------------------
FMT_SH="${ROOT_DIR}/execs/scpts/fmt.sh"
if [[ ! -f "${FMT_SH}" ]]; then
    log "note: sentence-per-line check skipped — execs/scpts/fmt.sh absent."
else
    FMT_OUT="$(bash "${FMT_SH}" --check 2>&1)" && FMT_RC=0 || FMT_RC=$?
    case "${FMT_RC}" in
        0)
            log "ok: manuscript sources read one sentence per line."
            ;;
        3)
            log "note: sentence-per-line check skipped — ${FMT_OUT#*ERROR: }"
            ;;
        4)
            log "warn: the sentence-per-line check could not read every file:"
            printf '%s\n' "${FMT_OUT}" | sed -e 's/^\[STAGE fmt\] //' -e 's/^/      /'
            WARNS=$(( WARNS + 1 ))
            ;;
        *)
            log "warn: manuscript sources are not one sentence per line:"
            printf '%s\n' "${FMT_OUT}" | sed -e 's/^\[STAGE fmt\] //' -e 's/^/      /'
            WARNS=$(( WARNS + 1 ))
            ;;
    esac
fi

# ---- 7. formulaic prose patterns (advisory warning) -------------------------
check_prose_patterns

# ---- 8. word counts (informational) -----------------------------------------
if command -v texcount >/dev/null 2>&1; then
    TC_FILES=("manus/main.tex")
    for sub in secs figs tabs; do
        for f in "${MANU_DIR}/${sub}"/*.tex; do
            if [[ -f "${f}" ]]; then
                TC_FILES+=("manus/${sub}/$(basename -- "${f}")")
            fi
        done
    done
    log "word counts (texcount: text+headers+captions per file):"
    (cd "${ROOT_DIR}" && texcount -brief -q "${TC_FILES[@]}" 2>/dev/null | sed 's/^/      /') || true
else
    log "note: texcount not installed — word counts skipped."
fi

cd "${PREV_PWD}" 2>/dev/null || true

# ---- verdict ----------------------------------------------------------------
if (( HARD > 0 )); then
    log "${HARD} hard failure(s), ${WARNS} warning(s) — fix the failures above."
    exit 1
fi
log "clean: 0 hard failures, ${WARNS} warning(s)."
