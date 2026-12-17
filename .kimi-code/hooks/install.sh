#!/usr/bin/env bash
# Register STAGE's Kimi hooks in Kimi's GLOBAL config; running it again changes nothing.
#
# Three hooks: model_id provenance, the project-memory index injected from
# .stage/memory/, and the commit guard that declines the git commands the writing
# workflow conventions §1 forbid. The first two inject context on
# UserPromptSubmit; the guard decides instead, so it registers on PreToolUse
# matching Bash.
#
# Kimi has no project-level hook config, so the [[hooks]] entries must live in
# the global config at $KIMI_CODE_HOME/config.toml (default ~/.kimi-code/config.toml).
# This is one-time-per-machine setup: because the command paths are relative and
# Kimi runs hooks from the project root, those entries then cover every STAGE
# paper repository with no per-project editing.
#
# Safe to re-run: each hook is registered only when no active `command =` line
# already references it outside comments, so a machine set up before the commit
# guard existed gains just that one. It writes a timestamped backup before
# modifying the config and appends new [[hooks]] table arrays (valid TOML)
# rather than rewriting anything.
set -euo pipefail

cfg="${KIMI_CODE_HOME:-$HOME/.kimi-code}/config.toml"
# script | label | event | matcher | timeout (empty matcher = every occurrence)
hooks=("stage_model_id.sh|STAGE model_id provenance hook|UserPromptSubmit||10"
       "stage_memory.sh|STAGE project-memory hook|UserPromptSubmit||10"
       "stage_commit_guard.sh|STAGE commit guard|PreToolUse|Bash|60")

# Make sure this repo's hook scripts are executable.
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
for row in "${hooks[@]}"; do
  script="${row%%|*}"
  [ -f "$here/${script}" ] && chmod +x "$here/${script}" 2>/dev/null || true
done

mkdir -p "$(dirname "$cfg")"
[ -f "$cfg" ] || : > "$cfg"

has_active_line() { # $1 = file, $2 = literal substring on an active command= line outside comments
  LC_ALL=C awk -v needle="$2" '
    {
      sub(/\r$/, "")
      if ($0 ~ /^[[:space:]]*#/) next
      line = $0; out = ""; q = ""
      for (i = 1; i <= length(line); i++) {
        c = substr(line, i, 1)
        if (q == "") {
          if (c == "#") break
          if (c == "\"" || c == "\047") q = c
        } else if (q == "\"") {
          if (c == "\\" && i < length(line)) { out = out c substr(line, ++i, 1); continue }
          if (c == "\"") q = ""
        } else if (q == "\047") {
          if (c == "\047") q = ""
        }
        out = out c
      }
      if (out ~ /^[[:space:]]*command[[:space:]]*=/ && index(out, needle) > 0) { found = 1; exit }
    }
    END { exit !found }
  ' "$1"
}

backed_up=false
bak=""
added=0
for row in "${hooks[@]}"; do
  IFS='|' read -r script label event matcher timeout <<< "$row"

  if has_active_line "$cfg" "${script}" 2>/dev/null; then
    echo "${label} already registered in $cfg — skipped."
    continue
  fi

  if [ "$backed_up" = false ]; then
    bak="$(mktemp "${cfg}.stage-bak-$(date '+%Y%m%d-%H%M%S')-XXXXXX")"
    cp -p "$cfg" "$bak"
    backed_up=true
  fi

  {
    printf '\n# --- %s (added by .kimi-code/hooks/install.sh) ---\n' "${label}"
    printf '[[hooks]]\n'
    printf 'event = "%s"\n' "${event}"
    if [ -n "${matcher}" ]; then printf 'matcher = "%s"\n' "${matcher}"; fi
    printf 'command = ".kimi-code/hooks/%s"\n' "${script}"
    printf 'timeout = %s\n' "${timeout}"
  } >> "$cfg"

  echo "Registered ${label} in $cfg"
  added=$(( added + 1 ))
done

if (( added == 0 )); then
  echo "Nothing to do — all three STAGE hooks were already registered."
  exit 0
fi

echo "  backup written to ${bak}"
echo "  they now run in every STAGE paper repository — no per-project setup needed."
