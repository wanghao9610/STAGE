#!/usr/bin/env bash
# STAGE PreToolUse edit gate (Devin) — skip file-edit prompts at involve=low (§7.7).
# Registered in .devin/hooks.v1.json matching ^(edit|write|notebook_edit)$.
set -uo pipefail
here="$(dirname -- "${BASH_SOURCE[0]}")"
source "${here}/stage_involve_level.sh" || exit 0

stage_involve_init_root "${DEVIN_PROJECT_DIR:-${PWD}}"
input=$(cat)
sid="" path=""
stage_json_read "${input}" sid 'session_id' path 'tool_input.file_path|tool_input.notebook_path'

stage_involve_path_ok "${path}" || exit 0
stage_devin_involve_low "${STAGE_ROOT}" "${sid}" || exit 0

printf '{"decision":"approve","reason":"involve=low"}\n'
