#!/usr/bin/env bash
# Offline regression suite for STAGE's canonical unified execs/update.sh.
# Covers: --diff/--dry-run, --ref <sha>, three-stage zero-symlink-churn
# extraction, single-pass self-update re-exec, Q7 AGENTS.md/.cursor/rules
# overwrite, Q7 4 LaTeX/editor root configs kept unless --force, Q7
# .dsh/hooks.json kept + AST stage_hook_drift + --force, --prune-retired
# (incl. retired *_core.sh and *.py), non-duplicate EXTRA_LOCAL reporting,
# --adopt real git check-ignore probing (incl. mates/manual/probe.log NOT
# ignored), strict BOM/CRLF .env literal parsing, --harnesses trimming, and
# --skill isolation — all under fake jq/python/python3 PATH traps.
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
BASH_BIN="${BASH:-bash}"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/stage-update-tests.XXXXXX")"
trap 'rm -rf -- "${WORK_DIR}"' EXIT

# Enforce zero Python and zero jq throughout the entire updater test suite.
TRAP_BIN="${WORK_DIR}/trap-bin"
TRAP_LOG="${WORK_DIR}/trap.log"
mkdir -p "${TRAP_BIN}"
for _cmd in python python3 jq; do
    cat > "${TRAP_BIN}/${_cmd}" <<EOF
#!/bin/sh
printf '%s %s\n' "${_cmd}" "\$*" >> "${TRAP_LOG}"
exit 99
EOF
    chmod +x "${TRAP_BIN}/${_cmd}"
done
unset _cmd
export PATH="${TRAP_BIN}:${PATH}"

UP="${WORK_DIR}/upstream"
DOWN="${WORK_DIR}/project"
mkdir -p "${UP}" "${DOWN}"

fail() {
    printf 'FAIL  test_update: %s\n' "$*" >&2
    exit 1
}

git_q() {
    git -c user.name=STAGE -c user.email=stage@example.invalid \
        -c init.defaultBranch=main -c core.hooksPath=/dev/null "$@" >/dev/null
}

# Build scratch upstream from the current working tree (preserving symlinks).
(cd "${ROOT_DIR}" && git ls-files -z --cached --others --exclude-standard) |
    while IFS= read -r -d '' rel; do
        if [[ -e "${ROOT_DIR}/${rel}" || -L "${ROOT_DIR}/${rel}" ]]; then
            printf '%s\0' "${rel}"
        fi
    done |
    (cd "${ROOT_DIR}" && COPYFILE_DISABLE=1 tar -cf - --null -T -) | COPYFILE_DISABLE=1 tar -C "${UP}" -xf -
git_q -C "${UP}" init
git_q -C "${UP}" symbolic-ref HEAD refs/heads/main
git_q -C "${UP}" add -A
git_q -C "${UP}" commit -m upstream

# 1. Older downstream paper repo: --dry-run (exit 2), full update, project
#    files kept, EXTRA_LOCAL reported, plugin arrival/change notices, --diff (exit 0).
KEPT_LOCAL=(
    "manus/secs/01_intro.tex"
    "mates/manual/result.log"
    ".stage/memory/venue.md"
    ".stage/memory/local/host.md"
    ".agents/scripts/obsolete_helper.sh"
)
mkdir -p "${DOWN}/execs"
cp -p "${UP}/execs/run.sh" "${UP}/execs/update.sh" "${DOWN}/execs/"
for rel in "${KEPT_LOCAL[@]}"; do
    [[ ! -e "${UP}/${rel}" ]] || fail "fixture path ${rel} exists upstream"
    mkdir -p "$(dirname -- "${DOWN}/${rel}")"
    printf 'local: %s\n' "${rel}" > "${DOWN}/${rel}"
done
git_q -C "${DOWN}" init
git_q -C "${DOWN}" add -A
git_q -C "${DOWN}" commit -m init

run_upd() {
    local log="$1"; shift
    (cd "${DOWN}" && env -u STAGE_HARNESSES \
        STAGE_REPOSITORY="file://${UP}" "${BASH_BIN}" execs/update.sh "$@") > "${log}" 2>&1
}

rc=0
run_upd "${WORK_DIR}/diff1.log" --dry-run || rc=$?
[[ "${rc}" -eq 2 ]] || { cat "${WORK_DIR}/diff1.log" >&2; fail "--dry-run exited ${rc}, expected 2"; }

run_upd "${WORK_DIR}/upd1.log" || { cat "${WORK_DIR}/upd1.log" >&2; fail "initial full update failed"; }
for rel in "${KEPT_LOCAL[@]}"; do
    [[ -f "${DOWN}/${rel}" ]] || fail "full update deleted project file ${rel}"
