#!/usr/bin/env perl
# Comprehensive core-Perl regression suite for STAGE deterministic skill helpers.
# Zero Python, zero CPAN, zero jq. Mirrors every test case and assertion formerly
# in .github/scripts/test_skill_helpers.py.
#
# Usage:
#   perl .github/scripts/tests/test_skill_helpers.pl [SuiteName ...]

use strict;
use warnings;
use utf8;

use Cwd qw(abs_path getcwd);
use Digest::SHA qw(sha256_hex);
use Encode qw(decode encode FB_DEFAULT FB_CROAK);
use File::Basename qw(dirname);
use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Temp qw(tempdir);
use IO::Uncompress::Unzip qw($UnzipError);
use JSON::PP qw(encode_json);
use MIME::Base64 qw(encode_base64);
use POSIX qw(mkfifo strftime);
use Time::HiRes qw(stat utime);

binmode STDOUT, ':encoding(UTF-8)';
binmode STDERR, ':encoding(UTF-8)';

my $ROOT          = abs_path(dirname(dirname(dirname(dirname(abs_path($0))))));
my $CITE_CHECK    = "$ROOT/.agents/skills/stage-cite-auditor/scripts/cite_check.pl";
my $CONSERVATION  = "$ROOT/.agents/skills/stage-copy-editor/scripts/check_conservation.pl";
my $STYLE_METRICS = "$ROOT/.agents/skills/stage-copy-editor/scripts/style_metrics.pl";
my $AUDIT_FIGS    = "$ROOT/.agents/skills/stage-figs-designer/scripts/audit_figs.pl";
my $FIG_CHECK     = "$ROOT/.agents/skills/stage-figs-designer/scripts/fig_check.pl";
my $FIG_PPTX      = "$ROOT/.agents/skills/stage-figs-designer/scripts/fig_pptx.pl";
my $FIG_RENDER    = "$ROOT/.agents/skills/stage-figs-designer/scripts/fig_render.pl";
my $POSTER_CHECK  = "$ROOT/.agents/skills/stage-pstr-builder/scripts/poster_check.pl";
my $PREFLIGHT     = "$ROOT/.agents/skills/stage-subm-packer/scripts/preflight.pl";
my $PERL_BIN      = File::Spec->file_name_is_absolute($^X) ? $^X : (which_exe($^X) // '/usr/bin/perl');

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

sub today_iso { return strftime('%Y-%m-%d', localtime); }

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

sub run_proc {
    my (%opt) = @_;
    my $cmd     = $opt{cmd}     or die "missing cmd\n";
    my $cwd     = $opt{cwd}     // getcwd();
    my $env     = $opt{env}     // \%ENV;
    my $timeout = $opt{timeout} // 120;

    my $tdir  = tempdir('stage-hproc-XXXXXX', TMPDIR => 1, CLEANUP => 1);
    my $out_f = "$tdir/stdout";
    my $err_f = "$tdir/stderr";

    my $pid = fork();
    die "fork failed: $!\n" unless defined $pid;
    if ($pid == 0) {
        chdir($cwd) or do { print STDERR "chdir $cwd failed: $!\n"; POSIX::_exit(127); };
        %ENV = %$env;
        open STDIN,  '<', '/dev/null' or POSIX::_exit(127);
        open STDOUT, '>', $out_f      or POSIX::_exit(127);
        open STDERR, '>', $err_f      or POSIX::_exit(127);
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

sub assert_true {
    my ($cond, $msg) = @_;
    die "Assertion failed: " . ($msg // 'expected true') . "\n" unless $cond;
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

sub assert_regex {
    my ($text, $re, $msg) = @_;
    if (($text // '') !~ $re) {
        die "Assertion failed: '$text' did not match $re" . (defined($msg) ? " ($msg)" : '') . "\n";
    }
}

sub list_dir_names {
    my ($dir) = @_;
    opendir my $dh, $dir or die "opendir $dir: $!\n";
    my @names = sort grep { $_ ne '.' && $_ ne '..' } readdir($dh);
    closedir $dh;
    return join(',', @names);
}

sub read_zip_entries {
    my ($path) = @_;
    my $z = IO::Uncompress::Unzip->new($path)
        or die "IO::Uncompress::Unzip failed on $path: $UnzipError\n";
    my %entries;
    my $status = 1;
    while ($status > 0) {
        my $hdr = $z->getHeaderInfo()
            or die "getHeaderInfo failed on $path: $UnzipError\n";
        my $name = $hdr->{Name};
        my $buf  = '';
        while ((my $n = $z->read(my $chunk, 65536)) > 0) {
            $buf .= $chunk;
        }
        $entries{$name} = $buf if defined($name) && $name ne '';
        $status = $z->nextStream();
        die "nextStream failed on $path: $UnzipError\n" if $status < 0;
    }
    assert_true(scalar(keys %entries) > 0, "ZIP archive $path is empty");
    return \%entries;
}

sub assert_valid_xml {
    my ($raw, $label) = @_;
    $label //= 'xml';
    assert_true(defined($raw) && length($raw) > 0, "$label: empty XML");
    my $xml = utf8::is_utf8($raw) ? $raw : decode('UTF-8', $raw, FB_CROAK);
    $xml =~ s/\A\x{FEFF}//;
    $xml =~ s/\A\s+//;
    $xml =~ s/\A<\?xml\b[^?]*\?>\s*//;
    $xml =~ s/<!--.*?-->//gs;
    assert_true(index($xml, '<!--') < 0 && index($xml, '-->') < 0, "$label: malformed XML comment");

    my @stack;
    my $roots = 0;
    my $pos   = 0;
    my $len   = length($xml);
    while ($pos < $len) {
        my $lt = index($xml, '<', $pos);
        if ($lt < 0) {
            my $tail = substr($xml, $pos);
            assert_true($tail =~ /\A\s*\z/, "$label: unexpected trailing text after root element");
            last;
        }
        if ($lt > $pos) {
            my $text = substr($xml, $pos, $lt - $pos);
            if (!@stack) {
                assert_true($text =~ /\A\s*\z/, "$label: unexpected text outside root element");
            } else {
                assert_true(index($text, ']]>') < 0, "$label: forbidden ']]>' in text");
                assert_true($text !~ /&(?!(?:amp|lt|gt|quot|apos|#\d+|#x[0-9a-fA-F]+);)/,
                    "$label: unescaped '&' in text");
            }
        }
        pos($xml) = $lt;
        if ($xml =~ /\G<!\[CDATA\[(.*?)\]\]>/gcs) {
            assert_true(@stack > 0, "$label: CDATA outside root element");
            $pos = pos($xml);
            next;
        }
        if ($xml =~ /\G<\?[A-Za-z_][\w:.-]*[^?]*\?>/gc) {
            $pos = pos($xml);
            next;
        }
        if ($xml =~ /\G<(\/?)([A-Za-z_][\w:.-]*)((?:\s+[A-Za-z_][\w:.-]*\s*=\s*(?:"[^"<]*"|'[^'<]*'))*)\s*(\/?)>/gc) {
            my ($is_close, $tag, $attrs, $is_self) = ($1, $2, $3, $4);
            $pos = pos($xml);
            assert_true(!($is_close && $is_self), "$label: tag <$tag> cannot be both closing and self-closing");
            assert_true(!($is_close && $attrs ne ''), "$label: closing tag </$tag> cannot have attributes");
            if ($attrs ne '') {
                assert_true($attrs !~ /&(?!(?:amp|lt|gt|quot|apos|#\d+|#x[0-9a-fA-F]+);)/,
                    "$label: unescaped '&' in attributes of <$tag>");
            }
            if ($is_close) {
                assert_true(@stack > 0, "$label: unexpected closing tag </$tag>");
                my $top = pop @stack;
                assert_eq($top, $tag, "$label: mismatched closing tag </$tag>, expected </$top>");
            } else {
                if (@stack == 0) {
                    $roots++;
                    assert_true($roots == 1, "$label: multiple root elements (<$tag>)");
                }
                push @stack, $tag unless $is_self;
            }
            next;
        }
        my $snippet = substr($xml, $lt, 80);
        die "Assertion failed: $label: malformed XML tag near: $snippet\n";
    }
    assert_true($roots == 1, "$label: missing root element");
    assert_true(@stack == 0, "$label: unclosed XML tags: " . join(', ', @stack));
}

# --- HelperFixture ---
sub new_fx {
    my $base  = tempdir('stage-helpers-XXXXXX', TMPDIR => 1, CLEANUP => 0);
    push @CLEANUP_DIRS, $base;
    my $paper = "$base/paper";
    make_path("$paper/manus");
    my %env = %ENV;
    delete $env{$_} for qw(RESEARCH_HOME STAGE_REPOSITORY STAGE_HARNESSES LATEX_ENGINE ANON TEXINPUTS BSTINPUTS CHROME SOFFICE FIG_FONTS_DIR);
    $env{GIT_CONFIG_GLOBAL}   = '/dev/null';
    $env{GIT_CONFIG_NOSYSTEM} = '1';
    return { base => $base, paper => $paper, env => \%env };
}

sub fx_write {
    my ($fx, $rel, $text) = @_;
    return write_text("$fx->{paper}/$rel", $text);
}

sub fx_write_bytes {
    my ($fx, $rel, $bytes) = @_;
    return write_bytes("$fx->{paper}/$rel", $bytes);
}

sub fx_run_pl {
    my ($fx, $script, $args_ref, %extra) = @_;
    return run_proc(
        cmd     => [$PERL_BIN, $script, @$args_ref],
        cwd     => $extra{cwd}     // $fx->{paper},
        env     => $extra{env}     // $fx->{env},
        timeout => $extra{timeout} // 120,
    );
}

sub fx_git {
    my ($fx, $args_ref, %extra) = @_;
    my $res = run_proc(
        cmd => [
            'git', '-c', 'core.hooksPath=/dev/null',
            '-c', 'user.name=STAGE Test',
            '-c', 'user.email=test@example.invalid',
            @$args_ref,
        ],
        cwd     => $extra{cwd} // $fx->{paper},
        env     => $fx->{env},
        timeout => 30,
        check   => 1,
    );
    (my $out = $res->{stdout}) =~ s/^\s+|\s+$//g;
    return $out;
}

sub fx_make_stub_bin {
    my ($fx, $name, $body) = @_;
    my $bindir = "$fx->{base}/stubbin";
    make_path($bindir);
    my $stub = "$bindir/$name";
    write_text($stub, "#!/usr/bin/env bash\n$body");
    chmod 0755, $stub;
    return $bindir;
}

sub fx_stub_clean_poppler {
    my ($fx, %opts) = @_;
    my $w     = $opts{width}  // 234.88;
    my $h     = $opts{height} // 160.0;
    my $pages = $opts{pages}  // 1;
    my $words = $opts{words}  // qq{  <word xMin="10" yMin="20" xMax="60" yMax="30">Ours</word>\n  <word xMin="70" yMin="20" xMax="105" yMax="30">54.6</word>\n};
    my $fonts = $opts{fonts}  // "AAAAAA+RobotoSerif-Regular           TrueType          WinAnsi          yes yes yes      5  0\n";

    my $bindir = fx_make_stub_bin($fx, 'pdfinfo',
        "echo \"Pages:           $pages\"\necho \"Page size:       $w x $h pts\"\necho \"Page rot:        0\"\n");
    fx_make_stub_bin($fx, 'pdffonts', <<"SH");
cat <<'EOF'
name                                 type              encoding         emb sub uni object ID
------------------------------------ ----------------- ---------------- --- --- --- ---------
$fonts
EOF
SH
    fx_make_stub_bin($fx, 'pdftotext', <<"SH");
cat <<'EOF'
<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "x">
<html xmlns="http://www.w3.org/1999/xhtml"><body><doc><page width="$w" height="$h">
$words
</page></doc></body></html>
EOF
SH
    my %env = (%{ $fx->{env} }, PATH => "$bindir:" . ($fx->{env}{PATH} // ''));
    return \%env;
}

sub make_minimal_png {
    my ($w, $h) = @_;
    my $ihdr_data = pack('N N C C C C C', $w, $h, 8, 2, 0, 0, 0);
    return "\x89PNG\r\n\x1a\n" . pack('N a4', 13, 'IHDR') . $ihdr_data . pack('N', 0) . pack('N a4 N', 0, 'IEND', 0);
}

sub make_minimal_sfnt_ttf {
    my (%opts) = @_;
    my $weight    = $opts{weight}       // 400;
    my $fs_sel    = $opts{fs_selection} // 0;
    my $italic_a  = $opts{italic_angle} // 0;
    my $records   = $opts{name_records} || [
        { plat => 3, enc => 1, lang => 0x0409, id => 1, text => 'DefaultFont' },
    ];

    # Build 'name' table
    my @recs_bin;
    my $str_blob = '';
    for my $r (@$records) {
        my $raw_s = ($r->{plat} == 3 || $r->{plat} == 0)
            ? encode('UTF-16BE', $r->{text})
            : encode('ISO-8859-1', $r->{text});
        my $off = length($str_blob);
        $str_blob .= $raw_s;
        push @recs_bin, pack('n6', $r->{plat}, $r->{enc}, $r->{lang}, $r->{id}, length($raw_s), $off);
    }
    my $str_storage_off = 6 + 12 * scalar(@recs_bin);
    my $name_tbl = pack('n3', 0, scalar(@recs_bin), $str_storage_off) . join('', @recs_bin) . $str_blob;

    # Build 'OS/2' table (78 bytes v0: usWeightClass at offset 4, fsSelection at offset 62)
    my $os2_tbl = "\x00" x 78;
    substr($os2_tbl, 4,  2) = pack('n', $weight);
    substr($os2_tbl, 62, 2) = pack('n', $fs_sel);

    # Build 'post' table (32 bytes: version 0x00030000, italicAngle at offset 4)
    my $post_tbl = pack('N N', 0x00030000, $italic_a) . ("\x00" x 24);

    my @tbl_list = (
        [ 'OS/2', $os2_tbl  ],
        [ 'name', $name_tbl ],
        [ 'post', $post_tbl ],
    );
    my $num_tables = scalar @tbl_list;
    my $header = pack('a4 n4', "\x00\x01\x00\x00", $num_tables, 0, 0, 0);
    my $offset = 12 + 16 * $num_tables;
    my $dir_bin  = '';
    my $body_bin = '';
    for my $t (@tbl_list) {
        my ($tag, $bytes) = @$t;
        my $len = length($bytes);
        $dir_bin  .= pack('a4 N N N', $tag, 0, $offset, $len);
        my $pad = (4 - ($len % 4)) % 4;
        $body_bin .= $bytes . ("\x00" x $pad);
        $offset   += $len + $pad;
    }
    return $header . $dir_bin . $body_bin;
}

# =====================================================================
# 1. CiteCheckTests
# =====================================================================
sub seed_clean_cite_repo {
    my ($fx) = @_;
    fx_write($fx, 'manus/main.tex', "\\documentclass{stys/stage}\n\\input{secs/01_intro}\n\\input{secs/02_related}\n");
    fx_write($fx, 'manus/secs/01_intro.tex', <<'TEX');
% \cite{commented_ghost}
Vision encoders \citep[see][p.~3]{2021_CLIP_Radford, 2023_SAM_Kirillov} work well.
Line break \\cite{not_a_citation} stays literal, while 50\% \citet*{2021_CLIP_Radford} is cited.
\nocite{2022_Mask_Cheng}
\nocite{*}
\input{tabs/01_compare}
TEX
    fx_write($fx, 'manus/secs/02_related.tex',
        "Multiline citation \\citealt{\n  2023_SAM_Kirillov,\n  2024_Imported_Doe\n} builds on masks.\n");
    fx_write($fx, 'manus/tabs/01_compare.tex',
        "\\begin{table}\\caption{Compared with \\citeauthor{2021_CLIP_Radford}.}\\label{tab:cmp}\\end{table}\n");
    fx_write($fx, 'manus/stys/stage.sty', "% \\cite{should_never_scan}\n\\newcommand{\\foo}{\\cite{sty_ghost}}\n");
    fx_write($fx, 'manus/bibs/reference.bib', <<'BIB');
@string{icml = {ICML}}
@preamble{"ok"}
@comment{ignored entry}
@inproceedings{2021_CLIP_Radford,
  author = {Alec Radford},
  title = {Learning Transferable Visual Models},
  booktitle = icml,
  year = {2021},
  doi = {10.1000/clip}
}
@inproceedings{2023_SAM_Kirillov,
  author = {Alexander Kirillov},
  title = {Segment Anything},
  booktitle = {ICCV},
  year = {2023},
  doi = {10.1000/sam}
}
@article{2022_Mask_Cheng,
  author = {Bowen Cheng},
  title = {Mask2Former},
  journal = {CVPR},
  year = {2022}
}
@inproceedings{2024_Imported_Doe,
  author = {Jane Doe},
  title = {Imported Method},
  booktitle = {NeurIPS},
  year = {2024}
}
BIB
    fx_write($fx, 'notes/refs/refs_index.md',
        "---\nupdated: 2026-08-01\n---\n"
      . "## 2. Papers with notes\n"
      . "| Citekey | Note | Venue | Why | Depth | Score | Model |\n"
      . "| --- | --- | --- | --- | --- | --- | --- |\n"
      . "| `2021_CLIP_Radford` | [CLIP.md](CLIP.md) | ICML 2021 | baseline | — | 9.5 | m |\n");
    fx_write($fx, 'notes/refs/CLIP.md', "---\ntitle: CLIP\nbibkey: 2021_CLIP_Radford\n---\n## Citable facts\n- Zero-shot.\n");
    fx_write($fx, 'notes/refs/SAM.md',  "---\ntitle: SAM\nbibkey: 2023_SAM_Kirillov\n---\n## Citable facts\n- Prompts.\n");
    my $imp = fx_write($fx, 'mates/proj/metds/refs/Imported.md',
        "---\ntitle: Imported\nbibkey: 2024_Imported_Doe\ndepth: method-and-results\n---\n## Citable facts\n- Fact.\n");
    my $imp_sha = sha256_hex(read_bytes($imp));
    fx_write($fx, 'mates/MANIFEST.md', "# Manifest\n\n## proj/metds/refs/Imported.md\n- source-type: star\n- sha256: $imp_sha\n");
}

sub cite_test_clean_scan_and_resolution_paths {
    my $fx = new_fx();
    seed_clean_cite_repo($fx);
    my $res = fx_run_pl($fx, $CITE_CHECK, ['scan']);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    assert_in('2021_CLIP_Radford (note=notes/refs/CLIP.md | origin=notes/refs (refs_index) | depth=native)', $res->{stdout});
    assert_in('2023_SAM_Kirillov (note=notes/refs/SAM.md | origin=notes/refs (frontmatter) | depth=native)', $res->{stdout});
    assert_in('2024_Imported_Doe (note=mates/proj/metds/refs/Imported.md | origin=mates (MANIFEST-registered) | depth=method-and-results)', $res->{stdout});
    assert_in('4 cited key(s), 4 bib entry/entries, 0 undefined, 0 uncited', $res->{stdout});
    assert_not_in('commented_ghost', $res->{stdout});
    assert_not_in('### not_a_citation', $res->{stdout});
    assert_not_in('- not_a_citation', $res->{stdout});
    assert_not_in('sty_ghost', $res->{stdout});
    assert_in('\nocite{*}', $res->{stdout});
}

sub cite_test_multiline_comment_in_cite_paren_bib_and_ref_scoping {
    my $fx = new_fx();
    fx_write($fx, 'manus/secs/01_intro.tex', "See \\tabref{tab:res}.\n");
    fx_write($fx, 'manus/tabs/01_res.tex',
        "\\begin{table}\\label{tab:res}\\caption{Uses \\citep[see\n"
      . "  also][p.~2]{paren_key, % ignored_mid_cite\n"
      . "  concat_key}.}\\end{table}\n");
    fx_write($fx, 'manus/bibs/reference.bib', <<'BIB');
@string{cvpr = {CVPR}}
@inproceedings(paren_key,
  author = {Ada},
  title = {Paren Delimited},
  booktitle = cvpr # " Workshop",
  year = 2025
)
@article{concat_key,
  author = {Ben},
  title = {Concat Title},
  journal = {JMLR},
  year = {2024}
}
BIB
    fx_write($fx, 'notes/refs/Paren.md',  "---\nbibkey: paren_key\n---\n");
    fx_write($fx, 'notes/refs/Concat.md', "---\nbibkey: concat_key\n---\n");
    my $res = fx_run_pl($fx, $CITE_CHECK, ['scan', '--section', 'manus/secs/01_intro.tex']);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    assert_in('### paren_key', $res->{stdout});
    assert_in('### concat_key', $res->{stdout});
    assert_not_in('ignored_mid_cite', $res->{stdout});
}

sub cite_test_unclosed_bib_broken_index_and_unreadable_dir {
    my $fx = new_fx();
    fx_write($fx, 'manus/secs/01_intro.tex', "Ref \\cite{good_k}.\n");
    fx_write($fx, 'manus/bibs/reference.bib', "\@article{good_k, author={A}, title={T}, journal={J}, year={2024}\n");
    fx_write($fx, 'notes/refs/refs_index.md', "| Citekey | Note |\n|---|---|\n| `good_k` | [Missing.md](Missing.md) |\n");
    my $res = fx_run_pl($fx, $CITE_CHECK, ['scan']);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    assert_in('[parse-error]', $res->{stdout});
    assert_in('[broken-note-link]', $res->{stdout});

    if ($> != 0) {
        my $locked = "$fx->{paper}/manus/secs/locked";
        make_path($locked);
        chmod 0, $locked;
        push @CLEANUP_CHMODS, $locked;
        my $r_lock = fx_run_pl($fx, $CITE_CHECK, ['snapshot']);
        chmod 0755, $locked;
        assert_num_eq($r_lock->{rc}, 1, $r_lock->{stdout} . $r_lock->{stderr});
        assert_not_in('Traceback', $r_lock->{stderr});
    }
}

sub cite_test_unregistered_mates_note_ignored_until_registered {
    my $fx = new_fx();
    seed_clean_cite_repo($fx);
    fx_write($fx, 'mates/MANIFEST.md', "# Manifest\n");
    my $res = fx_run_pl($fx, $CITE_CHECK, ['scan']);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    assert_in('2024_Imported_Doe (note=MISSING | depth=none)', $res->{stdout});
}

sub cite_test_shallow_depth_and_section_scope {
    my $fx = new_fx();
    seed_clean_cite_repo($fx);
    fx_write($fx, 'notes/refs/SAM.md', "---\ntitle: SAM\nbibkey: 2023_SAM_Kirillov\ndepth: abstract-and-intro\n---\n");
    fx_write($fx, 'manus/secs/01_intro.tex', "Undefined \\cite{missing_in_intro} here.\n\\cite{2021_CLIP_Radford}\n");
    my $res = fx_run_pl($fx, $CITE_CHECK, ['scan', '--section', 'manus/secs/02_related.tex']);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    assert_in('- missing_in_intro: manus/secs/01_intro.tex:1', $res->{stdout});
    assert_in('depth=abstract-and-intro', $res->{stdout});
    assert_not_in('### 2021_CLIP_Radford', $res->{stdout});
}

sub cite_test_bib_hygiene_defects {
    my $fx = new_fx();
    fx_write($fx, 'manus/secs/01_intro.tex', "See \\cite{dup_key, arx2025, undef_key}.\n");
    fx_write($fx, 'manus/bibs/reference.bib', <<'BIB');
% src: https://api.crossref.org/works/1?mailto=a@b.com
@article{dup_key,
  author = {Alice},
  title = {Exact Same Title!},
  year = {2024},
  doi = {https://doi.org/10.1000/ABC}
}
@article{dup_key,
  author = {Alice},
  title = {Exact {Same} Title},
  journal = {TPAMI},
  year = {2024},
  doi = {10.1000/abc}
}
@misc{arx2025,
  author = {Bob},
  title = {Preprint Paper},
  year = {2025},
  eprint = {2501.00001},
  archivePrefix = {arXiv}
}
@inproceedings{uncited_entry,
  author = {Carol},
  title = {Unused Work},
  booktitle = {CVPR},
  year = {2023}
}
%% Needs manual check — 1 paper
% "Preprint Paper" — overlaps active entry
BIB
    my $res = fx_run_pl($fx, $CITE_CHECK, ['scan']);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    for my $m (
        '- undef_key:',
        '- uncited_entry',
        '[duplicate-key] dup_key',
        '[duplicate-title]',
        '[duplicate-doi]',
        '[missing-required-fields] dup_key',
        '[at-in-comment]',
        '[manual-check-overlap]',
        '- arx2025 (@misc',
    ) {
        assert_in($m, $res->{stdout});
    }
}

sub cite_test_snapshot_and_check_protocol_with_has_current_all {
    my $fx = new_fx();
    seed_clean_cite_repo($fx);
    my $snap = fx_run_pl($fx, $CITE_CHECK, ['snapshot']);
    assert_num_eq($snap->{rc}, 0, $snap->{stdout} . $snap->{stderr});
    (my $digest_line = $snap->{stdout}) =~ s/\s+\z//;
    assert_regex($digest_line, qr/^inputs_sha256: v1:[0-9a-f]{64}$/);

    my $r_cur    = fx_write($fx, 'wkdrs/reports/CITES_2026-08-02.md', "---  \nscope: all  # whole manuscript\n$digest_line  # generated\n---\t \nOK\n");
    my $r_stale  = fx_write($fx, 'wkdrs/reports/CITES_2026-08-01.md', "---\nscope: all\ninputs_sha256: v1:" . ('0' x 64) . "\n---\nOld\n");
    my $r_legacy = fx_write($fx, 'wkdrs/reports/CITES_2026-07-01.md', "---\nscope: all\n---\nLegacy\n");

    my $chk1 = fx_run_pl($fx, $CITE_CHECK, ['check', $r_cur]);
    assert_num_eq($chk1->{rc}, 0, $chk1->{stdout} . $chk1->{stderr});

    my $chk_all = fx_run_pl($fx, $CITE_CHECK, ['check', '--has-current-all']);
    assert_num_eq($chk_all->{rc}, 0, $chk_all->{stdout} . $chk_all->{stderr});
    assert_in('has-current-all: yes', $chk_all->{stdout});

    write_text($r_cur, "---\nscope: 02_related\n$digest_line\n---\n");
    my $chk_partial = fx_run_pl($fx, $CITE_CHECK, ['check', '--has-current-all']);
    assert_num_eq($chk_partial->{rc}, 2, $chk_partial->{stdout} . $chk_partial->{stderr});
    assert_in('has-current-all: no', $chk_partial->{stdout});

    write_text($r_cur, "---\nscope: all\n$digest_line\n---\n");
    unlink $r_stale;
    unlink $r_legacy;
    my $imp = "$fx->{paper}/mates/proj/metds/refs/Imported.md";
    my @st  = stat($imp);
    write_text($imp, "---\nbibkey: 2024_Imported_Doe\n---\nChanged!\n");
    utime($st[8], $st[9], $imp);
    my $chk_mut = fx_run_pl($fx, $CITE_CHECK, ['check']);
    assert_num_eq($chk_mut->{rc}, 2, $chk_mut->{stdout} . $chk_mut->{stderr});
    assert_in(': stale', $chk_mut->{stdout});
}

sub cite_test_fifo_and_manifest_traversal_fail_fast {
    my $fx = new_fx();
    seed_clean_cite_repo($fx);
    my $bib = "$fx->{paper}/manus/bibs/reference.bib";
    unlink $bib;
    mkfifo($bib, 0600) or die "mkfifo: $!\n";
    my $res = fx_run_pl($fx, $CITE_CHECK, ['scan']);
    assert_num_eq($res->{rc}, 1, $res->{stdout} . $res->{stderr});
    unlink $bib;
    write_text($bib, '');
    fx_write($fx, 'mates/MANIFEST.md', "# Manifest\n\n## ../escape.md\n- sha256: deadbeef\n");
    my $snap = fx_run_pl($fx, $CITE_CHECK, ['snapshot']);
    assert_num_eq($snap->{rc}, 1, $snap->{stdout} . $snap->{stderr});
}

# =====================================================================
# 2. CheckConservationTests
# =====================================================================
sub cons_test_conserved_prose_edit_and_cite_form_swap {
    my $fx = new_fx();
    my $before = fx_write($fx, 'manus/secs/01_intro.tex', <<'TEX');
% src: mates/exp/res.md#tab1
Our method achieves 54.6 mIoU (+1.3) at \$5 cost with $x_i + 1$ as in \citep{2021_CLIP_Radford}.
See \figref{fig:arch} and \algref{alg:train}{ln:step} for details \todo{add runtime}.
\begin{equation*}
y = W x + b \label{eq:lin}
\end{equation*}
TEX
    my $after = fx_write($fx, 'manus/secs/01_intro_after.tex', <<'TEX');
Details appear in \figref{fig:arch} and \algref{alg:train}{ln:step} \todo{add runtime}.
% src: mates/exp/res.md#tab1
Following \citet{2021_CLIP_Radford}, our approach reaches 54.6 mIoU (+1.3) for \$5 using $x_i + 1$.
\begin{equation*}
y = W x + b \label{eq:lin}
\end{equation*}
TEX
    my $res = fx_run_pl($fx, $CONSERVATION, [$before, $after]);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
}

sub cons_test_detects_each_protected_violation {
    my $fx = new_fx();
    my $base_tex = <<'TEX';
% src: mates/exp/res.md#tab1
We reach 54.6 mIoU using $x + 1$ and \[a = b\] in \citep{k1}, \ref{sec:m}, \algref{alg:a}{ln:1}.
\begin{align*} z &= 2 \label{eq:z} \end{align*}
Pending \todo{import delta}.
TEX
    my @cases = (
        ['numeric',       sub { my $s = shift; $s =~ s/54\.6/54.7/; $s },                                      'numeric tokens'],
        ['inline-math',   sub { my $s = shift; $s =~ s/\$x \+ 1\$/\$x + 2\$/; $s },                            'math spans'],
        ['bracket-math',  sub { my $s = shift; $s =~ s/\\\[a = b\\\]/\\[a = c\\]/; $s },                       'math spans'],
        ['align-math',    sub { my $s = shift; $s =~ s/z &= 2/z &= 3/; $s },                                   'math spans'],
        ['cite-key',      sub { my $s = shift; $s =~ s/\\citep\{k1\}/\\citep{k2}/; $s },                       'citation/ref/label keys'],
        ['cite-page-opt', sub { my $s = shift; $s =~ s/\\citep\{k1\}/\\citep[p.~12]{k1}/; $s },                'numeric tokens'],
        ['ref-key',       sub { my $s = shift; $s =~ s/\\ref\{sec:m\}/\\ref{sec:n}/; $s },                     'citation/ref/label keys'],
        ['algref-line',   sub { my $s = shift; $s =~ s/\\algref\{alg:a\}\{ln:1\}/\\algref{alg:a}{ln:2}/; $s }, 'citation/ref/label keys'],
        ['label-key',     sub { my $s = shift; $s =~ s/\\label\{eq:z\}/\\label{eq:w}/; $s },                   'citation/ref/label keys'],
        ['src-comment',   sub { my $s = shift; $s =~ s/#tab1/#tab2/; $s },                                     '% src: comment lines'],
        ['todo-arg',      sub { my $s = shift; $s =~ s/import delta/import gain/; $s },                        '\todo{...} markers'],
    );
    my $b = fx_write($fx, 'before.tex', $base_tex);
    for my $c (@cases) {
        my ($name, $mut_fn, $expected) = @$c;
        my $a   = fx_write($fx, "after_$name.tex", $mut_fn->($base_tex));
        my $res = fx_run_pl($fx, $CONSERVATION, [$b, $a]);
        assert_num_eq($res->{rc}, 2, "case=$name " . $res->{stdout} . $res->{stderr});
        assert_in($expected, $res->{stdout}, "case=$name");
    }
}

sub cons_test_float_non_caption_byte_identity {
    my $fx = new_fx();
    my $table_before = <<'TEX';
\begin{table}[t]
\caption{Main results.
% src: mates/exp/res.md#t1
Our method gets 54.6 mIoU.}
\label{tab:main}
\begin{tabular}{lc}
OVSeg & 53.3 \\ % src: mates/exp/res.md#t1
Ours & 54.6 \\[2pt] % src: mates/exp/res.md#t1
\end{tabular}
\end{table}
TEX
    (my $table_caption_edit = $table_before) =~ s/Our method gets 54\.6 mIoU\./Our model attains 54.6 mIoU./;
    (my $table_body_edit    = $table_before) =~ s/OVSeg & 53\.3/OV-Seg & 53.3/;

    my $p_orig = fx_write($fx, 'manus/tabs/04_main.tex',     $table_before);
    my $p_ok   = fx_write($fx, 'manus/tabs/04_main_ok.tex',  $table_caption_edit);
    my $p_bad  = fx_write($fx, 'manus/tabs/04_main_bad.tex', $table_body_edit);

    my $ok = fx_run_pl($fx, $CONSERVATION, [$p_orig, $p_ok]);
    assert_num_eq($ok->{rc}, 0, $ok->{stdout} . $ok->{stderr});

    my $bad = fx_run_pl($fx, $CONSERVATION, [$p_orig, $p_bad]);
    assert_num_eq($bad->{rc}, 2, $bad->{stdout} . $bad->{stderr});
    assert_in('non-\caption lines are not byte-identical', $bad->{stdout});
}

sub cons_test_git_mode {
    my $fx = new_fx();
    fx_git($fx, ['init', '-q']);
    my $sec = fx_write($fx, 'manus/secs/01_intro.tex', "We achieve 54.6 mIoU \\citep{k1}.\n");
    my $tab = fx_write($fx, 'manus/tabs/04_main.tex', "\\begin{table}\\caption{Gain is 1.2.}\\label{tab:m}\nA & 1.2 \\\\\n\\end{table}\n");
    fx_git($fx, ['add', '--', 'manus/secs/01_intro.tex', 'manus/tabs/04_main.tex']);
    fx_git($fx, ['commit', '-qm', 'init']);

    write_text($sec, "Our approach achieves 54.6 mIoU \\citet{k1}.\n");
    my $ok = fx_run_pl($fx, $CONSERVATION, ['--git']);
    assert_num_eq($ok->{rc}, 0, $ok->{stdout} . $ok->{stderr});

    write_text($tab, "\\begin{table}\\caption{Gain is 1.2.}\\label{tab:m}\nB & 1.2 \\\\\n\\end{table}\n");
    my $bad = fx_run_pl($fx, $CONSERVATION, ['--git']);
    assert_num_eq($bad->{rc}, 2, $bad->{stdout} . $bad->{stderr});
    assert_in('manus/tabs/04_main.tex', $bad->{stdout});
}

sub cons_test_duplicate_number_deletion_and_fig_caption {
    my $fx     = new_fx();
    my $b      = fx_write($fx, 'b.tex', "Scores are 54.6 and 54.6 on ResNet-50 across 10--20 runs.\n");
    my $a_drop = fx_write($fx, 'a_drop.tex', "Score is 54.6 on ResNet-50 across 10--20 runs.\n");
    my $r1     = fx_run_pl($fx, $CONSERVATION, [$b, $a_drop]);
    assert_num_eq($r1->{rc}, 2, $r1->{stdout} . $r1->{stderr});
    assert_in('- 54.6', $r1->{stdout});

    my $a_rn = fx_write($fx, 'a_rn.tex', "Scores are 54.6 and 54.6 on ResNet-101 across 10--20 runs.\n");
    my $r2   = fx_run_pl($fx, $CONSERVATION, [$b, $a_rn]);
    assert_num_eq($r2->{rc}, 2, $r2->{stdout} . $r2->{stderr});
    assert_in('- 50', $r2->{stdout});
    assert_in('+ 101', $r2->{stdout});

    my $fig_b = fx_write($fx, 'manus/figs/03_arch.tex',
        "\\begin{figure}[t]\n\\includegraphics[width=\\linewidth]{figs/srcs/03_arch}\n"
      . "\\caption[Short]{Original caption with 3 layers.}\\label{fig:arch}\n\\end{figure}\n");
    my $fig_ok = fx_write($fx, 'manus/figs/03_arch_ok.tex',
        "\\begin{figure}[t]\n\\includegraphics[width=\\linewidth]{figs/srcs/03_arch}\n"
      . "\\caption[Brief]{Polished caption with 3 layers.}\\label{fig:arch}\n\\end{figure}\n");
    my $fig_bad = fx_write($fx, 'manus/figs/03_arch_bad.tex',
        "\\begin{figure}[t]\n\\includegraphics[width=0.9\\linewidth]{figs/srcs/03_arch}\n"
      . "\\caption[Short]{Original caption with 3 layers.}\\label{fig:arch}\n\\end{figure}\n");
    assert_num_eq(fx_run_pl($fx, $CONSERVATION, [$fig_b, $fig_ok])->{rc}, 0);
    assert_num_eq(fx_run_pl($fx, $CONSERVATION, [$fig_b, $fig_bad])->{rc}, 2);
}

sub cons_test_fifo_input_exits_1 {
    my $fx   = new_fx();
    my $fifo = "$fx->{paper}/p.tex";
    mkfifo($fifo, 0600) or die "mkfifo: $!\n";
    my $a   = fx_write($fx, 'a.tex', "Clean.\n");
    my $res = fx_run_pl($fx, $CONSERVATION, [$fifo, $a]);
    assert_num_eq($res->{rc}, 1, $res->{stdout} . $res->{stderr});
}

# =====================================================================
# 3. StyleMetricsTests
# =====================================================================
sub style_test_all_six_bugs_fixed {
    my $fx = new_fx();
    fx_write($fx, 'notes/style.md', <<'MD');
---
updated: 2026-08-01
source: preset:terse
---
## Dials
| Dial | Setting | Notes |
|---|---|---|
| sentence length | short | |
| voice | active, first-person plural | |

## Never
| Never | Use instead |
|---|---|
| Never before | rarely |
| novel | drop |
| delve into | examine |
MD
    fx_write($fx, 'notes/notation.md', <<'MD');
---
updated: 2026-08-01
---
## Terminology canon
| Use | Never | Notes |
|---|---|---|
| bounding box | bbox, bounding-box | |
MD
    my $sec1 = fx_write($fx, 'manus/secs/01_intro.tex', <<'TEX');
% \parahead{Commented} \begin{itemize} \begin{equation} delve into bbox Never before
\parahead{Setup.} We train models fast.
\item Our loss improves recall.
The value $a + b + c + d = e$ matches \citep{us2024_NovelNet_Lee} in \label{sec:novel}.
However, it seems this works.
TEX
    my $sec2 = fx_write($fx, 'manus/secs/02_method.tex',
        "Never before has a bbox looked so novel.\n\\begin{equation}\nx = 1\n\\end{equation}\n");

    my $r1 = fx_run_pl($fx, $STYLE_METRICS, [$sec1]);
    assert_num_eq($r1->{rc}, 0, $r1->{stdout} . $r1->{stderr});
    assert_in('Prose lines measured: 4', $r1->{stdout});
    assert_in('50.0 per 100 sentences (2/4 we/our/us)', $r1->{stdout});
    assert_in('25.0 per 100 sentences (1/4 hedged sentences)', $r1->{stdout});
    assert_in('25.0 per 100 sentences (1/4 explicit connectives', $r1->{stdout});
    assert_in('\parahead=1, lists=0', $r1->{stdout});
    assert_in('not measured per page — scoped run', $r1->{stdout});

    my $bindir = fx_make_stub_bin($fx, 'pdfinfo', "echo \"Pages:          2\"\n");
    fx_write($fx, 'wkdrs/builds/main.pdf', "%PDF-1.4\n");
    my %env = (%{ $fx->{env} }, PATH => "$bindir:" . ($fx->{env}{PATH} // ''));
    my $r_all = fx_run_pl($fx, $STYLE_METRICS, [], env => \%env);
    assert_num_eq($r_all->{rc}, 2, $r_all->{stdout} . $r_all->{stderr});
    assert_in('"Never before"', $r_all->{stdout});
    assert_in('"novel"', $r_all->{stdout});
    assert_in('"bbox"', $r_all->{stdout});
    assert_in('0.50 per page (1 display-math env(s) / 2 page(s)', $r_all->{stdout});
    assert_not_in('"delve into"', $r_all->{stdout});
    my (undef, $never_part) = split /## Never violations/, $r_all->{stdout}, 2;
    assert_not_in('01_intro.tex', $never_part);
    assert_true(-e $sec2);
}

sub style_test_missing_pdf_degrades_cleanly_and_missing_explicit_style_errors {
    my $fx = new_fx();
    fx_write($fx, 'manus/secs/01_intro.tex', "Simple direct sentence.\n");
    my $r = fx_run_pl($fx, $STYLE_METRICS, []);
    assert_num_eq($r->{rc}, 0, $r->{stdout} . $r->{stderr});
    assert_in('not measured — PDF not found', $r->{stdout});

    my $bad = fx_run_pl($fx, $STYLE_METRICS, ['--style', 'notes/no_such_style.md']);
    assert_num_eq($bad->{rc}, 1, $bad->{stdout} . $bad->{stderr});
}

sub style_test_promptbox_and_structural_macros_skipped {
    my $fx = new_fx();
    my $sec = fx_write($fx, 'manus/secs/01_intro.tex', <<'TEX');
\bandedtable
\topstrut
\botstrut
\papertoc
\papertoc[main]
\papertoc[all]
\tableofcontents
\appendixtoc
\begin{promptbox}[System Prompt]
However, it seems we believe our prompt works well.
\end{promptbox}
Direct empirical sentence.
TEX
    my $r = fx_run_pl($fx, $STYLE_METRICS, [$sec]);
    assert_num_eq($r->{rc}, 0, $r->{stdout} . $r->{stderr});
    assert_in('Prose lines measured: 1', $r->{stdout});
    assert_in('0.0 per 100 sentences (0/1 we/our/us)', $r->{stdout});
    assert_in('0.0 per 100 sentences (0/1 hedged sentences)', $r->{stdout});
    assert_in('0.0 per 100 sentences (0/1 explicit connectives', $r->{stdout});
}

sub style_test_skeleton_zero_prose_display_math_and_fifo {
    my $fx = new_fx();
    my $skel = fx_write($fx, 'manus/secs/01_skel.tex', <<'TEX');
\section{Introduction}
\todo{Draft intro.}
\[ a + b = c \]
$$ d = e $$
\begin{itemize}\end{itemize}
\begin{enumerate}\end{enumerate}
TEX
    my $r = fx_run_pl($fx, $STYLE_METRICS, [$skel]);
    assert_num_eq($r->{rc}, 0, $r->{stdout} . $r->{stderr});
    assert_in('not measured — 0 prose lines', $r->{stdout});
    assert_in('lists=2 (itemize=1, enumerate=1)', $r->{stdout});
    assert_in('2 display-math env(s)', $r->{stdout});

    my $ml   = fx_write($fx, 'manus/secs/02_multiline_math.tex', "One real sentence here.\n\$\$\nx + y = z\n\$\$\n");
    my $r_ml = fx_run_pl($fx, $STYLE_METRICS, [$ml]);
    assert_num_eq($r_ml->{rc}, 0, $r_ml->{stdout} . $r_ml->{stderr});
    assert_in('Prose lines measured: 1', $r_ml->{stdout});
    assert_in('1 display-math env(s)', $r_ml->{stdout});

    my $fifo = "$fx->{paper}/manus/secs/02_fifo.tex";
    mkfifo($fifo, 0600) or die "mkfifo: $!\n";
    my $rf = fx_run_pl($fx, $STYLE_METRICS, [$fifo]);
    assert_num_eq($rf->{rc}, 1, $rf->{stdout} . $rf->{stderr});
}

# =====================================================================
# 4. AuditFigsTests
# =====================================================================
sub seed_clean_figs {
    my ($fx) = @_;
    my $ev      = fx_write($fx, 'mates/exp/results.md', "# Results\nmIoU: 54.6\n");
    my $ev_sha  = sha256_hex(read_bytes($ev));
    my $imp_fig = fx_write_bytes($fx, 'mates/exp/ext_plot.pdf', "%PDF-1.4 ext\n");
    my $imp_sha = sha256_hex(read_bytes($imp_fig));
    fx_write($fx, 'mates/MANIFEST.md',
        "# Manifest\n\n## exp/results.md\n- sha256: $ev_sha\n\n## exp/ext_plot.pdf\n- sha256: $imp_sha\n");

    my $pptx = fx_write_bytes($fx, 'manus/figs/srcs/00_teaser.pptx', 'PK-pptx-v1');
    my $pdf1 = fx_write_bytes($fx, 'manus/figs/srcs/00_teaser.pdf',  '%PDF-1.4 teaser');
    fx_write($fx, 'manus/figs/srcs/00_teaser.sources.md', "- Headline bar: % src: mates/exp/results.md#main sha256: $ev_sha\n");
    fx_write($fx, 'manus/figs/srcs/00_teaser.render.yml',
        "source_sha256: " . sha256_hex(read_bytes($pptx)) . "\n"
      . "output_sha256: " . sha256_hex(read_bytes($pdf1)) . "\n"
      . "renderer: soffice\nrendered: 2026-08-01\n");
    fx_write($fx, 'manus/figs/00_teaser.tex',
        "\\begin{figure}[htb]\n\\includegraphics{figs/srcs/00_teaser}\n% src: mates/exp/results.md#main\n\\caption{Teaser shows 54.6.}\\label{fig:teaser}\n\\end{figure}\n");

    my $py_src = fx_write($fx, 'manus/figs/srcs/03_curve.py', "# src: mates/exp/results.md#curve sha256: $ev_sha\nprint('plot')\n");
    my $pdf2   = fx_write_bytes($fx, 'manus/figs/srcs/03_curve.pdf', '%PDF-1.4 curve');
    fx_write($fx, 'manus/figs/srcs/03_curve.render.yml',
        "source_sha256: " . sha256_hex(read_bytes($py_src)) . "\n"
      . "output_sha256: " . sha256_hex(read_bytes($pdf2)) . "\n");
    fx_write($fx, 'manus/figs/03_curve.tex',
        "\\begin{figure}\\includegraphics{figs/srcs/03_curve}\\caption{Curve.}\\label{fig:curve}\\end{figure}\n");

    fx_write($fx, 'manus/figs/srcs/04_flow.drawio', "<mxfile><!-- src: mates/exp/results.md#flow sha256: $ev_sha --><diagram/></mxfile>\n");
    fx_write_bytes($fx, 'manus/figs/srcs/04_flow.pdf', '%PDF-1.4 flow');
    fx_write($fx, 'manus/figs/04_flow.tex',
        "\\begin{figure}\\includegraphics{figs/srcs/04_flow}\\caption{Flow.}\\label{fig:flow}\\end{figure}\n");

    fx_write_bytes($fx, 'manus/figs/srcs/04_imported.pdf', "%PDF-1.4 ext\n");
    fx_write($fx, 'manus/figs/04_imported.tex',
        "\\begin{figure}\\includegraphics{figs/srcs/04_imported}\\caption{Imp.}\\label{fig:imp}\\end{figure}\n");

    fx_write($fx, 'notes/outline.md', <<'MD');
---
finalized: 2026-08-01
---
## Sections
| # | File | Title | Budget (pages) | Claims | Status |
|---|---|---|---|---|---|
| 03 | 03_method.tex | Method | 2 | C1 | drafted |
| 04 | 04_experiments.tex | Experiments | 3 | C2 | drafted |

## Figures
| ID | File | Purpose | Section | Source | Status |
|---|---|---|---|---|---|
| F1 | manus/figs/00_teaser.tex | Teaser | main.tex | manus/figs/srcs/00_teaser.pptx | final |
| F2 | manus/figs/03_curve.tex | Curve | 03_method | manus/figs/srcs/03_curve.py | final |
| F3 | manus/figs/04_flow.tex | Flow | Experiments | manus/figs/srcs/04_flow.drawio | final |
| F4 | manus/figs/04_imported.tex | Imported | 04 | mates/exp/ext_plot.pdf | final |
MD
    fx_write($fx, 'manus/main.tex', "\\input{figs/00_teaser}\n\\input{secs/03_method}\n\\input{secs/04_experiments}\n");
    fx_write($fx, 'manus/secs/03_method.tex', "\\input{figs/03_curve}\n");
    fx_write($fx, 'manus/secs/04_experiments.tex', "\\input{figs/04_flow}\n\\input{figs/04_imported}\n");
}

sub figs_test_clean_audit {
    my $fx = new_fx();
    seed_clean_figs($fx);
    my $env = fx_stub_clean_poppler($fx);
    my $res = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    assert_in('0 finding(s)', $res->{stdout});
}

sub figs_test_detects_orphans_hash_mismatches_unplanned_and_key_drift {
    my $fx = new_fx();
    seed_clean_figs($fx);
    my $env = fx_stub_clean_poppler($fx);
    fx_write_bytes($fx, 'manus/figs/srcs/03_orphan.pdf', '%PDF-1.4 orphan');
    fx_write_bytes($fx, 'manus/figs/srcs/00_teaser.pptx', 'PK-pptx-v2-edited');
    fx_write($fx, 'manus/figs/srcs/03_curve.py', '# src: mates/exp/results.md#curve sha256: ' . ('a' x 64) . "\n");
    fx_write($fx, 'mates/exp/results.md', "# Results\nmIoU: 99.9\n");
    fx_write($fx, 'manus/secs/03_method.tex',
        "\\input{figs/03_curve}\n\\input{figs/04_flow}\n\\input{figs/03_ghost}\n\\includegraphics{figs/srcs/03_orphan}\n");
    my $outl = "$fx->{paper}/notes/outline.md";
    write_text($outl, read_text($outl) . "| F5 | manus/figs/03_wrong-sec.tex | Wrong | 04_experiments | manus/figs/srcs/03_wrong-sec.pptx | draft |\n");

    my $res = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    for my $m (
        '[orphan-graphic]',
        '[render-source-hash-mismatch]',
        '[evidence-sha-mismatch]',
        '[tampered-evidence]',
        '[unplanned-input]',
        '[unplanned-includegraphics]',
        '[includer-key-mismatch]',
        '[section-key-mismatch]',
        '[missing-file]',
    ) {
        assert_in($m, $res->{stdout});
    }
}

sub figs_test_legacy_leftover_pptx_and_planned_row_ok {
    my $fx = new_fx();
    seed_clean_figs($fx);
    my $env = fx_stub_clean_poppler($fx);
    my $outl = "$fx->{paper}/notes/outline.md";
    write_text($outl, read_text($outl) . "| F5 | manus/figs/03_future.tex | Future | 03_method | manus/figs/srcs/03_future.pptx | planned |\n");
    assert_num_eq(fx_run_pl($fx, $AUDIT_FIGS, [], env => $env)->{rc}, 0);

    fx_write_bytes($fx, 'manus/figs/srcs/03_curve.pptx', 'old-pptx');
    my $res = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    assert_in('[leftover-pptx]', $res->{stdout});
    assert_not_in('[render-source-hash-mismatch]', $res->{stdout});
}

sub figs_test_fifo_exits_1 {
    my $fx = new_fx();
    seed_clean_figs($fx);
    my $fifo = "$fx->{paper}/manus/figs/srcs/03_fifo.pdf";
    mkfifo($fifo, 0600) or die "mkfifo: $!\n";
    my $res = fx_run_pl($fx, $AUDIT_FIGS, []);
    assert_num_eq($res->{rc}, 1, $res->{stdout} . $res->{stderr});
}

# =====================================================================
# 5. PosterCheckTests
# =====================================================================
sub seed_poster {
    my ($fx) = @_;
    my $ev     = fx_write($fx, 'mates/exp/results.md', "mIoU: 54.6\n");
    my $ev_sha = sha256_hex(read_bytes($ev));
    fx_write($fx, 'mates/MANIFEST.md', "# Manifest\n\n## exp/results.md\n- sha256: $ev_sha\n");
    fx_write($fx, 'notes/story.md', "---  \ncycle: cvpr_2027\n---\t\n# Story\n");
    fx_write_bytes($fx, 'manus/figs/srcs/00_teaser.pdf', "%PDF-1.4 teaser\n");
    fx_write_bytes($fx, 'manus/figs/srcs/03_arch.png',   "\x89PNG\r\n\x1a\n");
    fx_write($fx, 'cycls/cvpr_2027/poster/POSTER_PLAN.md',
        "--- \ncycle: cvpr_2027\nsize: A0\norientation: portrait\nsize_confirmed: 2026-08-01\nlayout: billboard\nstate: drafted\n---  \n## Evidence\n- mates/exp/results.md — sha256: $ev_sha\n");
    fx_write($fx, 'cycls/cvpr_2027/poster/poster.tex', <<'TEX');
\documentclass[a0paper, portrait, 25pt]{tikzposter}
\begin{document}
\maketitle
% \todo{commented out is fine}
\begin{columns}
  \column{0.46}
  \block{Takeaway}{
    % src: mates/exp/results.md#main
    Our method reaches 54.6 mIoU.
    \includegraphics[width=0.9\linewidth]{../../../manus/figs/srcs/00_teaser}
    \includegraphics[width=0.8\linewidth]{../../../manus/figs/srcs/03_arch.png}
  }
\end{columns}
\end{document}
TEX
    fx_write($fx, 'wkdrs/builds/poster/poster.pdf', "%PDF-1.4 dummy\n");
    return $ev_sha;
}

sub poster_test_clean_poster_with_stub_tools {
    my $fx = new_fx();
    seed_poster($fx);
    my $bindir = fx_make_stub_bin($fx, 'pdfinfo',
        "echo \"Pages:           1\"\necho \"Page size:       2383.94 x 3370.39 pts (A0)\"\necho \"Page rot:        0\"\n");
    fx_make_stub_bin($fx, 'pdffonts', <<'SH');
cat <<'EOF'
name                                 type              encoding         emb sub uni object ID
------------------------------------ ----------------- ---------------- --- --- --- ---------
AAAAAA+NimbusSans-Bold               Type 1            Standard         yes yes yes      5  0
EOF
SH
    fx_make_stub_bin($fx, 'pdftotext', <<'SH');
cat <<'EOF'
<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "x">
<html xmlns="http://www.w3.org/1999/xhtml"><body><doc><page width="2383" height="3370">
  <word xMin="10" yMin="100" xMax="200" yMax="176">Takeaway</word>
  <word xMin="10" yMin="200" xMax="80" yMax="228">BodyWord</word>
  <word xMin="10" yMin="300" xMax="60" yMax="322">Footnote</word>
</page></doc></body></html>
EOF
SH
    my %env = (%{ $fx->{env} }, PATH => "$bindir:" . ($fx->{env}{PATH} // ''));
    my $res = fx_run_pl($fx, $POSTER_CHECK, [], env => \%env);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    assert_in("22.00 pt  'Footnote'", $res->{stdout});
    assert_not_in('<word', $res->{stdout});
    assert_not_in('<!DOCTYPE', $res->{stdout});
}

sub poster_test_catches_todo_unsourced_tamper_size_and_legibility {
    my $fx = new_fx();
    seed_poster($fx);
    fx_write($fx, 'mates/exp/results.md', "mIoU: 59.9\n");
    fx_write($fx, 'cycls/cvpr_2027/poster/poster.tex', <<'TEX');
\documentclass[a0paper, portrait, 25pt]{tikzposter}
\begin{document}
\block{Bad}{
  Naked gain 12.3 here and \todo{fix me}.
  \includegraphics{../../../manus/figs/srcs/99_missing}
}
\end{document}
TEX
    my $bindir = fx_make_stub_bin($fx, 'pdfinfo',
        "echo \"Pages:           2\"\necho \"Page size:       2000.0 x 3000.0 pts\"\n");
    fx_make_stub_bin($fx, 'pdffonts', <<'SH');
cat <<'EOF'
name                                 type              encoding         emb sub uni object ID
------------------------------------ ----------------- ---------------- --- --- --- ---------
AAAAAA+NimbusSans-Bold               Type 1            Standard         yes yes yes      5  0
EOF
SH
    fx_make_stub_bin($fx, 'pdftotext', <<'SH');
cat <<'EOF'
<html xmlns="http://www.w3.org/1999/xhtml"><body><doc><page width="2000" height="3000">
  <word xMin="10" yMin="10" xMax="50" yMax="24.5">TinyAxis</word>
</page></doc></body></html>
EOF
SH
    my %env = (%{ $fx->{env} }, PATH => "$bindir:" . ($fx->{env}{PATH} // ''));
    my $res = fx_run_pl($fx, $POSTER_CHECK, [], env => \%env);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    for my $m (
        '[tampered-evidence]',
        '[evidence-disk-sha-mismatch]',
        '[todo-found]',
        '[unsourced-number]',
        '[missing-poster-graphic]',
        '[pdf-page-count]',
        '[pdf-size-mismatch]',
        '[legibility-below-floor]',
        "14.50 pt  'TinyAxis'",
    ) {
        assert_in($m, $res->{stdout});
    }
}

sub poster_test_explicit_cycle_landscape_rotation_and_outlined_pdf {
    my $fx = new_fx();
    seed_poster($fx);
    unlink "$fx->{paper}/notes/story.md";
    my $plan_p = "$fx->{paper}/cycls/cvpr_2027/poster/POSTER_PLAN.md";
    my $txt    = read_text($plan_p);
    $txt =~ s/size: A0/size: 48 x 36 in/;
    $txt =~ s/orientation: portrait/orientation: landscape/;
    write_text($plan_p, $txt);

    my $bindir = fx_make_stub_bin($fx, 'pdfinfo',
        "echo \"Pages:           1\"\necho \"Page size:       2592.0 x 3456.0 pts\"\necho \"Page rot:        90\"\n");
    fx_make_stub_bin($fx, 'pdffonts', <<'SH');
cat <<'EOF'
name                                 type              encoding         emb sub uni object ID
------------------------------------ ----------------- ---------------- --- --- --- ---------
EOF
SH
    fx_make_stub_bin($fx, 'pdftotext', "echo '<html><body><doc><page width=\"3456\" height=\"2592\"></page></doc></body></html>'\n");
    my %env = (%{ $fx->{env} }, PATH => "$bindir:" . ($fx->{env}{PATH} // ''));
    my $res = fx_run_pl($fx, $POSTER_CHECK, ['--cycle', 'cvpr_2027'], env => \%env);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    assert_in('DEGRADED: pdftotext -bbox extracted 0 words', $res->{stdout});
}

sub poster_test_degrades_gracefully_without_pdf_tools {
    my $fx = new_fx();
    seed_poster($fx);
    my %env = (%{ $fx->{env} }, PATH => '/nonexistent-bin-only');
    my $res = fx_run_pl($fx, $POSTER_CHECK, [], env => \%env);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    assert_in('DEGRADED: pdfinfo not installed', $res->{stdout});
    assert_in('DEGRADED: pdffonts not installed', $res->{stdout});
    assert_in('DEGRADED: pdftotext not installed', $res->{stdout});
}

sub poster_test_real_compiled_pdf_check {
    return 'SKIP: pdflatex/pdfinfo/pdftotext required'
        unless defined(which_exe('pdflatex')) && defined(which_exe('pdfinfo')) && defined(which_exe('pdftotext'));
    my $fx      = new_fx();
    seed_poster($fx);
    my $tmp_tex = "$fx->{base}/real_poster.tex";
    write_text($tmp_tex, <<'TEX');
\documentclass{article}
\usepackage[paperwidth=841mm,paperheight=1189mm]{geometry}
\pagestyle{empty}
\begin{document}
\fontsize{72}{84}\selectfont BigTitle
\fontsize{12}{14}\selectfont tinyword
\end{document}
TEX
    run_proc(cmd => ['pdflatex', '-interaction=nonstopmode', $tmp_tex], cwd => $fx->{base}, timeout => 60, check => 1);
    my $res = fx_run_pl($fx, $POSTER_CHECK, ['--pdf', "$fx->{base}/real_poster.pdf"]);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    assert_in('[legibility-below-floor]', $res->{stdout});
    assert_in('tinyword', $res->{stdout});
    assert_not_in('[pdf-size-mismatch]', $res->{stdout});
    assert_not_in('[pdf-page-count]', $res->{stdout});
}

# =====================================================================
# 6. PreflightTests
# =====================================================================
sub seed_clean_git_repo {
    my ($fx, $anon) = @_;
    $anon //= 'true';
    fx_git($fx, ['init', '-q']);
    fx_write($fx, '.gitignore', ".env\nwkdrs/\n");
    fx_write($fx, 'manus/main.tex',
        "\\documentclass[twocolumn]{stys/stage}\n\\title{Real Paper Title}\n\\author{Alice Smith}\n\\begin{document}\n\\input{secs/01_intro}\n\\end{document}\n");
    fx_write($fx, 'manus/secs/01_intro.tex', "Intro prose.\n");
    fx_write($fx, 'notes/story.md', "---  \ncycle: cvpr_2027\n---\t \n# Story\n");
    fx_write($fx, 'notes/adopt.md', "--- \nadopted: 2026-07-01\nbackfilled: 2026-08-01\n---  \n");
    fx_write($fx, 'notes/claims.md',
        "---\nupdated: 2026-08-01\n---\n"
      . "| ID | Claim | Type | Stated in | Evidence | Status |\n"
      . "|---|---|---|---|---|---|\n"
      . "| C1 | Main claim | performance | `01_intro` | `mates/exp/r.md#t1` | verified |\n");
    my $ev = fx_write($fx, 'mates/exp/r.md', "score: 1.0\n");
    fx_write($fx, 'mates/MANIFEST.md', "# Manifest\n\n## exp/r.md\n- sha256: " . sha256_hex(read_bytes($ev)) . "\n");
    fx_write($fx, 'cycls/cvpr_2027/venue.yml', <<'YML');
venue: CVPR
year: 2027
cycle: cvpr_2027
template: arxiv
page_limit_main: 8
references_in_limit: false
anonymized: true
response_type: rebuttal
checklist: none
confirmed: 2026-08-01
YML
    fx_write($fx, 'tasks/cvpr_2027_promises.md', "---\ncycle: cvpr_2027\n---\n- [x] P1 kept\n");
    fx_write($fx, 'tasks/claims_followups.md',   "---\nupdated: 2026-08-01\n---\n- [x] Fixed\n");
    fx_write($fx, 'tasks/cites_followups.md',    "---\nupdated: 2026-08-01\n---\n- [x] Fixed\n");
    fx_write($fx, '.env', "ANON=$anon\nLATEX_ENGINE=pdflatex\n");
    fx_git($fx, [
        'add', '--',
        '.gitignore', 'manus/main.tex', 'manus/secs/01_intro.tex',
        'notes/story.md', 'notes/adopt.md', 'notes/claims.md',
        'mates/exp/r.md', 'mates/MANIFEST.md',
        'cycls/cvpr_2027/venue.yml',
        'tasks/cvpr_2027_promises.md', 'tasks/claims_followups.md', 'tasks/cites_followups.md',
    ]);
    fx_git($fx, ['commit', '-qm', 'clean repo']);
}

sub preflight_test_gate_clean_review_and_camera {
    my $fx = new_fx();
    seed_clean_git_repo($fx, 'true');
    my $r_rev = fx_run_pl($fx, $PREFLIGHT, ['gate', '--mode', 'review']);
    assert_num_eq($r_rev->{rc}, 0, $r_rev->{stdout} . $r_rev->{stderr});
    assert_in('0 blocker(s), 0 soft finding(s)', $r_rev->{stdout});

    fx_write($fx, '.env', "ANON=false\nLATEX_ENGINE=pdflatex\n");
    my $r_cam = fx_run_pl($fx, $PREFLIGHT, ['gate', '--mode', 'camera']);
    assert_num_eq($r_cam->{rc}, 0, $r_cam->{stdout} . $r_cam->{stderr});
}

sub preflight_test_gate_detects_all_blockers_and_soft_findings {
    my $fx = new_fx();
    seed_clean_git_repo($fx, 'false');
    my $today = today_iso();
    fx_git($fx, ['tag', "freeze/cvpr_2027_$today"]);

    fx_write($fx, 'manus/secs/01_intro.tex', "Dirty edit.\n");
    fx_write($fx, 'tasks/cvpr_2027_venue.md', "- [ ] V1 pending\n");
    fx_write($fx, 'cycls/cvpr_2027/venue.yml',
        "venue: CVPR\npage_limit_main: \nanonymized: true\nresponse_type: response-letter\nchecklist: \nconfirmed: \n");
    fx_write($fx, 'cycls/cvpr_2027/response/RESPONSE_2026-08-02.md', "---\ncycle: cvpr_2027\nsources: received_r1.md\n---\n");
    fx_write($fx, 'notes/adopt.md', "---\nadopted: 2026-07-01\nbackfilled:\n---\n");
    fx_write($fx, 'tasks/cvpr_2027_promises.md', "---\ncycle: cvpr_2027\n---\n- [ ] R1.W1 add ablation\n");
    fx_write($fx, 'notes/claims.md', <<'MD');
| ID | Claim | Type | Stated in | Evidence | Status |
|---|---|---|---|---|---|
| C1 | Unsourced | performance | `01_intro` | — | unsourced |
| C2 | Weakened | performance | `01_intro` | `mates/exp/r.md` | weakened |
| C3 | Dropped | factual | `01_intro` | `mates/exp/r.md` | dropped |
| C4 | Drafted | performance | `01_intro` | `mates/exp/r.md` | drafted |
MD
    fx_write($fx, 'tasks/claims_followups.md',
        "- [ ] manus/secs/01_intro.tex:5 naked value (unsourced)\n"
      . "- [ ] manus/tabs/04_main.tex:3 54.6 vs 54.3 (mismatched)\n");
    fx_write($fx, 'tasks/cites_followups.md', "- [ ] missing note for 2021_CLIP_Radford\n");

    my $res = fx_run_pl($fx, $PREFLIGHT, ['gate', '--mode', 'review']);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    for my $m (
        '[dirty-tree]',
        'tasks/cvpr_2027_venue.md',
        '[freeze-tag-exists]',
        '[venue-unconfirmed]',
        '[venue-missing-field]',
        '[anon-mismatch]',
        '[adopt-not-backfilled]',
        '[open-promise]',
        '[claim-unsourced]',
        '[claim-weakened]',
        '[claim-dropped]',
        '[claim-unverified]',
        '[claims-followup-unsourced]',
        '[claims-followup-mismatched]',
        '[cites-followup]',
    ) {
        assert_in($m, $res->{stdout});
    }
}

sub preflight_test_convert_scan_all_packages_and_graphics {
    my $fx = new_fx();
    fx_write_bytes($fx, 'manus/figs/srcs/00_teaser.pdf',          "%PDF-1.4\n");
    fx_write_bytes($fx, 'manus/figs/srcs/00_lab-logo.pdf',        "%PDF-1.4\n");
    fx_write_bytes($fx, 'manus/figs/srcs/03_arch.png',            "\x89PNG\r\n\x1a\n");
    fx_write_bytes($fx, 'manus/figs/srcs/03_panels/panel-a.pdf',  "%PDF-1.4\n");
    fx_write($fx, 'manus/main.tex',
        "\\documentclass{stys/stage}\n\\papercolor{blue}\\shorttitle{Short}\\paperlogo[0.40cm]{00_lab-logo}\\paperfooter{Preprint.}\\model{https://example.org/m}\\keywords{vision}\n\\begin{document}\n\\includegraphics{00_teaser}\n\\end{document}\n");
    fx_write($fx, 'manus/secs/01_intro.tex', <<'TEX');
% \FloatBarrier commented out should not trigger if absent elsewhere
Cite \citep{k1}, link \href{https://example.org}{site} and \path{stys/stage.cls}.
Math $x \coloneqq \bm{w}$ and \cref{fig:arch}.
\begin{itemize}[leftmargin=*]\item A\end{itemize}
\begin{algorithm}\State $x \leftarrow 1$\end{algorithm}
\FloatBarrier
TEX
    fx_write($fx, 'manus/tabs/04_main.tex', "\\begin{NiceTabular}{cc}\\SI{12}{ms} & \\num{1000}\\end{NiceTabular}\n");
    fx_write($fx, 'manus/figs/03_arch.tex',
        "\\begin{figure}\\includegraphics[width=\\linewidth]{figs/srcs/03_arch}\\includegraphics{03_panels/panel-a}\\end{figure}\n");

    my $res = fx_run_pl($fx, $PREFLIGHT, ['convert-scan']);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    for my $pkg (qw(algorithm bm cleveref enumitem hyperref mathtools natbib nicematrix placeins siunitx url)) {
        assert_in("- $pkg:", $res->{stdout});
    }
    assert_not_in('- tcolorbox:', $res->{stdout});
    for my $cmd (qw(keywords model papercolor paperfooter paperlogo shorttitle)) {
        assert_in("- \\$cmd: lines 2", $res->{stdout});
    }
    assert_in('- manus/figs/srcs/00_teaser.pdf',         $res->{stdout});
    assert_in('- manus/figs/srcs/00_lab-logo.pdf',       $res->{stdout});
    assert_in('- manus/figs/srcs/03_arch.png',           $res->{stdout});
    assert_in('- manus/figs/srcs/03_panels/panel-a.pdf', $res->{stdout});

    # Backwards compatibility: pre-editorial STAGE repos updated via execs/update.sh
    # still have \paperstyle/\papertheme and tcolorbox detected cleanly.
    fx_write($fx, 'manus/main.tex',
        "\\documentclass{stys/stage}\n\\paperstyle{fancy}\\papertheme{green}\n\\begin{document}\n\\end{document}\n");
    fx_write($fx, 'manus/secs/02_box.tex', "\\begin{tcolorbox}Legacy box\\end{tcolorbox}\n");
    my $legacy = fx_run_pl($fx, $PREFLIGHT, ['convert-scan']);
    assert_num_eq($legacy->{rc}, 0, $legacy->{stdout} . $legacy->{stderr});
    assert_in('- tcolorbox:', $legacy->{stdout});
    assert_in('- \paperstyle: lines 2', $legacy->{stdout});
    assert_in('- \papertheme: lines 2', $legacy->{stdout});

    fx_write($fx, 'manus/figs/04_missing.tex', "\\includegraphics{figs/srcs/04_missing}\n");
    my $res2 = fx_run_pl($fx, $PREFLIGHT, ['convert-scan']);
    assert_num_eq($res2->{rc}, 2, $res2->{stdout} . $res2->{stderr});
    assert_in('MISSING manus/figs/04_missing.tex:1: figs/srcs/04_missing', $res2->{stdout});
}

sub preflight_test_verify_pkg_forbidden_leaks_and_anon {
    my $fx  = new_fx();
    my $pkg = "$fx->{base}/pkg_clean";
    make_path($pkg);
    write_text("$pkg/main.tex",
        "\\documentclass[anon]{stys/stage}\n% \\author{Alice Smith}\n% src: mates/exp/results.md#tab1\n\\begin{document}\nHello.\n\\end{document}\n");
    write_text("$pkg/main.bbl", "\\begin{thebibliography}{1}\\end{thebibliography}\n");

    my $ok = fx_run_pl($fx, $PREFLIGHT, ['verify-pkg', $pkg, '--anon']);
    assert_num_eq($ok->{rc}, 0, $ok->{stdout} . $ok->{stderr});
    assert_in('WARN [anon-comment]', $ok->{stdout});
    assert_in('WARN [anon-src-comment]', $ok->{stdout});

    write_text("$pkg/.build/x.log", "log\n");
    write_bytes("$pkg/01_plot.assets/bg.png", "\x89PNG\x00\x00");
    for my $bf (qw(a.aux a.log a.fls f.pptx f.py f.drawio f.sources.md f.render.yml)) {
        write_text("$pkg/$bf", "bad\n");
    }
    write_text("$pkg/secs/01.tex",
        "\\author{Real Person}\nPath /Users/alice/secret and /home/bob/data.\n"
      . "\\paperlogo{lab_logo}\n\\paperfooter{My Lab}\n\\model{https://hf.co/lab/m}\n");

    my $bad = fx_run_pl($fx, $PREFLIGHT, ['verify-pkg', $pkg, '--anon']);
    assert_num_eq($bad->{rc}, 2, $bad->{stdout} . $bad->{stderr});
    for my $m (
        '[forbidden-dir] .build/',
        '[forbidden-dir] 01_plot.assets/',
        '[forbidden-file] a.aux',
        '[forbidden-file] a.log',
        '[forbidden-file] a.fls',
        '[forbidden-file] f.pptx',
        '[forbidden-file] f.py',
        '[forbidden-file] f.drawio',
        '[forbidden-file] f.sources.md',
        '[forbidden-file] f.render.yml',
        "[path-leak] secs/01.tex:2: local path '/Users/alice/secret'",
        '[anon-leak] secs/01.tex:1:',
        "[anon-leak] secs/01.tex:3: typeset \\paperlogo without 'anonymous'",
        "[anon-leak] secs/01.tex:4: typeset \\paperfooter without 'anonymous'",
        "[anon-leak] secs/01.tex:5: typeset \\model without 'anonymous'",
    ) {
        assert_in($m, $bad->{stdout});
    }
}

sub preflight_test_gate_camera_placeholders_manifest_tamper_and_template {
    my $fx = new_fx();
    seed_clean_git_repo($fx, 'false');
    fx_write($fx, 'manus/main.tex',
        "\\documentclass[anon]{stys/stage}\n\\title{Untitled STAGE Manuscript}\n\\author{Anonymous Authors}\n\\begin{document}\\end{document}\n");
    fx_write($fx, 'mates/exp/r.md', "tampered: 9.9\n");
    my $venue_p = "$fx->{paper}/cycls/cvpr_2027/venue.yml";
    (my $venue = read_text($venue_p)) =~ s/template: arxiv/template: cvpr/;
    write_text($venue_p, $venue);
    fx_git($fx, ['add', '--', 'manus/main.tex', 'mates/exp/r.md', 'cycls/cvpr_2027/venue.yml']);
    fx_git($fx, ['commit', '-qm', 'camera issues']);

    my $res = fx_run_pl($fx, $PREFLIGHT, ['gate', '--mode', 'camera']);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    for my $m ('[camera-placeholder]', '[camera-anon-option]', '[manifest-tampered]', '[template-missing]') {
        assert_in($m, $res->{stdout});
    }

    # New stock main.tex placeholders (\title{Paper Title}, \abstract{Abstract placeholder.})
    fx_write($fx, 'manus/main.tex',
        "\\documentclass{stys/stage}\n\\title{Paper Title}\n\\author{Ada Lovelace}\n\\abstract{Abstract placeholder.}\n\\begin{document}\\end{document}\n");
    my $res_new = fx_run_pl($fx, $PREFLIGHT, ['gate', '--mode', 'camera']);
    assert_num_eq($res_new->{rc}, 2, $res_new->{stdout} . $res_new->{stderr});
    assert_in('placeholder \title{Paper Title}', $res_new->{stdout});
    assert_in('placeholder \abstract{Abstract placeholder.}', $res_new->{stdout});
}

sub preflight_test_verify_pkg_anon_no_false_positives_and_fifo {
    my $fx  = new_fx();
    my $pkg = "$fx->{base}/pkg_anon_ok";
    make_path($pkg);
    write_text("$pkg/main.tex",
        "\\documentclass[anon]{stys/stage}\n% \\author{Anonymous Authors}\n% \\newcommand{\\model}{MyNet}\n\\begin{document}\n\\includegraphics{figs/srcs/01_teaser\@2x.png}\n\\model{ResNet-50} and \\paper{our method}\n\\end{document}\n");
    write_text("$pkg/secs/01_body.tex",
        "We evaluate \\model{ResNet-50} and \\dataset{ImageNet} in \\paper{Section 3} with \\code{x = 1}.\n% \\model is defined in main.tex\n");
    my $ok = fx_run_pl($fx, $PREFLIGHT, ['verify-pkg', $pkg, '--anon']);
    assert_num_eq($ok->{rc}, 0, $ok->{stdout} . $ok->{stderr});
    assert_not_in('WARN', $ok->{stdout});

    write_text("$pkg/main.tex",
        "\\documentclass[anon]{stys/stage}\n\\model{MyLabModel}\n\\begin{document}\nHi\n\\end{document}\n");
    my $bad_pre = fx_run_pl($fx, $PREFLIGHT, ['verify-pkg', $pkg, '--anon']);
    assert_num_eq($bad_pre->{rc}, 2, $bad_pre->{stdout} . $bad_pre->{stderr});
    assert_in("[anon-leak] main.tex:2: typeset \\model without 'anonymous'", $bad_pre->{stdout});

    write_text("$pkg/main.tex", "\\documentclass[twocolumn]{stys/stage}\n\\begin{document}Hi\\end{document}\n");
    my $bad_doc = fx_run_pl($fx, $PREFLIGHT, ['verify-pkg', $pkg, '--anon']);
    assert_num_eq($bad_doc->{rc}, 2, $bad_doc->{stdout} . $bad_doc->{stderr});
    assert_in("lacks 'anon' option", $bad_doc->{stdout});

    write_text("$pkg/main.tex", <<'TEX');
\documentclass[anon]{stys/stage}
\author{Anonymous Authors} \email{alice@uni.edu}
\begin{document}
\parahead{Acknowledgments.} We thank collaborators.
% \author{Anonymous Authors} \email{bob@uni.edu}
% \parahead{Acknowledgments.}
\end{document}
TEX
    my $bad_multi = fx_run_pl($fx, $PREFLIGHT, ['verify-pkg', $pkg, '--anon']);
    assert_num_eq($bad_multi->{rc}, 2, $bad_multi->{stdout} . $bad_multi->{stderr});
    assert_in("typeset \\email without 'anonymous'", $bad_multi->{stdout});
    assert_in('typeset email address (alice@uni.edu)', $bad_multi->{stdout});
    assert_in('typeset acknowledgments heading (\parahead)', $bad_multi->{stdout});
    assert_in('WARN [anon-comment] main.tex:5:', $bad_multi->{stdout});
    assert_in('WARN [anon-comment] main.tex:6:', $bad_multi->{stdout});

    mkfifo("$pkg/fifo.tex", 0600) or die "mkfifo: $!\n";
    my $res_fifo = fx_run_pl($fx, $PREFLIGHT, ['verify-pkg', $pkg]);
    assert_num_eq($res_fifo->{rc}, 1, $res_fifo->{stdout} . $res_fifo->{stderr});
}

sub preflight_test_convert_scan_listings_amsthm_appendixtoc_and_contrib_anon {
    my $fx = new_fx();
    fx_write($fx, 'manus/main.tex', <<'TEX');
\documentclass[anon]{stys/stage}
\papercolor{slate}
\begin{document}
\papertoc[all]
\beginappendix
\appendixtoc
\end{document}
TEX
    fx_write($fx, 'manus/secs/00_toc.tex', "\\papertoc[main]\n");
    fx_write($fx, 'manus/secs/01_theory.tex', <<'TEX');
% \papertoc commented out should not trigger
\begin{theorem}
Every bounded sequence has a convergent subsequence.
\end{theorem}
\begin{proof}
Standard argument.
\end{proof}
Inline \lstinline|x = 1| and block:
\begin{lstlisting}[language=Python]
def f(x):
    return x + 1
\end{lstlisting}
TEX
    fx_write($fx, 'manus/secs/10_appendix.tex', "\\appendixtoc\n");

    my $scan = fx_run_pl($fx, $PREFLIGHT, ['convert-scan']);
    assert_num_eq($scan->{rc}, 0, $scan->{stdout} . $scan->{stderr});
    assert_in('- amsthm:', $scan->{stdout});
    assert_in('- listings:', $scan->{stdout});
    assert_in('- \papertoc: lines 4', $scan->{stdout});
    assert_in('- \appendixtoc: lines 6', $scan->{stdout});
    assert_in('- \papertoc (body): manus/secs/00_toc.tex:1', $scan->{stdout});
    assert_in('- \appendixtoc (body): manus/secs/10_appendix.tex:1', $scan->{stdout});
    assert_not_in('manus/secs/01_theory.tex:1', $scan->{stdout});

    my $pkg = "$fx->{base}/pkg_contrib_anon";
    make_path($pkg);
    write_text("$pkg/main.tex", <<'TEX');
\documentclass[anon]{stys/stage}
\begin{document}
\section{Our Contributions}
\subsection{Summary of Contributions}
\parahead{Contributions} We present three findings.
\paragraph{Key Contributions} Detailed below.
\end{document}
TEX
    my $ok = fx_run_pl($fx, $PREFLIGHT, ['verify-pkg', $pkg, '--anon']);
    assert_num_eq($ok->{rc}, 0, $ok->{stdout} . $ok->{stderr});
    assert_not_in('[anon-leak]', $ok->{stdout});

    write_text("$pkg/secs/04_back.tex", <<'TEX');
\begin{contributions}
Alice ran experiments.
\end{contributions}
\section*{Author Contributions}
\parahead{Author Contributions}
\section*{Contributions}
% \begin{contributions}
% \section*{Author Contributions}
TEX
    my $bad = fx_run_pl($fx, $PREFLIGHT, ['verify-pkg', $pkg, '--anon']);
    assert_num_eq($bad->{rc}, 2, $bad->{stdout} . $bad->{stderr});
    assert_in('[anon-leak] secs/04_back.tex:1: typeset author-contributions environment (\begin{contributions})', $bad->{stdout});
    assert_in('[anon-leak] secs/04_back.tex:4: typeset author-contributions heading (\section)', $bad->{stdout});
    assert_in('[anon-leak] secs/04_back.tex:5: typeset author-contributions heading (\parahead)', $bad->{stdout});
    assert_in('[anon-leak] secs/04_back.tex:6: typeset author-contributions heading (\section)', $bad->{stdout});
    assert_in('WARN [anon-comment] secs/04_back.tex:7:', $bad->{stdout});
    assert_in('WARN [anon-comment] secs/04_back.tex:8:', $bad->{stdout});
}

sub preflight_test_verify_pkg_compile_catches_stys_texinputs_bug {
    return 'SKIP: latexmk required' unless defined which_exe('latexmk');
    my $fx      = new_fx();
    my $pkg_bad = "$fx->{base}/pkg_texinputs_bad";
    write_text("$pkg_bad/stys/custompkg.sty", "\\ProvidesPackage{custompkg}\n\\newcommand{\\myhello}{Hello}\n");
    write_text("$pkg_bad/main.tex", "\\documentclass{article}\n\\usepackage{custompkg}\n\\begin{document}\\myhello\\end{document}\n");
    my $res_bad = fx_run_pl($fx, $PREFLIGHT, ['verify-pkg', $pkg_bad, '--compile']);
    assert_num_eq($res_bad->{rc}, 2, $res_bad->{stdout} . $res_bad->{stderr});
    assert_in('[compile-failed]', $res_bad->{stdout});
    assert_eq(list_dir_names($pkg_bad), 'main.tex,stys');

    my $pkg_ok = "$fx->{base}/pkg_texinputs_ok";
    write_text("$pkg_ok/stys/custompkg.sty", "\\ProvidesPackage{stys/custompkg}\n\\newcommand{\\myhello}{Hello}\n");
    write_text("$pkg_ok/main.tex", "\\documentclass{article}\n\\usepackage{stys/custompkg}\n\\begin{document}\\myhello\\end{document}\n");
    my $res_ok = fx_run_pl($fx, $PREFLIGHT, ['verify-pkg', $pkg_ok, '--compile']);
    assert_num_eq($res_ok->{rc}, 0, $res_ok->{stdout} . $res_ok->{stderr});
    assert_in('compile=ok', $res_ok->{stdout});
    assert_eq(list_dir_names($pkg_ok), 'main.tex,stys');
}

# =====================================================================
# 7. FigCheckTests
# =====================================================================
sub figcheck_test_clean_pdf_and_halo_exclusion {
    my $fx  = new_fx();
    my $pdf = fx_write_bytes($fx, 'fig.pdf', "%PDF-1.4 dummy\n");
    my $src = fx_write($fx, 'results.md', "acc: 0.5462\n");
    my $words = <<'XML';
  <word xMin="10" yMin="20" xMax="50" yMax="30">Ours</word>
  <word xMin="10.2" yMin="20.1" xMax="50.2" yMax="30.1">Ours</word>
  <word xMin="54" yMin="20" xMax="80" yMax="30">54.6%</word>
  <word xMin="10" yMin="42" xMax="55" yMax="50">Layer</word>
  <word xMin="58" yMin="42" xMax="68" yMax="50">12</word>
XML
    my $env = fx_stub_clean_poppler($fx, width => 234.88, height => 160.0, words => $words);
    my $res = fx_run_pl($fx, $FIG_CHECK, [$pdf, '--width', '234.88', '--floor', '7.0', '--sources', $src], env => $env);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    assert_in('0 error(s), 0 warning(s), 0 degraded', $res->{stdout});
}

sub figcheck_test_hard_errors_pages_width_fonts_type_clip_overlap {
    my $fx  = new_fx();
    my $pdf = fx_write_bytes($fx, 'bad.pdf', "%PDF-1.4 dummy\n");
    my $fonts = <<'TXT';
Helvetica                            Type 1            Standard         no  no  no       5  0
[none]                               Type 3            Custom           yes no  no       6  0
TXT
    my $words = <<'XML';
  <word xMin="10" yMin="20" xMax="50" yMax="24.5">Tiny</word>
  <word xMin="10" yMin="40" xMax="70" yMax="50">Alpha</word>
  <word xMin="20" yMin="44" xMax="80" yMax="54">Beta</word>
  <word xMin="290" yMin="80" xMax="325" yMax="90">Clipped</word>
XML
    my $env = fx_stub_clean_poppler($fx, pages => 2, width => 320.0, height => 160.0, fonts => $fonts, words => $words);
    my $res = fx_run_pl($fx, $FIG_CHECK, [$pdf, '--width', '234.88', '--floor', '7.0'], env => $env);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    for my $tag (
        '[pdf-page-count]',
        '[pdf-width-severe]',
        '[pdf-font-unembedded]',
        '[pdf-font-type3]',
        '[pdf-type-tiny]',
        '[pdf-text-clipped]',
        '[pdf-text-overlap]',
    ) {
        assert_in($tag, $res->{stdout});
    }
}

sub figcheck_test_warnings_drift_small_type_and_crowded_exit_0 {
    my $fx  = new_fx();
    my $pdf = fx_write_bytes($fx, 'warn.pdf', "%PDF-1.4 dummy\n");
    # Line A: y=[40,50] -> shrunk y=[42,48], x=[10.3,59.7]
    # Line B: y=[45.5,55.5] -> shrunk y=[47.5,53.5], x=[58.8,99.7]
    # Intersection: dx = 59.7 - 58.8 = 0.9, dy = 48.0 - 47.5 = 0.5 -> area = 0.45 pt^2 (in [0.3, 0.8])
    my $words = <<'XML';
  <word xMin="10" yMin="10" xMax="45" yMax="16.2">SmallLbl</word>
  <word xMin="10" yMin="40" xMax="60" yMax="50">LeftLbl</word>
  <word xMin="58.5" yMin="45.5" xMax="100" yMax="55.5">RightLbl</word>
XML
    my $env = fx_stub_clean_poppler($fx, width => 238.5, height => 160.0, words => $words);
    my $res = fx_run_pl($fx, $FIG_CHECK, [$pdf, '--width', '234.88', '--floor', '7.0', '--tol-warn', '2.0'], env => $env);
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});
    assert_in('WARN  [pdf-width-drift]', $res->{stdout});
    assert_in('WARN  [pdf-type-small]', $res->{stdout});
    assert_in('WARN  [pdf-text-crowded]', $res->{stdout});
    assert_in('0 error(s), 3 warning(s)', $res->{stdout});
}

sub figcheck_test_strays_rounding_percent_allow_and_no_strays {
    my $fx  = new_fx();
    my $pdf = fx_write_bytes($fx, 'nums.pdf', "%PDF-1.4 dummy\n");
    my $src = fx_write($fx, 'mates/exp/r.md', "ratio: 0.5462\nscore: 92.34\n");
    my $words = <<'XML';
  <word xMin="10" yMin="10" xMax="40" yMax="20">54.6</word>
  <word xMin="50" yMin="10" xMax="85" yMax="20">92.3%</word>
  <word xMin="95" yMin="10" xMax="110" yMax="20">15</word>
  <word xMin="10" yMin="30" xMax="45" yMax="40">61.3</word>
  <word xMin="55" yMin="30" xMax="90" yMax="40">2026</word>
XML
    my $env = fx_stub_clean_poppler($fx, words => $words);

    my $r_bad = fx_run_pl($fx, $FIG_CHECK, [$pdf, '--sources', $src], env => $env);
    assert_num_eq($r_bad->{rc}, 2, $r_bad->{stdout} . $r_bad->{stderr});
    assert_in('[stray-number]', $r_bad->{stdout});
    assert_in('61.3', $r_bad->{stdout});
    assert_in('2026', $r_bad->{stdout});
    assert_not_in('54.6', $r_bad->{stdout});
    assert_not_in('92.3', $r_bad->{stdout});

    my $r_allow = fx_run_pl($fx, $FIG_CHECK, [$pdf, '--sources', $src, '--allow-numbers', '61.3,2026'], env => $env);
    assert_num_eq($r_allow->{rc}, 0, $r_allow->{stdout} . $r_allow->{stderr});

    my $r_skip = fx_run_pl($fx, $FIG_CHECK, [$pdf, '--sources', $src, '--no-strays'], env => $env);
    assert_num_eq($r_skip->{rc}, 0, $r_skip->{stdout} . $r_skip->{stderr});
}

sub figcheck_test_degraded_missing_poppler_zero_words_and_fifo {
    my $fx  = new_fx();
    my $pdf = fx_write_bytes($fx, 'ok.pdf', "%PDF-1.4 dummy\n");

    my %no_pop = (%{ $fx->{env} }, PATH => '/nonexistent-bin-only');
    my $r_deg = fx_run_pl($fx, $FIG_CHECK, [$pdf], env => \%no_pop);
    assert_num_eq($r_deg->{rc}, 0, $r_deg->{stdout} . $r_deg->{stderr});
    assert_in('DEGRADED: pdfinfo not installed', $r_deg->{stdout});
    assert_in('DEGRADED: pdffonts not installed', $r_deg->{stdout});
    assert_in('DEGRADED: pdftotext not installed', $r_deg->{stdout});

    my $env_zero = fx_stub_clean_poppler($fx, words => '');
    my $r_zero = fx_run_pl($fx, $FIG_CHECK, [$pdf], env => $env_zero);
    assert_num_eq($r_zero->{rc}, 0, $r_zero->{stdout} . $r_zero->{stderr});
    assert_in('DEGRADED: pdftotext -bbox extracted 0 words', $r_zero->{stdout});

    my $fifo = "$fx->{paper}/f.pdf";
    mkfifo($fifo, 0600) or die "mkfifo: $!\n";
    my $r_fifo = fx_run_pl($fx, $FIG_CHECK, [$fifo]);
    assert_num_eq($r_fifo->{rc}, 1, $r_fifo->{stdout} . $r_fifo->{stderr});
}

# =====================================================================
# 8. FigRenderTests
# =====================================================================
sub figrender_test_html_sfnt_font_injection_render_yml_and_cleanup {
    my $fx = new_fx();
    # Synthesize valid SFNT fonts:
    # 1) env_fonts: TestSerif (ID 16 Preferred Family overrides ID 1 LegacyName), weight 400, normal
    fx_write_bytes($fx, 'env_fonts/TestSerif-Regular.ttf', make_minimal_sfnt_ttf(
        weight => 400, fs_selection => 0, italic_angle => 0,
        name_records => [
            { plat => 3, enc => 1, lang => 0x0409, id => 1,  text => 'LegacySerif' },
            { plat => 3, enc => 1, lang => 0x0409, id => 16, text => 'TestSerif' },
        ],
    ));
    # 2) env_fonts also has an older TestSans-BoldItalic that cli_fonts must override
    fx_write_bytes($fx, 'env_fonts/TestSans-BoldItalic.ttf', make_minimal_sfnt_ttf(
        weight => 700, fs_selection => 1, italic_angle => 0xFFF40000,
        name_records => [ { plat => 1, enc => 0, lang => 0, id => 1, text => 'TestSans' } ],
    ));
    fx_write_bytes($fx, 'cli_fonts/TestSans-BoldItalic.ttf', make_minimal_sfnt_ttf(
        weight => 700, fs_selection => 1, italic_angle => 0xFFF40000,
        name_records => [ { plat => 1, enc => 0, lang => 0, id => 1, text => 'TestSans' } ],
    ));

    fx_write($fx, '.env', "FIG_FONTS_DIR=env_fonts\n");
    my $src_html = fx_write($fx, 'manus/figs/srcs/01_arch.html',
        "<!DOCTYPE html><html><head><style>\@page{size:234.88pt 150pt;margin:0}</style></head><body>Hi</body></html>\n");
    my $dump_html = "$fx->{base}/captured_injected.html";
    my $dump_dpi  = "$fx->{base}/captured_dpi.txt";

    my $bindir = fx_make_stub_bin($fx, 'fake-chrome', <<"SH");
out_pdf=""
uri=""
for arg in "\$@"; do
  case "\$arg" in
    --print-to-pdf=*) out_pdf="\${arg#--print-to-pdf=}" ;;
    file://*) uri="\$arg" ;;
  esac
done
html_path="\${uri#file://}"
cp "\$html_path" "$dump_html"
printf '%%PDF-1.4 fake-chrome-pdf\\n' > "\$out_pdf"
SH
    fx_make_stub_bin($fx, 'pdftoppm', <<"SH");
dpi=""
prev=""
for arg in "\$\@"; do
  if [ "\$prev" = "-r" ]; then dpi="\$arg"; fi
  prev="\$arg"
done
echo "\$dpi" > "$dump_dpi"
prefix="\${\@: -1}"
printf '\\x89PNG\\r\\n\\x1a\\nfake' > "\${prefix}.png"
SH
    fx_make_stub_bin($fx, 'pdfinfo',
        "echo \"Pages:           1\"\necho \"Page size:       234.88 x 150.00 pts\"\n");

    my %env = (%{ $fx->{env} }, PATH => "$bindir:" . ($fx->{env}{PATH} // ''), CHROME => "$bindir/fake-chrome");
    my $res = fx_run_pl(
        $fx, $FIG_RENDER,
        [
            'html', 'manus/figs/srcs/01_arch.html', 'manus/figs/srcs/01_arch.pdf',
            '--fonts', 'cli_fonts', '--scale', '3',
            '--render-yml', 'manus/figs/srcs/01_arch.render.yml',
        ],
        env => \%env
    );
    assert_num_eq($res->{rc}, 0, $res->{stdout} . $res->{stderr});

    my $captured = read_text($dump_html);
    assert_in('@font-face{font-family:"TestSerif";font-weight:400;font-style:normal;', $captured);
    assert_not_in('LegacySerif', $captured);
    assert_in('@font-face{font-family:"TestSans";font-weight:700;font-style:italic;', $captured);
    assert_in('cli_fonts/TestSans-BoldItalic.ttf', $captured);
    assert_not_in('env_fonts/TestSans-BoldItalic.ttf', $captured);

    # Temp sibling HTML must be cleaned up
    my $srcs_list = list_dir_names("$fx->{paper}/manus/figs/srcs");
    assert_not_in('.01_arch.tmp', $srcs_list);
    assert_true(-f "$fx->{paper}/manus/figs/srcs/01_arch.png", '3x PNG created');
    assert_eq(do { (my $d = read_text($dump_dpi)) =~ s/\s+//g; $d }, '216');

    my $yml = read_text("$fx->{paper}/manus/figs/srcs/01_arch.render.yml");
    assert_in('source_sha256: ' . sha256_hex(read_bytes($src_html)), $yml);
    assert_in('output_sha256: ' . sha256_hex(read_bytes("$fx->{paper}/manus/figs/srcs/01_arch.pdf")), $yml);
    assert_in('renderer: chrome-headless', $yml);
    assert_in('rendered: ' . today_iso(), $yml);
    assert_in('target_width_pt: 234.88', $yml);
}

sub figrender_test_measure_1col_2col_and_template {
    my $fx = new_fx();
    fx_write($fx, 'manus/main.tex', "% comment \\begin{document} ignored\n\\documentclass[twocolumn]{article}\n\\begin{document}\nHi\n\\end{document}\n");
    fx_write($fx, 'cycls/cvpr_2027/template/cvpr.cls', "\\ProvidesClass{cvpr}\n");

    my $bindir = fx_make_stub_bin($fx, 'latexmk', <<'SH');
cat <<'EOF' > _stage_measure.log
STAGE_MEASURE: textwidth=487.82pt columnwidth=234.88pt twocolumn=1
EOF
SH
    my %env = (%{ $fx->{env} }, PATH => "$bindir:" . ($fx->{env}{PATH} // ''));
    my $r2 = fx_run_pl($fx, $FIG_RENDER, ['measure'], env => \%env);
    assert_num_eq($r2->{rc}, 0, $r2->{stdout} . $r2->{stderr});
    assert_in('textwidth_pt: 487.82', $r2->{stdout});
    assert_in('columnwidth_pt: 234.88', $r2->{stdout});
    assert_in('columns: 2', $r2->{stdout});

    fx_make_stub_bin($fx, 'latexmk', <<'SH');
cat <<'EOF' > _stage_measure.log
STAGE_MEASURE: textwidth=468.00pt columnwidth=468.00pt twocolumn=0
EOF
SH
    my $r1 = fx_run_pl($fx, $FIG_RENDER, ['measure', '--template', 'cycls/cvpr_2027/template'], env => \%env);
    assert_num_eq($r1->{rc}, 0, $r1->{stdout} . $r1->{stderr});
    assert_in('source: cycls/cvpr_2027/template', $r1->{stdout});
    assert_in('textwidth_pt: 468.00', $r1->{stdout});
    assert_in('columns: 1', $r1->{stdout});
}

sub figrender_test_table_and_onpage_non_destructive {
    my $fx = new_fx();
    fx_write($fx, 'manus/main.tex',
        "% Preamble comment mentioning \\begin{document}\n\\documentclass{article}\n\\usepackage{booktabs}\n\\begin{document}\n\\input{figs/03_arch}\n\\end{document}\n");
    my $orig_fig_tex = "\\begin{figure}[t]\n\\includegraphics[width=\\linewidth]{figs/srcs/03_arch}\n\\caption{Arch.}\\label{fig:arch}\n\\end{figure}\n";
    fx_write($fx, 'manus/figs/03_arch.tex', $orig_fig_tex);
    fx_write($fx, 'manus/tabs/04_main.tex',
        "\\begin{table}[t]\n\\caption{Results with \\textbf{bold}.}\\label{tab:main}\n\\begin{tabular}{lc}\nOurs & 54.6 \\\\\n\\end{tabular}\n\\end{table}\n");
    fx_write_bytes($fx, 'cand.pdf', "%PDF-1.4 cand\n");

    my $dump_pic = "$fx->{base}/captured_picture.tex";
    my $bindir = fx_make_stub_bin($fx, 'latexmk', <<"SH");
tex="\${\@: -1}"
if [ "\$tex" = "picture.tex" ]; then
  cp picture.tex "$dump_pic"
  printf '%%PDF-1.4 table-pdf\\n' > picture.pdf
else
  printf '%%PDF-1.4 main-pdf\\n' > main.pdf
  printf '\\\\newlabel{fig:arch}{{2}{4}{Arch.}{figure.2}{}}\\n' > main.aux
  cat <<'LOGEOF' > main.log
LaTeX Warning: Citation \`missing_key' on page 2 undefined
LOGEOF
fi
SH
    fx_make_stub_bin($fx, 'pdftoppm', <<'SH');
prefix="${@: -1}"
printf '\x89PNG\r\n\x1a\nfake' > "${prefix}.png"
SH
    fx_make_stub_bin($fx, 'pdfinfo',
        "echo \"Pages:           5\"\necho \"Page size:       234.88 x 80.00 pts\"\n");
    fx_make_stub_bin($fx, 'pdftotext', <<'SH');
printf 'page one\fpage two\fpage three\fpage four\ffinal body sentence ends here'
SH

    my %env = (%{ $fx->{env} }, PATH => "$bindir:" . ($fx->{env}{PATH} // ''));

    my $rt = fx_run_pl($fx, $FIG_RENDER, ['table', 'manus/tabs/04_main.tex', 'wkdrs/tab.pdf', '--width', '234.88'], env => \%env);
    assert_num_eq($rt->{rc}, 0, $rt->{stdout} . $rt->{stderr});
    my $pic_tex = read_text($dump_pic);
    assert_in('\hsize=234.88pt', $pic_tex);
    assert_in('\begin{tabular}{lc}', $pic_tex);
    assert_not_in('\begin{table}', $pic_tex);
    assert_not_in('\caption{', $pic_tex);
    assert_true(-f "$fx->{paper}/wkdrs/tab.pdf", 'table PDF created');
    assert_true(-f "$fx->{paper}/wkdrs/tab.png", 'table PNG created');

    my $ro = fx_run_pl(
        $fx, $FIG_RENDER,
        ['onpage', 'cand.pdf', 'wkdrs/onpage.png', '--label', 'fig:arch', '--end', 'final body sentence ends here'],
        env => \%env
    );
    assert_num_eq($ro->{rc}, 0, $ro->{stdout} . $ro->{stderr});
    assert_in('5 pages, 1 undefined, figure 2 on page 4', $ro->{stdout});
    assert_in('body_end_page: 5', $ro->{stdout});
    assert_true(-f "$fx->{paper}/wkdrs/onpage.png", 'onpage PNG created');
    assert_eq(read_text("$fx->{paper}/manus/figs/03_arch.tex"), $orig_fig_tex, 'manuscript untouched');
}

sub figrender_test_grid_pages_montage_fallback_and_missing_chrome {
    my $fx = new_fx();
    fx_write_bytes($fx, 'a.png', make_minimal_png(400, 200));
    fx_write_bytes($fx, 'b.png', make_minimal_png(400, 300));
    fx_write_bytes($fx, 'doc.pdf', "%PDF-1.4 doc\n");

    my $dump_grid = "$fx->{base}/captured_grid.html";
    my $bindir = fx_make_stub_bin($fx, 'fake-chrome', <<"SH");
out_pdf=""
uri=""
for arg in "\$@"; do
  case "\$arg" in
    --print-to-pdf=*) out_pdf="\${arg#--print-to-pdf=}" ;;
    file://*) uri="\$arg" ;;
  esac
done
cp "\${uri#file://}" "$dump_grid"
printf '%%PDF-1.4 grid-pdf\\n' > "\$out_pdf"
SH
    fx_make_stub_bin($fx, 'pdftoppm', <<'SH');
prefix="${@: -1}"
printf '\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x01\x90\x00\x00\x00\xc8\x08\x02\x00\x00\x00\x00\x00\x00\x00' > "${prefix}.png"
SH
    fx_make_stub_bin($fx, 'pdfinfo', "echo \"Pages:           4\"\n");

    my %env = (%{ $fx->{env} }, PATH => "$bindir:" . ($fx->{env}{PATH} // ''), CHROME => "$bindir/fake-chrome");
    my $rg = fx_run_pl($fx, $FIG_RENDER, ['grid', 'sheet.png', 'CandA=a.png', 'CandB=b.png', '--per-row', '2', '--width', '800'], env => \%env);
    assert_num_eq($rg->{rc}, 0, $rg->{stdout} . $rg->{stderr});
    assert_true(-f "$fx->{paper}/sheet.png", 'grid sheet.png created');
    my $grid_html = read_text($dump_grid);
    assert_in('@page { size:', $grid_html);
    assert_in('CandA', $grid_html);
    assert_in('CandB', $grid_html);

    my $rp = fx_run_pl($fx, $FIG_RENDER, ['pages', 'doc.pdf', 'pages.png', '--range', '1-2', '--per-row', '2'], env => \%env);
    assert_num_eq($rp->{rc}, 0, $rp->{stdout} . $rp->{stderr});
    assert_true(-f "$fx->{paper}/pages.png", 'pages.png created');
    my $pages_html = read_text($dump_grid);
    assert_in('page 1', $pages_html);
    assert_in('page 2', $pages_html);

    # Montage fallback when Chrome is absent
    fx_make_stub_bin($fx, 'montage', <<'SH');
out="${@: -1}"
printf '\x89PNG\r\n\x1a\nmontage' > "$out"
SH
    my %env_montage = (%{ $fx->{env} }, PATH => "$bindir:" . ($fx->{env}{PATH} // ''), CHROME => '/nonexistent/chrome');
    my $rm = fx_run_pl($fx, $FIG_RENDER, ['grid', 'montage_out.png', 'A=a.png', 'B=b.png'], env => \%env_montage);
    assert_num_eq($rm->{rc}, 0, $rm->{stdout} . $rm->{stderr});
    assert_in('grid (montage)', $rm->{stdout});
    assert_true(-f "$fx->{paper}/montage_out.png", 'montage fallback output created');

    # Graceful failure when Chrome is missing for html
    fx_write($fx, 'simple.html', "<html><body>Hi</body></html>\n");
    my %env_no_chrome = (%{ $fx->{env} }, PATH => '/nonexistent-bin-only', CHROME => '/nonexistent/chrome');
    my $rf = fx_run_pl($fx, $FIG_RENDER, ['html', 'simple.html', 'simple.pdf'], env => \%env_no_chrome);
    assert_num_eq($rf->{rc}, 1, $rf->{stdout} . $rf->{stderr});
    assert_in('CHROME', $rf->{stderr});
}

# =====================================================================
# 9. AuditFigsHtmlAndPdfTests
# =====================================================================
sub seed_html_fig_repo {
    my ($fx, %opts) = @_;
    my $ev     = fx_write($fx, 'mates/exp/results.md', "# Results\nmIoU: 54.6\n");
    my $ev_sha = sha256_hex(read_bytes($ev));
    fx_write($fx, 'mates/MANIFEST.md', "# Manifest\n\n## exp/results.md\n- sha256: $ev_sha\n");

    my $html_body = $opts{conceptual}
        ? "<html><head></head><body>Conceptual Diagram 2026 128.5</body></html>\n"
        : "<!-- src: mates/exp/results.md#arch sha256: $ev_sha -->\n<html><head></head><body>54.6</body></html>\n";
    my $html_f = fx_write($fx, 'manus/figs/srcs/03_arch.html', $html_body);
    my $pdf_f  = fx_write_bytes($fx, 'manus/figs/srcs/03_arch.pdf', "%PDF-1.4 html-fig\n");
    fx_write($fx, 'manus/figs/srcs/03_arch.render.yml',
        "source_sha256: " . sha256_hex(read_bytes($html_f)) . "\n"
      . "output_sha256: " . sha256_hex(read_bytes($pdf_f)) . "\n"
      . "renderer: chrome-headless\nrendered: 2026-08-01\n");
    if ($opts{with_sources_md}) {
        fx_write($fx, 'manus/figs/srcs/03_arch.sources.md', "- Panel A: % src: mates/exp/results.md#p1 sha256: $ev_sha\n");
    }
    fx_write($fx, 'manus/figs/03_arch.tex',
        "\\begin{figure}[t]\n\\includegraphics{figs/srcs/03_arch}\n\\caption{Arch.}\\label{fig:arch}\n\\end{figure}\n");
    fx_write($fx, 'notes/outline.md', <<'MD');
---
finalized: 2026-08-01
---
## Sections
| # | File | Title | Budget (pages) | Claims | Status |
|---|---|---|---|---|---|
| 03 | 03_method.tex | Method | 2 | C1 | drafted |

## Figures
| ID | File | Purpose | Section | Source | Status |
|---|---|---|---|---|---|
| F1 | manus/figs/03_arch.tex | Arch | 03_method | manus/figs/srcs/03_arch.html | final |
MD
    fx_write($fx, 'manus/main.tex', "\\input{secs/03_method}\n");
    fx_write($fx, 'manus/secs/03_method.tex', "\\input{figs/03_arch}\n");
    return $ev_sha;
}

sub audit_html_test_clean_hash_drift_and_missing_render_yml {
    my $fx = new_fx();
    seed_html_fig_repo($fx, with_sources_md => 1);
    my $env = fx_stub_clean_poppler($fx);

    my $r_ok = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($r_ok->{rc}, 0, $r_ok->{stdout} . $r_ok->{stderr});
    assert_in('0 finding(s)', $r_ok->{stdout});

    # \paperlogo graphic under manus/figs/srcs/ without an outline row or editable source
    # is exempt from orphan/unplanned findings, while an unreferenced graphic is still flagged.
    fx_write($fx, 'manus/main.tex', "\\paperlogo[0.40cm]{00_lab-logo}\n\\input{secs/03_method}\n");
    fx_write_bytes($fx, 'manus/figs/srcs/00_lab-logo.pdf', "%PDF-1.4 logo\n");
    my $r_logo = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($r_logo->{rc}, 0, $r_logo->{stdout} . $r_logo->{stderr});
    assert_in('0 finding(s)', $r_logo->{stdout});

    fx_write_bytes($fx, 'manus/figs/srcs/00_stray.pdf', "%PDF-1.4 stray\n");
    my $r_stray = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($r_stray->{rc}, 2, $r_stray->{stdout} . $r_stray->{stderr});
    assert_in('[orphan-graphic] manus/figs/srcs/00_stray.pdf', $r_stray->{stdout});
    assert_in('[unplanned-graphic] manus/figs/srcs/00_stray.pdf', $r_stray->{stdout});
    unlink "$fx->{paper}/manus/figs/srcs/00_stray.pdf";

    # Mutate HTML -> hash mismatch against .render.yml
    fx_write($fx, 'manus/figs/srcs/03_arch.html', "<html><body>edited</body></html>\n");
    my $r_drift = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($r_drift->{rc}, 2, $r_drift->{stdout} . $r_drift->{stderr});
    assert_in('[render-source-hash-mismatch]', $r_drift->{stdout});

    # Remove .render.yml on final HTML -> missing-render-yml
    unlink "$fx->{paper}/manus/figs/srcs/03_arch.render.yml";
    my $r_noyml = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($r_noyml->{rc}, 2, $r_noyml->{stdout} . $r_noyml->{stderr});
    assert_in('[missing-render-yml]', $r_noyml->{stdout});
}

sub audit_html_test_pdf_check_propagation_no_pdf_check_and_style_visual {
    my $fx = new_fx();
    seed_html_fig_repo($fx);

    # Unembedded font + stray number 88.8 must fail audit_figs.pl (exit 2)
    my $env_bad = fx_stub_clean_poppler(
        $fx,
        fonts => "Helvetica Type 1 Standard no no no 5 0\n",
        words => qq{  <word xMin="10" yMin="20" xMax="50" yMax="30">88.8</word>\n},
    );
    my $r_bad = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env_bad);
    assert_num_eq($r_bad->{rc}, 2, $r_bad->{stdout} . $r_bad->{stderr});
    assert_in('[pdf-font-unembedded]', $r_bad->{stdout});
    assert_in('[stray-number]', $r_bad->{stdout});

    # --no-pdf-check bypasses fig_check.pl cleanly
    my $r_skip = fx_run_pl($fx, $AUDIT_FIGS, ['--no-pdf-check'], env => $env_bad);
    assert_num_eq($r_skip->{rc}, 0, $r_skip->{stdout} . $r_skip->{stderr});

    # notes/style.md ## Visual sets floor=9pt and width=234.88pt for F1 (1col)
    fx_write($fx, 'notes/style.md', <<'MD');
---
updated: 2026-08-01
---
## Visual

### Visual dials
| Dial | Setting | Notes |
|---|---|---|
| min figure type | 9pt | strict venue floor |
| target slot widths | 1col=234.88pt, 2col=487.82pt | measured |

### Display plan
| ID | Conclusion | Primary form | Backup form | Span / Width | Tier |
|---|---|---|---|---|---|
| F1 | Arch | diagram | — | 1col | main |
MD
    # Word height 7.0pt passes default 7pt floor, but fails 9pt floor (< 9.0 - 1.5 = 7.5pt)
    my $env_vis = fx_stub_clean_poppler(
        $fx,
        width => 234.88,
        words => qq{  <word xMin="10" yMin="20" xMax="50" yMax="27.0">54.6</word>\n},
    );
    my $r_vis = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env_vis);
    assert_num_eq($r_vis->{rc}, 2, $r_vis->{stdout} . $r_vis->{stderr});
    assert_in('[pdf-type-tiny]', $r_vis->{stdout});
}

sub audit_html_test_conceptual_diagram_skips_strays_but_catches_type3 {
    my $fx = new_fx();
    seed_html_fig_repo($fx, conceptual => 1);
    my $words = qq{  <word xMin="10" yMin="20" xMax="55" yMax="30">2026</word>\n  <word xMin="65" yMin="20" xMax="105" yMax="30">128.5</word>\n};

    my $env_ok = fx_stub_clean_poppler($fx, words => $words);
    my $r_ok = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env_ok);
    assert_num_eq($r_ok->{rc}, 0, $r_ok->{stdout} . $r_ok->{stderr});
    assert_not_in('[stray-number]', $r_ok->{stdout});

    my $env_t3 = fx_stub_clean_poppler($fx, fonts => "[none] Type 3 Custom yes no no 9 0\n", words => $words);
    my $r_t3 = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env_t3);
    assert_num_eq($r_t3->{rc}, 2, $r_t3->{stdout} . $r_t3->{stderr});
    assert_in('[pdf-font-type3]', $r_t3->{stdout});
    assert_not_in('[stray-number]', $r_t3->{stdout});
}

sub audit_html_test_pptx_companion_state_machine {
    my $fx     = new_fx();
    my $ev_sha = seed_html_fig_repo($fx);
    my $env    = fx_stub_clean_poppler($fx);

    my $html_path = "$fx->{paper}/manus/figs/srcs/03_arch.html";
    my $pdf_path  = "$fx->{paper}/manus/figs/srcs/03_arch.pdf";
    my $yml_path  = "$fx->{paper}/manus/figs/srcs/03_arch.render.yml";
    my $pptx_orig = "PK\x03\x04companion-pptx-v1";
    my $pptx_path = fx_write_bytes($fx, 'manus/figs/srcs/03_arch.pptx', $pptx_orig);

    my $html_sha_v1 = sha256_hex(read_bytes($html_path));
    my $pptx_sha_v1 = sha256_hex(read_bytes($pptx_path));
    my $pdf_sha_v1  = sha256_hex(read_bytes($pdf_path));

    # 1. Companion .pptx with matching pptx_sha256 & pptx_source_sha256 -> exit 0, NO [leftover-pptx]
    fx_write($fx, 'manus/figs/srcs/03_arch.render.yml',
        "source_sha256: $html_sha_v1\n"
      . "output_sha256: $pdf_sha_v1\n"
      . "renderer: chrome-headless\n"
      . "rendered: 2026-08-01\n"
      . "pptx_source_sha256: $html_sha_v1\n"
      . "pptx_sha256: $pptx_sha_v1\n"
      . "pptx_renderer: stage-ooxml-chrome\n"
      . "pptx_exported: 2026-08-01\n");
    my $r_clean = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($r_clean->{rc}, 0, $r_clean->{stdout} . $r_clean->{stderr});
    assert_in('0 finding(s)', $r_clean->{stdout});
    assert_not_in('[leftover-pptx]', $r_clean->{stdout});

    # 2. Mutated companion .pptx -> exit 2 with [pptx-edited-pending-adopt]
    fx_write_bytes($fx, 'manus/figs/srcs/03_arch.pptx', "PK\x03\x04companion-pptx-edited-by-user");
    my $r_edited = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($r_edited->{rc}, 2, $r_edited->{stdout} . $r_edited->{stderr});
    assert_in('[pptx-edited-pending-adopt]', $r_edited->{stdout});
    assert_not_in('[leftover-pptx]', $r_edited->{stdout});

    # 3. Restore .pptx, mutate .html, re-render via fig_render.pl html --render-yml
    #    Verify fig_render.pl preserves pptx_* keys and audit_figs.pl reports [pptx-export-stale]
    fx_write_bytes($fx, 'manus/figs/srcs/03_arch.pptx', $pptx_orig);
    my $html_v2 = fx_write($fx, 'manus/figs/srcs/03_arch.html',
        "<!-- src: mates/exp/results.md#arch sha256: $ev_sha -->\n<html><head></head><body>54.6 updated</body></html>\n");
    my $bindir = fx_make_stub_bin($fx, 'fake-chrome', <<'SH');
out_pdf=""
for arg in "$@"; do
  case "$arg" in
    --print-to-pdf=*) out_pdf="${arg#--print-to-pdf=}" ;;
  esac
done
printf '%%PDF-1.4 html-fig-v2\n' > "$out_pdf"
SH
    my %env_chrome = (%$env, CHROME => "$bindir/fake-chrome");
    my $r_ren = fx_run_pl(
        $fx, $FIG_RENDER,
        ['html', 'manus/figs/srcs/03_arch.html', 'manus/figs/srcs/03_arch.pdf', '--no-png', '--render-yml', 'manus/figs/srcs/03_arch.render.yml'],
        env => \%env_chrome
    );
    assert_num_eq($r_ren->{rc}, 0, $r_ren->{stdout} . $r_ren->{stderr});

    my $yml_after = read_text($yml_path);
    assert_in('source_sha256: ' . sha256_hex(read_bytes($html_v2)), $yml_after);
    assert_in("pptx_source_sha256: $html_sha_v1", $yml_after);
    assert_in("pptx_sha256: $pptx_sha_v1", $yml_after);
    assert_in('pptx_renderer: stage-ooxml-chrome', $yml_after);
    assert_in('pptx_exported: 2026-08-01', $yml_after);

    my $r_stale = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($r_stale->{rc}, 2, $r_stale->{stdout} . $r_stale->{stderr});
    assert_in('[pptx-export-stale]', $r_stale->{stdout});
    assert_not_in('[leftover-pptx]', $r_stale->{stdout});
    assert_not_in('[render-source-hash-mismatch]', $r_stale->{stdout});

    # 4. Untracked .pptx (no pptx_sha256 in .render.yml) -> still exit 2 with [leftover-pptx]
    fx_write($fx, 'manus/figs/srcs/03_arch.render.yml',
        "source_sha256: " . sha256_hex(read_bytes($html_v2)) . "\n"
      . "output_sha256: " . sha256_hex(read_bytes($pdf_path)) . "\n"
      . "renderer: chrome-headless\n"
      . "rendered: 2026-08-02\n");
    my $r_untracked = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($r_untracked->{rc}, 2, $r_untracked->{stdout} . $r_untracked->{stderr});
    assert_in('[leftover-pptx]', $r_untracked->{stdout});
}

sub audit_html_test_pptx_takeover_retained_superseded_html {
    my $fx     = new_fx();
    my $ev_sha = seed_html_fig_repo($fx, with_sources_md => 1);
    my $env    = fx_stub_clean_poppler($fx);

    # Retained old .html intentionally carries a stale/mismatched sha256: anchor
    my $stale_sha = '0' x 64;
    my $old_html  = fx_write($fx, 'manus/figs/srcs/03_arch.html',
        "<!-- src: mates/exp/results.md#arch sha256: $stale_sha -->\n<html><body>archived html</body></html>\n");
    my $pptx_f = fx_write_bytes($fx, 'manus/figs/srcs/03_arch.pptx', "PK\x03\x04adopted-pptx");
    my $pdf_f  = fx_write_bytes($fx, 'manus/figs/srcs/03_arch.pdf', "%PDF-1.4 adopted-pdf\n");

    fx_write($fx, 'manus/figs/srcs/03_arch.render.yml',
        "source_sha256: " . sha256_hex(read_bytes($pptx_f)) . "\n"
      . "output_sha256: " . sha256_hex(read_bytes($pdf_f)) . "\n"
      . "renderer: soffice-headless\n"
      . "rendered: 2026-08-02\n"
      . "superseded_source: manus/figs/srcs/03_arch.html\n"
      . "superseded_source_sha256: " . sha256_hex(read_bytes($old_html)) . "\n");

    fx_write($fx, 'notes/outline.md', <<'MD');
---
finalized: 2026-08-01
---
## Sections
| # | File | Title | Budget (pages) | Claims | Status |
|---|---|---|---|---|---|
| 03 | 03_method.tex | Method | 2 | C1 | drafted |

## Figures
| ID | File | Purpose | Section | Source | Status |
|---|---|---|---|---|---|
| F1 | manus/figs/03_arch.tex | Arch | 03_method | manus/figs/srcs/03_arch.pptx | final |
MD

    # Taken-over .pptx with retained old .html (even with stale sha256:) -> exit 0, no false [evidence-sha-mismatch]
    my $r_ok = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($r_ok->{rc}, 0, $r_ok->{stdout} . $r_ok->{stderr});
    assert_in('0 finding(s)', $r_ok->{stdout});
    assert_not_in('[evidence-sha-mismatch]', $r_ok->{stdout});
    assert_not_in('[leftover-pptx]', $r_ok->{stdout});

    # Mutating archived .html still exits 0 with a non-blocking superseded-reference note
    fx_write($fx, 'manus/figs/srcs/03_arch.html',
        "<!-- src: mates/exp/results.md#arch sha256: $stale_sha -->\n<html><body>archived html modified</body></html>\n");
    my $r_mod = fx_run_pl($fx, $AUDIT_FIGS, [], env => $env);
    assert_num_eq($r_mod->{rc}, 0, $r_mod->{stdout} . $r_mod->{stderr});
    assert_in('0 finding(s)', $r_mod->{stdout});
    assert_regex($r_mod->{stdout}, qr/superseded\s+reference.*manus\/figs\/srcs\/03_arch\.html/i,
        'non-blocking superseded-reference note expected');
}

# =====================================================================
# 9b. FigPptxTests
# =====================================================================
sub figpptx_test_scene_json_ooxml_structure_and_emu_fidelity {
    my $fx     = new_fx();
    my $ev_sha = 'a' x 64;

    my $src_html = fx_write($fx, 'manus/figs/srcs/01_scene.html',
        "<!-- src: mates/exp/results.md#arch sha256: $ev_sha -->\n"
      . "<!DOCTYPE html><html><body>Scene</body></html>\n");

    # Pre-populated .render.yml with existing PDF metadata
    my $orig_pdf_src_sha = '1' x 64;
    my $orig_pdf_out_sha = '2' x 64;
    fx_write($fx, 'manus/figs/srcs/01_scene.render.yml',
        "source_sha256: $orig_pdf_src_sha\n"
      . "output_sha256: $orig_pdf_out_sha\n"
      . "renderer: chrome-headless\n"
      . "rendered: 2026-08-01\n"
      . "target_width_pt: 240.00\n");

    my $img_b64 = encode_base64(make_minimal_png(120, 60), '');
    my $fb_b64  = encode_base64(make_minimal_png(80, 40), '');

    my $scene = {
        width_pt   => 240,
        height_pt  => 160,
        background => '#ffffff',
        fonts      => ['Roboto Serif', 'Lexend'],
        elements   => [
            {
                type       => 'fallback',
                x          => 6,
                y          => 6,
                w          => 80,
                h          => 40,
                reason     => 'filter:blur',
                desc       => 'glow-backdrop',
                png_base64 => $fb_b64,
            },
            {
                type           => 'rect',
                x              => 10,
                y              => 10,
                w              => 90,
                h              => 42,
                rx             => 0,
                ry             => 0,
                fill           => '#eef4f6',
                fill_opacity   => 1,
                stroke         => '#1f5561',
                stroke_width   => 1.2,
                stroke_opacity => 1,
                dash           => [],
                rotation       => 0,
            },
            {
                type           => 'line',
                x1             => 100,
                y1             => 31,
                x2             => 145,
                y2             => 31,
                stroke         => '#1f5561',
                stroke_width   => 1.5,
                stroke_opacity => 1,
                dash           => [4, 2],
                head_end       => undef,
                tail_end       => { type => 'stealth', w => 'med', len => 'med' },
            },
            {
                type           => 'path',
                d              => 'M 150 15 C 168 5 186 25 204 15 M 150 38 C 168 28 186 48 204 38',
                fill           => 'none',
                fill_opacity   => 0,
                stroke         => '#c0392b',
                stroke_width   => 1.1,
                stroke_opacity => 1,
                dash           => [],
                head_end       => undef,
                tail_end       => undef,
            },
            {
                type    => 'image',
                x       => 150,
                y       => 56,
                w       => 60,
                h       => 30,
                src     => "data:image/png;base64,$img_b64",
                opacity => 1,
            },
            {
                type     => 'group',
                x        => 10,
                y        => 62,
                w        => 130,
                h        => 88,
                children => [
                    {
                        type           => 'rect',
                        x              => 10,
                        y              => 62,
                        w              => 120,
                        h              => 44,
                        rx             => 8,
                        ry             => 8,
                        fill           => '#f9fafb',
                        fill_opacity   => 1,
                        stroke         => '#334155',
                        stroke_width   => 1.0,
                        stroke_opacity => 1,
                        dash           => [],
                        rotation       => 0,
                    },
                    {
                        type           => 'ellipse',
                        x              => 14,
                        y              => 112,
                        w              => 36,
                        h              => 24,
                        fill           => '#dbeafe',
                        fill_opacity   => 1,
                        stroke         => '#1d4ed8',
                        stroke_width   => 1.0,
                        stroke_opacity => 1,
                        dash           => [],
                        rotation       => 0,
                    },
                    {
                        type     => 'text',
                        x        => 16,
                        y        => 68,
                        w        => 108,
                        h        => 28,
                        align    => 'left',
                        valign   => 'middle',
                        rotation => 0,
                        runs     => [
                            {
                                text              => 'Venue class ',
                                font              => 'Roboto Serif',
                                size_pt           => 10,
                                bold              => JSON::PP::true,
                                italic            => JSON::PP::false,
                                color             => '#1f5561',
                                opacity           => 1,
                                letter_spacing_pt => 0,
                            },
                            {
                                text              => '+ .bst',
                                font              => 'Lexend',
                                size_pt           => 9,
                                bold              => JSON::PP::false,
                                italic            => JSON::PP::true,
                                color             => '#475569',
                                opacity           => 1,
                                letter_spacing_pt => 0.2,
                            },
                        ],
                    },
                ],
            },
        ],
    };
    my $scene_path = fx_write($fx, 'wkdrs/scene.json', encode_json($scene));

    # 1. Paper 1:1 (grouped) + lossless --render-yml merge
    my $out_paper = "$fx->{paper}/manus/figs/srcs/01_scene.pptx";
    my $r_paper = fx_run_pl(
        $fx, $FIG_PPTX,
        [
            'export', 'manus/figs/srcs/01_scene.html', 'manus/figs/srcs/01_scene.pptx',
            '--from-scene-json', $scene_path,
            '--render-yml', 'manus/figs/srcs/01_scene.render.yml',
        ]
    );
    assert_num_eq($r_paper->{rc}, 0, $r_paper->{stdout} . $r_paper->{stderr});
    assert_true(-f $out_paper, 'paper pptx created');

    my $z_paper = read_zip_entries($out_paper);
    for my $req (
        '[Content_Types].xml',
        'docProps/core.xml',
        'ppt/presentation.xml',
        'ppt/slides/slide1.xml',
        'ppt/notesSlides/notesSlide1.xml',
    ) {
        assert_true(exists $z_paper->{$req}, "missing ZIP entry $req");
    }
    for my $name (sort keys %$z_paper) {
        if ($name =~ /\.(?:xml|rels)\z/i) {
            assert_valid_xml($z_paper->{$name}, "paper:$name");
        }
    }

    my $core_xml  = decode('UTF-8', $z_paper->{'docProps/core.xml'}, FB_CROAK);
    my $pres_xml  = decode('UTF-8', $z_paper->{'ppt/presentation.xml'}, FB_CROAK);
    my $slide_xml = decode('UTF-8', $z_paper->{'ppt/slides/slide1.xml'}, FB_CROAK);
    my $notes_xml = decode('UTF-8', $z_paper->{'ppt/notesSlides/notesSlide1.xml'}, FB_CROAK);

    # Anonymous metadata hygiene
    assert_true($core_xml !~ m{<dc:creator\b[^>]*>[^<\s]+</dc:creator>}i, 'dc:creator must be empty');
    assert_true($core_xml !~ m{<cp:lastModifiedBy\b[^>]*>[^<\s]+</cp:lastModifiedBy>}i, 'cp:lastModifiedBy must be empty');

    # Exact EMU for 240pt x 160pt (1 pt = 12700 EMU -> 3048000 x 2032000)
    assert_regex($pres_xml,
        qr/<p:sldSz\b[^>]*(?:\bcx="3048000"[^>]*\bcy="2032000"|\bcy="2032000"[^>]*\bcx="3048000")/,
        'paper slide size EMU mismatch');

    # Slide primitives
    assert_regex($slide_xml, qr/<p:grpSp(?:\s|>)/, 'expected <p:grpSp> in grouped mode');
    assert_in('prst="rect"', $slide_xml);
    assert_in('prst="roundRect"', $slide_xml);
    assert_in('prst="ellipse"', $slide_xml);
    assert_regex($slide_xml, qr/<p:cxnSp(?:\s|>)/, 'expected <p:cxnSp> connector');
    assert_regex($slide_xml, qr/<a:tailEnd\b[^>]*type="stealth"/, 'expected stealth <a:tailEnd>');
    assert_regex($slide_xml, qr/<a:(?:prstDash|custDash)\b/, 'expected dashed stroke');
    assert_in('<a:custGeom>', $slide_xml);
    assert_in('<a:cubicBezTo>', $slide_xml);
    my $move_cnt = () = $slide_xml =~ /<a:moveTo\b/g;
    assert_true($move_cnt >= 2, "expected >=2 subpaths (<a:moveTo>), got $move_cnt");
    assert_in('txBox="1"', $slide_xml);
    assert_in('Venue class', $slide_xml);
    assert_in('+ .bst', $slide_xml);
    my $run_cnt = () = $slide_xml =~ /<a:r(?:\s|>)/g;
    assert_true($run_cnt >= 2, "expected >=2 rich <a:r> runs, got $run_cnt");
    my $pic_cnt = () = $slide_xml =~ /<p:pic(?:\s|>)/g;
    assert_true($pic_cnt >= 2, "expected >=2 <p:pic> nodes (image + fallback), got $pic_cnt");

    # Embedded PNG media
    my @media_pngs = sort grep { m{\Appt/media/image\d+\.png\z} } keys %$z_paper;
    assert_true(scalar(@media_pngs) >= 2, 'expected >=2 ppt/media/image*.png entries');
    for my $mp (@media_pngs) {
        assert_eq(substr($z_paper->{$mp}, 0, 8), "\x89PNG\r\n\x1a\n", "$mp must have PNG signature");
    }

    # Speaker notes carry [Sources] + mates/ anchor
    assert_in('[Sources]', $notes_xml);
    assert_in('mates/exp/results.md#arch', $notes_xml);

    # .render.yml preserved all existing PDF keys AND appended pptx_* keys
    my $yml = read_text("$fx->{paper}/manus/figs/srcs/01_scene.render.yml");
    assert_in("source_sha256: $orig_pdf_src_sha", $yml);
    assert_in("output_sha256: $orig_pdf_out_sha", $yml);
    assert_in('renderer: chrome-headless', $yml);
    assert_in('rendered: 2026-08-01', $yml);
    assert_in('target_width_pt: 240.00', $yml);
    assert_in('pptx_source_sha256: ' . sha256_hex(read_bytes($src_html)), $yml);
    assert_in('pptx_sha256: ' . sha256_hex(read_bytes($out_paper)), $yml);
    assert_in('pptx_renderer: stage-ooxml-chrome', $yml);
    assert_in('pptx_exported: ' . today_iso(), $yml);

    # 2. --flat removes <p:grpSp> while keeping flattened child shapes
    my $out_flat = "$fx->{paper}/wkdrs/01_scene_flat.pptx";
    my $r_flat = fx_run_pl(
        $fx, $FIG_PPTX,
        ['export', 'manus/figs/srcs/01_scene.html', 'wkdrs/01_scene_flat.pptx', '--from-scene-json', $scene_path, '--flat']
    );
    assert_num_eq($r_flat->{rc}, 0, $r_flat->{stdout} . $r_flat->{stderr});
    my $z_flat     = read_zip_entries($out_flat);
    my $flat_slide = decode('UTF-8', $z_flat->{'ppt/slides/slide1.xml'}, FB_CROAK);
    assert_valid_xml($flat_slide, 'flat:slide1.xml');
    assert_true($flat_slide !~ /<p:grpSp(?:\s|>)/, '--flat must not emit <p:grpSp>');
    assert_in('prst="roundRect"', $flat_slide);
    assert_in('prst="ellipse"', $flat_slide);
    assert_in('Venue class', $flat_slide);

    # 3. --slide-size 16x9 produces exact 12192000 x 6858000 EMU
    my $out_16x9 = "$fx->{paper}/wkdrs/figs_pptx/01_scene_16x9.pptx";
    my $r_16x9 = fx_run_pl(
        $fx, $FIG_PPTX,
        ['export', 'manus/figs/srcs/01_scene.html', 'wkdrs/figs_pptx/01_scene_16x9.pptx', '--from-scene-json', $scene_path, '--slide-size', '16x9']
    );
    assert_num_eq($r_16x9->{rc}, 0, $r_16x9->{stdout} . $r_16x9->{stderr});
    my $z_16x9    = read_zip_entries($out_16x9);
    my $pres_16x9 = decode('UTF-8', $z_16x9->{'ppt/presentation.xml'}, FB_CROAK);
    assert_valid_xml($pres_16x9, '16x9:presentation.xml');
    assert_regex($pres_16x9,
        qr/<p:sldSz\b[^>]*(?:\bcx="12192000"[^>]*\bcy="6858000"|\bcy="6858000"[^>]*\bcx="12192000")/,
        '16x9 slide size EMU mismatch');

    # 4. --slide-size 16x9 with --render-yml under manus/figs/srcs/ must fail cleanly
    my $r_forbid = fx_run_pl(
        $fx, $FIG_PPTX,
        [
            'export', 'manus/figs/srcs/01_scene.html', 'wkdrs/figs_pptx/01_scene_bad.pptx',
            '--from-scene-json', $scene_path,
            '--slide-size', '16x9',
            '--render-yml', 'manus/figs/srcs/01_scene.render.yml',
        ]
    );
    assert_true($r_forbid->{rc} != 0, '16x9 + manus/figs/srcs/*.render.yml must fail');
}

sub figpptx_test_stub_chrome_html_svg_fallback_and_missing_chrome {
    my $fx     = new_fx();
    my $ev_sha = 'b' x 64;

    # SFNT font for @font-face injection verification
    fx_write_bytes($fx, 'cli_fonts/TestSans-Regular.ttf', make_minimal_sfnt_ttf(
        weight => 400, fs_selection => 0, italic_angle => 0,
        name_records => [ { plat => 3, enc => 1, lang => 0x0409, id => 1, text => 'TestSans' } ],
    ));

    my $html_src = fx_write($fx, 'manus/figs/srcs/02_diag.html',
        "<!-- src: mates/exp/results.md#diag sha256: $ev_sha -->\n"
      . "<!DOCTYPE html><html><head><style>\@page{size:234.88pt 150pt;margin:0}</style></head><body>Diag</body></html>\n");
    fx_write($fx, 'wkdrs/builds/figs/04_plot.svg',
        qq{<svg xmlns="http://www.w3.org/2000/svg" width="234.88pt" height="140pt" viewBox="0 0 234.88 140"><rect width="234.88" height="140" fill="#ffffff"/></svg>\n});
    my $py_src = fx_write($fx, 'manus/figs/srcs/04_plot.py',
        "# src: mates/exp/results.md#plot sha256: $ev_sha\nprint('plot')\n");

    # Scene JSON returned by stub Chrome --dump-dom (fallback without png_base64 triggers --screenshot)
    my $stub_scene = {
        width_pt   => 234.88,
        height_pt  => 150,
        background => '#ffffff',
        fonts      => ['TestSans'],
        elements   => [
            {
                type   => 'fallback',
                x      => 12,
                y      => 12,
                w      => 90,
                h      => 40,
                reason => 'css-filter',
                desc   => 'soft-shadow-box',
                html   => '<div style="width:90pt;height:40pt;filter:blur(4px)"></div>',
            },
            {
                type   => 'text',
                x      => 16,
                y      => 20,
                w      => 80,
                h      => 16,
                align  => 'left',
                valign => 'top',
                runs   => [
                    {
                        text    => 'Live Label',
                        font    => 'TestSans',
                        size_pt => 9,
                        bold    => JSON::PP::false,
                        italic  => JSON::PP::false,
                        color   => '#111111',
                        opacity => 1,
                    },
                ],
            },
        ],
    };
    my $scene_json_file = write_text("$fx->{base}/stub_scene.json", encode_json($stub_scene));
    my $stub_png_file   = write_bytes("$fx->{base}/stub_fallback.png", make_minimal_png(270, 120));
    my $captured_html   = "$fx->{base}/captured_dump_dom.html";
    my $shot_log        = "$fx->{base}/screenshot_calls.log";

    my $bindir = fx_make_stub_bin($fx, 'fake-chrome', <<"SH");
mode=""
shot_out=""
uri=""
for arg in "\$@"; do
  case "\$arg" in
    --dump-dom) mode="dump" ;;
    --screenshot=*) mode="shot"; shot_out="\${arg#--screenshot=}" ;;
    file://*) uri="\$arg" ;;
  esac
done
if [ "\$mode" = "dump" ]; then
  html_path="\${uri#file://}"
  cp "\$html_path" "$captured_html"
  printf '<!DOCTYPE html><html><body><script id="stage-pptx-scene" type="application/json">'
  cat "$scene_json_file"
  printf '</script></body></html>\\n'
elif [ "\$mode" = "shot" ]; then
  echo "\$shot_out" >> "$shot_log"
  cp "$stub_png_file" "\$shot_out"
else
  echo "unexpected fake-chrome invocation: \$*" >&2
  exit 1
fi
SH

    my %env = (%{ $fx->{env} }, PATH => "$bindir:" . ($fx->{env}{PATH} // ''), CHROME => "$bindir/fake-chrome");

    # 1. HTML input with SFNT --fonts, fallback --screenshot, and temp-file cleanup
    my $r_html = fx_run_pl(
        $fx, $FIG_PPTX,
        [
            'export', 'manus/figs/srcs/02_diag.html', 'manus/figs/srcs/02_diag.pptx',
            '--fonts', 'cli_fonts',
            '--render-yml', 'manus/figs/srcs/02_diag.render.yml',
        ],
        env => \%env
    );
    assert_num_eq($r_html->{rc}, 0, $r_html->{stdout} . $r_html->{stderr});
    assert_in('fallback:', $r_html->{stdout});
    assert_true(-f $shot_log && length(read_text($shot_log)) > 0, 'Chrome --screenshot was invoked for fallback');
    my $cap_html = read_text($captured_html);
    assert_in('@font-face{font-family:"TestSans";font-weight:400;font-style:normal;', $cap_html);

    my $srcs_names = list_dir_names("$fx->{paper}/manus/figs/srcs");
    assert_not_in('.02_diag.tmp', $srcs_names);
    assert_not_in('.tmp.', $srcs_names);

    my $z_html = read_zip_entries("$fx->{paper}/manus/figs/srcs/02_diag.pptx");
    my $s_html = decode('UTF-8', $z_html->{'ppt/slides/slide1.xml'}, FB_CROAK);
    my $n_html = decode('UTF-8', $z_html->{'ppt/notesSlides/notesSlide1.xml'}, FB_CROAK);
    assert_valid_xml($s_html, 'stub-html:slide1.xml');
    assert_in('<p:pic', $s_html);
    assert_in('Live Label', $s_html);
    assert_in('mates/exp/results.md#diag', $n_html);
    my @html_pngs = grep { m{\Appt/media/image\d+\.png\z} } keys %$z_html;
    assert_true(scalar(@html_pngs) >= 1, 'fallback screenshot PNG embedded in ppt/media/');

    my $yml_html = read_text("$fx->{paper}/manus/figs/srcs/02_diag.render.yml");
    assert_in('pptx_source_sha256: ' . sha256_hex(read_bytes($html_src)), $yml_html);
    assert_in('pptx_sha256: ' . sha256_hex(read_bytes("$fx->{paper}/manus/figs/srcs/02_diag.pptx")), $yml_html);

    # 2. SVG input with --source-for-hash pointing to Matplotlib .py script
    my $r_svg = fx_run_pl(
        $fx, $FIG_PPTX,
        [
            'export', 'wkdrs/builds/figs/04_plot.svg', 'manus/figs/srcs/04_plot.pptx',
            '--source-for-hash', 'manus/figs/srcs/04_plot.py',
            '--render-yml', 'manus/figs/srcs/04_plot.render.yml',
        ],
        env => \%env
    );
    assert_num_eq($r_svg->{rc}, 0, $r_svg->{stdout} . $r_svg->{stderr});
    assert_in('fallback:', $r_svg->{stdout});
    my $svg_dir_names = list_dir_names("$fx->{paper}/wkdrs/builds/figs");
    assert_not_in('.tmp.', $svg_dir_names);

    my $yml_svg = read_text("$fx->{paper}/manus/figs/srcs/04_plot.render.yml");
    assert_in('pptx_source_sha256: ' . sha256_hex(read_bytes($py_src)), $yml_svg);
    assert_in('pptx_sha256: ' . sha256_hex(read_bytes("$fx->{paper}/manus/figs/srcs/04_plot.pptx")), $yml_svg);

    my $z_svg = read_zip_entries("$fx->{paper}/manus/figs/srcs/04_plot.pptx");
    my $n_svg = decode('UTF-8', $z_svg->{'ppt/notesSlides/notesSlide1.xml'}, FB_CROAK);
    assert_in('mates/exp/results.md#plot', $n_svg);

    # 3. Missing Chrome exits 1 cleanly
    my %env_no_chrome = (%{ $fx->{env} }, PATH => '/nonexistent-bin-only', CHROME => '/nonexistent/chrome');
    my $r_miss = fx_run_pl(
        $fx, $FIG_PPTX,
        ['export', 'manus/figs/srcs/02_diag.html', 'wkdrs/missing_chrome.pptx'],
        env => \%env_no_chrome
    );
    assert_num_eq($r_miss->{rc}, 1, $r_miss->{stdout} . $r_miss->{stderr});
    assert_regex($r_miss->{stderr}, qr/CHROME|Chrome|Chromium/i, 'missing Chrome error message expected');
}

sub figpptx_test_to_pdf_soffice_external_degraded_and_fig_render_forwarding {
    my $fx = new_fx();

    my $html_f = fx_write($fx, 'manus/figs/srcs/03_arch.html', "<html><body>Old HTML</body></html>\n");
    my $pptx_f = fx_write_bytes($fx, 'manus/figs/srcs/03_arch.pptx', "PK\x03\x04dummy-pptx");
    fx_write($fx, 'manus/figs/srcs/03_arch.render.yml',
        "source_sha256: " . ('1' x 64) . "\n"
      . "output_sha256: " . ('2' x 64) . "\n"
      . "renderer: chrome-headless\n"
      . "rendered: 2026-08-01\n"
      . "pptx_source_sha256: " . ('3' x 64) . "\n"
      . "pptx_sha256: " . ('4' x 64) . "\n"
      . "pptx_renderer: stage-ooxml-chrome\n"
      . "pptx_exported: 2026-08-01\n");

    # Poppler stubs in stubbin (no soffice here)
    my $pop_bin = fx_make_stub_bin($fx, 'pdfinfo',
        "echo \"Pages:           1\"\necho \"Page size:       234.88 x 150.00 pts\"\n");
    fx_make_stub_bin($fx, 'pdftoppm', <<'SH');
prefix="${@: -1}"
printf '\x89PNG\r\n\x1a\nfake' > "${prefix}.png"
SH

    # Separate directory for soffice stub so we can toggle presence cleanly
    my $soffice_dir = "$fx->{base}/soffice_bin";
    make_path($soffice_dir);
    my $soffice_bin = "$soffice_dir/soffice";
    write_text($soffice_bin, <<'SH');
#!/usr/bin/env bash
outdir=""
prev=""
input=""
for arg in "$@"; do
  if [ "$prev" = "--outdir" ]; then
    outdir="$arg"
  fi
  prev="$arg"
  case "$arg" in
    *.pptx) input="$arg" ;;
  esac
done
base="$(basename "$input" .pptx)"
printf '%%PDF-1.4 soffice-headless-pdf\n' > "${outdir}/${base}.pdf"
SH
    chmod 0755, $soffice_bin;

    my %env_soffice = (
        %{ $fx->{env} },
        PATH    => "$soffice_dir:$pop_bin:" . ($fx->{env}{PATH} // ''),
        SOFFICE => $soffice_bin,
    );

    # 1. Stub soffice + pdfinfo (1-page) + --render-yml + --superseded-source
    my $r_sof = fx_run_pl(
        $fx, $FIG_PPTX,
        [
            'to-pdf', 'manus/figs/srcs/03_arch.pptx', 'manus/figs/srcs/03_arch.pdf',
            '--render-yml', 'manus/figs/srcs/03_arch.render.yml',
            '--superseded-source', 'manus/figs/srcs/03_arch.html',
            '--width', '234.88',
        ],
        env => \%env_soffice
    );
    assert_num_eq($r_sof->{rc}, 0, $r_sof->{stdout} . $r_sof->{stderr});
    assert_true(-f "$fx->{paper}/manus/figs/srcs/03_arch.pdf", 'soffice PDF created');
    assert_true(-f "$fx->{paper}/manus/figs/srcs/03_arch.png", '3x preview PNG created');

    my $yml_sof = read_text("$fx->{paper}/manus/figs/srcs/03_arch.render.yml");
    assert_in('source_sha256: ' . sha256_hex(read_bytes($pptx_f)), $yml_sof);
    assert_in('output_sha256: ' . sha256_hex(read_bytes("$fx->{paper}/manus/figs/srcs/03_arch.pdf")), $yml_sof);
    assert_in('renderer: soffice-headless', $yml_sof);
    assert_in('rendered: ' . today_iso(), $yml_sof);
    assert_in('superseded_source: manus/figs/srcs/03_arch.html', $yml_sof);
    assert_in('superseded_source_sha256: ' . sha256_hex(read_bytes($html_f)), $yml_sof);
    assert_not_in('pptx_source_sha256:', $yml_sof);
    assert_not_in('pptx_sha256:', $yml_sof);
    assert_not_in('pptx_renderer:', $yml_sof);
    assert_not_in('pptx_exported:', $yml_sof);

    # 2. Without soffice: --external-pdf succeeds with renderer: external-pptx-export
    my %env_no_soffice = (%{ $fx->{env} }, PATH => "$pop_bin");
    delete $env_no_soffice{SOFFICE};
    my $ext_pdf = fx_write_bytes($fx, 'wkdrs/keynote_export.pdf', "%PDF-1.4 keynote-1page\n");
    my $r_ext = fx_run_pl(
        $fx, $FIG_PPTX,
        [
            'to-pdf', 'manus/figs/srcs/03_arch.pptx', 'manus/figs/srcs/03_arch_ext.pdf',
            '--external-pdf', 'wkdrs/keynote_export.pdf',
            '--no-png',
            '--render-yml', 'manus/figs/srcs/03_arch_ext.render.yml',
            '--superseded-source', 'manus/figs/srcs/03_arch.html',
        ],
        env => \%env_no_soffice
    );
    assert_num_eq($r_ext->{rc}, 0, $r_ext->{stdout} . $r_ext->{stderr});
    assert_eq(read_bytes("$fx->{paper}/manus/figs/srcs/03_arch_ext.pdf"), read_bytes($ext_pdf));
    my $yml_ext = read_text("$fx->{paper}/manus/figs/srcs/03_arch_ext.render.yml");
    assert_in('source_sha256: ' . sha256_hex(read_bytes($pptx_f)), $yml_ext);
    assert_in('output_sha256: ' . sha256_hex(read_bytes($ext_pdf)), $yml_ext);
    assert_in('renderer: external-pptx-export', $yml_ext);
    assert_in('superseded_source: manus/figs/srcs/03_arch.html', $yml_ext);
    assert_in('superseded_source_sha256: ' . sha256_hex(read_bytes($html_f)), $yml_ext);

    # 3. Neither soffice nor --external-pdf -> exits 2 with DEGRADED: guidance
    my $have_sys_soffice = (-x '/Applications/LibreOffice.app/Contents/MacOS/soffice') ? 1 : 0;
    if (!$have_sys_soffice) {
        my $r_deg = fx_run_pl(
            $fx, $FIG_PPTX,
            ['to-pdf', 'manus/figs/srcs/03_arch.pptx', 'wkdrs/degraded.pdf', '--no-png'],
            env => \%env_no_soffice
        );
        assert_num_eq($r_deg->{rc}, 2, $r_deg->{stdout} . $r_deg->{stderr});
        assert_in('DEGRADED:', $r_deg->{stdout} . $r_deg->{stderr});
    }

    # 4. fig_render.pl pptx & pptx-pdf forwarding (preserving rc=0 and rc=2)
    my $min_scene = fx_write($fx, 'wkdrs/min_scene.json', encode_json({
        width_pt   => 200,
        height_pt  => 100,
        background => '#ffffff',
        fonts      => [],
        elements   => [
            { type => 'rect', x => 5, y => 5, w => 50, h => 20, rx => 0, ry => 0, fill => '#eeeeee', stroke => '#111111', stroke_width => 1 },
        ],
    }));
    my $r_fwd_exp = fx_run_pl(
        $fx, $FIG_RENDER,
        ['pptx', 'manus/figs/srcs/03_arch.html', 'wkdrs/fwd.pptx', '--from-scene-json', $min_scene]
    );
    assert_num_eq($r_fwd_exp->{rc}, 0, $r_fwd_exp->{stdout} . $r_fwd_exp->{stderr});
    assert_true(-f "$fx->{paper}/wkdrs/fwd.pptx", 'fig_render.pl pptx forwarded output created');
    my $z_fwd = read_zip_entries("$fx->{paper}/wkdrs/fwd.pptx");
    assert_true(exists $z_fwd->{'ppt/slides/slide1.xml'}, 'forwarded pptx has slide1.xml');

    my $r_fwd_pdf = fx_run_pl(
        $fx, $FIG_RENDER,
        ['pptx-pdf', 'manus/figs/srcs/03_arch.pptx', 'wkdrs/fwd.pdf', '--no-png'],
        env => \%env_soffice
    );
    assert_num_eq($r_fwd_pdf->{rc}, 0, $r_fwd_pdf->{stdout} . $r_fwd_pdf->{stderr});
    assert_true(-f "$fx->{paper}/wkdrs/fwd.pdf", 'fig_render.pl pptx-pdf forwarded PDF created');

    if (!$have_sys_soffice) {
        my $r_fwd_deg = fx_run_pl(
            $fx, $FIG_RENDER,
            ['pptx-pdf', 'manus/figs/srcs/03_arch.pptx', 'wkdrs/fwd_deg.pdf', '--no-png'],
            env => \%env_no_soffice
        );
        assert_num_eq($r_fwd_deg->{rc}, 2, $r_fwd_deg->{stdout} . $r_fwd_deg->{stderr});
        assert_in('DEGRADED:', $r_fwd_deg->{stdout} . $r_fwd_deg->{stderr});
    }
}

sub figpptx_test_extract_sources_html_py_and_merge {
    my $fx   = new_fx();
    my $sha1 = 'a' x 64;
    my $sha2 = 'b' x 64;
    my $sha3 = 'c' x 64;

    fx_write($fx, 'manus/figs/srcs/01_arch.html',
        "<!-- src: mates/exp/results.md#arch sha256: $sha1 -->\n"
      . "<!-- src: mates/exp/ablation.md#tab2 sha256: $sha2 -->\n"
      . "<!-- src: mates/exp/results.md#arch sha256: $sha1 -->\n"
      . "<html><body>Arch</body></html>\n");

    my $r_html = fx_run_pl(
        $fx, $FIG_PPTX,
        ['extract-sources', 'manus/figs/srcs/01_arch.html', 'manus/figs/srcs/01_arch.sources.md']
    );
    assert_num_eq($r_html->{rc}, 0, $r_html->{stdout} . $r_html->{stderr});
    my $out_html = read_text("$fx->{paper}/manus/figs/srcs/01_arch.sources.md");
    assert_in("% src: mates/exp/results.md#arch sha256: $sha1", $out_html);
    assert_in("% src: mates/exp/ablation.md#tab2 sha256: $sha2", $out_html);
    assert_not_in('<!--', $out_html);
    my $cnt_dup = () = $out_html =~ /mates\/exp\/results\.md#arch/g;
    assert_num_eq($cnt_dup, 1, "duplicate HTML anchor should be deduplicated:\n$out_html");

    fx_write($fx, 'manus/figs/srcs/04_plot.py',
        "# src: mates/exp/results.md#curve sha256: $sha1\n"
      . "# src: mates/exp/extra.md#p3 sha256: $sha3\n"
      . "print('plot')\n");
    fx_write($fx, 'manus/figs/srcs/04_plot.existing.sources.md',
        "# Sources\n"
      . "- Icon asset: role: illustrative-only, prompt: \"minimal wireframe robot icon on white background\"\n"
      . "% src: mates/exp/results.md#curve sha256: $sha1\n");

    my $r_py = fx_run_pl(
        $fx, $FIG_PPTX,
        [
            'extract-sources', 'manus/figs/srcs/04_plot.py', 'manus/figs/srcs/04_plot.sources.md',
            '--existing', 'manus/figs/srcs/04_plot.existing.sources.md',
            '--merge',
        ]
    );
    assert_num_eq($r_py->{rc}, 0, $r_py->{stdout} . $r_py->{stderr});
    my $out_py = read_text("$fx->{paper}/manus/figs/srcs/04_plot.sources.md");
    assert_in('role: illustrative-only', $out_py);
    assert_in('minimal wireframe robot icon', $out_py);
    assert_in("% src: mates/exp/results.md#curve sha256: $sha1", $out_py);
    assert_in("% src: mates/exp/extra.md#p3 sha256: $sha3", $out_py);
    my $cnt_curve = () = $out_py =~ /mates\/exp\/results\.md#curve/g;
    assert_num_eq($cnt_curve, 1, "merged anchor should be deduplicated:\n$out_py");
}

# =====================================================================
# 10. StyleMetricsVisualCoexistenceTests
# =====================================================================
sub style_visual_test_coexistence_zero_cross_contamination {
    my $fx = new_fx();
    fx_write($fx, 'notes/style.md', <<'MD');
---
updated: 2026-08-01
source: preset:terse
---
## Dials
| Dial | Setting | Notes |
|---|---|---|
| sentence length | short | |
| voice | active, first-person plural | |

## Never
| Never | Use instead |
|---|---|
| novel | drop |

## Visual

### Visual dials
| Dial | Setting | Notes |
|---|---|---|
| figure typefaces | Roboto Serif + Lexend | headings / body |
| min figure type | 7pt | venue floor |
| table style (main) | banded | clean |

### Palette
| Role / Entity | Hex | Depth / Usage |
|---|---|---|
| Ours | #1f5561 | deep primary |

### Display plan
| ID | Conclusion | Primary form | Backup form | Span / Width | Tier |
|---|---|---|---|---|---|
| F1 | Architecture overview | diagram | — | 2col | main |

### Visual references
| Path | Typefaces | Strengths | Adapt / Avoid |
|---|---|---|---|
| mates/manual/ref.pdf | Roboto | clean | adapt layout |
MD

    my $clean = fx_write($fx, 'manus/secs/01_intro.tex',
        "We use Roboto banded figures and clean layouts in this study.\n");
    my $r_ok = fx_run_pl($fx, $STYLE_METRICS, [$clean]);
    assert_num_eq($r_ok->{rc}, 0, $r_ok->{stdout} . $r_ok->{stderr});
    assert_in('## Never violations (0)', $r_ok->{stdout});

    my $bad = fx_write($fx, 'manus/secs/02_method.tex', "We propose a novel method.\n");
    my $r_bad = fx_run_pl($fx, $STYLE_METRICS, [$bad]);
    assert_num_eq($r_bad->{rc}, 2, $r_bad->{stdout} . $r_bad->{stderr});
    assert_in('"novel"', $r_bad->{stdout});
}

# =====================================================================
# 11. PreflightAndPosterTests
# =====================================================================
sub preflight_poster_test_verify_pkg_blocks_html_css_js_map_md {
    my $fx  = new_fx();
    my $pkg = "$fx->{base}/pkg_web";
    make_path($pkg);
    write_text("$pkg/main.tex", "\\documentclass{article}\n\\begin{document}Hi\\end{document}\n");
    for my $f (qw(fig.html preview.htm style.css chart.js 01_arch.map.md)) {
        write_text("$pkg/$f", "forbidden\n");
    }
    my $res = fx_run_pl($fx, $PREFLIGHT, ['verify-pkg', $pkg]);
    assert_num_eq($res->{rc}, 2, $res->{stdout} . $res->{stderr});
    for my $f (qw(fig.html preview.htm style.css chart.js 01_arch.map.md)) {
        assert_in("[forbidden-file] $f", $res->{stdout});
    }
}

sub preflight_poster_test_poster_fonts_clipping_overlap_and_halo {
    my $fx = new_fx();
    seed_poster($fx);

    # Failure case: unembedded font, Type 3 font, clipped word, overlapping words
    my $bindir = fx_make_stub_bin($fx, 'pdfinfo',
        "echo \"Pages:           1\"\necho \"Page size:       2383.94 x 3370.39 pts\"\necho \"Page rot:        0\"\n");
    fx_make_stub_bin($fx, 'pdffonts', <<'SH');
cat <<'EOF'
name                                 type              encoding         emb sub uni object ID
------------------------------------ ----------------- ---------------- --- --- --- ---------
Helvetica                            Type 1            Standard         no  no  no       5  0
[none]                               Type 3            Custom           yes no  no       6  0
EOF
SH
    fx_make_stub_bin($fx, 'pdftotext', <<'SH');
cat <<'EOF'
<html xmlns="http://www.w3.org/1999/xhtml"><body><doc><page width="2383" height="3370">
  <word xMin="10" yMin="100" xMax="220" yMax="180">Headline</word>
  <word xMin="10" yMin="200" xMax="140" yMax="230">BlockA</word>
  <word xMin="30" yMin="212" xMax="160" yMax="242">BlockB</word>
  <word xMin="2320" yMin="400" xMax="2390" yMax="430">EdgeClip</word>
</page></doc></body></html>
EOF
SH
    my %env_bad = (%{ $fx->{env} }, PATH => "$bindir:" . ($fx->{env}{PATH} // ''));
    my $r_bad = fx_run_pl($fx, $POSTER_CHECK, [], env => \%env_bad);
    assert_num_eq($r_bad->{rc}, 2, $r_bad->{stdout} . $r_bad->{stderr});
    assert_in('[pdf-font-unembedded]', $r_bad->{stdout});
    assert_in('[pdf-font-type3]', $r_bad->{stdout});
    assert_in('[pdf-text-clipped]', $r_bad->{stdout});
    assert_in('[pdf-text-overlap]', $r_bad->{stdout});

    # Clean case with halo text excluded
    fx_make_stub_bin($fx, 'pdffonts', <<'SH');
cat <<'EOF'
name                                 type              encoding         emb sub uni object ID
------------------------------------ ----------------- ---------------- --- --- --- ---------
AAAAAA+Roboto-Bold                   TrueType          WinAnsi          yes yes yes      5  0
EOF
SH
    fx_make_stub_bin($fx, 'pdftotext', <<'SH');
cat <<'EOF'
<html xmlns="http://www.w3.org/1999/xhtml"><body><doc><page width="2383" height="3370">
  <word xMin="10" yMin="100" xMax="220" yMax="180">Headline</word>
  <word xMin="10.2" yMin="100.2" xMax="220.2" yMax="180.2">Headline</word>
  <word xMin="10" yMin="260" xMax="140" yMax="290">CleanBody</word>
</page></doc></body></html>
EOF
SH
    my $r_ok = fx_run_pl($fx, $POSTER_CHECK, [], env => \%env_bad);
    assert_num_eq($r_ok->{rc}, 0, $r_ok->{stdout} . $r_ok->{stderr});
}

# =====================================================================
# Suite Registry & Runner
# =====================================================================
my @SUITES = (
    ['CiteCheckTests', [
        ['test_clean_scan_and_resolution_paths', \&cite_test_clean_scan_and_resolution_paths],
        ['test_multiline_comment_in_cite_paren_bib_and_ref_scoping', \&cite_test_multiline_comment_in_cite_paren_bib_and_ref_scoping],
        ['test_unclosed_bib_broken_index_and_unreadable_dir', \&cite_test_unclosed_bib_broken_index_and_unreadable_dir],
        ['test_unregistered_mates_note_ignored_until_registered', \&cite_test_unregistered_mates_note_ignored_until_registered],
        ['test_shallow_depth_and_section_scope', \&cite_test_shallow_depth_and_section_scope],
        ['test_bib_hygiene_defects', \&cite_test_bib_hygiene_defects],
        ['test_snapshot_and_check_protocol_with_has_current_all', \&cite_test_snapshot_and_check_protocol_with_has_current_all],
        ['test_fifo_and_manifest_traversal_fail_fast', \&cite_test_fifo_and_manifest_traversal_fail_fast],
    ]],
    ['CheckConservationTests', [
        ['test_conserved_prose_edit_and_cite_form_swap', \&cons_test_conserved_prose_edit_and_cite_form_swap],
        ['test_detects_each_protected_violation', \&cons_test_detects_each_protected_violation],
        ['test_float_non_caption_byte_identity', \&cons_test_float_non_caption_byte_identity],
        ['test_git_mode', \&cons_test_git_mode],
        ['test_duplicate_number_deletion_and_fig_caption', \&cons_test_duplicate_number_deletion_and_fig_caption],
        ['test_fifo_input_exits_1', \&cons_test_fifo_input_exits_1],
    ]],
    ['StyleMetricsTests', [
        ['test_all_six_bugs_fixed', \&style_test_all_six_bugs_fixed],
        ['test_missing_pdf_degrades_cleanly_and_missing_explicit_style_errors', \&style_test_missing_pdf_degrades_cleanly_and_missing_explicit_style_errors],
        ['test_promptbox_and_structural_macros_skipped', \&style_test_promptbox_and_structural_macros_skipped],
        ['test_skeleton_zero_prose_display_math_and_fifo', \&style_test_skeleton_zero_prose_display_math_and_fifo],
    ]],
    ['AuditFigsTests', [
        ['test_clean_audit', \&figs_test_clean_audit],
        ['test_detects_orphans_hash_mismatches_unplanned_and_key_drift', \&figs_test_detects_orphans_hash_mismatches_unplanned_and_key_drift],
        ['test_legacy_leftover_pptx_and_planned_row_ok', \&figs_test_legacy_leftover_pptx_and_planned_row_ok],
        ['test_fifo_exits_1', \&figs_test_fifo_exits_1],
    ]],
    ['PosterCheckTests', [
        ['test_clean_poster_with_stub_tools', \&poster_test_clean_poster_with_stub_tools],
        ['test_catches_todo_unsourced_tamper_size_and_legibility', \&poster_test_catches_todo_unsourced_tamper_size_and_legibility],
        ['test_explicit_cycle_landscape_rotation_and_outlined_pdf', \&poster_test_explicit_cycle_landscape_rotation_and_outlined_pdf],
        ['test_degrades_gracefully_without_pdf_tools', \&poster_test_degrades_gracefully_without_pdf_tools],
        ['test_real_compiled_pdf_check', \&poster_test_real_compiled_pdf_check],
    ]],
    ['PreflightTests', [
        ['test_gate_clean_review_and_camera', \&preflight_test_gate_clean_review_and_camera],
        ['test_gate_detects_all_blockers_and_soft_findings', \&preflight_test_gate_detects_all_blockers_and_soft_findings],
        ['test_convert_scan_all_packages_and_graphics', \&preflight_test_convert_scan_all_packages_and_graphics],
        ['test_verify_pkg_forbidden_leaks_and_anon', \&preflight_test_verify_pkg_forbidden_leaks_and_anon],
        ['test_gate_camera_placeholders_manifest_tamper_and_template', \&preflight_test_gate_camera_placeholders_manifest_tamper_and_template],
        ['test_verify_pkg_anon_no_false_positives_and_fifo', \&preflight_test_verify_pkg_anon_no_false_positives_and_fifo],
        ['test_convert_scan_listings_amsthm_appendixtoc_and_contrib_anon', \&preflight_test_convert_scan_listings_amsthm_appendixtoc_and_contrib_anon],
        ['test_verify_pkg_compile_catches_stys_texinputs_bug', \&preflight_test_verify_pkg_compile_catches_stys_texinputs_bug],
    ]],
    ['FigCheckTests', [
        ['test_clean_pdf_and_halo_exclusion', \&figcheck_test_clean_pdf_and_halo_exclusion],
        ['test_hard_errors_pages_width_fonts_type_clip_overlap', \&figcheck_test_hard_errors_pages_width_fonts_type_clip_overlap],
        ['test_warnings_drift_small_type_and_crowded_exit_0', \&figcheck_test_warnings_drift_small_type_and_crowded_exit_0],
        ['test_strays_rounding_percent_allow_and_no_strays', \&figcheck_test_strays_rounding_percent_allow_and_no_strays],
        ['test_degraded_missing_poppler_zero_words_and_fifo', \&figcheck_test_degraded_missing_poppler_zero_words_and_fifo],
    ]],
    ['FigRenderTests', [
        ['test_html_sfnt_font_injection_render_yml_and_cleanup', \&figrender_test_html_sfnt_font_injection_render_yml_and_cleanup],
        ['test_measure_1col_2col_and_template', \&figrender_test_measure_1col_2col_and_template],
        ['test_table_and_onpage_non_destructive', \&figrender_test_table_and_onpage_non_destructive],
        ['test_grid_pages_montage_fallback_and_missing_chrome', \&figrender_test_grid_pages_montage_fallback_and_missing_chrome],
    ]],
    ['AuditFigsHtmlAndPdfTests', [
        ['test_clean_hash_drift_and_missing_render_yml', \&audit_html_test_clean_hash_drift_and_missing_render_yml],
        ['test_pdf_check_propagation_no_pdf_check_and_style_visual', \&audit_html_test_pdf_check_propagation_no_pdf_check_and_style_visual],
        ['test_conceptual_diagram_skips_strays_but_catches_type3', \&audit_html_test_conceptual_diagram_skips_strays_but_catches_type3],
        ['test_pptx_companion_state_machine', \&audit_html_test_pptx_companion_state_machine],
        ['test_pptx_takeover_retained_superseded_html', \&audit_html_test_pptx_takeover_retained_superseded_html],
    ]],
    ['FigPptxTests', [
        ['test_scene_json_ooxml_structure_and_emu_fidelity', \&figpptx_test_scene_json_ooxml_structure_and_emu_fidelity],
        ['test_stub_chrome_html_svg_fallback_and_missing_chrome', \&figpptx_test_stub_chrome_html_svg_fallback_and_missing_chrome],
        ['test_to_pdf_soffice_external_degraded_and_fig_render_forwarding', \&figpptx_test_to_pdf_soffice_external_degraded_and_fig_render_forwarding],
        ['test_extract_sources_html_py_and_merge', \&figpptx_test_extract_sources_html_py_and_merge],
    ]],
    ['StyleMetricsVisualCoexistenceTests', [
        ['test_coexistence_zero_cross_contamination', \&style_visual_test_coexistence_zero_cross_contamination],
    ]],
    ['PreflightAndPosterTests', [
        ['test_verify_pkg_blocks_html_css_js_map_md', \&preflight_poster_test_verify_pkg_blocks_html_css_js_map_md],
        ['test_poster_fonts_clipping_overlap_and_halo', \&preflight_poster_test_poster_fonts_clipping_overlap_and_halo],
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
