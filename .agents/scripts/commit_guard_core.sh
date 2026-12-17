#!/usr/bin/env bash
# Shared STAGE commit-guard rule body. Sourced by all nine harnesses'
# stage_commit_guard.sh thin adapters after each adapter sets `root` and `cmd`
# and defines `payload_cwd()` and `deny()`.
# Requires Bash 3.2; zero jq/Python dependency.

source "$(dirname -- "${BASH_SOURCE[0]}")/shell_heredoc.sh" || { echo "${0##*/}: cannot load .agents/scripts/shell_heredoc.sh; run execs/update.sh" >&2; exit 1; }

# 10 MB. No tex source, note, or bibliography comes near it; a build PDF or a
# raw figure export clears it easily.
STAGE_CG_SIZE_LIMIT=$((10 * 1024 * 1024))

# Paths over the limit, as a printable list; empty when none are. $1 is the
# checkout the command runs in. With no further argument, the staged blobs — a
# staged deletion records nothing, and a blob is sized as staged, not as the
# working tree now holds it; with pathspecs, the files `git add` would stage
# for them, read before the line runs, since this hook fires first — a superset
# of what a commit naming those paths takes from the working tree, which leaves
# untracked files out. Pathspecs resolve against that checkout.
stage__cg_staged_oversize() { # $1 = checkout directory, $2… = pathspecs
    local dir="$1" f size out=""
    shift
    while IFS= read -r -d '' f; do
        if [[ $# -gt 0 ]]; then
            [[ -f "${dir}/${f}" ]] || continue
            size="$(wc -c < "${dir}/${f}" 2>/dev/null)" || continue
        else
            size="$(git -C "${dir}" cat-file -s ":${f}" 2>/dev/null)" || continue
        fi
        size="${size//[[:space:]]/}"
        case "${size}" in ''|*[!0-9]*) continue ;; esac
        (( size > STAGE_CG_SIZE_LIMIT )) && out="${out:+${out}, }${f} ($((size / 1024 / 1024)) MB)"
    done < <(if [[ $# -gt 0 ]]; then
                 git -C "${dir}" ls-files -z --others --modified --exclude-standard -- "$@"
             else
                 git -C "${dir}" diff --cached --name-only --diff-filter=d -z
             fi 2>/dev/null)
    printf '%s' "${out}"
}

# A directory named relative to another, resolved; empty when it does not exist.
stage__cg_resolve_dir() { # $1 = base directory, $2 = path as written, quotes already shed
    local d="$2"
    [[ -n "${d}" ]] || return 1
    case "${d}" in
        '~') d="${HOME:-}" ;;
        '~/'*) [[ -n "${HOME:-}" ]] && d="${HOME}/${d#\~/}" || return 1 ;;
        '~'*) return 1 ;;
        /*) ;;
        *) d="$1/${d}" ;;
    esac
    [[ -n "${d}" ]] || return 1
    (cd -- "${d}" 2>/dev/null && pwd -P)
}

# Whether a word a push names is a tag: spelled as one (`refs/tags/…`), or the
# name of a tag here. A `+` (force) prefix and a refspec's source side are
# dropped first — `:freeze/x` and `+HEAD:freeze/x` both name freeze/x.
stage__cg_names_tag() { # $1 = one word of a push command line
    local name="${1#+}"
    name="${name##*:}"
    [[ -n "${name}" ]] || return 1
    case "${name}" in
        refs/tags/*|tags/*|freeze/*) return 0 ;;
        # A wildcard over the whole of refs/ reaches every tag.
        refs/\**) return 0 ;;
        refs/*) return 1 ;;
    esac
    [[ -n "$(git -C "${git_dir:-${root}}" tag -l -- "${name}" 2>/dev/null)" ]]
}

# Whether a pathspec names the whole tree or current directory, normalizing
# repeated slashes, `././` chains, `:/`, and `:(top)` magic prefixes.
stage__cg_is_blanket_pathspec() { # $1 = pathspec word (quotes already shed)
    local p="$1" magic=""
    [[ -n "${p}" ]] || return 1
    if [[ "${p}" == ':('*')'* ]]; then
        magic="${p#:(}"
        magic="${magic%%)*}"
        p="${p#*)}"
        case ",${magic}," in *,exclude,*|*,!*,*) return 1 ;; esac
        [[ -z "${p}" ]] && return 0
    elif [[ "${p}" == ':/'* ]]; then
        p="${p#:/}"
        [[ -z "${p}" ]] && return 0
    fi
    [[ "${p}" == /* ]] && return 1
    while [[ "${p}" == *//* ]]; do p="${p//\/\///}"; done
    while [[ "${p}" == ./* ]]; do p="${p#./}"; done
    while [[ "${p}" == */ || "${p}" == */. ]]; do
        p="${p%/}"
        p="${p%/.}"
    done
    case "${p}" in
        ''|.|'*'|'**') return 0 ;;
    esac
    return 1
}

