#!/usr/bin/env bash
# STAGE upstream consistency check.
#
# Guards the invariants the shared skill store plus six named harness trees, the
# shared agent instructions, and the workflow docs
# are supposed to keep while being maintained by hand. The trees hold the same
# sixteen skills and share their workflow shape. Explicit harness-local
# capabilities are exceptions only when a dedicated check below pins both the
# enhanced harness and the absence of that contract elsewhere; unguarded drift
# remains a bug, and nothing but this script looks for it.
#
# Run from anywhere inside the repo:  bash .github/scripts/check_consistency.sh
# Exits non-zero if any check fails. Upstream-maintainer tooling only — this
# directory is not synced into paper repositories by execs/update.sh.
set -uo pipefail
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
cd "${ROOT_DIR}" || exit 1

TEMP_DIRS=()
TMP_DIR=""
make_temp_dir() { # $1 = prefix; sets TMP_DIR and registers it for cleanup
    TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/$1.XXXXXX")" || { TMP_DIR=""; return 1; }
    TEMP_DIRS+=("${TMP_DIR}")
}
cleanup() {
    local d
    for d in ${TEMP_DIRS[@]+"${TEMP_DIRS[@]}"}; do
        [[ -n "${d}" && -e "${d}" ]] || continue
        chmod -R u+rwX "${d}" 2>/dev/null || true
        rm -rf -- "${d}"
    done
}
trap cleanup EXIT INT TERM

SKILL_ROOTS=(.agents/skills .claude/skills .cursor/skills .dsh/skills .kimi-code/skills .pi/skills .qwen/skills)
# The six named trees guard implicit invocation through SKILL.md frontmatter;
# Codex does it through .codex/skills/*/agents/openai.yaml instead (check 4).
FRONTMATTER_ROOTS=(.claude/skills .cursor/skills .dsh/skills .kimi-code/skills .pi/skills .qwen/skills)
CONV_EN="docs/mds/stage-workflow/writing-workflow-conventions.md"

FAILURES=0
fail() { printf 'FAIL  %s\n' "$*"; FAILURES=$(( FAILURES + 1 )); }
note() { printf 'ok    %s\n' "$*"; }
section() { printf '\n== %s ==\n' "$*"; }

list_skills() { # $1 = skill root
    find "$1" -mindepth 1 -maxdepth 1 -type d | sed 's|.*/||' | sort
}

frontmatter_has_line() { # $1 = file, $2 = exact line expected inside the leading --- block
    awk -v want="$2" 'NR == 1 { if ($0 !~ /^---[ \t]*$/) exit 1; next } /^---[ \t]*$/ { exit } $0 == want { found = 1; exit } END { exit !found }' "$1"
}

description_len() { # $1 = SKILL.md -> character length of its frontmatter description
    awk '
        NR == 1 { if ($0 !~ /^---[ \t]*$/) exit; fm = 1; next }
        fm && /^---[ \t]*$/ { exit }
        fm && /^description:/ { grab = 1; desc_line = NR; sub(/^description:[ \t]*/, ""); sub(/^[>|][-+]?[ \t]*$/, "") }
        fm && grab && NR > desc_line && /^[A-Za-z_-]+:/ { exit }
        grab { gsub(/^[ \t]+|[ \t]+$/, ""); if (length($0)) body = body (length(body) ? " " : "") $0 }
        END { print body }
    ' "$1" | perl -CSD -Mutf8 -ne 'chomp; $n += length; END { print $n + 0 }'
}

# 0. Generated trees and shared-link topology match their declared source.
section "Generated harness trees"
if ! perl -c .github/scripts/port/port.pl >/dev/null 2>&1; then
    fail ".github/scripts/port/port.pl failed perl -c"
fi
if [[ ! -f .github/scripts/port/port.conf ]]; then
    fail ".github/scripts/port/port.conf is missing"
fi
for ovr in .github/scripts/port/*.overrides; do
    if [[ -e "${ovr}" ]]; then
        fail "STAGE keeps 0 .overrides files (found ${ovr})"
    fi
done
if bash .github/scripts/port.sh --check; then
    note "all six harness trees and 39 derived targets reproduce from .agents/skills and AGENTS.md (0 overrides)"
else
    fail ".github/scripts/port.sh --check failed"
fi
claude_status_fm="$(bash .github/scripts/port.sh --print-claude-frontmatter stage-flow-status 2>/dev/null || true)"
for want_fm in 'model: sonnet' 'effort: medium' 'context: fork' 'background: false'; do
    grep -Fqx -- "${want_fm}" <<< "${claude_status_fm}" || {
        fail "port.sh --print-claude-frontmatter stage-flow-status missing '${want_fm}'"
    }
done

link_errors=0
for root in .claude/skills .cursor/skills .dsh/skills .kimi-code/skills .pi/skills .qwen/skills; do
    while IFS= read -r link; do
        target="$(readlink "${link}")"
        case "${target}" in
            ../../.agents/skills/*|../../../.agents/skills/*|../../../../.agents/skills/*) ;;
            *) fail "${link} points outside .agents/skills: ${target}"; link_errors=1 ;;
        esac
        [[ -e "${link}" ]] || { fail "${link} is broken"; link_errors=1; }
    done < <(find "${root}" -type l | sort)
done
manifest_links=0
while IFS= read -r link; do
    manifest_links=$(( manifest_links + 1 ))
    target="$(readlink "${link}")"
    [[ "${target}" == ../../../../.codex/skills/*/agents/openai.yaml ]] || {
        fail "${link} must point to its .codex/skills manifest, got ${target}"
        link_errors=1
    }
    [[ -e "${link}" ]] || { fail "${link} is broken"; link_errors=1; }
done < <(find .agents/skills -path '*/agents/openai.yaml' -type l | sort)
(( manifest_links == 16 )) || { fail ".agents has ${manifest_links} openai.yaml links, expected 16"; link_errors=1; }
real_manifests="$(find .codex/skills -path '*/agents/openai.yaml' -type f | wc -l | tr -d ' ')"
(( real_manifests == 16 )) || { fail ".codex has ${real_manifests} real openai.yaml manifests, expected 16"; link_errors=1; }
(( link_errors == 0 )) && note "shared links resolve only through .agents; 16 Codex manifests live under .codex"

# 1. The seven roots carry the same, non-empty set of skill directories.
section "Skill directory sets"
SKILLS="$(list_skills "${SKILL_ROOTS[0]}")"
if [[ -z "${SKILLS}" ]]; then
    fail "${SKILL_ROOTS[0]} contains no skill directories"
else
    for root in "${SKILL_ROOTS[@]:1}"; do
        if [[ "$(list_skills "${root}")" != "${SKILLS}" ]]; then
            fail "${root} skill set differs from ${SKILL_ROOTS[0]}:"
            diff <(printf '%s\n' "${SKILLS}") <(list_skills "${root}") | sed 's/^/      /'
        fi
    done
    note "$(printf '%s\n' "${SKILLS}" | wc -l | tr -d ' ') skills, same set in all seven roots"
fi

# 2. Frontmatter name matches the directory name in every tree.
section "Frontmatter name = directory name"
name_errors=0
for root in "${SKILL_ROOTS[@]}"; do
    while IFS= read -r skill; do
        manifest="${root}/${skill}/SKILL.md"
        if [[ ! -f "${manifest}" ]]; then
            fail "${manifest} is missing"
            name_errors=1
            continue
        fi
        if ! frontmatter_has_line "${manifest}" "name: ${skill}"; then
            fail "${manifest}: frontmatter name does not match directory '${skill}'"
            name_errors=1
        fi
    done < <(printf '%s\n' "${SKILLS}")
done
(( name_errors == 0 )) && note "every manifest's name matches its directory"

# 3. Per-skill file inventory is identical across the seven roots, apart from the
#    Codex-only agents/ manifest directory.
section "File inventory parity (ignoring .agents agents/ manifests)"
parity_errors=0
while IFS= read -r skill; do
    baseline="$(cd ".agents/skills/${skill}" && find -L . -type f ! -path './agents/*' | sort)"
    for root in "${SKILL_ROOTS[@]:1}"; do
        listing="$(cd "${root}/${skill}" && find -L . -type f ! -path './agents/*' | sort)"
        if [[ "${listing}" != "${baseline}" ]]; then
            fail "${root}/${skill} file set differs from .agents/skills/${skill}:"
            diff <(printf '%s\n' "${baseline}") <(printf '%s\n' "${listing}") | sed 's/^/      /'
            parity_errors=1
        fi
    done
done < <(printf '%s\n' "${SKILLS}")
(( parity_errors == 0 )) && note "file sets match across all seven trees"

# 4. The slash-only set is one decision expressed in seven places, and they must
#    agree. The conventions roster (§11) marks it with † and is what every skill
#    run loads; the six named trees enforce it with
#    `disable-model-invocation: true`;
#    Codex enforces it with `allow_implicit_invocation: false` in
#    agents/openai.yaml. A skill guarded in one place and not the others runs
#    unrequested on exactly the harnesses that forgot it — the failure mode is
#    silent, and it is the mode this check exists for.
section "Slash-only guard agreement"
guard_errors=0
SLASH_ONLY="$(sed -nE 's/^\| `(stage-[a-z-]+)` † \|.*/\1/p' "${CONV_EN}" | sort)"
if [[ -z "${SLASH_ONLY}" ]]; then
    fail "${CONV_EN} marks no skill with † in its §11 roster; the slash-only set cannot be resolved"
    guard_errors=1
fi

while IFS= read -r skill; do
    manifest=".codex/skills/${skill}/agents/openai.yaml"
    if [[ ! -f "${manifest}" ]]; then
        fail "${manifest} is missing; every Codex skill needs its interface manifest"
        guard_errors=1
        continue
    fi
    policy="$(sed -nE 's/^[[:space:]]*allow_implicit_invocation:[[:space:]]*(true|false)[[:space:]]*$/\1/p' "${manifest}")"
    if [[ -z "${policy}" ]]; then
        fail "${manifest}: allow_implicit_invocation is absent or not literally true/false"
        guard_errors=1
        continue
    fi

    want_guarded=false
    grep -qxF "${skill}" <<< "${SLASH_ONLY}" && want_guarded=true

    if [[ "${want_guarded}" == true && "${policy}" != "false" ]]; then
        fail "${manifest}: ${skill} is slash-only in the conventions roster but allows implicit invocation"
        guard_errors=1
    fi
    if [[ "${want_guarded}" == false && "${policy}" != "true" ]]; then
        fail "${manifest}: ${skill} is not slash-only in the conventions roster but forbids implicit invocation"
        guard_errors=1
    fi

    for root in "${FRONTMATTER_ROOTS[@]}"; do
        has=false
        frontmatter_has_line "${root}/${skill}/SKILL.md" "disable-model-invocation: true" && has=true
        if [[ "${want_guarded}" != "${has}" ]]; then
            if [[ "${want_guarded}" == true ]]; then
                fail "${root}/${skill}/SKILL.md: slash-only in the conventions roster but no 'disable-model-invocation: true'"
            else
                fail "${root}/${skill}/SKILL.md: carries 'disable-model-invocation: true' but is not slash-only in the conventions roster"
            fi
            guard_errors=1
        fi
    done
done < <(printf '%s\n' "${SKILLS}")
#    Devin reads .agents/skills natively and its manifests carry no guard, so
#    each † skill gets a user-only wrapper under .devin/skills that shadows it;
#    a wrapper for an unmarked skill would hide it from Devin's own starts.
while IFS= read -r skill; do
    has=false
    [[ -f ".devin/skills/${skill}/SKILL.md" ]] && has=true
    want=false
    grep -qxF "${skill}" <<< "${SLASH_ONLY}" && want=true
    if [[ "${has}" != "${want}" ]]; then
        fail ".devin/skills/${skill}: a user-only wrapper exists exactly for the skills the conventions roster marks †"
        guard_errors=1
    elif [[ "${has}" == true ]]; then
        if ! grep -qF ".agents/skills/${skill}/SKILL.md" ".devin/skills/${skill}/SKILL.md"; then
            fail ".devin/skills/${skill}/SKILL.md does not read .agents/skills/${skill}/SKILL.md"
            guard_errors=1
        fi
        if ! frontmatter_has_line ".devin/skills/${skill}/SKILL.md" "name: ${skill}" || \
           ! frontmatter_has_line ".devin/skills/${skill}/SKILL.md" "triggers:" || \
           ! frontmatter_has_line ".devin/skills/${skill}/SKILL.md" "  - user"; then
            fail ".devin/skills/${skill}/SKILL.md lacks name: ${skill} or user-only triggers frontmatter"
            guard_errors=1
        fi
    fi
done < <(printf '%s\n' "${SKILLS}")
devin_expected="$(printf '%s\nstage\nstage-auto\n' "${SLASH_ONLY}" | sort)"
devin_actual="$(list_skills .devin/skills)"
if [[ "${devin_actual}" != "${devin_expected}" ]]; then
    fail ".devin/skills directory set differs from {stage, stage-auto} + † skills:"
    diff <(printf '%s\n' "${devin_expected}") <(printf '%s\n' "${devin_actual}") | sed 's/^/      /'
    guard_errors=1
fi
agy_expected=$'stage\nstage-auto'
agy_actual="$(list_skills .agy/skills)"
if [[ "${agy_actual}" != "${agy_expected}" ]]; then
    fail ".agy/skills directory set differs from {stage, stage-auto}:"
    diff <(printf '%s\n' "${agy_expected}") <(printf '%s\n' "${agy_actual}") | sed 's/^/      /'
    guard_errors=1
