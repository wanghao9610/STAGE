#!/usr/bin/env bash
# STAGE UserPromptSubmit hook (Devin) — record the typed STAGE command's involve= token per session (§7.7).
set -uo pipefail
here="$(dirname -- "${BASH_SOURCE[0]}")"
source "${here}/stage_involve_level.sh" || exit 0

input=$(cat)
prompt="" sid=""
stage_json_read "${input}" prompt 'prompt' sid 'session_id'

token="$(stage_devin_prompt_token "${prompt}")" || exit 0
state="$(stage_devin_state_file "${sid}")" || exit 0
stage_state_write_line "${state}" "${token}" || true
exit 0