# Split one shell segment into unquoted words (`tok`) and raw tokens (`raw`),
# honoring single quotes, double quotes, ANSI-C $'…', and backslashes so quoted
# filenames with spaces and `-C "/dir with spaces"` stay intact.
stage__cg_parse_words() { # $1 = segment; populates caller's tok=() and raw=()
    local s="$1" i=0 n=${#1} c nxt q="" w="" r="" in_word=0
    tok=()
    raw=()
    if [[ "${s}" != *[\'\"\\]* ]]; then
        read -ra tok <<< "${s}"
        raw=(${tok[@]+"${tok[@]}"})
        return 0
    fi
    while (( i < n )); do
        c="${s:i:1}"
        if [[ -z "${q}" ]]; then
            case "${c}" in
                ' '|$'\t'|$'\n'|$'\r')
                    if (( in_word )); then
                        tok+=("${w}"); raw+=("${r}")
                        w=""; r=""; in_word=0
                    fi
                    i=$((i + 1)); continue ;;
                "'")
                    q="'"; r+="${c}"; in_word=1; i=$((i + 1)); continue ;;
                '"')
                    q='"'; r+="${c}"; in_word=1; i=$((i + 1)); continue ;;
                '$')
                    if [[ "${s:i+1:1}" == "'" ]]; then
                        q="a"; r+="$'"; in_word=1; i=$((i + 2)); continue
                    elif [[ "${s:i+1:1}" == '"' ]]; then
                        q='"'; r+='$"'; in_word=1; i=$((i + 2)); continue
                    fi ;;
                '\')
                    in_word=1
                    r+="${c}"
                    if (( i + 1 < n )); then
                        i=$((i + 1))
                        w+="${s:i:1}"; r+="${s:i:1}"
                    fi
                    i=$((i + 1)); continue ;;
            esac
            w+="${c}"; r+="${c}"; in_word=1; i=$((i + 1))
        elif [[ "${q}" == "'" ]]; then
            r+="${c}"
            if [[ "${c}" == "'" ]]; then q=""
            else w+="${c}"; fi
            i=$((i + 1))
        elif [[ "${q}" == "a" ]]; then
            r+="${c}"
            if [[ "${c}" == "'" ]]; then
                q=""
            elif [[ "${c}" == '\' && $((i + 1)) -lt n ]]; then
                i=$((i + 1))
                c="${s:i:1}"
                r+="${c}"
                case "${c}" in
                    n) w+=$'\n' ;;
                    t) w+=$'\t' ;;
                    r) w+=$'\r' ;;
                    *) w+="${c}" ;;
                esac
            else
                w+="${c}"
            fi
            i=$((i + 1))
        else
            r+="${c}"
            if [[ "${c}" == '"' ]]; then
                q=""
            elif [[ "${c}" == '\' && $((i + 1)) -lt n ]]; then
                nxt="${s:i+1:1}"
                case "${nxt}" in
                    '"'|'\'|'$'|'`')
                        i=$((i + 1)); w+="${nxt}"; r+="${nxt}" ;;
                    *)
                        w+="${c}" ;;
                esac
            else
                w+="${c}"
            fi
            i=$((i + 1))
        fi
    done
    if (( in_word )); then
        tok+=("${w}"); raw+=("${r}")
    fi
}

# Run the commit guard over `cmd` in `root`, calling the adapter's
# `payload_cwd()` and `deny()` when a declined command is found.
stage_commit_guard_run() {
    case "${cmd}" in
        *g*i*t*) ;;
        *) return 0 ;;
    esac

    # A heredoc body is data, not commands: a commit message's line that reads
    # like a declined git command is not that command.
    bodies=""
    strip_heredocs
    # A body fed to a shell (`bash <<'EOF'`, `cat <<EOF | sh`) is that shell's
    # commands, not data: when a shell stands in command position with no script
    # to run, the bodies are read as commands too.
    local feeds_shell='(^|[;&|(])[[:space:]]*([^[:space:];&|()]*/)?(ba|z)?sh([[:space:]]+-[A-Za-z]+)*[[:space:]]*(<<|[;&|)]|$)'
    [[ "${cmd//$'\n'/;}" =~ ${feeds_shell} ]] && cmd="${cmd}"$'\n'"${bodies}"
    # A backslash-newline continues the line, so `git push --delete origin \⏎ tag`
    # is one push — joined after the bodies are dropped, as bash_gate_core.sh does.
    local bsnl=$'\\\n'
    cmd="${cmd//"${bsnl}"/ }"

    # The checkout the line's git commands run in: the payload's working
    # directory, moved by each `cd` before them and by git's own -C, so a commit
    # in another checkout is sized there.
    local work_dir
    work_dir="$(payload_cwd)"
    work_dir="$(stage__cg_resolve_dir "${root}" "${work_dir:-.}")"
    [[ -n "${work_dir}" ]] || work_dir="${root}"

    local segment w prev dur reparse next_dir git_dir i j arg big cluster rest_f
    local after_dd want_v vq del force tags prune dry mirror has_repo start lease
    local paths staged worktree
    local -a tok=() raw=() add_paths=() commit_paths=() refs=()

    # One shell line can carry several commands, so each is read on its own:
    # `cd x && git add -A` and backtick substitutions `` `git add -A` `` are
    # split into their own segments, while git pathspec magic `:(top)` stays
    # intact across the `(` / `)` split.
    cmd="$(stage__protect_pathspec_magic "${cmd}")"
    while IFS= read -r segment; do
        segment="${segment//$'\x1d'/(}"
        segment="${segment//$'\x1e'/)}"
        stage__cg_parse_words "${segment}"
        [[ ${#tok[@]} -gt 0 ]] || continue

        # Walk past what runs a command without being one — an assignment
        # (`GIT_SEQUENCE_EDITOR=: git rebase -i`), a wrapper and the value its
        # option takes, a shell keyword, or `sh/bash/zsh -c "..."` / `eval "..."`.
        w=0
        prev=""
        dur=""
        reparse=0
        while [[ ${w} -lt ${#tok[@]} ]]; do
            case "${prev}:${tok[w]}" in
                sh:-c|bash:-c|zsh:-c|sh:-[A-Za-z]*c|bash:-[A-Za-z]*c|zsh:-[A-Za-z]*c)
                    if (( w + 1 < ${#tok[@]} && reparse < 5 )); then
                        reparse=$((reparse + 1))
                        stage__cg_parse_words "${tok[w + 1]}"
                        w=0; prev=""; dur=""
                        continue
                    fi
                    w=$((w + 1)); continue ;;
                env:-u|env:-C|nice:-n|exec:-a|time:-f|time:-o) w=$((w + 2)); continue ;;
                sudo:-[ugCDphrtTUR]|sudo:--user|sudo:--group|sudo:--host|sudo:--prompt|sudo:--chdir|sudo:--role|sudo:--type)
                    w=$((w + 2)); continue ;;
                xargs:-[IJLnPsEdaRS]|xargs:--max-args|xargs:--max-procs|xargs:--max-lines|xargs:--arg-file|xargs:--delimiter|xargs:--eof|xargs:--replace)
                    w=$((w + 2)); continue ;;
                timeout:-[sk]|timeout:--signal|timeout:--kill-after|stdbuf:-[ioe]) w=$((w + 2)); continue ;;
                sudo:--close-from|sudo:--command-timeout|sudo:--other-user|sudo:--chroot|doas:-[aCu]|caffeinate:-[tw])
                    w=$((w + 2)); continue ;;
            esac
            # timeout's duration is its first operand, not the command.
            if [[ "${prev}" == timeout && -z "${dur}" && "${tok[w]}" != -* ]]; then
                dur=1; w=$((w + 1)); continue
            fi
            case "${tok[w]}" in
                *=*|-*) w=$((w + 1)); continue ;;
            esac
            case "${tok[w]##*/}" in
                eval)
                    if (( w + 1 < ${#tok[@]} && reparse < 5 )); then
                        reparse=$((reparse + 1))
                        stage__cg_parse_words "${tok[*]:w+1}"
                        w=0; prev=""; dur=""
                        continue
                    fi
                    prev=eval; w=$((w + 1)) ;;
                env|command|exec|nohup|time|nice|sudo|doas|xargs|timeout|gtimeout|stdbuf|caffeinate|sh|bash|zsh|if|then|else|elif|do|while|until|'!'|'{')
                    prev="${tok[w]##*/}"; [[ "${prev}" == gtimeout ]] && prev=timeout; w=$((w + 1)) ;;
                *) break ;;
            esac
        done
        tok=("${tok[@]:w}")
        raw=("${raw[@]:w}")
        [[ ${#tok[@]} -gt 0 ]] || continue
        if [[ "${tok[0]}" == cd ]]; then
            next_dir="$(stage__cg_resolve_dir "${work_dir}" "${tok[1]:-${HOME:-.}}")"
            [[ -n "${next_dir}" ]] && work_dir="${next_dir}"
            continue
        fi
        case "${tok[0]}" in
            git|*/git) ;;
            *) continue ;;
        esac

        # Walk past git's own options — `git -C dir add` and attached
        # `git -C/dir add` both move `git_dir` before the subcommand.
        git_dir="${work_dir}"
        i=1
        while [[ ${i} -lt ${#tok[@]} ]]; do
            case "${tok[i]}" in
                -C)
                    next_dir="$(stage__cg_resolve_dir "${git_dir}" "${tok[i + 1]:-}")"
                    [[ -n "${next_dir}" ]] && git_dir="${next_dir}"
                    i=$((i + 2)) ;;
                -C?*)
                    next_dir="$(stage__cg_resolve_dir "${git_dir}" "${tok[i]#-C}")"
                    [[ -n "${next_dir}" ]] && git_dir="${next_dir}"
                    i=$((i + 1)) ;;
                -c|--git-dir|--work-tree|--namespace|--exec-path) i=$((i + 2)) ;;
                -*) i=$((i + 1)) ;;
                *) break ;;
            esac
        done
        [[ ${i} -lt ${#tok[@]} ]] || continue

        case "${tok[i]}" in
            add|stage)
                after_dd=0
                add_paths=()
                for ((j = i + 1; j < ${#tok[@]}; j++)); do
                    arg="${tok[j]}"
                    if (( ! after_dd )); then
                        case "${arg}" in
                            --) after_dd=1; continue ;;
                            -A|--al*|-u|--up*|--no-ignore-r*)
                                deny "STAGE conventions §1.1: a blanket add stages work this run did not do, and it sweeps in build litter, half-registered evidence, and the user's own uncommitted edits. Stage the paths this run wrote, by name." ;;
                            -f|--for|--forc|--force)
                                deny "STAGE conventions §1.2: a force-add puts a git-ignored path — .env, a build under wkdrs/ — into history. Stage a tracked path instead." ;;
                            --*) continue ;;
                            -*[Auf]*)
                                deny "STAGE conventions §1.1 and §1.2: this flag cluster carries a blanket or forced add. Stage the paths this run wrote, by name." ;;
                            -*) continue ;;
                        esac
                    fi
                    if stage__cg_is_blanket_pathspec "${arg}"; then
                        deny "STAGE conventions §1.1: a blanket add stages work this run did not do, and it sweeps in build litter, half-registered evidence, and the user's own uncommitted edits. Stage the paths this run wrote, by name."
                    fi
                    add_paths+=("${arg}")
                done
                if [[ ${#add_paths[@]} -gt 0 ]]; then
                    big="$(stage__cg_staged_oversize "${git_dir}" "${add_paths[@]}")"
                    [[ -n "${big}" ]] && \
                        deny "STAGE conventions §1.2: over 10 MB — ${big}. Builds and large assets belong in wkdrs/ or in mates/ by import, and clearing one back out of history needs a rewrite §1.3 forbids, so leave it unstaged."
                fi
                ;;
            commit)
                want_v=0; after_dd=0; vq=""
                commit_paths=()
                for ((j = i + 1; j < ${#tok[@]}; j++)); do
                    arg="${tok[j]}"
                    if [[ -n "${vq}" ]]; then
                        open_quote "${raw[j]}"
                        continue
                    fi
                    if (( after_dd )); then
                        if stage__cg_is_blanket_pathspec "${arg}"; then
                            deny "STAGE conventions §1.1: a commit naming the whole tree commits every tracked modification under it, including work this run did not do. Stage the paths this run wrote, by name, then commit without it."
                        fi
                        commit_paths+=("${arg}")
                        continue
                    fi
                    if (( want_v )); then
                        want_v=0
                        open_quote "${raw[j]}"
                        continue
                    fi
                    case "${arg}" in
                        --) after_dd=1 ;;
                        -m|--message|-F|--file|-t|--template|-C|--reuse-message|-c|--reedit-message|--fixup|--squash|--author|--date|--cleanup|--trailer|--pathspec-from-file|-U|--unified|--inter-hunk-context)
                            case "${raw[j]}" in
                                -*\"\"|-*\'\') ;;
                                *) want_v=1 ;;
                            esac ;;
                        --message=*|--file=*|--template=*|--reuse-message=*|--reedit-message=*|--fixup=*|--squash=*|--author=*|--date=*|--cleanup=*|--trailer=*|--pathspec-from-file=*|--unified=*|--inter-hunk-context=*)
                            open_quote "${raw[j]}" ;;
                        --am*)
                            deny "STAGE conventions §1.3: no history rewrites — the user owns the branch and the remote, and a freeze tag points at a commit that must not move. Make a new commit instead." ;;
                        --all)
                            deny "STAGE conventions §1.1: commit --all stages every tracked modification, including work this run did not do. Stage the paths this run wrote, by name, then commit without it." ;;
                        --*) ;;
                        -*)
                            # Only an a before the first value-taking letter is -a:
                            # -uall and -Sabc carry the letter inside their value.
                            cluster="${arg#-}"; cluster="${cluster%%[uSCcmFtU]*}"
                            [[ "${cluster}" == *a* ]] && \
                                deny "STAGE conventions §1.1: commit -a stages every tracked modification, including work this run did not do. Stage the paths this run wrote, by name, then commit without -a."
                            rest_f="${arg#-}"
                            rest_f="${rest_f#"${cluster}"}"
                            if [[ "${rest_f}" == [mFtCcU] ]]; then
                                case "${raw[j]}" in
                                    -*\"\"|-*\'\') ;;
                                    *) want_v=1 ;;
                                esac
                            elif [[ -n "${rest_f}" ]]; then
                                open_quote "${raw[j]}"
                            fi ;;
                        *)
                            if stage__cg_is_blanket_pathspec "${arg}"; then
                                deny "STAGE conventions §1.1: a commit naming the whole tree commits every tracked modification under it, including work this run did not do. Stage the paths this run wrote, by name, then commit without it."
                            fi
                            commit_paths+=("${arg}") ;;
                    esac
                done
                big="$(stage__cg_staged_oversize "${git_dir}")"
                [[ -n "${big}" ]] && \
                    deny "STAGE conventions §1.2: staged over 10 MB — ${big}. Builds and large assets belong in wkdrs/ or in mates/ by import, and clearing one back out of history needs a rewrite §1.3 forbids, so unstage it first."
                # A commit naming its paths (`commit -m x -- <paths>`, the form
                # §1.5 asks for) takes them from the working tree, staged or
                # not, so the index alone does not show what it commits.
                if [[ ${#commit_paths[@]} -gt 0 ]]; then
                    big="$(stage__cg_staged_oversize "${git_dir}" "${commit_paths[@]}")"
                    [[ -n "${big}" ]] && \
                        deny "STAGE conventions §1.2: over 10 MB — ${big}. A commit naming a path takes it from the working tree, staged or not. Builds and large assets belong in wkdrs/ or in mates/ by import, and clearing one back out of history needs a rewrite §1.3 forbids, so leave it out of the commit."
                fi
                ;;
            rebase)
                deny "STAGE conventions §1.3: no history rewrites — the user owns the branch and the remote." ;;
            filter-branch|filter-repo)
                deny "STAGE conventions §1.3: no history rewrites — the user owns the branch and the remote." ;;
            reset)
                for ((j = i + 1; j < ${#tok[@]}; j++)); do
                    case "${tok[j]}" in
                        --ha*)
                            deny "STAGE conventions §1.3: reset --hard discards uncommitted work, including anything the user had in the tree." ;;
                    esac
                done
                ;;
            push)
                # Pushing stays the user's and the prompt's, except where the push
                # deletes or moves a tag on the remote, which §1.4 closes as firmly
                # as a local `tag -d`: `--delete` of a tag, a `:<tag>` refspec, a
                # forced or `+` push of a tag, a forced or pruning `--tags` or tag
                # wildcard, and `--mirror`, which force-updates and prunes every
                # remote tag at once.
                del=0; force=0; tags=0; prune=0; want_v=0; dry=0; mirror=0; has_repo=0; vq=""
                refs=()
                for ((j = i + 1; j < ${#tok[@]}; j++)); do
                    arg="${tok[j]}"
                    if [[ -n "${vq}" ]]; then open_quote "${raw[j]}"; continue; fi
                    if (( want_v )); then want_v=0; open_quote "${raw[j]}"; continue; fi
                    case "${arg}" in
                        --repo) want_v=1; has_repo=1 ;;
                        --repo=*) has_repo=1; open_quote "${raw[j]}" ;;
                        -o|--push-option|--receive-pack|--exec) want_v=1 ;;
                        -o*|--push-option=*|--receive-pack=*|--exec=*) open_quote "${raw[j]}" ;;
                        --no-dr*) dry=0 ;;
                        -n|--dr*) dry=1 ;;
                        -d|--de*) del=1 ;;
                        # --force-if-includes forces nothing alone; a lease with a
                        # value forces only the ref it names.
                        --force-i*) ;;
                        --force-w*=*:*) lease="${arg#*=}"; stage__cg_names_tag "${lease%%:*}" && force=1 ;;
                        -f|--forc*) force=1 ;;
                        --ta*) tags=1 ;;
                        --pru*) prune=1 ;;
                        --m*) mirror=1 ;;
                        --*) ;;
                        -*) [[ "${arg}" == *d* ]] && del=1; [[ "${arg}" == *f* ]] && force=1; [[ "${arg}" == *n* ]] && dry=1 ;;
                        *) refs+=("${arg}") ;;
                    esac
                done
                # A dry run changes nothing on the remote.
                (( dry )) && continue
                (( mirror )) && \
                    deny "STAGE conventions §1.4: push --mirror force-updates and prunes every tag on the remote, and a freeze tag is the immutable record of what was submitted. Push the branch by name."
                [[ ${tags} -eq 1 && ( ${force} -eq 1 || ${prune} -eq 1 ) ]] && \
                    deny "STAGE conventions §1.4: a forced or pruning push of --tags moves or deletes tags on the remote, and a freeze tag is the immutable record of what was submitted. Push new tags without forcing."
                start=$(( has_repo ? 0 : 1 ))
                for ((j = start; j < ${#refs[@]}; j++)); do
                    arg="${refs[j]}"
                    # `tag <name>` names a tag, after the remote (if positional).
                    [[ ${j} -ge $((start + 1)) && "${refs[j - 1]}" == tag ]] || stage__cg_names_tag "${arg}" || continue
                    if [[ ${del} -eq 1 || "${arg}" == :* || ( ${prune} -eq 1 && "${arg}" == *'*'* ) ]]; then
                        deny "STAGE conventions §1.4: this push deletes a tag on the remote — ${arg} — and a freeze tag is the immutable record of what was submitted. Leave it in place."
                    fi
                    if [[ ${force} -eq 1 || "${arg}" == +* ]]; then
                        deny "STAGE conventions §1.4: a forced push of a tag moves it on the remote — ${arg} — and a freeze tag is the immutable record of what was submitted. Leave it where it is."
                    fi
                done
                ;;
            tag)
                for ((j = i + 1; j < ${#tok[@]}; j++)); do
                    arg="${tok[j]}"
                    case "${arg}" in
                        --) break ;;
                        -d|--del*)
                            deny "STAGE conventions §1.4: a freeze tag is the immutable record of what was submitted — no skill deletes one." ;;
                        -f|--forc|--force|--force=*)
                            deny "STAGE conventions §1.4: moving a tag rewrites what a submission record points at. Leave the freeze tag where it is." ;;
                        --*) ;;
                        -*[df]*)
                            deny "STAGE conventions §1.4: this flag cluster deletes or moves a tag, and a freeze tag is the immutable record of what was submitted." ;;
                    esac
                done
                ;;
            branch)
                for ((j = i + 1; j < ${#tok[@]}; j++)); do
                    arg="${tok[j]}"
                    case "${arg}" in
                        --) break ;;
                        -D)
                            deny "STAGE conventions §1.3: a force-deleted branch takes its unmerged commits with it, and the branch is the user's. A merged branch deletes with -d." ;;
                        -M)
                            deny "STAGE conventions §1.3: branch -M force-renames over an existing branch, rewriting where its history points. Use -m or pick a fresh branch name." ;;
                        -C)
                            deny "STAGE conventions §1.3: branch -C force-copies over an existing branch, rewriting where its history points. Use -c or pick a fresh branch name." ;;
                        -f|--forc|--force|--force=*)
                            deny "STAGE conventions §1.3: forcing a branch onto another commit rewrites where its history points. Create a new branch instead." ;;
                        --*) ;;
                        -*[DfMC]*)
                            deny "STAGE conventions §1.3: this flag cluster carries a forced branch delete, move, or copy. The user owns the branch." ;;
                    esac
                done
                ;;
            switch)
                for ((j = i + 1; j < ${#tok[@]}; j++)); do
                    arg="${tok[j]}"
                    case "${arg}" in
                        --) break ;;
                        -C|--force-c*)
                            deny "STAGE conventions §1.3: switch -C resets an existing branch to another commit — a history rewrite in effect. Pick a fresh branch name." ;;
                        -f|--forc|--force|--force=*|--dis*)
                            deny "STAGE conventions §1.3: a forced switch discards uncommitted work, including anything the user had in the tree." ;;
                        --*) ;;
                        -*[Cf]*)
                            deny "STAGE conventions §1.3: this flag cluster carries a forced switch or a branch reset. The user owns the branch." ;;
                    esac
                done
                ;;
            checkout)
                paths=0
                for ((j = i + 1; j < ${#tok[@]}; j++)); do
                    arg="${tok[j]}"
                    if stage__cg_is_blanket_pathspec "${arg}"; then
                        deny "STAGE conventions §1.3: a checkout of the whole tree discards uncommitted work, including anything the user had in the tree. Name the paths to restore."
                    fi
                    # After `--` every word is a path, never a flag.
                    [[ ${paths} -eq 1 ]] && continue
                    case "${arg}" in
                        --) paths=1 ;;
                        -B)
                            deny "STAGE conventions §1.3: checkout -B resets an existing branch to another commit — a history rewrite in effect. Pick a fresh branch name." ;;
                        -f|--for|--forc|--force|--force=*)
                            deny "STAGE conventions §1.3: a forced checkout discards uncommitted work, including anything the user had in the tree." ;;
                        --*) ;;
                        -*[fB]*)
                            deny "STAGE conventions §1.3: this flag cluster carries a forced checkout or a branch reset. The user owns the branch." ;;
                    esac
                done
                ;;
            restore)
                # Only unstaging (--staged without --worktree) leaves the tree alone.
                staged=0; worktree=0; paths=0; after_dd=0
                for ((j = i + 1; j < ${#tok[@]}; j++)); do
                    arg="${tok[j]}"
                    if stage__cg_is_blanket_pathspec "${arg}"; then
                        paths=1
                        continue
                    fi
                    (( after_dd )) && continue
                    case "${arg}" in
                        --) after_dd=1 ;;
                        -S|--st*) staged=1 ;;
                        -W|--wo*) worktree=1 ;;
                        --*) ;;
                        -*) [[ "${arg}" == *S* ]] && staged=1; [[ "${arg}" == *W* ]] && worktree=1 ;;
                    esac
                done
                [[ ${paths} -eq 1 && ( ${worktree} -eq 1 || ${staged} -eq 0 ) ]] && \
                    deny "STAGE conventions §1.3: restoring the whole working tree discards uncommitted work, including anything the user had in the tree. Name the paths to restore; restore --staged alone only unstages."
                ;;
            clean)
                for ((j = i + 1; j < ${#tok[@]}; j++)); do
                    case "${tok[j]}" in
                        --) break ;;
                        --for|--forc|--force|--force=*)
                            deny "STAGE conventions §2: git clean deletes untracked files for good — mates/ imports stage-evid-curator leaves uncommitted for the user (§1), and with -x .env." ;;
                        --*) ;;
                        -*f*)
                            deny "STAGE conventions §2: git clean deletes untracked files for good — mates/ imports stage-evid-curator leaves uncommitted for the user (§1), and with -x .env." ;;
                    esac
                done
                ;;
            stash)
                case "${tok[i + 1]:-}" in
                    drop|clear)
                        deny "STAGE conventions §1.5: a dropped stash is gone for good, and the user's own uncommitted work is what §1.5 sends there." ;;
                esac
                ;;
        esac
    done < <(printf '%s\n' "${cmd}" | tr ';&|()`' '\n\n\n\n\n\n')
    return 0
}
