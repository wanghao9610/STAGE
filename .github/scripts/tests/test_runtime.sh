#!/usr/bin/env bash
# Pure-Bash/Perl runtime regression suite for STAGE (zero Python, zero jq).
# Enforces a fake python/python3/jq PATH trap so no tested script or helper can
# accidentally invoke Python or jq.
#
# Usage:
#   bash .github/scripts/tests/test_runtime.sh [SuiteName ...]
#   bash .github/scripts/tests/test_runtime.sh BuildTests
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
TRAP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/stage-runtime-trap.XXXXXX")"
cleanup() {
    rm -rf -- "${TRAP_DIR}"
}
trap cleanup EXIT INT TERM

for cmd in python python3 jq; do
    cat > "${TRAP_DIR}/${cmd}" <<EOF
#!/bin/sh
printf 'TRAP: forbidden %s invoked during zero-Python runtime tests\n' '${cmd}' >&2
exit 99
EOF
    chmod 0755 "${TRAP_DIR}/${cmd}"
done

export PATH="${TRAP_DIR}:${PATH}"
perl "${SCRIPT_DIR}/test_runtime.pl" "$@"
