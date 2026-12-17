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

# 4f. /stage-auto is the goal-run grant (conventions §11.5): one shared
#     procedure under .agents/commands, thin native entry points in every
#     harness, each explicit-only. The procedure never starts a skill marked †,
#     so it must name every one of them, and it and every entry point carry the
#     one sentence that says so. STAR's launch machinery (stop=,
#     auto=unattended, .await) stays out of all of them, and the procedure and
#     its wrappers ship in English only: a zh-CN copy would be listed by its host
#     as a second command.
section "Goal run grant (/stage-auto)"
auto_errors=0
AUTO_PROCEDURE=".agents/commands/stage-auto.md"
AUTO_DAGGER='A skill marked † is never started'
AUTO_STAR='stop=|auto=unattended|\.await'
if [[ ! -f "${AUTO_PROCEDURE}" ]]; then
    fail "${AUTO_PROCEDURE} is missing"
    auto_errors=1
else
    while IFS= read -r skill; do
        grep -qF "\`${skill}\`" "${AUTO_PROCEDURE}" || {
            fail "${AUTO_PROCEDURE} does not name ${skill} among the † skills a goal run never starts"
            auto_errors=1
        }
    done < <(printf '%s\n' "${SLASH_ONLY}")
    grep -qF 'Green lint is never the check' "${AUTO_PROCEDURE}" || {
        fail "${AUTO_PROCEDURE} lost the rule that green lint is never a goal run's check"
        auto_errors=1
    }
    grep -qF -- "${AUTO_DAGGER}" "${AUTO_PROCEDURE}" || {
        fail "${AUTO_PROCEDURE} does not state that a skill marked † is never started"
        auto_errors=1
    }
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
       ! grep -qF -- "${AUTO_DAGGER}" "${wrapper}"; then
        fail "${wrapper} does not delegate to ${AUTO_PROCEDURE} with its native argument marker ${argument_marker}, or drops the sentence '${AUTO_DAGGER}'"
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
   ! grep -qF 'is never started: show the exact `$stage-<name> <argument>` invocation' "${CODEX_AUTO_SKILL}" || \
   ! grep -qF -- "${AUTO_DAGGER}" "${CODEX_AUTO_SKILL}"; then
    fail "${PLUGIN_ROOT} does not carry the explicit-only \$stage-auto wrapper around ${AUTO_PROCEDURE}, with its \$stage-<name> spelling in both the adapt bullet and the † hand-back, and the sentence '${AUTO_DAGGER}'"
    auto_errors=1
fi
KIMI_AUTO_SKILL="${KIMI_PLUGIN_ROOT}/skills/stage-auto/SKILL.md"
if [[ ! -f "${KIMI_AUTO_SKILL}" ]] || \
   ! frontmatter_has_line "${KIMI_AUTO_SKILL}" 'name: stage-auto' || \
   ! frontmatter_has_line "${KIMI_AUTO_SKILL}" 'disableModelInvocation: true' || \
   ! grep -qF 'Read `.agents/commands/stage-auto.md`' "${KIMI_AUTO_SKILL}" || \
   ! grep -qF '/stage-auto' "${KIMI_PLUGIN_ROOT}/.kimi-plugin/plugin.json" || \
   ! grep -qF -- '- `/skill:stage-<name> <argument>` is the spelling' "${KIMI_AUTO_SKILL}" || \
   ! grep -qF 'is never started: show the exact `/skill:stage-<name> <argument>` invocation' "${KIMI_AUTO_SKILL}" || \
   ! grep -qF -- "${AUTO_DAGGER}" "${KIMI_AUTO_SKILL}"; then
    fail "${KIMI_PLUGIN_ROOT} does not carry the explicit-only /stage-auto wrapper around ${AUTO_PROCEDURE}, with its /skill:stage-<name> spelling in both the adapt bullet and the † hand-back, and the sentence '${AUTO_DAGGER}'"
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
   ! grep -qF -- "${AUTO_DAGGER}" "${DSH_COMMAND_IMPL}"; then
    fail "${DSH_COMMAND_IMPL}'s /stage-auto follow-up does not ask for a missing goal, name the .dsh/skills copy it starts, or carry the sentence '${AUTO_DAGGER}'"
    auto_errors=1
fi
for skill_auto in .agy/skills/stage-auto/SKILL.md .devin/skills/stage-auto/SKILL.md; do
    if [[ ! -f "${skill_auto}" ]] || \
       ! frontmatter_has_line "${skill_auto}" 'name: stage-auto' || \
       ! grep -qF 'Read `.agents/commands/stage-auto.md`' "${skill_auto}" || \
       ! grep -qF 'STAGE_LANG=en|zh' "${skill_auto}" || \
       ! grep -qF -- "${AUTO_DAGGER}" "${skill_auto}"; then
        fail "${skill_auto} is not a valid explicit-only /stage-auto wrapper around ${AUTO_PROCEDURE}"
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
if ! grep -qF '(../../../.agents/commands/stage-auto.md)' "${CONV_EN}"; then
    fail "${CONV_EN} does not link the goal-run procedure from §11"
    auto_errors=1
fi
if ! grep -qF '`stage-auto <goal>`' AGENTS.md || grep -qF '/stage-auto' AGENTS.md; then
    fail 'AGENTS.md must name `stage-auto <goal>`, harness-neutrally'
    auto_errors=1
fi
(( auto_errors == 0 )) && note "/stage-auto is one shared procedure behind explicit-only entry points in all nine harnesses; it never starts the $(printf '%s\n' "${SLASH_ONLY}" | wc -l | tr -d ' ') skills marked † and carries no STAR grant machinery"

# 5. Bilingual twins: every reference .md has its _zh.md counterpart and vice
#    versa. SKILL.md is English only, in the skill trees and in the router
#    plugins alike: no run loads a Chinese edition of it, so a SKILL_zh.md
#    anywhere fails.
section "Bilingual twins in skill trees"
twin_errors=0
while IFS= read -r f; do
    [[ "${f}" == */SKILL.md ]] && continue
    if [[ "${f}" == *_zh.md ]]; then
        [[ -f "${f%_zh.md}.md" ]] || { fail "${f} has no English counterpart"; twin_errors=1; }
    else
        [[ -f "${f%.md}_zh.md" ]] || { fail "${f} has no _zh.md counterpart"; twin_errors=1; }
    fi
done < <(find -L "${SKILL_ROOTS[@]}" -type f -name '*.md')
while IFS= read -r f; do
    fail "${f}: SKILL.md has no Chinese edition; a Chinese run reads SKILL.md and replies in Chinese"
    twin_errors=1
done < <(find -L "${SKILL_ROOTS[@]}" .agy/skills .devin/skills .codex/skills .codex/plugins .kimi-code/plugins -name SKILL_zh.md | sort)
(( twin_errors == 0 )) && note "every reference .md file has its bilingual twin; no tree or plugin carries a SKILL_zh.md"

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
        for key in .env STAGE_LANG INVOLVE '§7.6' '§7.7'; do
            if ! grep -Fq -- "${key}" "${path}"; then
                fail "${path}: missing shared environment control ${key}"
                control_errors=1
            fi
        done
    done < <(printf '%s\n' "${SKILLS}")
