#!/usr/bin/env bash
# Offline regressions for port.sh / port.pl: helper links, two-stage Markdown
# porting, frontmatter sync/preservation, symlink promotion/demotion, and --regen.
set -euo pipefail
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
fixture="$(mktemp -d)"
trap 'rm -rf -- "$fixture"' EXIT
trees=(claude cursor dsh kimi-code pi qwen)
mkdir -p "$fixture/.github/scripts/port" "$fixture/.agents/skills/example/scripts"
for tree in "${trees[@]}"; do printf 'sentinel\tchanged\n' > "$fixture/.github/scripts/port/$tree.rules"; done
printf '#!/bin/bash\nprintf sentinel\n' > "$fixture/.agents/skills/example/scripts/check.sh"
chmod +x "$fixture/.agents/skills/example/scripts/check.sh"
port() { PORT_ROOT="$fixture" perl "$ROOT_DIR/.github/scripts/port/port.pl" "$@" > "$fixture/result"; }

# 1. Shell helpers are generated as exact relative links and repaired when drifted.
if port check "${trees[@]}"; then echo 'missing helper passed check' >&2; exit 1; fi
port write "${trees[@]}"
for tree in "${trees[@]}"; do
    target="$fixture/.$tree/skills/example/scripts/check.sh"
    [[ -L $target && -x $target ]]
    cmp -s "$target" "$fixture/.agents/skills/example/scripts/check.sh"
done
port check "${trees[@]}"
target="$fixture/.claude/skills/example/scripts/check.sh"
rm "$target"
printf 'wrong\n' > "$target"
if port check "${trees[@]}"; then echo 'drifted helper passed check' >&2; exit 1; fi
port write "${trees[@]}"
port check "${trees[@]}"

# 2. --tree argument validation in port.sh.
rc=0
missing_tree_err="$(bash "$ROOT_DIR/.github/scripts/port.sh" --tree 2>&1)" || rc=$?
[[ $rc -eq 2 && $missing_tree_err == *'--tree requires a tree name'* ]] || {
    echo "unexpected --tree error (rc=$rc): $missing_tree_err" >&2
    exit 1
}

# 3. Two-stage Markdown porting, frontmatter sync/preservation, symlink promotion/demotion, --regen.
mdfix="$fixture/md"
mkdir -p "$mdfix/.github/scripts/port" \
    "$mdfix/.agents/skills/stage-demo/references" \
    "$mdfix/docs/mds/stage-workflow"

# Stage-1 (claude) maps NEUTRAL_TOOL -> `Agent`, Stage-2 maps `Agent` per harness.
printf 'NEUTRAL_TOOL\t`Agent`\n' > "$mdfix/.github/scripts/port/claude.rules"
printf '`Agent`\t`Task`\n' > "$mdfix/.github/scripts/port/cursor.rules"
printf '`Agent`\t`subagent`\n' > "$mdfix/.github/scripts/port/dsh.rules"
printf '`Agent`\t`Agent`\n' > "$mdfix/.github/scripts/port/kimi-code.rules"
printf '`Agent`\t`stage_subagent`\n' > "$mdfix/.github/scripts/port/pi.rules"
printf '`Agent`\t`agent`\n' > "$mdfix/.github/scripts/port/qwen.rules"

cat > "$mdfix/.github/scripts/port/port.conf" <<'EOF'
prefix = stage
conventions = docs/mds/stage-workflow/writing-workflow-conventions.md
conventions_roster_section = 11
EOF

cat > "$mdfix/docs/mds/stage-workflow/writing-workflow-conventions.md" <<'EOF'
# Conventions

## 11. The skill roster

| Skill | Role |
| --- | --- |
| `stage-demo` † | demo slash-only skill |
EOF

cat > "$mdfix/.agents/skills/stage-demo/SKILL.md" <<'EOF'
---
name: stage-demo
description: >-
  Neutral description line one,
  line two.
---

# Demo

Call NEUTRAL_TOOL for bounded work.
EOF

cat > "$mdfix/.agents/skills/stage-demo/references/shared.md" <<'EOF'
# Shared Reference

Plain neutral guidance identical in every tree.
EOF

