#!/usr/bin/env bash
# Portable JSON operations for STAGE scripts. Requires Bash 3.2 and POSIX awk.
STAGE_JSON_LIB="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/json.awk"
# The arguments travel as environment variables, exported in a subshell so they
# never stay behind in the caller's shell for its later commands to inherit.
stage_json_awk() (
    program=$1 index=0
    shift
    for value in "$@"; do
        index=$((index + 1))
        export "STAGE_JSON_ARG_$index=$value"
    done
    LC_ALL=C STAGE_JSON_ARG_COUNT=$index exec awk -f "$STAGE_JSON_LIB" -f <(printf '%s\n' "$program")
)
stage_json_eval() { local program=$1; shift; stage_json_awk "END { r = document(); $program }" "$@"; }
stage_json_new() { local program=$1; shift; stage_json_awk "END { $program }" "$@" </dev/null; }
stage_json_get() { stage_json_eval 'raw(at(r,a(1)))' "$1"; }
stage_json_object() {
    stage_json_new 'r=object(); for(i=1;i<=ENVIRON["STAGE_JSON_ARG_COUNT"];i+=2) put(r,a(i),string(a(i+1))); print json(r)' "$@"
}
stage_json_field() { stage_json_eval 'x=at(r,a(1)); if(type(x)=="string") raw(x)' "$1"; }
stage_json_string() { stage_json_new 'print quote(a(1))' "$1"; }
# Read INVOLVE from $1/.env strictly: tolerates optional leading whitespace,
# `export `, matching single/double quotes, CRLF, and an inline `#` comment
# after whitespace; prints low, medium, or high, or nothing when absent/invalid.
stage_env_involve() {
    [ -r "$1/.env" ] || return 0
    LC_ALL=C awk '
        /^[[:blank:]]*(export[[:blank:]]+)?INVOLVE=/ {
            sub(/^[^=]*=/, "")
            sub(/\r$/, "")
            value = $0
        }
        END {
            q = sprintf("%c", 39)
            if (value ~ ("^(low|\"low\"|" q "low" q ")([[:blank:]]+#[^\r]*)?[[:blank:]]*$")) print "low"
            else if (value ~ ("^(medium|\"medium\"|" q "medium" q ")([[:blank:]]+#[^\r]*)?[[:blank:]]*$")) print "medium"
            else if (value ~ ("^(high|\"high\"|" q "high" q ")([[:blank:]]+#[^\r]*)?[[:blank:]]*$")) print "high"
        }
    ' "$1/.env"
}
stage_json_context() {
    stage_json_new 'r=object(); if(a(1)=="cursor") put(r,"additional_context",string(a(3))); else if(a(1)=="agy") { s=object(); put(s,"systemMessage",string(a(3))); m=object(); put(m,"systemMessage",s); arr=array(); add(arr,m); put(r,"injectSteps",arr) } else { x=object(); put(x,"hookEventName",string(a(2))); put(x,"additionalContext",string(a(3))); put(r,"hookSpecificOutput",x) }; print json(r)' "$@"
}
stage_json_models() {
    stage_json_awk '
    BEGIN { streaming=1 }
    # Only a line naming a "model" key can carry one; skipping the rest before the
    # parse keeps a long transcript cheap.
    index($0, "\"model\"") == 0 { next }
    { reset_json(); r=tryparse($0); if(!r) next; x=0
      if(a(1)=="claude" && field(r,"type")=="assistant" && (a(2)=="true" || field(r,"isSidechain")!="true")) x=at(r,"message.model")
      if(a(1)=="codex" && field(r,"type")=="turn_context") x=at(r,"payload.model")
      if(a(1)=="qwen" && field(r,"type")=="assistant") x=get(r,"model")
      if(a(1)=="agy" && field(r,"type")=="PLANNER_RESPONSE") x=get(r,"model")
      if(a(1)=="dsh") {
          d=0; if(field(r,"type")=="request/context") d=get(r,"data")
          else if(field(r,"type")=="request/header") d=at(r,"data.header.config")
          x=get(d,"model"); if(type(x)=="string") { p=field(d,"provider"); if(p!="") x=string(p "/" val(x)) }
      }
      if(type(x)=="string" && val(x)!="" && val(x)!="<synthetic>" && val(x)!="auto") last=val(x)
    }
    END { if(last!="") print last }' "$@"
}
# The argument text of the last STAGE invocation: a typed /stage* command (its
# <command-args>, empty when it carried none) or a Skill call to a stage* skill
# whose args name a whitespace-bounded involve=<level> token (or, for agy, the
# last USER_INPUT whose <USER_REQUEST> opens with /stage*). Whitespace runs
# collapse to one space.
stage_json_invocations() {
    stage_json_awk '
    BEGIN { streaming=1; agy=(a(1)=="agy") }
    # Only a STAGE command line or a Skill tool call can carry an invocation; this
    # runs on every gated tool call, so the rest of the transcript is not parsed.
    agy && (index($0, "\"USER_INPUT\"") == 0 || (index($0, "/stage") == 0 && index($0, "\\/stage") == 0)) { next }
    !agy && index($0, "command-name") == 0 && index($0, "\"Skill\"") == 0 { next }
    { reset_json(); r=tryparse($0); if(!r) next
      if(agy) {
          if(field(r,"type")!="USER_INPUT") next
          text=field(r,"content")
          if(match(text, /<USER_REQUEST>[[:space:]]*/)) {
              text=substr(text, RSTART+RLENGTH)
              end=index(text, "</USER_REQUEST>")
              if(end) text=substr(text, 1, end-1)
          }
          sub(/^[[:space:]]+/, "", text)
          sub(/[[:space:]]+$/, "", text)
          if(match(text, /^\/stage([a-z-]*)([[:space:]]+|$)/)) {
              last=substr(text, RSTART+RLENGTH); found=1
          }
          next
      }
      if(field(r,"isSidechain")=="true") next
      c=at(r,"message.content")
      if(field(r,"type")=="user") {
          text=""; if(type(c)=="string") text=val(c)
          else for(i=0;i<size(c);i++) { x=get(c,i); if(field(x,"type")=="text") text=text (text!="" ? " " : "") field(x,"text") }
          if(text ~ /<command-name>[[:space:]]*\/?stage/) {
              last=""; found=1
              if(match(text,/<command-args>/)) { args=substr(text,RSTART+RLENGTH); end=index(args,"</command-args>"); if(end) last=substr(args,1,end-1) }
          }
      } else if(field(r,"type")=="assistant") for(i=0;i<size(c);i++) {
          x=get(c,i); args=val(at(x,"input.args"))
          if(field(x,"type")=="tool_use" && field(x,"name")=="Skill" && val(at(x,"input.skill")) ~ /^stage/ && args ~ /(^|[[:space:]])involve=(low|medium|high)([[:space:]]|$)/) {last=args; found=1}
      }
    }
    END { if(found) { gsub(/[[:space:]]+/," ",last); print last } }' "$@"
}
