#!/usr/bin/env bash
#
# STAGE writing-flow data collector — one digest instead of one read per file.
#
# The output table (conventions §8) is a fixed, flat set: six files under notes/, one
# manifest, one cycle directory, a promise list, and four listings. Opening each
# one costs a round trip, and a round trip costs a model turn — the reading
# itself is microseconds. This prints all of it at once.
#
# Every copy is byte-identical across the seven skill trees; it names no harness
# and no skill, so there is nothing to adapt per tree.
#
# Deliberately dumb: it globs, greps, and prints. It decides nothing. No status
# glyphs, no coverage verdicts, no priority order, no drift check, no scoping to
# a section — it prints what is on disk and the skill applies the rules. That
# split is the point: conventions §8 and each skill's own text stay the single
# home of every rule, so a producer skill that adds a column never has to be
# mirrored here.
#
# Usage: bash <skill-dir>/scripts/scan.sh [--full]
#        # run from the project root
#
#   --full   drop the row caps. The default caps every table at 200 rows and
#            every listing at 200 names, which no real manuscript reaches — a
#            paper with 200 claims has a problem this script is not the place to
#            solve. What was cut is always counted, never dropped silently, so
#            the cap announces itself and this flag is the answer when it does.
#
# Reads only. Writes nothing, anywhere.

set -u

FULL=0
usage() { printf 'usage: scan.sh [--full]\n' >&2; exit 2; }
while [ $# -gt 0 ]; do
    case "$1" in
        --full) FULL=1 ;;
        *) usage ;;
    esac
    shift
done

FM_CAP=60    # frontmatter lines per file
ROW_CAP=200  # table rows per file, listing entries per directory
BOX_CAP=10   # wrapped lines kept per open box
if [ "$FULL" = 1 ]; then FM_CAP=100000; ROW_CAP=100000; BOX_CAP=100000; fi

say() { printf '%s\n' "$*"; }

# File selection never goes through a shell glob: an unmatched pattern is fatal
# in zsh and expands to itself in POSIX sh, and either one would quietly corrupt
# the digest. find behaves the same under every shell, and sorting makes the
# output byte-identical whatever the caller ran it with.
find_files() {  # $1 = dir, $2 = depth, $3 = name pattern
    [ -d "$1" ] || return 0
    find -L "$1" -mindepth "$2" -maxdepth "$2" -type f -name "$3" ! -name '.*' 2>/dev/null | LC_ALL=C sort
}

find_dirs() {   # $1 = dir; immediate subdirectories, trailing slash kept
    [ -d "$1" ] || return 0
    find -L "$1" -mindepth 1 -maxdepth 1 -type d ! -name '.*' 2>/dev/null | LC_ALL=C sed 's|$|/|' | LC_ALL=C sort
}

# Modification time, printed for the artifacts whose age is the signal: a build
# and a report are compared against the outline's `updated:`. `date -r FILE`
# reads a file's mtime on BSD/macOS, GNU and BusyBox alike; stat does not — GNU
# stat takes BSD's -f and -t as bare flags and prints a filesystem line first.
mtime() {
    date -r "$1" '+%Y-%m-%d %H:%M' 2>/dev/null
}

# Leading --- block, capped. model_trail is counted rather than printed: it grows
# by one entry per writing session for the life of the paper and sits above the
# fields every board needs, so printing it would eventually push them past the
# cap. The provenance line reads model_id: and the entry count, which is what it
# reports — the last writer of each artifact, and which artifacts have no trail.
frontmatter() {
    awk -v cap="$FM_CAP" '
        function flush_trail() {
            if (!intrail) return
            if (++shown <= cap) buf[shown] = sprintf("  model_trail: (%d entries)", n)
            else omitted++
            intrail = 0
        }
        { sub(/\r$/, "") }
        NR == 1 && $0 != "---" { exit }
        NR == 1 { next }
        /^---$/ { closed = 1; flush_trail(); exit }
        /^model_trail:/ { intrail = 1; n = 0; next }
        intrail && /^[ \t]*-/ { n++; next }
        intrail && /^[ \t]+/ { next }
        intrail && /^[^ \t]/ { flush_trail() }
        { if (++shown <= cap) buf[shown] = $0; else omitted++ }
        END {
            if (!closed) exit
            for (i = 1; i <= shown && i <= cap; i++) print buf[i]
            if (omitted) printf "  … (%d more frontmatter lines)\n", omitted
        }
    ' "$1"
}