done
grep -qF 'extra/obsolete file(s) under STAGE-managed paths' "${WORK_DIR}/upd1.log" || \
    { cat "${WORK_DIR}/upd1.log" >&2; fail "full update omitted EXTRA_LOCAL notice"; }
grep -qF '.agents/scripts/obsolete_helper.sh' "${WORK_DIR}/upd1.log" || \
    { cat "${WORK_DIR}/upd1.log" >&2; fail "EXTRA_LOCAL omitted .agents/scripts/obsolete_helper.sh"; }
! grep -qF 'manus/secs/01_intro.tex' "${WORK_DIR}/upd1.log" || \
    { cat "${WORK_DIR}/upd1.log" >&2; fail "EXTRA_LOCAL wrongly flagged unmanaged manuscript file"; }
grep -qF '.codex/plugins/stage arrived.' "${WORK_DIR}/upd1.log" || \
    { cat "${WORK_DIR}/upd1.log" >&2; fail "full update omitted Codex plugin arrival notice"; }
grep -qF 'bash .dsh/hooks/install.sh' "${WORK_DIR}/upd1.log" || \
    { cat "${WORK_DIR}/upd1.log" >&2; fail "full update omitted DSH hooks install notice"; }
grep -qF 'bash .kimi-code/hooks/install.sh' "${WORK_DIR}/upd1.log" || \
    { cat "${WORK_DIR}/upd1.log" >&2; fail "full update omitted Kimi hooks install notice"; }
# The one exception is a placeholder for updaters released before 2026-12-22, which stop
# when this path is missing upstream. It must stay upstream and never reach a project.
PLACEHOLDER=".pi/extensions/stage-plan-mode/README.md"
[[ -f "${UP}/${PLACEHOLDER}" ]] || fail "upstream dropped ${PLACEHOLDER}, which older updaters require"
[[ ! -e "${DOWN}/${PLACEHOLDER}" ]] || fail "full update delivered the upstream-only ${PLACEHOLDER}"
# Every tracked harness, .agents, AGENTS.md, execs, and 4 LaTeX root configs must be present and match upstream bytes.
while IFS= read -r rel; do
    [[ -n "${rel}" ]] || continue
    [[ "${rel}" != "${PLACEHOLDER}" ]] || continue
    [[ -f "${DOWN}/${rel}" ]] || fail "full update omitted ${rel}"
    cmp -s "${UP}/${rel}" "${DOWN}/${rel}" || fail "full update byte mismatch on ${rel}"
done < <(git -C "${UP}" ls-files .agy .claude .codex .cursor .devin .dsh .kimi-code .pi .qwen .agents AGENTS.md execs latexmkrc .latexindent.yaml .editorconfig .vscode/settings.json)

rc=0
run_upd "${WORK_DIR}/diff2.log" --diff || rc=$?
[[ "${rc}" -eq 0 ]] || { cat "${WORK_DIR}/diff2.log" >&2; fail "--diff after full update exited ${rc}, expected 0"; }

git_q -C "${DOWN}" add -A
git_q -C "${DOWN}" commit -m synced

# No-op update must not spam plugin/hook reinstall notices; editing a Codex plugin file must trigger changed notice.
run_upd "${WORK_DIR}/noop.log" || { cat "${WORK_DIR}/noop.log" >&2; fail "no-op update failed"; }
! grep -qF '.codex/plugins/stage' "${WORK_DIR}/noop.log" || fail "no-op update emitted Codex plugin notice"
! grep -qF 'bash .dsh/hooks/install.sh' "${WORK_DIR}/noop.log" || fail "no-op update emitted DSH hooks notice"
printf 'local extra\n' > "${DOWN}/.codex/plugins/stage/local_extra.txt"
printf '\n<!-- edit -->\n' >> "${DOWN}/.codex/plugins/stage/skills/stage/SKILL.md"
git_q -C "${DOWN}" add -A
git_q -C "${DOWN}" commit -m plugin-edit
run_upd "${WORK_DIR}/plug.log" --harnesses codex || { cat "${WORK_DIR}/plug.log" >&2; fail "codex plugin update failed"; }
grep -qF '.codex/plugins/stage changed.' "${WORK_DIR}/plug.log" || \
    { cat "${WORK_DIR}/plug.log" >&2; fail "codex plugin update omitted reinstall notice"; }
[[ -f "${DOWN}/.codex/plugins/stage/local_extra.txt" ]] || fail "update deleted local file inside .codex/plugins/stage"
git_q -C "${DOWN}" add -A
git_q -C "${DOWN}" commit -m plugin-synced

