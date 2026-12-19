#!/usr/bin/env bash
set -euo pipefail

# execs/scpts/fmt.sh — one sentence per line, mechanically (conventions §3.7),
# plus --check-equiv for comment-only typeset-equivalence verification.
#
# latexindent does the rewriting, configured by .latexindent.yaml at the
# repository root. This script decides what it is allowed to touch and — the
# part that matters — refuses any rewrite that would change the typeset text.
# Line breaks are free in LaTeX where whitespace already separates tokens, so a
# correct reformat leaves the PDF identical; a reformat that does not is left
# untouched rather than copied over the manuscript.
#
# Exit codes:
#   0  every file already reads one sentence per line (or was just made to),
#      or (--check-equiv) the two files typeset identically
#   1  --check: at least one file would be reformatted;
#      --check-equiv: the two files differ in typeset text
#   2  at least one file was refused — the rewrite would have altered the text
#   3  cannot run: no latexindent, no config, bad arguments, or a protected path
#   4  latexindent failed on at least one file, which was left unchecked
#      (when files both fail and are refused, exit 4 takes precedence)

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT_DIR="$(cd -- "${SCRIPT_DIR}/../.." && pwd -P)"
CONFIG="${ROOT_DIR}/.latexindent.yaml"

if [[ -r "${SCRIPT_DIR}/inputs.sh" ]]; then
    # shellcheck source=inputs.sh
    source "${SCRIPT_DIR}/inputs.sh"
