#!/usr/bin/env perl
# Read-only figure inventory, render-hash, evidence-fingerprint, and include audit.
#
# Run from the paper root. Strictly read-only on repository files.
#
# Audits notes/outline.md (`## Figures`) against manus/figs/, manus/figs/srcs/,
# mates/MANIFEST.md (and disk SHA-256), manus/main.tex, and manus/secs/*.tex:
#   - orphan rendered graphics and unplanned figure files
#   - missing figure .tex files, sources, renders, and PPTX companions
#   - .pptx + .sources.md + .render.yml hash verification (and .render.yml for .py/.tex if present)
#   - sha256 verification of % src: / # src: / <!-- src: anchors vs MANIFEST.md and disk bytes
#   - unplanned \input{figs/...} and \includegraphics in manus/main.tex and manus/secs/
#   - <nn>_ key mismatches against outline Section and including file
#
# Exit codes: 0 = clean, 2 = findings/drift, 1 = error.

use strict;
use warnings;
use utf8;

use Cwd qw(getcwd realpath);
use Digest::SHA ();
use Encode qw(decode encode FB_DEFAULT);
use Fcntl qw(S_ISREG O_RDONLY O_NONBLOCK);
use File::Basename qw(dirname);
use File::Spec ();
use Getopt::Long qw(GetOptionsFromArray :config no_ignore_case bundling);
use IPC::Open3 qw(open3);
use Symbol qw(gensym);

binmode(STDOUT, ':encoding(UTF-8)');
binmode(STDERR, ':encoding(UTF-8)');

# ==============================================================================
# Repo-specific configuration constants (STAGE defaults; isolate for STORY reuse)
# ==============================================================================
my %CFG = (
    prog_name            => 'audit_figs.pl',
    root_marker_dir      => 'manus',
    root_label           => 'paper root',
    manus_prefix         => 'manus',
    outline_path         => 'notes/outline.md',
    outline_missing_hint => 'route to stage-outl-planner',
    manifest_path        => 'mates/MANIFEST.md',
    evidence_root        => 'mates',
    figs_dir             => 'manus/figs',
    figs_rel_prefix      => 'figs/',
    srcs_dir             => 'manus/figs/srcs',
    srcs_rel_prefix      => 'figs/srcs/',
    main_tex             => 'manus/main.tex',
    main_owner_key       => '00',
    secs_dir             => 'manus/secs',
    owner_key_re         => qr/^(\d{2})_/,
    section_file_key_re  => qr/(?:^|\/)(\d{2})_[^\/]+\.tex\z/,
    graphic_exts         => [ '.pdf', '.png', '.jpg', '.jpeg', '.eps', '.svg', '.mps' ],
    editable_exts        => [ '.pptx', '.html', '.py', '.tex', '.drawio' ],
    slide_source_ext     => '.pptx',
    slide_sources_suffix => '.sources.md',
    render_meta_suffix   => '.render.yml',
    render_default_ext   => '.pdf',
    legacy_source_exts   => [ '.html', '.py', '.tex', '.drawio' ],
    render_yml_exts      => [ '.html', '.py', '.tex' ],
    style_path           => 'notes/style.md',
    fig_check_script     => 'fig_check.pl',
);

my @GRAPHIC_EXTS  = @{ $CFG{graphic_exts} };
my @EDITABLE_EXTS = @{ $CFG{editable_exts} };
my $EV_ROOT       = $CFG{evidence_root};
my $EV_PREFIX     = "$EV_ROOT/";

