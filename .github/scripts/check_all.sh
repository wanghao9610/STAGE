#!/usr/bin/env bash
# Single contributor entrypoint for STAGE upstream verification.
#
# Runs the independent offline verification suites in parallel under fake
# jq/python/python3 PATH traps and reports per-suite status and wall time.
#
#   bash .github/scripts/check_all.sh              full parallel offline suite
#   bash .github/scripts/check_all.sh --fast       quick loop: port, consistency, node tests,
#                                                  port-helpers, lint
#   bash .github/scripts/check_all.sh --shell-only offline shell suites under .github/scripts/tests/
#   bash .github/scripts/check_all.sh --help       show this usage summary
#
# Set JOBS=N (default 6) to cap concurrency. TeX Live build checks run via:
#   bash .github/scripts/tests/test_runtime.sh BuildTests
#   bash .github/scripts/tests/test_runtime.sh FmtTests
#
# Exits 0 when every selected suite passes, 1 if any fails, 2 on bad arguments.
set -uo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
cd "${ROOT_DIR}" || exit 1

FAST=false
SHELL_ONLY=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --fast)       FAST=true ;;
        --shell-only) SHELL_ONLY=true ;;
        --help|-h)
            sed -n '2,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            printf 'Unknown option: %s (try --help)\n' "$1" >&2
            exit 2
            ;;
    esac
    shift
done

if [[ "${FAST}" == true && "${SHELL_ONLY}" == true ]]; then
    printf 'Cannot combine --fast and --shell-only\n' >&2
    exit 2
fi

JOBS="${JOBS:-6}"
[[ "${JOBS}" =~ ^[1-9][0-9]*$ ]] || {
    printf 'Invalid JOBS value: %s\n' "${JOBS}" >&2
    exit 2
}

for tool in bash awk git perl; do
    command -v "${tool}" >/dev/null 2>&1 || {
        printf 'Required tool missing: %s\n' "${tool}" >&2
        exit 1
    }
done

if [[ "${SHELL_ONLY}" == false ]]; then
    command -v node >/dev/null 2>&1 || {
        printf 'Required tool missing: node (Node.js 24+ is needed for *.test.mjs)\n' >&2
        exit 1
    }
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/stage-check-all.XXXXXX")"
trap 'rm -rf -- "${TMP_DIR}"' EXIT

# Fail if any offline suite or helper tries to invoke removed/forbidden dependencies.
TRAP_DIR="${TMP_DIR}/trap-bin"
mkdir -p "${TRAP_DIR}"
export STAGE_JQ_PROBE_LOG="${TMP_DIR}/jq.invoked"
export STAGE_PYTHON_PROBE_LOG="${TMP_DIR}/python.invoked"
cat > "${TRAP_DIR}/jq" <<'BLOCK'
#!/bin/sh
printf '%s\n' "$*" >> "${STAGE_JQ_PROBE_LOG}"
exit 97
BLOCK
chmod +x "${TRAP_DIR}/jq"
for py in python python3; do
    cat > "${TRAP_DIR}/${py}" <<'BLOCK'
#!/bin/sh
printf '%s\n' "$0 $*" >> "${STAGE_PYTHON_PROBE_LOG}"
exit 97
BLOCK
    chmod +x "${TRAP_DIR}/${py}"
done
export PATH="${TRAP_DIR}:${PATH}"

now_ms() {
    perl -MTime::HiRes=time -e 'printf "%d\n", int(time() * 1000)'
}

NAMES=()
CMDS=()

add_suite() { # $1 = short name, $2 = command string
    NAMES+=("$1")
    CMDS+=("$2")
}

if [[ "${SHELL_ONLY}" == false ]]; then
    add_suite "port"        "bash .github/scripts/port.sh --check"
    add_suite "consistency" "bash .github/scripts/check_consistency.sh"
    add_suite "node-tests"  "node --test .github/scripts/tests/*.test.mjs"
fi

if [[ "${FAST}" == true ]]; then
    add_suite "port-helpers" "bash .github/scripts/tests/test_port_helpers.sh"
    add_suite "lint"         "bash .github/scripts/tests/test_lint.sh"