# Seed harness SKILL.md files with harness-owned keys and stale frontmatter.
for tree in "${trees[@]}"; do
    mkdir -p "$mdfix/.$tree/skills/stage-demo/references"
    cp "$mdfix/.agents/skills/stage-demo/references/shared.md" "$mdfix/.$tree/skills/stage-demo/references/shared.md"
done
cat > "$mdfix/.claude/skills/stage-demo/SKILL.md" <<'EOF'
---
name: stage-demo
model: sonnet
effort: medium
context: fork
argument-hint: "[ARG]"
allowed-tools:
  - Bash(echo:*)
description: stale description
---

# Demo

stale body
EOF
for tree in cursor dsh kimi-code pi qwen; do
    cat > "$mdfix/.$tree/skills/stage-demo/SKILL.md" <<'EOF'
---
name: stage-demo
description: stale description
---

# Demo

stale body
EOF
done

port_md() { PORT_ROOT="$mdfix" perl "$ROOT_DIR/.github/scripts/port/port.pl" "$@" > "$mdfix/result"; }

# Check must fail before write (stale body, stale frontmatter, unlinked identical ref).
if port_md check "${trees[@]}"; then echo 'stale markdown fixture passed check' >&2; exit 1; fi

# Write ports two-stage bodies, syncs description + disable-model-invocation, promotes identical ref to symlink.
port_md write "${trees[@]}"
port_md check "${trees[@]}"

# Verify two-stage body adaptation.
grep -Fq 'Call `Agent` for bounded work.' "$mdfix/.claude/skills/stage-demo/SKILL.md"
grep -Fq 'Call `Task` for bounded work.' "$mdfix/.cursor/skills/stage-demo/SKILL.md"
grep -Fq 'Call `subagent` for bounded work.' "$mdfix/.dsh/skills/stage-demo/SKILL.md"
grep -Fq 'Call `stage_subagent` for bounded work.' "$mdfix/.pi/skills/stage-demo/SKILL.md"
grep -Fq 'Call `agent` for bounded work.' "$mdfix/.qwen/skills/stage-demo/SKILL.md"

# Verify harness-owned keys in .claude stayed intact while description & disable-model-invocation synced.
for want in 'model: sonnet' 'effort: medium' 'context: fork' 'argument-hint: "[ARG]"' '  - Bash(echo:*)' 'disable-model-invocation: true' '  Neutral description line one,'; do
    grep -Fqx "$want" "$mdfix/.claude/skills/stage-demo/SKILL.md" || {
        echo "missing expected claude frontmatter line: $want" >&2
        exit 1
    }
done
for tree in cursor dsh kimi-code pi qwen; do
    grep -Fqx 'disable-model-invocation: true' "$mdfix/.$tree/skills/stage-demo/SKILL.md"
    grep -Fqx '  Neutral description line one,' "$mdfix/.$tree/skills/stage-demo/SKILL.md"
done

# Verify symlink promotion on byte-identical shared.md.
for tree in "${trees[@]}"; do
    ref="$mdfix/.$tree/skills/stage-demo/references/shared.md"
    [[ -L $ref ]] || { echo "$ref should be a symlink" >&2; exit 1; }
    [[ "$(readlink "$ref")" == "../../../../.agents/skills/stage-demo/references/shared.md" ]]
done

# Verify removing † in §11 removes disable-model-invocation: true across all trees.
cat > "$mdfix/docs/mds/stage-workflow/writing-workflow-conventions.md" <<'EOF'
# Conventions

## 11. The skill roster

| Skill | Role |
| --- | --- |
| `stage-demo` | demo unmarked skill |
EOF
if port_md check "${trees[@]}"; then echo 'stale disable-model-invocation passed check' >&2; exit 1; fi
port_md write "${trees[@]}"
port_md check "${trees[@]}"
for tree in "${trees[@]}"; do
    if grep -Fq 'disable-model-invocation' "$mdfix/.$tree/skills/stage-demo/SKILL.md"; then
        echo "$tree still carries disable-model-invocation after † removal" >&2
        exit 1
    fi
done