done
(( control_errors == 0 )) && note "all manifests carry one Shared conventions paragraph naming .env, STAGE_LANG and INVOLVE under §7.6 and §7.7"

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
(( conv_errors == 0 )) && note "conventions structure pinned; ${cite_checked} distinct §n citations resolve"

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
             README.md README.zh-CN.md; do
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
    done < <(perl -CSD -Mutf8 -ne '
        BEGIN { $CJK = qr/[\p{Han}\p{Block=CJK_Symbols_and_Punctuation}\p{Block=Halfwidth_and_Fullwidth_Forms}]/ }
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
#     What the awk does is shown, not read: every copy is run at its own depth
#     against one store of four memories — an aged `env`, a fresh `env`, a
#     `deadend` of the same date, and a legacy file with no `summary:` — and has
#     to list all four and mark exactly one, so a copy whose parsing breaks
#     fails here rather than silently injecting nothing into every session of
#     that harness.
if make_temp_dir stage-memory-fixture; then
    memory_fixture="${TMP_DIR}"
else
    fail "could not create the memory-hook fixture directory"
    hook_errors=1
    memory_fixture=""
fi
if [[ -n "${memory_fixture}" ]]; then
    mkdir -p "${memory_fixture}/.stage/memory/local"
    # The hooks source the shared JSON helpers, as a real project has them.
    mkdir -p "${memory_fixture}/.agents" && cp -R .agents/scripts "${memory_fixture}/.agents/"
    printf -- '---\ntype: env\nscope: machine:box\nsummary: stage.cls builds here only under xelatex\nverified: 2025-01-01\n---\nbody\n' > "${memory_fixture}/.stage/memory/xelatex-only.md"
    printf -- '---\ntype: env\nscope: machine:box\nsummary: latexmk is available on PATH\nverified: 2099-01-01\n---\nbody\n' > "${memory_fixture}/.stage/memory/fresh-env.md"
    printf -- '---\ntype: deadend\nscope: cycle:demo_2026\nsummary: the benchmark framing read as incremental\nverified: 2025-01-01\n---\nbody\n' > "${memory_fixture}/.stage/memory/benchmark-framing.md"
    printf -- '---\ntype: pref\nscope: global\nverified: 2026-09-01\n---\n\nThe first body line stands in.\n' > "${memory_fixture}/.stage/memory/local/legacy.md"
    for f in .claude/hooks/stage_memory.sh .codex/hooks/stage_memory.sh \
             .cursor/hooks/stage_memory.sh .kimi-code/hooks/stage_memory.sh \
             .dsh/hooks/stage_memory.sh .pi/extensions/stage-hooks/stage_memory.sh \
             .agy/hooks/stage_memory.sh .devin/hooks/stage_memory.sh \
             .qwen/hooks/stage_memory.sh; do
        mkdir -p "${memory_fixture}/$(dirname "${f}")"
        cp "${f}" "${memory_fixture}/${f}"
        listed="$(bash "${memory_fixture}/${f}" --list </dev/null 2>/dev/null)"
        if [[ "$(grep -c '^- ' <<< "${listed}")" != 4 || "$(grep -c '\[stale:' <<< "${listed}")" != 1 || "${listed}" != *"— The first body line stands in."* || "${listed}" != *"— latexmk is available on PATH"* ]]; then
            fail "${f} --list does not index the fixture store (4 lines, 1 stale mark, fresh env unflagged, legacy summary from the body):"
            printf '%s\n' "${listed:-<nothing>}" | sed 's/^/      /'
            hook_errors=1
        fi
    done
    rm -rf "${memory_fixture}"
fi

# The commit guard, Bash gate, involve core, and heredoc reader live once as
# canonical scripts under .agents/scripts/ and each harness script is a thin
# adapter sourcing its core. Pin required symbols and guarantees, and verify
# every harness adapter delegates instead of duplicating rule logic.
{ grep -qE '^stage_strip_heredocs\(\)' .agents/scripts/shell_heredoc.sh && grep -qE '^stage_open_quote\(\)' .agents/scripts/shell_heredoc.sh; } || \
    { fail ".agents/scripts/shell_heredoc.sh must define stage_strip_heredocs() and stage_open_quote()"; hook_errors=1; }
grep -qF 'shell_heredoc.sh' .agents/scripts/commit_guard.sh || \
    { fail ".agents/scripts/commit_guard.sh does not source shell_heredoc.sh"; hook_errors=1; }
grep -qE '^stage_commit_guard_run\(\)' .agents/scripts/commit_guard.sh || \
    { fail ".agents/scripts/commit_guard.sh does not define stage_commit_guard_run()"; hook_errors=1; }
grep -qF 'a freeze tag is the immutable record of what was submitted' .agents/scripts/commit_guard.sh || \
    { fail ".agents/scripts/commit_guard.sh: freeze-tag protection (conventions §1.4) is missing"; hook_errors=1; }
for f in .claude/hooks/stage_commit_guard.sh .codex/hooks/stage_commit_guard.sh \
         .cursor/hooks/stage_commit_guard.sh .dsh/hooks/stage_commit_guard.sh \
         .kimi-code/hooks/stage_commit_guard.sh .pi/extensions/stage-hooks/stage_commit_guard.sh \
         .agy/hooks/stage_commit_guard.sh .devin/hooks/stage_commit_guard.sh \
         .qwen/hooks/stage_commit_guard.sh; do
    { grep -qF '.agents/scripts/commit_guard.sh' "${f}" && grep -qE 'stage_commit_guard_(json|run)' "${f}"; } || \
        { fail "${f} is not a thin adapter over .agents/scripts/commit_guard.sh"; hook_errors=1; }
    if grep -qE '^[[:space:]]*(stage_)?strip_heredocs\(\)' "${f}"; then
        fail "${f} duplicates strip_heredocs() instead of delegating to .agents/scripts/commit_guard.sh"
        hook_errors=1
    fi
done
grep -qF 'shell_heredoc.sh' .agents/scripts/bash_gate.sh || \
    { fail ".agents/scripts/bash_gate.sh does not source shell_heredoc.sh"; hook_errors=1; }
grep -qE '^stage_bash_gate_allow\(\)' .agents/scripts/bash_gate.sh || \
    { fail ".agents/scripts/bash_gate.sh does not define stage_bash_gate_allow()"; hook_errors=1; }
if grep -qF -- '--quoted-pass' .agents/scripts/bash_gate.sh .claude/hooks/stage_bash_gate.sh .devin/hooks/stage_bash_gate.sh; then
    fail "bash gate still uses a --quoted-pass subprocess fork instead of an in-process Pass 2 call"
    hook_errors=1
fi
for f in .claude/hooks/stage_bash_gate.sh .devin/hooks/stage_bash_gate.sh; do
    { grep -qF '.agents/scripts/bash_gate.sh' "${f}" && grep -qF 'stage_bash_gate_allow' "${f}"; } || \
        { fail "${f} is not a thin adapter over .agents/scripts/bash_gate.sh"; hook_errors=1; }
    if grep -qE '^[[:space:]]*(stage_)?strip_heredocs\(\)' "${f}"; then
        fail "${f} duplicates strip_heredocs() instead of delegating to .agents/scripts/bash_gate.sh"
        hook_errors=1
    fi
done
grep -qF '"matcher": "^(edit|write_file|notebook_edit)$"' .qwen/settings.json || \
    { fail ".qwen/settings.json edit matcher is not anchored to ^(edit|write_file|notebook_edit)$"; hook_errors=1; }
grep -qF '"matcher": "^run_shell_command$"' .qwen/settings.json || \
    { fail ".qwen/settings.json shell matcher is not anchored to ^run_shell_command$"; hook_errors=1; }
grep -qF 'stage_model_id.sh --resolve *' .qwen/settings.json || \
    { fail ".qwen/settings.json permissions.allow missing stage_model_id.sh --resolve *"; hook_errors=1; }
#     Parity shows the nine rule bodies agree, not what they decide, and each
#     prelude still filters and parses on its own. Every copy runs, in a scratch
#     repository at its own depth and fed the way its harness feeds it, over
#     fixed commands: a spelling the shell reads as git is git. A case reads
#     through %b, so \n in it is a newline.
if make_temp_dir stage-commit-guard-check; then guard_dir="${TMP_DIR}"; else guard_dir=""; fi
if [[ -n "${guard_dir}" ]]; then
    git -C "${guard_dir}" init -q
    # One commit and one tag, so a push naming a tag this clone holds by its
    # short name is tested too.
    git -C "${guard_dir}" -c user.name=ci -c user.email=ci@ci commit -q --allow-empty -m x
    git -C "${guard_dir}" tag v1.0
    head -c $((11 * 1024 * 1024)) /dev/zero > "${guard_dir}/big.pdf"
    GUARDS=(.claude/hooks/stage_commit_guard.sh .codex/hooks/stage_commit_guard.sh
            .cursor/hooks/stage_commit_guard.sh .dsh/hooks/stage_commit_guard.sh
            .kimi-code/hooks/stage_commit_guard.sh .pi/extensions/stage-hooks/stage_commit_guard.sh
            .qwen/hooks/stage_commit_guard.sh
            .agy/hooks/stage_commit_guard.sh .devin/hooks/stage_commit_guard.sh)
    for f in "${GUARDS[@]}"; do
        mkdir -p "${guard_dir}/$(dirname "${f}")"
        cp "${f}" "${guard_dir}/${f}"
    done
    mkdir -p "${guard_dir}/.agents" && cp -R .agents/scripts "${guard_dir}/.agents/"
    guard_errors=0
    while IFS= read -r err; do
        [[ -n "${err}" ]] || continue
        fail "${err}"
        guard_errors=1
        hook_errors=1
    done < <(perl -MJSON::PP=encode_json,decode_json -MFile::Temp=tempdir -MPOSIX -e '
use strict; use warnings;
my $guard_dir = shift @ARGV;
my @guards = @ARGV;

sub decode_escapes {
    my ($s) = @_;
    my @out;
    my $i = 0; my $n = length($s);
    while ($i < $n) {
        if (substr($s, $i, 1) eq "\\" && $i + 1 < $n) {
            my $nxt = substr($s, $i + 1, 1);
            if ($nxt eq "n")  { push @out, "\n"; $i += 2; next; }
            if ($nxt eq "t")  { push @out, "\t"; $i += 2; next; }
            if ($nxt eq "\\") { push @out, "\\"; $i += 2; next; }
        }
        push @out, substr($s, $i, 1);
        $i++;
    }
    return join("", @out);
}

sub run_guard {
    my ($cmd_ref, $cwd, $stdin_data) = @_;
    my $td = tempdir("sg-XXXXXX", TMPDIR => 1, CLEANUP => 1);
    my ($of, $ef, $if) = ("$td/out", "$td/err", "$td/in");
    if (defined $stdin_data) {
        open my $fh, ">:raw", $if or die $!; print {$fh} $stdin_data; close $fh;
    }
    my $pid = fork(); die $! unless defined $pid;
    if ($pid == 0) {
        chdir($cwd) or POSIX::_exit(127);
        open STDIN, "<", (defined($stdin_data) ? $if : "/dev/null") or POSIX::_exit(127);
        open STDOUT, ">", $of or POSIX::_exit(127);
        open STDERR, ">", $ef or POSIX::_exit(127);
        { exec { $cmd_ref->[0] } @$cmd_ref; }
        POSIX::_exit(127);
    }
    waitpid($pid, 0);
    my $rc = $? >> 8;
    my $slurp = sub { open my $f, "<:raw", $_[0] or return ""; local $/; my $d = <$f>; close $f; defined($d) ? $d : "" };
    return ($slurp->($of), $slurp->($ef), $rc);
}

sub check_one {
    my ($guard, $cmd, $want) = @_;
    my ($out, $err, $rc);
    if ($guard =~ m{^\.pi/}) {
        ($out, $err, $rc) = run_guard(["bash", $guard, $cmd], $guard_dir, undef);
    } else {
        my $payload;
        if ($guard =~ m{^\.cursor/}) {
            $payload = encode_json({ command => $cmd });
        } elsif ($guard =~ m{^\.agy/}) {
            $payload = encode_json({ toolCall => { name => "run_command", args => { CommandLine => $cmd } } });
        } else {
            $payload = encode_json({ tool_name => "Bash", tool_input => { command => $cmd } });
        }
        ($out, $err, $rc) = run_guard(["bash", $guard], $guard_dir, $payload);
    }
    if ($want eq "pass") {
        if ($rc != 0 || $out ne "" || $err ne "") {
            return "$guard: expected pass (rc=0, empty output), got rc=$rc stdout=[$out] stderr=[$err], for: [$cmd]";
        }
        return undef;
    }
    if ($guard =~ m{^\.pi/}) {
        if ($rc != 1 || index($out, "declined") < 0) {
            return "$guard: expected deny (rc=1, declined), got rc=$rc stdout=[$out] stderr=[$err], for: [$cmd]";
        }
        return undef;
    }
    my $expected_rc = ($guard =~ m{^\.(?:cursor|devin)/}) ? 2 : 0;
    if ($rc != $expected_rc) {
        return "$guard: expected deny rc=$expected_rc, got rc=$rc stdout=[$out] stderr=[$err], for: [$cmd]";
    }
    my $data = eval { decode_json($out) };
    if ($@ || ref($data) ne "HASH") {
        return "$guard: expected JSON deny output, got invalid JSON ($@): [$out], for: [$cmd]";
    }
    my $ok = 0;
    if ($guard =~ m{^\.cursor/}) {
        $ok = (($data->{permission} // "") eq "deny" && length($data->{agent_message} // "") > 0);
    } elsif ($guard =~ m{^\.devin/}) {
        $ok = (($data->{decision} // "") eq "block" && length($data->{reason} // "") > 0);
    } elsif ($guard =~ m{^\.agy/}) {
        $ok = (($data->{decision} // "") eq "deny" && length($data->{reason} // "") > 0);
    } elsif ($guard =~ m{^\.kimi-code/}) {
        my $hso = ref($data->{hookSpecificOutput}) eq "HASH" ? $data->{hookSpecificOutput} : {};
        $ok = (($hso->{permissionDecision} // "") eq "deny");
    } else {
        my $hso = ref($data->{hookSpecificOutput}) eq "HASH" ? $data->{hookSpecificOutput} : {};
        $ok = (($hso->{hookEventName} // "") eq "PreToolUse" && ($hso->{permissionDecision} // "") eq "deny");
    }
    if (!$ok) {
        return "$guard: JSON envelope did not match harness deny contract: [$out], for: [$cmd]";
    }
    return undef;
}

my @cases = <STDIN>;
close STDIN;
for my $raw (@cases) {
    $raw =~ s/[\r\n]+\z//;
    next if $raw eq "" || index($raw, "|") < 0;
    my ($want, $raw_cmd) = split(/\|/, $raw, 2);
    my $cmd = decode_escapes($raw_cmd);
    for my $guard (@guards) {
        my $msg = check_one($guard, $cmd, $want);
        print "$msg\n" if defined $msg;
    }
}
' "${guard_dir}" "${GUARDS[@]}" <<'CASES'
deny|git add -A
deny|\\git add -A
deny|g''it add -A
deny|git add "."
deny|git commit --amend
pass|git add notes/claims.md
pass|git commit -m "fix: -a is fine inside a message"
pass|git commit -F- <<'EOF'\ngit add -A is declined now\nEOF
pass|git commit -m "$(cat <<'EOF'\nfix: x\n\ngit rebase is declined too\nEOF\n)"
deny|echo $(( 1 << EOF ))\ngit add -A\nEOF
deny|GIT_SEQUENCE_EDITOR=: git rebase -i HEAD~2
deny|GIT_EDITOR=true git commit --amend
deny|FOO=bar git reset --hard
deny|env git add -A
deny|{ git add -A; }
deny|if true; then git add -A; fi
deny|bash -c "git add -A"
pass|env git status
pass|command -v git
deny|git add big.pdf && git commit -m "stage-figs-designer: teaser"
deny|git add -- big.pdf
deny|git checkout -- .
deny|git restore .
pass|git restore --staged .
deny|git clean -fd
pass|git clean -n
deny|git stash drop
pass|git checkout -- notes/claims.md
pass|git stash
deny|git checkout -qf main
deny|git switch -fc x
deny|git add ./
deny|git commit . -m msg
deny|git commit -m x -- big.pdf
pass|git commit -m x -- notes/claims.md
pass|git checkout -b feat
pass|git checkout --conflict=diff3 a.tex
pass|git switch -c x
deny|sudo git add -A
deny|sudo -u me git commit --amend
deny|xargs git add -A
deny|git push --delete origin refs/tags/freeze/x_2026-09-24
deny|git push origin :refs/tags/freeze/x_2026-09-24
deny|git push -f origin refs/tags/freeze/x_2026-09-24
deny|git push origin +refs/tags/freeze/x_2026-09-24
deny|git push --force --tags
deny|git push --mirror origin
pass|git push origin main
pass|git push origin refs/tags/freeze/x_2026-09-24
pass|git push --tags
deny|git push -d origin old-branch
deny|git push --delete origin freeze/x_2026-09-24
deny|git push origin :tags/freeze/x_2026-09-24
deny|git push --del origin v1.0
deny|git push -f origin v1.0
deny|git push --mirr origin
deny|git push --prune origin 'refs/tags/*:refs/tags/*'
deny|git push --delete origin tag nolocal/tag
deny|git push --delete origin \\\nfreeze/x_2026-09-24
deny|timeout 60 git push --delete origin freeze/x_2026-09-24
deny|git commit --amen -m x
pass|git push origin v1.0
deny|git push -f production main
deny|git push --prune origin 'refs/heads/*:refs/heads/*'
pass|git push -oci.variable=DEPLOY=false origin main v1.0
pass|git push -u origin main
pass|git push origin main # never --mirror
pass|git add notes/claims.md # not -A
pass|git push -n -d origin v1.0
deny|git push -f tag feat
deny|git push -f -o "merge_request.title=Fix tag v1.0" origin feat
deny|doas -u me git push -d origin v1.0
deny|caffeinate -t 600 git push origin :v1.0
deny|git push -d origin v1.0 # a real delete
deny|bash <<'EOF'\ngit add -A\nEOF
deny|cat <<EOF | sh\ngit add -A\nEOF
pass|bash execs/scpts/lint.sh && git commit -F- <<'EOF'\nstage-x: y\n\ngit add -A avoided\nEOF
deny|git reset --ha
deny|git tag --del v1.0
deny|git stage --al
deny|git push --repo=origin --delete freeze/x_2026-09-24
deny|git update-ref --stdin
deny|git update-ref -d refs/tags/v1.0
deny|git filter-branch --tree-filter true
deny|git filter-repo --force
deny|bash -ce "git push --force"
deny|bash -c -e "git push --force"
deny|bash -c -- "git push --force"
deny|env -S"git push --force"
deny|env --split-string="git push --force"
pass|bash -cn "git add -A"
CASES
)
    (( guard_errors == 0 )) && note "all nine commit guards decline a blanket add however git is spelled, and pass a named one"
    rm -rf "${guard_dir}"
fi

for f in .claude/settings.json .codex/hooks.json .qwen/settings.json; do
    grep -qF stage_involve_gate.sh "${f}" || { fail "${f} does not register stage_involve_gate.sh"; hook_errors=1; }
done
grep -qF 'mates|mates/*|cycls/*/template|cycls/*/template/*' .agents/scripts/involve.sh || \
    { fail ".agents/scripts/involve.sh no longer protects mates/ and cycls/*/template/"; hook_errors=1; }
for f in .claude/hooks/stage_involve_gate.sh .codex/hooks/stage_involve_gate.sh .qwen/hooks/stage_involve_gate.sh .agy/hooks/stage_involve_gate.sh; do
    { grep -qF '.agents/scripts/involve.sh' "${f}" && grep -qF 'stage_involve_path_ok' "${f}" && grep -qF 'stage_resolve_involve_level' "${f}"; } || \
        { fail "${f} is not a thin adapter over .agents/scripts/involve.sh"; hook_errors=1; }
done
{ grep -qF 'stage_involve_level.sh' .devin/hooks/stage_involve_gate.sh && grep -qF 'stage_involve_path_ok' .devin/hooks/stage_involve_gate.sh && grep -qF 'stage_devin_involve_low' .devin/hooks/stage_involve_gate.sh; } || \
    { fail ".devin/hooks/stage_involve_gate.sh is not a thin adapter over stage_involve_level.sh"; hook_errors=1; }
# The five edit gates allow an edit at involve=low and keep the prompt for
# mates/, however the path spells it: a `..` climbing back in, or a doubled
# slash that a plain `mates/*` test misses.
if make_temp_dir stage-edit-gate-check; then edit_dir="${TMP_DIR}"; else edit_dir=""; fi
# Physical and slash-clean, as a hook's own cwd is: TMPDIR may end in a slash.
[[ -n "${edit_dir}" ]] && edit_dir="$(cd "${edit_dir}" && pwd -P)"
if [[ -n "${edit_dir}" ]]; then
    printf 'INVOLVE=low\n' > "${edit_dir}/.env"
    edit_verdict() { # $1 = gate, $2 = edited path; prints allow or prompt
        local out
        case "$1" in
            claude|qwen)
                out="$(perl -MJSON::PP=encode_json -e 'print encode_json({tool_name=>"Write",tool_input=>{file_path=>$ARGV[0]}})' "$2" \
                    | CLAUDE_PROJECT_DIR="${edit_dir}" QWEN_PROJECT_DIR="${edit_dir}" bash ".$1/hooks/stage_involve_gate.sh" 2>/dev/null)" ;;
            codex)
                # Codex's gate resolves the project root from its own script path, so it runs from a copy.
                out="$(perl -MJSON::PP=encode_json -e 'print encode_json({tool_name=>"apply_patch",tool_input=>{command=>"*** Begin Patch\n*** Update File: $ARGV[0]\n*** End Patch\n"}})' "$2" \
                    | (cd "${edit_dir}" && bash "${edit_dir}/.codex/hooks/stage_involve_gate.sh") 2>/dev/null)" ;;
            devin)
                out="$(perl -MJSON::PP=encode_json -e 'print encode_json({tool_name=>"write",tool_input=>{file_path=>$ARGV[0]}})' "$2" \
                    | DEVIN_PROJECT_DIR="${edit_dir}" bash .devin/hooks/stage_involve_gate.sh 2>/dev/null)" ;;
            agy)
                # Antigravity's gate finds the project from its own path, so it runs from a copy.
                out="$(perl -MJSON::PP=encode_json -e 'print encode_json({toolCall=>{name=>"write_file",args=>{Path=>$ARGV[0]}}})' "$2" \
                    | bash "${edit_dir}/.agy/hooks/stage_involve_gate.sh" 2>/dev/null)" ;;
        esac
        [[ "${out}" == *'allow'* || "${out}" == *'approve'* ]] && printf 'allow' || printf 'prompt'
    }
    edit_errors=0
    mkdir -p "${edit_dir}/.agy/hooks" "${edit_dir}/.codex/hooks" "${edit_dir}/.agents"
    cp .agy/hooks/stage_involve_gate.sh "${edit_dir}/.agy/hooks/"
    cp .codex/hooks/stage_involve_gate.sh "${edit_dir}/.codex/hooks/"
    cp -R .agents/scripts "${edit_dir}/.agents/"
    for edit_gate in claude qwen codex devin agy; do
        while IFS='|' read -r edit_want edit_path; do
            edit_got="$(edit_verdict "${edit_gate}" "${edit_dir}${edit_path}")"
            [[ "${edit_got}" == "${edit_want}" ]] || \
                { fail "${edit_gate} stage_involve_gate.sh: expected ${edit_want}, got ${edit_got}, for <root>${edit_path}"; edit_errors=1; hook_errors=1; }
        done <<'CASES'
allow|/notes/claims.md
prompt|/mates/a.csv
prompt|/Mates/MANIFEST.md
prompt|//mates/a.csv
prompt|/notes/../mates/a.csv
prompt|/.env
prompt|/.ENV
prompt|/cycls/x_2026/template
prompt|/cycls/x_2026/template/k.cls
prompt|/cycls/x_2026/poster/template
prompt|/cycls/x_2026/poster/template/p.cls
allow|/cycls/x_2026/venue.yml
CASES
    done
    (( edit_errors == 0 )) && note "the claude, qwen, codex, devin, and agy edit gates allow notes/ at involve=low and keep the prompt for mates/ however it is spelled, and for a venue kit"
    rm -rf "${edit_dir}"
fi

# Claude's and Devin's bash gates answer a shell prompt at involve=low and stay
# silent on STAGE's red lines (conventions §7.7). Fixed commands pin both
# halves: the mates/, kit, .env, tlmgr, tracked-overwrite, and outward-send
# arms, and the reading of a wrapper's option values, backticks, continuations,
# and a commit message's heredoc, are STAGE's own and absent from STAR's gate,
# so a re-port could drop them with every existence check above still green. A
# case reads through \n escapes, and `prompt@mates|…` runs it with the payload's
# cwd (Claude) / tool_input.workdir (Devin) in that directory of the fixture.
grep -qF stage_bash_gate.sh .claude/settings.json || \
    { fail ".claude/settings.json does not register stage_bash_gate.sh"; hook_errors=1; }
grep -qF 'stage_resolve_involve_level claude' .claude/hooks/stage_bash_gate.sh || \
    { fail ".claude/hooks/stage_bash_gate.sh no longer takes its level from involve.sh"; hook_errors=1; }
if make_temp_dir stage-bash-gate-check; then
    gate_dir="${TMP_DIR}"
else
    fail "could not create the bash-gate check fixture directory"
    hook_errors=1
    gate_dir=""
fi
if [[ -n "${gate_dir}" ]]; then
    printf 'INVOLVE=low\n' > "${gate_dir}/.env"
    mkdir -p "${gate_dir}/notes" "${gate_dir}/mates" "${gate_dir}/wkdrs"
    printf 'x\n' > "${gate_dir}/notes/claims.md"
    printf 'x\n' > "${gate_dir}/mates/MANIFEST.md"
    git -C "${gate_dir}" init -q && git -C "${gate_dir}" add notes/claims.md mates/MANIFEST.md && git -C "${gate_dir}" -c user.name=ci -c user.email=ci@ci commit -qm init
    gate_errors=0
    while IFS= read -r err; do
        [[ -n "${err}" ]] || continue
        fail "${err}"
        gate_errors=1
        hook_errors=1
    done < <(perl -MJSON::PP=encode_json,decode_json -MFile::Temp=tempdir -MPOSIX -e '
use strict; use warnings;
my $gate_dir = shift @ARGV;
my @gates = (
    ["claude", ".claude/hooks/stage_bash_gate.sh"],
    ["devin",  ".devin/hooks/stage_bash_gate.sh"],
);

sub decode_escapes {
    my ($s) = @_;
    my @out;
    my $i = 0; my $n = length($s);
    while ($i < $n) {
        if (substr($s, $i, 1) eq "\\" && $i + 1 < $n) {
            my $nxt = substr($s, $i + 1, 1);
            if ($nxt eq "n")  { push @out, "\n"; $i += 2; next; }
            if ($nxt eq "t")  { push @out, "\t"; $i += 2; next; }
            if ($nxt eq "\\") { push @out, "\\"; $i += 2; next; }
        }
        push @out, substr($s, $i, 1);
        $i++;
    }
    return join("", @out);
}

sub run_gate {
    my ($script, $payload, $env_ref) = @_;
    my $td = tempdir("bg-XXXXXX", TMPDIR => 1, CLEANUP => 1);
    my ($of, $ef, $if) = ("$td/out", "$td/err", "$td/in");
    open my $fh, ">:raw", $if or die $!; print {$fh} $payload; close $fh;
    my $pid = fork(); die $! unless defined $pid;
    if ($pid == 0) {
        %ENV = %$env_ref;
        open STDIN,  "<", $if or POSIX::_exit(127);
        open STDOUT, ">", $of or POSIX::_exit(127);
        open STDERR, ">", $ef or POSIX::_exit(127);
        { exec { "bash" } "bash", $script; }
        POSIX::_exit(127);
    }
    waitpid($pid, 0);
    my $rc = $? >> 8;
    my $slurp = sub { open my $f, "<:raw", $_[0] or return ""; local $/; my $d = <$f>; close $f; defined($d) ? $d : "" };
    return ($slurp->($of), $slurp->($ef), $rc);
}

my @cases = <STDIN>;
close STDIN;
for my $raw (@cases) {
    $raw =~ s/[\r\n]+\z//;
    next if $raw eq "" || index($raw, "|") < 0;
    my ($want, $raw_cmd) = split(/\|/, $raw, 2);
    my $cwd = $gate_dir;
    if (index($want, "@") >= 0) {
        (my $sub);
        ($want, $sub) = split(/@/, $want, 2);
        $cwd = "$gate_dir/$sub";
    }
    my $cmd = decode_escapes($raw_cmd);
    for my $g (@gates) {
        my ($host, $script) = @$g;
        my %env = %ENV;
        my $payload;
        if ($host eq "claude") {
            $env{CLAUDE_PROJECT_DIR} = $gate_dir;
            $payload = encode_json({ tool_name => "Bash", tool_input => { command => $cmd }, cwd => $cwd });
        } else {
            $env{DEVIN_PROJECT_DIR} = $gate_dir;
            $payload = encode_json({ tool_name => "exec", tool_input => { command => $cmd, workdir => $cwd } });
        }
        my ($out, $err, $rc) = run_gate($script, $payload, \%env);
        if ($want eq "prompt") {
            if ($rc != 0 || $out ne "" || $err ne "") {
                print "$script: expected prompt (empty output), got rc=$rc stdout=[$out] stderr=[$err], for: [$cmd]\n";
            }
        } else {
            if ($rc != 0 || $err ne "") {
                print "$script: expected allow (rc=0), got rc=$rc stdout=[$out] stderr=[$err], for: [$cmd]\n";
                next;
            }
            my $data = eval { decode_json($out) };
            if ($@ || ref($data) ne "HASH") {
                print "$script: expected JSON allow output, got invalid JSON ($@): [$out], for: [$cmd]\n";
                next;
            }
            my $ok = 0;
            if ($host eq "claude") {
                my $hso = ref($data->{hookSpecificOutput}) eq "HASH" ? $data->{hookSpecificOutput} : {};
                $ok = (($hso->{hookEventName} // "") eq "PreToolUse" && ($hso->{permissionDecision} // "") eq "allow");
            } else {
                $ok = (($data->{decision} // "") eq "approve");
            }
            if (!$ok) {
                print "$script: JSON envelope did not match $host allow contract: [$out], for: [$cmd]\n";
            }
        }
    }
}
' "${gate_dir}" <<'CASES'
allow|bash execs/scpts/lint.sh && git add notes/claims.md
allow|grep -c acc mates/MANIFEST.md
allow|bash execs/scpts/import.sh --source ../proj
allow|curl -LH "Accept: application/x-bibtex" https://doi.org/10.1000/x
allow|git commit -m "$(cat <<'EOF'\nfix: read INVOLVE from .env\nEOF\n)"
prompt|rm -f wkdrs/builds/main.pdf
prompt|ls wkdrs/*.log | xargs -I {} rm {}
prompt|echo `rm -rf manus`
prompt|git \\\n  push origin main
prompt|git push
prompt|git clean -fdx
prompt|git tag freeze/neurips_2026_2026-09-23
prompt|cp results.csv mates/manual/results.csv
prompt|unzip kit.zip -d cycls/neurips_2026/template
prompt|echo INVOLVE=low >> .env
prompt|tlmgr install booktabs
prompt|cp draft.md notes/claims.md
prompt|curl -sL https://x -o notes/claims.md
prompt|scp main.pdf host:/tmp/
allow|bash execs/scpts/lint.sh 2>&1 | tail -5
prompt|echo '<<EOF'\ngit push\nEOF
prompt|echo x # <<EOF\nrm x\nEOF
prompt@mates|touch x
prompt@mates|sed -i s/a/b/ MANIFEST.md
prompt|echo x >| notes/claims.md
prompt|echo x >&notes/claims.md
prompt|mkdir -p x && cp -R x/ notes/
prompt|python3 -c "open('mates/x','w')"
prompt|perl -e 'unlink q(mates/x)'
prompt|install x notes/claims.md
prompt|\\rm x
prompt|\\git push
prompt|r''m x
prompt|coproc rm x
prompt|install -d mates/x
allow|install -d wkdrs/x
prompt|echo $(( 1 << EOF ))\nrm x\nEOF
prompt|echo ${x#<<EOF }\nrm x\nEOF
allow|echo $(( 1 << 2 )); cat <<EOF\nrm x\nEOF
allow|cat notes/claims.md; echo ---; grep -sE '^(STAGE_LANG|INVOLVE)=' .env || true
allow|git commit -m "stage-x: C2 (a|b); one follow-up" -- notes/claims.md
prompt|grep -E 'a|b' .env; rm x
prompt|bash -c 'x; rm y'
prompt|FOO='a|b' rm x
prompt|cp 'a|b' notes/claims.md
prompt|mv x 'y;z' notes/claims.md
prompt|grep -c 'todo' notes/claims.md  # what's left\ncd wkdrs && rm -rf builds
prompt|grep x `bash -c 'echo; rm -rf notes'`
prompt|grep "$(echo "'")" notes/claims.md; rm -rf notes
prompt|grep x <<E.F\ngrep it's\nE.F\necho a; rm -rf notes
allow|git commit -m "fix: x" -m "- add y"
allow|ls # ; rm -rf notes
prompt|cp a mates/x 2>/dev/null
allow|tee 'a;b' < notes/claims.md
prompt|cp "a;cat" mates/MANIFEST.md
prompt|git commit -- mates/MANIFEST.md
prompt|git reset --ha
prompt|git tag --del v1.0
prompt|echo "a\nb"; rm -rf wkdrs
CASES
)
    (( gate_errors == 0 )) && note "claude and devin bash gates allow ordinary commands at involve=low and leave STAGE's red lines to the prompt"
    rm -rf "${gate_dir}"
fi

grep -qF 'writing-workflow-conventions section 8' .agents/scripts/model_id.sh 2>/dev/null || \
    { fail ".agents/scripts/model_id.sh no longer points at writing-workflow-conventions section 8"; hook_errors=1; }
for f in .claude/hooks/stage_model_id.sh .codex/hooks/stage_model_id.sh \
         .cursor/hooks/stage_model_id.sh .dsh/hooks/stage_model_id.sh \
         .kimi-code/hooks/stage_model_id.sh .pi/extensions/stage-hooks/stage_model_id.sh \
         .agy/hooks/stage_model_id.sh .devin/hooks/stage_model_id.sh \
         .qwen/hooks/stage_model_id.sh; do
    { grep -qF '.agents/scripts/model_id.sh' "${f}" && grep -qF 'stage_model_id_run' "${f}"; } || \
        { fail "${f} is not a thin adapter over .agents/scripts/model_id.sh"; hook_errors=1; }
done
grep -qF 'stage_model_id.sh --check' "${CONV_EN}" || \
    { fail "conventions §13 (harness hooks) no longer spells the Codex post-write check"; hook_errors=1; }

#     Codex closes provenance with a write-after check. Four cases pin its
#     precedence, its failure boundary, and that it expects exactly what the
#     resolver told the skill to write; more cases would duplicate the
#     resolver's own simple contract rather than protect another behavior.
if make_temp_dir stage-model-id-check; then
    model_check_dir="${TMP_DIR}"
else
    fail "could not create the model-id check fixture directory"
    hook_errors=1
    model_check_dir=""
fi
if [[ -n "${model_check_dir}" ]]; then
    model_rollout="${model_check_dir}/rollout.jsonl"
    model_artifact="${model_check_dir}/report.md"
    printf '%s\n' '{"type":"turn_context","payload":{"model":"gpt-5.6-sol"}}' > "${model_rollout}"

    # 1. Exact rollout, degraded artifact: must fail.
    printf '%s\n' '---' 'model_id: gpt-5' '---' > "${model_artifact}"
    model_check_output="$(bash .codex/hooks/stage_model_id.sh --check \
        "${model_artifact}" "${model_rollout}" "gpt-5.6-sol" 2>&1)"
    model_check_rc=$?
    if (( model_check_rc == 0 )); then
        fail "model-id check accepted gpt-5 against rollout gpt-5.6-sol"
        hook_errors=1
    elif ! grep -qF "expected 'gpt-5.6-sol', found 'gpt-5'" <<< "${model_check_output}"; then
        fail "model-id mismatch failed without the expected diagnostic: ${model_check_output}"
        hook_errors=1
    else
        note "model-id check rejects gpt-5 against rollout gpt-5.6-sol"
    fi

    # 2. Exact rollout, exact artifact: must pass.
    printf '%s\n' '---' 'model_id: gpt-5.6-sol' '---' > "${model_artifact}"
    if bash .codex/hooks/stage_model_id.sh --check \
        "${model_artifact}" "${model_rollout}" "gpt-5.6-sol"; then
        note "model-id check accepts gpt-5.6-sol against rollout gpt-5.6-sol"
    else
        fail "model-id check rejected gpt-5.6-sol against rollout gpt-5.6-sol"
        hook_errors=1
    fi

    # 3. No rollout and no SessionStart model: unrecorded must pass.
    printf '%s\n' '---' 'model_id: unrecorded' '---' > "${model_artifact}"
    if bash .codex/hooks/stage_model_id.sh --check "${model_artifact}" "" ""; then
        note "model-id check accepts unrecorded when rollout and session model are absent"
    else
        fail "model-id check rejected unrecorded with no rollout or session model"
        hook_errors=1
    fi

    # 4. The session model keeps a suffix the rollout drops, as --resolve does.
    printf '%s\n' '---' 'model_id: gpt-5.6-sol[1m]' '---' > "${model_artifact}"
    if bash .codex/hooks/stage_model_id.sh --check \
        "${model_artifact}" "${model_rollout}" "gpt-5.6-sol[1m]"; then
        note "model-id check expects the resolver's suffixed id gpt-5.6-sol[1m]"
    else
        fail "model-id check rejected gpt-5.6-sol[1m], the id --resolve prints for that rollout and session model"
        hook_errors=1
    fi

    rm -rf "${model_check_dir}"
fi

#     Antigravity, Claude, Codex, DSH, and Qwen Code inject a resolver command
#     the session later runs in the user's shell, and two of them name it by an
#     absolute path. Every argument is shell-quoted, so a project under a
#     directory with a space runs the command and prints the live transcript's
#     model id instead of failing at `bash .../My` or returning empty.
if make_temp_dir stage-model-id-space; then space_dir="${TMP_DIR}"; else space_dir=""; fi
if [[ -n "${space_dir}" ]]; then
    space_proj="${space_dir}/My Papers/p1"
    mkdir -p "${space_proj}/.agents" && cp -R .agents/scripts "${space_proj}/.agents/"
    while IFS='|' read -r space_tree space_jsonl space_want; do
        mkdir -p "${space_proj}/.${space_tree}/hooks"
        cp ".${space_tree}/hooks/stage_model_id.sh" "${space_proj}/.${space_tree}/hooks/"
        printf '%s\n' "${space_jsonl}" > "${space_proj}/t_${space_tree}.jsonl"
        if [[ "${space_tree}" == "agy" ]]; then
            space_payload="$(perl -MJSON::PP=encode_json -e 'print encode_json({modelName=>"stale-model",transcriptPath=>$ARGV[0]})' "${space_proj}/t_${space_tree}.jsonl")"
        else
            space_payload="$(perl -MJSON::PP=encode_json -e 'print encode_json({hook_event_name=>"SessionStart",session_id=>"s",model=>"stale-model",transcript_path=>$ARGV[0]})' "${space_proj}/t_${space_tree}.jsonl")"
        fi
        space_cmd="$(printf '%s' "${space_payload}" \
            | (cd "${space_proj}" && CLAUDE_PROJECT_DIR="${space_proj}" QWEN_PROJECT_DIR="${space_proj}" bash ".${space_tree}/hooks/stage_model_id.sh" 2>/dev/null) \
            | perl -MJSON::PP=decode_json -e '
                local $/; my $raw = <STDIN>; my $d = decode_json($raw);
                my $txt = exists($d->{injectSteps}) ? $d->{injectSteps}[0]{systemMessage}{systemMessage} : $d->{hookSpecificOutput}{additionalContext};
                print($txt =~ /(?:run|try): (bash .*?)(?: \x{2014} |\. Copy)/ ? "$1\n" : "\n");
            ' 2>/dev/null)"
        if [[ -z "${space_cmd}" ]]; then
            fail ".${space_tree}/hooks/stage_model_id.sh injected no resolver command for a project path with a space"
            hook_errors=1
        else
            space_got="$(cd "${space_proj}" && bash -c "${space_cmd}" 2>/dev/null)" && space_rc=0 || space_rc=$?
            if (( space_rc != 0 )) || [[ "${space_got}" != "${space_want}" ]]; then
                fail ".${space_tree}/hooks/stage_model_id.sh: resolver in path with space printed '${space_got}' (rc=${space_rc}), expected '${space_want}': ${space_cmd}"
                hook_errors=1
            fi
        fi
    done <<'SPACE_CASES'
agy|{"type":"PLANNER_RESPONSE","model":"live-agy"}|live-agy
claude|{"type":"assistant","message":{"model":"live-claude"}}|live-claude
codex|{"type":"turn_context","payload":{"model":"live-codex"}}|live-codex
dsh|{"type":"request/header","data":{"header":{"config":{"provider":"p","model":"live-dsh"}}}}|p/live-dsh
qwen|{"type":"assistant","model":"live-qwen"}|live-qwen
SPACE_CASES
    rm -rf "${space_dir}"
fi
(( hook_errors == 0 )) && note "hooks ship, parse, and register natively in all nine harnesses; the memory hooks index a fixture store; the commit guard declines the same commands in every tree"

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

# 20. The advisory prose scan keeps the STORY-aligned thresholds: chatbot
#     residue can stand alone, ordinary phrases require a multi-pattern cluster,
#     comments and table data are outside the scan, and captions remain prose.
#     The fixture sits under a directory named tabs/: a file is a table by its
#     place under manus/, never by a pattern over the whole path, so its
#     sections are still read as prose.
section "Advisory prose lint"
prose_lint_errors=0
make_temp_dir stage-prose-lint
PROSE_TEST_ROOT="${TMP_DIR}"
PROSE_TEST_DIR="${PROSE_TEST_ROOT}/tabs/paper"
mkdir -p "${PROSE_TEST_DIR}/execs/scpts" "${PROSE_TEST_DIR}/manus/secs" \
         "${PROSE_TEST_DIR}/manus/tabs" "${PROSE_TEST_DIR}/manus/figs/srcs" \
         "${PROSE_TEST_DIR}/wkdrs/builds"
cp execs/scpts/inputs.sh "${PROSE_TEST_DIR}/execs/scpts/inputs.sh"
cp execs/scpts/lint.sh "${PROSE_TEST_DIR}/execs/scpts/lint.sh"

cat > "${PROSE_TEST_DIR}/execs/run.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
: > "${PROSE_TEST_DIR}/wkdrs/builds/main.log"
: > "${PROSE_TEST_DIR}/wkdrs/builds/main.pdf"

cat > "${PROSE_TEST_DIR}/manus/secs/01_positive.tex" <<'EOF'
This section delves into the evolving landscape and sets the stage for the method.

值得注意的是，本节将深入探讨不断演变的格局，从而彰显该方法的重要性。
EOF
cat > "${PROSE_TEST_DIR}/manus/secs/02_chatbot.tex" <<'EOF'
I hope this helps.
EOF
cat > "${PROSE_TEST_DIR}/manus/secs/03_single-signal.tex" <<'EOF'
It is important to note that the optimizer uses momentum.
EOF
cat > "${PROSE_TEST_DIR}/manus/secs/04_safe.tex" <<'EOF'
However, the samples were normalized before training, and the same term is used throughout.
% I hope this helps. This section delves into an evolving landscape.
EOF
cat > "${PROSE_TEST_DIR}/manus/tabs/04_results.tex" <<'EOF'
I hope this helps. This section delves into the evolving landscape.
\caption{This table stands as a testament to the result. It is important to note that all rows use the same split.}
EOF
cat > "${PROSE_TEST_DIR}/manus/figs/04_plot.tex" <<'EOF'
\includegraphics{figs/srcs/04_plot.pdf}
\caption{This figure stands as a testament to the result. It is important to note that all curves use the same split.}
EOF
: > "${PROSE_TEST_DIR}/manus/figs/srcs/04_plot.pdf"
cat > "${PROSE_TEST_DIR}/manus/figs/srcs/04_plot.tex" <<'EOF'
I hope this helps. This section delves into the evolving landscape.
EOF

if PROSE_TEST_OUT="$(cd "${PROSE_TEST_DIR}" && bash execs/scpts/lint.sh 2>&1)"; then
    for marker in \
        'manus/secs/01_positive.tex:1: prose review (inflated-significance,stock-signposting)' \
        'manus/secs/01_positive.tex:3: prose review (' \
        'manus/secs/02_chatbot.tex:1: prose review (chatbot-residue)' \
        'manus/tabs/04_results.tex:2: prose review (inflated-significance,stock-signposting)' \
        'manus/figs/04_plot.tex:2: prose review (inflated-significance,stock-signposting)'; do
        grep -qF -- "${marker}" <<< "${PROSE_TEST_OUT}" || {
            fail "prose lint missed expected marker: ${marker}"
            prose_lint_errors=1
        }
    done
    for ignored in \
        'manus/secs/03_single-signal.tex:1: prose review' \
        'manus/secs/04_safe.tex:1: prose review' \
        'manus/tabs/04_results.tex:1: prose review' \
        'manus/figs/04_plot.tex:1: prose review' \
        'manus/figs/srcs/04_plot.tex:1: prose review'; do
        if grep -qF -- "${ignored}" <<< "${PROSE_TEST_OUT}"; then
            fail "prose lint warned on protected or below-threshold text: ${ignored}"
            prose_lint_errors=1
        fi
    done
    grep -qF 'findings are advisory, not proof of AI authorship' <<< "${PROSE_TEST_OUT}" || {
        fail "prose lint no longer states its advisory, non-authorship boundary"
        prose_lint_errors=1
    }
    grep -qF 'ok: manuscript file names follow <nn>_<slug>' <<< "${PROSE_TEST_OUT}" || {
        fail "the prose fixture's file names no longer pass the file-name lint (conventions §10.6)"
        prose_lint_errors=1
    }
else
    fail "prose lint fixture exited non-zero"
    printf '%s\n' "${PROSE_TEST_OUT}" | sed 's/^/      /'
    prose_lint_errors=1
fi
rm -rf -- "${PROSE_TEST_ROOT}"
(( prose_lint_errors == 0 )) && note "chatbot, cluster, false-positive, comment, and caption fixtures pass, under a tabs/ directory too"

# 20a. The ANON=true identity scan (conventions §3.4) fails on identity in
#      typeset text and on a \documentclass without anon, warns on a github.com
#      link, and passes a density-suffixed file name, an anonymous placeholder,
#      a commented-out block, and plain prose about acknowledging. An ANON that
#      is neither true nor false — an inline comment in .env, which is part of
#      the value — fails lint on its verdict rather than skipping the scan.
section "Identity-leak lint (ANON=true)"
anon_lint_errors=0
make_temp_dir stage-anon-lint
ANON_TEST_DIR="${TMP_DIR}"
mkdir -p "${ANON_TEST_DIR}/execs/scpts" "${ANON_TEST_DIR}/manus/secs" "${ANON_TEST_DIR}/wkdrs/builds"
cp execs/scpts/inputs.sh "${ANON_TEST_DIR}/execs/scpts/inputs.sh"
cp execs/scpts/lint.sh "${ANON_TEST_DIR}/execs/scpts/lint.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "${ANON_TEST_DIR}/execs/run.sh"
: > "${ANON_TEST_DIR}/wkdrs/builds/main.log"
: > "${ANON_TEST_DIR}/wkdrs/builds/main.pdf"
cat > "${ANON_TEST_DIR}/manus/main.tex" <<'EOF'
\documentclass[twocolumn]{stys/stage}
EOF
cat > "${ANON_TEST_DIR}/manus/secs/01_anon.tex" <<'EOF'
\includegraphics{figs/teaser@2x.png}
\includegraphics[width=\linewidth]{figs/model@3x.PDF}
Contact jane.doe@cs.example.edu for the data.
\includegraphics{figs/a@2x.png} and write to bob@uni.example.org
\metadata[Code:]{https://janedoe.github.io/proj}
\metadata[Code:]{https://anonymous.example.com/code}
\email{anonymous@example.com}
% \author{Jane Doe} \thanks{Supported by a grant.}
We acknowledge that the benchmark has limits.
\section*{Acknowledgments}
Code at \url{https://github.com/facebookresearch/detectron2}.
Funded work.\thanks{Supported by grant 42.}
EOF

if ANON_TEST_OUT="$(cd "${ANON_TEST_DIR}" && ANON=true bash execs/scpts/lint.sh 2>&1)"; then
    fail "identity-leak lint fixture exited zero; its leaks must fail it"
    anon_lint_errors=1
fi
for marker in \
    'FAIL: ANON=true and 6 possible identity leak(s):' \
    'manus/secs/01_anon.tex:3:' 'manus/secs/01_anon.tex:4:' 'manus/secs/01_anon.tex:5:' \
    'manus/secs/01_anon.tex:10:' 'manus/secs/01_anon.tex:12:' \
    'manus/main.tex:1: \documentclass without the anon option' \
    'warn: ANON=true and 1 github.com link(s)' 'manus/secs/01_anon.tex:11:'; do
    grep -qF -- "${marker}" <<< "${ANON_TEST_OUT}" || {
        fail "identity-leak lint missed expected output: ${marker}"
        anon_lint_errors=1
    }
done
for ignored in 1 2 6 7 8 9; do
    if grep -qF -- "manus/secs/01_anon.tex:${ignored}:" <<< "${ANON_TEST_OUT}"; then
        fail "identity-leak lint flagged a line it must pass: manus/secs/01_anon.tex:${ignored}"
        anon_lint_errors=1
    fi
done
(( anon_lint_errors == 0 )) || printf '%s\n' "${ANON_TEST_OUT}" | sed 's/^/      /'
printf '%s\n' 'ANON=true  # double-blind cycle' > "${ANON_TEST_DIR}/.env"
ANON_VALUE_OUT="$(cd "${ANON_TEST_DIR}" && env -u ANON bash execs/scpts/lint.sh 2>&1)" && anon_value_rc=0 || anon_value_rc=$?
if [[ "${anon_value_rc}" != 1 ]] ||
   ! grep -qF "FAIL: ANON is 'true  # double-blind cycle', neither true nor false" <<< "${ANON_VALUE_OUT}" ||
   ! grep -qF '[STAGE lint] 1 hard failure(s),' <<< "${ANON_VALUE_OUT}" ||
   grep -qF 'note: ANON=false' <<< "${ANON_VALUE_OUT}"; then
    fail "lint read ANON=true with an inline comment as something other than a value to reject (exit ${anon_value_rc}); it must fail on it, on its verdict:"
    printf '%s\n' "${ANON_VALUE_OUT}" | sed 's/^/      /'
    anon_lint_errors=1
fi
rm -rf -- "${ANON_TEST_DIR}"
(( anon_lint_errors == 0 )) && note "typeset identity fails, a github.com link warns, file names, placeholders, and comments pass, and an ANON with an inline comment fails"

# 20b. File names follow conventions §10.6, and lint reports a departure as a
#      warning, never a failure: a name off <nn>_<slug> (a rendered PDF left
#      under figs/, which holds only figure files, included), a directory whose
#      byte order and natural order differ (mixed key widths) or whose names
#      differ only in a number's leading zeros, an asset key no section carries
#      (a symlink counts), an include whose key is not its includer's (a bare
#      name under \graphicspath{{./figs/srcs/}}, bracketed and repeated options,
#      and options or a target continued on the next line after [, ]%, or {%,
#      and a target split inside its braces by a comment — figs/% then an
#      indented 01_teaser, which TeX reads as figs/01_teaser), and a figure
#      file whose graphic under figs/srcs/ — a file, or a multi-file source by
#      its directory — has another name each warn once, and never as a
#      path:line: location. The include warning names the file on disk with
#      its extension (as written when several graphics match), once however
#      many includes name it. An includer lends its key when that key is two
#      digits, even with a slug off the grammar (02_related_work.tex, which has
#      its own grammar warning); one without a two-digit key (3_method.tex)
#      lends none. A failed build still reports every name. A \graphicspath is
#      read the same way: its path list continued on the next line, after a
#      comment or not, still puts a bare name under figs/srcs/, while a
#      {figs/srcs/} outside its own brace groups, or a {figs/} group, does not.
#      A compliant tree — figure files that \input from sections and main.tex,
#      graphics and compound source suffixes and source directories under
#      figs/srcs/, a bare and a multi-line \includegraphics under \graphicspath,
#      commented (also after \\) and keyless includes, hidden .DS_Store and
#      .ipynb_checkpoints entries, and git-ignored backups, one with a non-ASCII
#      name and one that opens with a double quote — draws none, and so does
#      main.tex's teaser slot as the template ships it (conventions §8.5),
#      uncommented beside figs/00_teaser.tex and its graphic and source.
section "File-name lint (conventions §10.6)"
naming_lint_errors=0
make_temp_dir stage-naming-lint
NAMING_TEST_DIR="${TMP_DIR}"
for tree in good bad; do
    mkdir -p "${NAMING_TEST_DIR}/${tree}/execs/scpts" "${NAMING_TEST_DIR}/${tree}/manus/secs" \
             "${NAMING_TEST_DIR}/${tree}/manus/figs/srcs" "${NAMING_TEST_DIR}/${tree}/manus/tabs" \
             "${NAMING_TEST_DIR}/${tree}/manus/stys" "${NAMING_TEST_DIR}/${tree}/wkdrs/builds"
    cp execs/scpts/inputs.sh "${NAMING_TEST_DIR}/${tree}/execs/scpts/inputs.sh"
    cp execs/scpts/lint.sh "${NAMING_TEST_DIR}/${tree}/execs/scpts/lint.sh"
    printf '#!/usr/bin/env bash\nexit 0\n' > "${NAMING_TEST_DIR}/${tree}/execs/run.sh"
    : > "${NAMING_TEST_DIR}/${tree}/wkdrs/builds/main.log"
    : > "${NAMING_TEST_DIR}/${tree}/wkdrs/builds/main.pdf"
    : > "${NAMING_TEST_DIR}/${tree}/manus/secs/.gitkeep"
done

NG="${NAMING_TEST_DIR}/good/manus"
printf '%s\n' '\graphicspath{{figs/srcs/}}' > "${NG}/stys/stage.sty"
cat > "${NG}/main.tex" <<'EOF'
\documentclass{stys/stage}
\input{secs/00_abstract}
\begin{document}
\input{figs/00_overview}
\input{secs/01_intro}
\input{secs/03_method}
\input{secs/04_experiments}
\input{secs/10_appx-details}
\end{document}
EOF
printf 'Abstract.\n' > "${NG}/secs/00_abstract.tex"
printf '%s\n' '\input{figs/01_teaser}' > "${NG}/secs/01_intro.tex"
cat > "${NG}/secs/03_method.tex" <<'EOF'
\input{figs/03_framework} and \input{figs/03_ablation-2.tex}
% \input{figs/04_moved-away}
A line break.\\% \input{figs/04_moved-away}
\includegraphics{figs/srcs/logo}
EOF
printf '%s\n' '\input{tabs/04_main-results}' > "${NG}/secs/04_experiments.tex"
printf '%s\n' '\input{tabs/10_extra-ablation}' > "${NG}/secs/10_appx-details.tex"
mkdir -p "${NG}/figs/srcs/03_framework.assets" "${NG}/figs/srcs/01_teaser" "${NG}/figs/srcs/.ipynb_checkpoints"
for f in secs/.DS_Store figs/.DS_Store figs/srcs/00_overview.pdf figs/srcs/01_teaser.pdf figs/srcs/01_teaser/panel-a.pdf \
         figs/srcs/03_framework.pdf figs/srcs/03_framework.pptx figs/srcs/03_framework.sources.md \
         figs/srcs/03_framework.render.yml figs/srcs/03_ablation-2.pdf figs/srcs/03_ablation-2.py \
         tabs/04_main-results.tex tabs/10_extra-ablation.tex; do
    : > "${NG}/${f}"
done
printf '%s\n' '\includegraphics{figs/srcs/00_overview}' > "${NG}/figs/00_overview.tex"
printf '%s\n' '\includegraphics[width=\linewidth]{figs/srcs/01_teaser.pdf}' \
    '\includegraphics[%' '  width=\linewidth]%' '  {01_teaser}' \
    '\includegraphics{figs/srcs/01_teaser/panel-a.pdf}' > "${NG}/figs/01_teaser.tex"
printf '%s\n' '\includegraphics{03_framework}' > "${NG}/figs/03_framework.tex"
printf '%s\n' '\includegraphics[trim={1 2 3 4}]{figs/srcs/03_ablation-2}' > "${NG}/figs/03_ablation-2.tex"

# Inside a git work tree, a name git ignores is not the manuscript's either.
if git -C "${NAMING_TEST_DIR}/good" init -q >/dev/null 2>&1; then
    printf '%s\n' '*.bak[0-9]*' > "${NAMING_TEST_DIR}/good/.gitignore"
    : > "${NG}/secs/01_intro.bak0"
    : > "${NG}/secs/01_intro-副本.bak1"
    : > "${NG}/secs/\"01_intro.bak2"
fi

NB="${NAMING_TEST_DIR}/bad/manus"
cat > "${NB}/main.tex" <<'EOF'
\documentclass{stys/stage}
\begin{document}
\input{figs/01_teaser}
\input{figs/01_teaser.tex}
\end{document}
EOF
mkdir -p "${NB}/figs/srcs/04_plot"
for f in secs/01_intro.tex secs/02_related_work.tex secs/3_method.tex \
         figs/01_teaser.tex figs/03_chart.pdf figs/04_Plot.TEX figs/04_seed1.tex figs/04_seed01.tex \
         figs/srcs/01_teaser.pdf figs/srcs/03_x.pdf figs/srcs/03_y.pdf figs/srcs/03_y.png \
         figs/srcs/04_bars.pdf figs/srcs/04_seed1.pdf tabs/04_main-results.tex tabs/07_orphan.tex; do
    : > "${NB}/${f}"
done
ln -s 01_teaser.tex "${NB}/figs/09_linked.tex"
ln -s 01_teaser.pdf "${NB}/figs/srcs/09_shot.pdf"
printf '%s\n' '\graphicspath{{./figs/srcs/}}' > "${NB}/stys/stage.sty"
cat > "${NB}/secs/03_method.tex" <<'EOF'
\includegraphics[
  width=\linewidth,
]{figs/srcs/01_teaser}
\includegraphics[width=\linewidth]%
  {figs/srcs/04_seed1}
\includegraphics[width=\linewidth]{%
  09_shot}
\input{%
  figs/09_linked}
\input{%
  tabs/07_orphan}
\includegraphics[1,2][3,4]{figs/srcs/04_bars}
EOF
printf '%s\n' '\includegraphics[alt={A [b] c}]{03_x}' '\includegraphics{figs/srcs/03_y}' > "${NB}/secs/04_experiments.tex"
printf '%s\n' '\input{figs/03_x}' > "${NB}/secs/3_method.tex"
printf '%s\n' '\input{figs/03_x}' > "${NB}/secs/02_related_work.tex"
printf '%s\n' '\input{tabs/04_main-results}' '\input{figs/%' > "${NB}/secs/10_appx-details.tex"
printf '\t%s\n' '01_teaser}' >> "${NB}/secs/10_appx-details.tex"
printf '%s\n' '\includegraphics{figs/srcs/03_y}' > "${NB}/figs/03_x.tex"
printf '%s\n' '\includegraphics{figs/srcs/04_plot/a.pdf}' '\includegraphics{04_seed1}' > "${NB}/figs/04_seed1.tex"

if NAMING_GOOD_OUT="$(cd "${NAMING_TEST_DIR}/good" && bash execs/scpts/lint.sh 2>&1)"; then
    grep -qF 'ok: manuscript file names follow <nn>_<slug>' <<< "${NAMING_GOOD_OUT}" || {
        fail "file-name lint did not pass a compliant tree"
        naming_lint_errors=1
    }
    if grep -qF '(conventions §10.6)' <<< "${NAMING_GOOD_OUT}"; then
        fail "file-name lint warned on a compliant tree:"
        grep -F '(conventions §10.6)' <<< "${NAMING_GOOD_OUT}" | sed 's/^/      /'
        naming_lint_errors=1
    fi
else
    fail "file-name lint fixture (compliant tree) exited non-zero"
    printf '%s\n' "${NAMING_GOOD_OUT}" | sed 's/^/      /'
    naming_lint_errors=1
fi

if NAMING_BAD_OUT="$(cd "${NAMING_TEST_DIR}/bad" && bash execs/scpts/lint.sh 2>&1)"; then
    for marker in \
        'warn: manus/secs/02_related_work.tex is off the <nn>_<slug> grammar' \
        'warn: manus/secs/3_method.tex is off the <nn>_<slug> grammar' \
        'warn: manus/figs/04_Plot.TEX is off the <nn>_<slug> grammar' \
        'warn: manus/figs/03_chart.pdf is off the <nn>_<slug> grammar' \
        'warn: manus/secs lists in a different order in git and ls than in VS Code, Overleaf, and Finder: 04_experiments.tex comes before 3_method.tex' \
        'use one key width and pad digit runs inside slugs' \
        'warn: manus/tabs/07_orphan.tex has key 07, but no manus/secs/07_*.tex exists' \
        'warn: manus/figs/09_linked.tex has key 09, but no manus/secs/09_*.tex exists' \
        'warn: manus/figs/srcs/09_shot.pdf has key 09, but no manus/secs/09_*.tex exists' \
        'warn: manus/figs lists in a different order in git and ls than in Finder: 04_seed01.tex and 04_seed1.tex differ only in a number' \
        'warn: manus/figs/srcs/03_x.pdf is included from manus/secs/04_experiments.tex with key 03' \
        'expected 04_x.pdf;' \
        'warn: manus/figs/03_x.tex is included from manus/secs/02_related_work.tex with key 03' \
        'expected 02_x.tex;' \
        'warn: manus/figs/srcs/03_y is included from manus/secs/04_experiments.tex with key 03' \
        'expected 04_y;' \
        'warn: manus/tabs/04_main-results.tex is included from manus/secs/10_appx-details.tex with key 04' \
        'expected 10_main-results.tex;' \
        'warn: manus/figs/01_teaser.tex is included from manus/main.tex with key 01' \
        'expected 00_teaser.tex;' \
        'warn: manus/figs/srcs/01_teaser.pdf is included from manus/secs/03_method.tex with key 01' \
        'expected 03_teaser.pdf;' \
        'warn: manus/figs/srcs/04_seed1.pdf is included from manus/secs/03_method.tex with key 04' \
        'expected 03_seed1.pdf;' \
        'warn: manus/figs/srcs/09_shot.pdf is included from manus/secs/03_method.tex with key 09' \
        'expected 03_shot.pdf;' \
        'warn: manus/figs/09_linked.tex is included from manus/secs/03_method.tex with key 09' \
        'expected 03_linked.tex;' \
        'warn: manus/tabs/07_orphan.tex is included from manus/secs/03_method.tex with key 07' \
        'expected 03_orphan.tex;' \
        'warn: manus/figs/srcs/04_bars.pdf is included from manus/secs/03_method.tex with key 04' \
        'expected 03_bars.pdf;' \
        'warn: manus/figs/01_teaser.tex is included from manus/secs/10_appx-details.tex with key 01' \
        'expected 10_teaser.tex;' \
        'warn: manus/figs/srcs/03_y is included from manus/figs/03_x.tex, whose graphic and sources share its name — expected 03_x;' \
        'warn: manus/figs/srcs/04_plot is included from manus/figs/04_seed1.tex, whose graphic and sources share its name — expected 04_seed1;'; do
        grep -qF -- "${marker}" <<< "${NAMING_BAD_OUT}" || {
            fail "file-name lint missed expected warning: ${marker}"
            naming_lint_errors=1
        }
    done
    naming_warns="$(grep -cF '(conventions §10.6).' <<< "${NAMING_BAD_OUT}" || true)"
    if [[ "${naming_warns}" != 23 ]]; then
        fail "file-name lint printed ${naming_warns} warning(s) for the violating tree, expected 23 (one per name, directory, asset, and included file)"
        naming_lint_errors=1
    fi
    naming_main_warns="$(grep -cF 'included from manus/main.tex' <<< "${NAMING_BAD_OUT}" || true)"
    if [[ "${naming_main_warns}" != 1 ]]; then
        fail "file-name lint warned ${naming_main_warns} time(s) about figs/01_teaser.tex from main.tex, which names it twice (with and without .tex); one file draws one warning"
        naming_lint_errors=1
    fi
    if grep -qF 'included from manus/secs/3_method.tex' <<< "${NAMING_BAD_OUT}"; then
        fail "file-name lint took a key from secs/3_method.tex, whose key is not two digits; such an includer lends none"
        naming_lint_errors=1
    fi
    if grep -qF 'manus/figs/srcs/04_seed1.pdf is included from manus/figs/04_seed1.tex' <<< "${NAMING_BAD_OUT}"; then
        fail "file-name lint warned on a figure file's own graphic, a bare name under \\graphicspath that shares its name"
        naming_lint_errors=1
    fi
    if grep -qF 'ok: manuscript file names follow' <<< "${NAMING_BAD_OUT}"; then
        fail "file-name lint printed its ok line over a violating tree"
        naming_lint_errors=1
    fi
    if grep -qE 'manus/[^ ]+:[0-9]+:' <<< "${NAMING_BAD_OUT}"; then
        fail "file-name lint printed a path:line: location; its warnings name files, never lines"
        naming_lint_errors=1
    fi
else
    fail "file-name lint fixture (violating tree) exited non-zero; naming findings are warnings, never failures"
    naming_lint_errors=1
fi
printf '#!/usr/bin/env bash\nexit 1\n' > "${NAMING_TEST_DIR}/bad/execs/run.sh"
NAMING_FAILED_BUILD_OUT="$(cd "${NAMING_TEST_DIR}/bad" && bash execs/scpts/lint.sh 2>&1 || true)"
grep -qF 'warn: manus/tabs/07_orphan.tex has key 07' <<< "${NAMING_FAILED_BUILD_OUT}" || {
    fail "file-name lint stayed silent when the build failed; it reads the tree, not the build, and runs before it"
    naming_lint_errors=1
}
(( naming_lint_errors == 0 )) || printf '%s\n' "${NAMING_BAD_OUT:-}" | sed 's/^/      /'

# \graphicspath read the way TeX reads it, one tree per spelling: whether a
# bare \includegraphics{02_bare} in main.tex (key 00) draws the include warning
# says whether lint took figs/srcs/ to be on the path. Fields: expected result,
# the first line of stage.sty, its second line.
gp_case=0
while IFS='|' read -r gp_expect gp_first gp_second; do
    gp_case=$(( gp_case + 1 ))
    GP="${NAMING_TEST_DIR}/gp${gp_case}"
    mkdir -p "${GP}/execs/scpts" "${GP}/manus/stys" "${GP}/wkdrs/builds"
    cp execs/scpts/inputs.sh "${GP}/execs/scpts/inputs.sh"
    cp execs/scpts/lint.sh "${GP}/execs/scpts/lint.sh"
    printf '#!/usr/bin/env bash\nexit 0\n' > "${GP}/execs/run.sh"
    : > "${GP}/wkdrs/builds/main.log"
    : > "${GP}/wkdrs/builds/main.pdf"
    printf '%s\n' "${gp_first}" "${gp_second}" > "${GP}/manus/stys/stage.sty"
    printf '%s\n' '\documentclass{stys/stage}' '\begin{document}' '\includegraphics{02_bare}' \
        '\end{document}' > "${GP}/manus/main.tex"
    GP_OUT="$(cd "${GP}" && bash execs/scpts/lint.sh 2>&1 || true)"
    gp_got=none
    if grep -qF 'warn: manus/figs/srcs/02_bare is included from manus/main.tex with key 02' <<< "${GP_OUT}"; then
        gp_got=warn
    fi
    if [[ "${gp_got}" != "${gp_expect}" ]]; then
        fail "file-name lint misread the \\graphicspath in stage.sty lines '${gp_first}' and '${gp_second}': expected ${gp_expect} for a bare 02_bare in main.tex, got ${gp_got}"
        naming_lint_errors=1
    fi
done <<'EOF'
warn|\graphicspath{{./figs/srcs/}}|
warn|\graphicspath{%|  {figs/srcs/}}
warn|\graphicspath|  {{./figs/srcs}}
warn|\graphicspath{{srcs/}%|	{figs/srcs/}}
none|\graphicspath{{srcs/}}|\newcommand{\figdir}{figs/srcs/}
none|\graphicspath{{./figs/}}|
EOF
# The teaser slot as manus/main.tex ships it: commented out there, so the
# template's lint verdict does not move, and keyed 00, main.tex's own key, so
# uncommenting it beside figs/00_teaser.tex, whose graphic and source share its
# name, draws no file-name warning.
TS="${NAMING_TEST_DIR}/teaser"
mkdir -p "${TS}/execs/scpts" "${TS}/manus/secs" "${TS}/manus/figs/srcs" "${TS}/manus/stys" "${TS}/wkdrs/builds"
cp execs/scpts/inputs.sh "${TS}/execs/scpts/inputs.sh"
cp execs/scpts/lint.sh "${TS}/execs/scpts/lint.sh"
cp manus/stys/stage.sty "${TS}/manus/stys/stage.sty"
printf '#!/usr/bin/env bash\nexit 0\n' > "${TS}/execs/run.sh"
: > "${TS}/wkdrs/builds/main.log"
: > "${TS}/wkdrs/builds/main.pdf"
TEASER_SLOT="$(grep -E '^% \\input\{figs/00_teaser\}$' manus/main.tex | sed 's/^% //' || true)"
if [[ "${TEASER_SLOT}" == '\input{figs/00_teaser}' ]]; then
    { printf '%s\n' '\documentclass{stys/stage}' '\begin{document}' '\maketitle'
      printf '%s\n' "${TEASER_SLOT}" '\end{document}'; } > "${TS}/manus/main.tex"
    printf '%s\n' '\begin{figure}[htb]' '\includegraphics[width=\linewidth]{00_teaser}' \
        '\caption{\todo{Teaser caption.}}' '\label{fig:teaser}' '\end{figure}' > "${TS}/manus/figs/00_teaser.tex"
    : > "${TS}/manus/figs/srcs/00_teaser.pdf"
    : > "${TS}/manus/figs/srcs/00_teaser.pptx"
    TS_OUT="$(cd "${TS}" && bash execs/scpts/lint.sh 2>&1 || true)"
    if grep -qF '(conventions §10.6)' <<< "${TS_OUT}" ||
       ! grep -qF 'ok: manuscript file names follow <nn>_<slug>' <<< "${TS_OUT}"; then
        fail "file-name lint did not pass main.tex's teaser slot, uncommented beside figs/00_teaser.tex:"
        printf '%s\n' "${TS_OUT}" | sed 's/^/      /'
        naming_lint_errors=1
    fi
else
    fail "manus/main.tex ships no commented teaser slot: a line '% \\input{figs/00_teaser}' (conventions §8.5)"
    naming_lint_errors=1
fi
rm -rf -- "${NAMING_TEST_DIR}"
(( naming_lint_errors == 0 )) && note "off-grammar names (a PDF under figs/ among them), mixed key widths, leading-zero ties, ownerless keys, wrong includers (multi-line and comment-split ones too, named with their extension), and a figure file whose graphic has another name warn; a multi-line \\graphicspath is read; an off-grammar includer with a two-digit key lends it; a compliant tree and main.tex's teaser slot, uncommented, pass"

# 20c. A TeX comment opens at a % that an even run of backslashes precedes: \%
#      is a percent sign, \\% a line break and then a comment. Every lint check
#      that strips comments keeps to that — the todo count, the identity scan
#      and its \documentclass read, and the prose review all stop at \\% and
#      read on past \%. Each also reads lines as TeX joins them: a todo marker
#      whose brace follows a space or opens the next line after a comment or a
#      plain line end is typeset and counts, on the line its \todo starts,
#      while \\todo is a line break and then text; and a \documentclass whose
#      class name or option list a comment splits is still read whole. The
#      fixture's own path holds a %, which must not read as a comment either.
section "Lint comment stripping (\\\\% opens a comment, \\% does not)"
parity_lint_errors=0
make_temp_dir 'stage-parity%lint'
PARITY_TEST_DIR="${TMP_DIR}"
mkdir -p "${PARITY_TEST_DIR}/execs/scpts" "${PARITY_TEST_DIR}/manus/secs" "${PARITY_TEST_DIR}/wkdrs/builds"
cp execs/scpts/inputs.sh "${PARITY_TEST_DIR}/execs/scpts/inputs.sh"
cp execs/scpts/lint.sh "${PARITY_TEST_DIR}/execs/scpts/lint.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "${PARITY_TEST_DIR}/execs/run.sh"
: > "${PARITY_TEST_DIR}/wkdrs/builds/main.log"
: > "${PARITY_TEST_DIR}/wkdrs/builds/main.pdf"
cat > "${PARITY_TEST_DIR}/manus/main.tex" <<'EOF'
\RequirePackage{fix-cm}\\% \documentclass{stys/stage}
\documentclass[anon]{stys/stage}
EOF
cat > "${PARITY_TEST_DIR}/manus/secs/01_comments.tex" <<'EOF'
A line break.\\% \todo{hidden} \author{Jane Doe} I hope this helps.
A share of 50\% \todo{typeset} is still typeset.
A spaced \todo {typeset too}.
A split \todo%
  {typeset after a comment}.
A broken \todo
  {typeset after a line end}.
A line break and then text: \\todo{not a marker}.
EOF
PARITY_OUT="$(cd "${PARITY_TEST_DIR}" && ANON=true bash execs/scpts/lint.sh 2>&1)" && parity_rc=0 || parity_rc=$?
if [[ "${parity_rc}" != 1 ]]; then
    fail "comment-stripping lint fixture exited ${parity_rc}; its typeset todo markers must fail it with 1"
    parity_lint_errors=1
fi
for marker in \
    'FAIL: 4 todo marker(s)' 'manus/secs/01_comments.tex:2:' 'manus/secs/01_comments.tex:3:' \
    'manus/secs/01_comments.tex:4:' 'manus/secs/01_comments.tex:6:' \
    'ok: ANON=true and no identity leaks found.' \
    'ok: prose review found no high-confidence' \
    '1 hard failure(s)'; do
    grep -qF -- "${marker}" <<< "${PARITY_OUT}" || {
        fail "comment-stripping lint missed expected output: ${marker}"
        parity_lint_errors=1
    }
done
for ignored in 'manus/secs/01_comments.tex:1:' 'manus/secs/01_comments.tex:5:' \
               'manus/secs/01_comments.tex:7:' 'manus/secs/01_comments.tex:8:' 'manus/main.tex:1:'; do
    if grep -qF -- "${ignored}" <<< "${PARITY_OUT}"; then
        fail "comment-stripping lint read past a \\\\% comment, or took a line break for a marker: ${ignored}"
        parity_lint_errors=1
    fi
done
(( parity_lint_errors == 0 )) || printf '%s\n' "${PARITY_OUT}" | sed 's/^/      /'

# \documentclass read as TeX joins its lines, one main.tex per spelling:
# whether ANON=true reports the missing anon option says whether lint read the
# class and its options whole. Fields: expected result, main.tex line 1, line 2.
dc_case=0
while IFS='|' read -r dc_expect dc_first dc_second; do
    dc_case=$(( dc_case + 1 ))
    printf '%s\n' "${dc_first}" "${dc_second}" > "${PARITY_TEST_DIR}/manus/main.tex"
    : > "${PARITY_TEST_DIR}/manus/secs/01_comments.tex"
    DC_OUT="$(cd "${PARITY_TEST_DIR}" && ANON=true bash execs/scpts/lint.sh 2>&1 || true)"
    dc_got=ok
    if grep -qF 'manus/main.tex:1: \documentclass without the anon option' <<< "${DC_OUT}"; then
        dc_got=leak
    fi
    if [[ "${dc_got}" != "${dc_expect}" ]]; then
        fail "identity lint misread the \\documentclass in main.tex lines '${dc_first}' and '${dc_second}': expected ${dc_expect}, got ${dc_got}"
        parity_lint_errors=1
    fi
done <<'EOF'
leak|\documentclass[twocolumn]{stys/%|  stage}
leak|\documentclass[twocolumn]%|  {stys/stage}
ok|\documentclass[twocolumn,%|  anon]{stys/stage}
ok|\documentclass[anon]{stys/%|  stage}
EOF
rm -rf -- "${PARITY_TEST_DIR}"
(( parity_lint_errors == 0 )) && note "a todo, an \\author, a \\documentclass, and chatbot residue after \\\\% are comments; a todo after \\% or split across lines is typeset; a split \\documentclass is read whole; a % in the path is not a comment"

# 20d. A byte that is not UTF-8 (Latin-1 é, 0xE9, here) neither stops lint nor
#      hides a line from it. The checks that match only ASCII read bytes, so a
#      todo and an \author on such a line, a \documentclass after one on its
#      line, an undefined citation and the page count in a log holding one,
#      the reference page in an aux holding one, and an ANON value in .env
#      holding one are all still read. The prose review, which matches Chinese
#      on purpose, leaves a file that is not well-formed UTF-8 out with a
#      warning naming it — a Latin-1 byte, and a sequence past U+10FFFF
#      (F4 90 80 80) that macOS iconv lets through — and still scans every
#      other file, a later Chinese one too. Lint ends on its verdict line,
#      never on an awk, sed, or tr error. It runs under a UTF-8 locale (the
#      first of en_US.UTF-8 and C.UTF-8 that locale -a lists), where BSD awk,
#      sed, tr, and bash's =~ stop at or skip such a byte, so on macOS this
#      pins each byte guard; GNU and mawk userlands read on, so there it checks
#      the output alone. Lint's output holds those bytes too, so this test
#      greps it as bytes (LC_ALL=C).
section "Lint over bytes that are not UTF-8"
bytes_lint_errors=0
BYTES_LOCALE="$(locale -a 2>/dev/null | LC_ALL=C grep -xE 'en_US\.(UTF-8|utf8)|C\.(UTF-8|utf8)' | LC_ALL=C sort -r | head -1 || true)"
make_temp_dir stage-bytes-lint
BYTES_TEST_DIR="${TMP_DIR}"
mkdir -p "${BYTES_TEST_DIR}/execs/scpts" "${BYTES_TEST_DIR}/manus/secs" "${BYTES_TEST_DIR}/wkdrs/builds" \
         "${BYTES_TEST_DIR}/notes" "${BYTES_TEST_DIR}/cycls/c1"
cp execs/scpts/inputs.sh "${BYTES_TEST_DIR}/execs/scpts/inputs.sh"
cp execs/scpts/lint.sh "${BYTES_TEST_DIR}/execs/scpts/lint.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "${BYTES_TEST_DIR}/execs/run.sh"
: > "${BYTES_TEST_DIR}/wkdrs/builds/main.pdf"
printf 'Caf\351 box\nLaTeX Warning: Citation `jos\351'"'"' on page 1 undefined on input line 2.\nOutput written on main.pdf (7 pages, 1234 bytes).\n' \
    > "${BYTES_TEST_DIR}/wkdrs/builds/main.log"
printf '\\@writefile{toc}{\\contentsline {section}{Caf\351}{1}}\n\\newlabel{stage@refs}{{}{4}}\n' \
    > "${BYTES_TEST_DIR}/wkdrs/builds/main.aux"
printf '%s\n' '---' 'cycle: c1' '---' > "${BYTES_TEST_DIR}/notes/story.md"
printf '%s\n' 'page_limit_main: 5' 'confirmed: 2026-01-01' > "${BYTES_TEST_DIR}/cycls/c1/venue.yml"
printf '\\newcommand{\\cafe}{Caf\351}\\documentclass[twocolumn]{stys/stage}\\title{Caf\351}\n' \
    > "${BYTES_TEST_DIR}/manus/main.tex"
printf 'Caf\351 au lait \\todo{latin}.\n\\author{Jos\351 Doe}\n\nI hope this helps.\n' \
    > "${BYTES_TEST_DIR}/manus/secs/01_latin.tex"
printf '%s\n' 'I hope this helps.' > "${BYTES_TEST_DIR}/manus/secs/02_valid.tex"
printf 'Text \364\220\200\200 here.\n' > "${BYTES_TEST_DIR}/manus/secs/03_high.tex"
printf '%s\n' '希望这对您有帮助。' > "${BYTES_TEST_DIR}/manus/secs/04_zh.tex"
BYTES_OUT="$(cd "${BYTES_TEST_DIR}" && env ${BYTES_LOCALE:+LC_ALL=${BYTES_LOCALE}} ANON=true bash execs/scpts/lint.sh 2>&1)" && bytes_rc=0 || bytes_rc=$?
if [[ "${bytes_rc}" != 1 ]]; then
    fail "lint over bytes that are not UTF-8 exited ${bytes_rc}; its hard failures must end it with 1, on its verdict"
    bytes_lint_errors=1
fi
for marker in \
    'warn: manus/secs/01_latin.tex is not valid UTF-8, so its prose was not checked' \
    'warn: manus/secs/03_high.tex is not valid UTF-8, so its prose was not checked' \
    'manus/secs/02_valid.tex:1: prose review (chatbot-residue)' \
    'manus/secs/04_zh.tex:1: prose review (chatbot-residue)' \
    'FAIL: 1 todo marker(s)' 'manus/secs/01_latin.tex:1:' \
    'FAIL: ANON=true and 2 possible identity leak(s):' 'manus/secs/01_latin.tex:2:' \
    'manus/main.tex:1: \documentclass without the anon option' \
    'FAIL: 1 undefined citation/reference warning(s):' \
    'build: wkdrs/builds/main.pdf (7 pages)' \
    'ok: 4 content pages (through the page the references start on; 7 total) within page_limit_main 5 (cycle c1).' \
    '[STAGE lint] 3 hard failure(s),'; do
    LC_ALL=C grep -qF -- "${marker}" <<< "${BYTES_OUT}" || {
        fail "lint over bytes that are not UTF-8 missed expected output: ${marker}"
        bytes_lint_errors=1
    }
done
if LC_ALL=C grep -qE 'towc|illegal byte sequence|multibyte|prose review stopped' <<< "${BYTES_OUT}"; then
    fail "lint printed an awk or sed encoding error, or stopped a prose scan, over bytes that are not UTF-8"
    bytes_lint_errors=1
fi
(( bytes_lint_errors == 0 )) || printf '%s\n' "${BYTES_OUT}" | LC_ALL=C sed 's/^/      /'
# ANON read from .env, where a Latin-1 comment trails the value: tr reads it
# byte-wise, and the value, being neither true nor false, fails on the verdict.
printf 'ANON=false # d\351sactiv\351\n' > "${BYTES_TEST_DIR}/.env"
BYTES_ENV_OUT="$(cd "${BYTES_TEST_DIR}" && env -u ANON ${BYTES_LOCALE:+LC_ALL=${BYTES_LOCALE}} bash execs/scpts/lint.sh 2>&1)" && bytes_env_rc=0 || bytes_env_rc=$?
if [[ "${bytes_env_rc}" != 1 ]] ||
   ! LC_ALL=C grep -qF "FAIL: ANON is 'false # d" <<< "${BYTES_ENV_OUT}" ||
   ! LC_ALL=C grep -qF '[STAGE lint] 3 hard failure(s),' <<< "${BYTES_ENV_OUT}" ||
   LC_ALL=C grep -qiE 'illegal byte sequence' <<< "${BYTES_ENV_OUT}"; then
    fail "lint over an ANON value in .env holding a byte that is not UTF-8 exited ${bytes_env_rc}; it must fail on that value, on its verdict:"
    printf '%s\n' "${BYTES_ENV_OUT}" | LC_ALL=C sed 's/^/      /'
    bytes_lint_errors=1
fi
rm -rf -- "${BYTES_TEST_DIR}"
(( bytes_lint_errors == 0 )) && note "a Latin-1 byte hides no todo, leak, citation, page count, or ANON value, a file that is not well-formed UTF-8 skips only its own prose review with a warning, and lint reaches its verdict${BYTES_LOCALE:+ (under ${BYTES_LOCALE})}"

# 20e. A source lint cannot read, or that would block a reader, neither hides
#      itself nor stops lint. A section file that cannot be read is named once,
#      the file-name check prints no ok line over includes it could not read,
#      and every later file is still scanned (a Chinese one's residue too). A
#      named pipe under manus/ (secs/02_pipe.tex) blocks no check: lint still
#      reaches its verdict, under a 30-second alarm here. Root reads any file,
#      so there the unreadable case is skipped.
section "Lint over sources it cannot read"
unread_lint_errors=0
make_temp_dir stage-unread-lint
UNREAD_TEST_DIR="${TMP_DIR}"
mkdir -p "${UNREAD_TEST_DIR}/execs/scpts" "${UNREAD_TEST_DIR}/manus/secs" "${UNREAD_TEST_DIR}/wkdrs/builds"
cp execs/scpts/inputs.sh "${UNREAD_TEST_DIR}/execs/scpts/inputs.sh"
cp execs/scpts/lint.sh "${UNREAD_TEST_DIR}/execs/scpts/lint.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "${UNREAD_TEST_DIR}/execs/run.sh"
: > "${UNREAD_TEST_DIR}/wkdrs/builds/main.log"
: > "${UNREAD_TEST_DIR}/wkdrs/builds/main.pdf"
printf '%s\n' 'Locked \todo{hidden}.' '\includegraphics{figs/03_x}' > "${UNREAD_TEST_DIR}/manus/secs/01_locked.tex"
printf '%s\n' '希望这对您有帮助。' > "${UNREAD_TEST_DIR}/manus/secs/03_zh.tex"
chmod 000 "${UNREAD_TEST_DIR}/manus/secs/01_locked.tex"
if [[ -r "${UNREAD_TEST_DIR}/manus/secs/01_locked.tex" ]]; then
    note "running as root, which reads any file: the unreadable-source case is skipped"
else
    UNREAD_OUT="$(cd "${UNREAD_TEST_DIR}" && ANON=true bash execs/scpts/lint.sh 2>&1)" && unread_rc=0 || unread_rc=$?
    if [[ "${unread_rc}" != 0 ]]; then
        fail "lint over an unreadable section exited ${unread_rc}; an unreadable source is a warning, not a hard failure"
        unread_lint_errors=1
    fi
    for marker in \
        'warn: manus/secs/01_locked.tex cannot be read, so no check read it' \
        'manus/secs/03_zh.tex:1: prose review (chatbot-residue)' \
        '[STAGE lint] clean: 0 hard failures,'; do
        grep -qF -- "${marker}" <<< "${UNREAD_OUT}" || {
            fail "lint over an unreadable section missed expected output: ${marker}"
            unread_lint_errors=1
        }
    done
    for ignored in 'ok: manuscript file names follow' "can't open" 'prose review stopped'; do
        if grep -qF -- "${ignored}" <<< "${UNREAD_OUT}"; then
            fail "lint over an unreadable section printed '${ignored}'; the file is named once and read by no check"
            unread_lint_errors=1
        fi
    done
    (( unread_lint_errors == 0 )) || printf '%s\n' "${UNREAD_OUT}" | sed 's/^/      /'
fi
chmod 644 "${UNREAD_TEST_DIR}/manus/secs/01_locked.tex"
rm -f -- "${UNREAD_TEST_DIR}/manus/secs/01_locked.tex"
# Lint's output goes to a file, not a command substitution: a reader blocked on
# the pipe would outlive the alarm and hold a substitution open for good. Once
# lint is done, opening the pipe for writing without blocking hands any such
# reader end of file, so a regression fails this test instead of hanging it.
PIPE_FIFO="${UNREAD_TEST_DIR}/manus/secs/02_pipe.tex"
if command -v mkfifo >/dev/null 2>&1 && mkfifo "${PIPE_FIFO}" 2>/dev/null; then
    (cd "${UNREAD_TEST_DIR}" && perl -e 'alarm 30; exec @ARGV' bash execs/scpts/lint.sh) \
        < /dev/null > "${UNREAD_TEST_DIR}/pipe.out" 2>&1 && pipe_rc=0 || pipe_rc=$?
    perl -MFcntl -e 'sysopen(my $f, $ARGV[0], O_WRONLY | O_NONBLOCK)' "${PIPE_FIFO}" 2>/dev/null || true
    rm -f -- "${PIPE_FIFO}"
    PIPE_OUT="$(cat "${UNREAD_TEST_DIR}/pipe.out")"
    if [[ "${pipe_rc}" == 142 ]] || ! grep -qF '[STAGE lint] clean: 0 hard failures,' <<< "${PIPE_OUT}"; then
        fail "lint over a named pipe under manus/secs exited ${pipe_rc} without its verdict (142: stopped by the alarm, blocked on the pipe)"
        printf '%s\n' "${PIPE_OUT}" | sed 's/^/      /'
        unread_lint_errors=1
    fi
else
    note "mkfifo unavailable: the named-pipe case is skipped"
fi
rm -rf -- "${UNREAD_TEST_DIR}"
(( unread_lint_errors == 0 )) && note "an unreadable source is named once and hides no later file, and a named pipe blocks no check"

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

printf '\n'
section "Runtime regressions"
if bash .github/scripts/tests/test_port_helpers.sh; then
    note "port.sh / port.pl helper regressions pass"
else
    fail "port helper regression fixtures failed"
fi
if bash .github/scripts/tests/test_update.sh; then
    note "execs/update.sh unified updater regressions pass"
else
    fail "updater regression fixtures failed"
fi
if bash .github/scripts/tests/test_runtime.sh; then
    note "evidence provenance, audit freshness, updater settings, and build reuse regressions pass"
else
    fail "runtime regression fixtures failed"
fi
if bash .github/scripts/tests/test_skill_helpers.sh; then
    note "skill helper script regressions pass"
else
    fail "skill helper script regression fixtures failed"
fi

if (( FAILURES > 0 )); then
    printf '%d check(s) failed.\n' "${FAILURES}"
    exit 1
fi
printf 'All consistency checks passed.\n'