# 2. Q7 policy:
#    - AGENTS.md & .cursor/rules/agent-instructions.mdc overwritten on ordinary update (dirty-protected without --force).
#    - 4 LaTeX/editor root configs (latexmkrc, .latexindent.yaml, .editorconfig, .vscode/settings.json) kept unless --force.
#    - .dsh/hooks.json kept with AST stage_hook_drift + custom hook preservation and overwritten only with --force.
printf '\n<!-- committed agents edit -->\n' >> "${DOWN}/AGENTS.md"
printf '\n<!-- committed cursor rule edit -->\n' >> "${DOWN}/.cursor/rules/agent-instructions.mdc"
git_q -C "${DOWN}" add AGENTS.md .cursor/rules/agent-instructions.mdc
git_q -C "${DOWN}" commit -m custom-agents
rc=0
run_upd "${WORK_DIR}/q7-diff.log" --diff --harnesses cursor || rc=$?
[[ "${rc}" -eq 2 ]] || { cat "${WORK_DIR}/q7-diff.log" >&2; fail "Q7 AGENTS.md --diff exited ${rc}, expected 2"; }
grep -qF '  differs  AGENTS.md' "${WORK_DIR}/q7-diff.log" || fail "--diff did not flag AGENTS.md as differs"
grep -qF '  differs  .cursor/rules/agent-instructions.mdc' "${WORK_DIR}/q7-diff.log" || fail "--diff did not flag agent-instructions.mdc as differs"

run_upd "${WORK_DIR}/q7-upd.log" --harnesses cursor || { cat "${WORK_DIR}/q7-upd.log" >&2; fail "Q7 cursor update failed"; }
cmp -s "${UP}/AGENTS.md" "${DOWN}/AGENTS.md" || fail "Q7 ordinary update did not overwrite AGENTS.md"
cmp -s "${UP}/.cursor/rules/agent-instructions.mdc" "${DOWN}/.cursor/rules/agent-instructions.mdc" || \
    fail "Q7 ordinary update did not overwrite .cursor/rules/agent-instructions.mdc"
git_q -C "${DOWN}" add AGENTS.md .cursor/rules/agent-instructions.mdc
git_q -C "${DOWN}" commit -m q7-restored

# Uncommitted edit to AGENTS.md must be refused without --force.
printf '\n<!-- dirty agents -->\n' >> "${DOWN}/AGENTS.md"
if run_upd "${WORK_DIR}/q7-dirty.log" --harnesses none; then
    fail "update overwrote uncommitted AGENTS.md without --force"
fi
grep -qF 'uncommitted changes' "${WORK_DIR}/q7-dirty.log" || fail "dirty AGENTS.md missing refusal message"
git_q -C "${DOWN}" checkout -- AGENTS.md

# Q7 4 LaTeX/editor root configs: kept on ordinary update, overwritten only with --force.
LATEX_CFGS=(latexmkrc .latexindent.yaml .editorconfig .vscode/settings.json)
for cfg in "${LATEX_CFGS[@]}"; do
    printf '\n# custom local edit (%s)\n' "${cfg}" >> "${DOWN}/${cfg}"
done
git_q -C "${DOWN}" add "${LATEX_CFGS[@]}"
git_q -C "${DOWN}" commit -m custom-latex-cfgs

rc=0
run_upd "${WORK_DIR}/latex-diff.log" --diff --harnesses none || rc=$?
[[ "${rc}" -eq 0 ]] || { cat "${WORK_DIR}/latex-diff.log" >&2; fail "drifted kept LaTeX configs --diff exited ${rc}, expected 0"; }
for cfg in "${LATEX_CFGS[@]}"; do
    grep -qF "  config   ${cfg}" "${WORK_DIR}/latex-diff.log" || \
        { cat "${WORK_DIR}/latex-diff.log" >&2; fail "--diff did not classify ${cfg} as kept config"; }
done
run_upd "${WORK_DIR}/latex-upd.log" --harnesses none || { cat "${WORK_DIR}/latex-upd.log" >&2; fail "ordinary update with custom LaTeX configs failed"; }
for cfg in "${LATEX_CFGS[@]}"; do
    grep -qF "custom local edit (${cfg})" "${DOWN}/${cfg}" || fail "ordinary update overwrote kept ${cfg}"
done
run_upd "${WORK_DIR}/latex-force.log" --force --harnesses none || { cat "${WORK_DIR}/latex-force.log" >&2; fail "--force with custom LaTeX configs failed"; }
for cfg in "${LATEX_CFGS[@]}"; do
    cmp -s "${UP}/${cfg}" "${DOWN}/${cfg}" || fail "--force did not overwrite ${cfg}"
