#!/usr/bin/env bash
# Resolve the involve level for Devin's permission gates (§7.7).
# Sourced by stage_involve_gate.sh, stage_bash_gate.sh, and stage_involve_record.sh.
_stage_dil_here="$(dirname -- "${BASH_SOURCE[0]}")"
source "${_stage_dil_here}/../../.agents/scripts/involve.sh" || { echo "${0##*/}: cannot load .agents/scripts/involve.sh; run execs/update.sh" >&2; exit 1; }

stage_devin_prompt_token() { stage_involve_prompt_token "$1"; }
stage_devin_env_low() { [ "$(stage_involve_env_level "$1")" = "low" ]; }