fi
if ! declare -F stage_env_value >/dev/null 2>&1; then
    stage_env_value() {
        local key="$1" file="${2:-${ROOT_DIR}/.env}" val
        [[ -f "${file}" && -r "${file}" ]] || return 0
        val="$(LC_ALL=C sed -n "s/^[[:space:]]*\(export[[:space:]][[:space:]]*\)\{0,1\}${key}=[[:space:]]*//p" "${file}" | tail -1)"
        val="${val%$'\r'}"
        val="${val%"${val##*[![:space:]]}"}"
        case "${val}" in
            \"*\") val="${val#\"}"; val="${val%\"}" ;;
            \'*\') val="${val#\'}"; val="${val%\'}" ;;
        esac
        printf '%s' "${val}"
    }
fi

CHECK=false
CHECK_EQUIV=false
EQUIV_ORIG=""
EQUIV_NEW=""
TARGETS=""

log() {
    printf '[STAGE fmt] %s\n' "$*"
}

fail() {
    printf '[STAGE fmt] ERROR: %s\n' "$*" >&2
    exit 3
}

usage() {
    cat <<'EOF'
Usage: bash execs/scpts/fmt.sh [--check] [PATH ...]
       bash execs/scpts/fmt.sh --check-equiv ORIG.tex NEW.tex

Reformat the manuscript's LaTeX to one sentence per line — latexindent's
oneSentencePerLine, configured by .latexindent.yaml at the repository root.

With no PATH, formats the manuscript's own sources: manus/main.tex,
manus/secs/, manus/figs/*.tex (figure files only, never manus/figs/srcs/), and
manus/tabs/. A PATH may be a file or a directory; directories are searched for
*.tex.

Three trees are never formatted, named or not (symlinks included): manus/stys/,
manus/figs/srcs/, and any venue or poster kit under cycls/*/template/ or
cycls/*/*/template/. Verbatim/code environments (verbatim, Verbatim, BVerbatim,
LVerbatim, SaveVerbatim, lstlisting, minted, alltt) and hand-split CJK
paragraphs are preserved verbatim.

Options:
  --check                      Report what would change; write nothing. Exit 1 on drift.
  --check-equiv ORIG NEW       Verify that ORIG and NEW have identical typeset
                               text (comments stripped as TeX reads them,
                               paragraph breaks and verbatim blocks preserved).
                               Exit 0 if equivalent, 1 if different.
  -h, --help                   Show this help message.

No build is run: formatting cannot move a page, a reference, or a todo count.
EOF
}

while (( $# > 0 )); do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --check)
            CHECK=true
            ;;
        --check-equiv)
            (( $# >= 3 )) || fail "--check-equiv requires two file paths: ORIG NEW."
            CHECK_EQUIV=true
            EQUIV_ORIG="$2"
            EQUIV_NEW="$3"
            shift 2
            ;;
        -*)
            fail "Unknown option: $1. Run 'bash execs/scpts/fmt.sh --help' for usage."
            ;;
        *)
            TARGETS="${TARGETS}$1
"
            ;;
    esac
    shift
done

# ---- the typeset-equivalence guard ------------------------------------------
# Normalizes a LaTeX file to what TeX typesets:
#   - Verbatim environments (verbatim[*], Verbatim, BVerbatim, LVerbatim,
#     SaveVerbatim, lstlisting, minted, alltt) stay byte-for-byte intact.
#   - Inline \verb[*]?<d>...<d> spans stay byte-for-byte intact.
#   - With $strip_comments=1, TeX comments are stripped exactly as TeX reads
#     them (% after an even run of backslashes, skipping \verb, \url{...}, and
#     \href{...}; full-line comments drop cleanly without adding blank lines,
#     inline comments eat the newline and next line's indent).
#   - Outside verbatim, blank lines separate paragraphs and runs of whitespace
#     collapse to one space while preserving spaces at brace/bracket edges.
normalized() {
    local file="$1" strip_comments="${2:-0}"
    perl -0777 -e '
        use strict;
        use warnings;

        my ($file, $strip_comments) = @ARGV;
        open my $fh, "<:raw", $file or die "Cannot read $file: $!\n";
        local $/;
        my $text = <$fh>;
        close $fh;
        $text = "" unless defined $text;
        $text =~ s/\r\n/\n/g;
        $text =~ s/\r/\n/g;

        my $verb_envs = qr/verbatim\*?|Verbatim|BVerbatim|LVerbatim|SaveVerbatim|lstlisting|minted|alltt/;

        sub strip_tex_comments_chunk {
            my ($chunk) = @_;
            my @lines = split /\n/, $chunk, -1;
            my $out = "";
            my $eat_indent = 0;

            for (my $idx = 0; $idx <= $#lines; $idx++) {
                my $line = $lines[$idx];
                my $has_nl = ($idx < $#lines);

                if ($line =~ /^[ \t]*$/) {
                    if ($eat_indent) {
                        $out .= "\n\n";
                        $eat_indent = 0;
                    } elsif ($has_nl) {
                        $out .= "\n";
                    }
                    next;
                }

                # Full-line comment: remove entirely (including its newline).
                if ($line =~ /^[ \t]*%/) {
                    next;
                }

                if ($eat_indent) {
                    $line =~ s/^[ \t]+//;
                    $eat_indent = 0;
                }

                # Scan line for unescaped % outside \verb and \url/\href.
                my $kept = "";
                my $comment_cut = 0;
                my $s = $line;
                while (length($s)) {
                    if ($s =~ /\A((?:[^\\\%]|\\(?:[^a-zA-Z]|(?!(?:verb[*]?[^*a-zA-Z\s]|(?:url|href)[ \t]*\{))[a-zA-Z]+))*)(\\*)(\%|\\verb[*]?[^*a-zA-Z\s]|\\(?:url|href)[ \t]*\{)(.*)\z/s) {
                        my ($pre, $bs, $tok, $rest) = ($1, $2, $3, $4);
                        my $even_bs = (length($bs) % 2 == 0);
                        if ($tok eq "%") {
                            if ($even_bs) {
                                $kept .= $pre . $bs;
                                $comment_cut = 1;
                                $s = "";
                                last;
                            } else {
                                $kept .= $pre . $bs . "%";
                                $s = $rest;
                                next;
                            }
                        }
                        if (!$even_bs) {
                            $kept .= $pre . $bs . $tok;
                            $s = $rest;
                            next;
                        }
                        if ($tok =~ /\A\\verb[*]?(.)$/) {
                            my $delim = $1;
                            my $pos = index($rest, $delim);
                            if ($pos >= 0) {
                                $kept .= $pre . $bs . $tok . substr($rest, 0, $pos + 1);
                                $s = substr($rest, $pos + 1);
                            } else {
                                $kept .= $pre . $bs . $tok . $rest;
                                $s = "";
                            }
                            next;
                        }
                        # \url{ or \href{ : copy through balanced closing brace.
                        my $depth = 1;
                        my $end = -1;
                        for (my $i = 0; $i < length($rest); $i++) {
                            my $c = substr($rest, $i, 1);
                            if ($c eq "\\" && $i + 1 < length($rest)) { $i++; next; }
                            if ($c eq "{") { $depth++; }
                            elsif ($c eq "}") {
                                $depth--;
                                if ($depth == 0) { $end = $i; last; }
                            }
                        }
                        if ($end >= 0) {
                            $kept .= $pre . $bs . $tok . substr($rest, 0, $end + 1);
                            $s = substr($rest, $end + 1);
                        } else {
                            $kept .= $pre . $bs . $tok . $rest;
                            $s = "";
                        }
                    } else {
                        $kept .= $s;
                        $s = "";
                    }
                }

                if ($comment_cut) {
                    $out .= $kept;
                    $eat_indent = 1;
                } else {
                    $out .= $kept . ($has_nl ? "\n" : "");
                }
            }
            return $out;
        }

        sub normalize_prose_chunk {
            my ($chunk, $strip) = @_;
            $chunk = strip_tex_comments_chunk($chunk) if $strip;
            my @paragraphs = split /\n[ \t]*\n[ \t\n]*/, $chunk;
            my @out;
            for my $p (@paragraphs) {
                # Protect inline \verb<d>...<d> spans from whitespace collapse.
                my @verbs;
                $p =~ s{(?<!\\)((?:\\\\)*)(\\verb[*]?([^\*a-zA-Z\s]).*?\3)}{
                    my $id = scalar(@verbs);
                    push @verbs, $2;
                    "$1\x01VERB${id}\x01";
                }ge;
                $p =~ s/\s+/ /g;
                $p =~ s/^ //;
                $p =~ s/ $//;
                $p =~ s/\x01VERB(\d+)\x01/$verbs[$1]/g;
                push @out, $p;
            }
            return join("\n\n", @out);
        }

        # Split document into alternating normal chunks and verbatim environments.
        my @parts;
        my $pos = 0;
        while ($text =~ /(?<!\\)((?:\\\\)*)(\\begin[ \t]*\{[ \t]*($verb_envs)[ \t]*\})/g) {
            my $match_start = $-[0] + length($1);
            my $env = $3;
            my $body_start = $+[0];
            my $end_re = qr/\\end[ \t]*\{[ \t]*\Q$env\E[ \t]*\}/;
            if (substr($text, $body_start) =~ /$end_re/g) {
                my $block_end = $body_start + $+[0];
                my $before = substr($text, $pos, $match_start - $pos);
                push @parts, normalize_prose_chunk($before, $strip_comments);
                push @parts, "\x00VERB_BLOCK\x00" . substr($text, $match_start, $block_end - $match_start) . "\x00END_VERB_BLOCK\x00";
                $pos = $block_end;
                pos($text) = $block_end;
            } else {
                last;
            }
        }
        push @parts, normalize_prose_chunk(substr($text, $pos), $strip_comments);
        print join("", @parts);
    ' "${file}" "${strip_comments}"
}

if [[ "${CHECK_EQUIV}" == true ]]; then
    [[ -z "${TARGETS}" ]] || fail "--check-equiv takes exactly two file paths (ORIG NEW) and no extra targets."
    [[ -f "${EQUIV_ORIG}" && -r "${EQUIV_ORIG}" ]] || fail "Cannot read file: ${EQUIV_ORIG}"
    [[ -f "${EQUIV_NEW}" && -r "${EQUIV_NEW}" ]] || fail "Cannot read file: ${EQUIV_NEW}"
    if [[ "$(normalized "${EQUIV_ORIG}" 1)" == "$(normalized "${EQUIV_NEW}" 1)" ]]; then
        log "ok: typeset text is equivalent (${EQUIV_ORIG} vs ${EQUIV_NEW})."
        exit 0
    else
        log "DIFF: typeset text differs between ${EQUIV_ORIG} and ${EQUIV_NEW}."
        exit 1
    fi
fi

command -v latexindent >/dev/null 2>&1 || \
    fail "latexindent not found. It ships with TeX Live and MacTeX; install it, or install the Perl script from https://github.com/cmhughes/latexindent.pl. No script here installs anything (conventions §3.5)."
[[ -f "${CONFIG}" ]] || \
    fail "no .latexindent.yaml at the repository root — the line-break rule has no definition to apply."

# A tree whose bytes are somebody else's or editable/generated figure sources.
# Matched on the canonical repository-relative path, so it holds however the
# path was spelled on the command line (including through symlinks).
is_protected() {
    local p="$1"
    while [[ "${p}" == ./* ]]; do p="${p#./}"; done
    case "${p%/}/" in
        manus/stys/*|manus/figs/srcs/*|cycls/*/template/*) return 0 ;;
    esac
    return 1
}

# Resolve symlinks on the file or directory itself so a symlink inside
# manus/secs/ pointing into manus/stys/ or outside ROOT_DIR cannot bypass
# is_protected() or the repository boundary check.
resolve_real_path() {
    local p="$1" target dir base depth=0
    while [[ -L "${p}" ]]; do
        (( depth < 40 )) || fail "Too many symlink levels: $1"
        dir="$(cd -P -- "$(dirname -- "${p}")" 2>/dev/null && pwd -P)" || fail "No such path: $1"
        target="$(readlink "${p}")" || fail "Cannot read symlink: $1"
        if [[ "${target}" == /* ]]; then
            p="${target}"
        else
            p="${dir%/}/${target}"
        fi
        depth=$((depth + 1))
    done
    if [[ -d "${p}" ]]; then
        cd -P -- "${p}" 2>/dev/null && pwd -P
    else
        dir="$(dirname -- "${p}")"
        base="$(basename -- "${p}")"
        [[ "${base}" != "." && "${base}" != ".." ]] || return 1
        dir="$(cd -P -- "${dir}" 2>/dev/null && pwd -P)" || return 1
        printf '%s/%s\n' "${dir%/}" "${base}"
    fi
}

# A canonical repository-relative path for anything the caller spells:
# absolute, relative to the current directory, symlink, file, or directory.
relative_to_root() {
    local arg="$1" abs
    abs="$(resolve_real_path "${arg}")" || fail "No such path: ${arg}"
    case "${abs}" in
        "${ROOT_DIR}"/*) printf '%s' "${abs#"${ROOT_DIR}"/}" ;;
        "${ROOT_DIR}")   printf '%s' "." ;;
        *) fail "Outside this repository: ${arg}" ;;
    esac
}

# Repository-relative *.tex under one canonical path, one per line. Optional $2
# limits find's -maxdepth (used for top-level manus/figs/*.tex).
expand_target() {
    local rel="$1" maxdepth="${2:-}" abs path
    if [[ "${rel}" == "." ]]; then
        abs="${ROOT_DIR}"
    else
        abs="${ROOT_DIR}/${rel}"
    fi
    if [[ -d "${abs}" ]]; then
        if [[ -n "${maxdepth}" ]]; then
            find "${abs}" -maxdepth "${maxdepth}" -type f -name '*.tex' 2>/dev/null | LC_ALL=C sort
        else
            find "${abs}" -type f -name '*.tex' 2>/dev/null | LC_ALL=C sort
        fi | while IFS= read -r path; do
            [[ "${path}" == "${ROOT_DIR}"/* ]] || continue
            path="${path#"${ROOT_DIR}"/}"
            while [[ "${path}" == ./* ]]; do path="${path#./}"; done
            case "${path}" in
                ..|../*|*/..|*/../*) continue ;;
            esac
            printf '%s\n' "${path}"
        done
    elif [[ -f "${abs}" ]]; then
        while [[ "${rel}" == ./* ]]; do rel="${rel#./}"; done
        case "${rel}" in
            ..|../*|*/..|*/../*) fail "Outside this repository: ${rel}" ;;
        esac
        printf '%s\n' "${rel}"
    fi
}

# ---- the file list ----------------------------------------------------------
FILES=""
if [[ -z "${TARGETS}" ]]; then
    DEFAULT_MAIN="${STAGE_MAIN:-$(stage_env_value STAGE_MAIN "${ROOT_DIR}/.env")}"
    if [[ -n "${DEFAULT_MAIN}" ]]; then
        [[ "${DEFAULT_MAIN}" == /* ]] || DEFAULT_MAIN="${ROOT_DIR}/${DEFAULT_MAIN}"
        if [[ -f "${DEFAULT_MAIN}" ]]; then
            main_abs="$(resolve_real_path "${DEFAULT_MAIN}" 2>/dev/null || true)"
            if [[ -n "${main_abs}" && "${main_abs}" == "${ROOT_DIR}"/* ]]; then
                main_rel="${main_abs#"${ROOT_DIR}"/}"
                if ! is_protected "${main_rel}"; then
                    FILES="${FILES}${main_rel}
"
                fi
            fi
        fi
    fi
    for t in "manus/main.tex" "manus/secs" "manus/tabs"; do
        FILES="${FILES}$(expand_target "${t}")
"
    done
    FILES="${FILES}$(expand_target "manus/figs" 1)
"
else
    while IFS= read -r arg; do
        [[ -n "${arg}" ]] || continue
        rel="$(relative_to_root "${arg}")"
        case "${rel}" in
            ..|../*|*/..|*/../*) fail "Outside this repository: ${arg}" ;;
        esac
        # Named explicitly, a protected path is refused rather than skipped: the
        # caller asked for something this script must not do.
        if is_protected "${rel}"; then
            fail "${rel} is a protected template or figure-source path (conventions §10.4) and is never reformatted."
        fi
        [[ -e "${ROOT_DIR}/${rel}" ]] || fail "No such path: ${arg}"
        FILES="${FILES}$(expand_target "${rel}")
"
    done <<< "${TARGETS}"
fi

# Drop blanks, protected trees, and duplicates, keeping the order stable.
KEPT=""
while IFS= read -r rel; do
    [[ -n "${rel}" ]] || continue
    is_protected "${rel}" && continue
    case "
${KEPT}" in
        *"
${rel}
"*) continue ;;
    esac
    KEPT="${KEPT}${rel}
"
done <<< "${FILES}"
FILES="${KEPT}"

if [[ -z "${FILES}" ]]; then
    log "note: no .tex files to format."
    exit 0
fi

# ---- CJK paragraph protection -----------------------------------------------
# Hand-split CJK paragraphs must not be collapsed by latexindent's
# removeSentenceLineBreaks. Mask each CJK paragraph as a comment token before
# running latexindent, then restore it byte-for-byte.
mask_cjk_paragraphs() {
    local file="$1" store="$2"
    perl -0777 -MEncode -e '
        use strict;
        use warnings;

        my ($file, $store) = @ARGV;
        open my $fh, "<:raw", $file or die "Cannot read $file: $!\n";
        local $/;
        my $raw = <$fh>;
        close $fh;
        $raw = "" unless defined $raw;

        my $text;
        eval { $text = Encode::decode("UTF-8", $raw, Encode::FB_CROAK); 1 } or exit 0;
        # Fast path: no CJK ideographs or CJK/fullwidth punctuation in the file.
        exit 0 unless $text =~ /[\p{Script=Han}\x{3000}-\x{303F}\x{FF00}-\x{FFEF}]/;

        my @tokens = split /(\r?\n[ \t]*\r?\n[ \t\r\n]*)/, $text;
        my @saved;
        my $changed = 0;

        for (my $i = 0; $i < @tokens; $i += 2) {
            my $para = $tokens[$i];
            next unless defined $para && length($para);
            my $prose = join("\n", map { my $l = $_; $l =~ s/(?<!\\)(?:\\\\)*%.*$//; $l } split(/\r?\n/, $para));
            if ($prose =~ /[\p{Script=Han}\x{3000}-\x{303F}\x{FF00}-\x{FFEF}]/) {
                my $idx = scalar(@saved);
                push @saved, Encode::encode("UTF-8", $para);
                $tokens[$i] = "% STAGE_FMT_CJK_BLOCK_${idx}";
                $changed = 1;
            }
        }
        exit 0 unless $changed;

        open my $sfh, ">:raw", $store or die "Cannot write $store: $!\n";
        for my $i (0 .. $#saved) {
            print $sfh "===BLOCK:$i===\n", $saved[$i], "\n===ENDBLOCK:$i===\n";
        }
        close $sfh;

        open my $out, ">:raw", $file or die "Cannot write $file: $!\n";
        print $out Encode::encode("UTF-8", join("", @tokens));
        close $out;
    ' "${file}" "${store}"
}

restore_cjk_paragraphs() {
    local file="$1" store="$2"
    [[ -f "${store}" ]] || return 0
    perl -0777 -e '
        use strict;
        use warnings;

        my ($file, $store) = @ARGV;
        open my $sfh, "<:raw", $store or die "Cannot read $store: $!\n";
        local $/;
        my $sraw = <$sfh>;
        close $sfh;

        my %blocks;
        while ($sraw =~ /===BLOCK:(\d+)===\n(.*?)\n===ENDBLOCK:\1===\n/sg) {
            $blocks{$1} = $2;
        }

        open my $fh, "<:raw", $file or die "Cannot read $file: $!\n";
        my $raw = <$fh>;
        close $fh;

        $raw =~ s/^[ \t]*% STAGE_FMT_CJK_BLOCK_(\d+)[ \t]*$/exists $blocks{$1} ? $blocks{$1} : $&/gem;

        open my $out, ">:raw", $file or die "Cannot write $file: $!\n";
        print $out $raw;
        close $out;
    ' "${file}" "${store}"
}

# Each line trimmed, with every whitespace run inside it collapsed to one space:
# where the lines break, and nothing else.
line_shape() {
    perl -pe 's/\r$//; s/^[ \t]+//; s/[ \t]+$//; s/[ \t]+/ /g' "$1"
}

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

DRIFT=""
UNSAFE=""
BROKE=""
CHANGED=0
CLEAN=0

while IFS= read -r rel; do
    [[ -n "${rel}" ]] || continue
    src="${ROOT_DIR}/${rel}"
    cand="${WORK}/$(printf '%s' "${rel}" | tr '/' '_')"
    cjk_store="${cand}.cjk"
    rm -f "${cjk_store}"
    cp "${src}" "${cand}"

    mask_cjk_paragraphs "${cand}" "${cjk_store}"

    # latexindent's own regexes make Perl warn about experimental lookbehind on
    # every run; that noise is not this script's to relay.
    if ! latexindent -m -l="${CONFIG}" -s -w -c "${WORK}" -g "${WORK}/indent.log" \
        "${cand}" >/dev/null 2>&1; then
        BROKE="${BROKE}${rel}
"
        continue
    fi

    restore_cjk_paragraphs "${cand}" "${cjk_store}"

    # Indentation and column padding are not line breaks: a file whose lines
    # break where the rule wants them is clean, and keeps its bytes.
    if cmp -s "${src}" "${cand}" || [[ "$(line_shape "${src}")" == "$(line_shape "${cand}")" ]]; then
        CLEAN=$(( CLEAN + 1 ))
        continue
    fi

    # Both raw-token (0) and comment-stripped TeX (1) forms must agree:
    # (0) protects comment placement and brace-edge spaces; (1) catches code
    # swallowed onto a `%` comment line or a comment dropping a newline.
    if [[ "$(normalized "${src}" 0)" != "$(normalized "${cand}" 0)" ]] || \
       [[ "$(normalized "${src}" 1)" != "$(normalized "${cand}" 1)" ]]; then
        UNSAFE="${UNSAFE}${rel}
"
        continue
    fi

    if [[ "${CHECK}" == true ]]; then
        DRIFT="${DRIFT}${rel}
"
    else
        cp "${cand}" "${src}"
        CHANGED=$(( CHANGED + 1 ))
    fi
done <<< "${FILES}"

# ---- verdict ----------------------------------------------------------------
show() {
    printf '%s' "$1" | sed '/^$/d; s/^/      /'
}

count() {
    printf '%s' "$1" | sed '/^$/d' | wc -l | tr -d '[:space:]'
}

STATUS=0

if [[ -n "${BROKE}" ]]; then
    log "warn: latexindent failed on $(count "${BROKE}") file(s), left untouched:"
    show "${BROKE}"
    log "      reproduce with: latexindent -m -l=.latexindent.yaml -s <file>"
    STATUS=4
fi

if [[ -n "${UNSAFE}" ]]; then
    log "REFUSED: $(count "${UNSAFE}") file(s) whose reformat would have changed the typeset text — left untouched:"
    show "${UNSAFE}"
    log "      a closing } or ] alone on its line (an argument spelled over several lines, or a sentence and its '}' split by an earlier fmt.sh) goes at the end of the line above, by hand, in place of the bare % that ends it if there is one, which only ate that line end; keep a % after the closer only if its own line ended in one ('}%')."
    log "      a '{%' group around running prose ('\\mbox{%', 'the first result%', '}') is refused however it is split, since latexindent joins the sentence: write it on one line without the % ('\\mbox{the first result}'), by hand."
    log "      a sentence that follows a closing } on its line ('\\todo{...} The end.', or '\\emph{One thing.} here. The end.') goes on a line of its own, by hand."
    log "      a '%' glued to the end of a sentence ('good.% note', or 'good.\\footnote{...}% note') eats the space before the next line's sentence, which the split puts back: move the comment to a line of its own, by hand, a fix that does add that space to the PDF."
    log "      fix lowercase abbreviations before a word with a tie ('et al.~', 'Fig.~'; 'et al.\\ ' is kept whole too), then run again."
    if (( STATUS == 0 )); then STATUS=2; fi
fi

# The all-clear is only that when nothing was refused: a file left untouched is
# not a file that reads one sentence per line.
if [[ "${CHECK}" == true ]]; then
    if [[ -n "${DRIFT}" ]]; then
        log "$(count "${DRIFT}") file(s) are not one sentence per line:"
        show "${DRIFT}"
        log "      fix with: bash execs/scpts/fmt.sh"
        if (( STATUS == 0 )); then STATUS=1; fi
    elif [[ -z "${UNSAFE}${BROKE}" ]]; then
        log "ok: ${CLEAN} file(s) already read one sentence per line."
    fi
elif (( CHANGED > 0 )); then
    log "reformatted ${CHANGED} file(s); ${CLEAN} already clean."
elif [[ -z "${UNSAFE}${BROKE}" ]]; then
    log "ok: ${CLEAN} file(s) already read one sentence per line."
fi

exit "${STATUS}"