fi
if [[ ! -f .devin/rules/skill-roots.md ]] || \
   ! frontmatter_has_line .devin/rules/skill-roots.md "trigger: always_on"; then
    fail ".devin/rules/skill-roots.md is missing or lacks trigger: always_on frontmatter"
    guard_errors=1
else
    while IFS= read -r skill; do
        grep -qF "\`${skill}\`" .devin/rules/skill-roots.md || {
            fail ".devin/rules/skill-roots.md does not list † skill ${skill}"
            guard_errors=1
        }
    done < <(printf '%s\n' "${SLASH_ONLY}")
fi
(( guard_errors == 0 )) && note "$(printf '%s\n' "${SLASH_ONLY}" | wc -l | tr -d ' ') slash-only skills guarded identically across all skill trees and Devin wrappers"

# 4a. The full /stage router is neutral content and lives once under .agents,
#     English only: it has no Chinese reading edition, and a run in Chinese
#     follows the English roster and replies in Chinese.
#     Native command files adapt only their harness's argument syntax and skill
#     mechanism. Copying the roster into those files creates four policy surfaces
#     whose explicit-only set can drift independently.
section "Shared request router"
router_errors=0
ROUTER=".agents/commands/stage.md"
router_rows() { # $1 = router file, $2 = row regex -> matching skill names, sorted
    sed -nE "$2" "$1" | sort
}
ROUTER_ANY='s/^\| `(stage-[a-z-]+)` \|.*$/\1/p'
ROUTER_DAGGER='s/^\| `(stage-[a-z-]+)` \| † \|.*$/\1/p'
for router in "${ROUTER}"; do
    if [[ ! -f "${router}" ]]; then
        fail "${router} is missing"
        router_errors=1
        continue
    fi
    ROUTER_SKILLS="$(router_rows "${router}" "${ROUTER_ANY}")"
    if [[ "${ROUTER_SKILLS}" != "${SKILLS}" ]]; then
        fail "${router} roster differs from the shared skill set:"
        diff <(printf '%s\n' "${SKILLS}") <(printf '%s\n' "${ROUTER_SKILLS}") | sed 's/^/      /'
        router_errors=1
    fi
    ROUTER_SLASH_ONLY="$(router_rows "${router}" "${ROUTER_DAGGER}")"
    if [[ "${ROUTER_SLASH_ONLY}" != "${SLASH_ONLY}" ]]; then
        fail "${router} explicit-only set differs from conventions §11:"
        diff <(printf '%s\n' "${SLASH_ONLY}") <(printf '%s\n' "${ROUTER_SLASH_ONLY}") | sed 's/^/      /'
        router_errors=1
    fi
done
if [[ -e .agents/commands/stage.zh-CN.md ]]; then
    fail ".agents/commands/stage.zh-CN.md: STAGE ships no Chinese edition of the router; the English one is the only copy"
    router_errors=1
fi

while IFS='|' read -r wrapper argument_marker; do
    [[ -n "${wrapper}" ]] || continue
    if [[ ! -f "${wrapper}" ]]; then
        fail "missing native request-router entry point: ${wrapper}"
        router_errors=1
        continue
    fi
    grep -qF 'Read `.agents/commands/stage.md`' "${wrapper}" || {
        fail "${wrapper} does not delegate to the shared router"
        router_errors=1
    }
    grep -qF -- "${argument_marker}" "${wrapper}" || {
        fail "${wrapper} does not carry its native argument marker ${argument_marker}"
        router_errors=1
    }
    if grep -qE '^\| `stage-[a-z-]+`' "${wrapper}"; then
        fail "${wrapper} duplicates the roster owned by ${ROUTER}"
        router_errors=1
    fi
done <<'EOF'
.claude/commands/stage.md|[$ARGUMENTS]
.cursor/commands/stage.md|beside `/stage`
.pi/prompts/stage.md|[$@]
.qwen/commands/stage.md|[{{args}}]
EOF
for skill_router in .agy/skills/stage/SKILL.md .devin/skills/stage/SKILL.md; do
    if [[ ! -f "${skill_router}" ]] || \
       ! frontmatter_has_line "${skill_router}" "name: stage" || \
       ! grep -qF 'Read `.agents/commands/stage.md`' "${skill_router}" || \
       ! grep -qF 'STAGE_LANG=en|zh' "${skill_router}" || \
       grep -qF 'stage.zh-CN.md' "${skill_router}"; then
        fail "${skill_router} is not a valid explicit-only wrapper around the shared router"
        router_errors=1
    elif grep -qE '^\| `stage-[a-z-]+`' "${skill_router}"; then
        fail "${skill_router} duplicates the roster owned by ${ROUTER}"
        router_errors=1
    fi
done
frontmatter_has_line .agy/skills/stage/SKILL.md "disable-model-invocation: true" || {
    fail ".agy/skills/stage/SKILL.md lacks disable-model-invocation: true"
    router_errors=1
}
if ! frontmatter_has_line .devin/skills/stage/SKILL.md "triggers:" || \
   ! frontmatter_has_line .devin/skills/stage/SKILL.md "  - user"; then
    fail ".devin/skills/stage/SKILL.md lacks user-only triggers frontmatter"
    router_errors=1
fi
(( router_errors == 0 )) && note "one English neutral roster drives file-based and skill-based native /stage entry points"

