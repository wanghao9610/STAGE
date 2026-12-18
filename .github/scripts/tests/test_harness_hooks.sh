#!/usr/bin/env bash
# STAGE harness hook execution regression suite (memory, commit guard, involve gate, bash gate, model-id provenance).
set -uo pipefail
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
cd "${ROOT_DIR}" || exit 1
CONV_EN="docs/mds/stage-workflow/writing-workflow-conventions.md"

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

FAILURES=0
fail() { printf 'FAIL  %s\n' "$*"; FAILURES=$(( FAILURES + 1 )); }
note() { printf 'ok    %s\n' "$*"; }
section() { printf '\n== %s ==\n' "$*"; }

hook_errors=0
section "Harness hook execution"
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
    cat > "${guard_dir}/cases.txt" <<'CASES'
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
    while IFS= read -r err; do
        [[ -n "${err}" ]] || continue
        fail "${err}"
        guard_errors=1
        hook_errors=1
    done < <(perl -MJSON::PP=encode_json,decode_json -MFile::Temp=tempdir -MPOSIX -e '
my $cases_file = shift @ARGV;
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

open my $cfh, "<", $cases_file or die "open $cases_file: $!";
my @cases = <$cfh>;
close $cfh;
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
' "${guard_dir}/cases.txt" "${guard_dir}" "${GUARDS[@]}")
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

    # Multi-agent /swarm, /teamwork, and single-wrapper involve=low resolution over INVOLVE=medium.
    printf 'INVOLVE=medium\n' > "${edit_dir}/.env"
    swarm_errors=0
    printf '%s\n' '{"type":"USER_INPUT","content":"<USER_REQUEST>\n/swarm /stage-auto draft 01 involve=low\n</USER_REQUEST>"}' > "${edit_dir}/agy_swarm.jsonl"
    out="$(perl -MJSON::PP=encode_json -e 'print encode_json({toolCall=>{name=>"write_file",args=>{Path=>$ARGV[0]}},transcriptPath=>$ARGV[1]})' "${edit_dir}/notes/claims.md" "${edit_dir}/agy_swarm.jsonl" \
        | bash "${edit_dir}/.agy/hooks/stage_involve_gate.sh" 2>/dev/null)"
    [[ "${out}" == *'auto_approve'* ]] || { fail "agy stage_involve_gate.sh did not auto_approve notes/claims.md under /swarm /stage-auto involve=low"; swarm_errors=1; hook_errors=1; }
    out="$(perl -MJSON::PP=encode_json -e 'print encode_json({toolCall=>{name=>"write_file",args=>{Path=>$ARGV[0]}},transcriptPath=>$ARGV[1]})' "${edit_dir}/mates/MANIFEST.md" "${edit_dir}/agy_swarm.jsonl" \
        | bash "${edit_dir}/.agy/hooks/stage_involve_gate.sh" 2>/dev/null)"
    [[ -z "${out}" ]] || { fail "agy stage_involve_gate.sh auto-approved mates/MANIFEST.md under /swarm /stage-auto involve=low"; swarm_errors=1; hook_errors=1; }
    printf '%s\n' '{"type":"USER_INPUT","content":"<USER_REQUEST>\n/teamwork next task\n</USER_REQUEST>"}' >> "${edit_dir}/agy_swarm.jsonl"
    out="$(perl -MJSON::PP=encode_json -e 'print encode_json({toolCall=>{name=>"write_file",args=>{Path=>$ARGV[0]}},transcriptPath=>$ARGV[1]})' "${edit_dir}/notes/claims.md" "${edit_dir}/agy_swarm.jsonl" \
        | bash "${edit_dir}/.agy/hooks/stage_involve_gate.sh" 2>/dev/null)"
    [[ -z "${out}" ]] || { fail "agy stage_involve_gate.sh did not reset to .env after /teamwork without involve="; swarm_errors=1; hook_errors=1; }

    printf '%s\n' '{"type":"user","message":{"content":"<command-name>/teamwork</command-name><command-args>draft 01 involve=low</command-args>"}}' > "${edit_dir}/claude_swarm.jsonl"
    out="$(perl -MJSON::PP=encode_json -e 'print encode_json({tool_name=>"Write",tool_input=>{file_path=>$ARGV[0]},transcript_path=>$ARGV[1]})' "${edit_dir}/notes/claims.md" "${edit_dir}/claude_swarm.jsonl" \
        | CLAUDE_PROJECT_DIR="${edit_dir}" bash .claude/hooks/stage_involve_gate.sh 2>/dev/null)"
    [[ "${out}" == *'"allow"'* ]] || { fail "claude stage_involve_gate.sh did not allow notes/claims.md under /teamwork involve=low"; swarm_errors=1; hook_errors=1; }
    out="$(perl -MJSON::PP=encode_json -e 'print encode_json({tool_name=>"Write",tool_input=>{file_path=>$ARGV[0]},transcript_path=>$ARGV[1]})' "${edit_dir}/mates/MANIFEST.md" "${edit_dir}/claude_swarm.jsonl" \
        | CLAUDE_PROJECT_DIR="${edit_dir}" bash .claude/hooks/stage_involve_gate.sh 2>/dev/null)"
    [[ -z "${out}" ]] || { fail "claude stage_involve_gate.sh allowed mates/MANIFEST.md under /teamwork involve=low"; swarm_errors=1; hook_errors=1; }

    printf '%s\n' '{"type":"event_msg","payload":{"type":"user_message","message":"/goal $stage-auto draft 01 involve=low"}}' > "${edit_dir}/codex_swarm.jsonl"
    out="$(perl -MJSON::PP=encode_json -e 'print encode_json({tool_name=>"apply_patch",tool_input=>{command=>"*** Begin Patch\n*** Update File: notes/claims.md\n*** End Patch\n"},transcript_path=>$ARGV[0]})' "${edit_dir}/codex_swarm.jsonl" \
        | (cd "${edit_dir}" && bash "${edit_dir}/.codex/hooks/stage_involve_gate.sh") 2>/dev/null)"
    [[ "${out}" == *'"allow"'* ]] || { fail "codex stage_involve_gate.sh did not allow notes/claims.md under /goal \$stage-auto involve=low"; swarm_errors=1; hook_errors=1; }

    printf '%s\n' '{"type":"user","message":{"parts":[{"text":"/swarm draft 01 involve=low"}]}}' > "${edit_dir}/qwen_swarm.jsonl"
    out="$(perl -MJSON::PP=encode_json -e 'print encode_json({tool_name=>"Write",tool_input=>{file_path=>$ARGV[0]},transcript_path=>$ARGV[1]})' "${edit_dir}/notes/claims.md" "${edit_dir}/qwen_swarm.jsonl" \
        | QWEN_PROJECT_DIR="${edit_dir}" bash .qwen/hooks/stage_involve_gate.sh 2>/dev/null)"
    [[ "${out}" == *'"allow"'* ]] || { fail "qwen stage_involve_gate.sh did not allow notes/claims.md under /swarm involve=low"; swarm_errors=1; hook_errors=1; }

    (( swarm_errors == 0 )) && note "the agy, claude, codex, and qwen edit gates resolve /swarm, /teamwork, and wrapped involve=low over .env, reset when omitted, and keep mates/ blocked"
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
    cat > "${gate_dir}/cases.txt" <<'CASES'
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
    while IFS= read -r err; do
        [[ -n "${err}" ]] || continue
        fail "${err}"
        gate_errors=1
        hook_errors=1
    done < <(perl -MJSON::PP=encode_json,decode_json -MFile::Temp=tempdir -MPOSIX -e '
my $cases_file = shift @ARGV;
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

open my $cfh, "<", $cases_file or die "open $cases_file: $!";
my @cases = <$cfh>;
close $cfh;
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
' "${gate_dir}/cases.txt" "${gate_dir}")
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

if (( FAILURES > 0 )); then
    printf '%d check(s) failed.\n' "${FAILURES}"
    exit 1
fi
printf 'PASS test_harness_hooks: all harness hook execution checks passed.\n'
