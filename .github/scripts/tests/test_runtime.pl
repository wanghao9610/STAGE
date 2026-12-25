#!/usr/bin/env perl
# Local runtime regression fixtures for STAGE (core Perl 5 only; zero Python, zero CPAN, zero jq).
# Mirrors every test class and assertion formerly in .github/scripts/test_runtime.py.
#
# Usage:
#   perl .github/scripts/tests/test_runtime.pl [SuiteName ...]
#   perl .github/scripts/tests/test_runtime.pl BuildTests

use strict;
use warnings;
use utf8;

use Compress::Zlib ();
use Cwd qw(abs_path getcwd);
use Digest::SHA qw(sha256_hex);
use Encode qw(decode encode FB_DEFAULT);
use File::Basename qw(basename dirname);
use File::Copy qw(copy);
use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Temp qw(tempdir);
use JSON::PP qw(decode_json);
use POSIX qw(mkfifo strftime);
use Time::HiRes qw(stat utime time);

binmode STDOUT, ':encoding(UTF-8)';
binmode STDERR, ':encoding(UTF-8)';

my $ROOT   = abs_path(dirname(dirname(dirname(dirname(abs_path($0))))));
my $INPUTS = "$ROOT/.agents/skills/stage-clms-auditor/scripts/audit_inputs.pl";
my $SCAN   = "$ROOT/.agents/skills/stage-flow-status/scripts/scan.sh";

my @CLEANUP_DIRS;
my @CLEANUP_CHMODS;

END {
    for my $p (@CLEANUP_CHMODS) {
        chmod 0755, $p if -e $p;
    }
    for my $d (@CLEANUP_DIRS) {
        if (defined($d) && -d $d) {
            remove_tree($d, { error => \my $err });
        }
    }
}

sub today_iso {
    return strftime('%Y-%m-%d', localtime);
}

sub which_exe {
    my ($name, $path_str) = @_;
    $path_str = $ENV{PATH} // '' unless defined $path_str;
    for my $dir (split /:/, $path_str) {
        $dir = '.' if $dir eq '';
        my $cand = File::Spec->catfile($dir, $name);
        return $cand if -f $cand && -x $cand;
    }
    return undef;
}

sub read_bytes {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "cannot read $path: $!\n";
    local $/;
    my $data = <$fh>;
    close $fh;
    return defined($data) ? $data : '';
}

sub read_text {
    my ($path) = @_;
    return decode('UTF-8', read_bytes($path), FB_DEFAULT);
}

sub write_bytes {
    my ($path, $bytes) = @_;
    make_path(dirname($path));
    open my $fh, '>:raw', $path or die "cannot write $path: $!\n";
    print {$fh} $bytes;
    close $fh or die "cannot close $path: $!\n";
    return $path;
}

sub write_text {
    my ($path, $text) = @_;
    return write_bytes($path, encode('UTF-8', $text));
}

sub copy_file_preserve {
    my ($src, $dst) = @_;
    make_path(dirname($dst));
    if (-l $src) {
        my $target = readlink($src);
        unlink $dst if -e $dst || -l $dst;
        symlink($target, $dst) or die "symlink $dst -> $target: $!\n";
        return;
    }
    copy($src, $dst) or die "copy $src -> $dst: $!\n";
    my @st = CORE::stat($src);
    chmod($st[2] & 07777, $dst) if @st;
}

sub copy_tree {
    my ($src, $dst) = @_;
    make_path($dst);
    opendir my $dh, $src or die "opendir $src: $!\n";
    my @entries = grep { $_ ne '.' && $_ ne '..' } readdir($dh);
    closedir $dh;
    for my $e (@entries) {
        my $s = "$src/$e";
        my $d = "$dst/$e";
        if (-l $s) {
            copy_file_preserve($s, $d);
        } elsif (-d $s) {
            copy_tree($s, $d);
        } else {
            copy_file_preserve($s, $d);
        }
    }
}

sub run_proc {
    my (%opt) = @_;
    my $cmd     = $opt{cmd}     or die "missing cmd\n";
    my $cwd     = $opt{cwd}     // getcwd();
    my $env     = $opt{env}     // \%ENV;
    my $timeout = $opt{timeout} // 60;
    my $stdin   = $opt{stdin};

    my $tdir  = tempdir('stage-proc-XXXXXX', TMPDIR => 1, CLEANUP => 1);
    my $out_f = "$tdir/stdout";
    my $err_f = "$tdir/stderr";
    my $in_f;
    if (defined $stdin) {
        $in_f = "$tdir/stdin";
        write_text($in_f, $stdin);
    }

    my $pid = fork();
    die "fork failed: $!\n" unless defined $pid;
    if ($pid == 0) {
        chdir($cwd) or do { print STDERR "chdir $cwd failed: $!\n"; POSIX::_exit(127); };
        %ENV = %$env;
        if (defined $in_f) {
            open STDIN, '<', $in_f or POSIX::_exit(127);
        } else {
            open STDIN, '<', '/dev/null' or POSIX::_exit(127);
        }
        open STDOUT, '>', $out_f or POSIX::_exit(127);
        open STDERR, '>', $err_f or POSIX::_exit(127);
        { exec { $cmd->[0] } @$cmd; }
        print STDERR "exec $cmd->[0] failed: $!\n";
        POSIX::_exit(127);
    }

    my $timed_out = 0;
    eval {
        local $SIG{ALRM} = sub { $timed_out = 1; kill 'KILL', $pid; die "TIMEOUT\n"; };
        alarm($timeout);
        waitpid($pid, 0);
        alarm(0);
    };
    alarm(0);
    if ($timed_out) {
        waitpid($pid, 0);
        die "command timed out after ${timeout}s: @$cmd\n";
    }
    my $status = $?;
    my $rc     = ($status & 127) ? (128 + ($status & 127)) : ($status >> 8);
    my $stdout = -f $out_f ? read_text($out_f) : '';
    my $stderr = -f $err_f ? read_text($err_f) : '';
    if ($opt{check} && $rc != 0) {
        die "command failed (rc=$rc): @$cmd\nSTDOUT:\n$stdout\nSTDERR:\n$stderr\n";
    }
    return { rc => $rc, stdout => $stdout, stderr => $stderr };
}

