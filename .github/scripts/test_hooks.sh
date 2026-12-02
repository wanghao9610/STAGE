#!/usr/bin/env bash
# Run the nine harnesses' hooks in a disposable project with Python and jq
# blocked: every payload is read and every reply written through
# .agents/scripts/json.sh alone. Payload text is data and is never executed.
set -euo pipefail
unset STAGE_REPOSITORY STAGE_HARNESSES DSH_SESSION_JSONL
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
p=stage
repo=$(cd "$(dirname "$0")/../.." && pwd -P)
source "$repo/.agents/scripts/json.sh"
sandbox=$(mktemp -d "${TMPDIR:-/tmp}/${p}-hook-tests.XXXXXX")
sandbox=$(cd "$sandbox" && pwd -P)
trap 'rm -rf "$sandbox"' EXIT
project=$sandbox/project
mkdir -p "$project" "$sandbox/bin" "$sandbox/tmp" "$sandbox/kimi"
export PROBE_LOG=$sandbox/probe.log
for executable in python python3 jq; do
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
write qwen.jsonl '{"type":"assistant","model":"qwen-old"}
{"type":"user","model":"ignored"}
{"type":"assistant","model":"qwen-current"}'
hook_path qwen model_id
case_ 'Qwen uses last assistant model'
run 0 '' "$hook" --resolve "$project/qwen.jsonl" qwen-start
assert_equal qwen-current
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
index=''
for host in $hosts; do
    hook_path "$host" memory
    case_ "$host lists shared and local memory with stale flags"
    run 0 '' "$hook" --list
    assert_contains "Shared (.$p/memory/):"
    assert_contains "Machine-local (.$p/memory/local/):"
    assert_contains "$summary"
    assert_contains 'Fresh environment'
    assert_contains 'Fallback body sentence.'
    assert_contains '[stale: verify before relying on it]'
    assertions=$((assertions + 1))
    [ "$(printf '%s\n' "$data" | grep -c '\[stale:')" -eq 1 ] || fail 'expected exactly 1 stale memory (fresh env must not be marked stale)'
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
case_ 'Involve follows a forwarded Skill token'
run 0 '' "$sandbox/level.sh" "$level_helper" "$level_payload" "$project"
assert_equal medium
printf '%s\n' "{\"type\":\"user\",\"message\":{\"content\":\"<command-name>/$p-flow-status</command-name>\"}}" >> "$project/involve.jsonl"
case_ 'Involve next typed command without a token restores the environment'
run 0 '' "$sandbox/level.sh" "$level_helper" "$level_payload" "$project"
assert_equal high

# Edit gates allow ordinary project files at low involvement only.
write .env 'INVOLVE=low'
for host in claude qwen devin agy; do
    hook_path "$host" involve_gate
    for edited in "$project/src/quoted file.txt" "$project/.env" "$project/src/../outside" "$project/mates" "$project/mates/x.csv" "$sandbox/outside"; do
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

# Shell gates: ordinary reads pass, red lines keep their prompt.
for host in claude devin; do
    hook_path "$host" bash_gate
    for command_text in 'rg --files src' 'git commit -m .env'; do
        case_ "$host shell gate allows $command_text"
        run 0 "$(tool_input command "$command_text")" "$hook"
        case "$host" in
            devin) assert_json 'if(!equal(at(r,".decision"),parse("\"approve\""))) exit 1' ;;
            *) assert_json 'if(!equal(at(r,".hookSpecificOutput.permissionDecision"),parse("\"allow\""))) exit 1' ;;
        esac
    done
    for command_text in 'rm old-file' 'git push origin main' 'sudo make install' 'find . -delete' \
        'if true; then git push origin main; fi' '{ rm -rf build; }' '! rm -rf build' \
        'git branch --del feat' 'cp "x;cat" mates/MANIFEST.md' 'git commit -- mates/MANIFEST.md' \
        'echo "a
b"; rm -rf wkdrs' \
        'echo "use cat <<EOF here"
rm -rf wkdrs/old'; do
        case_ "$host shell gate leaves $command_text undecided"
        run 0 "$(tool_input command "$command_text")" "$hook"
        assert_equal ''
    done
done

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
    for command_text in 'git add -A' 'git stage -A' 'git stage --al' 'git add ./*' 'git rebase main' \
        'git reset --hard' 'git reset --ha' 'git branch -D draft' 'git branch --for feat' \
        'env git add -A' '{ git add -A; }' 'if true; then git add -A; fi' \
        'echo x | xargs git add -A' 'GIT_DIR=.git git commit --amend' 'time git rebase main' 'git add ./' \
        'git checkout -fB main origin/main' 'git switch -fC topic' 'git tag -d freeze/v1' \
        'git tag --del v1.0' 'git push --repo=origin --delete freeze/v1'; do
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
        'git commit -uall -m message' 'git commit -Sabc123 -m message'; do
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
case_ 'Claude guard without a cwd reads the project root'
run 0 "$(tool_input command 'git commit -m big')" "$hook"
assert_equal ''
git -C "$big_tree" -c user.name=t -c user.email=t@t commit -qm big
git -C "$big_tree" tag v1.0
case_ 'Claude guard resolves remote tag deletion inside git -C repository'
run 0 "$(tool_input command "git -C $big_tree push -d origin v1.0")" "$hook"
assert_json 'if(!index(val(at(r,".hookSpecificOutput.permissionDecisionReason")),"freeze tag")) exit 1'
git -C "$big_tree" rm -q --cached big.bin
case_ 'Claude guard lets a staged deletion of a large file through'
run 0 "$(tool_input command "git -C $big_tree commit -m drop")" "$hook"
assert_equal ''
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

# Registrations point at each harness's own copies on the documented matchers.
case_ 'Antigravity hooks.json registers both CLI and IDE file tools under .agy'
assertions=$((assertions + 1))
grep -qF '"matcher": "write_file|edit_file|write_to_file|replace_file_content|multi_replace_file_content"' "$repo/.agents/hooks.json" || fail 'agy involve gate matcher'
grep -qF "../.agy/hooks/${p}_commit_guard.sh" "$repo/.agents/hooks.json" || fail 'agy guard registration'
case_ 'Devin hooks.v1.json anchors its matchers'
assertions=$((assertions + 1))
grep -qF '"matcher": "^exec$"' "$repo/.devin/hooks.v1.json" || fail 'devin exec matcher'
grep -qF '"matcher": "^(edit|write|notebook_edit)$"' "$repo/.devin/hooks.v1.json" || fail 'devin edit matcher'
grep -qF ".devin/hooks/${p}_commit_guard.sh" "$repo/.devin/hooks.v1.json" || fail 'devin guard registration'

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
case_ 'No Python or jq was invoked'
assertions=$((assertions + 1))
[ ! -e "$PROBE_LOG" ] || fail "invoked: $(cat "$PROBE_LOG")"
printf 'PASS: %s cases, %s assertions\n' "$cases" "$assertions"