# Every table row in the file, preserving ## section headings and capped per
# section/table so one large table (e.g. refs_index.md §2) never truncates a
# later table (e.g. §4 Provenance). Skips the leading YAML frontmatter block.
rows() {
    awk -v cap="$ROW_CAP" '
        function flush_omitted() {
            if (omitted > 0) {
                printf "… (%d more table rows)\n", omitted
                omitted = 0
            }
            shown = 0
        }
        { sub(/\r$/, "") }
        NR == 1 && $0 == "---" { infm = 1; next }
        infm && /^---[ \t]*$/ { infm = 0; next }
        infm { next }
        /^##[ \t]+/ {
            flush_omitted()
            print
            next
        }
        /^[ \t]*\|/ {
            if (++shown <= cap) print
            else omitted++
        }
        END { flush_omitted() }
    ' "$1"
}

# Latest model_trail date per scope from a file's YAML frontmatter (used on
# notes/outline.md so stage-auto Step 6 can compare unit run dates against
# mates/MANIFEST.md newest_imported without re-opening the file).
trail_scopes() {
    LC_ALL=C awk -v sq="'" '
        function trim(s,    first, last) {
            sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s)
            first = substr(s, 1, 1); last = substr(s, length(s), 1)
            if (length(s) >= 2 && ((first == "\"" && last == "\"") || (first == sq && last == sq))) {
                s = substr(s, 2, length(s) - 2)
            }
            return s
        }
        function record(d, sk, sc) {
            d = trim(d); sk = trim(sk); sc = trim(sc)
            if (sc == "" || d == "") return
            if (!(sc in best_date) || d >= best_date[sc]) {
                best_date[sc] = d
                best_skill[sc] = sk
            }
        }
        function extract_flow(line, key,    rest, q, p, val) {
            if (match(line, "(^|[{, \t])" key ":[ \t]*")) {
                rest = substr(line, RSTART + RLENGTH)
                q = substr(rest, 1, 1)
                if (q == "\"" || q == sq) {
                    rest = substr(rest, 2)
                    p = index(rest, q)
                    return p > 0 ? substr(rest, 1, p - 1) : rest
                }
                val = rest
                if (key == "scope") {
                    sub(/\}.*$/, "", val)
                    sub(/,[ \t]*(date|model|skill):.*$/, "", val)
                } else {
                    sub(/[,}].*$/, "", val)
                }
                return trim(val)
            }
            return ""
        }
        function flush_block() {
            if (in_item) {
                record(b_date, b_skill, b_scope)
                in_item = 0; b_date = ""; b_skill = ""; b_scope = ""
            }
        }
        { sub(/\r$/, "") }
        NR == 1 && $0 != "---" { exit }
        NR == 1 { next }
        /^---[ \t]*$/ { closed = 1; flush_block(); exit }
        /^model_trail:/ { intrail = 1; next }
        intrail && /^[^ \t]/ { flush_block(); intrail = 0; next }
        !intrail { next }
        /^[ \t]*-[ \t]*\{/ {
            flush_block()
            record(extract_flow($0, "date"), extract_flow($0, "skill"), extract_flow($0, "scope"))
            next
        }
        /^[ \t]*-[ \t]+[A-Za-z_]+:/ {
            flush_block()
            in_item = 1
            line = $0; sub(/^[ \t]*-[ \t]+/, "", line)
            if (line ~ /^date:/)  { sub(/^date:[ \t]*/, "", line);  sub(/[ \t]+#.*$/, "", line); b_date = line }
            if (line ~ /^skill:/) { sub(/^skill:[ \t]*/, "", line); sub(/[ \t]+#.*$/, "", line); b_skill = line }
            if (line ~ /^scope:/) { sub(/^scope:[ \t]*/, "", line); sub(/[ \t]+#.*$/, "", line); b_scope = line }
            next
        }
        in_item && /^[ \t]+[A-Za-z_]+:/ {
            line = $0; sub(/^[ \t]+/, "", line)
            if (line ~ /^date:/)  { sub(/^date:[ \t]*/, "", line);  sub(/[ \t]+#.*$/, "", line); b_date = line }
            if (line ~ /^skill:/) { sub(/^skill:[ \t]*/, "", line); sub(/[ \t]+#.*$/, "", line); b_skill = line }
            if (line ~ /^scope:/) { sub(/^scope:[ \t]*/, "", line); sub(/[ \t]+#.*$/, "", line); b_scope = line }
            next
        }
        END {
            if (!closed) exit
            for (sc in best_date) {
                if (best_skill[sc] != "") printf "  %s: %s (%s)\n", sc, best_date[sc], best_skill[sc]
                else printf "  %s: %s\n", sc, best_date[sc]
            }
        }
    ' "$1" | LC_ALL=C sort
}

# `- [ ]` / `- [x]` lines: the promise lists, where the open boxes are what gates
# a camera-ready. Never capped by row count alone — an open box is the thing a
# reader must see — so the cap counts ticked ones only. An open box wrapped onto
# indented lines keeps them, up to BOX_CAP: the route or owner it names usually
# sits at its end, and a status run must not re-open the file to find it. Past
# the cap, the middle lines are the ones counted and dropped, never the last.
boxes() {
    awk -v cap="$ROW_CAP" -v bcap="$BOX_CAP" '
        function flush(    i) {
            if (n <= bcap) { for (i = 1; i <= n; i++) print buf[i] }
            else {
                for (i = 1; i < bcap; i++) print buf[i]
                printf "      … (%d more lines)\n", n - bcap
                print buf[n]
            }
            n = 0
        }
        { sub(/\r$/, "") }
        /^[ \t]*- \[[ xX]\]/ {
            flush(); open = 0
            if ($0 ~ /^[ \t]*- \[[xX]\]/) { if (++ticked > cap) { omitted++; next } }
            else open = 1
            print
            next
        }
        open && /^[ \t]+[^ \t]/ { buf[++n] = $0; next }
        { flush(); open = 0 }
        END { flush(); if (omitted) printf "… (%d more ticked boxes)\n", omitted }
    ' "$1"
}

cap_list() {  # stdin, capped, with the remainder counted
    awk -v cap="$ROW_CAP" '
        { if (++shown <= cap) print; else omitted++ }
        END {
            if (!shown) print "(none)"
            if (omitted) printf "… (%d more)\n", omitted
        }
    '
}

# An output-table file: its path, then frontmatter, then rows. Absence is a state the
# skill reports, so a missing file prints its name and "(absent)" rather than
# nothing — a silent gap reads as a scan that forgot to look.
#
# A file with no leading `---` still gets its `model_id:` looked for: a
# refs_index.md written before §8 gave it a frontmatter block may carry the
# field as a plain header line, and the provenance read wants it from every
# artifact that names a writer at all.
dump_file() {
    say ""
    if [ ! -f "$1" ]; then
        say "### $1 — (absent)"
        return 0
    fi
    say "### $1 — mtime $(mtime "$1")"
    if [ "$(head -n 1 "$1" | tr -d '\r')" = "---" ]; then
        frontmatter "$1"
    else
        head -n 10 "$1" | tr -d '\r' | grep -E '^model_id:' || true
    fi
    rows "$1"
}

if [ ! -d notes ] && [ ! -d manus ] && [ ! -d mates ]; then
    say "(no notes/, manus/ or mates/ in $(pwd -P) — run this from the project root)"
    exit 0
fi

say "# STAGE writing-flow scan — $(pwd -P)"
say "# today: $(date +%Y-%m-%d)"
[ "$FULL" = 0 ] || say "# mode: --full (caps off)"
say "# Raw excerpts only: no status, no verdicts, no drift check, no ordering, no scoping."
say "# Apply your skill's own rules to what follows."

# ------------------------------------------------------------------ env
# The seven runtime variables decide what several boards can say at all:
# RESEARCH_HOME whether evidence freshness is knowable, ANON whether the identity
# scan runs, STAGE_LANG the reply language, LATEX_ENGINE the build, INVOLVE the
# autonomy level, and STAGE_REPOSITORY / STAGE_HARNESSES the updater settings.
# Values only — .env holds no secrets by §3, and a path is a fact the report
# may need.
say ""
say "## ENV — .env (§3)"
if [ -f .env ]; then
    env_lines=$(LC_ALL=C tr -d '\r' < .env | LC_ALL=C grep -E '^[[:space:]]*(export[[:space:]]+)?(RESEARCH_HOME|LATEX_ENGINE|ANON|STAGE_REPOSITORY|STAGE_HARNESSES|STAGE_LANG|INVOLVE)=' || true)
    if [ -n "$env_lines" ]; then
        printf '%s\n' "$env_lines"
    else
        say "(none of the seven set)"
    fi
else
    say "(.env absent — every variable at its documented default)"
fi

# ------------------------------------------------------------------ notes
say ""
say "## NOTES — the writing metadata (§8.1, §8.4–§8.11)"
for f in notes/story.md notes/outline.md notes/claims.md notes/notation.md notes/style.md notes/adopt.md; do
    dump_file "$f"
    if [ "$f" = "notes/outline.md" ] && [ -f "$f" ]; then
        scopes_out=$(trail_scopes "$f")
        if [ -n "$scopes_out" ]; then
            say "-- model_trail latest date by scope --"
            printf '%s\n' "$scopes_out" | cap_list
        fi
    fi
done

# ------------------------------------------------------------------ evidence
# Compact 1-line summary per registered entry, capped by entry count (ROW_CAP)
# rather than raw lines, plus total entry count and newest `imported:` date
# computed across all entries before capping.
say ""
say "## MATES — mates/MANIFEST.md entries (§8.2)"
if [ -f mates/MANIFEST.md ]; then
    say "### mates/MANIFEST.md — mtime $(mtime mates/MANIFEST.md)"
    LC_ALL=C awk -v cap="$ROW_CAP" '
        function flush_entry() {
            if (key == "") return
            total++
            if (imported ~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/ && (newest == "" || imported > newest)) {
                newest = imported
            }
            if (total <= cap) {
                entries[total] = sprintf("- %s | type=%s | imported=%s | stamp=%s | commit=%s | sha256=%s | covers=%s",
                    key,
                    (stype != "" ? stype : "?"),
                    (imported != "" ? imported : "?"),
                    (stamp != "" ? stamp : "n/a"),
                    (commit != "" ? commit : "n/a"),
                    (sha != "" ? sha : "?"),
                    (covers != "" ? covers : ""))
            } else {
                omitted++
            }
            key = ""; stype = ""; src = ""; commit = ""; stamp = ""; sha = ""; imported = ""; covers = ""
        }
        { sub(/\r$/, "") }
        /^## / {
            flush_entry()
            key = substr($0, 4)
            sub(/^[ \t]+/, "", key); sub(/[ \t]+$/, "", key)
            next
        }
        key != "" {
            if ($0 ~ /^- source-type:/)        { stype = $0;    sub(/^- source-type:[ \t]*/, "", stype);    sub(/[ \t]+$/, "", stype) }
            else if ($0 ~ /^- source:/)        { src = $0;      sub(/^- source:[ \t]*/, "", src);           sub(/[ \t]+$/, "", src) }
            else if ($0 ~ /^- source-commit:/) { commit = $0;   sub(/^- source-commit:[ \t]*/, "", commit); sub(/[ \t]+$/, "", commit) }
            else if ($0 ~ /^- source-stamp:/)  { stamp = $0;    sub(/^- source-stamp:[ \t]*/, "", stamp);   sub(/[ \t]+$/, "", stamp) }
            else if ($0 ~ /^- sha256:/)        { sha = $0;      sub(/^- sha256:[ \t]*/, "", sha);           sub(/[ \t]+$/, "", sha) }
            else if ($0 ~ /^- imported:/)      { imported = $0; sub(/^- imported:[ \t]*/, "", imported);    sub(/[ \t]+$/, "", imported) }
            else if ($0 ~ /^- covers:/)        { covers = $0;   sub(/^- covers:[ \t]*/, "", covers);        sub(/[ \t]+$/, "", covers) }
        }
        END {
            flush_entry()
            printf "entries: %d; newest_imported: %s\n", total + 0, (newest != "" ? newest : "(none)")
            if (total == 0) {
                print "(none)"
            } else {
                for (i = 1; i <= total && i <= cap; i++) print entries[i]
                if (omitted > 0) printf "… (%d more entries)\n", omitted
            }
        }
    ' mates/MANIFEST.md
else
    say "(absent)"
fi
say ""
say "### mates/ — depth-1 directories"
find_dirs mates | cap_list

# ------------------------------------------------------------------ refs
say ""
say "## REFS — reading notes against the bibliography (§8.7)"
say "### notes/refs/ — *.md"
find_files notes/refs 1 '*.md' | cap_list
dump_file notes/refs/refs_index.md
say ""
say "### manus/bibs/reference.bib — citekeys"
if [ -f manus/bibs/reference.bib ]; then
    LC_ALL=C awk '
        {
            sub(/\r$/, "")
            if (match($0, /^[[:space:]]*@[A-Za-z]+[[:space:]]*\{[[:space:]]*[^,[:space:]\}]+/)) {
                entry = substr($0, RSTART, RLENGTH)
                sub(/^[[:space:]]*@/, "", entry)
                type = entry; sub(/[[:space:]]*\{.*/, "", type)
                low = tolower(type)
                if (low == "string" || low == "preamble" || low == "comment") next
                sub(/^[A-Za-z]+[[:space:]]*\{[[:space:]]*/, "", entry)
                print entry
            }
        }
    ' manus/bibs/reference.bib | LC_ALL=C sort | cap_list
else
    say "(absent)"
fi
say ""
say "### reference.bib <-> refs_index.md §4 key diff"
if [ -f manus/bibs/reference.bib ] && [ -f notes/refs/refs_index.md ]; then
    LC_ALL=C awk -v cap="$ROW_CAP" '
        FNR == 1 { file_idx++ }
        file_idx == 1 {
            sub(/\r$/, "")
            if (match($0, /^[[:space:]]*@[A-Za-z]+[[:space:]]*\{[[:space:]]*[^,[:space:]\}]+/)) {
                entry = substr($0, RSTART, RLENGTH)
                sub(/^[[:space:]]*@/, "", entry)
                type = entry; sub(/[[:space:]]*\{.*/, "", type)
                low = tolower(type)
                if (low == "string" || low == "preamble" || low == "comment") next
                sub(/^[A-Za-z]+[[:space:]]*\{[[:space:]]*/, "", entry)
                if (!(entry in bib)) { bib[entry] = 1; bib_n++ }
            }
            next
        }
        file_idx == 2 {
            sub(/\r$/, "")
            if (FNR == 1 && $0 == "---") { infm = 1; next }
            if (infm && /^---[ \t]*$/) { infm = 0; next }
            if (infm) next
            if (/^##[ \t]+/) {
                in_prov = ($0 ~ /^##[ \t]+(4\.|Provenance)/ || tolower($0) ~ /^##[ \t]+4\.[ \t]*provenance/)
                next
            }
            if (in_prov && /^[ \t]*\|/) {
                line = $0
                sub(/^[ \t]*\|/, "", line)
                bar = index(line, "|")
                if (bar == 0) next
                cell = substr(line, 1, bar - 1)
                gsub(/^[ \t]+|[ \t]+$/, "", cell)
                if (cell == "" || tolower(cell) == "citekey" || cell ~ /^[-: ]+$/) next
                gsub(/`/, "", cell)
                sub(/[ \t].*$/, "", cell)
                gsub(/(†|‡)+$/, "", cell)
                if (cell != "" && !(cell in idx)) { idx[cell] = 1; idx_n++ }
            }
        }
        END {
            printf "bib_entries: %d; provenance_rows: %d\n", bib_n + 0, idx_n + 0
            for (k in bib) if (!(k in idx)) only_bib[++nb] = k
            for (k in idx) if (!(k in bib)) only_idx[++ni] = k
            for (i = 2; i <= nb; i++) {
                v = only_bib[i]; j = i - 1
                while (j >= 1 && only_bib[j] > v) { only_bib[j + 1] = only_bib[j]; j-- }
                only_bib[j + 1] = v
            }
            for (i = 2; i <= ni; i++) {
                v = only_idx[i]; j = i - 1
                while (j >= 1 && only_idx[j] > v) { only_idx[j + 1] = only_idx[j]; j-- }
                only_idx[j + 1] = v
            }
            print "-- in reference.bib but missing from refs_index.md §4 --"
            if (nb == 0) print "(none)"
            else {
                for (i = 1; i <= nb && i <= cap; i++) print only_bib[i]
                if (nb > cap) printf "… (%d more)\n", nb - cap
            }
            print "-- in refs_index.md §4 but missing from reference.bib --"
            if (ni == 0) print "(none)"
            else {
                for (i = 1; i <= ni && i <= cap; i++) print only_idx[i]
                if (ni > cap) printf "… (%d more)\n", ni - cap
            }
        }
    ' manus/bibs/reference.bib notes/refs/refs_index.md
elif [ ! -f manus/bibs/reference.bib ]; then
    say "(skipped — manus/bibs/reference.bib absent)"
else
    say "(skipped — notes/refs/refs_index.md absent)"
fi

# ------------------------------------------------------------------ cycles
# Every cycle, not just the active one: which is active comes from notes/story.md
# frontmatter (§5), which the NOTES block above already printed, and resolving it
# here would be a judgment this script does not make.
say ""
say "## CYCLES — cycls/<venue>_<year>/ (§8.3, §8.8, §8.10)"
cycles=$(find_dirs cycls)
if [ -z "$cycles" ]; then
    say "(none)"
else
    printf '%s\n' "$cycles" | while IFS= read -r c; do
        c=${c%/}
        say ""
        say "### $c/"
        if [ -f "$c/venue.yml" ]; then
            say "-- venue.yml --"
            grep -vE '^[ \t]*(#|$)' "$c/venue.yml" | cap_list
        else
            say "-- venue.yml — (absent)"
        fi
        say "-- reviews/ --"
        find_files "$c/reviews" 1 '*' | cap_list
        say "-- response/ --"
        find_files "$c/response" 1 '*' | cap_list
        say "-- submission records, poster, template --"
        { find_files "$c" 1 'SUBMISSION_*'
          find_dirs "$c" | grep -E '/(poster|template)/$' || true
        } | cap_list
        { find_files "$c/reviews" 1 '*.md'
          find_files "$c/response" 1 '*.md'
          find_files "$c" 1 'SUBMISSION_*.md'
          find_files "$c/poster" 1 'POSTER_PLAN.md'
        } | while IFS= read -r f; do
            fm=$(frontmatter "$f")
            [ -z "$fm" ] || { say "-- $f frontmatter --"; say "$fm"; }
        done
    done
fi

# ------------------------------------------------------------------ tasks
say ""
say "## TASKS — promise lists and venue follow-ups"
task_files=$(find_files tasks 1 '*.md')
if [ -z "$task_files" ]; then
    say "(none)"
else
    printf '%s\n' "$task_files" | while IFS= read -r t; do
        say ""
        say "### $t — mtime $(mtime "$t")"
        frontmatter "$t"
        boxes "$t"
    done
fi

# ------------------------------------------------------------------ manuscript
# Listings only. What each section says is the drafter's business; what the board
# needs is which files exist, to be set against the outline's rows.
say ""
say "## MANUS — depth-1 listings"
for d in manus/secs manus/tabs manus/figs manus/figs/srcs manus/bibs manus/stys; do
    say ""
    say "### $d/"
    if [ "$d" = "manus/figs/srcs" ]; then
        { find_files "$d" 1 '*'; find_dirs "$d"; } | LC_ALL=C sort | cap_list
    else
        find_files "$d" 1 '*' | cap_list
    fi
done
say ""
say "### manus/main.tex — \\input order"
if [ -f manus/main.tex ]; then
    grep -nE '\\(input|include)\{' manus/main.tex | cap_list
else
    say "(absent)"
fi

# ------------------------------------------------------------------ wkdrs
# Builds and reports are dated evidence of when something last ran, which is why
# the mtime rides along; the contents are regenerable and never read here.
say ""
say "## WKDRS — builds and reports (gitignored, regenerable)"
say "### wkdrs/builds/ — *.pdf"
builds=$(find_files wkdrs/builds 1 '*.pdf')
if [ -z "$builds" ]; then
    say "(none)"
else
    printf '%s\n' "$builds" | while IFS= read -r b; do say "$b — mtime $(mtime "$b")"; done | cap_list
fi
if [ -f wkdrs/builds/main.failed ]; then
    say ""
    say "### wkdrs/builds/main.failed — PRESENT (mtime $(mtime wkdrs/builds/main.failed))"
    if [ -f wkdrs/builds/main.log ]; then
        say "-- wkdrs/builds/main.log error snippet --"
        LC_ALL=C awk '
            { lines[NR] = $0 }
            /^! / || /\.(tex|sty|cls|bbl|aux|bib):[0-9]+:/ { last_err = NR }
            END {
                if (NR == 0) { print "(empty log)"; exit }
                if (last_err > 0) {
                    start = last_err
                    stop = (start + 24 < NR) ? start + 24 : NR
                } else {
                    start = (NR > 20) ? NR - 19 : 1
                    stop = NR
                }
                for (i = start; i <= stop; i++) print lines[i]
            }
        ' wkdrs/builds/main.log
    else
        say "-- wkdrs/builds/main.log — (absent)"
    fi
    if [ -f wkdrs/builds/main.blg ]; then
        blg_err=$(LC_ALL=C grep -E '(---line |I found no |error message|Illegal|You.re missing|Repeated entry|Database file|Warning--)' wkdrs/builds/main.blg | head -n 20 || true)
        if [ -n "$blg_err" ]; then
            say "-- wkdrs/builds/main.blg error snippet --"
            printf '%s\n' "$blg_err"
        fi
    fi
fi
say ""
say "### wkdrs/reports/ — *.md"
reports=$(find_files wkdrs/reports 1 '*.md')
if [ -z "$reports" ]; then
    say "(none)"
else
    printf '%s\n' "$reports" | while IFS= read -r r; do say "$r — mtime $(mtime "$r")"; done | cap_list
fi
say ""
say "### wkdrs/ — depth-1 directories"
find_dirs wkdrs | cap_list

# ------------------------------------------------------------------ git
# Read-only by §1: this skill's whole git surface. The freeze tags say which
# cycles were submitted; the porcelain lines say what is uncommitted, which is
# context for a report, never something this skill acts on.
say ""
say "## GIT — read-only"
say "### uncommitted"
git status --short 2>/dev/null | cap_list
say ""
say "### last commit"
git log -1 --format='%h %ad %s' --date=short 2>/dev/null || say "(no commits)"
say ""
say "### freeze tags"
git tag -l 'freeze/*' 2>/dev/null | sort | cap_list
