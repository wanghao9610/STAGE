#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/../../.agents/scripts/json.sh" || { echo "${0##*/}: cannot load .agents/scripts/json.sh; run execs/update.sh" >&2; exit 1; }
# STAGE UserPromptSubmit hook (Kimi Code) — inject the session's model id into
# context once per session so skills record a real model_id instead of
# "unrecorded".
#
# Why UserPromptSubmit and not SessionStart: in Kimi, SessionStart is
# observation-only (fire-and-forget) and cannot inject context, and its payload
# carries no model id. UserPromptSubmit is the only context-injecting event —
# on exit 0 its stdout is appended to context. We fire once per session by
# keying a marker file on the payload's session_id, so it does not repeat every
# turn.
#
# Kimi does not expose the active model to hooks, so we read `default_model`
# from config.toml — the CONFIGURED default, which can differ from the active
# model if it was overridden with `kimi -m` or `/model`. Self-reported per
# writing-workflow-conventions §8, so a mid-session switch can leave a stale
# value.
#
# Registration: Kimi does not auto-load project config, so this hook cannot be
# committed live the way the other harnesses' are. Add the [[hooks]] block from
# .kimi-code/hooks.example.toml to your global config at
# $KIMI_CODE_HOME/config.toml (default ~/.kimi-code/config.toml) to enable it.
# It registers a relative command path, which resolves per-project because Kimi
# runs hooks with the working directory set to the project root.

input=$(cat)

sid=$(printf '%s' "$input" | stage_json_field session_id 2>/dev/null)

# Dedup only when we actually have a session id. Without one, every session
# would share a single marker: the first would create it and every later one
# would exit silently, which is indistinguishable from healthy dedup and leaves
# provenance permanently "unrecorded". Injecting once per turn is noisier than
# intended but always correct, so that is the safer failure.
if [ -n "${sid}" ]; then
  sid_safe="${sid//[^A-Za-z0-9._-]/_}"
  marker="${TMPDIR:-/tmp}/stage_kimi_model_id_${sid_safe}"
  # Already injected for this session → stay silent (exit 0, no stdout).
  [ -e "$marker" ] && exit 0
  : > "$marker" 2>/dev/null || true
fi

# --- configured default model from config.toml (global; Kimi has no per-project config) ---
# Read only top-level non-empty default_model before the first [table] section.
model=""
cfg="${KIMI_CODE_HOME:-$HOME/.kimi-code}/config.toml"
if [ -f "$cfg" ]; then
  model=$(LC_ALL=C awk '
    { sub(/\r$/, "") }
    /^[[:space:]]*\[/ { exit }
    /^[[:space:]]*default_model[[:space:]]*=/ {
      val = $0
      sub(/^[^=]*=[[:space:]]*/, "", val)
      if (substr(val, 1, 1) == "\"") {
        val = substr(val, 2)
        i = index(val, "\"")
        if (i > 0) val = substr(val, 1, i - 1)
        else val = ""
      } else if (substr(val, 1, 1) == "\047") {
        val = substr(val, 2)
        i = index(val, "\047")
        if (i > 0) val = substr(val, 1, i - 1)
        else val = ""
      } else {
        sub(/[[:space:]]*#.*$/, "", val)
        sub(/[[:space:]]+$/, "", val)
      }
      if (val != "") { print val; exit }
    }
  ' "$cfg")
fi

if [ -n "${model:-}" ]; then
  ctx="STAGE provenance: this Kimi session has configured default model ${model} (from config.toml; the active model may differ if it was overridden with kimi -m or /model, which this hook cannot see). When a STAGE skill records a model_id or a model_trail entry (writing-workflow-conventions section 8), record ${model} verbatim, the configured value; do not infer another id from behavior, and do not write 'unrecorded'."
else
  ctx="STAGE provenance: no Kimi default model could be read from config.toml. When a STAGE skill records a model_id or a model_trail entry (writing-workflow-conventions section 8), write 'unrecorded'; do not guess or infer an id from behavior."
fi

printf '%s\n' "$ctx"
exit 0
