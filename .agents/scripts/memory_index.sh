#!/usr/bin/env bash
# Shared STAGE project-memory indexer (.stage/memory/ and .stage/memory/local/).
# Sourced by every harness's stage_memory.sh adapter so the field separator,
# 180-day aging window, CRLF handling, and boundary text stay identical across
# all nine harnesses. Requires Bash 3.2 and POSIX awk; zero jq/Python dependency.

# An `env` memory is a fact about a machine, and machines change under it; six
# months is where "recorded" stops implying "still true". The other three types
# do not age this way — a dead end stays dead — and flagging them would teach
# the reader to skip the flag. Both spellings are tried because the flag is
# BSD's on macOS and GNU's on Linux; where neither works, nothing is marked.
stage_memory_cutoff() {
    date -v-180d +%Y-%m-%d 2>/dev/null || date -d '180 days ago' +%Y-%m-%d 2>/dev/null || true
}

# List one store directory as one index line per memory file, newest first.
stage_memory_entries() { # $1 = store directory, $2 = optional YYYY-MM-DD cutoff
    local dir="$1" cutoff="${2:-}"
    [ -d "${dir}" ] || return 0
    set -- "${dir}"/*.md
    [ -f "$1" ] || return 0
    awk -v cutoff="${cutoff}" '
        # Strip CRLF so Windows-edited memory files parse identically.
        { sub(/\r$/, "") }
        # A memory is its frontmatter: the line is built from type, scope, verified
        # and summary. A file with no summary is listed by its first body line — the
        # sentence conventions §12 asks the body to open with — so a memory written
        # before the field existed still reaches the session.
        FNR == 1 { if (pending) emit(); cur = FILENAME; infm = 0; pending = 0; split("", f) }
        /^---$/ { if (infm < 2) { infm++; if (infm == 2) { if (f["summary"] != "") emit(); else pending = 1 } }; next }
        infm == 1 && match($0, /^[a-z_]+: */) { f[substr($0, 1, index($0, ":") - 1)] = substr($0, RLENGTH + 1) }
        pending && infm == 2 && NF { f["summary"] = $0; emit(); pending = 0 }
        END { if (pending) emit() }
        function emit(    slug, line) {
            slug = cur; sub(/.*\//, "", slug); sub(/\.md$/, "", slug)
            line = "- " f["type"] " · " f["scope"] " · " f["verified"] " · [" slug "](" slug ".md) — " f["summary"]
            if (f["type"] == "env" && cutoff != "" && f["verified"] < cutoff)
                line = line "  [stale: verify before relying on it]"
            print f["verified"] "\t" line
        }
    ' "$@" | LC_ALL=C sort -r | cut -f2-
}

# Print the plain-text --list view for a project root. Prints nothing and
# returns 1 when both stores are empty.
stage_memory_list() { # $1 = project root
    local root="$1" cutoff shared machine
    cutoff="$(stage_memory_cutoff)"
    shared="$(stage_memory_entries "${root}/.stage/memory" "${cutoff}")"
    machine="$(stage_memory_entries "${root}/.stage/memory/local" "${cutoff}")"
    [ -n "${shared}${machine}" ] || return 1
    [ -n "${shared}" ] && printf 'Shared (.stage/memory/):\n%s\n' "${shared}"
    [ -n "${machine}" ] && printf 'Machine-local (.stage/memory/local/):\n%s\n' "${machine}"
    return 0
}

# Print the full SessionStart / SubagentStart memory context block for a project
# root. Prints nothing and returns 1 when both stores are empty.
stage_memory_context() { # $1 = project root
    local root="$1" cutoff shared machine
    cutoff="$(stage_memory_cutoff)"
    shared="$(stage_memory_entries "${root}/.stage/memory" "${cutoff}")"
    machine="$(stage_memory_entries "${root}/.stage/memory/local" "${cutoff}")"
    [ -n "${shared}${machine}" ] || return 1
    printf '%s\n' "STAGE project memory — what earlier sessions in this repository learned, recorded under .stage/memory/ rather than in your own memory store. Each line is a pointer, not the fact: type · scope · last verified · file — summary. Open the file under .stage/memory/ before acting on one. A scope naming a machine, a cycle, or a manuscript path applies only there, and where a memory disagrees with a file in the repository, the file wins. A memory is never a source for a number, a venue rule, or what a cited paper says — those trace to mates/, venue.yml, and notes/refs/. Recording a new one: docs/mds/stage-workflow/writing-workflow-conventions.md section 12."
    [ -n "${shared}" ] && printf 'Shared (.stage/memory/):\n%s\n' "${shared}"
    [ -n "${machine}" ] && printf 'Machine-local (.stage/memory/local/):\n%s\n' "${machine}"
    return 0
}