my $HTML_SRC_RE   = qr/<!--\s*src:\s*(.*?)-->/;
my $LINE_SRC_RE   = qr/(?:%|#)\s*src:\s*(.*)$/;
my $MATES_PATH_RE = qr/\Q$EV_PREFIX\E([^\s#>,;`'"()]+)/;
my $SHA_RE        = qr/\bsha256:\s*([0-9a-fA-F]{64}|n\/a|[^\s,;]+)/i;

# ==============================================================================
# Low-level path, I/O, and formatting helpers
# ==============================================================================
sub fs_path {
    my ($p) = @_;
    return utf8::is_utf8($p) ? encode('UTF-8', $p) : $p;
}

sub dec_utf8 {
    my ($b) = @_;
    return defined($b) ? decode('UTF-8', $b, FB_DEFAULT) : undef;
}

sub trim {
    my ($s) = @_;
    return '' unless defined $s;
    $s =~ s/\A\s+//;
    $s =~ s/\s+\z//;
    return $s;
}

sub strip_ws_bt {
    my ($s) = @_;
    $s = trim($s);
    $s =~ s/\A`+//;
    $s =~ s/`+\z//;
    return $s;
}

sub py_repr {
    my ($s) = @_;
    return 'None' unless defined $s;
    my $use_double = (index($s, "'") >= 0 && index($s, '"') < 0);
    my $q = $use_double ? '"' : "'";
    my $out = $s;
    $out =~ s/\\/\\\\/g;
    if ($use_double) {
        $out =~ s/"/\\"/g;
    } else {
        $out =~ s/'/\\'/g;
    }
    $out =~ s/\r/\\r/g;
    $out =~ s/\n/\\n/g;
    $out =~ s/\t/\\t/g;
    $out =~ s/([\x00-\x08\x0b\x0c\x0e-\x1f\x7f])/sprintf('\\x%02x', ord($1))/ge;
    return "$q$out$q";
}

sub split_lines {
    my ($text) = @_;
    return () if !defined($text) || $text eq '';
    my @lines = split /(?:\r\n|\n|\r)/, $text, -1;
    pop @lines if $text =~ /(?:\r\n|\n|\r)\z/;
    return @lines;
}

sub join_path {
    my (@parts) = @_;
    my @clean;
    for my $p (@parts) {
        next if !defined($p) || $p eq '';
        if ($p =~ m{\A/}) {
            @clean = ($p);
        } else {
            push @clean, $p;
        }
    }
    my $res = join('/', @clean);
    $res =~ s{/+}{/}g;
    $res =~ s{/\z}{} if length($res) > 1;
    return $res;
}

sub posix_name {
    my ($p) = @_;
    return '' unless defined $p;
    $p =~ s{/+\z}{};
    return '' if $p eq '';
    return $p =~ m{([^/]+)\z} ? $1 : '';
}

sub posix_parent {
    my ($p) = @_;
    return '' unless defined $p;
    $p =~ s{/+\z}{};
    return '/' if $p eq '';
    return $p =~ m{\A(.*)/[^/]+\z} ? ($1 eq '' ? '/' : $1) : '.';
}

sub posix_suffix {
    my ($p) = @_;
    my $name = posix_name($p);
    return '' if $name eq '' || $name =~ /\A\.+\z/;
    return ($name =~ /(\.[^.]+)\z/ && $-[1] > 0) ? $1 : '';
}

sub posix_stem {
    my ($p) = @_;
    my $name = posix_name($p);
    my $suf  = posix_suffix($name);
    return $suf ne '' ? substr($name, 0, length($name) - length($suf)) : $name;
}

sub has_dotdot_part {
    my ($p) = @_;
    for my $seg (split m{/}, $p) {
        return 1 if $seg eq '..';
    }
    return 0;
}

sub rel_to_root {
    my ($path, $root) = @_;
    my $p = $path;
    my $r = $root;
    $p =~ s{/+\z}{} if length($p) > 1;
    $r =~ s{/+\z}{} if length($r) > 1;
    return '.' if $p eq $r;
    if ($r eq '/') {
        $p =~ s{\A/+}{};
        return $p;
    }
    if (index($p, "$r/") == 0) {
        return substr($p, length($r) + 1);
    }
    die "$path is not in the subpath of $root\n";
}

sub path_exists_or_symlink {
    my ($path) = @_;
    my @lst = lstat(fs_path($path));
    return @lst ? 1 : 0;
}

sub path_is_dir {
    my ($path) = @_;
    return (-d fs_path($path)) ? 1 : 0;
}

sub ensure_regular_file {
    my ($path, $root) = @_;
    my $fs = fs_path($path);
    my @lst = lstat($fs);
    if (!@lst) {
        die "missing file: $path\n";
    }
    my @st = stat($fs);
    if (!@st) {
        die "missing file: $path ($!)\n";
    }
    my $resolved_raw = realpath($fs);
    if (!defined $resolved_raw) {
        die "cannot resolve path: $path ($!)\n";
    }
    my $resolved = dec_utf8($resolved_raw);
    if (defined $root) {
        rel_to_root($resolved, $root);
    }
    if (!S_ISREG($st[2])) {
        die "not a regular file: $path\n";
    }
    return $resolved;
}

sub safe_read_bytes {
    my ($path, $root) = @_;
    ensure_regular_file($path, $root);
    my $fs = fs_path($path);
    sysopen(my $fh, $fs, O_RDONLY | O_NONBLOCK)
        or die "cannot open $path: $!\n";
    my @fst = stat($fh);
    if (!@fst || !S_ISREG($fst[2])) {
        close($fh);
        die "not a regular file: $path\n";
    }
    my $buf = '';
    while (1) {
        my $chunk = '';
        my $n = sysread($fh, $chunk, 1024 * 1024);
        if (!defined $n) {
            next if $!{EINTR};
            my $err = $!;
            close($fh);
            die "cannot read $path: $err\n";
        }
        last if $n == 0;
        $buf .= $chunk;
    }
    close($fh);
    return $buf;
}

sub safe_read_text {
    my ($path, $root) = @_;
    my $bytes = safe_read_bytes($path, $root);
    return decode('UTF-8', $bytes, FB_DEFAULT);
}

sub sha256_file {
    my ($path, $root) = @_;
    ensure_regular_file($path, $root);
    my $fs = fs_path($path);
    sysopen(my $fh, $fs, O_RDONLY | O_NONBLOCK)
        or die "cannot open $path: $!\n";
    my @fst = stat($fh);
    if (!@fst || !S_ISREG($fst[2])) {
        close($fh);
        die "not a regular file: $path\n";
    }
    my $sha = Digest::SHA->new(256);
    while (1) {
        my $chunk = '';
        my $n = sysread($fh, $chunk, 1024 * 1024);
        if (!defined $n) {
            next if $!{EINTR};
            my $err = $!;
            close($fh);
            die "cannot read $path: $err\n";
        }
        last if $n == 0;
        $sha->add($chunk);
    }
    close($fh);
    return $sha->hexdigest;
}

sub list_dir_sorted {
    my ($dir) = @_;
    my $fs = fs_path($dir);
    opendir(my $dh, $fs) or die "cannot open directory $dir: $!\n";
    my @names;
    while (defined(my $e = readdir($dh))) {
        next if $e eq '.' || $e eq '..';
        push @names, dec_utf8($e);
    }
    closedir($dh);
    return sort @names;
}

sub endswith_any {
    my ($str, $exts) = @_;
    for my $ext (@$exts) {
        my $len = length($ext);
        return 1 if length($str) >= $len && substr($str, -$len) eq $ext;
    }
    return 0;
}

sub is_binary_file {
    my ($path, $root) = @_;
    ensure_regular_file($path, $root);
    my $fs = fs_path($path);
    sysopen(my $fh, $fs, O_RDONLY | O_NONBLOCK) or return 1;
    my $chunk = '';
    my $n = sysread($fh, $chunk, 8192);
    close($fh);
    return 0 if !defined($n) || $n == 0;
    return (index($chunk, "\x00") >= 0) ? 1 : 0;
}

sub run_cmd {
    my ($cmd, %opts) = @_;
    my $timeout = $opts{timeout} // 60;
    my ($in, $out);
    my $err = gensym();
    my @fs_cmd = map { fs_path($_) } @$cmd;
    my $pid = open3($in, $out, $err, @fs_cmd);
    close($in);
    binmode($out);
    binmode($err);

    my $stdout_bytes = '';
    my $stderr_bytes = '';
    my $out_open     = 1;
    my $err_open     = 1;
    my $deadline     = time() + $timeout;
    my $timed_out    = 0;

    while ($out_open || $err_open) {
        my $rem = $deadline - time();
        if ($rem <= 0) {
            $timed_out = 1;
            last;
        }
        my $rin = '';
        vec($rin, fileno($out), 1) = 1 if $out_open;
        vec($rin, fileno($err), 1) = 1 if $err_open;
        my $nfound = select(my $rout = $rin, undef, undef, $rem);
        if ($nfound < 0) {
            next if $!{EINTR};
            last;
        }
        if ($nfound == 0) {
            $timed_out = 1;
            last;
        }
        if ($out_open && vec($rout, fileno($out), 1)) {
            my $buf = '';
            my $n = sysread($out, $buf, 65536);
            if (!defined $n) {
                next if $!{EINTR};
                $out_open = 0;
            } elsif ($n == 0) {
                $out_open = 0;
            } else {
                $stdout_bytes .= $buf;
            }
        }
        if ($err_open && vec($rout, fileno($err), 1)) {
            my $buf = '';
            my $n = sysread($err, $buf, 65536);
            if (!defined $n) {
                next if $!{EINTR};
                $err_open = 0;
            } elsif ($n == 0) {
                $err_open = 0;
            } else {
                $stderr_bytes .= $buf;
            }
        }
    }
    close($out);
    close($err);
    if ($timed_out) {
        kill('KILL', $pid);
        waitpid($pid, 0);
        die "command timed out after ${timeout}s: $cmd->[0]\n";
    }
    waitpid($pid, 0);
    my $status = $?;
    my $rc = ($status == -1) ? 1 : (($status & 127) ? (128 + ($status & 127)) : ($status >> 8));
    return (
        $rc,
        decode('UTF-8', $stdout_bytes, FB_DEFAULT),
        decode('UTF-8', $stderr_bytes, FB_DEFAULT),
    );
}

sub parse_visual_style {
    my ($root) = @_;
    my %vis = (
        floor_pt    => undef,
        slot_widths => {},
        plan_widths => {},
    );
    my $style_path = join_path($root, $CFG{style_path});
    return \%vis unless path_exists_or_symlink($style_path);
    my $text = eval { safe_read_text($style_path, $root) };
    return \%vis if $@ || !defined($text);

    my $in_visual = 0;
    my $subsec    = '';
    my $headers;
    my @plan_rows;

    for my $raw (split_lines($text)) {
        my $line = $raw;
        $line =~ s/\r\z//;
        if ($line =~ /\A##\s+(.*)\z/) {
            my $h2 = lc(trim($1));
            $in_visual = ($h2 eq 'visual') ? 1 : 0;
            $subsec    = '';
            $headers   = undef;
            next;
        }
        next unless $in_visual;
        if ($line =~ /\A###\s+(.*)\z/) {
            $subsec  = lc(trim($1));
            $headers = undef;
            next;
        }
        my $cells = split_md_row($line);
        if (!defined $cells) {
            $headers = undef;
            next;
        }
        next if is_md_separator($cells);
        if (!defined $headers) {
            $headers = [ map { lc(trim($_)) } @$cells ];
            next;
        }
        my %row;
        my $lim = @$headers < @$cells ? scalar(@$headers) : scalar(@$cells);
        for my $i (0 .. $lim - 1) {
            $row{ $headers->[$i] } = $cells->[$i];
        }
        if ($subsec =~ /\Avisual\s+dials/) {
            my $dial = lc(trim(strip_ws_bt($row{dial} // '')));
            my $val  = trim(strip_ws_bt($row{setting} // ''));
            if ($dial eq 'min figure type' && $val =~ /([0-9]+(?:\.[0-9]+)?)\s*pt/i) {
                $vis{floor_pt} = $1 + 0.0;
            } elsif ($dial eq 'target slot widths') {
                while ($val =~ /\b(1col|2col)\s*=\s*([0-9]+(?:\.[0-9]+)?)\s*pt/gi) {
                    $vis{slot_widths}{ lc($1) } = $2 + 0.0;
                }
                if (!%{ $vis{slot_widths} } && $val =~ /([0-9]+(?:\.[0-9]+)?)\s*pt/i) {
                    $vis{slot_widths}{default} = $1 + 0.0;
                }
            }
        } elsif ($subsec =~ /\Adisplay\s+plan/) {
            push @plan_rows, \%row;
        }
    }

    for my $pr (@plan_rows) {
        my $id = lc(trim(strip_ws_bt($pr->{id} // '')));
        next if $id eq '';
        my $span = '';
        for my $k (keys %$pr) {
            if ($k =~ /span|width/i) {
                $span = trim(strip_ws_bt($pr->{$k} // ''));
                last;
            }
        }
        next if $span eq '';
        if ($span =~ /([0-9]+(?:\.[0-9]+)?)\s*pt/i) {
            $vis{plan_widths}{$id} = $1 + 0.0;
        } elsif ($span =~ /\b(?:2col|two[- ]?col|double|full|wide)\b/i && defined $vis{slot_widths}{'2col'}) {
            $vis{plan_widths}{$id} = $vis{slot_widths}{'2col'};
        } elsif ($span =~ /\b(?:1col|one[- ]?col|single)\b/i && defined $vis{slot_widths}{'1col'}) {
            $vis{plan_widths}{$id} = $vis{slot_widths}{'1col'};
        } elsif (defined $vis{slot_widths}{default}) {
            $vis{plan_widths}{$id} = $vis{slot_widths}{default};
        }
    }

    return \%vis;
}

# ==============================================================================
# YAML, Markdown, and TeX parsers
# ==============================================================================
sub strip_yaml_value {
    my ($raw) = @_;
    my $s = trim($raw);
    return '' if $s eq '';
    my $first = substr($s, 0, 1);
    if ($first eq "'" || $first eq '"') {
        my @ch = split //, $s;
        my $n  = scalar @ch;
        my @out;
        my $i = 1;
        while ($i < $n) {
            if ($first eq '"' && $ch[$i] eq '\\' && $i + 1 < $n) {
                push @out, $ch[$i + 1];
                $i += 2;
                next;
            }
            if ($ch[$i] eq $first) {
                return join('', @out);
            }
            push @out, $ch[$i];
            $i++;
        }
        $s =~ s/\A["']+//;
        $s =~ s/["']+\z//;
        return $s;
    }
    my @ch = split //, $s;
    for my $idx (0 .. $#ch) {
        if ($ch[$idx] eq '#' && ($idx == 0 || $ch[$idx - 1] =~ /\s/)) {
            $s = join('', @ch[0 .. $idx - 1]);
            last;
        }
    }
    return trim($s);
}

sub parse_flat_yml {
    my ($text) = @_;
    my %data;
    for my $raw (split_lines($text)) {
        my $line = $raw;
        $line =~ s/\r\z//;
        $line = trim($line);
        next if $line eq '' || substr($line, 0, 1) eq '#' || $line eq '---';
        if ($line =~ /\A([A-Za-z0-9_-]+):\s*(.*)\z/) {
            $data{ lc($1) } = strip_yaml_value($2);
        }
    }
    return \%data;
}

sub split_md_row {
    my ($line) = @_;
    my $stripped = trim($line);
    return undef unless substr($stripped, 0, 1) eq '|';
    my @parts = split /(?<!\\)\|/, $stripped, -1;
    shift @parts if @parts && trim($parts[0]) eq '';
    pop @parts   if @parts && trim($parts[-1]) eq '';
    my @cells;
    for my $p (@parts) {
        $p =~ s/\\\|/|/g;
        push @cells, trim($p);
    }
    return \@cells;
}

sub is_md_separator {
    my ($cells) = @_;
    return 0 unless $cells && @$cells;
    for my $c (@$cells) {
        return 0 unless trim($c) =~ /\A:?-{1,}:?\z/;
    }
    return 1;
}

sub parse_outline {
    my ($text) = @_;
    my (@sections, @figures);
    my $cur_section = '';
    my $headers;

    for my $raw (split_lines($text)) {
        my $line = $raw;
        $line =~ s/\r\z//;
        if ($line =~ /\A##\s+(.*)\z/) {
            $cur_section = lc(trim($1));
            $headers     = undef;
            next;
        }
        my $cells = split_md_row($line);
        if (!defined $cells) {
            $headers = undef;
            next;
        }
        if (is_md_separator($cells)) {
            next;
        }
        if (!defined $headers) {
            $headers = [ map { lc(trim($_)) } @$cells ];
            next;
        }
        my %row;
        my $limit = @$headers < @$cells ? scalar(@$headers) : scalar(@$cells);
        for my $i (0 .. $limit - 1) {
            $row{ $headers->[$i] } = $cells->[$i];
        }
        if ($cur_section =~ /\Asections/) {
            push @sections, \%row;
        } elsif ($cur_section =~ /\Afigures/) {
            push @figures, \%row;
        }
    }
    return (\@sections, \@figures);
}

sub parse_manifest {
    my ($root) = @_;
    my $manifest = join_path($root, $CFG{manifest_path});
    return {} unless path_exists_or_symlink($manifest);
    my $text = safe_read_text($manifest, $root);
    my %entries;
    my $cur_key;
    for my $raw (split_lines($text)) {
        my $line = $raw;
        $line =~ s/\r\z//;
        if (substr($line, 0, 3) eq '## ') {
            my $key = trim(substr($line, 3));
            if ($key eq '' || substr($key, 0, 1) eq '/' || has_dotdot_part($key) || index($key, '\\') >= 0) {
                die 'invalid manifest path: ' . py_repr($key) . "\n";
            }
            $cur_key = $key;
            $entries{$cur_key} = {};
        } elsif (defined $cur_key) {
            my $trimmed = trim($line);
            if ($trimmed =~ /\A-\s*([A-Za-z0-9_-]+):\s*(.*)\z/) {
                $entries{$cur_key}{ lc($1) } = strip_yaml_value($2);
            }
        }
    }
    return \%entries;
}

sub strip_tex_comment {
    my ($line) = @_;
    my @ch = split //, $line;
    my $bs = 0;
    for my $idx (0 .. $#ch) {
        if ($ch[$idx] eq '%' && ($bs % 2) == 0) {
            return (join('', @ch[0 .. $idx - 1]), 1);
        }
        $bs = ($ch[$idx] eq '\\') ? $bs + 1 : 0;
    }
    return ($line, 0);
}

sub build_tex_stream {
    my ($text) = @_;
    my @chunks;
    my @line_starts;
    my $offset = 0;
    my $prev_comment = 0;
    my $idx = 0;
    for my $raw (split_lines($text)) {
        $idx++;
        my $line = $raw;
        $line =~ s/\r\z//;
        my ($code, $had_comment) = strip_tex_comment($line);
        my $piece = $code;
        $piece =~ s/\A[ \t]+// if $prev_comment;
        push @line_starts, [ $offset, $idx ];
        if ($had_comment) {
            push @chunks, $piece;
            $offset += length($piece);
        } else {
            push @chunks, $piece . ' ';
            $offset += length($piece) + 1;
        }
        $prev_comment = $had_comment;
    }
    return (join('', @chunks), \@line_starts);
}

sub offset_to_line {
    my ($line_starts, $offset) = @_;
    my ($lo, $hi) = (0, scalar(@$line_starts) - 1);
    my $ans = 1;
    while ($lo <= $hi) {
        my $mid = int(($lo + $hi) / 2);
        if ($line_starts->[$mid][0] <= $offset) {
            $ans = $line_starts->[$mid][1];
            $lo  = $mid + 1;
        } else {
            $hi = $mid - 1;
        }
    }
    return $ans;
}

sub skip_ws_chars {
    my ($ch, $pos) = @_;
    my $n = scalar @$ch;
    while ($pos < $n && ($ch->[$pos] eq ' ' || $ch->[$pos] eq "\t" || $ch->[$pos] eq "\n" || $ch->[$pos] eq "\r")) {
        $pos++;
    }
    return $pos;
}

sub consume_balanced_chars {
    my ($ch, $pos, $open_ch, $close_ch) = @_;
    my $n = scalar @$ch;
    return (undef, $pos) if $pos >= $n || $ch->[$pos] ne $open_ch;
    my $depth       = 0;
    my $brace_depth = 0;
    my $start       = $pos + 1;
    my $i           = $pos;
    while ($i < $n) {
        my $c = $ch->[$i];
        if ($c eq '\\' && $i + 1 < $n) {
            $i += 2;
            next;
        }
        if ($open_ch eq '[') {
            if ($c eq '{') {
                $brace_depth++;
            } elsif ($c eq '}' && $brace_depth > 0) {
                $brace_depth--;
            } elsif ($brace_depth == 0) {
                if ($c eq '[') {
                    $depth++;
                } elsif ($c eq ']') {
                    $depth--;
                    if ($depth == 0) {
                        my $seg = $start <= $i - 1 ? join('', @{$ch}[$start .. $i - 1]) : '';
                        return ($seg, $i + 1);
                    }
                }
            }
        } else {
            if ($c eq $open_ch) {
                $depth++;
            } elsif ($c eq $close_ch) {
                $depth--;
                if ($depth == 0) {
                    my $seg = $start <= $i - 1 ? join('', @{$ch}[$start .. $i - 1]) : '';
                    return ($seg, $i + 1);
                }
            }
        }
        $i++;
    }
    return (undef, $pos);
}

sub extract_tex_commands {
    my ($text) = @_;
    my ($stream, $line_starts) = build_tex_stream($text);
    my (@inputs, @graphics);
    my $has_inline = ($stream =~ /\\begin\s*\{(?:tikzpicture|pgfpicture|picture)\}/) ? 1 : 0;

    my @ch = split //, $stream;
    my $n  = scalar @ch;
    my $i  = 0;
    while ($i < $n) {
        if ($ch[$i] ne '\\') {
            $i++;
            next;
        }
        my $bs_start = $i;
        while ($i < $n && $ch[$i] eq '\\') {
            $i++;
        }
        next if (($i - $bs_start) % 2) == 0;
        my $cmd_start  = $i - 1;
        my $name_start = $i;
        while ($i < $n && $ch[$i] =~ /\p{Alpha}/) {
            $i++;
        }
        my $cmd = $name_start <= $i - 1 ? join('', @ch[$name_start .. $i - 1]) : '';
        next unless $cmd eq 'input' || $cmd eq 'include' || $cmd eq 'includegraphics';
        my $pos = $i;
        if ($pos < $n && $ch[$pos] eq '*') {
            $pos++;
        }
        while (1) {
            my $p2 = skip_ws_chars(\@ch, $pos);
            if ($p2 < $n && $ch[$p2] eq '[') {
                my ($opt, $p3) = consume_balanced_chars(\@ch, $p2, '[', ']');
                last unless defined $opt;
                $pos = $p3;
            } else {
                last;
            }
        }
        my $p2 = skip_ws_chars(\@ch, $pos);
        next if $p2 >= $n || $ch[$p2] ne '{';
        my ($arg, $end_pos) = consume_balanced_chars(\@ch, $p2, '{', '}');
        next unless defined $arg;
        my $lno = offset_to_line($line_starts, $cmd_start);
        my $target = $arg;
        $target =~ s/\s+/ /g;
        $target = trim($target);
        if ($cmd eq 'input' || $cmd eq 'include') {
            push @inputs, [ $lno, $target ];
        } else {
            push @graphics, [ $lno, $target ];
        }
        $i = $end_pos;
    }
    return (\@inputs, \@graphics, $has_inline);
}

sub extract_paperlogo_targets {
    my ($text) = @_;
    my ($stream, $line_starts) = build_tex_stream($text);
    my @logos;
    my @ch = split //, $stream;
    my $n  = scalar @ch;
    my $i  = 0;
    while ($i < $n) {
        if ($ch[$i] ne '\\') {
            $i++;
            next;
        }
        my $bs_start = $i;
        while ($i < $n && $ch[$i] eq '\\') {
            $i++;
        }
        next if (($i - $bs_start) % 2) == 0;
        my $cmd_start  = $i - 1;
        my $name_start = $i;
        while ($i < $n && $ch[$i] =~ /\p{Alpha}/) {
            $i++;
        }
        my $cmd = $name_start <= $i - 1 ? join('', @ch[$name_start .. $i - 1]) : '';
        next unless $cmd eq 'paperlogo';
        my $pos = $i;
        while (1) {
            my $p2 = skip_ws_chars(\@ch, $pos);
            if ($p2 < $n && $ch[$p2] eq '[') {
                my ($opt, $p3) = consume_balanced_chars(\@ch, $p2, '[', ']');
                last unless defined $opt;
                $pos = $p3;
            } else {
                last;
            }
        }
        my $p2 = skip_ws_chars(\@ch, $pos);
        next if $p2 >= $n || $ch[$p2] ne '{';
        my ($arg, $end_pos) = consume_balanced_chars(\@ch, $p2, '{', '}');
        next unless defined $arg;
        my $target = $arg;
        $target =~ s/\s+/ /g;
        $target = trim($target);
        if ($target ne '') {
            push @logos, [ offset_to_line($line_starts, $cmd_start), $target ];
        }
        $i = $end_pos;
    }
    return @logos;
}

# ==============================================================================
# Section/owner key resolution and path normalizers
# ==============================================================================
sub build_section_key_resolver {
    my ($section_rows) = @_;
    my $main_key = $CFG{main_owner_key};
    my %exact = (
        'main.tex'        => $main_key,
        $CFG{main_tex}    => $main_key,
        'main'            => $main_key,
        '00'              => $main_key,
        '0'               => $main_key,
        '00_abstract'     => $main_key,
        '00_abstract.tex' => $main_key,
        'teaser'          => $main_key,
    );
    my @title_pairs;
    for my $row (@$section_rows) {
        my $num   = strip_ws_bt($row->{'#'} // '');
        my $fcell = strip_ws_bt($row->{file} // '');
        my $title = strip_ws_bt($row->{title} // '');
        my $key;
        if ($fcell =~ $CFG{section_file_key_re}) {
            $key = $1;
        } elsif ($num =~ /\A\d{1,2}\z/) {
            $key = sprintf('%02d', int($num));
        }
        next unless defined $key && $key ne '';
        if ($num ne '') {
            $exact{ lc($num) } = $key;
            if ($num =~ /\A\d{1,2}\z/) {
                my $ni = int($num);
                $exact{ "$ni" }                 = $key;
                $exact{ sprintf('%02d', $ni) }  = $key;
                $exact{ "§$ni" }                = $key;
                $exact{ sprintf('§%02d', $ni) } = $key;
            }
        }
        if ($fcell ne '') {
            $exact{ lc($fcell) } = $key;
            my $base = lc(posix_name($fcell));
            $exact{$base} = $key;
            my $stem = ($base =~ /\.tex\z/) ? substr($base, 0, length($base) - 4) : $base;
            $exact{$stem} = $key;
            if (index($stem, '_') >= 0) {
                my (undef, $rest) = split /_/, $stem, 2;
                $exact{$rest} = $key;
            }
        }
        if ($title ne '') {
            $exact{ lc($title) } = $key;
            push @title_pairs, [ lc($title), $key ];
        }
    }

    return sub {
        my ($section_cell) = @_;
        my $s = trim(strip_ws_bt($section_cell // ''));
        return undef if $s eq '';
        my $low = lc($s);
        return $exact{$low} if exists $exact{$low};
        if ($low =~ /\A(?:section\s+|sec\.?\s+|§\s*)?(\d{1,2})(?:[_:\s\-–—(]|\z)/) {
            return sprintf('%02d', int($1));
        }
        my %matches;
        for my $pair (@title_pairs) {
            my ($t, $k) = @$pair;
            if (index($t, $low) >= 0 || index($low, $t) >= 0) {
                $matches{$k} = 1;
            }
        }
        my @mk = keys %matches;
        return $mk[0] if @mk == 1;
        return undef;
    };
}

sub normalize_fig_file {
    my ($cell) = @_;
    my $s = trim(strip_ws_bt($cell // ''));
    return '' if $s eq '';
    $s =~ s{\A[./]+}{};
    my $figs_pfx = "$CFG{figs_dir}/";
    return $s if index($s, $figs_pfx) == 0;
    return "$CFG{manus_prefix}/$s" if index($s, $CFG{figs_rel_prefix}) == 0;
    if (index($s, '/') < 0) {
        return $figs_pfx . ($s =~ /\.tex\z/ ? $s : "$s.tex");
    }
    return $s;
}

sub normalize_source_path {
    my ($cell) = @_;
    my $s = trim(strip_ws_bt($cell // ''));
    return '' if $s eq '' || $s eq '—' || $s eq '-' || $s eq 'none' || $s eq 'n/a';
    $s =~ s{\A[./]+}{};
    return "$CFG{manus_prefix}/$s" if index($s, $CFG{srcs_rel_prefix}) == 0;
    return $s;
}

sub file_stem_and_key {
    my ($rel_path) = @_;
    my $name = posix_name($rel_path);
    my $stem;
    if ($name =~ /\.tex\z/) {
        $stem = substr($name, 0, length($name) - 4);
    } else {
        ($stem) = split /\./, $name, 2;
    }
    my $key = ($stem =~ $CFG{owner_key_re}) ? $1 : undef;
    return ($stem, $key);
}

# ==============================================================================
# Core audit checks
# ==============================================================================
sub audit_src_anchors {
    my ($root, $rel_path, $manifest, $disk_sha_cache, $require_sha) = @_;
    my (@findings, @unchecked, @cited_mates);
    my $text = safe_read_text(join_path($root, $rel_path), $root);

    my $lno = 0;
    for my $raw (split_lines($text)) {
        $lno++;
        my $line = $raw;
        $line =~ s/\r\z//;
        my @payloads;
        while ($line =~ /$HTML_SRC_RE/g) {
            push @payloads, $1;
        }
        if (!@payloads && $line =~ /$LINE_SRC_RE/) {
            push @payloads, $1;
        }
        for my $payload (@payloads) {
            my @mates_rels;
            while ($payload =~ /$MATES_PATH_RE/g) {
                push @mates_rels, $1;
            }
            next unless @mates_rels;
            my $recorded_sha = ($payload =~ /$SHA_RE/) ? lc($1) : undef;

            for my $mrel (@mates_rels) {
                if ($mrel eq '' || substr($mrel, 0, 1) eq '/' || has_dotdot_part($mrel) || index($mrel, '\\') >= 0) {
                    push @findings, "[invalid-src-path] $rel_path:$lno: unsafe $EV_ROOT path '$EV_PREFIX$mrel'";
                    next;
                }
                if (!exists $manifest->{$mrel}) {
                    push @findings,
                        "[unregistered-evidence] $rel_path:$lno: $EV_PREFIX$mrel is not registered in $CFG{manifest_path}";
                    next;
                }
                my $disk_path = join_path($root, $EV_ROOT, $mrel);
                if (!path_exists_or_symlink($disk_path)) {
                    push @findings,
                        "[missing-evidence-file] $rel_path:$lno: $EV_PREFIX$mrel is missing on disk";
                    next;
                }
                push @cited_mates, $disk_path;
                if (!exists $disk_sha_cache->{$mrel}) {
                    $disk_sha_cache->{$mrel} = sha256_file($disk_path, $root);
                }
                my $disk_sha = $disk_sha_cache->{$mrel};
                my $man_sha  = lc($manifest->{$mrel}{sha256} // '');

                if ($man_sha ne '' && $man_sha ne 'n/a' && $disk_sha ne $man_sha) {
                    push @findings,
                        "[tampered-evidence] $rel_path:$lno: $EV_PREFIX$mrel disk sha256 (" . substr($disk_sha, 0, 12) . ") "
                        . "disagrees with $CFG{manifest_path} (" . substr($man_sha, 0, 12) . ")";
                }

                if (defined $recorded_sha) {
                    if ($man_sha ne '' && $man_sha ne 'n/a' && $recorded_sha ne $man_sha) {
                        push @findings,
                            "[evidence-sha-mismatch] $rel_path:$lno: recorded sha256 (" . substr($recorded_sha, 0, 12) . ") "
                            . "!= MANIFEST.md (" . substr($man_sha, 0, 12) . ") for $EV_PREFIX$mrel — rebuild figure and demote row to draft";
                    } elsif ($recorded_sha ne $disk_sha) {
                        push @findings,
                            "[evidence-disk-sha-mismatch] $rel_path:$lno: recorded sha256 (" . substr($recorded_sha, 0, 12) . ") "
                            . "!= disk sha256 (" . substr($disk_sha, 0, 12) . ") for $EV_PREFIX$mrel";
                    }
                } elsif ($require_sha) {
                    push @unchecked, "$rel_path:$lno: $EV_PREFIX$mrel has no recorded sha256: (unchecked)";
                }
            }
        }
    }
    return (\@findings, \@unchecked, \@cited_mates);
}

sub find_rendered_graphics_for_stem {
    my ($srcs_dir, $stem) = @_;
    return () unless path_is_dir($srcs_dir);
    my @found;
    for my $ext (@GRAPHIC_EXTS) {
        my $cand = join_path($srcs_dir, $stem . $ext);
        push @found, $cand if path_exists_or_symlink($cand);
    }
    return @found;
}

sub resolve_graphic_target {
    my ($root, $target) = @_;
    my $t = $target;
    $t =~ s{\A[./]+}{};
    my $base;
    if (index($t, $CFG{srcs_rel_prefix}) == 0) {
        $base = join_path($root, $CFG{manus_prefix}, $t);
    } elsif (index($t, '/') < 0) {
        $base = join_path($root, $CFG{srcs_dir}, $t);
    } else {
        $base = join_path($root, $CFG{manus_prefix}, $t);
    }
    my $suf = lc(posix_suffix($base));
    my @candidates;
    if (grep { $_ eq $suf } @GRAPHIC_EXTS) {
        @candidates = ($base);
    } else {
        @candidates = map { $base . $_ } @GRAPHIC_EXTS;
    }
    for my $cand (@candidates) {
        if (path_exists_or_symlink($cand)) {
            ensure_regular_file($cand, $root);
            return rel_to_root($cand, $root);
        }
    }
    return undef;
}

sub check_render_yml {
    my ($root, $render_yml_path, $expected_src_path, $default_pdf_path) = @_;
    my @findings;
    my $rel_yml = rel_to_root($render_yml_path, $root);
    my $meta    = parse_flat_yml(safe_read_text($render_yml_path, $root));
    my $rec_src = lc($meta->{source_sha256} // '');
    my $rec_out = lc($meta->{output_sha256} // '');

    my $out_rel = $meta->{output} // '';
    my $out_path;
    if ($out_rel ne '') {
        my $manus_pfx = "$CFG{manus_prefix}/";
        if (index($out_rel, $manus_pfx) == 0) {
            $out_path = join_path($root, $out_rel);
        } else {
            $out_path = join_path(posix_parent($render_yml_path), $out_rel);
        }
    } else {
        $out_path = $default_pdf_path;
    }

    if ($rec_src eq '') {
        push @findings, "[render-missing-hash] $rel_yml: missing source_sha256";
    } elsif (!path_exists_or_symlink($expected_src_path)) {
        push @findings, "[missing-source] $rel_yml: source " . rel_to_root($expected_src_path, $root) . " absent";
    } else {
        my $actual_src = sha256_file($expected_src_path, $root);
        if ($rec_src ne $actual_src) {
            push @findings,
                "[render-source-hash-mismatch] $rel_yml: source_sha256 (" . substr($rec_src, 0, 12) . ") != "
                . rel_to_root($expected_src_path, $root) . " (" . substr($actual_src, 0, 12) . ")";
        }
    }

    if ($rec_out eq '') {
        push @findings, "[render-missing-hash] $rel_yml: missing output_sha256";
    } elsif (!path_exists_or_symlink($out_path)) {
        push @findings, "[missing-render] $rel_yml: rendered output " . rel_to_root($out_path, $root) . " absent";
    } else {
        my $actual_out = sha256_file($out_path, $root);
        if ($rec_out ne $actual_out) {
            push @findings,
                "[render-output-hash-mismatch] $rel_yml: output_sha256 (" . substr($rec_out, 0, 12) . ") != "
                . rel_to_root($out_path, $root) . " (" . substr($actual_out, 0, 12) . ")";
        }
    }
    return @findings;
}

sub run_audit {
    my ($root, $no_pdf_check) = @_;
    $no_pdf_check //= 0;
    my $outline_path = join_path($root, $CFG{outline_path});
    if (!path_exists_or_symlink($outline_path)) {
        die "$CFG{outline_path} is absent ($CFG{outline_missing_hint})\n";
    }

    my $outline_text = safe_read_text($outline_path, $root);
    my ($section_rows, $figure_rows) = parse_outline($outline_text);
    my $resolve_section_key = build_section_key_resolver($section_rows);
    my $manifest            = parse_manifest($root);
    my $visual_style        = parse_visual_style($root);
    my %disk_sha_cache;

    my $figs_dir = join_path($root, $CFG{figs_dir});
    my $srcs_dir = join_path($root, $CFG{srcs_dir});

    my $self_rp        = realpath(fs_path($0));
    my $fig_check_path = defined($self_rp)
        ? join_path(dirname(dec_utf8($self_rp)), $CFG{fig_check_script})
        : undef;

    my (@findings, @unchecked_notes, @info_notes, @row_reports, @pdf_warnings, @pdf_degraded);
    my (%audited_src_files, %superseded_src_files);
    my (%planned_files, %planned_stems, %mates_origin_stems);

    my $slide_ext      = $CFG{slide_source_ext};
    my $slide_src_suf  = $CFG{slide_sources_suffix};
    my $render_yml_suf = $CFG{render_meta_suffix};
    my $render_def_ext = $CFG{render_default_ext};
    my $legacy_exts    = $CFG{legacy_source_exts};
    my $render_exts    = $CFG{render_yml_exts};

    for my $row (@$figure_rows) {
        my $fid          = strip_ws_bt($row->{id} // '') || '?';
        my $file_rel     = normalize_fig_file($row->{file} // '');
        my $section_cell = trim($row->{section} // '');
        my $source_rel   = normalize_source_path($row->{source} // '');
        my $status       = lc(strip_ws_bt($row->{status} // ''));
        my @row_issues;
        my @row_cited_mates;
        my @row_pdf_rels;
        my $render_target_w;

        if ($file_rel eq '') {
            my $issue = "[missing-outline-file] $fid: empty File column in $CFG{outline_path}";
            push @findings, $issue;
            push @row_reports, [ $fid, '(empty)', $status, [$issue] ];
            next;
        }

        my ($stem, $actual_key) = file_stem_and_key($file_rel);
        $planned_files{$file_rel} = $row;
        $planned_stems{$stem}     = $row;

        # 1. Section key check
        my $expected_key = $resolve_section_key->($section_cell);
        if (!defined $expected_key) {
            push @row_issues,
                "[unknown-section] $fid ($file_rel): Section '$section_cell' did not resolve to a section key";
        } elsif (!defined($actual_key) || $actual_key ne $expected_key) {
            push @row_issues,
                "[section-key-mismatch] $fid ($file_rel): key '" . ($actual_key // '?') . "' != "
                . "expected '$expected_key' for Section '$section_cell'";
        }

        # 2. Figure .tex file & source checks when status != planned
        my $fig_path   = join_path($root, $file_rel);
        my $fig_exists = path_exists_or_symlink($fig_path);
        my $has_inline_drawing = 0;
        if ($fig_exists) {
            my $fig_text = safe_read_text($fig_path, $root);
            my (undef, $fig_graphics, $inline_flag) = extract_tex_commands($fig_text);
            $has_inline_drawing = $inline_flag;
            my ($f_src_issues, undef, $f_mates) = audit_src_anchors($root, $file_rel, $manifest, \%disk_sha_cache, 0);
            push @row_issues,      @$f_src_issues;
            push @row_cited_mates, @$f_mates;
            $audited_src_files{$file_rel} = 1;
            if (!@$fig_graphics && !$has_inline_drawing && $status ne 'planned') {
                push @row_issues, "[figure-without-graphic] $fid ($file_rel): no \\includegraphics or inline drawing";
            }
            for my $g (@$fig_graphics) {
                my ($g_lno, $g_target) = @$g;
                my $resolved_g = resolve_graphic_target($root, $g_target);
                if (!defined $resolved_g) {
                    push @row_issues,
                        "[missing-render] $fid ($file_rel:$g_lno): graphic '$g_target' not found under $CFG{srcs_dir}/";
                } else {
                    if ($resolved_g =~ /\.pdf\z/i && index($resolved_g, "$CFG{srcs_dir}/") == 0) {
                        push @row_pdf_rels, $resolved_g;
                    }
                    my $g_stem = posix_stem($resolved_g);
                    if ($g_stem ne $stem) {
                        push @row_issues,
                            "[graphic-name-mismatch] $fid ($file_rel:$g_lno): includes '$resolved_g' "
                            . "whose stem '$g_stem' != figure stem '$stem'";
                    }
                }
            }
        } elsif ($status ne 'planned') {
            push @row_issues, "[missing-file] $fid: $file_rel absent on disk (status: $status)";
        }

        # 3. Source checks
        if (index($source_rel, $EV_PREFIX) == 0) {
            my $mates_key = substr($source_rel, length($EV_PREFIX));
            $mates_origin_stems{$stem} = 1;
            if (!exists $manifest->{$mates_key}) {
                push @row_issues,
                    "[unregistered-mates-source] $fid: $source_rel is not in $CFG{manifest_path}";
            } else {
                my $mpath = join_path($root, $source_rel);
                if (!path_exists_or_symlink($mpath)) {
                    if ($status ne 'planned') {
                        push @row_issues, "[missing-source] $fid: $source_rel absent on disk";
                    }
                } else {
                    push @row_cited_mates, $mpath;
                    if (!exists $disk_sha_cache{$mates_key}) {
                        $disk_sha_cache{$mates_key} = sha256_file($mpath, $root);
                    }
                    my $man_sha = lc($manifest->{$mates_key}{sha256} // '');
                    if ($man_sha ne '' && $man_sha ne 'n/a' && $disk_sha_cache{$mates_key} ne $man_sha) {
                        push @row_issues,
                            "[tampered-evidence] $fid: $source_rel disk sha256 != $CFG{manifest_path}";
                    }
                }
            }
        } elsif ($source_rel ne '') {
            my $src_path   = join_path($root, $source_rel);
            my $src_exists = path_exists_or_symlink($src_path);
            if (index($source_rel, "$CFG{srcs_dir}/") == 0) {
                my ($src_stem) = split /\./, posix_name($source_rel), 2;
                if ($src_stem ne $stem) {
                    push @row_issues,
                        "[source-name-mismatch] $fid: Source '$source_rel' stem '$src_stem' != '$stem'";
                }
            }
            if (!$src_exists && $status ne 'planned') {
                push @row_issues, "[missing-source] $fid: $source_rel absent on disk (status: $status)";
            }

            # PPTX pipeline checks
            if (endswith_any($source_rel, [$slide_ext])) {
                for my $ext (@$legacy_exts) {
                    $superseded_src_files{ lc("$CFG{srcs_dir}/$stem$ext") } = 1;
                }
                if ($status ne 'planned' || $src_exists) {
                    my $sources_md = join_path($srcs_dir, $stem . $slide_src_suf);
                    my $render_yml = join_path($srcs_dir, $stem . $render_yml_suf);
                    my $pdf_path   = join_path($srcs_dir, $stem . $render_def_ext);
                    if (!path_exists_or_symlink($sources_md)) {
                        push @row_issues,
                            "[missing-pptx-companion] $fid: $CFG{srcs_dir}/$stem$slide_src_suf is missing";
                    } else {
                        my $s_rel = rel_to_root($sources_md, $root);
                        my ($s_issues, $s_unchk, $s_mates) = audit_src_anchors($root, $s_rel, $manifest, \%disk_sha_cache, 1);
                        push @row_issues,      @$s_issues;
                        push @unchecked_notes, @$s_unchk;
                        push @row_cited_mates, @$s_mates;
                        $audited_src_files{$s_rel} = 1;
                    }
                    if (!path_exists_or_symlink($render_yml)) {
                        push @row_issues,
                            "[missing-pptx-companion] $fid: $CFG{srcs_dir}/$stem$render_yml_suf is missing";
                    } else {
                        my $ym = parse_flat_yml(safe_read_text($render_yml, $root));
                        if (defined $ym->{target_width_pt} && $ym->{target_width_pt} =~ /\A[0-9]+(?:\.[0-9]+)?\z/) {
                            $render_target_w = $ym->{target_width_pt} + 0.0;
                        }
                        push @row_issues, check_render_yml($root, $render_yml, $src_path, $pdf_path);
                        my $sup_raw = $ym->{superseded_source} // '';
                        my $sup_sha = lc($ym->{superseded_source_sha256} // '');
                        if ($sup_raw ne '' && $sup_sha ne '') {
                            my $sup_norm = $sup_raw;
                            $sup_norm =~ s{\A(?:\./)+}{};
                            if ($sup_norm ne '' && substr($sup_norm, 0, 1) ne '/' && !has_dotdot_part($sup_norm) && index($sup_norm, '\\') < 0) {
                                my $sup_path = (index($sup_norm, '/') >= 0)
                                    ? join_path($root, $sup_norm)
                                    : join_path(posix_parent($render_yml), $sup_norm);
                                if (path_exists_or_symlink($sup_path)) {
                                    my $sup_resolved = ensure_regular_file($sup_path, $root);
                                    $superseded_src_files{ lc(rel_to_root($sup_resolved, $root)) } = 1;
                                    $superseded_src_files{ lc(rel_to_root($sup_path, $root)) } = 1;
                                    my $actual_sup_sha = sha256_file($sup_path, $root);
                                    if ($actual_sup_sha ne $sup_sha) {
                                        push @info_notes,
                                            "superseded reference $sup_raw was modified while outline Source is $source_rel";
                                    }
                                }
                            }
                        }
                    }
                }
            }
            # Local editable .html / .py / .tex / .drawio source checks
            elsif (endswith_any($source_rel, $legacy_exts)) {
                my $leftover_pptx  = join_path($srcs_dir, $stem . $slide_ext);
                my $sources_md     = join_path($srcs_dir, $stem . $slide_src_suf);
                my $render_yml     = join_path($srcs_dir, $stem . $render_yml_suf);
                my $pdf_path       = join_path($srcs_dir, $stem . $render_def_ext);
                my $has_leftover   = path_exists_or_symlink($leftover_pptx);
                my $has_render_yml = path_exists_or_symlink($render_yml);
                my $ym;
                if ($has_render_yml && ($has_leftover || endswith_any($source_rel, $render_exts))) {
                    $ym = parse_flat_yml(safe_read_text($render_yml, $root));
                }
                my $rec_pptx_sha           = defined($ym) ? lc($ym->{pptx_sha256} // '') : '';
                my $rec_pptx_src           = defined($ym) ? lc($ym->{pptx_source_sha256} // '') : '';
                my $is_managed_companion   = ($has_leftover && $rec_pptx_sha ne '') ? 1 : 0;
                my $has_unmanaged_leftover = ($has_leftover && !$is_managed_companion) ? 1 : 0;

                if ($is_managed_companion) {
                    my $actual_pptx_sha = sha256_file($leftover_pptx, $root);
                    if ($actual_pptx_sha ne $rec_pptx_sha) {
                        push @row_issues,
                            "[pptx-edited-pending-adopt] $fid: $CFG{srcs_dir}/$stem$slide_ext was edited since export "
                            . "(run stage-figs-designer adopt-pptx $fid to promote, or stage-figs-designer pptx $fid to overwrite)";
                    } elsif ($src_exists && $rec_pptx_src ne '') {
                        my $actual_src_sha = sha256_file($src_path, $root);
                        if ($actual_src_sha ne $rec_pptx_src) {
                            push @row_issues,
                                "[pptx-export-stale] $fid: $CFG{srcs_dir}/$stem$slide_ext is stale after $source_rel changed "
                                . "(run stage-figs-designer pptx $fid to refresh)";
                        }
                    }
                } elsif ($has_unmanaged_leftover) {
                    push @row_issues,
                        "[leftover-pptx] $fid: legacy source $source_rel has leftover $CFG{srcs_dir}/$stem$slide_ext";
                }
                if ($src_exists) {
                    my ($s_issues, $s_unchk, $s_mates) = audit_src_anchors($root, $source_rel, $manifest, \%disk_sha_cache, 1);
                    push @row_issues,      @$s_issues;
                    push @unchecked_notes, @$s_unchk;
                    push @row_cited_mates, @$s_mates;
                    $audited_src_files{$source_rel} = 1;
                }
                if (path_exists_or_symlink($sources_md)) {
                    my $s_rel = rel_to_root($sources_md, $root);
                    if (!$audited_src_files{$s_rel}) {
                        my ($s_issues, $s_unchk, $s_mates) = audit_src_anchors($root, $s_rel, $manifest, \%disk_sha_cache, 1);
                        push @row_issues,      @$s_issues;
                        push @unchecked_notes, @$s_unchk;
                        push @row_cited_mates, @$s_mates;
                        $audited_src_files{$s_rel} = 1;
                    }
                }
                if (endswith_any($source_rel, $render_exts) && !$has_unmanaged_leftover) {
                    if ($has_render_yml) {
                        if (defined $ym->{target_width_pt} && $ym->{target_width_pt} =~ /\A[0-9]+(?:\.[0-9]+)?\z/) {
                            $render_target_w = $ym->{target_width_pt} + 0.0;
                        }
                        push @row_issues, check_render_yml($root, $render_yml, $src_path, $pdf_path);
                    } elsif ($source_rel =~ /\.html\z/i && $status eq 'final') {
                        push @row_issues,
                            "[missing-render-yml] $fid: $CFG{srcs_dir}/$stem$render_yml_suf is missing for final HTML figure";
                    }
                }
                if (($status eq 'draft' || $status eq 'final') && !$has_inline_drawing) {
                    my @rendered = find_rendered_graphics_for_stem($srcs_dir, $stem);
                    if (!@rendered) {
                        push @row_issues,
                            "[missing-render] $fid: no rendered graphic under $CFG{srcs_dir}/$stem.* (status: $status)";
                    }
                }
            }
        } elsif ($status ne 'planned') {
            push @row_issues, "[missing-source] $fid: empty Source column (status: $status)";
        }

        # 3b. Integrated PDF print-quality & strays check via sibling fig_check.pl
        if (!$no_pdf_check && ($status eq 'draft' || $status eq 'final')) {
            if (!@row_pdf_rels) {
                my $cand_pdf = join_path($srcs_dir, $stem . $render_def_ext);
                if (path_exists_or_symlink($cand_pdf)) {
                    ensure_regular_file($cand_pdf, $root);
                    push @row_pdf_rels, rel_to_root($cand_pdf, $root);
                }
            }
            my %pdf_seen;
            @row_pdf_rels = grep { !$pdf_seen{$_}++ } @row_pdf_rels;

            if (@row_pdf_rels) {
                if (!defined($fig_check_path) || !path_exists_or_symlink($fig_check_path)) {
                    push @pdf_degraded, "sibling $CFG{fig_check_script} not found — PDF quality checks skipped";
                } else {
                    # Collect non-binary, non-graphic cited mates/ files for strays check
                    my %m_seen;
                    my @text_mates;
                    for my $mp (@row_cited_mates) {
                        next if $m_seen{$mp}++;
                        next unless path_exists_or_symlink($mp);
                        next if endswith_any(lc($mp), \@GRAPHIC_EXTS);
                        next if is_binary_file($mp, $root);
                        push @text_mates, $mp;
                    }

                    my $target_w = $visual_style->{plan_widths}{ lc($fid) }
                        // $visual_style->{plan_widths}{ lc($stem) }
                        // $render_target_w;
                    my $floor_pt = $visual_style->{floor_pt};

                    for my $pdf_rel (@row_pdf_rels) {
                        my $pdf_abs = join_path($root, $pdf_rel);
                        my @fc_cmd = ($^X, $fig_check_path, $pdf_abs, '--quiet');
                        push @fc_cmd, '--width', "$target_w" if defined $target_w;
                        push @fc_cmd, '--floor', "$floor_pt" if defined $floor_pt;
                        if (@text_mates) {
                            push @fc_cmd, '--strays', '--sources', @text_mates;
                            push @fc_cmd, $fig_path if $fig_exists;
                        } else {
                            push @fc_cmd, '--no-strays';
                        }

                        my ($fc_rc, $fc_out, $fc_err) = run_cmd(\@fc_cmd, timeout => 60);
                        my $parsed_err = 0;
                        for my $line (split_lines($fc_out)) {
                            if ($line =~ /\A\s*ERROR\s+\[([^\]]+)\]\s*(.*)\z/) {
                                push @row_issues, "[$1] $fid ($pdf_rel): $2";
                                $parsed_err = 1;
                            } elsif ($line =~ /\A\s*WARN\s+\[([^\]]+)\]\s*(.*)\z/) {
                                push @pdf_warnings, "[$1] $fid ($pdf_rel): $2";
                            } elsif ($line =~ /\A\s*DEGRADED:\s*(.*)\z/) {
                                push @pdf_degraded, $1;
                            }
                        }
                        if ($fc_rc == 2 && !$parsed_err) {
                            push @row_issues, "[fig-check] $fid ($pdf_rel): fig_check.pl reported hard findings";
                        } elsif ($fc_rc == 1) {
                            push @row_issues, "[fig-check-error] $fid ($pdf_rel): " . trim($fc_err || $fc_out || 'fig_check.pl failed');
                        }
                    }
                }
            }
        }

        push @findings,    @row_issues;
        push @row_reports, [ $fid, $file_rel, $status, \@row_issues ];
    }

    # 4. Scan disk manus/figs/*.tex for unplanned figure files
    my @disk_fig_tex;
    if (path_exists_or_symlink($figs_dir)) {
        die "not a directory: $CFG{figs_dir}\n" unless path_is_dir($figs_dir);
        for my $name (list_dir_sorted($figs_dir)) {
            next if substr($name, 0, 1) eq '.' || $name !~ /\.tex\z/;
            my $p = join_path($figs_dir, $name);
            next if path_is_dir($p);
            ensure_regular_file($p, $root);
            my $rel = rel_to_root($p, $root);
            push @disk_fig_tex, $rel;
            if (!exists $planned_files{$rel}) {
                push @findings, "[unplanned-figure-file] $rel: present on disk with no row in $CFG{outline_path}";
            }
            if (!$audited_src_files{$rel}) {
                my ($f_issues) = audit_src_anchors($root, $rel, $manifest, \%disk_sha_cache, 0);
                push @findings, @$f_issues;
                $audited_src_files{$rel} = 1;
            }
        }
    }

    # Collect \paperlogo{...} graphic stems from manus/main.tex so header-logo
    # assets under manus/figs/srcs/ are not flagged as orphan/unplanned figures.
    my %paperlogo_stems;
    my $main_tex = join_path($root, $CFG{main_tex});
    if (path_exists_or_symlink($main_tex)) {
        ensure_regular_file($main_tex, $root);
        my $main_text = safe_read_text($main_tex, $root);
        for my $lg (extract_paperlogo_targets($main_text)) {
            my (undef, $target) = @$lg;
            my $t = $target;
            $t =~ s{\A[./]+}{};
            my $base = posix_name($t);
            my ($lstem) = split /\./, $base, 2;
            $paperlogo_stems{$lstem} = 1 if defined($lstem) && $lstem ne '';
            my $resolved = resolve_graphic_target($root, $target);
            if (defined $resolved) {
                my ($rstem) = split /\./, posix_name($resolved), 2;
                $paperlogo_stems{$rstem} = 1 if defined($rstem) && $rstem ne '';
            }
        }
    }

    # 5. Scan disk manus/figs/srcs/ for orphan graphics and unaudited source maps
    my @disk_graphics;
    my %disk_editables_by_stem;
    if (path_exists_or_symlink($srcs_dir)) {
        die "not a directory: $CFG{srcs_dir}\n" unless path_is_dir($srcs_dir);
        my @entries = list_dir_sorted($srcs_dir);
        for my $name (@entries) {
            next if substr($name, 0, 1) eq '.';
            my $p = join_path($srcs_dir, $name);
            next if path_is_dir($p);
            ensure_regular_file($p, $root);
            my $low = lc($name);
            my ($stem) = split /\./, $name, 2;
            if (endswith_any($low, \@EDITABLE_EXTS)) {
                $disk_editables_by_stem{$stem} = 1;
            }
        }

        my %manifest_basenames = map { posix_name($_) => 1 } keys %$manifest;
        for my $name (@entries) {
            next if substr($name, 0, 1) eq '.';
            my $p = join_path($srcs_dir, $name);
            next if path_is_dir($p);
            my $rel = rel_to_root($p, $root);
            my $low = lc($name);
            my ($stem) = split /\./, $name, 2;

            if ((endswith_any($low, [$slide_src_suf]) || endswith_any($low, $legacy_exts))
                && !$audited_src_files{$rel}
                && !$superseded_src_files{ lc($rel) })
            {
                my ($s_issues, $s_unchk) = audit_src_anchors($root, $rel, $manifest, \%disk_sha_cache, 1);
                push @findings,        @$s_issues;
                push @unchecked_notes, @$s_unchk;
                $audited_src_files{$rel} = 1;
            }

            if (endswith_any($low, \@GRAPHIC_EXTS)) {
                push @disk_graphics, $rel;
                next if $paperlogo_stems{$stem};
                my $has_local_origin = $disk_editables_by_stem{$stem} ? 1 : 0;
                my $has_mates_origin = ($mates_origin_stems{$stem} || $manifest_basenames{$name}) ? 1 : 0;
                if (!$has_local_origin && !$has_mates_origin) {
                    push @findings,
                        "[orphan-graphic] $rel: no local editable source ($stem.{pptx,html,py,tex,drawio}) "
                        . "and no registered $CFG{manifest_path} origin";
                }
                if (!exists $planned_stems{$stem}) {
                    push @findings,
                        "[unplanned-graphic] $rel: stem '$stem' has no row in $CFG{outline_path}";
                }
            }
        }
    }

    # 6. Scan manus/main.tex and manus/secs/*.tex for unplanned \input{figs/...} and \includegraphics
    my @scan_tex;
    if (path_exists_or_symlink($main_tex)) {
        push @scan_tex, [ $CFG{main_tex}, $CFG{main_owner_key} ];
    }
    my $secs_dir = join_path($root, $CFG{secs_dir});
    if (path_exists_or_symlink($secs_dir)) {
        die "not a directory: $CFG{secs_dir}\n" unless path_is_dir($secs_dir);
        for my $name (list_dir_sorted($secs_dir)) {
            next if substr($name, 0, 1) eq '.' || $name !~ /\.tex\z/;
            my $p = join_path($secs_dir, $name);
            next if path_is_dir($p);
            ensure_regular_file($p, $root);
            my $ik = ($name =~ $CFG{owner_key_re}) ? $1 : undef;
            push @scan_tex, [ rel_to_root($p, $root), $ik ];
        }
    }

    my $figs_pfx     = "$CFG{figs_dir}/";
    my $manus_pfx    = "$CFG{manus_prefix}/";
    for my $item (@scan_tex) {
        my ($rel, $includer_key) = @$item;
        my $text = safe_read_text(join_path($root, $rel), $root);
        my ($inputs, $graphics) = extract_tex_commands($text);
        for my $inp (@$inputs) {
            my ($lno, $target) = @$inp;
            my $t = $target;
            $t =~ s{\A[./]+}{};
            next unless index($t, $CFG{figs_rel_prefix}) == 0 || index($t, $figs_pfx) == 0;
            my $norm_fig = (index($t, $manus_pfx) == 0) ? $t : "$manus_pfx$t";
            $norm_fig .= '.tex' unless $norm_fig =~ /\.tex\z/;
            if (!exists $planned_files{$norm_fig}) {
                push @findings,
                    "[unplanned-input] $rel:$lno: \\input{$target} has no row in $CFG{outline_path}";
            }
            my (undef, $tgt_key) = file_stem_and_key($norm_fig);
            if (defined($includer_key) && $includer_key ne '' && defined($tgt_key) && $tgt_key ne '' && $tgt_key ne $includer_key) {
                push @findings,
                    "[includer-key-mismatch] $rel:$lno: \\input{$target} has key '$tgt_key', "
                    . "expected includer key '$includer_key'";
            }
        }

        for my $gr (@$graphics) {
            my ($lno, $target) = @$gr;
            my $t = $target;
            $t =~ s{\A[./]+}{};
            my $base = posix_name($t);
            my ($stem) = split /\./, $base, 2;
            if (!exists $planned_stems{$stem}) {
                push @findings,
                    "[unplanned-includegraphics] $rel:$lno: \\includegraphics{$target} has no row in $CFG{outline_path}";
            }
            my $gk = ($stem =~ $CFG{owner_key_re}) ? $1 : undef;
            if (defined($includer_key) && $includer_key ne '' && defined($gk) && $gk ne '' && $gk ne $includer_key) {
                push @findings,
                    "[includer-key-mismatch] $rel:$lno: \\includegraphics{$target} has key '$gk', "
                    . "expected includer key '$includer_key'";
            }
        }
    }

    # Deduplicate while keeping deterministic sorted order
    my %f_seen;
    @findings = sort grep { !$f_seen{$_}++ } @findings;
    my %u_seen;
    @unchecked_notes = sort grep { !$u_seen{$_}++ } @unchecked_notes;
    my %n_seen;
    @info_notes = sort grep { !$n_seen{$_}++ } @info_notes;
    my %w_seen;
    @pdf_warnings = sort grep { !$w_seen{$_}++ } @pdf_warnings;
    my %d_seen;
    @pdf_degraded = grep { !$d_seen{$_}++ } @pdf_degraded;

    print "# Figure Audit\n";
    printf "Summary: %d outline row(s), %d %s/*.tex, %d graphic(s) in %s/, %d finding(s), %d unchecked src line(s)\n",
        scalar(@$figure_rows), scalar(@disk_fig_tex), $CFG{figs_dir},
        scalar(@disk_graphics), $CFG{srcs_dir},
        scalar(@findings), scalar(@unchecked_notes);

    print "\n## Outline rows\n";
    if (!@row_reports) {
        print "(none)\n";
    } else {
        for my $rr (@row_reports) {
            my ($fid, $file_rel, $status, $r_issues) = @$rr;
            my $verdict = @$r_issues ? scalar(@$r_issues) . ' issue(s)' : 'ok';
            printf "- %s: %s (status: %s) -> %s\n", $fid, $file_rel, ($status ne '' ? $status : '?'), $verdict;
        }
    }

    print "\n## Findings\n";
    if (!@findings) {
        print "(none)\n";
    } else {
        for my $item (@findings) {
            print "- $item\n";
        }
    }

    if (@pdf_warnings) {
        print "\n## Warnings\n";
        for my $item (@pdf_warnings) {
            print "- WARN: $item\n";
        }
    }

    if (@pdf_degraded) {
        print "\n## Degraded checks\n";
        for my $item (@pdf_degraded) {
            print "- DEGRADED: $item\n";
        }
    }

    if (@unchecked_notes) {
        print "\n## Unchecked src entries (no sha256 recorded)\n";
        for my $item (@unchecked_notes) {
            print "- $item\n";
        }
    }

    if (@info_notes) {
        print "\n## Notes\n";
        for my $item (@info_notes) {
            print "- note: $item\n";
        }
    }

    return @findings ? 2 : 0;
}

sub print_usage {
    my ($fh) = @_;
    print {$fh} "usage: $CFG{prog_name} [-h] [--no-pdf-check]\n\n"
        . "Read-only audit of $CFG{outline_path} Figures against $CFG{figs_dir}/, $CFG{srcs_dir}/,\n"
        . "$CFG{manifest_path}, manuscript includes, and rendered PDF print quality (fig_check.pl).\n\n"
        . "options:\n"
        . "  -h, --help      show this help message and exit\n"
        . "  --no-pdf-check  skip sibling fig_check.pl PDF print-quality and strays checks\n";
}

sub main {
    my @argv = map { dec_utf8($_) } @_;
    my ($help, $no_pdf_check) = (0, 0);
    my $ok = GetOptionsFromArray(
        \@argv,
        'h|help'       => \$help,
        'no-pdf-check' => \$no_pdf_check,
    );
    if (!$ok) {
        print_usage(\*STDERR);
        return 2;
    }
    if ($help) {
        print_usage(\*STDOUT);
        return 0;
    }
    if (@argv) {
        print STDERR "$CFG{prog_name}: error: unrecognized arguments: " . join(' ', @argv) . "\n";
        return 2;
    }

    my $root_raw = realpath(getcwd());
    if (!defined $root_raw) {
        print STDERR "error: cannot resolve current directory: $!\n";
        return 1;
    }
    my $root = dec_utf8($root_raw);
    if (!path_is_dir(join_path($root, $CFG{root_marker_dir}))) {
        print STDERR "error: run from the $CFG{root_label} ($CFG{root_marker_dir}/ absent)\n";
        return 1;
    }

    my $rc;
    my $ok_run = eval {
        $rc = run_audit($root, $no_pdf_check);
        1;
    };
    if (!$ok_run) {
        my $err = $@ || 'unknown error';
        $err =~ s/\s+\z//;
        print STDERR "error: $err\n";
        return 1;
    }
    return $rc;
}

exit(main(@ARGV));
