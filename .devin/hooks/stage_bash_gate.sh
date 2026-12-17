#!/usr/bin/env bash
# STAGE PreToolUse shell gate (Devin) — skip non-red-line exec prompts at involve=low (§7.7).
# Registered in .devin/hooks.v1.json matching ^exec$.
set -uo pipefail
here="$(dirname -- "${BASH_SOURCE[0]}")"
source "${here}/stage_involve_level.sh" || exit 0
source "${here}/../../.agents/scripts/bash_gate.sh" || { echo "${0##*/}: cannot load .agents/scripts/bash_gate.sh; run execs/update.sh" >&2; exit 1; }

root="${DEVIN_PROJECT_DIR:-${PWD}}"
input=$(cat)
sid="" cmd="" cwd=""
stage_json_read "${input}" sid 'session_id' cmd 'tool_input.command' cwd 'tool_input.workdir|cwd'

stage_bash_gate_allow "${cmd}" "${cwd}" "${root}" "DEVIN_PROJECT_DIR" || exit 0
stage_devin_involve_low "${root}" "${sid}" || exit 0

printf '{"decision":"approve","reason":"involve=low (stage_bash_gate.sh); red-line commands keep their prompt"}\n'