# Verify symlink demotion -> real file when a rule makes shared.md harness-specific, then re-promotion.
printf 'Plain neutral guidance\tCursor-only guidance\n' >> "$mdfix/.github/scripts/port/cursor.rules"
if port_md check cursor; then echo 'harness-specific symlink passed check' >&2; exit 1; fi
port_md write cursor
[[ ! -L "$mdfix/.cursor/skills/stage-demo/references/shared.md" ]]
grep -Fq 'Cursor-only guidance' "$mdfix/.cursor/skills/stage-demo/references/shared.md"
grep -Fq 'Plain neutral guidance' "$mdfix/.agents/skills/stage-demo/references/shared.md"
port_md check "${trees[@]}"
# Remove the cursor-only rule -> shared.md promotes back to a symlink.
printf '`Agent`\t`Task`\n' > "$mdfix/.github/scripts/port/cursor.rules"
if port_md check cursor; then echo 'unlinked identical file passed check' >&2; exit 1; fi
port_md write cursor
[[ -L "$mdfix/.cursor/skills/stage-demo/references/shared.md" ]]
port_md check "${trees[@]}"

# Verify --regen captures hand-edited overrides and invalidates Stage-1 Claude cache when claude regenerates.
cat > "$mdfix/.claude/skills/stage-demo/SKILL.md" <<'EOF'
---
name: stage-demo
model: sonnet
effort: medium
context: fork
argument-hint: "[ARG]"
allowed-tools:
  - Bash(echo:*)
description: >-
  Neutral description line one,
  line two.
---

# Demo

Call `Agent` (`subagent_type: Explore`) for bounded work.
EOF
cat > "$mdfix/.cursor/skills/stage-demo/SKILL.md" <<'EOF'
---
name: stage-demo
description: >-
  Neutral description line one,
  line two.
---

# Demo

Call `Task` (`subagent_type: explore`) for bounded work.
EOF
# Regenerating claude and cursor in one invocation must make cursor anchor on claude's new override.
port_md regen claude cursor
grep -Fq 'subagent_type: Explore' "$mdfix/.github/scripts/port/claude.overrides"
grep -Fq 'subagent_type: explore' "$mdfix/.github/scripts/port/cursor.overrides"
port_md write "${trees[@]}"
port_md check "${trees[@]}"

# 4. Non-SKILL.md helpers (.md/.sh/.awk/.pl, preserving -x, no .py special-casing) & CRLF split_fm.
extfix="$fixture/ext"
mkdir -p "$extfix/.github/scripts/port" \
    "$extfix/.agents/skills/stage-ext/scripts" \
    "$extfix/.agents/skills/stage-ext/references"
for tree in "${trees[@]}"; do
    : > "$extfix/.github/scripts/port/$tree.rules"
    mkdir -p "$extfix/.$tree/skills/stage-ext"
done
printf 'NEUTRAL_MARK\tCLAUDE_MARK\n' > "$extfix/.github/scripts/port/claude.rules"
printf '#!/usr/bin/env bash\necho ok\n' > "$extfix/.agents/skills/stage-ext/scripts/run.sh"
printf 'BEGIN { print "awk" }\n' > "$extfix/.agents/skills/stage-ext/scripts/helper.awk"
printf '#!/usr/bin/env perl\nprint "pl\\n";\n' > "$extfix/.agents/skills/stage-ext/scripts/audit.pl"
printf 'print("ignored py")\n' > "$extfix/.agents/skills/stage-ext/scripts/legacy.py"
chmod +x "$extfix/.agents/skills/stage-ext/scripts/run.sh" "$extfix/.agents/skills/stage-ext/scripts/audit.pl"
printf '# Guide\n\nUses NEUTRAL_MARK.\n' > "$extfix/.agents/skills/stage-ext/references/guide.md"
printf -- '---  \r\nname: stage-ext\r\ndescription: CRLF neutral desc\r\n---  \r\n\r\nBody with NEUTRAL_MARK.\n' \
    > "$extfix/.agents/skills/stage-ext/SKILL.md"
for tree in "${trees[@]}"; do
    printf -- '---\nname: stage-ext\ndescription: stale\n---\n\nold\n' > "$extfix/.$tree/skills/stage-ext/SKILL.md"