# 4b. Kimi exposes /stage as an explicit-only plugin skill. The plugin owns
#     only the native invocation adapter; the roster remains under .agents.
section "Kimi STAGE command plugin layout"
kimi_plugin_errors=0
KIMI_MARKETPLACE=".kimi-code/plugins/marketplace.json"
KIMI_PLUGIN_ROOT=".kimi-code/plugins/stage"
if ! perl -MJSON::PP=decode_json -e '
    sub load { local $/; open my $f, "<:raw", $_[0] or die; decode_json(<$f>) }
    my ($m, $p) = (load($ARGV[0]), load($ARGV[1]));
    my $e = $m->{plugins};
    die unless ($m->{version} // "") eq "2" && ref($e) eq "ARRAY" && @$e == 1;
    my $x = $e->[0];
    die unless keys(%$x) == 3 && ($x->{id} // "") eq "stage" && ($x->{displayName} // "") eq "STAGE" && ($x->{source} // "") eq "./.kimi-code/plugins/stage";
    die unless ($p->{name} // "") eq "stage" && ($p->{skills} // "") eq "./skills/";
' "${KIMI_MARKETPLACE}" "${KIMI_PLUGIN_ROOT}/.kimi-plugin/plugin.json" 2>/dev/null; then
    fail "Kimi STAGE plugin or marketplace metadata is invalid"
    kimi_plugin_errors=1
fi
KIMI_ROUTER_SKILL="${KIMI_PLUGIN_ROOT}/skills/stage/SKILL.md"
if [[ ! -f "${KIMI_ROUTER_SKILL}" ]] || \
   ! frontmatter_has_line "${KIMI_ROUTER_SKILL}" "name: stage" || \
   ! frontmatter_has_line "${KIMI_ROUTER_SKILL}" "disableModelInvocation: true" || \
   ! grep -qF 'Read `.agents/commands/stage.md`' "${KIMI_ROUTER_SKILL}" || \
   ! grep -qF '/skill:stage-<name> <argument>' "${KIMI_ROUTER_SKILL}"; then
    fail "${KIMI_ROUTER_SKILL} is not the explicit-only Kimi adapter around the shared router"
    kimi_plugin_errors=1
elif grep -qE '^\| `stage-[a-z-]+`' "${KIMI_ROUTER_SKILL}"; then
    fail "${KIMI_ROUTER_SKILL} duplicates the roster owned by ${ROUTER}"
    kimi_plugin_errors=1
fi
if ! grep -qF 'STAGE_LANG=en|zh' "${KIMI_ROUTER_SKILL}" || \
   grep -qF 'stage.zh-CN.md' "${KIMI_ROUTER_SKILL}"; then
    fail "${KIMI_ROUTER_SKILL} does not resolve the reply language over the English-only router"
    kimi_plugin_errors=1
fi
(( kimi_plugin_errors == 0 )) && note "Kimi owns one explicit-only /stage adapter around the shared router"

# 4c. DSH exposes /stage through a zero-dependency Cordis bundle. Its handler
#     injects the request into a follow-up turn that reads the shared router;
#     neither the package patch nor the JavaScript may carry a second roster.
section "DSH STAGE command bundle layout"
dsh_command_errors=0
DSH_COMMAND_ROOT=".dsh/commands/stage"
if ! perl -MJSON::PP=decode_json -e '
    local $/; open my $f, "<:raw", $ARGV[0] or die; my $p = decode_json(<$f>);
    die unless ($p->{name} // "") eq "stage" && $p->{private} && ($p->{type} // "") eq "module"
        && ($p->{main} // "") eq "lib/index.js" && (($p->{dsh}{bundle}{patch} // "") eq "./cordis.patch.yml");
' "${DSH_COMMAND_ROOT}/package.json" 2>/dev/null; then
    fail "${DSH_COMMAND_ROOT}/package.json is not a DSH command bundle"
    dsh_command_errors=1
fi
if ! grep -qE '^[[:space:]]*- id: stage[[:space:]]*$' "${DSH_COMMAND_ROOT}/cordis.patch.yml" || \
   ! grep -qE "^[[:space:]]*name: 'stage'[[:space:]]*$" "${DSH_COMMAND_ROOT}/cordis.patch.yml"; then
    fail "${DSH_COMMAND_ROOT}/cordis.patch.yml does not insert the stage command plugin"
    dsh_command_errors=1
fi
DSH_COMMAND_IMPL="${DSH_COMMAND_ROOT}/lib/index.js"
if ! node --check "${DSH_COMMAND_IMPL}" >/dev/null 2>&1 || \
   ! grep -qF 'const name = "stage";' "${DSH_COMMAND_IMPL}" || \
   ! grep -qF 'ctx.commands.register({' "${DSH_COMMAND_IMPL}" || \
   ! grep -qF 'recordInput: false' "${DSH_COMMAND_IMPL}" || \
   ! grep -qF 'Read `.agents/commands/stage.md`' "${DSH_COMMAND_IMPL}" || \
   ! grep -qF 'select `stage-flow-status`' "${DSH_COMMAND_IMPL}"; then
    fail "${DSH_COMMAND_IMPL} is not the thin DSH adapter around the shared router"
    dsh_command_errors=1
elif grep -qE '^\| `stage-[a-z-]+`' "${DSH_COMMAND_IMPL}"; then
    fail "${DSH_COMMAND_IMPL} duplicates the roster owned by ${ROUTER}"
    dsh_command_errors=1
fi
(( dsh_command_errors == 0 )) && note "DSH owns one zero-dependency /stage adapter around the shared router"

# 4d. Codex gets the generic router through one plugin owned entirely by
#     .codex. .agents exposes only the marketplace file the host discovers;
#     linking the directory would leak every Codex-private plugin into a shared
#     namespace and turn future harness support there into a collision.
section "Codex STAGE plugin layout"
plugin_errors=0
MARKETPLACE=".codex/plugins/marketplace.json"
PLUGIN_ROOT=".codex/plugins/stage"
DISCOVERY=".agents/plugins/marketplace.json"
if [[ ! -L "${DISCOVERY}" ]]; then
    fail "${DISCOVERY} is not a file symlink"
    plugin_errors=1
elif [[ "$(readlink "${DISCOVERY}")" != "../../.codex/plugins/marketplace.json" ]]; then
    fail "${DISCOVERY} does not point to ../../.codex/plugins/marketplace.json"
    plugin_errors=1
elif ! cmp -s "${DISCOVERY}" "${MARKETPLACE}"; then
    fail "${DISCOVERY} does not resolve to ${MARKETPLACE}"
    plugin_errors=1
fi
if ! perl -MJSON::PP=decode_json -e '
    sub load { local $/; open my $f, "<:raw", $_[0] or die; decode_json(<$f>) }
    my ($m, $p) = (load($ARGV[0]), load($ARGV[1]));
    my $e = $m->{plugins};
    die unless ($m->{name} // "") eq "stage" && ref($e) eq "ARRAY" && @$e == 1;
    my $x = $e->[0];
    my $src = $x->{source} || {}; my $pol = $x->{policy} || {};
    die unless ($x->{name} // "") eq "stage" && keys(%$src) == 2 && ($src->{source} // "") eq "local" && ($src->{path} // "") eq "./.codex/plugins/stage";
    die unless keys(%$pol) == 2 && ($pol->{installation} // "") eq "AVAILABLE" && ($pol->{authentication} // "") eq "ON_INSTALL" && ($x->{category} // "") eq "Productivity";
    die unless ($p->{name} // "") eq "stage" && ($p->{skills} // "") eq "./skills/";
' "${MARKETPLACE}" "${PLUGIN_ROOT}/.codex-plugin/plugin.json" 2>/dev/null; then
    fail "Codex STAGE plugin or marketplace metadata is invalid"
    plugin_errors=1
fi
if [[ ! -f "${PLUGIN_ROOT}/skills/stage/SKILL.md" ]] || \
   ! frontmatter_has_line "${PLUGIN_ROOT}/skills/stage/SKILL.md" "name: stage" || \
   ! grep -qF 'Read `.agents/commands/stage.md`' "${PLUGIN_ROOT}/skills/stage/SKILL.md" || \
   ! grep -qF 'allow_implicit_invocation: false' "${PLUGIN_ROOT}/skills/stage/agents/openai.yaml"; then
    fail "${PLUGIN_ROOT}/skills/stage is not the explicit-only wrapper around the shared router"
    plugin_errors=1
fi
if ! grep -qF 'STAGE_LANG=en|zh' "${PLUGIN_ROOT}/skills/stage/SKILL.md" || \
   grep -qF 'stage.zh-CN.md' "${PLUGIN_ROOT}/skills/stage/SKILL.md"; then
    fail "${PLUGIN_ROOT}/skills/stage/SKILL.md does not resolve the reply language over the English-only router"
    plugin_errors=1
fi
(( plugin_errors == 0 )) && note "Codex owns one stage plugin; .agents exposes only its marketplace file"

# 4e. All three package-based routers move through adopt and full updates, old
#      refs may omit the later Kimi/DSH packages, and both README editions give
#      the same host setup commands.
section "Router deployment and documentation"
deployment_errors=0
for router_tree in ".codex/plugins" ".dsh/commands" ".kimi-code/plugins" ".agy/skills" ".devin/skills"; do
    if [[ "$(grep -Fxc "        \"${router_tree}\"" execs/update.sh)" -ne 2 ]]; then
        fail "execs/update.sh must carry ${router_tree} in both adopt and full-update paths"
        deployment_errors=1
    fi
done
for optional_tree in ".dsh/commands" ".kimi-code/plugins" ".agy/skills" ".devin/skills"; do
    if ! grep -qF "\"${optional_tree}\")" execs/update.sh; then
        fail "execs/update.sh does not allow an older ref to omit ${optional_tree}"
        deployment_errors=1
    fi
done
if ! grep -qF 'if is_optional_path "${tree}"; then' execs/update.sh; then
    fail "execs/update.sh --adopt does not skip router packages absent from an older ref"
    deployment_errors=1
fi
for readme in README.md README.zh-CN.md; do
    for command in \
        'codex plugin marketplace add .' \
        'codex plugin add stage@stage' \
        '/plugins install ./.kimi-code/plugins/stage' \
        '/reload' \
        'dsh plugin --profile YOUR_PROFILE add ./.dsh/commands/stage' \
        'dsh --profile YOUR_PROFILE --dump-config'; do
        if ! grep -qF "${command}" "${readme}"; then
            fail "${readme} omits router setup step: ${command}"
            deployment_errors=1
        fi
    done
    for shared_topic in \
        'STAGE_LANG' \
        'STAGE_HARNESSES' \
        '/stage-auto' \
        '$stage-auto' \
        'INVOLVE=low' \
        '.stage/memory/' \
        'bash execs/update.sh --diff' \
        'bash execs/update.sh TAG_OR_BRANCH' \
        'bash execs/update.sh --harnesses claude' \
        'bash execs/update.sh --skill stage-flow-status' \
        '--adopt' \
        '--force'; do
        if ! grep -qF -- "${shared_topic}" "${readme}"; then
            fail "${readme} omits shared setup or update topic: ${shared_topic}"
            deployment_errors=1
        fi
    done
done
(( deployment_errors == 0 )) && note "all router packages update by harness, tolerate older refs, and share one setup template"

# 4f. /stage-auto is the explicit goal-run grant (conventions §11.5): one shared
#     procedure under .agents/commands, thin native entry points in every
#     harness, each explicit-only. Typing it authorizes starting all 16 skills
#     needed for the goal — including the six explicit-only (†) skills, each
#     announced in one line, dispatched via one subagent reading its
#     harness-owned SKILL.md in full with involve=<level>, logged as
#     "what matched → what ran → what it wrote", and tracked with a per-target
#     Q&A ledger across multi-turn restarts — while keeping generic /stage
#     guarded and preserving every mandatory confirmation point and safety
#     boundary. STAR's launch machinery (stop=, auto=unattended, .await, tier=)
#     stays out of all of them, and the procedure and its wrappers ship in
#     English only: a zh-CN copy would be listed by its host as a second
#     command.
section "Goal run grant (/stage-auto)"
auto_errors=0
AUTO_PROCEDURE=".agents/commands/stage-auto.md"
AUTO_GRANT='grants starting it'
AUTO_SUBAGENT='dispatch one subagent'
AUTO_LOG='what matched → what ran → what it wrote'
AUTO_FORBIDDEN='A skill marked † is never started|marked † is never started|never starts the six †|stopping at any †|stopping at any skill marked †|stopping at any explicit-only'
AUTO_STAR='stop=|auto=unattended|\.await'
if [[ ! -f "${AUTO_PROCEDURE}" ]]; then
    fail "${AUTO_PROCEDURE} is missing"
    auto_errors=1
else
    while IFS= read -r skill; do
        grep -qF "\`${skill}\`" "${AUTO_PROCEDURE}" || {
            fail "${AUTO_PROCEDURE} does not name ${skill} among the † skills covered by the explicit grant"
            auto_errors=1
        }
    done < <(printf '%s\n' "${SLASH_ONLY}")
    grep -qF 'Green lint is never the check' "${AUTO_PROCEDURE}" || {
        fail "${AUTO_PROCEDURE} lost the rule that green lint is never a goal run's check"
        auto_errors=1
    }
    for required in "${AUTO_SUBAGENT}" "${AUTO_LOG}" 'Q&A ledger'; do
        grep -qF -- "${required}" "${AUTO_PROCEDURE}" || {
            fail "${AUTO_PROCEDURE} does not state '${required}'"
            auto_errors=1
        }
    done
    if grep -qE "${AUTO_FORBIDDEN}" "${AUTO_PROCEDURE}"; then
        fail "${AUTO_PROCEDURE} still carries retired claim that /stage-auto never starts or stops at † skills"
        auto_errors=1
    fi
    if grep -qE "${AUTO_STAR}|tier=" "${AUTO_PROCEDURE}"; then
        fail "${AUTO_PROCEDURE} carries STAR's grant machinery (stop=, auto=unattended, .await, tier=)"
        auto_errors=1
    fi
    if grep -qE '^\| `stage-[a-z-]+`' "${AUTO_PROCEDURE}"; then
        fail "${AUTO_PROCEDURE} duplicates the roster owned by ${ROUTER}"
        auto_errors=1
    fi
fi
while IFS='|' read -r wrapper argument_marker; do
    [[ -n "${wrapper}" ]] || continue
    if [[ ! -f "${wrapper}" ]]; then
        fail "missing native goal-run entry point: ${wrapper}"
        auto_errors=1
        continue
    fi
    if ! grep -qF 'Read `.agents/commands/stage-auto.md`' "${wrapper}" || \
       ! grep -qF -- "${argument_marker}" "${wrapper}" || \
       ! grep -qF -- "${AUTO_GRANT}" "${wrapper}" || \
       ! grep -qF -- "${AUTO_SUBAGENT}" "${wrapper}" || \
       ! grep -qF -- "${AUTO_LOG}" "${wrapper}"; then
        fail "${wrapper} does not delegate to ${AUTO_PROCEDURE} with its native argument marker ${argument_marker}, or drops the explicit-grant subagent dispatch wording"
        auto_errors=1
    fi
    if grep -qE "${AUTO_FORBIDDEN}" "${wrapper}"; then
        fail "${wrapper} still claims /stage-auto never starts or stops at † skills"
        auto_errors=1
    fi
    if grep -qE '^\| `stage-[a-z-]+`' "${wrapper}"; then
        fail "${wrapper} duplicates the roster owned by ${ROUTER}"
        auto_errors=1
    fi
done <<'EOF'
.claude/commands/stage-auto.md|[$ARGUMENTS]
.cursor/commands/stage-auto.md|beside `/stage-auto`
.pi/prompts/stage-auto.md|[$@]
.qwen/commands/stage-auto.md|[{{args}}]
EOF
if [[ -f .claude/commands/stage-auto.md ]] && \
   ! frontmatter_has_line .claude/commands/stage-auto.md 'disable-model-invocation: true'; then
    fail '.claude/commands/stage-auto.md must stay user-only (disable-model-invocation: true)'
    auto_errors=1
fi
CODEX_AUTO_SKILL="${PLUGIN_ROOT}/skills/stage-auto/SKILL.md"
if [[ ! -f "${CODEX_AUTO_SKILL}" ]] || \
   ! frontmatter_has_line "${CODEX_AUTO_SKILL}" 'name: stage-auto' || \
   ! grep -qF 'Read `.agents/commands/stage-auto.md`' "${CODEX_AUTO_SKILL}" || \
   ! grep -qF 'allow_implicit_invocation: false' "${PLUGIN_ROOT}/skills/stage-auto/agents/openai.yaml" || \
   ! grep -qF '$stage-auto' "${PLUGIN_ROOT}/.codex-plugin/plugin.json" || \
   ! grep -qF -- '- `$stage-<name> <argument>` is the spelling' "${CODEX_AUTO_SKILL}" || \
   ! grep -qF -- "${AUTO_GRANT}" "${CODEX_AUTO_SKILL}" || \
   ! grep -qF -- "${AUTO_SUBAGENT}" "${CODEX_AUTO_SKILL}" || \
   ! grep -qF -- "${AUTO_LOG}" "${CODEX_AUTO_SKILL}" || \
   grep -qE "${AUTO_FORBIDDEN}" "${CODEX_AUTO_SKILL}" "${PLUGIN_ROOT}/.codex-plugin/plugin.json"; then
    fail "${PLUGIN_ROOT} does not carry the explicit-only \$stage-auto wrapper around ${AUTO_PROCEDURE} with explicit-grant subagent dispatch and \$stage-<name> spelling"
    auto_errors=1
fi
KIMI_AUTO_SKILL="${KIMI_PLUGIN_ROOT}/skills/stage-auto/SKILL.md"
if [[ ! -f "${KIMI_AUTO_SKILL}" ]] || \
   ! frontmatter_has_line "${KIMI_AUTO_SKILL}" 'name: stage-auto' || \
   ! frontmatter_has_line "${KIMI_AUTO_SKILL}" 'disableModelInvocation: true' || \
   ! grep -qF 'Read `.agents/commands/stage-auto.md`' "${KIMI_AUTO_SKILL}" || \
   ! grep -qF '/stage-auto' "${KIMI_PLUGIN_ROOT}/.kimi-plugin/plugin.json" || \
   ! grep -qF -- '- `/skill:stage-<name> <argument>` is the spelling' "${KIMI_AUTO_SKILL}" || \
   ! grep -qF -- "${AUTO_GRANT}" "${KIMI_AUTO_SKILL}" || \
   ! grep -qF -- "${AUTO_SUBAGENT}" "${KIMI_AUTO_SKILL}" || \
   ! grep -qF -- "${AUTO_LOG}" "${KIMI_AUTO_SKILL}" || \
   grep -qE "${AUTO_FORBIDDEN}" "${KIMI_AUTO_SKILL}" "${KIMI_PLUGIN_ROOT}/.kimi-plugin/plugin.json"; then
    fail "${KIMI_PLUGIN_ROOT} does not carry the explicit-only /stage-auto wrapper around ${AUTO_PROCEDURE} with explicit-grant subagent dispatch and /skill:stage-<name> spelling"
    auto_errors=1
fi
if ! grep -qF 'name: "stage-auto",' "${DSH_COMMAND_IMPL}" || \
   ! grep -qF 'Read `.agents/commands/stage-auto.md`' "${DSH_COMMAND_IMPL}" || \
   ! grep -qF "except \`/stage-auto <goal>\`, which DSH registers as a command" "${DSH_COMMAND_IMPL}" || \
   ! grep -qF '/stage-auto' "${DSH_COMMAND_ROOT}/cordis.patch.yml"; then
    fail "${DSH_COMMAND_ROOT} does not also register /stage-auto, or its follow-ups do not respell /stage-<name> while keeping /stage-auto"
    auto_errors=1
fi
if ! grep -qF 'so ask for one' "${DSH_COMMAND_IMPL}" || \
   ! grep -qF 'the DSH-owned copy under `.dsh/skills/`' "${DSH_COMMAND_IMPL}" || \
   ! grep -qF -- "${AUTO_GRANT}" "${DSH_COMMAND_IMPL}" || \
   ! grep -qF -- "${AUTO_SUBAGENT}" "${DSH_COMMAND_IMPL}" || \
   ! grep -qF -- "${AUTO_LOG}" "${DSH_COMMAND_IMPL}" || \
   grep -qE "${AUTO_FORBIDDEN}" "${DSH_COMMAND_IMPL}"; then
    fail "${DSH_COMMAND_IMPL}'s /stage-auto follow-up does not ask for a missing goal, name the .dsh/skills copy it starts, or carry explicit-grant subagent dispatch for † skills"
    auto_errors=1
fi
for skill_auto in .agy/skills/stage-auto/SKILL.md .devin/skills/stage-auto/SKILL.md; do
    if [[ ! -f "${skill_auto}" ]] || \
       ! frontmatter_has_line "${skill_auto}" 'name: stage-auto' || \
       ! grep -qF 'Read `.agents/commands/stage-auto.md`' "${skill_auto}" || \
       ! grep -qF 'STAGE_LANG=en|zh' "${skill_auto}" || \
       ! grep -qF -- "${AUTO_GRANT}" "${skill_auto}" || \
       ! grep -qF -- "${AUTO_SUBAGENT}" "${skill_auto}" || \
       ! grep -qF -- "${AUTO_LOG}" "${skill_auto}" || \
       grep -qE "${AUTO_FORBIDDEN}" "${skill_auto}"; then
        fail "${skill_auto} is not a valid explicit-only /stage-auto wrapper around ${AUTO_PROCEDURE} with explicit-grant subagent dispatch"
        auto_errors=1
    elif grep -qE '^\| `stage-[a-z-]+`' "${skill_auto}"; then
        fail "${skill_auto} duplicates the roster owned by ${ROUTER}"
        auto_errors=1
    fi
done
frontmatter_has_line .agy/skills/stage-auto/SKILL.md "disable-model-invocation: true" || {
    fail ".agy/skills/stage-auto/SKILL.md lacks disable-model-invocation: true"
    auto_errors=1
}
if ! frontmatter_has_line .devin/skills/stage-auto/SKILL.md "triggers:" || \
   ! frontmatter_has_line .devin/skills/stage-auto/SKILL.md "  - user"; then
    fail ".devin/skills/stage-auto/SKILL.md lacks user-only triggers frontmatter"
    auto_errors=1
fi
for auto_entry in .claude/commands/stage-auto.md .cursor/commands/stage-auto.md .pi/prompts/stage-auto.md \
                  .qwen/commands/stage-auto.md "${CODEX_AUTO_SKILL}" "${KIMI_AUTO_SKILL}" "${DSH_COMMAND_IMPL}" \
                  .agy/skills/stage-auto/SKILL.md .devin/skills/stage-auto/SKILL.md; do
    if [[ -f "${auto_entry}" ]] && grep -qE "${AUTO_STAR}" "${auto_entry}"; then
        fail "${auto_entry} carries STAR's stop=, auto=unattended, or .await launch machinery"
        auto_errors=1
    fi
done
for zh_auto in .agents/commands/stage-auto.zh-CN.md .claude/commands/stage-auto.zh-CN.md \
               .cursor/commands/stage-auto.zh-CN.md .pi/prompts/stage-auto.zh-CN.md \
               .qwen/commands/stage-auto.zh-CN.md; do
    if [[ -e "${zh_auto}" || -L "${zh_auto}" ]]; then
        fail "${zh_auto}: /stage-auto ships English only; a host would list this file as a second command"
        auto_errors=1
    fi
done
grep -qF '`/stage-auto <goal>`' "${ROUTER}" || {
    fail "${ROUTER} does not hand goal pursuit to /stage-auto"
    auto_errors=1
}
grep -qF 'This generic `/stage` router never starts one' "${ROUTER}" || {
    fail "${ROUTER} lost the generic /stage router guard for † skills"
    auto_errors=1
}
if grep -qE "${AUTO_FORBIDDEN}" "${ROUTER}" AGENTS.md README.md docs/htmls/stage.html .pi/APPEND_SYSTEM.md; then
    fail "retired claim that /stage-auto never starts or stops at † skills still appears in router/docs/instructions"
    auto_errors=1
fi
if ! grep -qF '(../../../.agents/commands/stage-auto.md)' "${CONV_EN}"; then
    fail "${CONV_EN} does not link the goal-run procedure from §11"
    auto_errors=1
fi
if ! grep -qF '`stage-auto <goal>`' AGENTS.md || grep -qF '/stage-auto' AGENTS.md; then
    fail 'AGENTS.md must name `stage-auto <goal>`, harness-neutrally'
    auto_errors=1
fi
(( auto_errors == 0 )) && note "/stage-auto is one shared explicit-grant procedure behind explicit-only entry points in all nine harnesses; it dispatches the $(printf '%s\n' "${SLASH_ONLY}" | wc -l | tr -d ' ') † skills via subagent and carries no STAR grant machinery"

# 5. Skill references are English-only and kebab-case (zero references/*_zh.md),
#    and SKILL.md is English-only across all skill trees and router plugins.
section "English kebab-case references and no SKILL_zh.md"
twin_errors=0
while IFS= read -r f; do
    fail "${f}: skill references are English-only (references/*_zh.md retired)"
    twin_errors=1
done < <(find -L "${SKILL_ROOTS[@]}" -path '*/references/*_zh.md' | sort)
while IFS= read -r f; do
    base="${f##*/}"
    if [[ "${base}" == *_* ]]; then
        fail "${f}: reference filename must use kebab-case, not underscores"
        twin_errors=1
    fi
done < <(find -L "${SKILL_ROOTS[@]}" -path '*/references/*.md' | sort)
while IFS= read -r f; do
    fail "${f}: SKILL.md has no Chinese edition; a Chinese run reads SKILL.md and replies in Chinese"
    twin_errors=1
done < <(find -L "${SKILL_ROOTS[@]}" .agy/skills .devin/skills .codex/skills .codex/plugins .kimi-code/plugins -name SKILL_zh.md | sort)
(( twin_errors == 0 )) && note "all skill references are English-only kebab-case (0 references/*_zh.md); no tree or plugin carries a SKILL_zh.md"

# 6. Every manifest defers to the shared conventions document, by name.
#    Citing "conventions §8" without naming the file is what stage-proj-adopt
#    and stage-evid-curator did for their whole life: they read as if the
#    baseline were loaded, and no run ever loaded it.
section "Shared-conventions reference"
conv_ref_errors=0
for root in "${SKILL_ROOTS[@]}"; do
    while IFS= read -r skill; do
        grep -q 'writing-workflow-conventions\.md' "${root}/${skill}/SKILL.md" || {
            fail "${root}/${skill}/SKILL.md does not name the conventions document"
            conv_ref_errors=1
        }
    done < <(printf '%s\n' "${SKILLS}")
done
#    The three skills that never commit (conventions §1) pre-approve no git add or
#    commit in the one tree whose frontmatter grants tools.
for skill in stage-flow-status stage-evid-curator stage-proj-adopt; do
    grep -qE 'Bash\(git (add|commit)' ".claude/skills/${skill}/SKILL.md" && {
        fail ".claude/skills/${skill}/SKILL.md pre-approves git add/commit; conventions §1 says it never commits"
        conv_ref_errors=1
    }
done
(( conv_ref_errors == 0 )) && note "every manifest names the conventions document and non-committing skills pre-approve no git writes"

# 7. Frontmatter descriptions and generated bodies stay prefix-neutral so
#    port.pl syncs descriptions verbatim from .agents/skills and shared files
#    can link back to .agents without harness-specific invocation drift.
section "Invocation-token hygiene"
token_errors=0
SKILL_ALT="$(printf '%s\n' "${SKILLS}" | paste -sd '|' -)"
# A slash inside a repository path is not a harness invocation.
PREFIXED_SKILL_RE='(^|[^[:alnum:]_./-])(\$|/|/skill:)('"${SKILL_ALT}"'|stage-\*)([^a-z-]|$)'
for sample in '/stage-clms-auditor' '$stage-clms-auditor' '/skill:stage-clms-auditor'; do
    grep -qE "${PREFIXED_SKILL_RE}" <<<"${sample}" || {
        fail "invocation check missed ${sample}"; token_errors=1;
    }
done
if grep -qE "${PREFIXED_SKILL_RE}" <<< 'perl .agents/skills/stage-clms-auditor/scripts/audit_inputs.pl check'; then
    fail "invocation check mistook a helper path for a command"; token_errors=1
fi
while IFS= read -r skill; do
    claude_fm_lines="$(bash .github/scripts/port.sh --print-claude-frontmatter "${skill}" 2>/dev/null || true)"
    grep -q '^allowed-tools:' <<<"${claude_fm_lines}" || {
        fail "port.sh --print-claude-frontmatter missing allowed-tools for ${skill}"
        token_errors=1
    }
    for root in "${SKILL_ROOTS[@]}"; do
        path="${root}/${skill}/SKILL.md"
        front="$(awk 'NR == 1 { next } /^---[ \t]*$/ { exit } { print }' "${path}")"
        body="$(awk 'NR == 1 && /^---[ \t]*$/ { fm = 1; next } fm && /^---[ \t]*$/ { fm = 0; next } !fm { print }' "${path}")"
        grep -qF -- "${skill}" <<<"${front}" || {
            fail "${path}: frontmatter does not name ${skill}"
            token_errors=1
        }
        prefixed_fm="$(grep -nE "${PREFIXED_SKILL_RE}" <<<"${front}" || true)"
        if [[ -n "${prefixed_fm}" ]]; then
            fail "${path}: frontmatter contains a harness invocation prefix instead of a bare skill name:"
            printf '%s\n' "${prefixed_fm}" | head -n 3 | sed 's/^/      /'
            token_errors=1
        fi
        if [[ "${root}" == ".claude/skills" ]]; then
            while IFS= read -r fm_line; do
                [[ -n "${fm_line}" ]] || continue
                frontmatter_has_line "${path}" "${fm_line}" || {
                    fail "${path}: lacks '${fm_line}' from port.sh --print-claude-frontmatter"
                    token_errors=1
                }
            done <<< "${claude_fm_lines}"
        else
            for claude_only_key in model effort context background allowed-tools; do
                if grep -qE "^${claude_only_key}:" <<<"${front}"; then
                    fail "${path}: carries Claude-only frontmatter key '${claude_only_key}:'"
                    token_errors=1
                fi
            done
        fi
        prefixed="$(grep -nE "${PREFIXED_SKILL_RE}" <<<"${body}" || true)"
        if [[ -n "${prefixed}" ]]; then
            fail "${path}: generated body contains a harness invocation prefix instead of a bare skill name:"
            printf '%s\n' "${prefixed}" | head -n 3 | sed 's/^/      /'
            token_errors=1
        fi
    done
done < <(printf '%s\n' "${SKILLS}")

mangled_paths="$(grep -RnoE 'docs/mds[^[:space:]`)]*' "${SKILL_ROOTS[@]}" 2>/dev/null |
                 grep -vF ':docs/mds/stage-workflow/' || true)"
if [[ -n "${mangled_paths}" ]]; then
    fail "docs/mds/ path damaged (a token rewrite hit the directory name):"
    printf '%s\n' "${mangled_paths}" | sed 's/^/      /'
    token_errors=1
fi
(( token_errors == 0 )) && note "frontmatter descriptions and shared bodies stay prefix-neutral; Claude-only keys match port.sh --print-claude-frontmatter"

# 8. Harness vocabulary stays native to its tree. The port check proves the full
#    transformation; these markers pin the high-risk question and dispatch tools
#    whose foreign spelling silently degrades a confirmation or fan-out.
section "Harness-specific tool vocabulary"
vocab_errors=0
check_present() { # $1 = tree, $2 = literal native marker
    if ! grep -RqF --include='*.md' -- "$2" "$1" 2>/dev/null; then
        fail "$1 never names its native tool '$2'"
        vocab_errors=1
    fi
}
check_absent_vocab() { # $1 = tree, remaining args = foreign literals
    local tree="$1" literal hits
    shift
    for literal in "$@"; do
        hits="$(grep -RnF --include='*.md' -- "$literal" "$tree" 2>/dev/null || true)"
        if [[ -n "${hits}" ]]; then
            fail "$tree contains foreign tool '$literal':"
            printf '%s\n' "${hits}" | head -n 3 | sed 's/^/      /'
            vocab_errors=1
        fi
    done
}

check_present .claude/skills 'AskUserQuestion'
check_present .claude/skills '`Agent`'
check_absent_vocab .claude/skills 'AskQuestion' 'ask_user_question' 'stage_questionnaire' '`Task`' '`subagent`' '`stage_subagent`'

check_present .cursor/skills 'AskQuestion'
check_present .cursor/skills '`Task`'
check_absent_vocab .cursor/skills 'AskUserQuestion' 'ask_user_question' 'stage_questionnaire' '`Agent`' '`subagent`' '`stage_subagent`'

check_present .dsh/skills 'ask_user_question'
check_present .dsh/skills '`subagent`'
check_absent_vocab .dsh/skills 'AskUserQuestion' 'AskQuestion' 'stage_questionnaire' '`Agent`' '`Task`' '`stage_subagent`'

check_present .kimi-code/skills 'AskUserQuestion'
check_present .kimi-code/skills '`Agent`'
check_absent_vocab .kimi-code/skills 'AskQuestion' 'ask_user_question' 'stage_questionnaire' '`Task`' '`subagent`' '`stage_subagent`'

check_present .pi/skills 'stage_questionnaire'
check_present .pi/skills '`stage_subagent`'
check_absent_vocab .pi/skills 'AskUserQuestion' 'AskQuestion' 'ask_user_question' 'star_questionnaire' 'star_subagent' '`Agent`' '`Task`' '`subagent`'

check_present .qwen/skills '`ask_user_question`'
check_present .qwen/skills '`agent`'
check_absent_vocab .qwen/skills 'AskUserQuestion' 'AskQuestion' 'stage_questionnaire' '`Agent`' '`Task`' '`subagent`' '`stage_subagent`'

check_absent_vocab .agents/skills 'AskUserQuestion' 'AskQuestion' 'ask_user_question' 'stage_questionnaire' 'request_user_input' 'ask_question' 'invoke_subagent' 'run_command' 'run_subagent' '`Agent`' '`Task`' '`subagent`' '`stage_subagent`'
# The neutral source's role words, which claude.rules turns into Claude's tools;
# one surviving in a named tree is a line the adapters never reached.
for root in .claude/skills .cursor/skills .dsh/skills .kimi-code/skills .pi/skills .qwen/skills; do
    check_absent_vocab "${root}" 'your question tool' '(shell)' 'one shell call' 'writing sub-agents'
done

for root in .dsh/skills .pi/skills; do
    foreign_types="$(grep -RnE --include='*.md' 'subagent_type|spawn_agent|agent_type' "${root}" 2>/dev/null || true)"
    if [[ -n "${foreign_types}" ]]; then
        fail "${root} names a delegation type its native dispatch tool does not accept:"
        printf '%s\n' "${foreign_types}" | head -n 3 | sed 's/^/      /'
        vocab_errors=1
    fi
done
pi_roster="$(sed -n 's/^name:[[:space:]]*//p' .pi/agents/*.md 2>/dev/null | sort -u)"
pi_unknown="$(grep -RhoE --include='*.md' 'agent: "[a-z0-9-]+"' .pi/skills 2>/dev/null |
              sed 's/.*"\(.*\)"/\1/' | sort -u |
              grep -vxF -f <(printf '%s\n' "${pi_roster}") || true)"
if [[ -n "${pi_unknown}" ]]; then
    fail ".pi/skills dispatches to agent names absent from .pi/agents:"
    printf '%s\n' "${pi_unknown}" | sed 's/^/      /'
    vocab_errors=1
fi
(( vocab_errors == 0 )) && note "each named tree uses its native question and dispatch tools; .agents stays role-based"

# 9. The always-on Cursor rule body stays in sync with AGENTS.md.
#    AGENTS.md: title + blank line, then the shared body.
#    agent-instructions.mdc: 4 frontmatter lines + blank line, then the same body.
section "Cursor rule mirrors AGENTS.md"
CURSOR_RULE=".cursor/rules/agent-instructions.mdc"
mirror_errors=0
if [[ ! -f "${CURSOR_RULE}" ]]; then
    fail "${CURSOR_RULE} is missing"
    mirror_errors=1
elif ! diff <(tail -n +3 AGENTS.md) <(tail -n +6 "${CURSOR_RULE}") > /dev/null; then
    fail "${CURSOR_RULE} has drifted from AGENTS.md:"
    diff <(tail -n +3 AGENTS.md) <(tail -n +6 "${CURSOR_RULE}") | sed 's/^/      /'
    mirror_errors=1
fi
(( mirror_errors == 0 )) && note "${CURSOR_RULE} matches the AGENTS.md body"

# 10. Frontmatter descriptions stay inside the SKILL.md spec limit, in every
#     tree. The limit is 1024 *characters* and it is not one harness's quirk:
#     the agentskills.io SKILL.md spec, Anthropic's Agent Skills docs and the
#     Kimi CLI docs all state 1-1024 for `description`.
#       - Characters, not bytes. These descriptions carry §, — and →, so bytes
#         run past characters and a byte check at 1024 rejects valid files.
#         awk's length() is bytes on BWK awk, so the count goes through perl.
#       - The folded-block indicator is not part of the value: leaving ">-" in
#         the measured text inflates every folded file by 3.
#     A description says what the skill does, when it applies, and the
#     exclusions that prevent likely misrouting; mode syntax, procedures and
#     output shapes belong in the body. This bound and the DSH one below are
#     ceilings, not targets. When a description is shortened to fit, cut
#     detail, never a guarantee about what the skill will not do: a "never", a
#     read-only boundary, a venue fact only the user may confirm. port.pl syncs
#     `description` verbatim from .agents/skills into all six harness trees.
section "Description length (<= ${DESC_MAX:=1024} characters, SKILL.md spec)"
desc_errors=0
while IFS= read -r manifest; do
    len="$(description_len "${manifest}")"
    if (( len == 0 || len > DESC_MAX )); then
        fail "${manifest}: description is ${len} characters (expected 1..${DESC_MAX})"
        desc_errors=1
    fi
done < <(find -L "${SKILL_ROOTS[@]}" .agy/skills .devin/skills -name 'SKILL.md' | sort)
(( desc_errors == 0 )) && note "all descriptions within 1..${DESC_MAX} characters across all skill trees and wrappers"

#     DSH is stricter than the spec and silent about it. Its model-facing catalog
#     renders `description` through catalogDescriptionMaxLength, default 500, and
#     over that it keeps the first 497 characters and appends "..." — no warning,
#     no log line. A STAGE description closes on its "Use when ..." routing
#     clause and the guarantees after it, so truncation removes exactly what
#     the model matches on and what keeps it from misusing the skill.
#     /skill: makes the .dsh copy of each shared description (and Kimi's, which
#     shares the token) the longest. Only .agents' figs-designer text, which
#     alone carries the image_gen/PPTX pipeline (check 19), runs longer, and DSH
#     reads .dsh/skills ahead of .agents/skills, so this is the bound that binds.
section "Description length in .dsh (<= ${DSH_DESC_MAX:=500}, DSH catalog bound)"
dsh_desc_errors=0
while IFS= read -r manifest; do
    len="$(description_len "${manifest}")"
    if (( len == 0 || len > DSH_DESC_MAX )); then
        fail "${manifest}: description is ${len} characters; DSH expects 1..${DSH_DESC_MAX}"
        dsh_desc_errors=1
    fi
done < <(find -L .dsh/skills -name 'SKILL.md' | sort)
(( dsh_desc_errors == 0 )) && note "every .dsh description survives DSH's ${DSH_DESC_MAX}-character catalog intact"

# 11. Heading structure matches across the six named trees.
#     Checks 1-3 compare file *sets*; nothing above compares what is inside
#     them, so a step could be dropped from one tree, or reordered, and every
#     check passed.
#
#     Normalization: a heading is truncated at its first "(" or "（" and
#     stripped of backticks, so harness vocabulary inside a heading is free to
#     differ. What remains must match exactly.
#
#     .agents is excluded on purpose: neutral role wording can change a heading
#     where the parenthesis rule does not reach. Check 12 holds its ## shape.
section "Heading structure (six named harness trees)"
norm_headings() { # $1 = file; prints one normalized heading per line
    awk '
        /^#/ {
            n = 0
            while (substr($0, n + 1, 1) == "#") n++
            if (n < 2 || n > 4) next
            if (substr($0, n + 1, 1) != " ") next
            line = $0
            p = index(line, "(")
            q = index(line, "（")
            if (q > 0 && (p == 0 || q < p)) p = q
            if (p > 0) line = substr(line, 1, p - 1)
            gsub(/`/, "", line)
            gsub(/[ \t]+/, " ", line)
            sub(/^ +/, "", line)
            sub(/ +$/, "", line)
            print tolower(line)
        }
    ' "$1"
}
struct_errors=0
struct_files=0
while IFS= read -r rel; do
    struct_files=$(( struct_files + 1 ))
    for root in .cursor/skills .dsh/skills .kimi-code/skills .pi/skills .qwen/skills; do
        other="${root}/${rel}"
        [[ -f "${other}" ]] || continue   # inventory parity is check 3's job
        if ! diff -q <(norm_headings ".claude/skills/${rel}") <(norm_headings "${other}") > /dev/null; then
            fail "${other}: heading structure differs from .claude/skills/${rel}:"
            diff <(norm_headings ".claude/skills/${rel}") <(norm_headings "${other}") | sed 's/^/      /'
            struct_errors=1
        fi
    done
done < <(cd .claude/skills && find -L . -type f -name '*.md' | sed 's|^\./||' | sort)
(( struct_errors == 0 )) && note "heading structure matches across all six named trees (${struct_files} files)"

# 12. Top-level section parity between the authored source and Claude manifests.
#     A SKILL.md's ## sections are its shape, not its wording — Role, Core
#     Principles, Workflow, State & File Rules, Dialogue Discipline — and those
#     are shared. Manifests only, and the SET rather than the sequence, so
#     ordering and every adaptation below ## stay free.
section "Manifest section parity (.agents vs .claude)"
norm_sections() { # $1 = file; prints the file's normalized ## headings, sorted unique
    awk '
        /^## / {
            line = $0
            p = index(line, "(")
            q = index(line, "（")
            if (q > 0 && (p == 0 || q < p)) p = q
            if (p > 0) line = substr(line, 1, p - 1)
            gsub(/`/, "", line)
            gsub(/[ \t]+/, " ", line)
            sub(/^ +/, "", line)
            sub(/ +$/, "", line)
            print tolower(line)
        }
    ' "$1" | sort -u
}
section_errors=0
while IFS= read -r skill; do
    baseline=".agents/skills/${skill}/SKILL.md"
    other=".claude/skills/${skill}/SKILL.md"
    [[ -f "${baseline}" && -f "${other}" ]] || continue   # checks 2 and 3 own missing files
    if ! diff -q <(norm_sections "${baseline}") <(norm_sections "${other}") > /dev/null; then
        fail "${other}: ## sections differ from ${baseline}:"
        diff <(norm_sections "${baseline}") <(norm_sections "${other}") | sed 's/^/      /'
        section_errors=1
    fi
done < <(printf '%s\n' "${SKILLS}")
(( section_errors == 0 )) && note ".claude manifests carry the same ## sections as the authored .agents source"

# 13. Every manifest carries one Shared conventions paragraph naming the shared
#     .env controls — STAGE_LANG under conventions §7.6, INVOLVE under §7.7 —
#     and prescribes no tool-call itinerary: which reader, how many calls and
#     what output budget are the host's. A manifest that drops the paragraph,
#     or never names .env, STAGE_LANG or INVOLVE, runs without the controls
#     every other skill resolves.
section "Shared environment and language controls"
control_errors=0
for root in "${SKILL_ROOTS[@]}"; do
    while IFS= read -r skill; do
        path="${root}/${skill}/SKILL.md"
        [[ -f "${path}" ]] || continue   # check 2 owns missing files

        n="$(grep -cE '^\*\*Shared conventions\.' "${path}")"
        (( n == 1 )) || { fail "${path}: ${n} shared-conventions paragraphs, expected exactly 1"; control_errors=1; }
        for key in .env STAGE_LANG INVOLVE '§7.6' '§7.7' 'Section loading map'; do
            if ! grep -Fq -- "${key}" "${path}"; then
                fail "${path}: missing shared environment or selective-loading control ${key}"
                control_errors=1
            fi
        done
        if grep -qE 'whole at|references/\*_zh\.md' "${path}"; then
            fail "${path}: still carries retired whole-file conventions load or references/*_zh.md wording"
            control_errors=1
        fi
    done < <(printf '%s\n' "${SKILLS}")
done
(( control_errors == 0 )) && note "all manifests carry one Shared conventions paragraph using the Section loading map and naming .env, STAGE_LANG and INVOLVE under §7.6 and §7.7"

# 14. The conventions document's numbered structure is pinned, and every
#     citation of it resolves.
#     Skills cite this file at sub-section granularity — §7.6, §8.2, §9a — so
#     renumbering a section, or inserting an item into the middle of one,
#     silently repoints every citation after it. Item counts are pinned for the
#     sections that have items; §9's lettered rules are pinned by count too,
#     because §9a-§9e are the fabrication boundary and are cited by letter.
section "Conventions document structure"
CONV_HEADINGS=(
    '0. Vocabulary'
    '1. Git'
    '2. The STOP line'
    '3. `.env` and the build toolchain'
    '4. Real dates'
    '5. Manuscript, section, and cycle resolution'
    '6. Delegation'
    '7. Dialogue'
    '8. The output table'
    '9. The fabrication boundary'
    '10. Project layout'
    '11. The skill roster'
    '12. Project memory'
    '13. Harness hooks and model provenance'
)
# section|numbered top-level items
CONV_ITEMS=("1|6" "3|7" "4|4" "5|6" "6|9" "7|13" "10|6" "11|5")
CONV_SUBHEADS=("8|12")    # ### 8.n subheadings
CONV_LETTERS=("9|5")      # **(a) ... **(e) rules

# Every parser below skips fenced code blocks. §8.2 documents the manifest
# schema by example, and that example is a Markdown file whose entries are `##`
# headings — so a naive scan reads `## <slug>/metds/overview.md` as a section of
# the conventions, ends §8 there, and undercounts everything after it.
CONV_AWK_PRELUDE='/^```/ { fence = !fence; next } fence { next }'

conv_headings() { # $1 = file -> the document's ## headings, fences excluded
    awk "${CONV_AWK_PRELUDE}"' /^## / { sub(/^## /, ""); print }' "$1"
}
conv_items() { # $1 = file, $2 = section number -> top-level numbered items in it
    awk -v want="$2" "${CONV_AWK_PRELUDE}"'
        /^## / { n = $2; sub(/\./, "", n); insec = (n == want) }
        insec && /^[0-9]+\. / { c++ }
        END { print c + 0 }
    ' "$1"
}
conv_subheads() { # $1 = file, $2 = section number -> ### n.m subheadings in it
    awk -v want="$2" "${CONV_AWK_PRELUDE}"'
        /^## / { n = $2; sub(/\./, "", n); insec = (n == want) }
        insec && $0 ~ ("^### " want "\\.") { c++ }
        END { print c + 0 }
    ' "$1"
}
conv_letters() { # $1 = file, $2 = section number -> lettered rules in it
    awk -v want="$2" "${CONV_AWK_PRELUDE}"'
        /^## / { n = $2; sub(/\./, "", n); insec = (n == want) }
        insec && /^\*\*\([a-z]\)/ { c++ }
        END { print c + 0 }
    ' "$1"
}

conv_errors=0
expected_conv="$(printf '%s\n' "${CONV_HEADINGS[@]}")"
actual_conv="$(conv_headings "${CONV_EN}")"
if [[ "${expected_conv}" != "${actual_conv}" ]]; then
    fail "${CONV_EN} headings changed; skills cite this file as §n and §n.m. Re-audit the citations, then update CONV_HEADINGS in this script:"
    diff <(printf '%s\n' "${expected_conv}") <(printf '%s\n' "${actual_conv}") | sed 's/^/      /'
    conv_errors=1
fi
for spec in "items:${CONV_ITEMS[*]}" "subheads:${CONV_SUBHEADS[*]}" "letters:${CONV_LETTERS[*]}"; do
    kind="${spec%%:*}"
    for row in ${spec#*:}; do
        sec="${row%%|*}"
        want="${row#*|}"
        got="$(conv_${kind} "${CONV_EN}" "${sec}")"
        if [[ "${got}" != "${want}" ]]; then
            fail "${CONV_EN}: §${sec} carries ${got} ${kind}, pinned at ${want} — every §${sec}.n citation past the change now points elsewhere"
            conv_errors=1
        fi
    done
done

# Every citation resolves: the section exists, and the sub-item or lettered rule it names does too.
CONV_MAX_SEC=$(( ${#CONV_HEADINGS[@]} - 1 ))
CITATION_SCAN=("${SKILL_ROOTS[@]}" .agy/skills .devin/skills docs/mds/stage-workflow AGENTS.md README.md README.zh-CN.md .agents/commands .codex/plugins .kimi-code/plugins)
cite_checked=0
while IFS= read -r cite; do
    [[ -n "${cite}" ]] || continue
    cite_checked=$(( cite_checked + 1 ))
    c_sec="" c_item="" c_letter=""
    if [[ "${cite}" == *.* ]]; then
        c_sec="${cite%%.*}"
        c_item="${cite#*.}"
    elif [[ "${cite}" =~ ^([0-9]+)([a-z])$ ]]; then
        c_sec="${BASH_REMATCH[1]}"
        c_letter="${BASH_REMATCH[2]}"
    else
        c_sec="${cite}"
    fi
    if (( c_sec > CONV_MAX_SEC )); then
        fail "conventions §${cite} is cited, but the document has no §${c_sec}"
        conv_errors=1
        continue
    fi
    if [[ -n "${c_item}" ]]; then
        found_sec=0
        for row in "${CONV_ITEMS[@]}" "${CONV_SUBHEADS[@]}"; do
            [[ "${row%%|*}" == "${c_sec}" ]] || continue
            found_sec=1
            if (( c_item < 1 || c_item > ${row#*|} )); then
                fail "conventions §${cite} is cited, but §${c_sec} has items 1..${row#*|}"
                conv_errors=1
            fi
        done
        if (( found_sec == 0 )); then
            fail "conventions §${cite} is cited, but §${c_sec} has no numbered sub-items"
            conv_errors=1
        fi
    elif [[ -n "${c_letter}" ]]; then
        found_sec=0
        c_ord=$(( $(printf '%d' "'${c_letter}") - $(printf '%d' "'a") + 1 ))
        for row in "${CONV_LETTERS[@]}"; do
            [[ "${row%%|*}" == "${c_sec}" ]] || continue
            found_sec=1
            if (( c_ord < 1 || c_ord > ${row#*|} )); then
                fail "conventions §${cite} is cited, but §${c_sec} has only ${row#*|} lettered rules"
                conv_errors=1
            fi
        done
        if (( found_sec == 0 )); then
            fail "conventions §${cite} is cited, but §${c_sec} has no lettered rules"
            conv_errors=1
        fi
    fi
done < <(grep -rhoE '(conventions|规约) §[0-9]+(\.[0-9]+|[a-z])?' "${CITATION_SCAN[@]}" 2>/dev/null |
         grep -oE '[0-9]+(\.[0-9]+|[a-z])?' | sort -u)

# Validate the top-level Section loading map line ranges against actual ## <n>. headings.
map_errs="$(perl -CSD -Mutf8 -e '
    use strict; use warnings;
    open my $fh, "<:encoding(UTF-8)", $ARGV[0] or die $!;
    my @lines = <$fh>; close $fh;
    my (%actual, @order);
    my $fence = 0;
    for (my $i = 0; $i < @lines; $i++) {
        if ($lines[$i] =~ /^```/) { $fence = !$fence; next; }
        next if $fence;
        if ($lines[$i] =~ /^## (\d+)\.\s/) {
            push @order, [$1, $i + 1];
        }
    }
    for (my $j = 0; $j < @order; $j++) {
        my ($n, $s) = @{$order[$j]};
        my $e = ($j + 1 < @order) ? ($order[$j + 1][1] - 1) : scalar(@lines);
        $e-- while $e > $s && $lines[$e - 1] =~ /^\s*$/;
        $actual{$n} = "L$s\x{2013}$e";
    }
    my %mapped;
    my $in_map = 0;
    for my $l (@lines) {
        if ($l =~ /^### Section loading map/) { $in_map = 1; next; }
        last if $in_map && $l =~ /^## /;
        next unless $in_map;
        if ($l =~ /^\|\s*`§(\d+)`\s*\|\s*`(L\d+\x{2013}\d+)`\s*\|/) {
            $mapped{$1} = $2;
        }
    }
    if (!%mapped) {
        print "missing Section loading map table in $ARGV[0]\n";
        exit 0;
    }
    for my $n (sort { $a <=> $b } keys %actual) {
        if (!exists $mapped{$n}) {
            print "Section loading map omits §$n (actual $actual{$n})\n";
        } elsif ($mapped{$n} ne $actual{$n}) {
            print "Section loading map §$n lists $mapped{$n}, actual is $actual{$n}\n";
        }
    }
' "${CONV_EN}")"
if [[ -n "${map_errs}" ]]; then
    while IFS= read -r me; do
        [[ -n "${me}" ]] || continue
        fail "${CONV_EN}: ${me}"
        conv_errors=1
    done <<< "${map_errs}"
fi
if grep -qF 'There is no section-selective loading' "${CONV_EN}"; then
    fail "${CONV_EN}: still carries the retired whole-file loading rule"
    conv_errors=1
fi
(( conv_errors == 0 )) && note "conventions structure and Section loading map pinned; ${cite_checked} distinct §n citations resolve"

# 15. The docs stay tied to the skills they describe.
#     Two thirds of the skills guide paraphrases the sixteen SKILL.md files,
#     which are authoritative and change far more often; a skill added, removed,
#     or renamed leaves the guide and the landing pages describing a workflow
#     that no longer exists.
section "Docs cover every skill"
doc_errors=0
for guide in docs/mds/stage-workflow/writing-workflow-skills.md \
             docs/mds/stage-workflow/writing-workflow-skills.zh-CN.md \
             "${CONV_EN}" \
             README.md README.zh-CN.md \
             docs/htmls/stage.html docs/htmls/stage_zh.html; do
    [[ -f "${guide}" ]] || { fail "${guide} is missing"; doc_errors=1; continue; }
    while IFS= read -r skill; do
        # The name must end where the skill's name ends: a plain substring match
        # would accept `stage-clms-auditorx` as a mention of `stage-clms-auditor`.
        grep -qE "${skill}([^A-Za-z0-9_-]|\$)" "${guide}" || {
            fail "${guide} never names ${skill} — a skill was added or renamed without the docs"
            doc_errors=1
        }
    done < <(printf '%s\n' "${SKILLS}")
done

# Landing page deduplication, workflow diagram location, CHANGELOG, CONTRIBUTING, README symmetry.
for asset in docs/srcs/stage.css docs/srcs/stage.js docs/srcs/stage-writing-workflow.png CHANGELOG.md .github/CONTRIBUTING.md; do
    [[ -f "${asset}" ]] || { fail "missing required file: ${asset}"; doc_errors=1; }
done
if [[ -e docs/mds/stage-workflow/stage-writing-workflow.png ]]; then
    fail "docs/mds/stage-workflow/stage-writing-workflow.png must live at docs/srcs/stage-writing-workflow.png"
    doc_errors=1
fi
if command -v node >/dev/null 2>&1 && [[ -f docs/srcs/stage.js ]]; then
    node --check docs/srcs/stage.js 2>/dev/null || { fail "docs/srcs/stage.js failed node --check"; doc_errors=1; }
fi
for page in docs/htmls/stage.html docs/htmls/stage_zh.html; do
    [[ -f "${page}" ]] || continue
    grep -qF './srcs/stage.css' "${page}" || { fail "${page} does not link ./srcs/stage.css"; doc_errors=1; }
    grep -qF './srcs/stage.js' "${page}" || { fail "${page} does not link ./srcs/stage.js"; doc_errors=1; }
    grep -qF '<noscript><style>.reveal{opacity:1;transform:none}</style></noscript>' "${page}" || { fail "${page} lacks <noscript> reveal fallback"; doc_errors=1; }
    style_n="$(grep -c '<style' "${page}" || true)"
    script_n="$(grep -c '<script' "${page}" || true)"
    (( style_n <= 1 )) || { fail "${page} has ${style_n} <style> tags (expected <= 1 in <noscript>)"; doc_errors=1; }
    (( script_n <= 2 )) || { fail "${page} has ${script_n} <script> tags (expected <= 2)"; doc_errors=1; }
done
for readme in README.md README.zh-CN.md; do
    grep -qF 'CHANGELOG.md' "${readme}" || { fail "${readme} does not link to CHANGELOG.md"; doc_errors=1; }
    if grep -qF '<details>' "${readme}"; then
        fail "${readme} still carries an inline <details> changelog instead of a 1-line link to CHANGELOG.md"
        doc_errors=1
    fi
done
for h in '## Requirements' '## Agent harnesses' '## Updating STAGE skills and workflow docs' '## Change log' '## Citation' '## License'; do
    grep -qFx -- "${h}" README.md || { fail "README.md missing top-level section '${h}'"; doc_errors=1; }
done
for h in '## 环境要求' '## 支持的 Agent 宿主' '## 更新 STAGE 的 skill 与工作流文档' '## 更新日志' '## 引用' '## 许可证'; do
    grep -qFx -- "${h}" README.zh-CN.md || { fail "README.zh-CN.md missing top-level section '${h}'"; doc_errors=1; }
done

# The workflow docs are English, apart from the skills guide, which ships as an
# en/zh pair. The workflow reads only the English docs, so no other Chinese
# edition may come back, here or beside the agent instructions.
ZH_DOC_PAIRS=(docs/mds/stage-workflow/writing-workflow-skills)
for base in "${ZH_DOC_PAIRS[@]}"; do
    for f in "${base}.md" "${base}.zh-CN.md"; do
        [[ -f "${f}" ]] || { fail "${f} is missing; the skills guide ships as an en/zh pair"; doc_errors=1; }
    done
done
while IFS= read -r f; do
    [[ -f "${f%.zh-CN.md}.md" ]] || { fail "${f} has no English counterpart"; doc_errors=1; }
    if [[ " ${ZH_DOC_PAIRS[*]} " != *" ${f%.zh-CN.md} "* ]]; then
        fail "${f}: only the skills guide has a Chinese edition among the workflow docs"
        doc_errors=1
    fi
done < <(find docs/mds/stage-workflow -name '*.zh-CN.md' | sort)
if [[ -e AGENTS.zh-CN.md || -L AGENTS.zh-CN.md ]]; then
    fail "AGENTS.zh-CN.md: STAGE ships no Chinese edition of this file; the English one is the only copy"
    doc_errors=1
fi
# The router ships English only in every harness, and the three workflow side
# specs stay folded into the conventions: none of these ships again.
for f in .claude/commands/stage.zh-CN.md .cursor/commands/stage.zh-CN.md \
         .pi/prompts/stage.zh-CN.md .qwen/commands/stage.zh-CN.md \
         docs/mds/stage-workflow/human-writing-guide.md \
         docs/mds/stage-workflow/memory_spec.md \
         docs/mds/stage-workflow/model_id_spec.md; do
    if [[ -e "${f}" || -L "${f}" ]]; then
        fail "${f}: STAGE no longer ships this file; the English router or the conventions replace it"
        doc_errors=1
    fi
done

# Every relative link in the guides resolves.
for guide in docs/mds/stage-workflow/writing-workflow-skills.md \
             docs/mds/stage-workflow/writing-workflow-skills.zh-CN.md \
             README.md README.zh-CN.md; do
    [[ -f "${guide}" ]] || continue
    while IFS= read -r target; do
        [[ -n "${target}" ]] || continue
        if [[ ! -e "$(dirname "${guide}")/${target}" ]]; then
            fail "${guide}: link target ${target} does not exist"
            doc_errors=1
        fi
    done < <(grep -oE '\]\([^)#][^)]*\)' "${guide}" | sed 's/^](//; s/)$//; s/#.*$//' |
             grep -vE '^(https?|mailto):' | grep -v '^$' | sort -u)
done
(( doc_errors == 0 )) && note "guides and landing pages name every skill; only the skills guide is paired en/zh, and no stray Chinese edition ships; links resolve"

# 16. Chinese text carries no space between two Chinese characters.
#     Chinese is written in reference files, the skills guide,
#     README.zh-CN.md and the landing pages, where only a
#     hand-typed space can land between two Chinese characters. The scan is Han
#     and CJK punctuation only. A Chinese character beside a *symbol* is correct
#     typography and stays free — 规约 §9, 评审意见 → 要点记录表, 陈述处 ⇄ 证据,
#     标 † 的五个, "# 2 · 配置", 回到顶部 ↑, the box-drawing rules in the workflow
#     diagram, and "——" spaced on both sides.
#     One exception, and it is a real one: 中文要点摘要 is a section title, and
#     the spaces around it set it off from the sentence carrying it, the way
#     backticks would in English. Both spaces must be there — a title that lost
#     one is a typo the scan should still catch — so the pair is dropped before
#     matching rather than the pattern being loosened.
section "Chinese spacing (reference files, zh docs)"
zh_space_errors=0
while IFS= read -r zhfile; do
    while IFS= read -r hit; do
        [[ -n "${hit}" ]] || continue
        fail "${zhfile}:${hit} — space between two Chinese characters"
        zh_space_errors=1
    # Use strict \p{Script=Han} rather than bare \p{Han} (which aliases
    # Script_Extensions=Han and started matching U+00B7 '·' in Unicode 16+/Perl 5.40+).
    done < <(perl -CSD -Mutf8 -ne '
        BEGIN { $CJK = qr/[\p{Script=Han}\p{Block=CJK_Symbols_and_Punctuation}\p{Block=Halfwidth_and_Fullwidth_Forms}]/ }
        my $line = $_;
        $line =~ s/ 中文要点摘要 //g;
        print "$.: $&\n" while $line =~ /$CJK $CJK/g;
    ' "${zhfile}")
done < <(find . -path ./.git -prune -o -path ./wkdrs -prune -o \
              \( -name '*_zh.md' -o -name '*.zh-CN.md' -o -name '*_zh.html' \) -print |
         sed 's|^\./||' | sort)
(( zh_space_errors == 0 )) && note "no space inside a word in any Chinese file"

# 17. Hooks exist, parse, and are registered through each harness's native path.
section "Hooks"
hook_errors=0
for f in .claude/hooks/stage_model_id.sh .codex/hooks/stage_model_id.sh \
         .cursor/hooks/stage_model_id.sh .dsh/hooks/stage_model_id.sh \
         .kimi-code/hooks/stage_model_id.sh .pi/extensions/stage-hooks/stage_model_id.sh \
         .agy/hooks/stage_model_id.sh .devin/hooks/stage_model_id.sh \
         .qwen/hooks/stage_model_id.sh \
         .claude/hooks/stage_memory.sh .codex/hooks/stage_memory.sh \
         .cursor/hooks/stage_memory.sh .dsh/hooks/stage_memory.sh \
         .kimi-code/hooks/stage_memory.sh .pi/extensions/stage-hooks/stage_memory.sh \
         .agy/hooks/stage_memory.sh .devin/hooks/stage_memory.sh \
         .qwen/hooks/stage_memory.sh \
         .claude/hooks/stage_commit_guard.sh .codex/hooks/stage_commit_guard.sh \
         .cursor/hooks/stage_commit_guard.sh .dsh/hooks/stage_commit_guard.sh \
         .kimi-code/hooks/stage_commit_guard.sh .pi/extensions/stage-hooks/stage_commit_guard.sh \
         .agy/hooks/stage_commit_guard.sh .devin/hooks/stage_commit_guard.sh \
         .qwen/hooks/stage_commit_guard.sh \
         .claude/hooks/stage_involve_gate.sh .claude/hooks/stage_involve_level.sh \
         .claude/hooks/stage_bash_gate.sh \
         .codex/hooks/stage_involve_gate.sh .qwen/hooks/stage_involve_gate.sh \
         .agy/hooks/stage_involve_gate.sh .devin/hooks/stage_involve_gate.sh \
         .devin/hooks/stage_involve_level.sh .devin/hooks/stage_involve_record.sh \
         .devin/hooks/stage_bash_gate.sh \
         .dsh/hooks/install.sh .kimi-code/hooks/install.sh; do
    [[ -x "${f}" ]] || { fail "${f} is missing or not executable"; hook_errors=1; }
    [[ -f "${f}" ]] && ! bash -n "${f}" 2>/dev/null && { fail "${f} does not parse"; hook_errors=1; }
done
#     The entrypoints, the utilities, the shared JSON helper, and the flow-status scan hold to the same bar.
for f in execs/run.sh execs/update.sh execs/scpts/inputs.sh execs/scpts/import.sh \
         execs/scpts/lint.sh execs/scpts/fmt.sh .agents/scripts/refs.sh \
         .agents/scripts/rekey.sh .agents/skills/stage-flow-status/scripts/scan.sh; do
    [[ -x "${f}" ]] || { fail "${f} is missing or not executable"; hook_errors=1; }
    [[ -f "${f}" ]] && ! bash -n "${f}" 2>/dev/null && { fail "${f} does not parse"; hook_errors=1; }
done
[[ -f .agents/scripts/json.awk ]] || { fail ".agents/scripts/json.awk is missing"; hook_errors=1; }
for f in .agents/scripts/json.sh .agents/scripts/shell_heredoc.sh \
         .agents/scripts/commit_guard.sh .agents/scripts/bash_gate.sh \
         .agents/scripts/involve.sh .agents/scripts/memory.sh \
         .agents/scripts/model_id.sh; do
    if [[ ! -f "${f}" ]] || ! bash -n "${f}" 2>/dev/null; then
        fail "${f} is missing or does not parse"
        hook_errors=1
    fi
done
for obsolete in .agents/scripts/commit_guard_core.sh .agents/scripts/bash_gate_core.sh .agents/scripts/memory_index.sh; do
    if [[ -e "${obsolete}" ]]; then
        fail "${obsolete} should be retired now that canonical Phase 1 scripts exist"
        hook_errors=1
    fi
done
for f in .agents/hooks.json .agents/skills.json .claude/settings.json .codex/hooks.json \
         .cursor/hooks.json .devin/hooks.v1.json .devin/config.json .dsh/hooks.json \
         .pi/settings.json .qwen/settings.json; do
    if ! perl -MJSON::PP=decode_json -e 'local $/; open my $f, "<:raw", $ARGV[0] or die; decode_json(<$f>)' "${f}" 2>/dev/null; then
        fail "${f} is missing or not valid JSON"
        hook_errors=1
    fi
done

for f in .claude/settings.json .codex/hooks.json .cursor/hooks.json .dsh/hooks.json \
         .kimi-code/hooks.example.toml .pi/extensions/stage-hooks/index.ts .qwen/settings.json \
         .agents/hooks.json .devin/hooks.v1.json; do
    [[ -f "${f}" ]] || { fail "${f} is missing"; hook_errors=1; continue; }
    for hook in stage_model_id.sh stage_memory.sh stage_commit_guard.sh; do
        grep -qF "${hook}" "${f}" || { fail "${f} does not register ${hook}"; hook_errors=1; }
    done
done

for hook in stage_model_id.sh stage_memory.sh stage_commit_guard.sh; do
    grep -qF "${hook}" .kimi-code/hooks/install.sh || \
        { fail ".kimi-code/hooks/install.sh does not install ${hook}"; hook_errors=1; }
done
for literal in '@deepseek-ai/dsh-hooks-claude-code' './.dsh/hooks.json'; do
    for f in .dsh/hooks/install.sh .dsh/cordis.patch.yml; do
        grep -qF -- "${literal}" "${f}" || { fail "${f} no longer names ${literal}"; hook_errors=1; }
    done
done

for f in .claude/hooks/stage_commit_guard.sh .codex/hooks/stage_commit_guard.sh \
         .dsh/hooks/stage_commit_guard.sh .qwen/hooks/stage_commit_guard.sh; do
    grep -qF '"hookEventName":"PreToolUse","permissionDecision":"deny"' "${f}" || \
        { fail "${f} no longer emits a PreToolUse deny decision"; hook_errors=1; }
done
grep -qF '"hookSpecificOutput":{"permissionDecision":"deny"' .kimi-code/hooks/stage_commit_guard.sh || \
    { fail ".kimi-code/hooks/stage_commit_guard.sh no longer emits Kimi's deny shape"; hook_errors=1; }
{ grep -qF '"permission":"deny"' .cursor/hooks/stage_commit_guard.sh && grep -qF 'exit 2' .cursor/hooks/stage_commit_guard.sh; } || \
    { fail ".cursor/hooks/stage_commit_guard.sh lost its deny permission or exit 2"; hook_errors=1; }
{ grep -qF 'exit 1' .pi/extensions/stage-hooks/stage_commit_guard.sh && \
  grep -qF 'block: true' .pi/extensions/stage-hooks/index.ts; } || \
    { fail ".pi stage hook extension no longer blocks a declined shell command"; hook_errors=1; }
grep -qE '"matcher"[[:space:]]*:[[:space:]]*"bash"' .dsh/hooks.json || \
    { fail ".dsh/hooks.json no longer matches DSH's lowercase bash tool"; hook_errors=1; }
grep -qF '"decision":"deny"' .agy/hooks/stage_commit_guard.sh || \
    { fail ".agy/hooks/stage_commit_guard.sh no longer emits Antigravity's deny decision"; hook_errors=1; }
{ grep -qF '"decision":"block"' .devin/hooks/stage_commit_guard.sh && grep -qF 'exit 2' .devin/hooks/stage_commit_guard.sh; } || \
    { fail ".devin/hooks/stage_commit_guard.sh lost Devin's block decision or exit 2"; hook_errors=1; }
for f in .agents/hooks.json .devin/hooks.v1.json; do
    grep -qF 'stage_involve_gate.sh' "${f}" || { fail "${f} does not register stage_involve_gate.sh"; hook_errors=1; }
done
for hook in stage_model_id.sh stage_memory.sh stage_commit_guard.sh stage_involve_gate.sh; do
    grep -qF "../.agy/hooks/${hook}" .agents/hooks.json || \
        { fail ".agents/hooks.json does not register ../.agy/hooks/${hook}"; hook_errors=1; }
done
grep -qF 'stage_bash_gate.sh' .devin/hooks.v1.json || { fail ".devin/hooks.v1.json does not register stage_bash_gate.sh"; hook_errors=1; }
grep -qF 'stage_involve_record.sh' .devin/hooks.v1.json || { fail ".devin/hooks.v1.json does not register stage_involve_record.sh"; hook_errors=1; }
[[ -f .codex/plugins/stage/assets/icon.png ]] || { fail ".codex/plugins/stage/assets/icon.png is missing"; hook_errors=1; }
grep -qF '.agy/skills' .agents/skills.json || \
    { fail ".agents/skills.json does not register Antigravity's /stage wrapper folder"; hook_errors=1; }
for key in claude codex cursor; do
    grep -q "\"${key}\"[[:space:]]*:[[:space:]]*false" .devin/config.json || \
        { fail ".devin/config.json does not turn off Devin's ${key} import"; hook_errors=1; }
done
for w in .agy/skills/stage .agy/skills/stage-auto .devin/skills/stage .devin/skills/stage-auto; do
    grep -qF ".agents/commands/${w##*/}.md" "${w}/SKILL.md" 2>/dev/null || \
        { fail "${w}/SKILL.md does not point at .agents/commands/${w##*/}.md"; hook_errors=1; }
done
for w in .agy/skills/stage .agy/skills/stage-auto; do
    frontmatter_has_line "${w}/SKILL.md" 'disable-model-invocation: true' 2>/dev/null || \
        { fail "${w}/SKILL.md lacks disable-model-invocation: true"; hook_errors=1; }
done
grep -qF 'note_agy_hooks' execs/update.sh || \
    { fail "execs/update.sh lacks note_agy_hooks"; hook_errors=1; }
grep -qF 'stage_hook_drift' execs/update.sh || \
    { fail "execs/update.sh lacks structural AST stage_hook_drift"; hook_errors=1; }
awk '/^HOOK_CONFIGS=\(/, /^\)/' execs/update.sh | grep -qF '".dsh/hooks.json"' || \
    { fail "execs/update.sh must keep .dsh/hooks.json in HOOK_CONFIGS (overwritten only with --force)"; hook_errors=1; }
#     The memory index lives once in .agents/scripts/memory.sh and every
#     harness's stage_memory.sh is a thin adapter sourcing it. Pin the shared
#     core's field separator (' · '), 180-day aging window (BSD and GNU), literal
#     type `env` gate, CRLF stripping, and non-source boundary, and verify all
#     nine adapters delegate to the shared core rather than duplicating it.
for f in .agents/scripts/memory.sh "${CONV_EN}"; do
    grep -qF ' · ' "${f}" 2>/dev/null || \
        { fail "${f} no longer carries the memory index separator ' · '"; hook_errors=1; }
done
{ grep -qF -- '-v-180d' .agents/scripts/memory.sh && grep -qF '180 days ago' .agents/scripts/memory.sh; } || \
    { fail ".agents/scripts/memory.sh lost a spelling of the 180-day cutoff (-v-180d / '180 days ago')"; hook_errors=1; }
grep -qF 'f["type"] == "env"' .agents/scripts/memory.sh || \
    { fail ".agents/scripts/memory.sh no longer gates the stale mark on the literal type env"; hook_errors=1; }
grep -qF 'sub(/\r$/, "")' .agents/scripts/memory.sh || \
    { fail ".agents/scripts/memory.sh no longer strips trailing CR for CRLF memory files"; hook_errors=1; }
grep -qF 'A memory is never a source for a number' .agents/scripts/memory.sh || \
    { fail ".agents/scripts/memory.sh no longer states that a memory is never a source"; hook_errors=1; }
grep -qF '180 days' "${CONV_EN}" || \
    { fail "conventions §12 (project memory) no longer states the 180-day aging window"; hook_errors=1; }
for f in .claude/hooks/stage_memory.sh .codex/hooks/stage_memory.sh \
         .cursor/hooks/stage_memory.sh .kimi-code/hooks/stage_memory.sh \
         .dsh/hooks/stage_memory.sh .pi/extensions/stage-hooks/stage_memory.sh \
         .agy/hooks/stage_memory.sh .devin/hooks/stage_memory.sh \
         .qwen/hooks/stage_memory.sh; do
    { grep -qF '.agents/scripts/memory.sh' "${f}" && grep -qF 'stage_memory_run' "${f}"; } || \
        { fail "${f} is not a thin adapter over .agents/scripts/memory.sh"; hook_errors=1; }
    if grep -qE '^[[:space:]]*entries\(\)' "${f}"; then
        fail "${f} duplicates entries() instead of delegating to .agents/scripts/memory.sh"
        hook_errors=1
    fi
done
(( hook_errors == 0 )) && note "hooks ship, parse, and register natively in all nine harnesses (runtime execution covered by tests/test_hooks.sh and tests/test_harness_hooks.sh)"

# 18. The provenance line is stated in the same skills in all seven trees.
#     Conventions §8 makes model_id / model_trail every producer's job; each
#     manifest repeats it once so a run following the skill alone still records
#     it. Which skills carry it is a decision — flow-status writes nothing and
#     evid-curator writes only the mates/ store, which carries neither — and a
#     tree that drifts from that decision records provenance on one harness and
#     not on the next.
section "Provenance line parity"
prov_errors=0
prov_marker() { # $1 = tree root; prints the skills whose manifests state it
    local root="$1" skill
    while IFS= read -r skill; do
        if grep -qF 'model_trail' "${root}/${skill}/SKILL.md" 2>/dev/null; then
            printf '%s\n' "${skill}"
        fi
    done < <(printf '%s\n' "${SKILLS}")
}
PROV_BASELINE="$(prov_marker .agents/skills)"
if [[ -z "${PROV_BASELINE}" ]]; then
    fail ".agents/skills states model_trail in no manifest; conventions §8 asks every producer to"
    prov_errors=1
fi
for root in "${SKILL_ROOTS[@]:1}"; do
    if [[ "$(prov_marker "${root}")" != "${PROV_BASELINE}" ]]; then
        fail "${root} states the provenance line in a different set of skills than .agents/skills:"
        diff <(printf '%s\n' "${PROV_BASELINE}") <(prov_marker "${root}") | sed 's/^/      /'
        prov_errors=1
    fi
done
(( prov_errors == 0 )) && note "$(printf '%s\n' "${PROV_BASELINE}" | wc -l | tr -d ' ') skills state the provenance line, the same set in all seven trees"

# 19. The optional local image_gen -> editable PPTX -> rendered PDF figure
#     pipeline lives in stage-figs-designer/references/pptx-pipeline.md, loaded
#     only when Step 0 detects those local tools. Keeping it out of SKILL.md
#     keeps every harness tree aligned without override spans, while literal
#     markers protect each link in the pipeline and keep pipeline-only tools out
#     of every SKILL.md.
section "Optional local figure PPTX pipeline"
codex_fig_errors=0
CODEX_FIG_REF=".agents/skills/stage-figs-designer/references/pptx-pipeline.md"
CODEX_FIG_SKILL=".agents/skills/stage-figs-designer/SKILL.md"
CODEX_FIG_UI=".codex/skills/stage-figs-designer/agents/openai.yaml"
CODEX_FIG_MARKERS=(
    'image_gen'
    'manus/figs/srcs/<nn>_<slug>.pptx'
    'manus/figs/srcs/<nn>_<slug>.sources.md'
    'manus/figs/srcs/<nn>_<slug>.render.yml'
    'role: illustrative-only'
    '@oai/artifact-tool'
    'soffice'
    'source_sha256'
    'output_sha256'
    'slides_test.py'
    'render_slides.py'
    'view_image'
    'bash execs/run.sh'
    'bash execs/scpts/lint.sh'
)
if [[ -f "${CODEX_FIG_REF}" ]]; then
    for marker in "${CODEX_FIG_MARKERS[@]}"; do
        grep -qF -- "${marker}" "${CODEX_FIG_REF}" || {
            fail "${CODEX_FIG_REF}: optional local figure pipeline is missing '${marker}'"
            codex_fig_errors=1
        }
    done
else
    fail "${CODEX_FIG_REF} is missing"
    codex_fig_errors=1
fi
if [[ -f "${CODEX_FIG_SKILL}" ]]; then
    grep -qF -- 'references/pptx-pipeline.md' "${CODEX_FIG_SKILL}" || {
        fail "${CODEX_FIG_SKILL}: does not point to references/pptx-pipeline.md"
        codex_fig_errors=1
    }
else
    fail "${CODEX_FIG_SKILL} is missing"
    codex_fig_errors=1
fi
for marker in 'editable PPTX' 'Image Gen' 'render the final PDF'; do
    grep -qF -- "${marker}" "${CODEX_FIG_UI}" 2>/dev/null || {
        fail "${CODEX_FIG_UI}: UI contract is missing '${marker}'"
        codex_fig_errors=1
    }
done
grep -qF 'allow_implicit_invocation: true' "${CODEX_FIG_UI}" 2>/dev/null || {
    fail "${CODEX_FIG_UI}: the non-slash-only figure skill must allow implicit invocation"
    codex_fig_errors=1
}
for root in "${SKILL_ROOTS[@]}"; do
    path="${root}/stage-figs-designer/SKILL.md"
    for marker in 'image_gen' '@oai/artifact-tool' 'manus/figs/srcs/<nn>_<slug>.pptx'; do
        if grep -qF -- "${marker}" "${path}" 2>/dev/null; then
            fail "${path}: contains pipeline-only figure marker '${marker}' (belongs in references/pptx-pipeline.md)"
            codex_fig_errors=1
        fi
    done
done
(( codex_fig_errors == 0 )) && note "the optional PPTX pipeline lives in references/pptx-pipeline.md; SKILL.md points to it without hardcoding pipeline-only markers; Codex UI links to it"

# 20. Portable visual standards, HTML/SVG, plot-kit, studio & table references,
#     plus section-level notes/style.md co-ownership and zero-Python visual scripts.
section "Portable visual & table design references and co-ownership"
visual_ref_errors=0
for ref_pair in \
    ".agents/skills/stage-figs-designer/SKILL.md|references/visual-standards.md" \
    ".agents/skills/stage-figs-designer/SKILL.md|references/html-svg-pipeline.md" \
    ".agents/skills/stage-figs-designer/SKILL.md|references/plot-kit.md" \
    ".agents/skills/stage-figs-designer/SKILL.md|references/studio-workflow.md" \
    ".agents/skills/stage-figs-designer/SKILL.md|references/pptx-bridge.md" \
    ".agents/skills/stage-tabs-builder/SKILL.md|references/table-design.md"; do
    skill_md="${ref_pair%%|*}"
    rel_ref="${ref_pair#*|}"
    ref_path="$(dirname "${skill_md}")/${rel_ref}"
    if [[ ! -f "${ref_path}" ]]; then
        fail "${ref_path} is missing"
        visual_ref_errors=1
    fi
    if ! grep -qF -- "${rel_ref}" "${skill_md}" 2>/dev/null; then
        fail "${skill_md} does not point to ${rel_ref}"
        visual_ref_errors=1
    fi
done
for vscript in \
    .agents/skills/stage-figs-designer/scripts/fig_render.pl \
    .agents/skills/stage-figs-designer/scripts/fig_check.pl \
    .agents/skills/stage-figs-designer/scripts/fig_pptx.pl; do
    if [[ ! -x "${vscript}" ]]; then
        fail "${vscript} is missing or not executable"
        visual_ref_errors=1
    fi
done
for coowner in \
    .agents/skills/stage-copy-editor/SKILL.md \
    .agents/skills/stage-copy-editor/references/style-profile.md; do
    if ! grep -qF '## Visual' "${coowner}" 2>/dev/null; then
        fail "${coowner} does not document preserving ## Visual in notes/style.md"
        visual_ref_errors=1
    fi
done
(( visual_ref_errors == 0 )) && note "portable visual/table references, fig_render.pl/fig_check.pl/fig_pptx.pl, and notes/style.md ## Visual co-ownership verified"


# 21. The versioned memory store ships as its template. STAGE is the template
#     every paper starts from — a clone or the GitHub template copies
#     .stage/memory/ as is — so a memory about developing STAGE would arrive in
#     every paper as a fact about that paper. Upstream's own memories live
#     under the git-ignored .stage/memory/local/ whatever their scope (README,
#     "Working on STAGE itself"); this holds the tracked store to the files the
#     template ships.
section "Upstream memory store ships as its template"
MEMORY_TEMPLATE_FILES='.stage/memory/.gitkeep'
tracked_memory="$(git ls-files .stage/memory)"
if [[ "${tracked_memory}" == "${MEMORY_TEMPLATE_FILES}" ]]; then
    note ".stage/memory/ tracks only the files the template ships"
else
    fail ".stage/memory/ tracks more than the template ships; STAGE's own memories belong under the git-ignored .stage/memory/local/:"
    diff <(printf '%s\n' "${MEMORY_TEMPLATE_FILES}") <(printf '%s\n' "${tracked_memory}") | sed 's/^/      /'
fi

section "Toolchain, zero-Python, and test layout invariants"
layout_errors=0
tracked_py="$(git ls-files '*.py')"
if [[ -n "${tracked_py}" ]]; then
    fail "STAGE tracks zero .py files, found: ${tracked_py}"
    layout_errors=1
fi
scpts_actual="$(ls -1 execs/scpts | LC_ALL=C sort | tr '\n' ' ')"
if [[ "${scpts_actual}" != "fmt.sh import.sh inputs.sh lint.sh " ]]; then
    fail "execs/scpts/ must contain strictly 4 scripts (fmt.sh import.sh inputs.sh lint.sh), found: ${scpts_actual}"
    layout_errors=1
fi
flat_tests="$(find .github/scripts -maxdepth 1 \( -name 'test_*.sh' -o -name '*.test.mjs' \) | sort)"
if [[ -n "${flat_tests}" ]]; then
    fail "all test scripts must live under .github/scripts/tests/, found at root: ${flat_tests}"
    layout_errors=1
fi
for script in .github/scripts/check_all.sh .github/hooks/pre-push .github/scripts/port.sh; do
    [[ -x "${script}" ]] || { fail "${script} is missing or not executable"; layout_errors=1; }
    /bin/bash -n "${script}" 2>/dev/null || { fail "${script} failed /bin/bash -n (Bash 3.2)"; layout_errors=1; }
done
for pl in .github/scripts/port/port.pl .agents/skills/*/scripts/*.pl .github/scripts/tests/*.pl; do
    [[ -f "${pl}" ]] || continue
    perl -c "${pl}" >/dev/null 2>&1 || { fail "${pl} failed perl -c"; layout_errors=1; }
done
(( layout_errors == 0 )) && note "zero tracked .py files; execs/scpts/ has 4 scripts; tests live in .github/scripts/tests/; all Perl auditors and entrypoints parse"

section "Multi-agent guardrails, adapter boundary, and /swarm hooks"
ma_errors=0
MA_HARNESS_RE='Antigravity|Claude Code|Codex|Cursor|Devin|DSH|Kimi Code|Qwen Code|Agent Teams|AgentSwarm|run_workflow|invoke_subagent|stage_subagent|/swarm|/teamwork|(^|[^[:alnum:]_-])agy([^[:alnum:]_-]|$)'
grep -qF 'collaborative multi-agent' AGENTS.md || {
    fail "AGENTS.md is missing its collaborative multi-agent guardrails"
    ma_errors=1
}
grep -qF 'Single-writer shared ledgers' AGENTS.md || {
    fail "AGENTS.md is missing its single-writer shared ledgers guardrail"
    ma_errors=1
}
for neutral_file in AGENTS.md "${AUTO_PROCEDURE}"; do
    if grep -qE "${MA_HARNESS_RE}" "${neutral_file}"; then
        fail "${neutral_file} leaks harness-specific names or multi-agent commands across the adapter boundary"
        ma_errors=1
    fi
done
grep -qFx '## Parallel and multi-agent coordination' "${AUTO_PROCEDURE}" || {
    fail "${AUTO_PROCEDURE} is missing '## Parallel and multi-agent coordination'"
    ma_errors=1
}
conv_sec6="$(awk '/^## 6\. / { on = 1; next } on && /^## / { exit } on { print }' "${CONV_EN}")"
if ! grep -qFx '### Collaborative multi-agent sessions' <<< "${conv_sec6}"; then
    fail "${CONV_EN}: §6 is missing '### Collaborative multi-agent sessions'"
    ma_errors=1
fi
if grep -qE "${MA_HARNESS_RE}" <<< "${conv_sec6}"; then
    fail "${CONV_EN}: §6 leaks harness-specific names or commands before §13"
    ma_errors=1
fi
conv_sec13="$(awk '/^## 13\. / { on = 1; next } on && /^## / { exit } on { print }' "${CONV_EN}")"
if ! grep -qFx '### Multi-agent adapters' <<< "${conv_sec13}"; then
    fail "${CONV_EN}: §13 is missing '### Multi-agent adapters'"
    ma_errors=1
fi
for adapter_marker in 'Antigravity' 'Claude Code' 'Codex' 'Kimi Code' 'Pi' 'cursor' 'devin' 'dsh' 'qwen' '/swarm' '/teamwork' 'run_workflow' 'Agent Teams' 'AgentSwarm' 'stage_subagent'; do
    grep -qF -- "${adapter_marker}" <<< "${conv_sec13}" || {
        fail "${CONV_EN}: §13 Multi-agent adapters omits '${adapter_marker}'"
        ma_errors=1
    }
done
for hook_core in .agents/scripts/involve.sh .agents/scripts/json.sh; do
    grep -qF 'swarm|teamwork' "${hook_core}" || {
        fail "${hook_core} does not recognize /swarm and /teamwork invocations"
        ma_errors=1
    }
done
for ma_wrapper in .agy/skills/stage-auto/SKILL.md .claude/commands/stage-auto.md \
                  "${CODEX_AUTO_SKILL}" "${KIMI_AUTO_SKILL}" .pi/prompts/stage-auto.md; do
    grep -qF 'writing-workflow-conventions.md` §6 and §13' "${ma_wrapper}" || {
        fail "${ma_wrapper} is missing its §6 and §13 multi-agent coordination note"
        ma_errors=1
    }
done
if [[ -e .agy/workflows ]]; then
    fail ".agy/workflows must not exist; Antigravity run_workflow stays inline on demand"
    ma_errors=1
fi
(( ma_errors == 0 )) && note "multi-agent guardrails, adapter boundary, /swarm+/teamwork hook markers, and 9-harness adapters verified"

if (( FAILURES > 0 )); then
    printf '%d check(s) failed.\n' "${FAILURES}"
    exit 1
fi
printf 'All consistency checks passed.\n'