else
    shell_count=0
    for suite in .github/scripts/tests/test_*.sh; do
        [[ -f "${suite}" ]] || continue
        base="${suite##*/}"
        label="${base#test_}"
        label="${label%.sh}"
        label="${label//_/-}"
        add_suite "${label}" "bash ${suite}"
        shell_count=$(( shell_count + 1 ))
    done
    (( shell_count > 0 )) || {
        printf 'No offline shell suites found under .github/scripts/tests/\n' >&2
        exit 1
    }
fi

active=()
reap_one() {
    local remaining p
    while true; do
        remaining=()
        for p in "${active[@]}"; do
            if kill -0 "${p}" 2>/dev/null; then
                remaining+=("${p}")
            else
                wait "${p}" 2>/dev/null || true
            fi
        done
        active=(${remaining[@]+"${remaining[@]}"})
        (( ${#active[@]} < JOBS )) && return 0
        sleep 0.05
    done
}

total_start="$(now_ms)"
i=0
while (( i < ${#NAMES[@]} )); do
    (( ${#active[@]} < JOBS )) || reap_one
    name="${NAMES[$i]}"
    cmd="${CMDS[$i]}"
    (
        t0="$(now_ms)"
        rc=0
        bash -c "${cmd}" > "${TMP_DIR}/${name}.log" 2>&1 || rc=$?
        t1="$(now_ms)"
        printf '%d\n%d\n' "${rc}" "$(( t1 - t0 ))" > "${TMP_DIR}/${name}.meta"
    ) &
    active+=("$!")
    i=$(( i + 1 ))
done
wait
total_ms="$(( $(now_ms) - total_start ))"

printf '%-16s %-6s %8s\n' "SUITE" "STATUS" "TIME"
printf '%s\n' "----------------------------------"
failed=0
i=0
while (( i < ${#NAMES[@]} )); do
    name="${NAMES[$i]}"
    rc="$(sed -n '1p' "${TMP_DIR}/${name}.meta" 2>/dev/null || echo 1)"
    ms="$(sed -n '2p' "${TMP_DIR}/${name}.meta" 2>/dev/null || echo 0)"
    secs="$(awk -v m="${ms}" 'BEGIN { printf "%.2fs", m / 1000.0 }')"
    if [[ "${rc}" == "0" ]]; then
        printf '%-16s %-6s %8s\n' "${name}" "PASS" "${secs}"
    else
        printf '%-16s %-6s %8s\n' "${name}" "FAIL" "${secs}"
        failed=$(( failed + 1 ))
    fi
    i=$(( i + 1 ))
done
printf '%s\n' "----------------------------------"
total_secs="$(awk -v m="${total_ms}" 'BEGIN { printf "%.2fs", m / 1000.0 }')"
printf 'Total wall time: %s (%d/%d passed)\n' "${total_secs}" "$(( ${#NAMES[@]} - failed ))" "${#NAMES[@]}"

trap_failed=0
if [[ -e "${STAGE_JQ_PROBE_LOG}" ]]; then
    printf '\n=== FAIL: unexpected jq invocation ===\n' >&2
    cat "${STAGE_JQ_PROBE_LOG}" >&2
    trap_failed=1
fi
if [[ -e "${STAGE_PYTHON_PROBE_LOG}" ]]; then
    printf '\n=== FAIL: unexpected python/python3 invocation ===\n' >&2
    cat "${STAGE_PYTHON_PROBE_LOG}" >&2
    trap_failed=1
fi

if (( failed > 0 )); then
    i=0
    while (( i < ${#NAMES[@]} )); do
        name="${NAMES[$i]}"
        rc="$(sed -n '1p' "${TMP_DIR}/${name}.meta" 2>/dev/null || echo 1)"
        if [[ "${rc}" != "0" ]]; then
            printf '\n=== FAIL: %s (exit %s) ===\n' "${name}" "${rc}" >&2
            cat "${TMP_DIR}/${name}.log" >&2
        fi
        i=$(( i + 1 ))
    done
    exit 1
fi
(( trap_failed == 0 )) || exit 1
exit 0