done
port_ext() { PORT_ROOT="$extfix" perl "$ROOT_DIR/.github/scripts/port/port.pl" "$@" > "$extfix/result"; }
port_ext write "${trees[@]}"
port_ext check "${trees[@]}"
# .sh/.pl/.awk auto-created as links with -x preserved (.sh/.pl executable, .awk not); .py not ported.
for tree in "${trees[@]}"; do
    [[ -L "$extfix/.$tree/skills/stage-ext/scripts/run.sh" && -x "$extfix/.$tree/skills/stage-ext/scripts/run.sh" ]]
    [[ -L "$extfix/.$tree/skills/stage-ext/scripts/audit.pl" && -x "$extfix/.$tree/skills/stage-ext/scripts/audit.pl" ]]
    [[ -L "$extfix/.$tree/skills/stage-ext/scripts/helper.awk" && ! -x "$extfix/.$tree/skills/stage-ext/scripts/helper.awk" ]]
    [[ ! -e "$extfix/.$tree/skills/stage-ext/scripts/legacy.py" ]]
    # Missing .md reference auto-created as real file because claude.rules changed NEUTRAL_MARK -> CLAUDE_MARK.
    [[ -f "$extfix/.$tree/skills/stage-ext/references/guide.md" && ! -L "$extfix/.$tree/skills/stage-ext/references/guide.md" ]]
    grep -Fq 'CLAUDE_MARK' "$extfix/.$tree/skills/stage-ext/references/guide.md"
    grep -Fqx 'description: CRLF neutral desc' "$extfix/.$tree/skills/stage-ext/SKILL.md"
done

# 5. Strict line-numbered load_overrides(), refusal to write/regen on broken anchors, and fixed hunks().
brkfix="$fixture/brk"
mkdir -p "$brkfix/.github/scripts/port" "$brkfix/.agents/skills/stage-brk"
for tree in "${trees[@]}"; do
    : > "$brkfix/.github/scripts/port/$tree.rules"
    mkdir -p "$brkfix/.$tree/skills/stage-brk"
done
printf -- '---\nname: stage-brk\ndescription: anchor test\n---\n\nLine A\nLine B\nLine C\n' > "$brkfix/.agents/skills/stage-brk/SKILL.md"
for tree in "${trees[@]}"; do
    cp "$brkfix/.agents/skills/stage-brk/SKILL.md" "$brkfix/.$tree/skills/stage-brk/SKILL.md"
done
# 5a. Malformed line in overrides dies with line number.
printf '# comment\nnot-a-record\n' > "$brkfix/.github/scripts/port/claude.overrides"
rc=0
bad_ovr="$(PORT_ROOT="$brkfix" perl "$ROOT_DIR/.github/scripts/port/port.pl" check claude 2>&1)" || rc=$?
[[ $rc -ne 0 && $bad_ovr == *'claude.overrides:2: unexpected line in override file'* ]] || {
    echo "expected line-numbered override error (rc=$rc): $bad_ovr" >&2
    exit 1
}
# 5b. Broken Stage-1 anchor refuses overwrite in --write (both claude and downstream cursor) and refuses --regen.
cat > "$brkfix/.github/scripts/port/claude.overrides" <<'EOF'
### stage-brk/SKILL.md
--- 1
NONEXISTENT_ANCHOR
+++ 1
REPLACED
EOF
printf -- '---\nname: stage-brk\ndescription: anchor test\n---\n\nKEEP_CLAUDE\n' > "$brkfix/.claude/skills/stage-brk/SKILL.md"
printf -- '---\nname: stage-brk\ndescription: anchor test\n---\n\nKEEP_CURSOR\n' > "$brkfix/.cursor/skills/stage-brk/SKILL.md"
printf '# sentinel cursor overrides\n' > "$brkfix/.github/scripts/port/cursor.overrides"
if PORT_ROOT="$brkfix" perl "$ROOT_DIR/.github/scripts/port/port.pl" write claude cursor > "$brkfix/wout"; then
    echo 'write with broken anchor unexpectedly succeeded' >&2
    exit 1