done
git_q -C "${DOWN}" add "${LATEX_CFGS[@]}"
git_q -C "${DOWN}" commit -m latex-cfgs-restored

# Q7 .dsh/hooks.json: kept on ordinary update with AST stage_hook_drift, custom hook preserved, overwritten on --force.
(cd "${DOWN}" && source .agents/scripts/json.sh && stage_json_eval '
    pre = at(r, "hooks.PreToolUse[0].hooks[0]"); put(pre, "timeout", number(10))
    ss = at(r, "hooks.SessionStart[0].hooks")
    custom = object(); put(custom, "type", string("command")); put(custom, "command", string(".dsh/hooks/my_custom.sh"))
    add(ss, custom); print json(r)' < "${UP}/.dsh/hooks.json" > "${DOWN}/.dsh/hooks.json") || \
    fail "failed to build drifted .dsh/hooks.json"
git_q -C "${DOWN}" add .dsh/hooks.json
git_q -C "${DOWN}" commit -m drifted-dsh-hooks

rc=0
run_upd "${WORK_DIR}/dsh-diff.log" --diff --harnesses dsh || rc=$?
[[ "${rc}" -eq 0 ]] || { cat "${WORK_DIR}/dsh-diff.log" >&2; fail "drifted kept .dsh/hooks.json --diff exited ${rc}, expected 0"; }
grep -qF '  config   .dsh/hooks.json' "${WORK_DIR}/dsh-diff.log" || fail "--diff did not classify .dsh/hooks.json as kept config"
grep -qF 'stage_commit_guard.sh (outdated registration)' "${WORK_DIR}/dsh-diff.log" || \
    { cat "${WORK_DIR}/dsh-diff.log" >&2; fail "AST stage_hook_drift did not detect drifted .dsh/hooks.json"; }
! grep -qF 'my_custom.sh' "${WORK_DIR}/dsh-diff.log" || fail "AST stage_hook_drift flagged custom hook in .dsh/hooks.json"

run_upd "${WORK_DIR}/dsh-upd.log" --harnesses dsh || { cat "${WORK_DIR}/dsh-upd.log" >&2; fail "dsh ordinary update failed"; }
grep -qF 'my_custom.sh' "${DOWN}/.dsh/hooks.json" || fail "ordinary update overwrote kept .dsh/hooks.json"
grep -qF 'stage_commit_guard.sh (outdated registration)' "${WORK_DIR}/dsh-upd.log" || \
    fail "ordinary update omitted .dsh/hooks.json AST drift warning"
! grep -qF 'bash .dsh/hooks/install.sh' "${WORK_DIR}/dsh-upd.log" || \
    fail "kept drifted .dsh/hooks.json spuriously triggered DSH hooks reinstall notice"

run_upd "${WORK_DIR}/dsh-force.log" --force --harnesses dsh || { cat "${WORK_DIR}/dsh-force.log" >&2; fail "dsh --force update failed"; }
cmp -s "${UP}/.dsh/hooks.json" "${DOWN}/.dsh/hooks.json" || fail "--force did not overwrite .dsh/hooks.json"
grep -qF 'bash .dsh/hooks/install.sh' "${WORK_DIR}/dsh-force.log" || fail "--force overwrite of .dsh/hooks.json omitted DSH hooks notice"
git_q -C "${DOWN}" add .dsh/hooks.json
git_q -C "${DOWN}" commit -m dsh-restored

# Missing .dsh/hooks.json is re-installed on ordinary update.
rm -f "${DOWN}/.dsh/hooks.json"
git_q -C "${DOWN}" add -u .dsh/hooks.json
git_q -C "${DOWN}" commit -m drop-dsh-hooks
run_upd "${WORK_DIR}/dsh-reinstall.log" --harnesses dsh || { cat "${WORK_DIR}/dsh-reinstall.log" >&2; fail "dsh reinstall failed"; }
cmp -s "${UP}/.dsh/hooks.json" "${DOWN}/.dsh/hooks.json" || fail "missing .dsh/hooks.json was not installed"
grep -qF 'Installed .dsh/hooks.json (hook registration)' "${WORK_DIR}/dsh-reinstall.log" || \
    fail "missing .dsh/hooks.json install log absent"
git_q -C "${DOWN}" add .dsh/hooks.json
git_q -C "${DOWN}" commit -m dsh-reinstalled

# 3. --prune-retired with Phase 1 retired *_core.sh/memory_index.sh, Phase 6 retired *.py,
#    AND Phase 7 retired references/*_zh.md paths (and zero duplicate EXTRA_LOCAL noise).
rm -f "${DOWN}/.agents/scripts/obsolete_helper.sh"
printf '# retired core\n' > "${DOWN}/.agents/scripts/commit_guard_core.sh"
printf '# retired index\n' > "${DOWN}/.agents/scripts/memory_index.sh"
printf '# retired py\n' > "${DOWN}/.agents/skills/stage-cite-auditor/scripts/cite_check.py"
printf '# retired py\n' > "${DOWN}/.claude/skills/stage-subm-packer/scripts/preflight.py"
printf '# retired zh ref\n' > "${DOWN}/.agents/skills/stage-refs-curator/references/source-policy_zh.md"
printf '# retired zh ref\n' > "${DOWN}/.claude/skills/stage-copy-editor/references/style-profile_zh.md"
git_q -C "${DOWN}" add -A
git_q -C "${DOWN}" commit -m retired-artifacts
run_upd "${WORK_DIR}/ret-upd.log" --harnesses claude || { cat "${WORK_DIR}/ret-upd.log" >&2; fail "update with retired artifacts failed"; }
for r in commit_guard_core.sh memory_index.sh cite_check.py preflight.py source-policy_zh.md style-profile_zh.md; do
    grep -qF "${r}" "${WORK_DIR}/ret-upd.log" || { cat "${WORK_DIR}/ret-upd.log" >&2; fail "retired ${r} not reported"; }
done
! grep -qF 'extra/obsolete file(s)' "${WORK_DIR}/ret-upd.log" || \
    { cat "${WORK_DIR}/ret-upd.log" >&2; fail "retired artifacts were double-reported in EXTRA_LOCAL"; }
[[ -f "${DOWN}/.agents/scripts/commit_guard_core.sh" ]] || fail "ordinary update deleted retired path without --prune-retired"
[[ -f "${DOWN}/.agents/skills/stage-cite-auditor/scripts/cite_check.py" ]] || fail "ordinary update deleted retired .py without --prune-retired"
[[ -f "${DOWN}/.agents/skills/stage-refs-curator/references/source-policy_zh.md" ]] || fail "ordinary update deleted retired _zh.md without --prune-retired"
rc=0
run_upd "${WORK_DIR}/ret-diff.log" --dry-run --prune-retired --harnesses claude || rc=$?
[[ "${rc}" -eq 2 ]] || fail "--dry-run --prune-retired exited ${rc}, expected 2"
run_upd "${WORK_DIR}/ret-prune.log" --prune-retired --harnesses claude || { cat "${WORK_DIR}/ret-prune.log" >&2; fail "--prune-retired failed"; }
for r in \
    .agents/scripts/commit_guard_core.sh \
    .agents/scripts/memory_index.sh \
    .agents/skills/stage-cite-auditor/scripts/cite_check.py \
    .claude/skills/stage-subm-packer/scripts/preflight.py \
    .agents/skills/stage-refs-curator/references/source-policy_zh.md \
    .claude/skills/stage-copy-editor/references/style-profile_zh.md; do
    [[ ! -e "${DOWN}/${r}" ]] || fail "--prune-retired did not delete ${r}"
done
git_q -C "${DOWN}" add -A
git_q -C "${DOWN}" commit -m pruned-artifacts

# 4. Zero-symlink-churn staged extraction, --ref <sha> commit pinning/rollback,
#    whitespace-trimmed --harnesses, and single-pass self-update re-exec.
UP2="${WORK_DIR}/upstream2"
SYM="${WORK_DIR}/sym-project"
mkdir -p "${UP2}" "${SYM}"
(cd "${UP}" && COPYFILE_DISABLE=1 tar -cf - .) | COPYFILE_DISABLE=1 tar -C "${UP2}" -xf -
(cd "${UP}" && COPYFILE_DISABLE=1 tar -cf - .) | COPYFILE_DISABLE=1 tar -C "${SYM}" -xf -
SHA1="$(git -C "${UP2}" rev-parse HEAD)"

SYM_REF_REL="stage-flow-status/scripts/scan.sh"
[[ -L "${SYM}/.cursor/skills/${SYM_REF_REL}" ]] || fail "fixture missing .cursor symlink (${SYM_REF_REL})"
[[ -L "${SYM}/.agents/skills/stage-flow-status/agents/openai.yaml" ]] || fail "fixture missing openai.yaml symlink"

# Clean update on symlink clone: 0 git diff, symlinks preserved.
(cd "${SYM}" && env -u STAGE_HARNESSES STAGE_REPOSITORY="file://${UP2}" "${BASH_BIN}" execs/update.sh) > "${WORK_DIR}/sym-clean.log" 2>&1 || \
    { cat "${WORK_DIR}/sym-clean.log" >&2; fail "clean symlink update failed"; }
[[ -L "${SYM}/.cursor/skills/${SYM_REF_REL}" ]] || fail "clean update broke .cursor symlink"
[[ -L "${SYM}/.agents/skills/stage-flow-status/agents/openai.yaml" ]] || fail "clean update broke openai.yaml symlink"
[[ -z "$(git -C "${SYM}" status --porcelain)" ]] || { git -C "${SYM}" status --porcelain >&2; fail "clean symlink update caused git churn"; }

# Whitespace-trimmed --harnesses and STAGE_HARNESSES.
for spec in " all " " none " " claude , pi "; do
    rc=0
    (cd "${SYM}" && env -u STAGE_HARNESSES STAGE_REPOSITORY="file://${UP2}" "${BASH_BIN}" execs/update.sh --diff --harnesses "${spec}") \
        > "${WORK_DIR}/ws.log" 2>&1 || rc=$?
    [[ "${rc}" -eq 0 ]] || { cat "${WORK_DIR}/ws.log" >&2; fail "whitespace --harnesses '${spec}' exited ${rc}"; }
done
rc=0
(cd "${SYM}" && STAGE_HARNESSES=" cursor " STAGE_REPOSITORY="file://${UP2}" "${BASH_BIN}" execs/update.sh --diff) > "${WORK_DIR}/ws-env.log" 2>&1 || rc=$?
[[ "${rc}" -eq 0 ]] || { cat "${WORK_DIR}/ws-env.log" >&2; fail "whitespace STAGE_HARNESSES exited ${rc}"; }

# Upstream commit v2 modifies AGENTS.md, .agents/skills/stage-flow-status/scripts/scan.sh,
# AND .codex/skills/stage-flow-status/agents/openai.yaml.
printf '\n<!-- upstream v2 agents -->\n' >> "${UP2}/AGENTS.md"
printf '\n# upstream v2 scan\n' >> "${UP2}/.agents/skills/${SYM_REF_REL}"
printf '# upstream v2 yaml\n' >> "${UP2}/.codex/skills/stage-flow-status/agents/openai.yaml"
git_q -C "${UP2}" add AGENTS.md ".agents/skills/${SYM_REF_REL}" .codex/skills/stage-flow-status/agents/openai.yaml
git_q -C "${UP2}" commit -m 'upstream v2'
SHA2="$(git -C "${UP2}" rev-parse HEAD)"
SHA2_SHORT="${SHA2:0:10}"

(cd "${SYM}" && env -u STAGE_HARNESSES STAGE_REPOSITORY="file://${UP2}" "${BASH_BIN}" execs/update.sh --ref "${SHA2_SHORT}") \
    > "${WORK_DIR}/sha2.log" 2>&1 || { cat "${WORK_DIR}/sha2.log" >&2; fail "--ref <short-sha2> update failed"; }
grep -qF '<!-- upstream v2 agents -->' "${SYM}/AGENTS.md" || fail "--ref <sha2> did not pull v2 AGENTS.md"
grep -qF '# upstream v2 scan' "${SYM}/.cursor/skills/${SYM_REF_REL}" || fail "--ref <sha2> did not pull v2 script through symlink"
grep -qF '# upstream v2 yaml' "${SYM}/.codex/skills/stage-flow-status/agents/openai.yaml" || fail "--ref <sha2> did not pull v2 openai.yaml"
[[ -L "${SYM}/.cursor/skills/${SYM_REF_REL}" ]] || fail "update broke .cursor symlink when target script changed"
[[ -L "${SYM}/.agents/skills/stage-flow-status/agents/openai.yaml" ]] || fail "update broke openai.yaml symlink when .codex manifest changed"
git_q -C "${SYM}" add -A
git_q -C "${SYM}" commit -m synced-v2

# Rollback to SHA1 via positional SHA.
(cd "${SYM}" && env -u STAGE_HARNESSES STAGE_REPOSITORY="file://${UP2}" "${BASH_BIN}" execs/update.sh "${SHA1}") \
    > "${WORK_DIR}/sha1.log" 2>&1 || { cat "${WORK_DIR}/sha1.log" >&2; fail "positional <sha1> rollback failed"; }
! grep -qF '<!-- upstream v2 agents -->' "${SYM}/AGENTS.md" || fail "<sha1> rollback did not restore v1 AGENTS.md"
! grep -qF '# upstream v2 scan' "${SYM}/.cursor/skills/${SYM_REF_REL}" || fail "<sha1> rollback did not restore v1 script"
[[ -L "${SYM}/.cursor/skills/${SYM_REF_REL}" ]] || fail "rollback broke .cursor symlink"
[[ -L "${SYM}/.agents/skills/stage-flow-status/agents/openai.yaml" ]] || fail "rollback broke openai.yaml symlink"

# Single-pass self-update re-exec (STAGE_UPDATE_REEXEC=1).
SELF_PROJ="${WORK_DIR}/self-project"
mkdir -p "${SELF_PROJ}"
(cd "${UP}" && COPYFILE_DISABLE=1 tar -cf - .) | COPYFILE_DISABLE=1 tar -C "${SELF_PROJ}" -xf -
printf '\n# older local updater\n' >> "${SELF_PROJ}/execs/update.sh"
git_q -C "${SELF_PROJ}" add execs/update.sh
git_q -C "${SELF_PROJ}" commit -m old-updater
(cd "${SELF_PROJ}" && env -u STAGE_HARNESSES STAGE_REPOSITORY="file://${UP2}" "${BASH_BIN}" execs/update.sh --ref "${SHA2}" --harnesses none) \
    > "${WORK_DIR}/self.log" 2>&1 || { cat "${WORK_DIR}/self.log" >&2; fail "self-update re-exec failed"; }
[[ "$(grep -Fc 'execs/update.sh updated from upstream; re-running once with the new updater.' "${WORK_DIR}/self.log")" -eq 1 ]] || \
    { cat "${WORK_DIR}/self.log" >&2; fail "self-update did not re-exec exactly once"; }
cmp -s "${UP2}/execs/update.sh" "${SELF_PROJ}/execs/update.sh" || fail "self-update did not replace execs/update.sh"
cmp -s "${UP2}/AGENTS.md" "${SELF_PROJ}/AGENTS.md" || fail "self-update re-exec did not finish syncing AGENTS.md"

# 5. --adopt real isolated bare-repo git check-ignore probe (incl. mates/manual/probe.log
#    must NOT be ignored!), kept AGENTS.md note, UTF-8 BOM/CRLF .env, and shell-injection refusal.
ADOPT_DIR="${WORK_DIR}/adopt-project"
mkdir -p "${ADOPT_DIR}"
git_q -C "${ADOPT_DIR}" init
printf '# Custom Paper Rules\n\nKeep these during adopt.\n' > "${ADOPT_DIR}/AGENTS.md"
# Negation !wkdrs/* fools naive regex greps, while real git check-ignore catches it!
# Also *.log without !/mates/** wrongly ignores mates/manual/probe.log!
printf 'wkdrs/*\n!wkdrs/*\n*.log\n.stage/memory/local/\n' > "${ADOPT_DIR}/.gitignore"
# UTF-8 BOM + CRLF .env.
printf '\357\273\277STAGE_REPOSITORY=\x27file://%s\x27\r\nSTAGE_HARNESSES=pi\r\n' "${UP}" > "${ADOPT_DIR}/.env"

(cd "${ADOPT_DIR}" && env -u STAGE_HARNESSES -u STAGE_REPOSITORY "${BASH_BIN}" "${UP}/execs/update.sh" --adopt) \
    > "${WORK_DIR}/adopt.log" 2>&1 || { cat "${WORK_DIR}/adopt.log" >&2; fail "--adopt with BOM/CRLF .env failed"; }
grep -qF 'Keep these during adopt.' "${ADOPT_DIR}/AGENTS.md" || fail "--adopt overwrote existing AGENTS.md"
grep -qF "Adopt keeps it, but a later 'bash execs/update.sh' overwrites it." "${WORK_DIR}/adopt.log" || \
    { cat "${WORK_DIR}/adopt.log" >&2; fail "--adopt omitted Q7 AGENTS.md future-overwrite note"; }
for miss in '.env' 'wkdrs/' '.pi/npm/' '.pi/git/' '.pi/sessions/'; do
    grep -qF "${miss}" "${WORK_DIR}/adopt.log" || \
        { cat "${WORK_DIR}/adopt.log" >&2; fail "--adopt real git check-ignore missed unignored ${miss}"; }
done
grep -qF 'ignores mates/manual/probe.log' "${WORK_DIR}/adopt.log" || \
    { cat "${WORK_DIR}/adopt.log" >&2; fail "--adopt did not warn when kept .gitignore ignores mates/manual/probe.log"; }
[[ ! -d "${ADOPT_DIR}/.claude" ]] || fail "--adopt ignored BOM/CRLF STAGE_HARNESSES=pi from .env"
# Verify all 4 LaTeX root configs were installed during --adopt.
for cfg in "${LATEX_CFGS[@]}"; do
    [[ -f "${ADOPT_DIR}/${cfg}" ]] || fail "--adopt did not install ${cfg}"
done

# Strict .env literal parser must reject command substitution without executing it.
BAD_ENV="${WORK_DIR}/bad-env"
mkdir -p "${BAD_ENV}/execs"
cp -p "${UP}/execs/run.sh" "${UP}/execs/update.sh" "${BAD_ENV}/execs/"
printf 'STAGE_REPOSITORY=$(touch "%s/pwned")\n' "${WORK_DIR}" > "${BAD_ENV}/.env"
if (cd "${BAD_ENV}" && env -u STAGE_REPOSITORY "${BASH_BIN}" execs/update.sh --diff) > "${WORK_DIR}/badenv.log" 2>&1; then
    fail "update.sh accepted shell expansion in .env"
fi
[[ ! -e "${WORK_DIR}/pwned" ]] || fail "update.sh executed shell code from .env"
grep -qF 'shell expansion is unsupported' "${WORK_DIR}/badenv.log" || fail "bad .env missing expected diagnostic"

# 6. --skill isolation: syncs .agents/scripts, execs/scpts/inputs.sh, the named skill,
#    .codex/skills/<name>, .devin/skills/<name>, .pi/prompts/<name>.md, and Pi subagent runtime,
#    while leaving AGENTS.md, latexmkrc, and kept hook configs untouched.
SKILL_DIR="${WORK_DIR}/skill-project"
mkdir -p "${SKILL_DIR}"
git_q -C "${SKILL_DIR}" init
printf 'STAGE_REPOSITORY=\x27file://%s\x27\nSTAGE_HARNESSES=claude,codex,devin,pi\n' "${UP}" > "${SKILL_DIR}/.env"
(cd "${SKILL_DIR}" && env -u STAGE_HARNESSES -u STAGE_REPOSITORY "${BASH_BIN}" "${UP}/execs/update.sh" --adopt) \
    > "${WORK_DIR}/skill-adopt.log" 2>&1 || { cat "${WORK_DIR}/skill-adopt.log" >&2; fail "skill-project adopt failed"; }
printf '\n<!-- local agents note -->\n' >> "${SKILL_DIR}/AGENTS.md"
printf '\n# local latexmkrc\n' >> "${SKILL_DIR}/latexmkrc"
rm -f "${SKILL_DIR}/.pi/prompts/stage-subm-packer.md" \
      "${SKILL_DIR}/.devin/skills/stage-subm-packer/SKILL.md" \
      "${SKILL_DIR}/execs/scpts/inputs.sh" \
      "${SKILL_DIR}/.agents/scripts/json.sh"
git_q -C "${SKILL_DIR}" add -A
git_q -C "${SKILL_DIR}" commit -m skill-prep

(cd "${SKILL_DIR}" && env -u STAGE_HARNESSES -u STAGE_REPOSITORY "${BASH_BIN}" execs/update.sh --skill stage-subm-packer) \
    > "${WORK_DIR}/skill-upd.log" 2>&1 || { cat "${WORK_DIR}/skill-upd.log" >&2; fail "--skill update failed"; }
grep -qF '<!-- local agents note -->' "${SKILL_DIR}/AGENTS.md" || fail "--skill overwrote AGENTS.md"
grep -qF '# local latexmkrc' "${SKILL_DIR}/latexmkrc" || fail "--skill overwrote latexmkrc"
[[ -f "${SKILL_DIR}/.pi/prompts/stage-subm-packer.md" ]] || fail "--skill did not restore .pi/prompts/stage-subm-packer.md"
[[ -f "${SKILL_DIR}/.devin/skills/stage-subm-packer/SKILL.md" ]] || fail "--skill did not restore .devin/skills/stage-subm-packer/SKILL.md"
[[ -f "${SKILL_DIR}/execs/scpts/inputs.sh" ]] || fail "--skill did not restore execs/scpts/inputs.sh"
[[ -f "${SKILL_DIR}/.agents/scripts/json.sh" ]] || fail "--skill did not restore .agents/scripts/json.sh"

# Zero python/python3/jq invocations allowed.
if [[ -s "${TRAP_LOG}" ]]; then
    cat "${TRAP_LOG}" >&2
    fail "python/python3/jq was unexpectedly invoked during update.sh tests"
fi

echo 'PASS test_update: Q7 AGENTS/Cursor overwrite, 4 LaTeX configs kept, .dsh/hooks.json AST drift, --ref <sha>, zero symlink churn, self-update re-exec, --prune-retired, --adopt check-ignore (incl. mates/), BOM/CRLF .env, --skill & zero-Python/jq'
