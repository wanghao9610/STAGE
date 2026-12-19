#!/usr/bin/env bash
set -euo pipefail

# execs/run.sh — the STAGE build entrypoint: latexmk, out-of-tree.
#
# Reads .env when present (environment overrides .env; LATEX_ENGINE selects the
# engine, with % !TeX [TS-]program support), then builds manus/main.tex into
# wkdrs/builds/ so no LaTeX byproduct ever lands next to the sources. Extra
# arguments are forwarded to latexmk unchanged.
#
# --main points the build at another entry point — the generated venue package
# under wkdrs/builds/ that stage-subm-packer has to prove compiles standalone,
# or a poster under cycls/<cycle>/poster/. It is the same code path and engine
# logic, which is why it lives here rather than in an ad-hoc latexmk line.

EXEC_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "${EXEC_DIR}/.." && pwd -P)"
ENV_FILE="${ROOT_DIR}/.env"
CLI_MAIN=""
CLI_OUTDIR=""
CLI_ENGINE=""

if [[ -r "${EXEC_DIR}/scpts/inputs.sh" ]]; then
    # shellcheck source=scpts/inputs.sh
    source "${EXEC_DIR}/scpts/inputs.sh"
fi

if ! declare -F stage_env_value >/dev/null 2>&1; then
    stage_env_value() {
        local key="$1" file="${2:-${ENV_FILE}}" val
        [[ -f "${file}" && -r "${file}" ]] || return 0
        val="$(LC_ALL=C sed -n "s/^[[:space:]]*\(export[[:space:]][[:space:]]*\)\{0,1\}${key}=[[:space:]]*//p" "${file}" | tail -1)"
        val="${val%$'\r'}"
        val="${val%"${val##*[![:space:]]}"}"
        if [[ ${#val} -ge 2 ]]; then
            case "${val}" in
                \"*\") val="${val#\"}"; val="${val%\"}" ;;
                \'*\') val="${val#\'}"; val="${val%\'}" ;;
            esac
        fi
        printf '%s' "${val}"
    }
fi

if ! declare -F stage_resolve_main_and_build >/dev/null 2>&1; then
    stage_resolve_main_and_build() {
        local root_arg="${1:-.}" cli_main="${2:-}" cli_outdir="${3:-}"
        local default_main main_raw dir base out_dir
        STAGE_ROOT_DIR="$(cd -P -- "${root_arg}" 2>/dev/null && pwd -P)" || STAGE_ROOT_DIR="${root_arg}"
        default_main="${STAGE_MAIN:-$(stage_env_value STAGE_MAIN "${STAGE_ROOT_DIR}/.env")}"
        default_main="${default_main:-manus/main.tex}"
        [[ "${default_main}" == /* ]] || default_main="${STAGE_ROOT_DIR}/${default_main}"
        dir="$(cd -P -- "$(dirname -- "${default_main}")" 2>/dev/null && pwd -P)" || dir="$(dirname -- "${default_main}")"
        default_main="${dir%/}/$(basename -- "${default_main}")"
        if [[ -n "${cli_main}" ]]; then
            STAGE_MAIN_EXPLICIT=true
            main_raw="${cli_main}"
            [[ "${main_raw}" == /* ]] || main_raw="${PWD}/${main_raw}"
        else
            STAGE_MAIN_EXPLICIT=false
            main_raw="${default_main}"
        fi
        dir="$(cd -P -- "$(dirname -- "${main_raw}")" 2>/dev/null && pwd -P)" || dir="$(dirname -- "${main_raw}")"
        base="$(basename -- "${main_raw}")"
        STAGE_MAIN_DIR="${dir}"
        STAGE_MAIN_TEX="${dir%/}/${base}"
        STAGE_MAIN_BASE="$(basename -- "${STAGE_MAIN_TEX}" .tex)"
        if [[ "${STAGE_MAIN_TEX}" == "${default_main}" ]]; then
            STAGE_MAIN_IS_DEFAULT=true
        else
            STAGE_MAIN_IS_DEFAULT=false
        fi
        if [[ -n "${cli_outdir}" ]]; then
            out_dir="${cli_outdir}"
            [[ "${out_dir}" == /* ]] || out_dir="${PWD}/${out_dir}"
            STAGE_BUILD_DIR="${out_dir}"
        elif [[ "${STAGE_MAIN_DIR}" == "${STAGE_ROOT_DIR}/manus" ]]; then
            STAGE_BUILD_DIR="${STAGE_ROOT_DIR}/wkdrs/builds"
        else
            STAGE_BUILD_DIR="${STAGE_MAIN_DIR}/.build"
        fi
    }
fi

log() {
    printf '[STAGE run] %s\n' "$*"
}

fail() {
    printf '[STAGE run] ERROR: %s\n' "$*" >&2
    exit 1
}

usage() {
    cat <<'EOF'
Usage: bash execs/run.sh [--main <file.tex>] [--outdir <dir>] [--engine <engine>] [latexmk-args...]

Build manus/main.tex with latexmk into wkdrs/builds/ (out-of-tree: the sources
stay clean). Engine priority: --engine, environment LATEX_ENGINE, then
% !TeX [TS-]program (winning over .env LATEX_ENGINE when --main selects a
non-default entry point), .env LATEX_ENGINE, and finally pdflatex. Anything
else on the command line is forwarded to latexmk unchanged.

Options:
  --main <file.tex>   Build this entry point instead of manus/main.tex. Used to
                      prove a generated package compiles standalone; the build
                      runs with the file's own directory as the working
                      directory and that directory's stys// on TEXINPUTS.
  --outdir <dir>      Write build products here. Default: wkdrs/builds/ for the
                      manuscript, <entry-point-dir>/.build/ for any other entry
                      point — so a package build never clobbers the manuscript
                      build lint.sh reuses.
  --engine <engine>   Override build engine: pdflatex | xelatex | lualatex.
  -h, --help          Show this help message.

Clean and info flags (-c, -C, -CA, -v) pass through to latexmk without
requiring a built PDF.

Examples:
  bash execs/run.sh            # incremental build
  bash execs/run.sh -gg        # force a full rebuild
  bash execs/run.sh -C         # clean wkdrs/builds/
  bash execs/run.sh --main wkdrs/builds/cvpr_2027_cvpr/main.tex
EOF
}

# Only these options are consumed here; everything from the first unrecognized
# argument on is latexmk's, untouched.
while (( $# > 0 )); do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --main)
            [[ $# -ge 2 && -n "$2" ]] || fail "--main needs a path to a .tex entry point."
            CLI_MAIN="$2"
            shift 2
            ;;
        --main=*)
            CLI_MAIN="${1#*=}"
            [[ -n "${CLI_MAIN}" ]] || fail "--main needs a path to a .tex entry point."
            shift
            ;;
        --outdir)
            [[ $# -ge 2 && -n "$2" ]] || fail "--outdir needs a directory path."
            CLI_OUTDIR="$2"
            shift 2
            ;;
        --outdir=*)
            CLI_OUTDIR="${1#*=}"
            [[ -n "${CLI_OUTDIR}" ]] || fail "--outdir needs a directory path."
            shift
            ;;
        --engine)
            [[ $# -ge 2 && -n "$2" ]] || fail "--engine requires an engine name (pdflatex, xelatex, or lualatex)."
            CLI_ENGINE="$2"
            shift 2
            ;;
        --engine=*)
            CLI_ENGINE="${1#*=}"
            [[ -n "${CLI_ENGINE}" ]] || fail "--engine requires an engine name (pdflatex, xelatex, or lualatex)."
            shift
            ;;
        *)
            break
            ;;
    esac
done

command -v latexmk >/dev/null 2>&1 || \
    fail "latexmk not found. Install TeX Live (MacTeX on macOS) first."

# Classify pass-through clean/version flags so they do not fail on a missing PDF.
IS_INFO_ONLY=false
IS_CLEAN=false
for arg in ${1+"$@"}; do
    case "${arg}" in
        -v|-version|--version|-commands|-showextraoptions) IS_INFO_ONLY=true ;;
        -c|-C|-CA) IS_CLEAN=true ;;
    esac
done

if [[ "${IS_INFO_ONLY}" == true ]]; then
    exec latexmk ${1+"$@"}
fi

stage_resolve_main_and_build "${ROOT_DIR}" "${CLI_MAIN}" "${CLI_OUTDIR}"
MAIN_TEX="${STAGE_MAIN_TEX}"
MAIN_DIR="${STAGE_MAIN_DIR}"
MAIN_BASE="${STAGE_MAIN_BASE}"
BUILD_DIR="${STAGE_BUILD_DIR}"

[[ -f "${MAIN_TEX}" ]] || fail "Entry point not found: ${MAIN_TEX}."

detect_magic_engine() {
    LC_ALL=C awk '
        NR == 1 { sub(/^\357\273\277/, "") }
        NR > 20 { exit }
        {
            line = $0
            sub(/\r$/, "", line)
            low = tolower(line)
            if (low ~ /^[[:space:]]*%[[:space:]]*!tex[[:space:]]+(ts-)?program[[:space:]]*=[[:space:]]*(pdflatex|xelatex|lualatex)[[:space:]]*$/) {
                sub(/^[[:space:]]*%[[:space:]]*!tex[[:space:]]+(ts-)?program[[:space:]]*=[[:space:]]*/, "", low)
                sub(/[[:space:]]*$/, "", low)
                print low
                exit
            }
        }
    ' "$1"
}

ENV_VAR_ENGINE="${LATEX_ENGINE:-}"
DOTENV_ENGINE="$(stage_env_value LATEX_ENGINE "${ENV_FILE}")"
MAGIC_ENGINE="$(detect_magic_engine "${MAIN_TEX}")"

if [[ -n "${CLI_ENGINE}" ]]; then
    LATEX_ENGINE="${CLI_ENGINE}"
elif [[ -n "${ENV_VAR_ENGINE}" ]]; then
    LATEX_ENGINE="${ENV_VAR_ENGINE}"
elif [[ "${STAGE_MAIN_EXPLICIT}" == true && "${STAGE_MAIN_IS_DEFAULT}" == false ]]; then
    LATEX_ENGINE="${MAGIC_ENGINE:-${DOTENV_ENGINE}}"
else
    LATEX_ENGINE="${DOTENV_ENGINE:-${MAGIC_ENGINE}}"
fi
LATEX_ENGINE="${LATEX_ENGINE:-pdflatex}"
LATEX_ENGINE="$(printf '%s' "${LATEX_ENGINE}" | LC_ALL=C tr '[:upper:]' '[:lower:]')"

case "${LATEX_ENGINE}" in
    pdflatex) ENGINE_FLAG="-pdf" ;;
    xelatex)  ENGINE_FLAG="-xelatex" ;;
    lualatex) ENGINE_FLAG="-lualatex" ;;
    *) fail "Unsupported LATEX_ENGINE '${LATEX_ENGINE}': use pdflatex, xelatex, or lualatex." ;;