fi
grep -Fq 'KEEP_CLAUDE' "$brkfix/.claude/skills/stage-brk/SKILL.md"
grep -Fq 'KEEP_CURSOR' "$brkfix/.cursor/skills/stage-brk/SKILL.md"
if PORT_ROOT="$brkfix" perl "$ROOT_DIR/.github/scripts/port/port.pl" regen cursor > "$brkfix/rout"; then
    echo 'regen with broken Stage-1 anchor unexpectedly succeeded' >&2
    exit 1
fi
grep -Fq '# sentinel cursor overrides' "$brkfix/.github/scripts/port/cursor.overrides"
# 5c. Fixed hunks(): pure insertion right at top of body (after frontmatter) and after shared prefix round-trips cleanly.
rm -f "$brkfix/.github/scripts/port/claude.overrides" "$brkfix/.github/scripts/port/cursor.overrides"
printf -- '---\nname: stage-brk\ndescription: anchor test\n---\n\nINSERTED TOP\n\nLine A\nLine B\nINSERTED MID\nLine C\n' \
    > "$brkfix/.claude/skills/stage-brk/SKILL.md"
PORT_ROOT="$brkfix" perl "$ROOT_DIR/.github/scripts/port/port.pl" regen claude > "$brkfix/hunk_regen"
PORT_ROOT="$brkfix" perl "$ROOT_DIR/.github/scripts/port/port.pl" check claude > "$brkfix/hunk_check"
grep -Fq 'INSERTED TOP' "$brkfix/.github/scripts/port/claude.overrides"
grep -Fq 'INSERTED MID' "$brkfix/.github/scripts/port/claude.overrides"

# 6. Full 5-target-class unification, --print-claude-frontmatter, and prune_stale().
fullfix="$fixture/full"
mkdir -p "$fullfix/.github/scripts/port" \
    "$fullfix/.agents/skills/stage-alpha/agents" \
    "$fullfix/.agents/skills/stage-beta/agents" \
    "$fullfix/.codex/skills/stage-alpha/agents" \
    "$fullfix/.pi/prompts" \
    "$fullfix/.devin/skills/stage" \
    "$fullfix/.devin/skills/stage-auto" \
    "$fullfix/docs/mds/stage-workflow"
for tree in "${trees[@]}"; do
    : > "$fullfix/.github/scripts/port/$tree.rules"
done
cat > "$fullfix/.github/scripts/port/port.conf" <<'EOF'
prefix = stage
conventions = docs/mds/stage-workflow/writing-workflow-conventions.md
conventions_roster_section = 11
cursor_rule_description = Custom test rule
cursor_rule_strip_h1 = 1
devin_note_roster = conventions roster
devin_paths_note = 1

[claude-frontmatter]
stage-alpha = model: sonnet
stage-alpha = effort: medium
stage-alpha = context: fork

[argument-hint]
stage-alpha = [TARGET] [involve=<level>]
stage-beta = [ITEM] [involve=high]
EOF
cat > "$fullfix/docs/mds/stage-workflow/writing-workflow-conventions.md" <<'EOF'
## 11. The skill roster

| Skill | Role |
| --- | --- |
| `stage-alpha` | unmarked skill |
| `stage-beta` † | explicit-only skill |
EOF
cat > "$fullfix/.agents/skills/stage-alpha/SKILL.md" <<'EOF'
---
name: stage-alpha
description: >-
  Alpha skill description.
---

# Alpha

Alpha neutral body.
EOF
cat > "$fullfix/.agents/skills/stage-beta/SKILL.md" <<'EOF'
---
name: stage-beta
description: >-
  Beta explicit-only description.
---

# Beta

Beta neutral body.
EOF
cat > "$fullfix/.codex/skills/stage-alpha/agents/openai.yaml" <<'EOF'
interface:
  display_name: "Alpha"
  short_description: "Run alpha summary"
policy:
  allow_implicit_invocation: true
EOF
# Place stage-beta's openai.yaml in .agents to test automatic move to .codex + symlink on --write.
cat > "$fullfix/.agents/skills/stage-beta/agents/openai.yaml" <<'EOF'
interface:
  display_name: "Beta"
  short_description: "Run beta coach"
policy:
  allow_implicit_invocation: false