# --- Assertion helpers ---
sub assert_true {
    my ($cond, $msg) = @_;
    die "Assertion failed: " . ($msg // 'expected true') . "\n" unless $cond;
}

sub assert_false {
    my ($cond, $msg) = @_;
    die "Assertion failed: " . ($msg // 'expected false') . "\n" if $cond;
}

sub assert_eq {
    my ($got, $want, $msg) = @_;
    if (!defined($got) || !defined($want) || $got ne $want) {
        my $g = defined($got)  ? "'$got'"  : 'undef';
        my $w = defined($want) ? "'$want'" : 'undef';
        die "Assertion failed: expected $w, got $g" . (defined($msg) ? "\n$msg" : '') . "\n";
    }
}

sub assert_num_eq {
    my ($got, $want, $msg) = @_;
    if (!defined($got) || $got != $want) {
        die "Assertion failed: expected $want, got " . (defined($got) ? $got : 'undef')
          . (defined($msg) ? "\n$msg" : '') . "\n";
    }
}

sub assert_in {
    my ($needle, $haystack, $msg) = @_;
    if (index($haystack // '', $needle) < 0) {
        die "Assertion failed: expected substring '$needle' not found"
          . (defined($msg) ? " ($msg)" : '') . "\n--- OUTPUT ---\n" . ($haystack // '') . "\n";
    }
}

sub assert_not_in {
    my ($needle, $haystack, $msg) = @_;
    if (index($haystack // '', $needle) >= 0) {
        die "Assertion failed: unexpected substring '$needle' found"
          . (defined($msg) ? " ($msg)" : '') . "\n--- OUTPUT ---\n" . ($haystack // '') . "\n";
    }
}

# --- Fixture object ---
sub new_fixture {
    my $base  = tempdir('stage-runtime-XXXXXX', TMPDIR => 1, CLEANUP => 0);
    push @CLEANUP_DIRS, $base;
    my $paper = "$base/paper";
    make_path($paper);
    my %env = %ENV;
    delete $env{$_} for qw(RESEARCH_HOME STAR_HOME STAGE_REPOSITORY STAGE_HARNESSES LATEX_ENGINE ANON);
    $env{GIT_CONFIG_GLOBAL}   = '/dev/null';
    $env{GIT_CONFIG_NOSYSTEM} = '1';
    return { base => $base, paper => $paper, env => \%env };
}

sub fx_write {
    my ($fx, $rel, $text) = @_;
    return write_text("$fx->{paper}/$rel", $text);
}

sub fx_copy {
    my ($fx, $rel) = @_;
    copy_file_preserve("$ROOT/$rel", "$fx->{paper}/$rel");
}

sub fx_run {
    my ($fx, $cmd_ref, %extra) = @_;
    return run_proc(
        cmd     => $cmd_ref,
        cwd     => $extra{cwd}     // $fx->{paper},
        env     => $extra{env}     // $fx->{env},
        timeout => $extra{timeout} // 60,
        check   => $extra{check}   // 0,
    );
}

sub fx_git {
    my ($fx, $args_ref, %extra) = @_;
    my $res = fx_run(
        $fx,
        [
            'git', '-c', 'core.hooksPath=/dev/null',
            '-c', 'user.name=STAGE Fixture',
            '-c', 'user.email=fixture@example.invalid',
            @$args_ref,
        ],
        cwd   => $extra{cwd} // $fx->{paper},
        check => 1,
    );
    (my $out = $res->{stdout}) =~ s/^\s+|\s+$//g;
    return $out;
}

# =====================================================================
# 1. ImportTests
# =====================================================================
sub setup_import_fx {
    my $fx = new_fixture();
    fx_copy($fx, 'execs/scpts/inputs.sh');
    fx_copy($fx, 'execs/scpts/import.sh');
    my $src = "$fx->{base}/source";
    make_path("$src/metds");
    fx_git($fx, ['init', '-q'], cwd => $src);
    write_text("$src/.gitignore", "wkdrs/\n");
    write_text("$src/metds/evaluation.md", "Synthetic fixture: 42\n");
    fx_git($fx, ['add', '--', '.gitignore', 'metds/evaluation.md'], cwd => $src);
    fx_git($fx, ['commit', '-qm', 'fixture', '--', '.gitignore', 'metds/evaluation.md'], cwd => $src);
    $fx->{source} = $src;
    $fx->{head}   = fx_git($fx, ['rev-parse', 'HEAD'], cwd => $src);
    return $fx;
}

sub import_source {
    my ($fx) = @_;
    my $res = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--source', $fx->{source}, '--slug', 'fixture']);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    return read_text("$fx->{paper}/mates/MANIFEST.md");
}

sub import_test_committed_source_records_clean_commit {
    my $fx = setup_import_fx();
    my $mf = import_source($fx);
    assert_in("- source-commit: $fx->{head}\n", $mf);
    assert_not_in("$fx->{head}-dirty", $mf);
}

sub import_test_ignored_output_is_dirty_in_preview_and_import {
    my $fx     = setup_import_fx();
    my $target = "$fx->{source}/wkdrs/results/result.md";
    write_text($target, "Synthetic ignored result: 43\n");
    my $preview = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--source', $fx->{source}, '--diff']);
    assert_num_eq($preview->{rc}, 2, $preview->{stdout} . $preview->{stderr});
    assert_in("$fx->{head}-dirty", $preview->{stdout});
    assert_false(-e "$fx->{paper}/mates", 'preview must not create mates/');
    my $mf = import_source($fx);
    assert_in("- source-commit: $fx->{head}-dirty\n", $mf);
    assert_in(sha256_hex(read_bytes($target)), $mf);
}

sub import_test_untracked_and_modified_sources_remain_dirty {
    my $fx = setup_import_fx();
    for my $name ('metds/dataset.md', 'metds/evaluation.md') {
        write_text("$fx->{source}/$name", "Changed synthetic input\n");
        assert_in("$fx->{head}-dirty", import_source($fx), "name=$name");
    }
}

sub import_test_bare_diff_and_tamper_detection {
    my $fx = setup_import_fx();
    import_source($fx);
    my $clean = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--diff']);
    assert_num_eq($clean->{rc}, 0, $clean->{stdout} . $clean->{stderr});
    assert_not_in('tampered', $clean->{stdout});
    write_text("$fx->{paper}/mates/fixture/metds/evaluation.md", "Hand-edited in place\n");
    my $tampered = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--diff']);
    assert_num_eq($tampered->{rc}, 2, $tampered->{stdout} . $tampered->{stderr});
    assert_in('tampered', $tampered->{stdout});
}

sub import_test_manual_entries_preserved_across_reimport {
    my $fx          = setup_import_fx();
    import_source($fx);
    my $manual_file = fx_write($fx, 'mates/manual/hand.md', "Hand-dropped result: 99\n");
    my $manual_sha  = sha256_hex(read_bytes($manual_file));
    my $today       = today_iso();
    my $mf_path     = "$fx->{paper}/mates/MANIFEST.md";
    write_text($mf_path, read_text($mf_path) . "\n## manual/hand.md\n- source-type: manual\n- sha256: $manual_sha\n- imported: $today\n");
    my $refreshed = import_source($fx);
    assert_in("## manual/hand.md\n", $refreshed);
    assert_in("- sha256: $manual_sha\n", $refreshed);
}

sub import_test_invalid_slug_rejected {
    my $fx = setup_import_fx();
    for my $bad_slug ('../escape', 'bad slug', '') {
        my $res = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--source', $fx->{source}, '--slug', $bad_slug]);
        assert_num_eq($res->{rc}, 1, "slug=$bad_slug " . $res->{stdout} . $res->{stderr});
        assert_false(-e "$fx->{paper}/mates", "slug=$bad_slug must not create mates");
    }
}

sub import_test_verify_offline_reports_all_five_states {
    my $fx          = setup_import_fx();
    import_source($fx);
    my $manual_file = fx_write($fx, 'mates/manual/hand.md', "Manual metric: 77\n");
    my $manual_sha  = sha256_hex(read_bytes($manual_file));
    my $mf_path     = "$fx->{paper}/mates/MANIFEST.md";
    write_text($mf_path, read_text($mf_path) . "\n## manual/hand.md\n- source-type: manual\n- sha256: $manual_sha\n- imported: 2026-01-05\n");

    remove_tree($fx->{source});
    my $clean = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--verify']);
    assert_num_eq($clean->{rc}, 0, $clean->{stdout} . $clean->{stderr});
    assert_in('ok            fixture/metds/evaluation.md', $clean->{stdout});
    assert_in('ok            manual/hand.md', $clean->{stdout});

    write_text("$fx->{paper}/mates/fixture/metds/evaluation.md", "Tampered!\n");
    unlink $manual_file;
    fx_write($fx, 'mates/manual/unreg.md', "Not in manifest\n");
    fx_write($fx, 'mates/manual/nohash.md', "No hash recorded\n");
    write_text($mf_path, read_text($mf_path) . "\n## manual/nohash.md\n- source-type: manual\n- sha256: n/a (no sha256 tool on this host)\n- imported: 2026-01-05\n");

    my $bad = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--verify']);
    assert_num_eq($bad->{rc}, 2, $bad->{stdout} . $bad->{stderr});
    assert_in('tampered      fixture/metds/evaluation.md', $bad->{stdout});
    assert_in('missing       manual/hand.md', $bad->{stdout});
    assert_in('unregistered  manual/unreg.md', $bad->{stdout});
    assert_in('unchecked     manual/nohash.md', $bad->{stdout});

    write_text($mf_path, "# Evidence manifest\n\n## ../escape.md\n- sha256: deadbeef\n");
    my $err = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--verify']);
    assert_num_eq($err->{rc}, 1, $err->{stdout} . $err->{stderr});
}

sub import_test_diff_reports_unregistered_and_unchecked {
    my $fx = setup_import_fx();
    import_source($fx);
    my $stray     = fx_write($fx, 'mates/fixture/stray.md', "Dropped outside import.sh\n");
    my $res_stray = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--diff']);
    assert_num_eq($res_stray->{rc}, 2, $res_stray->{stdout} . $res_stray->{stderr});
    assert_in('unregistered', $res_stray->{stdout});
    assert_in('stray.md', $res_stray->{stdout});
    unlink $stray;

    my $mf_path  = "$fx->{paper}/mates/MANIFEST.md";
    my $orig_mf  = read_text($mf_path);
    write_text($mf_path, "# Evidence manifest\n");
    my $res_unreg = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--source', $fx->{source}, '--slug', 'fixture', '--diff']);
    assert_num_eq($res_unreg->{rc}, 2, $res_unreg->{stdout} . $res_unreg->{stderr});
    assert_in('unregistered', $res_unreg->{stdout});

    (my $na_mf = $orig_mf) =~ s/- sha256: [0-9a-f]{64}/- sha256: n\/a (no sha256 tool on this host)/g;
    write_text($mf_path, $na_mf);
    my $res_unchk = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--diff']);
    assert_num_eq($res_unchk->{rc}, 2, $res_unchk->{stdout} . $res_unchk->{stderr});
    assert_in('unchecked', $res_unchk->{stdout});
}

sub import_test_import_tamper_guard_and_force {
    my $fx         = setup_import_fx();
    import_source($fx);
    my $local_eval = "$fx->{paper}/mates/fixture/metds/evaluation.md";
    write_text($local_eval, "Hand-edited in place\n");
    my $blocked = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--source', $fx->{source}, '--slug', 'fixture']);
    assert_num_eq($blocked->{rc}, 1, $blocked->{stdout} . $blocked->{stderr});
    assert_in('/stage-evid-curator check', $blocked->{stderr});
    assert_eq(read_text($local_eval), "Hand-edited in place\n");

    my $forced = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--source', $fx->{source}, '--slug', 'fixture', '--force']);
    assert_num_eq($forced->{rc}, 0, $forced->{stdout} . $forced->{stderr});
    assert_eq(read_text($local_eval), "Synthetic fixture: 42\n");
}

sub import_test_import_preserves_imported_date_for_untouched_files {
    my $fx      = setup_import_fx();
    import_source($fx);
    my $mf_path = "$fx->{paper}/mates/MANIFEST.md";
    (my $backdated = read_text($mf_path)) =~ s/- imported: \d{4}-\d{2}-\d{2}/- imported: 2026-01-05/g;
    write_text($mf_path, $backdated);

    write_text("$fx->{source}/metds/dataset.md", "Dataset size: 1000\n");
    fx_git($fx, ['add', '--', 'metds/dataset.md'], cwd => $fx->{source});
    fx_git($fx, ['commit', '-qm', 'add dataset', '--', 'metds/dataset.md'], cwd => $fx->{source});
    my $new_head = fx_git($fx, ['rev-parse', 'HEAD'], cwd => $fx->{source});

    my $refreshed = import_source($fx);
    my $today     = today_iso();
    my ($eval_block) = ($refreshed =~ /## fixture\/metds\/evaluation\.md(.*?)(?=## |\z)/s);
    my ($ds_block)   = ($refreshed =~ /## fixture\/metds\/dataset\.md(.*?)(?=## |\z)/s);
    assert_in("- imported: 2026-01-05\n", $eval_block);
    assert_in("- source-commit: $fx->{head}\n", $eval_block);
    assert_in("- imported: $today\n", $ds_block);
    assert_in("- source-commit: $new_head\n", $ds_block);

    write_text("$fx->{source}/metds/training.md", "Epochs: 10\n");
    my $dirty_mf = import_source($fx);
    assert_in("- source-commit: $new_head-dirty\n", $dirty_mf);
    (my $mod_mf = $dirty_mf) =~ s/\Q- imported: $today\E\n\Q- covers: training setup\E/- imported: 2026-01-06\n- covers: training setup/;
    write_text($mf_path, $mod_mf);

    fx_git($fx, ['add', '--', 'metds/training.md'], cwd => $fx->{source});
    fx_git($fx, ['commit', '-qm', 'commit training', '--', 'metds/training.md'], cwd => $fx->{source});
    my $clean_head = fx_git($fx, ['rev-parse', 'HEAD'], cwd => $fx->{source});
    my $pinned_mf  = import_source($fx);
    my ($tr_block) = ($pinned_mf =~ /## fixture\/metds\/training\.md(.*?)(?=## |\z)/s);
    assert_in("- source-commit: $clean_head\n", $tr_block);
    assert_in("- imported: 2026-01-06\n", $tr_block);
}

sub import_test_research_home_only_no_star_home_fallback {
    my $fx = setup_import_fx();
    fx_write($fx, '.env', qq{STAR_HOME="$fx->{source}"\n});
    my $res_old = fx_run($fx, ['bash', 'execs/scpts/import.sh']);
    assert_num_eq($res_old->{rc}, 1, $res_old->{stdout} . $res_old->{stderr});
    assert_in('RESEARCH_HOME', $res_old->{stderr});

    fx_write($fx, '.env', qq{export RESEARCH_HOME="$fx->{source}"\n});
    my $res_new = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--slug', 'fixture']);
    assert_num_eq($res_new->{rc}, 0, $res_new->{stdout} . $res_new->{stderr});
    my $mf = read_text("$fx->{paper}/mates/MANIFEST.md");
    assert_in("- source: \$RESEARCH_HOME/metds/evaluation.md\n", $mf);
    my $diff_pos = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--diff', 'fixture']);
    assert_num_eq($diff_pos->{rc}, 0, $diff_pos->{stdout} . $diff_pos->{stderr});
}

sub import_test_four_source_types_self_import_and_bib_seed {
    my $fx = setup_import_fx();
    make_path("$fx->{paper}/mates");
    for my $bad ($fx->{paper}, "$fx->{paper}/mates") {
        my $res = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--source', $bad, '--slug', 'self']);
        assert_num_eq($res->{rc}, 1, $res->{stdout} . $res->{stderr});
    }

    write_text("$fx->{source}/wkdrs/results/m.csv", "a,b\n1,2\n");
    write_text("$fx->{source}/metds/refs/reference.bib", "\@article{k1, title={A}}\n");
    my $res_star = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--source', $fx->{source}, '--slug', 'sstar']);
    assert_num_eq($res_star->{rc}, 0, $res_star->{stdout} . $res_star->{stderr});
    assert_true(-f "$fx->{paper}/mates/sstar/wkdrs/results/m.csv");
    assert_true(-f "$fx->{paper}/manus/bibs/reference.bib");
    assert_in('k1', read_text("$fx->{paper}/manus/bibs/reference.bib"));

    my $stage_src = "$fx->{base}/other_stage";
    make_path("$stage_src/.stage");
    write_text("$stage_src/notes/claims.md", "| C1 | claim |\n");
    write_text("$stage_src/manus/secs/01_intro.tex", "Intro.\n");
    my $res_stage = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--source', $stage_src, '--slug', 'sstage']);
    assert_num_eq($res_stage->{rc}, 0, $res_stage->{stdout} . $res_stage->{stderr});
    assert_true(-f "$fx->{paper}/mates/sstage/manus/secs/01_intro.tex");
    assert_in("- source-type: stage\n", read_text("$fx->{paper}/mates/MANIFEST.md"));

    my $story_src = "$fx->{base}/other_story";
    make_path("$story_src/.story");
    write_text("$story_src/manus/chaps/01_intro.tex", "Chapter.\n");
    my $res_story = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--source', $story_src, '--slug', 'sstory']);
    assert_num_eq($res_story->{rc}, 0, $res_story->{stdout} . $res_story->{stderr});
    assert_true(-f "$fx->{paper}/mates/sstory/manus/chaps/01_intro.tex");
    assert_in("- source-type: story\n", read_text("$fx->{paper}/mates/MANIFEST.md"));

    my $gen_src = "$fx->{base}/generic_src";
    write_text("$gen_src/results/out.tsv", "k\tv\n1\t2\n");
    my $res_gen = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--source', $gen_src, '--slug', 'sgen']);
    assert_num_eq($res_gen->{rc}, 0, $res_gen->{stdout} . $res_gen->{stderr});
    assert_true(-f "$fx->{paper}/mates/sgen/results/out.tsv");
    assert_in("- source-type: generic\n", read_text("$fx->{paper}/mates/MANIFEST.md"));
}

sub import_test_check_register_impact_curated_covers_and_pinned {
    my $fx      = setup_import_fx();
    import_source($fx);
    my $mf_path = "$fx->{paper}/mates/MANIFEST.md";
    my $txt     = read_text($mf_path);
    $txt =~ s/- covers: evaluation protocol and headline results/- pinned: frozen-v1\n- covers: curated eval headline/;
    write_text($mf_path, $txt);

    write_text("$fx->{source}/metds/evaluation.md", "Upstream changed: 99\n");
    my $chk_pin = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--check']);
    assert_num_eq($chk_pin->{rc}, 0, $chk_pin->{stdout} . $chk_pin->{stderr});
    assert_in('pinned (upstream diverged)', $chk_pin->{stdout});

    my $refreshed = import_source($fx);
    assert_in("- covers: curated eval headline\n", $refreshed);

    fx_git($fx, ['init', '-q'], cwd => $fx->{paper});
    fx_write($fx, '.gitignore', "*.log\n");
    my $ext_log = "$fx->{base}/run.log";
    write_text($ext_log, "raw log\n");
    my $reg = fx_run($fx, [
        'bash', 'execs/scpts/import.sh', '--register',
        '--path', $ext_log, '--owner', 'Dr. Ada', '--created', '2026-01-10', '--note', 'calibration log',
    ]);
    assert_num_eq($reg->{rc}, 0, $reg->{stdout} . $reg->{stderr});
    assert_in('.gitignore ignores 1 registered file(s)', $reg->{stdout});
    my $mf = read_text($mf_path);
    assert_in("## manual/run.log\n", $mf);
    assert_in("- owner: Dr. Ada\n", $mf);
    assert_in("- created: 2026-01-10\n", $mf);
    assert_in("- covers: calibration log\n", $mf);

    my $reg_dup = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--register', '--path', $ext_log]);
    assert_num_eq($reg_dup->{rc}, 1, $reg_dup->{stdout} . $reg_dup->{stderr});

    fx_write($fx, 'notes/claims.md', "| ID | Claim | Status | Evidence |\n| --- | --- | --- | --- |\n| C1 | Metric 99 | verified | mates/fixture/metds/evaluation.md#main |\n");
    fx_write($fx, 'manus/secs/04_eval.tex', "% src: mates/fixture/metds/evaluation.md#main\nOur score is 99.\n");
    my $imp = fx_run($fx, ['bash', 'execs/scpts/import.sh', '--impact', 'mates/fixture/metds/evaluation.md']);
    assert_num_eq($imp->{rc}, 0, $imp->{stdout} . $imp->{stderr});
    assert_in('C1 (verified)', $imp->{stdout});
    assert_in('manus/secs/04_eval.tex:1:', $imp->{stdout});
}

# =====================================================================
# 2. UpdateTests
# =====================================================================
my $UPDATE_UPSTREAM;
my $UPDATE_REF = 'runtime-fixture';

sub ensure_update_upstream {
    return $UPDATE_UPSTREAM if defined $UPDATE_UPSTREAM;
    my $tdir = tempdir('stage-upstream-XXXXXX', TMPDIR => 1, CLEANUP => 0);
    push @CLEANUP_DIRS, $tdir;
    my $upstream = "$tdir/source with spaces";
    make_path($upstream);

    my $res = run_proc(
        cmd   => ['git', '-C', $ROOT, 'ls-files', '-z', '--cached', '--others', '--exclude-standard'],
        check => 1,
    );
    # Read raw bytes from git ls-files -z to avoid any UTF-8 issues
    open my $pipe, '-|', 'git', '-C', $ROOT, 'ls-files', '-z', '--cached', '--others', '--exclude-standard'
        or die "git ls-files failed: $!\n";
    binmode $pipe, ':raw';
    local $/ = "\0";
    while (my $rel = <$pipe>) {
        chomp $rel;
        next if $rel eq '';
        my $src = "$ROOT/$rel";
        next unless -e $src || -l $src;
        copy_file_preserve($src, "$upstream/$rel");
    }
    close $pipe;

    my %git_env = (%ENV, GIT_CONFIG_GLOBAL => '/dev/null', GIT_CONFIG_NOSYSTEM => '1');
    my @git_base = (
        'git', '-C', $upstream, '-c', 'core.hooksPath=/dev/null',
        '-c', 'gc.auto=0', '-c', 'maintenance.auto=false',
        '-c', 'user.name=STAGE Fixture', '-c', 'user.email=fixture@example.invalid',
    );
    run_proc(cmd => [@git_base, 'init', '-q', '-b', $UPDATE_REF], env => \%git_env, check => 1);
    run_proc(cmd => [@git_base, 'add', '-A'],                    env => \%git_env, check => 1);
    run_proc(cmd => [@git_base, 'commit', '-qm', 'upstream'],    env => \%git_env, check => 1);
    run_proc(cmd => [@git_base, 'repack', '-a', '-d', '-q'],     env => \%git_env, check => 1);
    $UPDATE_UPSTREAM = $upstream;
    return $UPDATE_UPSTREAM;
}

sub setup_update_fx {
    ensure_update_upstream();
    my $fx = new_fixture();
    fx_copy($fx, 'execs/update.sh');
    fx_copy($fx, 'execs/run.sh');
    return $fx;
}

sub update_preview {
    my ($fx, @extra) = @_;
    return fx_run($fx, ['bash', 'execs/update.sh', $UPDATE_REF, '--diff', '--skill', 'stage-flow-status', @extra]);
}

sub update_test_quoted_crlf_and_duplicate_assignments {
    my $fx = setup_update_fx();
    for my $q ('"', "'") {
        fx_write($fx, '.env',
            "STAGE_HARNESSES=invalid\r\n"
          . "  STAGE_HARNESSES=${q}codex${q}\r\n"
          . "STAGE_REPOSITORY=${q}${UPDATE_UPSTREAM}${q}\r\n");
        my $res = update_preview($fx);
        assert_num_eq($res->{rc}, 2, "quote=$q " . $res->{stdout} . $res->{stderr});
        assert_in('.codex/skills/stage-flow-status', $res->{stdout});
        assert_false(-e "$fx->{paper}/.agents");
    }
}

sub update_test_environment_and_flag_precedence {
    my $fx = setup_update_fx();
    fx_write($fx, '.env', "STAGE_HARNESSES=invalid\nSTAGE_REPOSITORY=invalid\n");
    $fx->{env}{STAGE_HARNESSES}  = 'codex';
    $fx->{env}{STAGE_REPOSITORY} = $UPDATE_UPSTREAM;
    my $r1 = update_preview($fx);
    assert_num_eq($r1->{rc}, 2, $r1->{stdout} . $r1->{stderr});
    $fx->{env}{STAGE_HARNESSES} = 'invalid';
    my $r2 = update_preview($fx, '--harnesses', 'codex');
    assert_num_eq($r2->{rc}, 2, $r2->{stdout} . $r2->{stderr});
}

sub update_test_empty_harness_setting_uses_default {
    my $fx = setup_update_fx();
    fx_write($fx, '.env', qq{STAGE_HARNESSES=""\nSTAGE_REPOSITORY="$UPDATE_UPSTREAM"\n});
    my $res = update_preview($fx);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    assert_in('.claude/skills/stage-flow-status', $res->{stdout});
    assert_in('.codex/skills/stage-flow-status', $res->{stdout});
}

sub update_test_note_agy_hooks_catches_dot_slash_and_abs_paths_and_adopts_vscode {
    my $fx   = setup_update_fx();
    my $proj = "$fx->{base}/agy_note_proj";
    make_path($proj);
    fx_git($fx, ['init', '-q'], cwd => $proj);
    write_text("$proj/.env", qq{STAGE_REPOSITORY="$UPDATE_UPSTREAM"\nSTAGE_HARNESSES=agy\n});
    my $adopted = fx_run($fx, ['bash', "$ROOT/execs/update.sh", $UPDATE_REF, '--adopt', '--harnesses', 'agy'], cwd => $proj);
    assert_num_eq($adopted->{rc}, 0, $adopted->{stdout} . $adopted->{stderr});
    assert_true(-f "$proj/.vscode/settings.json");

    my $hooks_path = "$proj/.agents/hooks.json";
    my $good_hooks = read_text($hooks_path);

    my $clean_diff = fx_run($fx, ['bash', 'execs/update.sh', $UPDATE_REF, '--diff', '--harnesses', 'agy'], cwd => $proj);
    assert_num_eq($clean_diff->{rc}, 0, $clean_diff->{stdout} . $clean_diff->{stderr});
    assert_not_in('does not point at ../.agy/hooks/', $clean_diff->{stdout});

    my @variants = (
        ['dot-slash',       do { (my $s = $good_hooks) =~ s{\.\./\.agy/hooks/}{./.agy/hooks/}g; $s }],
        ['abs-path',        do { (my $s = $good_hooks) =~ s{\.\./\.agy/hooks/}{/abs/path/.agy/hooks/}g; $s }],
        ['mixed-dot-slash', do { (my $s = $good_hooks) =~ s{\.\./\.agy/hooks/stage_memory\.sh}{./.agy/hooks/stage_memory.sh}g; $s }],
        ['double-parent',   do { (my $s = $good_hooks) =~ s{\.\./\.agy/hooks/stage_memory\.sh}{../../.agy/hooks/stage_memory.sh}g; $s }],
    );
    for my $v (@variants) {
        my ($label, $mutated) = @$v;
        write_text($hooks_path, $mutated);
        my $diff_res = fx_run($fx, ['bash', 'execs/update.sh', $UPDATE_REF, '--diff', '--harnesses', 'agy'], cwd => $proj);
        assert_in('does not point at ../.agy/hooks/', $diff_res->{stdout} . $diff_res->{stderr}, "variant=$label");
    }
}

# =====================================================================
# 3. AuditInputTests
# =====================================================================
sub register_audit_evidence {
    my ($fx) = @_;
    my $checksum = sha256_hex(read_bytes("$fx->{paper}/mates/manual/result.md"));
    my $today    = today_iso();
    fx_write($fx, 'mates/MANIFEST.md',
        "# Evidence manifest\n\n## manual/result.md\n- sha256: $checksum\n- imported: $today\n");
}

sub audit_snapshot {
    my ($fx) = @_;
    my $res = fx_run($fx, ['perl', $INPUTS, 'snapshot']);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    return $res->{stdout};
}

sub audit_check_report {
    my ($fx) = @_;
    return fx_run($fx, ['perl', $INPUTS, 'check', $fx->{report}]);
}

sub setup_audit_fx {
    my $fx = new_fixture();
    fx_write($fx, 'manus/main.tex', "\\input{secs/01_intro}\n");
    fx_write($fx, 'manus/secs/01_intro.tex', "Synthetic value: 42.\n");
    fx_write($fx, 'notes/claims.md', "| C1 | synthetic claim | verified |\n");
    fx_write($fx, 'notes/outline.md', "| 01 | 01_intro.tex | polished |\n");
    fx_write($fx, 'mates/manual/result.md', "Synthetic value: 42.\n");
    register_audit_evidence($fx);
    my $today = today_iso();
    my $snap  = audit_snapshot($fx);
    $fx->{report} = fx_write($fx, "wkdrs/reports/CLAIMS_${today}.md",
        "---\ndate: $today\nscope: all\n${snap}---\nFixture\n");
    return $fx;
}

sub audit_test_unchanged_inputs_and_mtime_only_are_current {
    my $fx = setup_audit_fx();
    assert_num_eq(audit_check_report($fx)->{rc}, 0);
    my $now = time();
    utime($now, $now, "$fx->{paper}/mates/manual/result.md");
    assert_num_eq(audit_check_report($fx)->{rc}, 0);
}

sub audit_test_same_day_refresh_invalidates_all_verified_ledger {
    my $fx = setup_audit_fx();
    fx_write($fx, 'mates/manual/result.md', "Synthetic value: 43.\n");
    register_audit_evidence($fx);
    my $res = audit_check_report($fx);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    assert_in(': stale', $res->{stdout});
    assert_in('verified', read_text("$fx->{paper}/notes/claims.md"));
}

sub audit_test_changed_bytes_with_restored_mtime_are_stale {
    my $fx   = setup_audit_fx();
    my $path = "$fx->{paper}/manus/secs/01_intro.tex";
    my @st   = stat($path);
    write_text($path, "Synthetic value: 43.\n");
    utime($st[8], $st[9], $path);
    assert_num_eq(audit_check_report($fx)->{rc}, 2);
}

sub audit_test_tamper_without_manifest_change_is_stale {
    my $fx = setup_audit_fx();
    fx_write($fx, 'mates/manual/result.md', "Changed outside the import\n");
    assert_num_eq(audit_check_report($fx)->{rc}, 2);
}

sub audit_test_rendered_figure_and_editable_source_changes_are_stale {
    my $fx = setup_audit_fx();
    for my $name ('01_plot.pdf', '01_plot.pptx', '01_plot.sources.md') {
        my $path = fx_write($fx, "manus/figs/srcs/$name", "Synthetic figure input\n");
        (my $before = audit_snapshot($fx)) =~ s/\s+\z//;
        write_text($fx->{report}, "---\nscope: all\n$before\n---\n");
        write_text($path, "Changed synthetic data mark\n");
        assert_num_eq(audit_check_report($fx)->{rc}, 2, "name=$name");
    }
}

sub audit_test_added_and_removed_inputs_are_stale {
    my $fx   = setup_audit_fx();
    my $path = fx_write($fx, 'manus/tabs/01_results.tex', "Synthetic table\n");
    assert_num_eq(audit_check_report($fx)->{rc}, 2);
    unlink $path;
    assert_num_eq(audit_check_report($fx)->{rc}, 0);
    unlink "$fx->{paper}/mates/manual/result.md";
    assert_num_eq(audit_check_report($fx)->{rc}, 2);
}

sub audit_test_legacy_and_malformed_reports_are_unknown {
    my $fx = setup_audit_fx();
    for my $text ("---\nscope: all\n---\n", "scope: all\n", "---\nscope: all\n") {
        write_text($fx->{report}, $text);
        assert_num_eq(audit_check_report($fx)->{rc}, 1);
    }
}

sub audit_test_partial_scope_is_preserved {
    my $fx = setup_audit_fx();
    (my $txt = read_text($fx->{report})) =~ s/scope: all/scope: C1/;
    write_text($fx->{report}, $txt);
    my $res = audit_check_report($fx);
    assert_num_eq($res->{rc}, 0);
    assert_in('scope: C1', $res->{stdout});
}

sub audit_test_no_reports_are_unknown {
    my $fx = setup_audit_fx();
    unlink $fx->{report};
    my $res = fx_run($fx, ['perl', $INPUTS, 'check']);
    assert_num_eq($res->{rc}, 1);
}

sub audit_test_non_regular_input_does_not_block {
    my $fx   = setup_audit_fx();
    my $path = "$fx->{paper}/mates/manual/result.md";
    unlink $path;
    mkfifo($path, 0600) or die "mkfifo $path: $!\n";
    assert_num_eq(audit_check_report($fx)->{rc}, 1);
}

sub audit_test_manifest_path_traversal_is_unknown {
    my $fx = setup_audit_fx();
    fx_write($fx, 'mates/MANIFEST.md', "# Evidence manifest\n\n## ../escape.md\n- sha256: deadbeef\n");
    my $snap = fx_run($fx, ['perl', $INPUTS, 'snapshot']);
    assert_num_eq($snap->{rc}, 1, $snap->{stdout} . $snap->{stderr});
    my $checked = audit_check_report($fx);
    assert_num_eq($checked->{rc}, 1, $checked->{stdout} . $checked->{stderr});
}

sub audit_test_unreadable_subdirectory_does_not_crash {
    return 'SKIP: root reads chmod 000 directories' if $> == 0;
    my $fx     = setup_audit_fx();
    my $locked = "$fx->{paper}/manus/secs/locked_dir";
    make_path($locked);
    chmod 0, $locked;
    push @CLEANUP_CHMODS, $locked;
    my $checked = audit_check_report($fx);
    chmod 0755, $locked;
    assert_num_eq($checked->{rc}, 1, $checked->{stdout} . $checked->{stderr});
    assert_not_in('Traceback', $checked->{stderr});
}

sub audit_test_frontmatter_inline_comments_and_delimiter_whitespace {
    my $fx = setup_audit_fx();
    (my $snap = audit_snapshot($fx)) =~ s/\s+\z//;
    write_text($fx->{report}, "---   \nscope: all  # whole manuscript\n$snap  # computed\n---  \nBody\n");
    my $res = audit_check_report($fx);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    assert_in('current (scope: all)', $res->{stdout});

    my (undef, $hash_val) = split /: /, $snap, 2;
    write_text($fx->{report}, "---\t\nscope: \"all\" # quoted\ninputs_sha256: '$hash_val' # quoted\n---\t\n");
    my $res_q = audit_check_report($fx);
    assert_num_eq($res_q->{rc}, 0, $res_q->{stdout} . $res_q->{stderr});
}

sub audit_test_has_current_all_flag_exit_codes {
    my $fx = setup_audit_fx();
    (my $snap = audit_snapshot($fx)) =~ s/\s+\z//;
    my $stale_hash = 'v1:' . ('0' x 64);
    my $r_stale    = fx_write($fx, 'wkdrs/reports/CLAIMS_2026-01-01.md', "---\nscope: all\ninputs_sha256: $stale_hash\n---\n");
    my $r_scoped   = fx_write($fx, 'wkdrs/reports/CLAIMS_2026-01-02.md', "---\nscope: C1\n$snap\n---\n");
    my $r_legacy   = fx_write($fx, 'wkdrs/reports/CLAIMS_2026-01-03.md', "---\nscope: all\n---\n");

    my $res_def = fx_run($fx, ['perl', $INPUTS, 'check', $r_stale, $fx->{report}]);
    assert_num_eq($res_def->{rc}, 2, $res_def->{stdout} . $res_def->{stderr});
    my $res_all = fx_run($fx, ['perl', $INPUTS, 'check', '--has-current-all', $r_stale, $fx->{report}]);
    assert_num_eq($res_all->{rc}, 0, $res_all->{stdout} . $res_all->{stderr});

    my $res_leg_ok = fx_run($fx, ['perl', $INPUTS, 'check', '--has-current-all', $r_legacy, $fx->{report}]);
    assert_num_eq($res_leg_ok->{rc}, 0, $res_leg_ok->{stdout} . $res_leg_ok->{stderr});

    my $res_sc_def = fx_run($fx, ['perl', $INPUTS, 'check', $r_scoped]);
    assert_num_eq($res_sc_def->{rc}, 0);
    my $res_sc_all = fx_run($fx, ['perl', $INPUTS, 'check', '--has-current-all', $r_scoped]);
    assert_num_eq($res_sc_all->{rc}, 2, $res_sc_all->{stdout} . $res_sc_all->{stderr});

    my $res_st_all = fx_run($fx, ['perl', $INPUTS, 'check', '--has-current-all', $r_stale]);
    assert_num_eq($res_st_all->{rc}, 2, $res_st_all->{stdout} . $res_st_all->{stderr});

    my $res_unk_all = fx_run($fx, ['perl', $INPUTS, 'check', '--has-current-all', $r_legacy]);
    assert_num_eq($res_unk_all->{rc}, 1, $res_unk_all->{stdout} . $res_unk_all->{stderr});
}

sub audit_test_adopt_and_top_level_manus_tex_hashed_but_stys_excluded {
    my $fx    = setup_audit_fx();
    my $adopt = fx_write($fx, 'notes/adopt.md', "---\nadopted: 2026-01-01\nbackfilled:\n---\n");
    assert_num_eq(audit_check_report($fx)->{rc}, 2);
    unlink $adopt;
    assert_num_eq(audit_check_report($fx)->{rc}, 0);

    my $macros = fx_write($fx, 'manus/macros.tex', "\\newcommand{\\foo}{bar}\n");
    assert_num_eq(audit_check_report($fx)->{rc}, 2);
    unlink $macros;
    assert_num_eq(audit_check_report($fx)->{rc}, 0);

    fx_write($fx, 'manus/stys/stage.sty', "% style\n");
    fx_write($fx, 'manus/stys/extra.tex', "% style helper\n");
    assert_num_eq(audit_check_report($fx)->{rc}, 0);
}

# =====================================================================
# 4. FmtTests
# =====================================================================
sub setup_fmt_fx {
    my $fx = new_fixture();
    fx_copy($fx, 'execs/scpts/inputs.sh');
    fx_copy($fx, 'execs/scpts/fmt.sh');
    fx_copy($fx, '.latexindent.yaml');
    $fx->{bindir} = "$fx->{base}/bin";
    make_path($fx->{bindir});
    return $fx;
}

sub fmt_install_stub {
    my ($fx, $body) = @_;
    my $stub = "$fx->{bindir}/latexindent";
    write_text($stub, "#!/usr/bin/env bash\n$body");
    chmod 0755, $stub;
    $fx->{env}{PATH} = "$fx->{bindir}:" . ($ENV{PATH} // '');
}

sub fmt_test_protected_paths_and_usage_errors {
    my $fx = setup_fmt_fx();
    fmt_install_stub($fx, "exit 0\n");
    fx_write($fx, 'manus/stys/stage.sty', "Keep me.\n");
    fx_write($fx, 'manus/figs/srcs/01_fig.tex', "Keep me.\n");
    fx_write($fx, 'cycls/v_2026/template/a.tex', "Keep me.\n");
    make_path("$fx->{paper}/manus/secs");
    symlink('../stys/stage.sty', "$fx->{paper}/manus/secs/99_sym.tex") or die "symlink: $!\n";

    for my $target (
        'manus/stys/stage.sty',
        'manus/figs/srcs/01_fig.tex',
        'cycls/v_2026/template/a.tex',
        'manus/stys/../stys/stage.sty',
        'manus/secs/99_sym.tex',
    ) {
        my $res = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', '--check', $target]);
        assert_num_eq($res->{rc}, 3, "target=$target " . $res->{stdout} . $res->{stderr});
    }
    my $bad_opt = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', '--bogus']);
    assert_num_eq($bad_opt->{rc}, 3, $bad_opt->{stdout} . $bad_opt->{stderr});

    my %no_indent_env = %{ $fx->{env} };
    $no_indent_env{PATH} = '/usr/bin:/bin';
    if (!defined which_exe('latexindent', $no_indent_env{PATH})) {
        my $missing = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', '--check'], env => \%no_indent_env, timeout => 30);
        assert_num_eq($missing->{rc}, 3, $missing->{stdout} . $missing->{stderr});
    }
}

sub fmt_test_default_targets_and_exit_codes {
    my $fx = setup_fmt_fx();
    fmt_install_stub($fx, <<'STUB');
target="${@: -1}"
perl -0777 -pi -e 's/\. /\.\n/g' "${target}"
STUB
    fx_write($fx, 'manus/main.tex', "Clean line.\n");
    fx_write($fx, 'manus/secs/01_intro.tex', "Already split.\n");
    fx_write($fx, 'manus/figs/01_plot.tex', "First sentence. Second sentence.\n");
    fx_write($fx, 'manus/figs/srcs/01_plot.tex', "Source sentence. Untouched sentence.\n");
    fx_write($fx, 'manus/tabs/01_tab.tex', "Table line.\n");

    my $check_drift = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', '--check']);
    assert_num_eq($check_drift->{rc}, 1, $check_drift->{stdout} . $check_drift->{stderr});
    assert_in('manus/figs/01_plot.tex', $check_drift->{stdout});
    assert_not_in('manus/figs/srcs/01_plot.tex', $check_drift->{stdout});

    my $applied = fx_run($fx, ['bash', 'execs/scpts/fmt.sh']);
    assert_num_eq($applied->{rc}, 0, $applied->{stdout} . $applied->{stderr});
    assert_eq(read_text("$fx->{paper}/manus/figs/01_plot.tex"), "First sentence.\nSecond sentence.\n");
    assert_eq(read_text("$fx->{paper}/manus/figs/srcs/01_plot.tex"), "Source sentence. Untouched sentence.\n");

    my $check_clean = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', '--check']);
    assert_num_eq($check_clean->{rc}, 0, $check_clean->{stdout} . $check_clean->{stderr});
}

sub fmt_test_refused_rewrite_and_tool_failure {
    my $fx = setup_fmt_fx();
    fx_write($fx, 'manus/secs/01_intro.tex', "First sentence. Second sentence.\n");
    fmt_install_stub($fx, <<'STUB');
target="${@: -1}"
printf "Altered text.\n" > "${target}"
STUB
    my $refused = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', 'manus/secs/01_intro.tex']);
    assert_num_eq($refused->{rc}, 2, $refused->{stdout} . $refused->{stderr});
    assert_eq(read_text("$fx->{paper}/manus/secs/01_intro.tex"), "First sentence. Second sentence.\n");

    fmt_install_stub($fx, "exit 1\n");
    my $failed = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', 'manus/secs/01_intro.tex']);
    assert_num_eq($failed->{rc}, 4, $failed->{stdout} . $failed->{stderr});
}

sub fmt_test_real_latexindent_exempts_tables_math_and_handles_caption_below {
    return 'SKIP: latexindent unavailable' unless defined which_exe('latexindent');
    my $fx      = setup_fmt_fx();
    my $tab_src = <<'TEX';
\begin{table}[t]
\centering
\begin{tabular}{lc}
\toprule
Method & Acc \\
\midrule
Smith et al. & 27.5 \\ % src: mates/x/eval.md#main
Ours & 31.2 \\ % src: mates/x/eval.md#main
\bottomrule
\end{tabular}
\caption{Main results on ImageNet. Our method improves accuracy.}
\label{tab:main}
\end{table}
TEX
    my $tight_src = <<'TEX';
\begin{table}[t]
\begin{tabular*}{\linewidth}{lc}
Smith et al. & 27.5 \\ % src: mates/x/eval.md#r1
\end{tabular*}\caption{Tight caption. Second sentence.}
\end{table}
TEX
    my $math_src = <<'TEX';
We define the loss as
\begin{align}
a &= b. \\
c &= d.
\end{align}
\begin{align*}
e &= f.
\end{align*}
\begin{tabularx}{\linewidth}{lX}
Smith et al. & Fast. Accurate. \\ % src: mates/x/eval.md#tx
\end{tabularx}
\begin{gather}
x = 1. \\
y = 2.
\end{gather}
\begin{gather*}
z = 3.
\end{gather*}
\begin{multline}
u + v + \\
w.
\end{multline}
\begin{multline*}
p + q.
\end{multline*}
Final sentence.
TEX
    my $f_tab   = fx_write($fx, 'manus/tabs/04_main.tex', $tab_src);
    my $f_tight = fx_write($fx, 'manus/tabs/04_tight.tex', $tight_src);
    my $f_math  = fx_write($fx, 'manus/secs/03_math.tex', $math_src);

    my $res = fx_run($fx, ['bash', 'execs/scpts/fmt.sh']);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    assert_in('Smith et al. & 27.5 \\\\ % src: mates/x/eval.md#main', read_text($f_tab));
    assert_in('Ours & 31.2 \\\\ % src: mates/x/eval.md#main', read_text($f_tab));
    assert_in("\\end{tabular*}\\caption{Tight caption.\n", read_text($f_tight));
    assert_in('Smith et al. & Fast. Accurate. \\\\ % src: mates/x/eval.md#tx', read_text($f_math));
    assert_in("We define the loss as\n\\begin{align}", read_text($f_math));

    my $recheck = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', '--check']);
    assert_num_eq($recheck->{rc}, 0, $recheck->{stdout} . $recheck->{stderr});
}

sub fmt_test_real_latexindent_preserves_sentence_starting_macros_quotes_and_math {
    return 'SKIP: latexindent unavailable' unless defined which_exe('latexindent');
    my $fx     = setup_fmt_fx();
    my $merged =
        'Intro sentence. '
      . '\citet{smith2024} showed this. '
      . '\figref{fig:1} illustrates it. '
      . '\tabref{tab:1} reports numbers. '
      . '\eqnref{eq:1} defines loss. '
      . '\algref{alg:1} lists steps. '
      . '\cref{sec:1} explains why. '
      . '\Cref{sec:2} extends it. '
      . '\autoref{sec:3} concludes. '
      . '\textbf{Bold} start. '
      . '\emph{Emph} start. '
      . '\method improves accuracy. '
      . "``Quoted'' sentence. "
      . "\$x = 1\$ holds here.\n";
    my $f   = fx_write($fx, 'manus/secs/01_macros.tex', $merged);
    my $res = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', 'manus/secs/01_macros.tex']);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    my @lines = grep { $_ ne '' } map { (my $s = $_) =~ s/^\s+|\s+$//g; $s } split /\r?\n/, read_text($f);
    assert_num_eq(scalar(@lines), 14, join("\n", @lines));
    for my $prefix (
        '\citet', '\figref', '\tabref', '\eqnref', '\algref',
        '\cref', '\Cref', '\autoref', '\textbf', '\emph',
        '\method', "``Quoted''", '$x = 1$',
    ) {
        my $ok = grep { index($_, $prefix) == 0 } @lines;
        assert_true($ok, "missing sentence line starting with $prefix");
    }
    my $recheck = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', '--check', 'manus/secs/01_macros.tex']);
    assert_num_eq($recheck->{rc}, 0, $recheck->{stdout} . $recheck->{stderr});
}

sub fmt_test_check_equiv_and_indent_bypass {
    my $fx   = setup_fmt_fx();
    my $orig = fx_write($fx, 'orig.tex',
        "Accuracy is 94.2\\% on \\url{https://example.org/a%20b}.\nNext sentence.\n\n"
      . "\\begin{Verbatim}\n  keep   spacing\n\\end{Verbatim}\n");
    my $traced = fx_write($fx, 'traced.tex',
        "% src: mates/exp/results.md#acc\n"
      . "Accuracy is 94.2\\% on \\url{https://example.org/a%20b}.\n"
      . "% src: mates/exp/results.md#note\nNext sentence.\n\n"
      . "\\begin{Verbatim}\n  keep   spacing\n\\end{Verbatim}\n");
    my $bad_prose = fx_write($fx, 'bad_prose.tex',
        "Accuracy is 94.3\\% on \\url{https://example.org/a%20b}.\nNext sentence.\n\n"
      . "\\begin{Verbatim}\n  keep   spacing\n\\end{Verbatim}\n");
    my $bad_verb = fx_write($fx, 'bad_verb.tex',
        "Accuracy is 94.2\\% on \\url{https://example.org/a%20b}.\nNext sentence.\n\n"
      . "\\begin{Verbatim}\n  keep spacing\n\\end{Verbatim}\n");

    my $ok_res = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', '--check-equiv', $orig, $traced]);
    assert_num_eq($ok_res->{rc}, 0, $ok_res->{stdout} . $ok_res->{stderr});
    for my $bad ($bad_prose, $bad_verb) {
        my $bad_res = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', '--check-equiv', $orig, $bad]);
        assert_num_eq($bad_res->{rc}, 1, $bad_res->{stdout} . $bad_res->{stderr});
    }

    fmt_install_stub($fx, <<'STUB');
target="${@: -1}"
perl -pi -e 's/^/    /' "${target}"
STUB
    my $f       = fx_write($fx, 'manus/secs/01_ind.tex', "One sentence.\n");
    my $res_ind = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', '--check', 'manus/secs/01_ind.tex']);
    assert_num_eq($res_ind->{rc}, 0, $res_ind->{stdout} . $res_ind->{stderr});
    assert_eq(read_text($f), "One sentence.\n");
}

sub fmt_test_real_latexindent_verbatim_cjk_glued_and_closer_guard {
    return 'SKIP: latexindent unavailable' unless defined which_exe('latexindent');
    my $fx    = setup_fmt_fx();
    my $f_mix = fx_write($fx, 'manus/secs/01_mix.tex',
        "\\begin{Verbatim}\n  keep   exact   spaces\n  First. Second.\n\\end{Verbatim}\n\n"
      . "First English sentence. Second English sentence.\n\n"
      . "ResNet 在 ImageNet 上取得了 76.1\\% 的准确率。\n第二句中文不合并。\n");
    my $res = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', 'manus/secs/01_mix.tex']);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    my $txt = read_text($f_mix);
    assert_in("  keep   exact   spaces\n  First. Second.\n", $txt);
    assert_in("First English sentence.\nSecond English sentence.\n", $txt);
    assert_in("ResNet 在 ImageNet 上取得了 76.1\\% 的准确率。\n第二句中文不合并。\n", $txt);

    my $f_glued = fx_write($fx, 'manus/secs/02_glued.tex',
        "It works well.\\footnote{See appendix.} It is fast.\n"
      . "See Fig.\\,3 for more. It holds.\n");
    my $res_g = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', 'manus/secs/02_glued.tex']);
    assert_num_eq($res_g->{rc}, 0, $res_g->{stdout} . $res_g->{stderr});
    assert_in("It works well.\\footnote{See appendix.}\n", read_text($f_glued));
    assert_in("See Fig.\\,3 for more.\n", read_text($f_glued));

    my $split_src = "\\textbf{Table 1.\n    Main results.\n}\n";
    my $f_split   = fx_write($fx, 'manus/secs/03_split.tex', $split_src);
    my $res_s     = fx_run($fx, ['bash', 'execs/scpts/fmt.sh', 'manus/secs/03_split.tex']);
    assert_num_eq($res_s->{rc}, 2, $res_s->{stdout} . $res_s->{stderr});
    assert_eq(read_text($f_split), $split_src);
}

# =====================================================================
# 5. ScanTests
# =====================================================================
sub scan_test_inventory_env_bibtex_boxes_and_frontmatter {
    my $fx = new_fixture();
    fx_write($fx, '.env',
        "export RESEARCH_HOME=\"/tmp/star\"\n"
      . "LATEX_ENGINE=xelatex\n"
      . "export ANON=\"true\"\n"
      . "STAGE_REPOSITORY=https://example.invalid/stage\n"
      . "STAGE_HARNESSES=claude,codex\n"
      . "STAGE_LANG=en\n"
      . "  INVOLVE=\"low\"\n");
    fx_write($fx, 'notes/story.md', "---\ntitle: Unclosed\nLeaked body line\n");
    fx_write($fx, 'manus/secs/01_intro.tex', "Intro.\n");
    fx_write($fx, 'manus/secs/.hidden.tex', "Hidden.\n");
    fx_write($fx, 'manus/figs/srcs/01_teaser/panel.pdf', "pdf\n");
    fx_write($fx, 'manus/bibs/reference.bib',
        "\@string{cvpr = {CVPR}}\n"
      . "\@preamble{\"preamble\"}\n"
      . "\@comment{ignored}\n"
      . "\@article{smith2026,\n  title={Paper}\n}\n"
      . "\@inproceedings{doe2025,\n  title={Other}\n}\n");
    fx_write($fx, 'tasks/venue_2026_promises.md',
        "---\ncycle: venue_2026\n---\n"
      . "Prose mentioning - [x] inline is not a task box.\n"
      . "- [ ] Open promise\n"
      . "  wrapped detail\n"
      . "- [x] Kept promise\n");

    my $res = fx_run($fx, ['bash', $SCAN]);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    my $out = $res->{stdout};
    for my $v ('RESEARCH_HOME=', 'LATEX_ENGINE=', 'ANON=', 'STAGE_REPOSITORY=', 'STAGE_HARNESSES=', 'STAGE_LANG=', 'INVOLVE=') {
        assert_in($v, $out);
    }
    assert_not_in('Leaked body line', $out);
    assert_in('manus/secs/01_intro.tex', $out);
    assert_not_in('.hidden.tex', $out);
    assert_in('manus/figs/srcs/01_teaser/', $out);
    assert_in('smith2026', $out);
    assert_in('doe2025', $out);
    for my $ne ('cvpr', 'preamble', 'ignored') {
        assert_not_in("\n$ne\n", $out);
    }
    assert_in('- [ ] Open promise', $out);
    assert_in('- [x] Kept promise', $out);
    assert_not_in('Prose mentioning - [x]', $out);
}

sub scan_test_large_manifest_refs_index_caps_trail_and_failed_build {
    my $fx = new_fixture();
    my @mf_lines = ("# Evidence manifest\n");
    my $sha_a = 'a' x 64;
    for my $i (1 .. 35) {
        my $day = ($i <= 31) ? sprintf('2026-08-%02d', $i) : sprintf('2026-09-%02d', $i - 31);
        push @mf_lines, sprintf(
            "## proj/wkdrs/results/r%02d.md\n"
          . "- source-type: star\n"
          . "- source: \$RESEARCH_HOME/wkdrs/results/r%02d.md\n"
          . "- source-commit: abc123\n"
          . "- source-stamp: n/a\n"
          . "- sha256: %s\n"
          . "- imported: %s\n"
          . "- covers: result %d\n",
            $i, $i, $sha_a, $day, $i
        );
    }
    fx_write($fx, 'mates/MANIFEST.md', join("\n", @mf_lines));
    fx_write($fx, 'notes/outline.md', <<'MD');
---
finalized: 2026-08-01
updated: 2026-09-05
model_id: test-model
model_trail:
  - { date: 2026-08-02, model: m1, skill: stage-sect-drafter, scope: 03_method }
  - { date: 2026-09-03, model: m2, skill: stage-sect-drafter, scope: 03_method }
  - date: 2026-08-20
    model: m2
    skill: stage-tabs-builder
    scope: T1
---
## Sections
| # | File | Title | Budget (pages) | Claims | Status |
| 03 | 03_method.tex | Method | 2.0 | C1 | drafted |
MD
    my @sec2 = ('| Citekey | Note | Venue | Why | Depth | Score | Model |', '| --- | --- | --- | --- | --- | --- | --- |');
    for my $i (1 .. 210) {
        push @sec2, sprintf('| `key_%03d` | [N%d.md](N%d.md) | ICML | reason | — | 8.0 | m |', $i, $i, $i);
    }
    fx_write($fx, 'notes/refs/refs_index.md',
        "---\nupdated: 2026-09-01\nmodel_id: m\n---\n"
      . "## 2. Papers with notes\n" . join("\n", @sec2)
      . "\n\n## 4. Provenance\n"
      . "| Citekey | Source | Record URL | Fetched |\n"
      . "| --- | --- | --- | --- |\n"
      . "| `smith2026`† | DBLP | https://example.invalid/1 | 2026-09-01 |\n"
      . "| `doe2025`‡ | arXiv | https://example.invalid/2 | 2026-09-01 |\n"
      . "| `only_in_idx` | DBLP | https://example.invalid/3 | 2026-09-01 |\n");
    fx_write($fx, 'manus/bibs/reference.bib',
        "\@article{smith2026,\n  title={A}\n}\n"
      . "\@article{doe2025,\n  title={B}\n}\n"
      . "\@article{only_in_bib,\n  title={C}\n}\n");
    fx_write($fx, 'wkdrs/builds/main.failed', '');
    fx_write($fx, 'wkdrs/builds/main.log', "This is pdfTeX\n! Undefined control sequence.\nl.12 \\badmacro\n              {x}\n");
    fx_write($fx, 'wkdrs/builds/main.blg', "I found no \\bibdata command---while reading file main.aux\n");

    my $res = fx_run($fx, ['bash', $SCAN]);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    my $out = $res->{stdout};
    assert_in('entries: 35; newest_imported: 2026-09-04', $out);
    assert_in('proj/wkdrs/results/r35.md', $out);
    assert_in('-- model_trail latest date by scope --', $out);
    assert_in('03_method: 2026-09-03 (stage-sect-drafter)', $out);
    assert_in('T1: 2026-08-20 (stage-tabs-builder)', $out);
    assert_in('## 4. Provenance', $out);
    assert_in('`smith2026`†', $out);
    assert_in('bib_entries: 3; provenance_rows: 3', $out);
    my ($diff_sec) = ($out =~ /### reference\.bib <-> refs_index\.md §4 key diff(.*?)## CYCLES/s);
    assert_in('only_in_bib', $diff_sec);
    assert_in('only_in_idx', $diff_sec);
    assert_not_in('smith2026', $diff_sec);
    assert_not_in('doe2025', $diff_sec);
    assert_in('### wkdrs/builds/main.failed — PRESENT', $out);
    assert_in('! Undefined control sequence.', $out);
    assert_in('I found no \\bibdata command', $out);
}

# =====================================================================
# 6. LintTests
# =====================================================================
sub setup_lint_fx {
    my $fx = new_fixture();
    fx_copy($fx, 'execs/scpts/inputs.sh');
    fx_copy($fx, 'execs/scpts/lint.sh');
    my $run_stub = fx_write($fx, 'execs/run.sh', "#!/usr/bin/env bash\nexit 0\n");
    chmod 0755, $run_stub;
    fx_write($fx, 'wkdrs/builds/main.log', "Output written on main.pdf (2 pages, 100 bytes).\n");
    fx_write($fx, 'wkdrs/builds/main.pdf', "%PDF-1.4\n");
    fx_write($fx, 'manus/main.tex', "\\documentclass[anon]{stys/stage}\n\\begin{document}\n\\end{document}\n");
    return $fx;
}

sub lint_test_export_anon_and_contribution_macro {
    my $fx = setup_lint_fx();
    fx_write($fx, '.env', "export ANON=\"true\"\n");
    fx_write($fx, 'manus/secs/01_intro.tex', "\\contribution{Alice designed the model.}\n");
    my $res = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($res->{rc}, 1, $res->{stdout} . $res->{stderr});
    assert_in('FAIL: ANON=true and 1 possible identity leak(s):', $res->{stdout});
    assert_in('manus/secs/01_intro.tex:1:', $res->{stdout});
}

sub lint_test_no_build_rejects_failed_marker_and_warns_on_stale_assets {
    my $fx = setup_lint_fx();
    fx_write($fx, 'wkdrs/builds/main.failed', "failed\n");
    my $failed = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($failed->{rc}, 1, $failed->{stdout} . $failed->{stderr});
    assert_in('the last build failed', $failed->{stdout} . $failed->{stderr});
    unlink "$fx->{paper}/wkdrs/builds/main.failed";

    my $pdf = "$fx->{paper}/wkdrs/builds/main.pdf";
    my @st  = stat($pdf);
    my $old = $st[9] - 60;
    utime($old, $old, $pdf);
    for my $rel ('manus/stys/stage.cls', 'manus/stys/stage.bst', 'manus/figs/srcs/01_plot.pdf') {
        fx_write($fx, $rel, "updated\n");
    }
    my $stale = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($stale->{rc}, 0, $stale->{stdout} . $stale->{stderr});
    assert_in('these sources changed after the reused build', $stale->{stdout});
    for my $rel ('manus/stys/stage.cls', 'manus/stys/stage.bst', 'manus/figs/srcs/01_plot.pdf') {
        assert_in($rel, $stale->{stdout});
    }
}

sub lint_test_skip_page_limit_and_unconfirmed_venue {
    my $fx = setup_lint_fx();
    fx_write($fx, 'wkdrs/builds/main.log', "Output written on main.pdf (5 pages, 100 bytes).\n");
    fx_write($fx, 'notes/story.md', "---\ncycle: conf_2027\n---\n");
    fx_write($fx, 'cycls/conf_2027/venue.yml', "page_limit_main: 2\nreferences_in_limit: false\nconfirmed:\n");

    my $unconf = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($unconf->{rc}, 0, $unconf->{stdout} . $unconf->{stderr});
    assert_in('confirmed: is unset', $unconf->{stdout});

    fx_write($fx, 'cycls/conf_2027/venue.yml', "page_limit_main: 2\nreferences_in_limit: false\nconfirmed: 2026-08-01\n");
    my $over = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($over->{rc}, 1, $over->{stdout} . $over->{stderr});
    assert_in('exceeds page_limit_main 2', $over->{stdout});

    my $skipped = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build', '--skip-page-limit']);
    assert_num_eq($skipped->{rc}, 0, $skipped->{stdout} . $skipped->{stderr});
    assert_in('page-limit check skipped (--skip-page-limit)', $skipped->{stdout});
}

sub lint_test_stage_refs_and_appx_page_boundaries {
    my $fx = setup_lint_fx();
    fx_write($fx, 'wkdrs/builds/main.log', "Output written on main.pdf (12 pages, 100 bytes).\n");
    fx_write($fx, 'notes/story.md', "---\ncycle: conf_2027\n---\n");
    fx_write($fx, 'cycls/conf_2027/venue.yml', "page_limit_main: 8\nreferences_in_limit: false\nconfirmed: 2026-08-01\n");

    fx_write($fx, 'wkdrs/builds/main.aux', "\\newlabel{stage\@appx}{{1}{9}}\n\\newlabel{stage\@refs}{{A}{11}}\n");
    my $r_appx = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($r_appx->{rc}, 0, $r_appx->{stdout} . $r_appx->{stderr});
    assert_in('8 content pages (before the appendix on page 9', $r_appx->{stdout});

    fx_write($fx, 'wkdrs/builds/main.aux', "\\newlabel{stage\@bodyend}{{4}{8}}\n\\newlabel{stage\@refs}{{4}{9}}\n");
    my $r_be = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($r_be->{rc}, 0, $r_be->{stdout} . $r_be->{stderr});
    assert_in('8 content pages (references start on page 9', $r_be->{stdout});

    fx_write($fx, 'wkdrs/builds/main.aux', "\\newlabel{stage\@refs\@top}{{4}{9}}\n\\newlabel{stage\@bodyend}{{4}{9}}\n\\newlabel{stage\@refs}{{4}{9}}\n");
    my $r_top = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($r_top->{rc}, 0, $r_top->{stdout} . $r_top->{stderr});
    assert_in('8 content pages (references start at top of page 9', $r_top->{stdout});

    fx_write($fx, 'wkdrs/builds/main.aux', "\\newlabel{stage\@bodyend}{{4}{9}}\n\\newlabel{stage\@refs}{{4}{9}}\n");
    my $r_mid = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($r_mid->{rc}, 1, $r_mid->{stdout} . $r_mid->{stderr});
    assert_in('9 content pages', $r_mid->{stdout});

    fx_write($fx, 'cycls/conf_2027/venue.yml', "page_limit_main: 8\nreferences_in_limit: true\nconfirmed: 2026-08-01\n");
    fx_write($fx, 'wkdrs/builds/main.aux', "\\newlabel{stage\@refs}{{4}{7}}\n\\newlabel{stage\@appx}{{4}{9}}\n");
    my $r_rin = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($r_rin->{rc}, 0, $r_rin->{stdout} . $r_rin->{stderr});
    assert_in('8 content pages including references (before the appendix on page 9', $r_rin->{stdout});
}

sub lint_test_prose_worth_noting_and_parahead_flush {
    my $fx = setup_lint_fx();
    fx_write($fx, 'manus/secs/01_prose.tex',
        "It is worth noting that this result stands as a testament to the method.\n\n"
      . "This section delves into the setup.\n"
      . "\\parahead{Details} The method stands as a testament to simplicity.\n\n"
      . "\\parahead{Cluster} It is worth noting that this lays a foundation for future work.\n");
    my $res = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    assert_in('manus/secs/01_prose.tex:1: prose review (inflated-significance,stock-signposting)', $res->{stdout});
    assert_not_in('manus/secs/01_prose.tex:3:', $res->{stdout});
    assert_not_in('manus/secs/01_prose.tex:4:', $res->{stdout});
    assert_in('manus/secs/01_prose.tex:6: prose review (inflated-significance,stock-signposting)', $res->{stdout});
}

sub lint_test_anon_hardened_parahead_ack_email_and_multiline_author {
    my $fx = setup_lint_fx();
    fx_write($fx, '.env', "ANON=true\n");
    fx_write($fx, 'manus/secs/01_leaks.tex', <<'TEX');
Anonymous contact: alice@uni.edu
\email{anonymous@example.com} and bob@uni.edu
Anonymous review \author{Alice Smith}
\author{Anonymous Authors \and Jane Doe}
\author{
  Anonymous Authors \\
  Jane Doe
}
\parahead{Acknowledgments} Thanks.
\author{Anonymous Authors}
\author{
  Anonymous Authors
}
\correspondence{\email{anonymous@example.com}}
TEX
    my $res = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($res->{rc}, 1, $res->{stdout} . $res->{stderr});
    assert_in('FAIL: ANON=true and 6 possible identity leak(s):', $res->{stdout});
    for my $ln (1, 2, 3, 4, 5, 9) {
        assert_in("manus/secs/01_leaks.tex:$ln:", $res->{stdout});
    }
    for my $cln (10, 11, 12, 13, 14) {
        assert_not_in("manus/secs/01_leaks.tex:$cln:", $res->{stdout});
    }
}

sub lint_test_promptbox_skip_and_contributions_anon {
    my $fx = setup_lint_fx();
    fx_write($fx, 'manus/secs/01_prompt.tex', <<'TEX');
\begin{promptbox}[System Prompt]
I hope this helps. This section delves into the evolving landscape and stands as a testament to simplicity.
\end{promptbox}
TEX
    my $r_prose = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($r_prose->{rc}, 0, $r_prose->{stdout} . $r_prose->{stderr});
    assert_not_in('prose review (', $r_prose->{stdout});

    fx_write($fx, '.env', "ANON=true\n");
    fx_write($fx, 'manus/secs/01_prompt.tex', <<'TEX');
\section{Our Contributions}
\subsection{Summary of Contributions}
\parahead{Contributions} Key technical contributions follow.
\begin{contributions}
Author A designed the study.
\end{contributions}
\section*{Author Contributions}
\subsection*{Authors' Contributions}
\section*{Contributions.}
TEX
    my $r_anon = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($r_anon->{rc}, 1, $r_anon->{stdout} . $r_anon->{stderr});
    assert_in('FAIL: ANON=true and 4 possible identity leak(s):', $r_anon->{stdout});
    for my $ln (4, 7, 8, 9) {
        assert_in("manus/secs/01_prompt.tex:$ln:", $r_anon->{stdout});
    }
    for my $cln (1, 2, 3) {
        assert_not_in("manus/secs/01_prompt.tex:$cln:", $r_anon->{stdout});
    }
}

sub lint_test_fls_freshness_blg_log_checks_verbatim_todo_and_utf8_prose {
    my $fx = setup_lint_fx();
    fx_write($fx, 'manus/secs/01_intro.tex', "Clean intro.\n");
    fx_write($fx, 'manus/secs/02_unwired.tex', "Unwired draft.\n");
    fx_write($fx, 'manus/bibs/reference.bib', "\@article{a, title={A}}\n");
    my $pdf   = "$fx->{paper}/wkdrs/builds/main.pdf";
    my @st    = stat($pdf);
    my $old   = $st[9] - 120;
    my $newer = $st[9] + 60;
    for my $p ('manus/main.tex', 'manus/secs/01_intro.tex', 'manus/bibs/reference.bib') {
        utime($old, $old, "$fx->{paper}/$p");
    }
    utime($newer, $newer, "$fx->{paper}/manus/secs/02_unwired.tex");
    fx_write($fx, 'wkdrs/builds/main.fls', "PWD $fx->{paper}/manus\nINPUT main.tex\nINPUT secs/01_intro.tex\n");
    fx_write($fx, 'wkdrs/builds/main.fdb_latexmk', "  \"bibs/reference.bib\" 0 1 hash \"\"\n");

    my $res_clean = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($res_clean->{rc}, 0, $res_clean->{stdout} . $res_clean->{stderr});
    assert_not_in('these sources changed after the reused build', $res_clean->{stdout});

    utime($newer, $newer, "$fx->{paper}/manus/bibs/reference.bib");
    my $res_stale = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($res_stale->{rc}, 0, $res_stale->{stdout} . $res_stale->{stderr});
    assert_in('these sources changed after the reused build', $res_stale->{stdout});
    assert_in('manus/bibs/reference.bib', $res_stale->{stdout});
    utime($old, $old, "$fx->{paper}/manus/bibs/reference.bib");

    fx_write($fx, 'wkdrs/builds/main.log',
        "Output written on main.pdf (2 pages, 100 bytes).\n"
      . "LaTeX Warning: Label `sec:a' multiply defined.\n"
      . "LaTeX Warning: Label(s) may have changed. Rerun to get cross-references right.\n"
      . "Missing character: There is no 中 in font cmr10!\n");
    my $res_log = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($res_log->{rc}, 0, $res_log->{stdout} . $res_log->{stderr});
    assert_in('multiply-defined label(s)', $res_log->{stdout});
    assert_in('Label(s) may have changed', $res_log->{stdout});
    assert_in('1 missing character(s)', $res_log->{stdout});
    fx_write($fx, 'wkdrs/builds/main.log', "Output written on main.pdf (2 pages, 100 bytes).\n");

    fx_write($fx, 'wkdrs/builds/main.blg', "I found no \\citation commands---while reading file main.aux\n");
    my $res_blg_w = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($res_blg_w->{rc}, 0, $res_blg_w->{stdout} . $res_blg_w->{stderr});
    assert_in('no citations or empty bibliography', $res_blg_w->{stdout});

    fx_write($fx, 'wkdrs/builds/main.blg', "There was 1 error message\n");
    my $res_blg_e = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($res_blg_e->{rc}, 1, $res_blg_e->{stdout} . $res_blg_e->{stderr});
    assert_in('bibliography log wkdrs/builds/main.blg reports error(s)', $res_blg_e->{stdout});
    unlink "$fx->{paper}/wkdrs/builds/main.blg";

    fx_write($fx, 'manus/secs/01_intro.tex', <<'TEX');
\begin{verbatim}
\todo{ignore in verbatim}
I hope this helps.
\end{verbatim}
\begin{quote}
I hope this helps.
\end{quote}
\begin{align}
I hope this helps.
\end{align}
Ignore \verb|\todo{inline verb}| and \\todo{linebreak}.
See \url{https://example.org/a%20b} and \todo[inline]{real one}.

希望这对您有帮助。
TEX
    utime($old, $old, "$fx->{paper}/manus/secs/01_intro.tex");
    my %env_c = (%{ $fx->{env} }, LC_ALL => 'C');
    my $res_c = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build'], env => \%env_c);
    assert_num_eq($res_c->{rc}, 1, $res_c->{stdout} . $res_c->{stderr});
    assert_in('FAIL: 1 todo marker(s)', $res_c->{stdout});
    assert_in('manus/secs/01_intro.tex:12:', $res_c->{stdout});
    assert_in('manus/secs/01_intro.tex:14: prose review (chatbot-residue)', $res_c->{stdout});
    for my $sln (3, 6, 9) {
        assert_not_in("manus/secs/01_intro.tex:$sln: prose review", $res_c->{stdout});
    }
}

# =====================================================================
# 7. InputsTests
# =====================================================================
sub inputs_test_helpers_and_todo_awk {
    my $fx = new_fixture();
    fx_copy($fx, 'execs/scpts/inputs.sh');
    fx_write($fx, 'u.env',
        "\x{feff}# header\nexport RESEARCH_HOME=  \"../proj\"  # comment\n"
      . "QUOTED=\"a # b\" # tail\nURL=https://example.org/p#sec # note\n"
      . "ANON=true  # inline\n");
    fx_write($fx, 'u_story.md', "---\ncycle: cvpr_2027 # active\n---\n\nBody text:\ncycle: fake_2099\n");
    fx_write($fx, 'u_todos.tex', <<'TEX');
Line break \\todo{not}
Real \todo{one} and \todo[inline]{two} and \todo[opt={a [b] c}]{three}
See \url{https://example.com/a%20b} and \todo{four}
\begin{verbatim}
\todo{in verbatim}
\end{verbatim}
\begin{lstlisting}
\todo{in lstlisting}
\end{lstlisting}
\begin{minted}{python}
\todo{in minted}
\end{minted}
\todo[inline]%
{five}
TEX
    my $script = <<'SH';
source execs/scpts/inputs.sh
[[ "$(stage_env_value RESEARCH_HOME u.env)" == "../proj" ]] || exit 11
[[ "$(stage_env_value QUOTED u.env)" == "a # b" ]] || exit 12
[[ "$(stage_env_value URL u.env)" == "https://example.org/p#sec" ]] || exit 13
[[ "$(stage_env_value ANON u.env 1)" == "true  # inline" ]] || exit 14
[[ "$(stage_yml_value u_story.md cycle C)" == "cvpr_2027" ]] || exit 15
[[ "$(LC_ALL=C awk "${STAGE_TEX_AWK}${STAGE_TODO_AWK}" u_todos.tex)" == "5" ]] || exit 16
hits="$(LC_ALL=C awk "${STAGE_TEX_AWK}${STAGE_TODO_HITS_AWK}" u_todos.tex)"
[[ "$(printf "%s\n" "${hits}" | wc -l | tr -d " ")" == "5" ]] || exit 17
printf "%s\n" "${hits}" | grep -qF "u_todos.tex:13:" || exit 18
SH
    my $res = fx_run($fx, ['bash', '-euo', 'pipefail', '-c', $script]);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
}

sub inputs_test_fdb_absent_bib_ignored_until_created_while_present_bib_deletion_stales {
    my $fx = new_fixture();
    fx_copy($fx, 'execs/scpts/inputs.sh');
    fx_write($fx, 'manus/main.tex', "\\documentclass{article}\n\\begin{document}Hi\\end{document}\n");
    fx_write($fx, 'wkdrs/builds/main.pdf', "%PDF-1.4\n");
    fx_write($fx, 'wkdrs/builds/main.fls', "PWD $fx->{paper}/manus\nINPUT main.tex\nOUTPUT ../wkdrs/builds/main.pdf\n");
    fx_write($fx, 'wkdrs/builds/main.fdb_latexmk',
        "[\"bibtex main\"] 0 \"main.aux\" \"main.bbl\" \"main\" 0 0\n"
      . "  \"bibs/reference.bib\" 0 -1 0 \"\"\n");
    my $now = time();
    utime($now - 10, $now - 10, "$fx->{paper}/manus/main.tex");
    utime($now, $now, "$fx->{paper}/wkdrs/builds/main.pdf");

    my $check_state = <<'SH';
source execs/scpts/inputs.sh
stage_collect_inputs manus/main.tex wkdrs/builds/main.fls
stage_build_freshness wkdrs/builds/main.pdf
printf "%s\n" "${STAGE_BUILD_STATE}"
SH
    my $r1 = fx_run($fx, ['bash', '-euo', 'pipefail', '-c', $check_state]);
    assert_num_eq($r1->{rc}, 0, $r1->{stderr});
    (my $o1 = $r1->{stdout}) =~ s/\s+\z//;
    assert_eq($o1, 'current');

    fx_write($fx, 'manus/bibs/reference.bib', "\@misc{a, title={A}}\n");
    utime($now + 10, $now + 10, "$fx->{paper}/manus/bibs/reference.bib");
    my $r2 = fx_run($fx, ['bash', '-euo', 'pipefail', '-c', $check_state]);
    assert_num_eq($r2->{rc}, 0, $r2->{stderr});
    (my $o2 = $r2->{stdout}) =~ s/\s+\z//;
    assert_eq($o2, 'stale');

    fx_write($fx, 'wkdrs/builds/main.fdb_latexmk',
        "[\"bibtex main\"] 0 \"main.aux\" \"main.bbl\" \"main\" 0 0\n"
      . "  \"bibs/reference.bib\" 1700000000 20 deadbeef \"\"\n");
    unlink "$fx->{paper}/manus/bibs/reference.bib";
    my $r3 = fx_run($fx, ['bash', '-euo', 'pipefail', '-c', $check_state]);
    assert_num_eq($r3->{rc}, 0, $r3->{stderr});
    (my $o3 = $r3->{stdout}) =~ s/\s+\z//;
    assert_eq($o3, 'stale');
}

# =====================================================================
# 8. RefsAndRekeyTests
# =====================================================================
sub setup_refs_rekey_fx {
    my $fx = new_fixture();
    fx_copy($fx, 'execs/scpts/inputs.sh');
    fx_copy($fx, '.agents/scripts/refs.sh');
    fx_copy($fx, '.agents/scripts/rekey.sh');
    return $fx;
}

sub rr_test_rekey_dry_run_swap_cascade_and_single_asset {
    my $fx = setup_refs_rekey_fx();
    fx_write($fx, 'manus/main.tex',
        "\\documentclass{stys/stage}\n\\graphicspath{{figs/srcs/}}\n\\begin{document}\n"
      . "\\input{secs/01_intro}\n\\input{secs/02_method}\n\\input{secs/03_eval}\n"
      . "\\input{secs/10_appx}\n\\end{document}\n");
    fx_write($fx, 'manus/secs/01_intro.tex', "\\section{Intro}\n");
    fx_write($fx, 'manus/secs/02_method.tex', "\\section{Method}\n\\input{figs/02_arch}\n\\input{tabs/02_params}\n");
    fx_write($fx, 'manus/secs/03_eval.tex', "\\section{Eval}\n\\input{figs/03_curve}\n\\input{tabs/03_scores}\n");
    fx_write($fx, 'manus/secs/10_appx.tex', "\\section{Appx}\n");
    fx_write($fx, 'manus/figs/02_arch.tex', "\\includegraphics{02_arch}\n\\includegraphics{figs/srcs/02_arch/layer.pdf}\n");
    fx_write($fx, 'manus/figs/srcs/02_arch.pdf', 'arch pdf');
    fx_write($fx, 'manus/figs/srcs/02_arch.sources.md', 'sources');
    fx_write($fx, 'manus/figs/srcs/02_arch/layer.pdf', 'layer pdf');
    fx_write($fx, 'manus/figs/03_curve.tex', "\\includegraphics{figs/srcs/03_curve.pdf}\n");
    fx_write($fx, 'manus/figs/srcs/03_curve.pdf', 'curve pdf');
    fx_write($fx, 'manus/tabs/02_params.tex', "params\n");
    fx_write($fx, 'manus/tabs/03_scores.tex', "scores\n");
    fx_write($fx, 'notes/outline.md', <<'MD');
## Sections
| # | File | Title | Status |
| --- | --- | --- | --- |
| 02 | 02_method.tex | Method | drafted |
| 03 | 03_eval.tex | Eval | drafted |

### 02_method
Uses `manus/figs/02_arch.tex` and `manus/tabs/02_params.tex`.

### 03_eval
Uses `manus/figs/03_curve.tex` and `manus/tabs/03_scores.tex`.
MD
    fx_write($fx, 'notes/claims.md', "| C1 | `manus/secs/02_method.tex` | drafted |\n| C2 | `03_eval.tex` | drafted |\n");
    fx_write($fx, 'notes/adopt.md', "Original `manus/secs/02_method.tex`.\n");
    fx_write($fx, 'notes/refs/refs_index.md', "| Citekey | Used in sections |\n| --- | --- |\n| k1 | manus/secs/02_method.tex |\n");
    fx_write($fx, 'tasks/cvpr_promises.md', "- [ ] Update `manus/secs/02_method.tex`\n- [x] Done `manus/secs/02_method.tex`\n");
    fx_write($fx, 'tasks/adopt.md', "- [ ] Historical `manus/secs/02_method.tex`\n");
    fx_write($fx, 'cycls/cvpr_2027/venue.yml', "venue: CVPR\nstatus: active\n");
    fx_write($fx, 'cycls/cvpr_2027/response/RESPONSE_2026-09-01.md', "Updated `manus/secs/02_method.tex`.\n");
    fx_write($fx, 'cycls/iclr_2026/venue.yml', "venue: ICLR\nstatus: completed\n");
    fx_write($fx, 'cycls/iclr_2026/response/RESPONSE_2026-01-01.md', "Frozen `manus/secs/02_method.tex`.\n");

    fx_git($fx, ['init', '-q']);
    fx_git($fx, ['add', '-A']);
    fx_git($fx, ['commit', '-qm', 'init']);

    my $dry = fx_run($fx, ['bash', '.agents/scripts/rekey.sh', '--dry-run', 'map', '02=03', '03=02']);
    assert_num_eq($dry->{rc}, 0, $dry->{stdout} . $dry->{stderr});
    assert_in('Dry run', $dry->{stdout});
    assert_eq(fx_git($fx, ['status', '--porcelain']), '');

    my $swap = fx_run($fx, ['bash', '.agents/scripts/rekey.sh', 'map', '02=03', '03=02']);
    assert_num_eq($swap->{rc}, 0, $swap->{stdout} . $swap->{stderr});
    assert_in('refs.sh --sync-index', $swap->{stdout});
    assert_true(-f "$fx->{paper}/manus/secs/03_method.tex");
    assert_true(-f "$fx->{paper}/manus/secs/02_eval.tex");
    assert_true(-f "$fx->{paper}/manus/figs/03_arch.tex");
    assert_true(-f "$fx->{paper}/manus/figs/srcs/03_arch.sources.md");
    assert_true(-f "$fx->{paper}/manus/figs/srcs/03_arch/layer.pdf");
    assert_false(-e "$fx->{paper}/manus/secs/02_method.tex");
    assert_in('\input{secs/03_method}', read_text("$fx->{paper}/manus/main.tex"));
    assert_in('\input{secs/02_eval}', read_text("$fx->{paper}/manus/main.tex"));
    assert_in('\includegraphics{03_arch}', read_text("$fx->{paper}/manus/figs/03_arch.tex"));
    assert_in('\includegraphics{figs/srcs/03_arch/layer.pdf}', read_text("$fx->{paper}/manus/figs/03_arch.tex"));
    my $outline = read_text("$fx->{paper}/notes/outline.md");
    assert_in('| 03 | 03_method.tex | Method | drafted |', $outline);
    assert_in('| 02 | 02_eval.tex | Eval | drafted |', $outline);
    assert_in('### 03_method', $outline);
    assert_in('### 02_eval', $outline);
    my $claims = read_text("$fx->{paper}/notes/claims.md");
    assert_in('`manus/secs/03_method.tex`', $claims);
    assert_in('`02_eval.tex`', $claims);
    assert_in('02_method.tex', read_text("$fx->{paper}/notes/adopt.md"));
    assert_in('02_method.tex', read_text("$fx->{paper}/tasks/adopt.md"));
    assert_in('- [ ] Update `manus/secs/03_method.tex`', read_text("$fx->{paper}/tasks/cvpr_promises.md"));
    assert_in('- [x] Done `manus/secs/02_method.tex`', read_text("$fx->{paper}/tasks/cvpr_promises.md"));
    assert_in('03_method.tex', read_text("$fx->{paper}/cycls/cvpr_2027/response/RESPONSE_2026-09-01.md"));
    assert_in('02_method.tex', read_text("$fx->{paper}/cycls/iclr_2026/response/RESPONSE_2026-01-01.md"));

    my $mv_fig = fx_run($fx, ['bash', '.agents/scripts/rekey.sh', 'move', 'manus/figs/03_arch.tex', 'manus/figs/03_pipeline.tex']);
    assert_num_eq($mv_fig->{rc}, 0, $mv_fig->{stdout} . $mv_fig->{stderr});
    assert_true(-f "$fx->{paper}/manus/figs/03_pipeline.tex");
    assert_true(-f "$fx->{paper}/manus/figs/srcs/03_pipeline.sources.md");
    assert_true(-f "$fx->{paper}/manus/figs/srcs/03_pipeline/layer.pdf");
    assert_in('\input{figs/03_pipeline}', read_text("$fx->{paper}/manus/secs/03_method.tex"));
}

sub rr_test_refs_scan_sync_index_and_rename {
    my $fx = setup_refs_rekey_fx();
    fx_write($fx, 'manus/main.tex', "\\documentclass{stys/stage}\n\\begin{document}\n\\input{secs/01_intro}\n\\input{secs/02_method}\n\\end{document}\n");
    fx_write($fx, 'manus/secs/01_intro.tex', <<'TEX');
See \cite{wang2024}, \citep[p.~2]{wang2024b,missing2026}, \citetext{notkey}, and \url{https://a/b%20c} \cite{dup2024a}.
% \cite{commented2026}
Ignore \verb|\cite{verb2026}|.
\begin{verbatim}
\cite{inverb2026}
\end{verbatim}
TEX
    fx_write($fx, 'manus/secs/02_method.tex', "Build on \\citet{wang2024} and \\cite{dup2024b}.\n");
    fx_write($fx, 'manus/bibs/reference.bib',
        "\@article{wang2024, title={A}, doi={10.1000/primary}}\n"
      . "\@article{wang2024b, title={B}, doi={10.1000/followup}}\n"
      . "\@article{dup2024a, title={C}, doi={https://doi.org/10.1000/SHARED}}\n"
      . "\@article{dup2024b, title={D}, doi={10.1000/shared}}\n"
      . "\@article{unused2023, title={U}}\n");
    fx_write($fx, 'notes/refs/refs_index.md',
        "---\nupdated: 2026-09-01\n---\n"
      . "## 2. Papers with notes\n"
      . "| Citekey | Note | Used in sections |\n| --- | --- | --- |\n"
      . "| `wang2024`† | [WANG.md](WANG.md) | 01 |\n"
      . "| `wang2024b` | [wang2024b.md](wang2024b.md) | |\n"
      . "| `dup2024a` | — | 01 |\n"
      . "| `dup2024b` | — | 02 |\n");
    fx_write($fx, 'notes/refs/WANG.md', "---\nbibkey: wang2024\n---\n# WANG\n");
    fx_write($fx, 'notes/refs/wang2024b.md', "# wang2024b\n- Bibkey: wang2024b\n");
    fx_write($fx, 'tasks/cites_followups.md', "- [ ] Check wang2024 vs wang2024b\n- [x] Closed wang2024\n");
    fx_write($fx, 'wkdrs/builds/main.fls', "PWD $fx->{paper}/manus\nINPUT main.tex\nINPUT secs/01_intro.tex\nINPUT secs/02_method.tex\n");

    my $scan = fx_run($fx, ['bash', '.agents/scripts/refs.sh', '--scan']);
    assert_num_eq($scan->{rc}, 0, $scan->{stdout} . $scan->{stderr});
    assert_in('cited_keys: 5', $scan->{stdout});
    assert_in('missing_from_bib: missing2026', $scan->{stdout});
    assert_in('unused_in_manus: unused2023', $scan->{stdout});
    assert_in('duplicate_dois: 10.1000/shared (dup2024a, dup2024b)', $scan->{stdout});
    assert_in('missing_reading_notes: dup2024a, dup2024b, missing2026', $scan->{stdout});
    assert_not_in('wang2024,', $scan->{stdout});
    for my $ign ('commented2026', 'verb2026', 'inverb2026', 'notkey') {
        assert_not_in($ign, $scan->{stdout});
    }

    my $sync = fx_run($fx, ['bash', '.agents/scripts/refs.sh', '--sync-index']);
    assert_num_eq($sync->{rc}, 0, $sync->{stdout} . $sync->{stderr});
    assert_in('| `wang2024`† | [WANG.md](WANG.md) | manus/secs/01_intro.tex, manus/secs/02_method.tex |', read_text("$fx->{paper}/notes/refs/refs_index.md"));
    my $scan2 = fx_run($fx, ['bash', '.agents/scripts/refs.sh', '--scan']);
    assert_in('used_in_sections_drift: 0', $scan2->{stdout});

    my $col = fx_run($fx, ['bash', '.agents/scripts/refs.sh', '--rename', 'wang2024', 'wang2024b']);
    assert_num_eq($col->{rc}, 1, $col->{stdout} . $col->{stderr});

    my $ren = fx_run($fx, ['bash', '.agents/scripts/refs.sh', '--rename', 'wang2024', 'smith2024']);
    assert_num_eq($ren->{rc}, 0, $ren->{stdout} . $ren->{stderr});
    assert_in('\cite{smith2024}', read_text("$fx->{paper}/manus/secs/01_intro.tex"));
    assert_in('wang2024b', read_text("$fx->{paper}/manus/secs/01_intro.tex"));
    assert_in('@article{smith2024,', read_text("$fx->{paper}/manus/bibs/reference.bib"));
    assert_in('`smith2024`†', read_text("$fx->{paper}/notes/refs/refs_index.md"));
    assert_in('bibkey: smith2024', read_text("$fx->{paper}/notes/refs/WANG.md"));
    my $tasks_txt = read_text("$fx->{paper}/tasks/cites_followups.md");
    assert_in('- [ ] Check smith2024 vs wang2024b', $tasks_txt);
    assert_in('- [x] Closed wang2024', $tasks_txt);
}

# =====================================================================
# 9. ConfigTests
# =====================================================================
sub config_test_vscode_settings_is_valid_jsonc {
    my $raw = read_text("$ROOT/.vscode/settings.json");
    (my $stripped = $raw) =~ s{"(?:\\.|[^"\\])*"|//[^\n]*}{substr($&, 0, 1) eq '"' ? $& : ''}ge;
    my $data = decode_json(encode('UTF-8', $stripped));
    assert_true(exists $data->{'latex-workshop.latex.autoClean.run'});
    assert_true(exists $data->{'latex-workshop.latex.tools'});
    assert_not_in('main-zh.tex', $raw);
    assert_false($data->{'[latex]'}{'editor.formatOnSave'});
    assert_false(exists $data->{'files.exclude'}{'**/.*/**'});
    assert_eq($data->{'latex-workshop.latex.outDir'}, '%WORKSPACE_FOLDER%/wkdrs/builds');

    my %ext = map { $_ => 1 } @{ $data->{'latex-workshop.latex.external.build.args'} };
    assert_true($ext{'%WORKSPACE_FOLDER%/execs/run.sh'});
    assert_true($ext{'--outdir'});
    assert_true($ext{'%OUTDIR%'});

    my %magic = map { $_ => 1 } @{ $data->{'latex-workshop.latex.magic.args'} };
    assert_true($magic{'-recorder'});

    my %inc = map { $_ => 1 } @{ $data->{'latex-workshop.latex.search.rootFiles.include'} };
    my %exc = map { $_ => 1 } @{ $data->{'latex-workshop.latex.search.rootFiles.exclude'} };
    assert_true($inc{'**/manus/main.tex'});
    assert_true($exc{'**/cycls/**'});
    assert_true($exc{'**/wkdrs/**'});

    my @indent_args = @{ $data->{'latex-workshop.formatting.latexindent.args'} };
    assert_false(scalar(grep { $_ eq '-m' } @indent_args));
    assert_false(scalar(grep { index($_, '-l') == 0 } @indent_args));

    for my $tool (@{ $data->{'latex-workshop.latex.tools'} }) {
        my %targs = map { $_ => 1 } @{ $tool->{args} };
        assert_true($targs{'-recorder'});
        assert_in('stys//', $tool->{env}{TEXINPUTS});
        assert_in('stys//', $tool->{env}{BSTINPUTS});
    }
}

sub config_test_gitignore_cursorignore_editorconfig_and_latexmkrc {
    my %gi = map { $_ => 1 } split /\r?\n/, read_text("$ROOT/.gitignore");
    for my $pat ('*.xdv', '*.synctex(busy)', '*.bcf', '*.run.xml', '!/mates/**', '.build/', '.env.*', '!.env.example', '.claude/settings.local.json', '.pi/npm/', '.pi/git/', '.pi/sessions/') {
        assert_true($gi{$pat}, "missing .gitignore pattern: $pat");
    }
    my %ci = map { $_ => 1 } split /\r?\n/, read_text("$ROOT/.cursorignore");
    for my $pat ('!/mates/**', '.build/', '.env.*', '!.env.example', '.claude/settings.local.json', '.pi/npm/', '.pi/git/', '.pi/sessions/') {
        assert_true($ci{$pat}, "missing .cursorignore pattern: $pat");
    }
    my $ec = read_text("$ROOT/.editorconfig");
    assert_in('[manus/figs/srcs/**]', $ec);
    assert_in('insert_final_newline = unset', $ec);
    assert_not_in('insert_final_newline = false', $ec);
    my $rc = read_text("$ROOT/latexmkrc");
    assert_in('defined &set_tex_cmds', $rc);
}

# =====================================================================
# 10. BuildTests
# =====================================================================
sub build_test_editor_build_retains_inputs_for_read_only_lint {
    return 'SKIP: latexmk unavailable' unless defined which_exe('latexmk');
    my $fx = new_fixture();
    copy_tree("$ROOT/manus", "$fx->{paper}/manus");
    for my $rel ('execs/run.sh', 'execs/scpts/inputs.sh', 'execs/scpts/lint.sh', 'execs/scpts/fmt.sh', 'latexmkrc', '.latexindent.yaml') {
        fx_copy($fx, $rel);
    }
    fx_write($fx, '.env', "LATEX_ENGINE=pdflatex\nANON=false\n");
    my $settings  = read_text("$ROOT/.vscode/settings.json");
    my ($cleanup) = ($settings =~ /"latex-workshop\.latex\.autoClean\.run":\s*"([^"]+)"/);
    my $built     = fx_run($fx, ['bash', 'execs/run.sh']);
    assert_num_eq($built->{rc}, 0, $built->{stdout} . $built->{stderr});
    if (defined($cleanup) && ($cleanup eq 'onBuilt' || $cleanup eq 'onSucceeded')) {
        fx_run($fx, ['bash', 'execs/run.sh', '-c'], check => 1);
    }
    my $checked = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($checked->{rc}, 1, $checked->{stdout} . $checked->{stderr});
    assert_in('FAIL: 1 todo marker(s)', $checked->{stdout});
    assert_in('1 hard failure(s), 0 warning(s)', $checked->{stdout});
    assert_true(-f "$fx->{paper}/wkdrs/builds/main.log");
    assert_true(-f "$fx->{paper}/wkdrs/builds/main.pdf");
}

sub build_test_subdirectory_build_writes_synctex {
    return 'SKIP: latexmk unavailable' unless defined which_exe('latexmk');
    my $fx = new_fixture();
    copy_tree("$ROOT/manus", "$fx->{paper}/manus");
    for my $rel ('execs/run.sh', 'execs/scpts/inputs.sh', 'latexmkrc') {
        fx_copy($fx, $rel);
    }
    fx_write($fx, '.env', "LATEX_ENGINE=pdflatex\nANON=false\n");
    my $built = fx_run($fx, ['bash', '../execs/run.sh'], cwd => "$fx->{paper}/manus");
    assert_num_eq($built->{rc}, 0, $built->{stdout} . $built->{stderr});
    assert_true(-f "$fx->{paper}/wkdrs/builds/main.pdf");
    assert_true(-f "$fx->{paper}/wkdrs/builds/main.synctex.gz");
}

sub build_test_run_sh_preserves_texinputs_trailing_colon_and_xelatex_lualatex_clean {
    return 'SKIP: latexmk unavailable' unless defined which_exe('latexmk');
    my $fx = new_fixture();
    copy_tree("$ROOT/manus", "$fx->{paper}/manus");
    for my $rel ('execs/run.sh', 'execs/scpts/inputs.sh', 'latexmkrc') {
        fx_copy($fx, $rel);
    }
    my %env_custom = (
        %{ $fx->{env} },
        TEXINPUTS    => "$fx->{base}/custom-tex",
        BSTINPUTS    => "$fx->{base}/custom-bst",
        LATEX_ENGINE => 'pdflatex',
    );
    my $built = fx_run($fx, ['bash', 'execs/run.sh'], env => \%env_custom);
    assert_num_eq($built->{rc}, 0, $built->{stdout} . $built->{stderr});

    for my $engine ('xelatex', 'lualatex') {
        next unless defined which_exe($engine);
        my %env_eng = (%{ $fx->{env} }, LATEX_ENGINE => $engine);
        my $res     = fx_run($fx, ['bash', 'execs/run.sh', '-gg'], env => \%env_eng, timeout => 120);
        assert_num_eq($res->{rc}, 0, "engine=$engine " . $res->{stdout} . $res->{stderr});
        assert_not_in('TU/phv', read_text("$fx->{paper}/wkdrs/builds/main.log"), "engine=$engine");
    }
}

sub build_test_real_build_clearpage_refs_and_appx_page_limit {
    return 'SKIP: latexmk unavailable' unless defined which_exe('latexmk');
    my $fx = new_fixture();
    copy_tree("$ROOT/manus/stys", "$fx->{paper}/manus/stys");
    for my $rel ('execs/run.sh', 'execs/scpts/inputs.sh', 'execs/scpts/lint.sh', 'execs/scpts/fmt.sh', 'latexmkrc', '.latexindent.yaml') {
        fx_copy($fx, $rel);
    }
    fx_write($fx, '.env', "LATEX_ENGINE=pdflatex\nANON=false\n");
    fx_write($fx, 'notes/story.md', "---\ncycle: conf_2027\n---\n");
    fx_write($fx, 'cycls/conf_2027/venue.yml', "page_limit_main: 1\nreferences_in_limit: false\nconfirmed: 2026-08-01\n");

    fx_write($fx, 'manus/main.tex', <<'TEX');
\documentclass[twocolumn]{stys/stage}
\usepackage{stys/stage}
\title{Boundary Test}
\author{Anonymous Authors}
\begin{document}
\maketitle
\section{Introduction}
Main body text on page one.
\clearpage
\begin{thebibliography}{1}
\bibitem{a} Author. Paper. 2026.
\end{thebibliography}
\end{document}
TEX
    my $b1 = fx_run($fx, ['bash', 'execs/run.sh', '-gg']);
    assert_num_eq($b1->{rc}, 0, $b1->{stdout} . $b1->{stderr});
    my $c1 = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($c1->{rc}, 0, $c1->{stdout} . $c1->{stderr});
    assert_in('1 content pages', $c1->{stdout});

    fx_write($fx, 'manus/main.tex', <<'TEX');
\documentclass[twocolumn]{stys/stage}
\usepackage{stys/stage}
\title{Appendix Boundary Test}
\author{Anonymous Authors}
\begin{document}
\maketitle
\section{Introduction}
Main body text on page one.
\beginappendix
\section{Details}
Appendix text.
\begin{thebibliography}{1}
\bibitem{a} Author. Paper. 2026.
\end{thebibliography}
\end{document}
TEX
    my $b2 = fx_run($fx, ['bash', 'execs/run.sh', '-gg']);
    assert_num_eq($b2->{rc}, 0, $b2->{stdout} . $b2->{stderr});
    my $c2 = fx_run($fx, ['bash', 'execs/scpts/lint.sh', '--no-build']);
    assert_num_eq($c2->{rc}, 0, $c2->{stdout} . $c2->{stderr});
    assert_in('1 content pages (before the appendix on page 2', $c2->{stdout});
}

sub build_test_run_sh_engine_flags_magic_comment_clean_and_stage_bst {
    return 'SKIP: latexmk unavailable' unless defined which_exe('latexmk');
    my $fx = new_fixture();
    copy_tree("$ROOT/manus/stys", "$fx->{paper}/manus/stys");
    for my $rel ('execs/run.sh', 'execs/scpts/inputs.sh', 'latexmkrc') {
        fx_copy($fx, $rel);
    }
    my $info = fx_run($fx, ['bash', 'execs/run.sh', '-v']);
    assert_num_eq($info->{rc}, 0, $info->{stdout} . $info->{stderr});
    assert_in('Latexmk', $info->{stdout});

    fx_write($fx, '.env', "LATEX_ENGINE=xelatex\n");
    fx_write($fx, 'ext/deck.tex', "% !TeX program = pdflatex\n\\documentclass{article}\n\\begin{document}\nHello.\n\\end{document}\n");
    my $built_ext = fx_run($fx, ['bash', 'execs/run.sh', '--main=ext/deck.tex']);
    assert_num_eq($built_ext->{rc}, 0, $built_ext->{stdout} . $built_ext->{stderr});
    assert_in('engine: pdflatex;', $built_ext->{stdout});
    assert_true(-f "$fx->{paper}/ext/.build/deck.pdf");
    assert_true(-f "$fx->{paper}/ext/.build/deck.fls");
    assert_eq(read_text("$fx->{paper}/ext/.build/.gitignore"), "*\n");

    write_text("$fx->{paper}/ext/.build/deck.failed", "failed\n");
    my $cleaned = fx_run($fx, ['bash', 'execs/run.sh', '--main=ext/deck.tex', '-C']);
    assert_num_eq($cleaned->{rc}, 0, $cleaned->{stdout} . $cleaned->{stderr});
    assert_false(-e "$fx->{paper}/ext/.build/deck.failed");

    fx_write($fx, 'manus/bibs/reference.bib',
        "\@misc{webtool, author={Ada}, title={Tool}, year={2026}, url={https://example.org/tool}}\n"
      . "\@misc{preprint, author={Bob}, title={Pre}, year={2026}, eprint={arXiv:2601.12345}, archiveprefix={arXiv}, primaryclass={cs.CV}, url={https://arxiv.org/abs/2601.12345}}\n"
      . "\@article{artep, author={Cat}, title={Art}, journal={JMLR}, year={2026}, eprint={2602.00001}, archiveprefix={arXiv}}\n"
      . "\@unpublished{unpub, author={Dan}, title={Draft}, note={Working paper}, year={2026}, eprint={hal-01234}, archiveprefix={HAL}}\n");
    fx_write($fx, 'manus/main.tex', <<'TEX');
\documentclass[twocolumn]{stys/stage}
\usepackage{stys/stage}
\title{BST Test}
\author{Anonymous Authors}
\begin{document}
\maketitle
Refs: \citep{webtool,preprint,artep,unpub}.
\bibliographystyle{stage}
\bibliography{bibs/reference}
\end{document}
TEX
    my $built_bst = fx_run($fx, ['bash', 'execs/run.sh', '--engine=pdflatex', '-gg']);
    assert_num_eq($built_bst->{rc}, 0, $built_bst->{stdout} . $built_bst->{stderr});
    my $bbl = read_text("$fx->{paper}/wkdrs/builds/main.bbl");
    assert_in('URL \url{https://example.org/tool}', $bbl);
    assert_in('arXiv:2601.12345 [cs.CV]', $bbl);
    assert_not_in('arXiv preprint ', $bbl);
    assert_not_in('arXiv:arXiv:', $bbl);
    assert_not_in('https://arxiv.org/abs/2601.12345', $bbl);
    assert_in('arXiv:2602.00001', $bbl);
    assert_in('HAL:hal-01234', $bbl);
}

sub build_test_stage_sty_standalone_venue_portability {
    return 'SKIP: latexmk unavailable' unless defined which_exe('latexmk');
    my $fx = new_fixture();
    fx_copy($fx, 'manus/stys/stage.sty');
    for my $rel ('execs/run.sh', 'execs/scpts/inputs.sh', 'latexmkrc') {
        fx_copy($fx, $rel);
    }
    fx_write($fx, 'manus/main.tex', <<'TEX');
\documentclass{article}
\usepackage{stys/stage}
\usepackage{algorithm}
\usepackage{algpseudocode}
\begin{document}
\papertoc
\papertoc[all]
\section{Introduction}
\parahead{Venue fallback check}
See \figref{fig:demo}, \tabref{tab:demo}, \eqnref{eq:demo}, \algref{alg:demo}, and \algref{alg:demo}{ln:step}.
\begin{equation}\label{eq:demo}
x = 1 + 1.
\end{equation}
\begin{theorem}\label{thm:demo}
Every bounded monotone sequence converges.
\end{theorem}
\begin{lemma}\label{lem:demo}
Auxiliary bound holds under venue swap.
\end{lemma}
\begin{takeaway}[Key Finding]
Portable fallback renders cleanly without tcolorbox.
\end{takeaway}
\begin{promptbox}[System Prompt]
\textbf{Role:} Summarize verified metrics strictly from evidence.
\end{promptbox}
\begin{lstlisting}[language=Python]
def score(x):
    return x * 2
\end{lstlisting}
\begin{figure}[ht]
\centering
\fbox{Demo Figure}
\caption{Standalone figure.}
\label{fig:demo}
\end{figure}
\begin{table}[ht]
\tablestyle{4.5pt}{1.1}
\bandedtable
\caption{Standalone banded table.}
\label{tab:demo}
\begin{tabular}{lc}
\toprule
\rowcolor{LightBlue}
\topstrut\textbf{Method} & \textbf{Check}\botstrut \\
\midrule
\rowcolor{LightGray}
\topstrut STAGE & \cmark\botstrut \\
\bottomrule
\end{tabular}
\end{table}
\begin{algorithm}[ht]
\caption{Demo routine.}
\label{alg:demo}
\begin{algorithmic}[1]
\State $y \gets x$ \label{ln:step}
\end{algorithmic}
\end{algorithm}
\begin{acknowledgments}
We thank colleagues for feedback.
\end{acknowledgments}
\begin{contributions}
All authors contributed equally.
\end{contributions}
\appendix
\appendixtoc
\section{Details}
Appendix content.
\end{document}
TEX
    my $built = fx_run($fx, ['bash', 'execs/run.sh', '--engine=pdflatex', '-gg']);
    assert_num_eq($built->{rc}, 0, $built->{stdout} . $built->{stderr});
    assert_true(-f "$fx->{paper}/wkdrs/builds/main.pdf");
    my $fls = read_text("$fx->{paper}/wkdrs/builds/main.fls");
    my $log = read_text("$fx->{paper}/wkdrs/builds/main.log");
    assert_not_in('tcolorbox.sty', $fls);
    assert_not_in('tcolorbox.sty', $log);
    assert_not_in('tikz.sty',      $fls);
    assert_not_in('tikz.sty',      $log);
    assert_not_in('There were undefined references', $log);
    assert_not_in('LaTeX Warning: Reference',        $log);
    if (defined which_exe('pdftotext')) {
        my $txt = fx_run($fx, ['pdftotext', 'wkdrs/builds/main.pdf', '-']);
        assert_num_eq($txt->{rc}, 0, $txt->{stderr});
        for my $want (
            'Theorem 1', 'Lemma 1', 'Key Finding', 'System Prompt',
            'Figure 1', 'Table 1', 'Algorithm 1', 'Algorithm 1.1',
            'Acknowledgments', 'Author Contributions',
        ) {
            assert_in($want, $txt->{stdout});
        }
        assert_not_in('Contents', $txt->{stdout});
        assert_not_in('[all]',    $txt->{stdout});
    }
}

sub build_test_stage_cls_main_toc_modes {
    return 'SKIP: latexmk unavailable'   unless defined which_exe('latexmk');
    return 'SKIP: pdftotext unavailable' unless defined which_exe('pdftotext');
    if (defined which_exe('kpsewhich')) {
        my $etoc_chk = run_proc(cmd => ['kpsewhich', 'etoc.sty'], timeout => 15);
        return 'SKIP: etoc.sty unavailable' unless $etoc_chk->{rc} == 0 && $etoc_chk->{stdout} =~ /\S/;
    }

    my $fx = new_fixture();
    copy_tree("$ROOT/manus/stys", "$fx->{paper}/manus/stys");
    for my $rel ('execs/run.sh', 'execs/scpts/inputs.sh', 'latexmkrc') {
        fx_copy($fx, $rel);
    }
    fx_write($fx, 'manus/bibs/reference.bib', <<'BIB');
@article{demo2026,
  author  = {Ada Lovelace},
  title   = {Analytical Engine Notes},
  journal = {Journal of Computing},
  year    = {2026}
}
BIB

    my $pdf_page_streams = sub {
        my ($pdf_path) = @_;
        my $pdf = read_bytes($pdf_path);
        my %objs;
        while ($pdf =~ /(?:^|\r?\n)(\d+)\s+0\s+obj\b(.*?)\bendobj/gs) {
            $objs{$1} = $2;
        }
        for my $id (keys %objs) {
            my $b = $objs{$id};
            next unless $b =~ m{/Type\s*/ObjStm\b};
            my ($n)     = ($b =~ m{/N\s+(\d+)});
            my ($first) = ($b =~ m{/First\s+(\d+)});
            next unless defined $n && defined $first && $b =~ /stream\r?\n(.*?)\r?\nendstream/s;
            my $dec = Compress::Zlib::uncompress($1);
            next unless defined $dec;
            my $hdr  = substr($dec, 0, $first);
            my $data = substr($dec, $first);
            my @nums = ($hdr =~ /(\d+)/g);
            for (my $i = 0; $i < 2 * $n; $i += 2) {
                my ($oid, $off) = ($nums[$i], $nums[$i + 1]);
                my $end = ($i + 3 < 2 * $n) ? $nums[$i + 3] : length($data);
                $objs{$oid} = substr($data, $off, $end - $off);
            }
        }
        my ($catalog)    = grep { $objs{$_} =~ m{/Type\s*/Catalog\b} } keys %objs;
        my ($root_pages) = defined($catalog) ? ($objs{$catalog} =~ m{/Pages\s+(\d+)\s+0\s+R}) : ();
        assert_true(defined($root_pages), "could not locate PDF /Pages root in $pdf_path");
        my @page_ids;
        my $collect;
        $collect = sub {
            my ($id) = @_;
            my $body = $objs{$id} // '';
            if ($body =~ m{/Type\s*/Pages\b}) {
                my ($kids) = ($body =~ m{/Kids\s*\[([^\]]*)\]}s);
                while (defined($kids) && $kids =~ /(\d+)\s+0\s+R/g) {
                    $collect->($1);
                }
            } elsif ($body =~ m{/Type\s*/Page\b}) {
                push @page_ids, $id;
            }
        };
        $collect->($root_pages);
        my @streams;
        for my $pid (@page_ids) {
            my $pbody = $objs{$pid} // '';
            my @cids;
            if ($pbody =~ m{/Contents\s+(\d+)\s+0\s+R}) {
                @cids = ($1);
            } elsif ($pbody =~ m{/Contents\s*\[([^\]]*)\]}s) {
                my $list = $1;
                push @cids, $1 while $list =~ /(\d+)\s+0\s+R/g;
            }
            my $s = '';
            for my $cid (@cids) {
                if (($objs{$cid} // '') =~ /stream\r?\n(.*?)\r?\nendstream/s) {
                    my $raw = $1;
                    my $dec = Compress::Zlib::uncompress($raw);
                    $s .= defined($dec) ? $dec : $raw;
                }
            }
            push @streams, $s;
        }
        return \@streams;
    };

    my $re_blue      = qr/0\.117\d*\s+0\.294\d*\s+0\.478\d*\s+rg/;
    my $re_ink       = qr/0\.066\d*\s+0\.066\d*\s+0\.066\d*\s+rg/;
    my $re_dot       = qr/0\.631\d*\s+0\.631\d*\s+0\.666\d*\s+rg/;
    my $re_rulemid   = qr/0\.443\d*\s+0\.443\d*\s+0\.478\d*\s+rg/;
    my $re_rulelight = qr/0\.831\d*\s+0\.831\d*\s+0\.847\d*\s+rg/;

    my $page_text = sub {
        my ($page_num) = @_;
        my $r = fx_run($fx, ['pdftotext', '-f', "$page_num", '-l', "$page_num", 'wkdrs/builds/main.pdf', '-']);
        assert_num_eq($r->{rc}, 0, $r->{stderr});
        return $r->{stdout};
    };

    my $extract_span = sub {
        my ($text, $start_marker, $end_marker, $label) = @_;
        my ($span) = ($text =~ /\Q$start_marker\E(.*?)\Q$end_marker\E/s);
        assert_true(defined($span), "missing span $start_marker..$end_marker ($label)\n--- TEXT ---\n$text");
        return $span;
    };

    my $assert_compact_toc = sub {
        my ($block, $label) = @_;
        for my $want ('Contents', 'Main Intro', 'Main Sub', 'References', 'Appendix') {
            assert_in($want, $block, "$label must include $want");
        }
        for my $forbid ('Appendix Alpha', 'Appendix Sub', 'A.1', 'Main Subsub') {
            assert_not_in($forbid, $block, "$label must omit $forbid");
        }
    };

    my $assert_appx_toc = sub {
        my ($block, $label) = @_;
        for my $want ('Appendix Contents', 'Appendix Alpha', 'Appendix Sub', 'A.1') {
            assert_in($want, $block, "$label must include $want");
        }
        for my $forbid ('Main Intro', 'Main Sub', 'References') {
            assert_not_in($forbid, $block, "$label must omit $forbid");
        }
    };

    # 1 & 2. Class option [toc] in both 1-col and 2-col layouts with \papercolor{blue}:
    # Page 1 cover/abstract, Page 2 standalone pure-ink borderless Contents,
    # Page 3 §1 with preserved stageblue links, inline borderless \appendixtoc on Page 5.
    for my $case (['onecol', 'toc'], ['twocol', 'twocolumn,toc']) {
        my ($cname, $opts) = @$case;
        fx_write($fx, 'manus/main.tex', <<"TEX");
\\documentclass[$opts]{stys/stage}
\\usepackage{stys/stage}
\\papercolor{blue}
\\title{TOC Mode Regression}
\\author{Anonymous Authors}
\\abstract{Minimal summary.}
\\begin{document}
\\maketitle
\\section{Main Intro}\\label{sec:intro}
Body paragraph citing \\citep{demo2026} and referencing \\cref{sec:sub}.
\\subsection{Main Sub}\\label{sec:sub}
Secondary paragraph.
\\subsubsection{Main Subsub}
Detail paragraph.
\\clearpage
\\bibliographystyle{stage}
\\bibliography{bibs/reference}
\\beginappendix
APPXTOCBEGIN

\\appendixtoc

APPXTOCEND
\\section{Appendix Alpha}
Appendix prose referencing \\cref{sec:intro}.
\\subsection{Appendix Sub}
Appendix subsection prose.
\\end{document}
TEX
        my $built = fx_run($fx, ['bash', 'execs/run.sh', '--engine=pdflatex', '-gg'], timeout => 120);
        assert_num_eq($built->{rc}, 0, "$cname build failed:\n$built->{stdout}\n$built->{stderr}");
        my $log = read_text("$fx->{paper}/wkdrs/builds/main.log");
        assert_not_in('There were undefined references', $log, $cname);
        assert_not_in('LaTeX Warning: Reference',        $log, $cname);
        assert_not_in('Underfull \vbox',                 $log, $cname);

        my $p1 = $page_text->(1);
        assert_in('TOC Mode Regression', $p1, "$cname page 1 title");
        assert_in('Minimal summary.',    $p1, "$cname page 1 abstract");
        assert_not_in('Contents',        $p1, "$cname page 1 must not embed Contents");
        assert_not_in('Main Intro',      $p1, "$cname page 1 must not start section 1");

        my $p2 = $page_text->(2);
        $assert_compact_toc->($p2, "$cname page 2 standalone [toc]");
        assert_not_in('Minimal summary.', $p2, "$cname page 2 must be standalone Contents");
        assert_not_in('Body paragraph',   $p2, "$cname page 2 must not contain section 1 prose");

        my $p3 = $page_text->(3);
        assert_in('Main Intro',     $p3, "$cname page 3 must start section 1");
        assert_in('Body paragraph', $p3, "$cname page 3 body text");
        assert_in('Main Sub',       $p3, "$cname page 3 subsection");
        assert_in('Main Subsub',    $p3, "$cname page 3 subsubsection");

        my $p5 = $page_text->(5);
        my $appx_block = $extract_span->($p5, 'APPXTOCBEGIN', 'APPXTOCEND', "$cname \\appendixtoc");
        $assert_appx_toc->($appx_block, "$cname \\appendixtoc");
        assert_in('Appendix prose', $p5, "$cname \\appendixtoc must stay inline on appendix page");

        my $streams = $pdf_page_streams->("$fx->{paper}/wkdrs/builds/main.pdf");
        assert_num_eq(scalar(@$streams), 5, "$cname expected 5 pages");

        # Page 1 cover/abstract with empty \paperlogo/\paperdate/\paperfooter: zero rulemid and zero rulelight draws (no dangling head/foot rules)
        my $p1_framing = () = ($streams->[0] =~ /$re_rulemid/g);
        my $p1_light   = () = ($streams->[0] =~ /$re_rulelight/g);
        assert_num_eq($p1_framing, 0, "$cname page 1 with empty logo/date/footer must draw zero rulemid framing rules");
        assert_num_eq($p1_light,   0, "$cname page 1 with empty logo/date/footer must draw zero rulelight rules");

        # Page 2 standalone Contents: pure ink, muted dot leaders, zero stageblue, symmetric rulemid framing rules, zero rulelight TOC border rules
        assert_true(scalar($streams->[1] =~ $re_ink),   "$cname page 2 must draw inkfg text");
        assert_true(scalar($streams->[1] =~ $re_dot),   "$cname page 2 must draw muted dotfg leaders");
        assert_false(scalar($streams->[1] =~ $re_blue), "$cname page 2 TOC links must be pure ink under \\papercolor{blue}");
        my $p2_framing = () = ($streams->[1] =~ /$re_rulemid/g);
        my $p2_light   = () = ($streams->[1] =~ /$re_rulelight/g);
        assert_num_eq($p2_framing, 2, "$cname page 2 must draw symmetric rulemid headrule + footrule");
        assert_num_eq($p2_light,   0, "$cname page 2 must have zero rulelight TOC border rules");

        # Page 3 §1: \papercolor{blue} preserved immediately after standalone TOC, symmetric rulemid body headrule + footrule
        assert_true(scalar($streams->[2] =~ $re_blue),  "$cname page 3 links must preserve stageblue after TOC");
        my $p3_framing = () = ($streams->[2] =~ /$re_rulemid/g);
        assert_num_eq($p3_framing, 2, "$cname page 3 body must draw symmetric rulemid headrule + footrule");

        # Page 5 Appendix: symmetric rulemid headrule + footrule + appendix banner rule (3) and zero rulelight borders on borderless \appendixtoc (0)
        my $p5_framing = () = ($streams->[4] =~ /$re_rulemid/g);
        my $p5_light   = () = ($streams->[4] =~ /$re_rulelight/g);
        assert_num_eq($p5_framing, 3, "$cname page 5 appendix must draw symmetric rulemid headrule + footrule + appendix banner rule");
        assert_num_eq($p5_light,   0, "$cname page 5 borderless \\appendixtoc must draw zero rulelight border rules");
        assert_true(scalar($streams->[4] =~ $re_dot),   "$cname page 5 \\appendixtoc must draw dotfg leaders");
        assert_true(scalar($streams->[4] =~ $re_blue),  "$cname page 5 prose ref must preserve stageblue after \\appendixtoc");
    }

    # 3. Default without [toc] (Page-1 teaser slot) + explicit standalone modes
    # (\papertoc[main], \papertoc[all], unified \tableofcontents) + pure-ink \appendixtoc
    fx_write($fx, 'manus/main.tex', <<'TEX');
\documentclass{stys/stage}
\usepackage{stys/stage}
\papercolor{blue}
\title{TOC Mode Regression}
\author{Anonymous Authors}
\abstract{Minimal summary.}
\begin{document}
\maketitle
PAGEONETEASER

\papertoc[main]

AFTERMAINTOC

\papertoc[all]

AFTERALLTOC

\tableofcontents

AFTERSTDTOC
\section{Main Intro}
Body paragraph citing \citep{demo2026}.
\subsection{Main Sub}
Secondary paragraph.
\clearpage
\bibliographystyle{stage}
\bibliography{bibs/reference}
\beginappendix
MODEAPPXBEGIN

\appendixtoc

MODEAPPXEND
\section{Appendix Alpha}
Appendix prose without hyperlinks.
\subsection{Appendix Sub}
Appendix subsection prose.
\end{document}
TEX
    my $built_modes = fx_run($fx, ['bash', 'execs/run.sh', '--engine=pdflatex', '-gg'], timeout => 120);
    assert_num_eq($built_modes->{rc}, 0, "modes build failed:\n$built_modes->{stdout}\n$built_modes->{stderr}");
    my $log_modes = read_text("$fx->{paper}/wkdrs/builds/main.log");
    assert_not_in('There were undefined references', $log_modes, 'explicit modes');
    assert_not_in('LaTeX Warning: Reference',        $log_modes, 'explicit modes');
    assert_not_in('Underfull \vbox',                 $log_modes, 'explicit modes');

    my $m_streams = $pdf_page_streams->("$fx->{paper}/wkdrs/builds/main.pdf");
    assert_num_eq(scalar(@$m_streams), 9, 'explicit modes expected 9 pages');

    my $mp1 = $page_text->(1);
    assert_in('Minimal summary.', $mp1, 'default page 1 abstract');
    assert_in('PAGEONETEASER',    $mp1, 'default page 1 keeps space for teaser before manual \\papertoc');
    assert_not_in('Contents',     $mp1, 'default class without [toc] must not auto-emit TOC');

    my $mp2 = $page_text->(2);
    for my $want ('Contents', 'Main Intro', 'Main Sub', 'References') {
        assert_in($want, $mp2, '\papertoc[main] standalone page 2 must include ' . $want);
    }
    for my $forbid ('Appendix', 'Appendix Alpha', 'Appendix Sub', 'A.1', 'PAGEONETEASER', 'AFTERMAINTOC') {
        assert_not_in($forbid, $mp2, '\papertoc[main] standalone page 2 must omit ' . $forbid);
    }

    my $mp4 = $page_text->(4);
    for my $want ('Contents', 'Main Intro', 'Main Sub', 'References', 'Appendix', 'Appendix Alpha', 'Appendix Sub', 'A.1') {
        assert_in($want, $mp4, '\papertoc[all] standalone page 4 must include ' . $want);
    }
    for my $forbid ('AFTERMAINTOC', 'AFTERALLTOC') {
        assert_not_in($forbid, $mp4, '\papertoc[all] standalone page 4 must omit ' . $forbid);
    }

    my $mp6 = $page_text->(6);
    $assert_compact_toc->($mp6, 'unified \tableofcontents standalone page 6');
    for my $forbid ('AFTERALLTOC', 'AFTERSTDTOC') {
        assert_not_in($forbid, $mp6, 'unified \tableofcontents standalone page 6 must omit ' . $forbid);
    }

    my $mp7 = $page_text->(7);
    assert_in('AFTERSTDTOC', $mp7, 'page 7 resumes body after unified \\tableofcontents');
    assert_in('Main Intro',  $mp7, 'page 7 starts section 1');

    my $mp9 = $page_text->(9);
    my $appx_block = $extract_span->($mp9, 'MODEAPPXBEGIN', 'MODEAPPXEND', '\appendixtoc');
    $assert_appx_toc->($appx_block, '\appendixtoc');
    assert_in('Appendix prose without hyperlinks.', $mp9, '\appendixtoc must stay inline on page 9');

    # Pure-ink link enforcement on all standalone TOC pages (2, 4, 6) and \appendixtoc page (9),
    # while body page 7 keeps stageblue citations.
    for my $pidx (2, 4, 6) {
        assert_false(scalar($m_streams->[$pidx - 1] =~ $re_blue), "explicit mode page $pidx TOC links must be pure ink");
        assert_true(scalar($m_streams->[$pidx - 1]  =~ $re_dot),  "explicit mode page $pidx must draw dot leaders");
    }
    assert_true(scalar($m_streams->[6]  =~ $re_blue), 'explicit mode page 7 citation must stay stageblue');
    assert_false(scalar($m_streams->[8] =~ $re_blue), 'explicit mode page 9 \\appendixtoc links must be pure ink under \\papercolor{blue}');
    assert_true(scalar($m_streams->[8]  =~ $re_ink),  'explicit mode page 9 \\appendixtoc must draw inkfg');
    assert_true(scalar($m_streams->[8]  =~ $re_dot),  'explicit mode page 9 \\appendixtoc must draw dot leaders');
    my $mp9_framing = () = ($m_streams->[8] =~ /$re_rulemid/g);
    my $mp9_light   = () = ($m_streams->[8] =~ /$re_rulelight/g);
    assert_num_eq($mp9_framing, 3, 'explicit mode page 9 appendix must draw symmetric rulemid headrule + footrule + appendix banner rule');
    assert_num_eq($mp9_light,   0, 'explicit mode page 9 borderless \\appendixtoc must draw zero rulelight border rules');

    # 4. Conditional Page-1 footer rule (\paperfooter vs [anon]), symmetric body rules, and rule-free plain pagestyle
    for my $fcase (
        ['footer',      '',     1, 1],
        ['anon-footer', 'anon', 0, 0],
    ) {
        my ($fname, $fopts, $want_p1_rules, $want_footer_text) = @$fcase;
        my $opt_str = length($fopts) ? "[$fopts]" : '';
        fx_write($fx, 'manus/main.tex', <<"TEX");
\\documentclass$opt_str\{stys/stage\}
\\title{Footer Rule Regression}
\\author{Jane Doe}
\\paperfooter{Preprint footer note.}
\\abstract{Short summary.}
\\begin{document}
\\maketitle
\\clearpage
\\section{Body Page}
Body text on page two.
\\clearpage
\\thispagestyle{plain}
Plain style page.
\\end{document}
TEX
        my $fbuilt = fx_run($fx, ['bash', 'execs/run.sh', '--engine=pdflatex', '-gg'], timeout => 120);
        assert_num_eq($fbuilt->{rc}, 0, "$fname build failed:\n$fbuilt->{stdout}\n$fbuilt->{stderr}");
        my $flog = read_text("$fx->{paper}/wkdrs/builds/main.log");
        assert_not_in('Underfull \vbox', $flog, $fname);

        my $fstreams = $pdf_page_streams->("$fx->{paper}/wkdrs/builds/main.pdf");
        assert_num_eq(scalar(@$fstreams), 3, "$fname expected 3 pages");
        my $fp1_rules = () = ($fstreams->[0] =~ /$re_rulemid/g);
        my $fp2_rules = () = ($fstreams->[1] =~ /$re_rulemid/g);
        my $fp3_rules = () = ($fstreams->[2] =~ /$re_rulemid/g);
        assert_num_eq($fp1_rules, $want_p1_rules, "$fname page 1 rulemid count");
        assert_num_eq($fp2_rules, 2,              "$fname page 2 body must draw symmetric rulemid headrule + footrule");
        assert_num_eq($fp3_rules, 0,              "$fname page 3 plain pagestyle must stay rule-free");

        my $fp1_txt = $page_text->(1);
        if ($want_footer_text) {
            assert_in('Preprint footer note.', $fp1_txt, "$fname page 1 must render \\paperfooter");
        } else {
            assert_not_in('Preprint footer note.', $fp1_txt, "$fname [anon] page 1 must suppress \\paperfooter");
        }
    }

    # 5. Unknown \papertoc mode raises \ClassError{stys/stage}
    fx_write($fx, 'manus/main.tex', <<'TEX');
\documentclass{stys/stage}
\begin{document}
\papertoc[bogus]
\end{document}
TEX
    my $bad = fx_run($fx, ['bash', 'execs/run.sh', '--engine=pdflatex', '-gg'], timeout => 60);
    assert_true($bad->{rc} != 0, 'unknown \\papertoc mode must fail build');
    my $bad_log = read_text("$fx->{paper}/wkdrs/builds/main.log");
    assert_in("Class stys/stage Error: Unknown \\papertoc mode `bogus'", $bad_log, 'unknown mode error message');
}

# =====================================================================
# Suite Registry & Runner
# =====================================================================
my @SUITES = (
    ['ImportTests', [
        ['test_committed_source_records_clean_commit', \&import_test_committed_source_records_clean_commit],
        ['test_ignored_output_is_dirty_in_preview_and_import', \&import_test_ignored_output_is_dirty_in_preview_and_import],
        ['test_untracked_and_modified_sources_remain_dirty', \&import_test_untracked_and_modified_sources_remain_dirty],
        ['test_bare_diff_and_tamper_detection', \&import_test_bare_diff_and_tamper_detection],
        ['test_manual_entries_preserved_across_reimport', \&import_test_manual_entries_preserved_across_reimport],
        ['test_invalid_slug_rejected', \&import_test_invalid_slug_rejected],
        ['test_verify_offline_reports_all_five_states', \&import_test_verify_offline_reports_all_five_states],
        ['test_diff_reports_unregistered_and_unchecked', \&import_test_diff_reports_unregistered_and_unchecked],
        ['test_import_tamper_guard_and_force', \&import_test_import_tamper_guard_and_force],
        ['test_import_preserves_imported_date_for_untouched_files', \&import_test_import_preserves_imported_date_for_untouched_files],
        ['test_research_home_only_no_star_home_fallback', \&import_test_research_home_only_no_star_home_fallback],
        ['test_four_source_types_self_import_and_bib_seed', \&import_test_four_source_types_self_import_and_bib_seed],
        ['test_check_register_impact_curated_covers_and_pinned', \&import_test_check_register_impact_curated_covers_and_pinned],
    ]],
    ['UpdateTests', [
        ['test_quoted_crlf_and_duplicate_assignments', \&update_test_quoted_crlf_and_duplicate_assignments],
        ['test_environment_and_flag_precedence', \&update_test_environment_and_flag_precedence],
        ['test_empty_harness_setting_uses_default', \&update_test_empty_harness_setting_uses_default],
        ['test_note_agy_hooks_catches_dot_slash_and_abs_paths_and_adopts_vscode', \&update_test_note_agy_hooks_catches_dot_slash_and_abs_paths_and_adopts_vscode],
    ]],
    ['AuditInputTests', [
        ['test_unchanged_inputs_and_mtime_only_are_current', \&audit_test_unchanged_inputs_and_mtime_only_are_current],
        ['test_same_day_refresh_invalidates_all_verified_ledger', \&audit_test_same_day_refresh_invalidates_all_verified_ledger],
        ['test_changed_bytes_with_restored_mtime_are_stale', \&audit_test_changed_bytes_with_restored_mtime_are_stale],
        ['test_tamper_without_manifest_change_is_stale', \&audit_test_tamper_without_manifest_change_is_stale],
        ['test_rendered_figure_and_editable_source_changes_are_stale', \&audit_test_rendered_figure_and_editable_source_changes_are_stale],
        ['test_added_and_removed_inputs_are_stale', \&audit_test_added_and_removed_inputs_are_stale],
        ['test_legacy_and_malformed_reports_are_unknown', \&audit_test_legacy_and_malformed_reports_are_unknown],
        ['test_partial_scope_is_preserved', \&audit_test_partial_scope_is_preserved],
        ['test_no_reports_are_unknown', \&audit_test_no_reports_are_unknown],
        ['test_non_regular_input_does_not_block', \&audit_test_non_regular_input_does_not_block],
        ['test_manifest_path_traversal_is_unknown', \&audit_test_manifest_path_traversal_is_unknown],
        ['test_unreadable_subdirectory_does_not_crash', \&audit_test_unreadable_subdirectory_does_not_crash],
        ['test_frontmatter_inline_comments_and_delimiter_whitespace', \&audit_test_frontmatter_inline_comments_and_delimiter_whitespace],
        ['test_has_current_all_flag_exit_codes', \&audit_test_has_current_all_flag_exit_codes],
        ['test_adopt_and_top_level_manus_tex_hashed_but_stys_excluded', \&audit_test_adopt_and_top_level_manus_tex_hashed_but_stys_excluded],
    ]],
    ['FmtTests', [
        ['test_protected_paths_and_usage_errors', \&fmt_test_protected_paths_and_usage_errors],
        ['test_default_targets_and_exit_codes', \&fmt_test_default_targets_and_exit_codes],
        ['test_refused_rewrite_and_tool_failure', \&fmt_test_refused_rewrite_and_tool_failure],
        ['test_real_latexindent_exempts_tables_math_and_handles_caption_below', \&fmt_test_real_latexindent_exempts_tables_math_and_handles_caption_below],
        ['test_real_latexindent_preserves_sentence_starting_macros_quotes_and_math', \&fmt_test_real_latexindent_preserves_sentence_starting_macros_quotes_and_math],
        ['test_check_equiv_and_indent_bypass', \&fmt_test_check_equiv_and_indent_bypass],
        ['test_real_latexindent_verbatim_cjk_glued_and_closer_guard', \&fmt_test_real_latexindent_verbatim_cjk_glued_and_closer_guard],
    ]],
    ['ScanTests', [
        ['test_scan_inventory_env_bibtex_boxes_and_frontmatter', \&scan_test_inventory_env_bibtex_boxes_and_frontmatter],
        ['test_scan_large_manifest_refs_index_caps_trail_and_failed_build', \&scan_test_large_manifest_refs_index_caps_trail_and_failed_build],
    ]],
    ['LintTests', [
        ['test_export_anon_and_contribution_macro', \&lint_test_export_anon_and_contribution_macro],
        ['test_no_build_rejects_failed_marker_and_warns_on_stale_assets', \&lint_test_no_build_rejects_failed_marker_and_warns_on_stale_assets],
        ['test_skip_page_limit_and_unconfirmed_venue', \&lint_test_skip_page_limit_and_unconfirmed_venue],
        ['test_stage_refs_and_appx_page_boundaries', \&lint_test_stage_refs_and_appx_page_boundaries],
        ['test_prose_worth_noting_and_parahead_flush', \&lint_test_prose_worth_noting_and_parahead_flush],
        ['test_anon_hardened_parahead_ack_email_and_multiline_author', \&lint_test_anon_hardened_parahead_ack_email_and_multiline_author],
        ['test_promptbox_skip_and_contributions_anon', \&lint_test_promptbox_skip_and_contributions_anon],
        ['test_fls_freshness_blg_log_checks_verbatim_todo_and_utf8_prose', \&lint_test_fls_freshness_blg_log_checks_verbatim_todo_and_utf8_prose],
    ]],
    ['InputsTests', [
        ['test_inputs_helpers_and_todo_awk', \&inputs_test_helpers_and_todo_awk],
        ['test_fdb_absent_bib_ignored_until_created_while_present_bib_deletion_stales', \&inputs_test_fdb_absent_bib_ignored_until_created_while_present_bib_deletion_stales],
    ]],
    ['RefsAndRekeyTests', [
        ['test_rekey_dry_run_swap_cascade_and_single_asset', \&rr_test_rekey_dry_run_swap_cascade_and_single_asset],
        ['test_refs_scan_sync_index_and_rename', \&rr_test_refs_scan_sync_index_and_rename],
    ]],
    ['ConfigTests', [
        ['test_vscode_settings_is_valid_jsonc', \&config_test_vscode_settings_is_valid_jsonc],
        ['test_gitignore_cursorignore_editorconfig_and_latexmkrc', \&config_test_gitignore_cursorignore_editorconfig_and_latexmkrc],
    ]],
    ['BuildTests', [
        ['test_editor_build_retains_inputs_for_read_only_lint', \&build_test_editor_build_retains_inputs_for_read_only_lint],
        ['test_subdirectory_build_writes_synctex', \&build_test_subdirectory_build_writes_synctex],
        ['test_run_sh_preserves_texinputs_trailing_colon_and_xelatex_lualatex_clean', \&build_test_run_sh_preserves_texinputs_trailing_colon_and_xelatex_lualatex_clean],
        ['test_real_build_clearpage_refs_and_appx_page_limit', \&build_test_real_build_clearpage_refs_and_appx_page_limit],
        ['test_run_sh_engine_flags_magic_comment_clean_and_stage_bst', \&build_test_run_sh_engine_flags_magic_comment_clean_and_stage_bst],
        ['test_stage_sty_standalone_venue_portability', \&build_test_stage_sty_standalone_venue_portability],
        ['test_stage_cls_main_toc_modes', \&build_test_stage_cls_main_toc_modes],
    ]],
);

my %filter = map { $_ => 1 } @ARGV;
my ($ran, $passed, $skipped, $failed) = (0, 0, 0, 0);
my @failures;

for my $suite (@SUITES) {
    my ($sname, $tests) = @$suite;
    for my $t (@$tests) {
        my ($tname, $fn) = @$t;
        my $full = "$sname.$tname";
        if (%filter && !$filter{$sname} && !$filter{$tname} && !$filter{$full}) {
            next;
        }
        $ran++;
        my $ret = eval { $fn->() };
        my $err = $@;
        if ($err) {
            $failed++;
            printf "FAIL  %s\n", $full;
            push @failures, [$full, $err];
        } elsif (defined($ret) && $ret =~ /^SKIP:\s*(.*)$/) {
            $skipped++;
            printf "skip  %s (%s)\n", $full, $1;
        } else {
            $passed++;
            printf "ok    %s\n", $full;
        }
    }
}

if ($ran == 0) {
    print STDERR "error: no matching tests for filter: @ARGV\n";
    exit 1;
}

if (@failures) {
    print STDERR "\n=== FAILURES ===\n";
    for my $f (@failures) {
        print STDERR "--- $f->[0] ---\n$f->[1]\n";
    }
}

printf "\nRan %d test(s): %d passed, %d skipped, %d failed\n", $ran, $passed, $skipped, $failed;
exit($failed ? 1 : 0);