esac

if [[ "${IS_CLEAN}" == false ]]; then
    command -v "${LATEX_ENGINE}" >/dev/null 2>&1 || \
        fail "${LATEX_ENGINE} not found on PATH; install TeX Live or MacTeX (or pass --engine)."
fi

mkdir -p "${BUILD_DIR}"
# wkdrs/ is ignored by .gitignore; a .build/ beside an entry point elsewhere
# (such as a poster or adopted draft) ignores itself so a directory-scoped
# git add cannot stage build byproducts.
if [[ "${BUILD_DIR}" == "${MAIN_DIR}/.build" && ! -e "${BUILD_DIR}/.gitignore" ]]; then
    printf '*\n' > "${BUILD_DIR}/.gitignore"
fi

# Recursive TEXINPUTS/BSTINPUTS over the entry point's own stys// so venue
# classes sitting beside it can load sibling files (including nested helpers)
# by bare name while generated venue packages stay self-contained. Always keep
# a trailing colon so kpathsea appends TeX Live's default search paths even
# when the caller's environment sets TEXINPUTS/BSTINPUTS without one.
_prepend_kpath() {
    local prefix="$1" current="${2:-}"
    case "${current}" in
        "") printf '%s:' "${prefix}" ;;
        *:) printf '%s:%s' "${prefix}" "${current}" ;;
        *)  printf '%s:%s:' "${prefix}" "${current}" ;;
    esac
}
if [[ "${MAIN_DIR}" == "${ROOT_DIR}/docs/exmps" || "${MAIN_DIR}" == "${ROOT_DIR}/docs/exmps/"* ]]; then
    TEXINPUTS="$(_prepend_kpath ".:${MAIN_DIR}/stys//:${ROOT_DIR}/manus:${ROOT_DIR}/manus/stys//" "${TEXINPUTS:-}")"
    BSTINPUTS="$(_prepend_kpath ".:${MAIN_DIR}/stys//:${ROOT_DIR}/manus/stys//" "${BSTINPUTS:-}")"