EOF
printf '# Agent Instructions\n\nFollow project rules.\n' > "$fullfix/AGENTS.md"
printf 'router\n' > "$fullfix/.pi/prompts/stage.md"
printf 'auto\n' > "$fullfix/.pi/prompts/stage-auto.md"
printf 'devin router\n' > "$fullfix/.devin/skills/stage/SKILL.md"
printf 'devin auto\n' > "$fullfix/.devin/skills/stage-auto/SKILL.md"

# 6a. --print-claude-frontmatter contract (single skill, full table, unknown/empty skill, conflict check).
all_cfm="$(PORT_ROOT="$fullfix" perl "$ROOT_DIR/.github/scripts/port/port.pl" print-claude-frontmatter)"
alpha_cfm="$(PORT_ROOT="$fullfix" perl "$ROOT_DIR/.github/scripts/port/port.pl" print-claude-frontmatter stage-alpha)"
beta_cfm="$(PORT_ROOT="$fullfix" perl "$ROOT_DIR/.github/scripts/port/port.pl" print-claude-frontmatter stage-beta)"
[[ "$all_cfm" == $'stage-alpha\tmodel: sonnet\nstage-alpha\teffort: medium\nstage-alpha\tcontext: fork' ]]
[[ "$alpha_cfm" == $'model: sonnet\neffort: medium\ncontext: fork' ]]
[[ -z "$beta_cfm" ]]
rc=0
bash "$ROOT_DIR/.github/scripts/port.sh" --print-claude-frontmatter --tree claude >/dev/null 2>&1 || rc=$?
[[ $rc -eq 2 ]]

# 6b. Materialize all 5 target classes from scratch via --write, then verify via --check.
port_full() { PORT_ROOT="$fullfix" PORT_FILTERED=0 perl "$ROOT_DIR/.github/scripts/port/port.pl" "$@" > "$fullfix/result"; }
if port_full check "${trees[@]}"; then echo 'unmaterialized full fixture passed check' >&2; exit 1; fi
port_full write "${trees[@]}"
port_full check "${trees[@]}"

# Verify Class 1: frontmatter synced per harness; identical unmarked skills become symlinks.
grep -Fqx 'effort: medium' "$fullfix/.claude/skills/stage-alpha/SKILL.md"
grep -Fqx 'context: fork' "$fullfix/.claude/skills/stage-alpha/SKILL.md"
grep -Fqx 'argument-hint: "[TARGET] [involve=<level>]"' "$fullfix/.claude/skills/stage-alpha/SKILL.md"
grep -Fqx 'argument-hint: "[TARGET] [involve=<level>]"' "$fullfix/.qwen/skills/stage-alpha/SKILL.md"
[[ -L "$fullfix/.cursor/skills/stage-alpha/SKILL.md" ]]
[[ ! -L "$fullfix/.cursor/skills/stage-beta/SKILL.md" ]]
grep -Fqx 'disable-model-invocation: true' "$fullfix/.cursor/skills/stage-beta/SKILL.md"

# Verify Class 2: Codex manifest symlinks (including auto-moved stage-beta).
[[ -f "$fullfix/.codex/skills/stage-beta/agents/openai.yaml" && ! -L "$fullfix/.codex/skills/stage-beta/agents/openai.yaml" ]]
for s in stage-alpha stage-beta; do
    [[ -L "$fullfix/.agents/skills/$s/agents/openai.yaml" ]]
    [[ "$(readlink "$fullfix/.agents/skills/$s/agents/openai.yaml")" == "../../../../.codex/skills/$s/agents/openai.yaml" ]]
done

# Verify Class 3: Pi prompts.
grep -Fqx 'description: "Run alpha summary"' "$fullfix/.pi/prompts/stage-alpha.md"
grep -Fqx 'argument-hint: "[TARGET] [involve=<level>]"' "$fullfix/.pi/prompts/stage-alpha.md"
grep -Fq 'Read `.pi/skills/stage-alpha/SKILL.md`' "$fullfix/.pi/prompts/stage-alpha.md"
grep -Fqx 'description: "Run beta coach"' "$fullfix/.pi/prompts/stage-beta.md"

# Verify Class 4: Devin wrappers (only for † stage-beta, not unmarked stage-alpha).
[[ ! -e "$fullfix/.devin/skills/stage-alpha" ]]
[[ -f "$fullfix/.devin/skills/stage-beta/SKILL.md" ]]
grep -Fqx '  - user' "$fullfix/.devin/skills/stage-beta/SKILL.md"
grep -Fq 'Read `.agents/skills/stage-beta/SKILL.md`' "$fullfix/.devin/skills/stage-beta/SKILL.md"

# Verify Class 5: Cursor rule mirror (both strip_h1=1 and strip_h1=0).
grep -Fqx 'description: Custom test rule' "$fullfix/.cursor/rules/agent-instructions.mdc"
grep -Fqx 'Follow project rules.' "$fullfix/.cursor/rules/agent-instructions.mdc"
! grep -Fq '# Agent Instructions' "$fullfix/.cursor/rules/agent-instructions.mdc"
perl -i -pe 's/^cursor_rule_strip_h1 = 1$/cursor_rule_strip_h1 = 0/' "$fullfix/.github/scripts/port/port.conf"
if port_full check "${trees[@]}"; then echo 'drifted cursor rule passed check' >&2; exit 1; fi
port_full write "${trees[@]}"
port_full check "${trees[@]}"
grep -Fqx '# Agent Instructions' "$fullfix/.cursor/rules/agent-instructions.mdc"

# 6c. prune_stale(): stale skill dir, stale file, stale agents/openai.yaml, dangling symlink,
#     stale .pi/prompts/<prefix>-*.md, and stale .devin/skills/<prefix>-* (keeping router & -auto).
mkdir -p "$fullfix/.claude/skills/stage-obsolete" \
    "$fullfix/.cursor/skills/stage-alpha/references" \
    "$fullfix/.dsh/skills/stage-alpha/agents" \
    "$fullfix/.qwen/skills/stage-alpha/scripts" \
    "$fullfix/.devin/skills/stage-alpha" \
    "$fullfix/.devin/skills/stage-obsolete"
printf 'stale\n' > "$fullfix/.claude/skills/stage-obsolete/SKILL.md"
printf 'stale\n' > "$fullfix/.cursor/skills/stage-alpha/references/obsolete.md"
printf 'stale\n' > "$fullfix/.dsh/skills/stage-alpha/agents/openai.yaml"
ln -s /nonexistent/dangling "$fullfix/.qwen/skills/stage-alpha/scripts/dangling.sh"
printf 'stale prompt\n' > "$fullfix/.pi/prompts/stage-obsolete.md"
printf 'stale devin\n' > "$fullfix/.devin/skills/stage-alpha/SKILL.md"
printf 'stale devin\n' > "$fullfix/.devin/skills/stage-obsolete/SKILL.md"

if port_full check "${trees[@]}"; then echo 'stale generated files passed check' >&2; exit 1; fi
port_full write "${trees[@]}"
port_full check "${trees[@]}"

[[ ! -e "$fullfix/.claude/skills/stage-obsolete" ]]
[[ ! -e "$fullfix/.cursor/skills/stage-alpha/references/obsolete.md" ]]
[[ ! -e "$fullfix/.dsh/skills/stage-alpha/agents/openai.yaml" ]]
[[ ! -L "$fullfix/.qwen/skills/stage-alpha/scripts/dangling.sh" ]]
[[ ! -e "$fullfix/.pi/prompts/stage-obsolete.md" ]]
[[ ! -e "$fullfix/.devin/skills/stage-alpha" ]]
[[ ! -e "$fullfix/.devin/skills/stage-obsolete" ]]
# Router & -auto files must remain untouched by prune_stale.
[[ -f "$fullfix/.pi/prompts/stage.md" && -f "$fullfix/.pi/prompts/stage-auto.md" ]]
[[ -f "$fullfix/.devin/skills/stage/SKILL.md" && -f "$fullfix/.devin/skills/stage-auto/SKILL.md" ]]

echo 'PASS port helpers: 5 target classes, prune_stale, fixed hunks, CRLF split_fm, --print-claude-frontmatter, and --regen'