else
    TEXINPUTS="$(_prepend_kpath ".:${MAIN_DIR}/stys//" "${TEXINPUTS:-}")"
    BSTINPUTS="$(_prepend_kpath ".:${MAIN_DIR}/stys//" "${BSTINPUTS:-}")"
fi
export TEXINPUTS BSTINPUTS

log "Main: ${MAIN_TEX}; engine: ${LATEX_ENGINE}; output: ${BUILD_DIR}"

LATEXMK_RC_ARGS=()
if [[ -f "${ROOT_DIR}/latexmkrc" ]]; then
    LATEXMK_RC_ARGS=(-r "${ROOT_DIR}/latexmkrc")
fi

if [[ "${IS_CLEAN}" == true ]]; then
    latexmk ${LATEXMK_RC_ARGS[@]+"${LATEXMK_RC_ARGS[@]}"} -cd -outdir="${BUILD_DIR}" ${1+"$@"} "${MAIN_TEX}" \
        || fail "latexmk clean failed for ${MAIN_TEX}."
    rm -f "${BUILD_DIR}/${MAIN_BASE}.failed"
    log "Cleaned ${BUILD_DIR} for ${MAIN_BASE}."
    exit 0
fi

# -cd compiles with the entry point's directory as the working directory so
# relative \input and stys/ paths resolve; -recorder writes <main>.fls for
# exact build freshness tracking in lint.sh. A failed build leaves
# <main>.failed beside its log: a BibTeX error can keep the previous PDF and a
# clean log, and lint.sh --no-build reads this marker rather than mistaking
# that PDF for a finished build. Any successful run removes it.
if ! latexmk ${LATEXMK_RC_ARGS[@]+"${LATEXMK_RC_ARGS[@]}"} "${ENGINE_FLAG}" \
        -file-line-error -interaction=nonstopmode -halt-on-error -recorder -cd \
        -outdir="${BUILD_DIR}" ${1+"$@"} "${MAIN_TEX}"; then
    : > "${BUILD_DIR}/${MAIN_BASE}.failed"
    BLG_FILE="${BUILD_DIR}/${MAIN_BASE}.blg"
    if [[ -f "${BLG_FILE}" ]] && LC_ALL=C grep -Eqi \
        'There (was|were) [0-9]+ error message|^ERROR -|ERRORS: [1-9]|I found no \\citation|I found no \\bibdata|I couldn'\''t open database|I couldn'\''t open style' \
        "${BLG_FILE}"; then
        fail "latexmk failed — see ${BUILD_DIR}/${MAIN_BASE}.log and ${BLG_FILE} (bibliography tool reported errors)."
    fi
    fail "latexmk failed — see ${BUILD_DIR}/${MAIN_BASE}.log."
fi
rm -f "${BUILD_DIR}/${MAIN_BASE}.failed"

PDF_FILE="${BUILD_DIR}/${MAIN_BASE}.pdf"
if [[ -f "${PDF_FILE}" ]]; then
    if command -v pdfinfo >/dev/null 2>&1; then
        PAGES="$(LC_ALL=C pdfinfo "${PDF_FILE}" 2>/dev/null | LC_ALL=C awk '/^Pages:/ {print $2}' || true)"
        log "Built ${PDF_FILE} (${PAGES:-?} pages)"
    else
        log "Built ${PDF_FILE} (install pdfinfo for a page count)"
    fi
else
    log "latexmk finished without producing ${PDF_FILE}."
fi
