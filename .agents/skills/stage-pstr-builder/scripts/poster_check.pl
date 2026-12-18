#!/usr/bin/env perl
# Deterministic provenance, source, physical-size, and legibility checks for a STAGE poster.
#
# Run from the paper root. Strictly read-only on repository files.
#
# Usage:
#   poster_check.pl [--cycle <cycle>] [--pdf <path>]
#
# Checks:
#   1. cycls/<cycle>/poster/POSTER_PLAN.md:
#      size:, orientation:, size_confirmed:, and ## Evidence sha256 vs mates/MANIFEST.md AND disk.
#   2. cycls/<cycle>/poster/poster.tex:
#      zero typeset \todo{, % src: comments above content numbers, and referenced
#      manus/figs/srcs/ graphics existing in any supported extension (.pdf/.png/.jpg/.jpeg/.eps).
#   3. Compiled PDF (default wkdrs/builds/poster/poster.pdf):
#      pdfinfo (1 page, width/height within 1.0 mm of confirmed size) and pdftotext -bbox
#      parsed in Perl (prints 10 smallest words & exact pt heights against
#      references/poster-layout.md floors; never dumps raw XML). Degrades gracefully
#      if pdfinfo or pdftotext is not installed.
#
# Exit codes: 0 = clean/ok, 2 = findings/violations, 1 = error.

use strict;
use warnings;
use utf8;

use Cwd qw(getcwd realpath);
use Digest::SHA ();
use Encode qw(decode encode FB_DEFAULT);
use Fcntl qw(S_ISREG O_RDONLY O_NONBLOCK);
use File::Spec ();
use Getopt::Long qw(GetOptionsFromArray :config no_ignore_case bundling);
use IPC::Open3 qw(open3);
use Symbol qw(gensym);

binmode(STDOUT, ':encoding(UTF-8)');
binmode(STDERR, ':encoding(UTF-8)');

my $PROG = 'poster_check.pl';

my @SUPPORTED_GRAPHIC_EXTS = ('.pdf', '.png', '.jpg', '.jpeg', '.eps');
my %SUPPORTED_GRAPHIC_EXT_SET = map { $_ => 1 } @SUPPORTED_GRAPHIC_EXTS;

# Standard poster sheet sizes in mm (portrait: short x long).
my @NAMED_SIZES_MM = (
    [ 'a0',       841.0,       1189.0 ],
    [ 'a1',       594.0,        841.0 ],
    [ 'a2',       420.0,        594.0 ],
    [ 'a3',       297.0,        420.0 ],
    [ 'a4',       210.0,        297.0 ],
    [ 'us large', 36.0 * 25.4,  48.0 * 25.4 ],
    [ 'us-large', 36.0 * 25.4,  48.0 * 25.4 ],
    [ 'us_large', 36.0 * 25.4,  48.0 * 25.4 ],
);

# Point-size floors from references/poster-layout.md §3.
my $FLOOR_SMALLEST_PT = 20.0;
my $FLOOR_BODY_PT     = 24.0;
my $FLOOR_HEADER_PT   = 36.0;
my $FLOOR_TITLE_PT    = 72.0;

my $MATES_PATH_RE = qr/mates\/([^\s#>,;`'"()|]+)/;
my $SHA_FIELD_RE  = qr/\bsha256:\s*([0-9a-fA-F]{64}|n\/a|[^\s,;)|]+)/i;
my $HEX64_RE      = qr/\b([0-9a-fA-F]{64})\b/;

my $NUM_RE = qr/(?:(?<![A-Za-z0-9_.)}\]–—-])[+-])?(?:\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?)(?:[eE][+-]?\d+)?/;

my %LAYOUT_1ARG_CMDS = map { $_ => 1 } (
    'column', 'subcolumn', 'vspace', 'hspace', 'scalebox',
    'includegraphics', 'qrcode', 'url', 'nolinkurl',
    'label', 'ref', 'eqref', 'autoref', 'figref', 'tabref', 'eqnref', 'algref', 'cref', 'Cref',
    'nocite', 'color', 'pagecolor', 'colorlet', 'input', 'include',
    'begin', 'end', 'usetheme', 'usecolorstyle', 'usebackgroundstyle',
    'usetitlestyle', 'useblockstyle', 'useinnerblockstyle', 'usenotestyle',
);

my %LAYOUT_2ARG_CMDS = map { $_ => 1 } (
    'fontsize', 'setlength', 'addtolength', 'resizebox', 'raisebox', 'rule',
);

my $TEX_DIMEN_RE = qr/[+-]?(?:\d+(?:\.\d+)?|\.\d+)\s*(?:pt|pc|in|bp|cm|mm|dd|cc|sp|em|ex|\\(?:linewidth|textwidth|textheight|paperwidth|paperheight|colwidth|columnsep|baselineskip))\b/;

# ==============================================================================
# Low-level path, I/O, subprocess, and formatting helpers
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

sub resolve_lexical_abs {
    my ($path) = @_;
    my $fs = fs_path($path);
    my $rp = realpath($fs);
    return dec_utf8($rp) if defined $rp;

    # Normalize lexical path by resolving deepest existing ancestor
    my @segs;
    for my $s (split m{/}, $path) {
        next if $s eq '' || $s eq '.';
        if ($s eq '..') {
            pop @segs if @segs;
        } else {
            push @segs, $s;
        }
    }
    my @tail;
    while (@segs) {
        my $prefix = '/' . join('/', @segs);
        my $prp = realpath(fs_path($prefix));
        if (defined $prp) {
            my $base = dec_utf8($prp);
            return @tail ? join_path($base, @tail) : $base;
        }
        unshift @tail, pop @segs;
    }
    return '/' . join('/', @tail);
}

sub posix_name {
    my ($p) = @_;
    return '' unless defined $p;
    $p =~ s{/+\z}{};
    return '' if $p eq '';
    return $p =~ m{([^/]+)\z} ? $1 : '';
}

sub posix_suffix {
    my ($p) = @_;
    my $name = posix_name($p);
    return '' if $name eq '' || $name =~ /\A\.+\z/;
    return ($name =~ /(\.[^.]+)\z/ && $-[1] > 0) ? $1 : '';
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
    return decode('UTF-8', safe_read_bytes($path, $root), FB_DEFAULT);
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

sub find_in_path {
    my ($cmd) = @_;
    my $path_env = defined $ENV{PATH} ? $ENV{PATH} : '';
    return undef if $path_env eq '';
    for my $dir (split /:/, $path_env, -1) {
        $dir = '.' if $dir eq '';
        my $cand = File::Spec->catfile($dir, $cmd);
        my $fs = fs_path($cand);
        return $cand if -f $fs && -x $fs;
    }
    return undef;
}

sub run_cmd {
    my ($cmd, %opts) = @_;
    my $timeout = $opts{timeout} // 30;
    my $orig_cwd;
    if (defined $opts{cwd}) {
        $orig_cwd = getcwd();
        chdir(fs_path($opts{cwd})) or die "cannot chdir to $opts{cwd}: $!\n";
    }
    local %ENV = %{ $opts{env} } if defined $opts{env};
    my ($in, $out);
    my $err = gensym();
    my @fs_cmd = map { fs_path($_) } @$cmd;
    my $pid = eval { open3($in, $out, $err, @fs_cmd) };
    my $open_err = $@;
    if (defined $orig_cwd) {
        chdir($orig_cwd);
    }
    die $open_err if $open_err;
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

# ==============================================================================
# YAML, frontmatter, manifest, and dimension parsers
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

sub parse_frontmatter {
    my ($text) = @_;
    my @lines = split_lines($text);
    return undef unless @lines;
    my $first = $lines[0];
    $first =~ s/[ \t\r]+\z//;
    return undef unless $first eq '---';
    my %fields;
    for my $i (1 .. $#lines) {
        my $line = $lines[$i];
        $line =~ s/\r\z//;
        my $chk = $line;
        $chk =~ s/[ \t]+\z//;
        return \%fields if $chk eq '---';
        if ($line =~ /\A([A-Za-z0-9_-]+):\s*(.*)\z/) {
            my $key = lc($1);
            if (!exists $fields{$key}) {
                $fields{$key} = strip_yaml_value($2);
            }
        }
    }
    return undef;
}

sub resolve_cycle {
    my ($root, $cycle_arg) = @_;
    my $cycle;
    if (defined $cycle_arg && $cycle_arg ne '') {
        $cycle = trim($cycle_arg);
    } else {
        my $story = join_path($root, 'notes/story.md');
        if (!path_exists_or_symlink($story)) {
            die "no --cycle given and notes/story.md is absent\n";
        }
        my $fm = parse_frontmatter(safe_read_text($story, $root)) || {};
        $cycle = trim($fm->{cycle} // '');
        if ($cycle eq '') {
            die "no --cycle given and notes/story.md has no frontmatter 'cycle:'\n";
        }
    }
    if ($cycle eq '' || index($cycle, '/') >= 0 || index($cycle, '\\') >= 0 || has_dotdot_part($cycle)) {
        die 'invalid cycle name: ' . py_repr($cycle) . "\n";
    }
    return $cycle;
}

sub parse_manifest {
    my ($root) = @_;
    my $manifest = join_path($root, 'mates/MANIFEST.md');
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

sub parse_confirmed_dimensions_mm {
    my ($size_str, $orientation_str) = @_;
    my $s   = trim($size_str // '');
    my $ori = lc(trim($orientation_str // ''));
    return (undef, 'missing size:') if $s eq '';

    my $low = lc($s);
    for my $entry (@NAMED_SIZES_MM) {
        my ($name, $short_mm, $long_mm) = @$entry;
        if ($low eq $name || $low =~ /\A\Q$name\E(?:\b|\s*\()/) {
            if ($ori eq 'landscape') {
                return ([ $long_mm, $short_mm ], undef);
            }
            if ($ori eq 'portrait') {
                return ([ $short_mm, $long_mm ], undef);
            }
            return (undef, 'invalid or missing orientation: ' . py_repr($orientation_str));
        }
    }

    if ($low =~ /(\d+(?:\.\d+)?)\s*(mm|cm|in|inch|inches|pt|ft)?\s*(?:x|×|\*|by)\s*(\d+(?:\.\d+)?)\s*(mm|cm|in|inch|inches|pt|ft)\b/) {
        my ($w_raw, $u1_raw, $h_raw, $u2) = ($1, $2, $3, $4);
        my $w_val = $w_raw + 0.0;
        my $u1    = defined($u1_raw) && $u1_raw ne '' ? $u1_raw : $u2;
        my $h_val = $h_raw + 0.0;
        my %factors = (
            mm     => 1.0,
            cm     => 10.0,
            in     => 25.4,
            inch   => 25.4,
            inches => 25.4,
            pt     => 25.4 / 72.0,
            ft     => 304.8,
        );
        my $w_mm = $w_val * $factors{$u1};
        my $h_mm = $h_val * $factors{$u2};
        my $warn;
        if ($ori eq 'portrait' && $w_mm > $h_mm + 1.0) {
            $warn = sprintf("orientation is 'portrait' but size '%s' has width (%.1f mm) > height (%.1f mm)", $size_str, $w_mm, $h_mm);
        } elsif ($ori eq 'landscape' && $h_mm > $w_mm + 1.0) {
            $warn = sprintf("orientation is 'landscape' but size '%s' has height (%.1f mm) > width (%.1f mm)", $size_str, $h_mm, $w_mm);
        }
        return ([ $w_mm, $h_mm ], $warn);
    }

    return (undef, 'could not parse sheet size ' . py_repr($size_str));
}

sub parse_plan_evidence {
    my ($text) = @_;
    my $in_ev = 0;
    my @rows;
    my $lno = 0;
    for my $raw (split_lines($text)) {
        $lno++;
        my $line = $raw;
        $line =~ s/\r\z//;
        if ($line =~ /\A##\s+/) {
            $in_ev = ($line =~ /\A##\s+Evidence\b/i) ? 1 : 0;
            next;
        }
        next unless $in_ev;
        my @mates_rels;
        while ($line =~ /$MATES_PATH_RE/g) {
            push @mates_rels, $1;
        }
        next unless @mates_rels;
        my $rec_sha;
        if ($line =~ /$SHA_FIELD_RE/) {
            $rec_sha = lc($1);
        } elsif ($line =~ /$HEX64_RE/) {
            $rec_sha = lc($1);
        }
        for my $mrel (@mates_rels) {
            push @rows, [ $lno, $mrel, $rec_sha ];
        }
    }
    return @rows;
}

# ==============================================================================
# TeX parsing and number-provenance checks
# ==============================================================================
sub strip_tex_comment {
    my ($line) = @_;
    my @ch = split //, $line;
    my $bs = 0;
    for my $idx (0 .. $#ch) {
        if ($ch[$idx] eq '%' && ($bs % 2) == 0) {
            my $code = $idx > 0 ? join('', @ch[0 .. $idx - 1]) : '';
            my $comm = join('', @ch[$idx .. $#ch]);
            return ($code, $comm);
        }
        $bs = ($ch[$idx] eq '\\') ? $bs + 1 : 0;
    }
    return ($line, '');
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

sub build_tex_stream {
    my ($text) = @_;
    my @chunks;
    my @line_starts;
    my $offset       = 0;
    my $prev_comment = 0;
    my $idx          = 0;
    for my $raw (split_lines($text)) {
        $idx++;
        my $line = $raw;
        $line =~ s/\r\z//;
        my ($code, $comment) = strip_tex_comment($line);
        my $had_comment = ($comment ne '') ? 1 : 0;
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

sub find_typeset_todos {
    my ($text) = @_;
    my ($stream, $line_starts) = build_tex_stream($text);
    my $masked = $stream;
    $masked =~ s/\\\\/\x01\x01/g;
    my @hits;
    while ($masked =~ /\\todo\s*\{/g) {
        push @hits, offset_to_line($line_starts, $-[0]);
    }
    return @hits;
}

sub extract_graphics_and_paths {
    my ($text) = @_;
    my ($stream, $line_starts) = build_tex_stream($text);
    my (@graphics, @gpaths);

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
        if ($cmd eq 'graphicspath') {
            my $p = skip_ws_chars(\@ch, $i);
            if ($p < $n && $ch[$p] eq '{') {
                my ($arg, $end_p) = consume_balanced_chars(\@ch, $p, '{', '}');
                if (defined $arg) {
                    while ($arg =~ /\{([^{}]+)\}/g) {
                        push @gpaths, trim($1);
                    }
                    $i = $end_p;
                    next;
                }
            }
        } elsif ($cmd eq 'includegraphics') {
            my $pos = $i;
            if ($pos < $n && $ch[$pos] eq '*') {
                $pos++;
            }
            my @opts_parts;
            while (1) {
                my $p2 = skip_ws_chars(\@ch, $pos);
                if ($p2 < $n && $ch[$p2] eq '[') {
                    my ($opt, $p3) = consume_balanced_chars(\@ch, $p2, '[', ']');
                    last unless defined $opt;
                    push @opts_parts, $opt;
                    $pos = $p3;
                } else {
                    last;
                }
            }
            my $p2 = skip_ws_chars(\@ch, $pos);
            if ($p2 < $n && $ch[$p2] eq '{') {
                my ($arg, $end_p) = consume_balanced_chars(\@ch, $p2, '{', '}');
                if (defined $arg) {
                    my $lno = offset_to_line($line_starts, $cmd_start);
                    my $tgt = $arg;
                    $tgt =~ s/\s+/ /g;
                    push @graphics, [ $lno, join(',', @opts_parts), trim($tgt) ];
                    $i = $end_p;
                    next;
                }
            }
        }
    }
    return (\@graphics, \@gpaths);
}

sub strip_layout_for_number_scan {
    my ($code_line) = @_;
    my @ch = split //, $code_line;
    my $n  = scalar @ch;
    my @out;
    my $i = 0;
    while ($i < $n) {
        if ($ch[$i] ne '\\') {
            push @out, $ch[$i];
            $i++;
            next;
        }
        my $bs_start = $i;
        while ($i < $n && $ch[$i] eq '\\') {
            $i++;
        }
        if (($i - $bs_start) % 2 == 0) {
            push @out, ' ';
            next;
        }
        my $name_start = $i;
        while ($i < $n && $ch[$i] =~ /\p{Alpha}/) {
            $i++;
        }
        my $cmd = $name_start <= $i - 1 ? join('', @ch[$name_start .. $i - 1]) : '';
        if ($cmd eq '') {
            if ($i < $n) {
                push @out, $ch[$i];
                $i++;
            }
            next;
        }

        my $is_cite = ($cmd =~ /\A[Cc]ite[a-zA-Z]*\z/ && lc($cmd) ne 'citetext') ? 1 : 0;
        if ($is_cite || $LAYOUT_1ARG_CMDS{$cmd} || $LAYOUT_2ARG_CMDS{$cmd} || $cmd eq 'href' || $cmd eq 'definecolor') {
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
            my $args_to_strip = 1;
            if ($LAYOUT_2ARG_CMDS{$cmd}) {
                $args_to_strip = 2;
            } elsif ($cmd eq 'definecolor') {
                $args_to_strip = 3;
            }
            for (1 .. $args_to_strip) {
                my $p2 = skip_ws_chars(\@ch, $pos);
                if ($p2 < $n && $ch[$p2] eq '{') {
                    my (undef, $end_p) = consume_balanced_chars(\@ch, $p2, '{', '}');
                    $pos = $end_p;
                    if ($cmd eq 'algref' && $pos < $n && $ch[$pos] eq '{') {
                        my (undef, $end_p2) = consume_balanced_chars(\@ch, $pos, '{', '}');
                        $pos = $end_p2;
                    }
                } else {
                    last;
                }
            }
            push @out, ' ';
            $i = $pos;
            next;
        }

        my $pos = $i;
        my $p2  = skip_ws_chars(\@ch, $pos);
        if ($p2 < $n && $ch[$p2] eq '[') {
            my ($opt, $p3) = consume_balanced_chars(\@ch, $p2, '[', ']');
            if (defined $opt) {
                $pos = $p3;
            }
        }
        push @out, ' ';
        $i = $pos;
    }

    my $cleaned = join('', @out);
    $cleaned =~ s{https?://\S+}{ }g;
    $cleaned =~ s{\b10\.\d{4,9}/\S+}{ }g;
    $cleaned =~ s/$TEX_DIMEN_RE/ /g;
    return $cleaned;
}

sub audit_poster_numbers {
    my ($root, $poster_rel, $text, $manifest, $disk_sha_cache) = @_;
    my @findings;
    my @lines = split_lines($text);
    my $has_begin_doc = 0;
    for my $ln (@lines) {
        my $l = $ln;
        $l =~ s/\r\z//;
        my ($c) = strip_tex_comment($l);
        if ($c =~ /\\begin\s*\{document\}/) {
            $has_begin_doc = 1;
            last;
        }
    }
    my $in_body = !$has_begin_doc;
    my @src_above_mates;

    my $lno = 0;
    for my $raw (@lines) {
        $lno++;
        my $line = $raw;
        $line =~ s/\r\z//;
        my ($code, $comment) = strip_tex_comment($line);

        if (!$in_body) {
            if ($code =~ /\\begin\s*\{document\}/) {
                $in_body = 1;
            }
            @src_above_mates = ();
            next;
        }
        last if $code =~ /\\end\s*\{document\}/;

        my @comment_mates;
        if ($comment ne '' && $comment =~ /\A%\s*src:/) {
            while ($comment =~ /$MATES_PATH_RE/g) {
                push @comment_mates, $1;
            }
            for my $mrel (@comment_mates) {
                if ($mrel eq '' || substr($mrel, 0, 1) eq '/' || has_dotdot_part($mrel) || index($mrel, '\\') >= 0) {
                    push @findings, "[invalid-src-path] $poster_rel:$lno: unsafe mates path 'mates/$mrel'";
                    next;
                }
                if (!exists $manifest->{$mrel}) {
                    push @findings, "[unregistered-evidence] $poster_rel:$lno: mates/$mrel not in mates/MANIFEST.md";
                } else {
                    my $mp = join_path($root, 'mates', $mrel);
                    if (!path_exists_or_symlink($mp)) {
                        push @findings, "[missing-evidence-file] $poster_rel:$lno: mates/$mrel missing on disk";
                    } else {
                        if (!exists $disk_sha_cache->{$mrel}) {
                            $disk_sha_cache->{$mrel} = sha256_file($mp, $root);
                        }
                        my $man_sha = lc($manifest->{$mrel}{sha256} // '');
                        if ($man_sha ne '' && $man_sha ne 'n/a' && $disk_sha_cache->{$mrel} ne $man_sha) {
                            push @findings, "[tampered-evidence] $poster_rel:$lno: mates/$mrel disk sha256 != MANIFEST.md";
                        }
                    }
                }
            }
        }

        if (trim($code) eq '') {
            if ($comment ne '') {
                push @src_above_mates, @comment_mates if @comment_mates;
            } else {
                @src_above_mates = ();
            }
            next;
        }

        my $cleaned = strip_layout_for_number_scan($code);
        my @nums;
        while ($cleaned =~ /$NUM_RE/g) {
            push @nums, $&;
        }
        if (@nums && !@src_above_mates) {
            push @findings,
                "[unsourced-number] $poster_rel:$lno: number(s) " . join(', ', @nums)
                . " lack a '% src: mates/...' comment on the line above";
        }
        @src_above_mates = ();
    }

    return @findings;
}

sub resolve_poster_graphic {
    my ($root, $poster_dir, $gpaths, $target) = @_;
    my @search_bases = ($poster_dir);
    for my $gp (@$gpaths) {
        push @search_bases, join_path($poster_dir, $gp);
    }

    my $t       = trim($target);
    my $has_ext = $SUPPORTED_GRAPHIC_EXT_SET{ lc(posix_suffix($t)) } ? 1 : 0;
    for my $base (@search_bases) {
        my $cand_base = join_path($base, $t);
        my @candidates = $has_ext ? ($cand_base) : map { $cand_base . $_ } @SUPPORTED_GRAPHIC_EXTS;
        for my $cand (@candidates) {
            if (path_exists_or_symlink($cand)) {
                my $resolved = ensure_regular_file($cand, $root);
                return rel_to_root($resolved, $root);
            }
        }
    }
    return undef;
}

# ==============================================================================
# Pure-Perl pdffonts and XML/XHTML <word> bbox parsers
# ==============================================================================
my $FONT_TYPE_RE = qr/(?:CID\s+Type\s+0C(?:\s+\(OT\))?|CID\s+Type\s+0|CID\s+TrueType(?:\s+\(OT\))?|Type\s+1C(?:\s+\(OT\))?|Type\s+1|Type\s+3|TrueType(?:\s+\(OT\))?)/;

sub parse_pdffonts {
    my ($text) = @_;
    my @fonts;
    my $seen_sep = 0;
    for my $raw (split_lines($text)) {
        my $line = $raw;
        $line =~ s/\r\z//;
        next if trim($line) eq '';
        if (!$seen_sep) {
            $seen_sep = 1 if $line =~ /\A-{3,}/;
            next;
        }
        if ($line =~ /\A(.+?)\s+(yes|no)\s+(yes|no)\s+(yes|no)\s+\d+\s+\d+\s*\z/i) {
            my ($prefix, $emb, $sub, $uni) = ($1, lc($2), lc($3), lc($4));
            my ($name, $type, $enc);
            if ($prefix =~ /\A(.*?)\s+($FONT_TYPE_RE)\s+(\S+)\z/i) {
                ($name, $type, $enc) = (trim($1), trim($2), trim($3));
            } elsif ($prefix =~ /\A(.*?)\s+(Type\s*3)\b(.*)$/i) {
                ($name, $type, $enc) = (trim($1), 'Type 3', trim($3));
            } else {
                my @toks = split /\s+/, trim($prefix);
                $name = @toks ? shift(@toks) : '[unknown]';
                $enc  = @toks ? pop(@toks)   : '';
                $type = @toks ? join(' ', @toks) : 'unknown';
            }
            push @fonts, {
                name     => ($name ne '' ? $name : '[none]'),
                type     => $type,
                encoding => $enc,
                emb      => $emb,
                sub      => $sub,
                uni      => $uni,
            };
        }
    }
    return @fonts;
}

sub decode_xml_entities {
    my ($s) = @_;
    $s =~ s{&(amp|lt|gt|quot|apos|#x[0-9a-fA-F]+|#[0-9]+);}{
        my $e = $1;
        if    ($e eq 'amp')  { '&' }
        elsif ($e eq 'lt')   { '<' }
        elsif ($e eq 'gt')   { '>' }
        elsif ($e eq 'quot') { '"' }
        elsif ($e eq 'apos') { "'" }
        elsif ($e =~ /\A#x([0-9a-fA-F]+)\z/) { chr(hex($1)) }
        elsif ($e =~ /\A#([0-9]+)\z/)        { chr(int($1)) }
        else { "&$e;" }
    }ge;
    return $s;
}

sub is_finite_float {
    my ($s) = @_;
    return defined($s) && $s =~ /\A[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?\z/;
}

sub parse_xml_attrs {
    my ($attr_str) = @_;
    my %attrs;
    return \%attrs unless defined $attr_str;
    while ($attr_str =~ /([A-Za-z_][\w.:-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')/g) {
        $attrs{ lc($1) } = defined($2) ? $2 : $3;
    }
    return \%attrs;
}

sub parse_bbox_words_and_pages {
    my ($xml_text) = @_;
    my $cleaned = $xml_text // '';
    $cleaned =~ s/<!DOCTYPE[^>]*>//i;
    $cleaned =~ s/<!--.*?-->//gs;

    my %page_dims;
    my @words;
    my $has_explicit_lines = ($cleaned =~ /<(?:[A-Za-z_][\w.-]*:)?line\b/i) ? 1 : 0;
    my $page_idx = 0;
    my $line_seq = 0;
    my $cur_line_id = 0;

    my $tag_re = qr{
        <(?:[A-Za-z_][\w.-]*:)?(page|line)\b((?:"[^"]*"|'[^']*'|[^>"'])*)/?>
        | <(/?)(?:[A-Za-z_][\w.-]*:)?word\b((?:"[^"]*"|'[^']*'|[^>"'])*)>(.*?)</(?:[A-Za-z_][\w.-]*:)?word\s*>
    }xis;

    while ($cleaned =~ /$tag_re/g) {
        if (defined $1) {
            my ($tag, $astr) = (lc($1), $2);
            if ($tag eq 'page') {
                $page_idx++;
                my $a = parse_xml_attrs($astr);
                my $pw = (defined $a->{width}  && is_finite_float(trim($a->{width})))  ? (trim($a->{width})  + 0.0) : undef;
                my $ph = (defined $a->{height} && is_finite_float(trim($a->{height}))) ? (trim($a->{height}) + 0.0) : undef;
                $page_dims{$page_idx} = [ $pw, $ph ] if defined($pw) && defined($ph);
            } elsif ($tag eq 'line') {
                $line_seq++;
                $cur_line_id = $line_seq;
            }
        } elsif (defined $4) {
            my ($attr_str, $body) = ($4, $5);
            my $text = trim(decode_xml_entities($body));
            next if $text eq '';
            my $a = parse_xml_attrs($attr_str);
            next unless defined $a->{ymin} && defined $a->{ymax};
            my $ymin_s = trim($a->{ymin});
            my $ymax_s = trim($a->{ymax});
            my $xmin_s = defined $a->{xmin} ? trim($a->{xmin}) : '0';
            my $xmax_s = defined $a->{xmax} ? trim($a->{xmax}) : $xmin_s;
            next unless is_finite_float($ymin_s) && is_finite_float($ymax_s)
                     && is_finite_float($xmin_s) && is_finite_float($xmax_s);
            my ($ymin, $ymax, $xmin, $xmax) = ($ymin_s + 0.0, $ymax_s + 0.0, $xmin_s + 0.0, $xmax_s + 0.0);
            my $w = $xmax - $xmin;
            my $h = $ymax - $ymin;
            my $rotated = (length($text) >= 2 && $w > 0 && $h > 2.0 * $w) ? 1 : 0;
            push @words, [
                $h, $text, $xmin, $ymin, $xmax, $ymax,
                ($page_idx > 0 ? $page_idx : 1),
                ($has_explicit_lines ? $cur_line_id : 0),
                $rotated,
            ];
        }
    }

    if (!$has_explicit_lines && @words) {
        my $lid = 0;
        my $prev;
        for my $wd (@words) {
            if (!defined $prev || $wd->[6] != $prev->[6] || $wd->[8] != $prev->[8]) {
                $lid++;
            } elsif (!$wd->[8]) {
                my $yc_p = 0.5 * ($prev->[3] + $prev->[5]);
                my $yc_c = 0.5 * ($wd->[3] + $wd->[5]);
                my $min_h = $prev->[0] < $wd->[0] ? $prev->[0] : $wd->[0];
                my $max_h = $prev->[0] > $wd->[0] ? $prev->[0] : $wd->[0];
                my $same_band = ($min_h > 0 && abs($yc_c - $yc_p) <= 0.35 * $min_h && $max_h <= 1.5 * $min_h);
                my $advances  = ($wd->[2] >= $prev->[4] - 2.0);
                $lid++ if !$same_band || !$advances;
            } else {
                my $pw = $prev->[4] - $prev->[2];
                my $cw = $wd->[4] - $wd->[2];
                my $xc_p = 0.5 * ($prev->[2] + $prev->[4]);
                my $xc_c = 0.5 * ($wd->[2] + $wd->[4]);
                my $min_w = $pw < $cw ? $pw : $cw;
                my $max_w = $pw > $cw ? $pw : $cw;
                my $same_band = ($min_w > 0 && abs($xc_c - $xc_p) <= 0.35 * $min_w && $max_w <= 1.5 * $min_w);
                $lid++ unless $same_band;
            }
            $wd->[7] = $lid;
            $prev = $wd;
        }
    }

    return (\%page_dims, \@words);
}

sub shrunk_word_ink_box {
    my ($wd) = @_;
    my ($x0, $y0, $x1, $y1, $rot) = ($wd->[2], $wd->[3], $wd->[4], $wd->[5], $wd->[8]);
    if ($rot) {
        my $w = $x1 - $x0;
        return ($x0 + 0.20 * $w, $y0 + 0.3, $x1 - 0.20 * $w, $y1 - 0.3);
    }
    my $h = $y1 - $y0;
    return ($x0 + 0.3, $y0 + 0.20 * $h, $x1 - 0.3, $y1 - 0.20 * $h);
}

sub rect_intersect_area {
    my ($ax0, $ay0, $ax1, $ay1, $bx0, $by0, $bx1, $by1) = @_;
    return 0.0 if $ax1 <= $ax0 || $ay1 <= $ay0 || $bx1 <= $bx0 || $by1 <= $by0;
    my $ox0 = $ax0 > $bx0 ? $ax0 : $bx0;
    my $oy0 = $ay0 > $by0 ? $ay0 : $by0;
    my $ox1 = $ax1 < $bx1 ? $ax1 : $bx1;
    my $oy1 = $ay1 < $by1 ? $ay1 : $by1;
    return 0.0 if $ox1 <= $ox0 || $oy1 <= $oy0;
    return ($ox1 - $ox0) * ($oy1 - $oy0);
}

sub is_halo_pair {
    my ($ta, $tb) = @_;
    return 1 if $ta eq $tb || index($ta, $tb) >= 0 || index($tb, $ta) >= 0;
    return 0;
}

# ==============================================================================
# Main poster audit workflow
# ==============================================================================
sub run_poster_check {
    my ($root, $cycle, $pdf_override) = @_;
    my $poster_dir = join_path($root, 'cycls', $cycle, 'poster');
    my $plan_path  = join_path($poster_dir, 'POSTER_PLAN.md');
    my $tex_path   = join_path($poster_dir, 'poster.tex');
    my $pdf_path;
    if (defined $pdf_override && $pdf_override ne '') {
        if (substr($pdf_override, 0, 1) eq '/') {
            $pdf_path = $pdf_override;
            $pdf_path =~ s{/+\z}{} if length($pdf_path) > 1;
        } else {
            $pdf_path = resolve_lexical_abs(join_path($root, $pdf_override));
        }
    } else {
        $pdf_path = join_path($root, 'wkdrs/builds/poster/poster.pdf');
    }

    my $manifest = parse_manifest($root);
    my %disk_sha_cache;

    my (@findings, @warnings, @degraded);
    my $confirmed_dims_mm;
    my ($size_str, $ori_str, $size_confirmed) = ('', '', '');

    # 1. Check POSTER_PLAN.md
    if (!path_exists_or_symlink($plan_path)) {
        push @findings, "[plan-missing] cycls/$cycle/poster/POSTER_PLAN.md is absent";
    } else {
        my $plan_text = safe_read_text($plan_path, $root);
        my $fm = parse_frontmatter($plan_text);
        if (!defined $fm) {
            push @findings, "[plan-no-frontmatter] cycls/$cycle/poster/POSTER_PLAN.md lacks YAML frontmatter";
        } else {
            $size_str       = $fm->{size}           // '';
            $ori_str        = $fm->{orientation}    // '';
            $size_confirmed = $fm->{size_confirmed} // '';
            if ($size_str eq '') {
                push @findings, "[plan-missing-field] POSTER_PLAN.md missing 'size:'";
            }
            if (lc($ori_str) ne 'portrait' && lc($ori_str) ne 'landscape') {
                push @findings,
                    "[plan-missing-field] POSTER_PLAN.md 'orientation:' must be portrait or landscape (got "
                    . py_repr($ori_str) . ")";
            }
            if ($size_confirmed eq '') {
                push @findings, "[plan-missing-field] POSTER_PLAN.md missing 'size_confirmed:'";
            }
            if ($size_str ne '' && (lc($ori_str) eq 'portrait' || lc($ori_str) eq 'landscape')) {
                my $dim_warn;
                ($confirmed_dims_mm, $dim_warn) = parse_confirmed_dimensions_mm($size_str, $ori_str);
                if (!defined $confirmed_dims_mm) {
                    push @findings, "[plan-invalid-size] POSTER_PLAN.md: $dim_warn";
                } elsif (defined $dim_warn) {
                    push @findings, "[plan-orientation-mismatch] POSTER_PLAN.md: $dim_warn";
                }
            }
        }

        my @ev_rows = parse_plan_evidence($plan_text);
        for my $ev (@ev_rows) {
            my ($lno, $mrel, $rec_sha) = @$ev;
            if ($mrel eq '' || substr($mrel, 0, 1) eq '/' || has_dotdot_part($mrel) || index($mrel, '\\') >= 0) {
                push @findings, "[invalid-evidence-path] POSTER_PLAN.md:$lno: unsafe path 'mates/$mrel'";
                next;
            }
            if (!defined $rec_sha || $rec_sha eq '') {
                push @findings, "[evidence-missing-sha] POSTER_PLAN.md:$lno: mates/$mrel lacks sha256:";
            }
            if (!exists $manifest->{$mrel}) {
                push @findings, "[evidence-not-in-manifest] POSTER_PLAN.md:$lno: mates/$mrel not in mates/MANIFEST.md";
                next;
            }
            my $man_sha = lc($manifest->{$mrel}{sha256} // '');
            my $mp      = join_path($root, 'mates', $mrel);
            if (!path_exists_or_symlink($mp)) {
                push @findings, "[missing-evidence-file] POSTER_PLAN.md:$lno: mates/$mrel absent on disk";
                next;
            }
            if (!exists $disk_sha_cache{$mrel}) {
                $disk_sha_cache{$mrel} = sha256_file($mp, $root);
            }
            my $disk_sha = $disk_sha_cache{$mrel};

            if ($man_sha ne '' && $man_sha ne 'n/a' && $disk_sha ne $man_sha) {
                push @findings,
                    "[tampered-evidence] POSTER_PLAN.md:$lno: mates/$mrel disk sha256 (" . substr($disk_sha, 0, 12) . ") "
                    . "!= mates/MANIFEST.md (" . substr($man_sha, 0, 12) . ")";
            }
            if (defined $rec_sha && $rec_sha ne '') {
                if ($man_sha ne '' && $man_sha ne 'n/a' && $rec_sha ne $man_sha) {
                    push @findings,
                        "[evidence-manifest-sha-mismatch] POSTER_PLAN.md:$lno: plan sha256 (" . substr($rec_sha, 0, 12) . ") "
                        . "!= MANIFEST.md (" . substr($man_sha, 0, 12) . ") for mates/$mrel";
                }
                if ($rec_sha ne $disk_sha) {
                    push @findings,
                        "[evidence-disk-sha-mismatch] POSTER_PLAN.md:$lno: plan sha256 (" . substr($rec_sha, 0, 12) . ") "
                        . "!= disk sha256 (" . substr($disk_sha, 0, 12) . ") for mates/$mrel";
                }
            }
        }
    }

    # 2. Check poster.tex
    my $poster_rel = "cycls/$cycle/poster/poster.tex";
    my @graphics_resolved;
    if (!path_exists_or_symlink($tex_path)) {
        push @findings, "[poster-tex-missing] $poster_rel is absent";
    } else {
        my $tex_text = safe_read_text($tex_path, $root);
        for my $lno (find_typeset_todos($tex_text)) {
            push @findings, "[todo-found] $poster_rel:$lno: typeset \\todo{} is forbidden on a poster";
        }

        push @findings, audit_poster_numbers($root, $poster_rel, $tex_text, $manifest, \%disk_sha_cache);

        my ($graphics, $gpaths) = extract_graphics_and_paths($tex_text);
        for my $g (@$graphics) {
            my ($lno, $opts, $target) = @$g;
            if ($opts =~ /\b(?:trim|clip)\b/) {
                push @warnings,
                    "[graphic-transform] $poster_rel:$lno: \\includegraphics uses trim/clip ("
                    . py_repr($opts) . "); reuse figures unmodified";
            }
            my $resolved_rel = resolve_poster_graphic($root, $poster_dir, $gpaths, $target);
            if (!defined $resolved_rel) {
                push @findings,
                    "[missing-poster-graphic] $poster_rel:$lno: graphic '$target' not found "
                    . "(checked " . join(', ', @SUPPORTED_GRAPHIC_EXTS) . ")";
            } else {
                push @graphics_resolved, [ $lno, $target, $resolved_rel ];
                if (index($resolved_rel, 'manus/figs/srcs/') != 0) {
                    push @findings,
                        "[graphic-outside-srcs] $poster_rel:$lno: '$target' resolved to '$resolved_rel' "
                        . "(poster figures must reuse manus/figs/srcs/ graphics)";
                }
            }
        }
    }

    # 3. Check compiled PDF via pdfinfo, pdffonts, and pdftotext -bbox
    my $pdf_info_summary = 'not checked';
    my @smallest_words;
    my $word_stats;
    my ($pdf_w_pt, $pdf_h_pt);

    if (!path_exists_or_symlink($pdf_path)) {
        push @findings, "[pdf-missing] compiled poster PDF not found at $pdf_path";
    } else {
        ensure_regular_file($pdf_path, undef);

        # pdfinfo check
        my $pdfinfo_bin = find_in_path('pdfinfo');
        if (!defined $pdfinfo_bin) {
            push @degraded, 'pdfinfo not installed — page count and physical sheet size not verified';
            $pdf_info_summary = 'degraded (pdfinfo absent)';
        } else {
            my ($rc, $out, $err) = run_cmd([ $pdfinfo_bin, $pdf_path ], timeout => 30);
            if ($rc != 0) {
                push @findings, "[pdfinfo-error] pdfinfo failed on $pdf_path: " . trim($err);
            } else {
                my $pages = ($out =~ /^Pages:\s*(\d+)\s*$/m) ? int($1) : undef;
                my $rot   = ($out =~ /^Page rot:\s*(-?\d+)\s*$/m) ? ((int($1) % 360) + 360) % 360 : 0;
                if (!defined($pages) || $pages != 1) {
                    push @findings, "[pdf-page-count] expected 1 page, pdfinfo reported " . (defined $pages ? $pages : 'None');
                }
                if ($out =~ /^Page size:\s*([0-9.]+)\s*x\s*([0-9.]+)\s*pts/m) {
                    my $w_pt = $1 + 0.0;
                    my $h_pt = $2 + 0.0;
                    if ($rot == 90 || $rot == 270) {
                        ($w_pt, $h_pt) = ($h_pt, $w_pt);
                    }
                    ($pdf_w_pt, $pdf_h_pt) = ($w_pt, $h_pt);
                    my $w_mm = $w_pt * 25.4 / 72.0;
                    my $h_mm = $h_pt * 25.4 / 72.0;
                    $pdf_info_summary = sprintf(
                        "%s page(s), %.1f x %.1f mm (%.1f x %.1f pts)",
                        (defined $pages ? $pages : 'None'), $w_mm, $h_mm, $w_pt, $h_pt
                    );
                    if (defined $confirmed_dims_mm) {
                        my ($exp_w, $exp_h) = @$confirmed_dims_mm;
                        my $dw = abs($w_mm - $exp_w);
                        my $dh = abs($h_mm - $exp_h);
                        $pdf_info_summary .= sprintf(" [delta: %.2f x %.2f mm vs confirmed %.1f x %.1f mm]", $dw, $dh, $exp_w, $exp_h);
                        if ($dw > 1.0 || $dh > 1.0) {
                            push @findings, sprintf(
                                "[pdf-size-mismatch] rendered %.1f x %.1f mm differs from confirmed %.1f x %.1f mm by %.2f x %.2f mm (> 1.0 mm)",
                                $w_mm, $h_mm, $exp_w, $exp_h, $dw, $dh
                            );
                        }
                    }
                } else {
                    push @findings, "[pdfinfo-parse] could not parse Page size from pdfinfo output for $pdf_path";
                }
            }
        }

        # pdffonts check (embedding and Type 3 glyph programs)
        my $pdffonts_bin = find_in_path('pdffonts');
        if (!defined $pdffonts_bin) {
            push @degraded, 'pdffonts not installed — font embedding and Type 3 glyph checks not verified';
        } else {
            my ($rc, $out, $err) = run_cmd([ $pdffonts_bin, $pdf_path ], timeout => 30);
            if ($rc != 0) {
                push @findings, "[pdffonts-error] pdffonts failed on $pdf_path: " . trim($err);
            } else {
                for my $f (parse_pdffonts($out)) {
                    if ($f->{type} =~ /\AType\s*3\z/i) {
                        push @findings, "[pdf-font-type3] Type 3 font '$f->{name}' in poster PDF";
                    }
                    if ($f->{emb} eq 'no') {
                        push @findings, "[pdf-font-unembedded] font '$f->{name}' ($f->{type}) is not embedded (emb=no)";
                    }
                }
            }
        }

        # pdftotext -bbox check (legibility, edge clipping, text-on-text overlap)
        my $pdftotext_bin = find_in_path('pdftotext');
        if (!defined $pdftotext_bin) {
            push @degraded, 'pdftotext not installed — text legibility (word bbox heights) not verified';
        } else {
            my ($rc, $out, $err) = run_cmd([ $pdftotext_bin, '-bbox', $pdf_path, '-' ], timeout => 30);
            if ($rc != 0) {
                push @findings, "[pdftotext-error] pdftotext -bbox failed on $pdf_path: " . trim($err);
            } else {
                my ($page_dims, $words_raw) = parse_bbox_words_and_pages($out);
                if (!@$words_raw) {
                    push @degraded,
                        'pdftotext -bbox extracted 0 words (text may be outlined/rasterized — Legible degraded)';
                } else {
                    # Edge clipping check on parsed word bboxes
                    for my $wd (@$words_raw) {
                        my ($xmin, $ymin, $xmax, $ymax, $pg) = ($wd->[2], $wd->[3], $wd->[4], $wd->[5], $wd->[6]);
                        my $dims = $page_dims->{$pg} || (defined($pdf_w_pt) && defined($pdf_h_pt) ? [ $pdf_w_pt, $pdf_h_pt ] : undef);
                        if (defined $dims) {
                            my ($pw, $ph) = @$dims;
                            if ($xmin < -0.5 || $ymin < -0.5 || $xmax > $pw + 0.5 || $ymax > $ph + 0.5) {
                                push @findings, sprintf(
                                    "[pdf-text-clipped] word '%s' bbox (%.1f,%.1f,%.1f,%.1f) extends outside poster page (%.1f x %.1f pt)",
                                    substr($wd->[1], 0, 40), $xmin, $ymin, $xmax, $ymax, $pw, $ph
                                );
                            }
                        }
                    }

                    # Shrunk ink-box overlap check on parsed word bboxes
                    my @boxes = map { [ shrunk_word_ink_box($_) ] } @$words_raw;
                    my $nw = scalar @$words_raw;
                    for (my $i = 0; $i < $nw; $i++) {
                        my $wa = $words_raw->[$i];
                        my $ba = $boxes[$i];
                        for (my $j = $i + 1; $j < $nw; $j++) {
                            my $wb = $words_raw->[$j];
                            next if $wa->[6] != $wb->[6];
                            next if $wa->[7] == $wb->[7];
                            next if is_halo_pair($wa->[1], $wb->[1]);
                            my $bb = $boxes[$j];
                            my $area = rect_intersect_area(@$ba, @$bb);
                            next if $area < 0.3;
                            my $sa = substr($wa->[1], 0, 28);
                            my $sb = substr($wb->[1], 0, 28);
                            if ($area > 0.8) {
                                push @findings, sprintf(
                                    "[pdf-text-overlap] overlapping text: '%s' / '%s' (area %.2f pt^2)",
                                    $sa, $sb, $area
                                );
                            } else {
                                push @warnings, sprintf(
                                    "[pdf-text-crowded] crowded text: '%s' / '%s' (area %.2f pt^2)",
                                    $sa, $sb, $area
                                );
                            }
                        }
                    }

                    my @words = sort {
                        $a->[0] <=> $b->[0]
                        || $a->[1] cmp $b->[1]
                        || $a->[3] <=> $b->[3]
                        || $a->[2] <=> $b->[2]
                    } @$words_raw;
                    my $lim = @words < 10 ? $#words : 9;
                    @smallest_words = @words[0 .. $lim];
                    my @heights = map { $_->[0] } @words;
                    my $cnt     = scalar @heights;
                    my $median  = ($cnt % 2 == 1)
                        ? $heights[ int(($cnt - 1) / 2) ]
                        : ($heights[ int($cnt / 2) - 1 ] + $heights[ int($cnt / 2) ]) / 2.0;
                    $word_stats = {
                        count  => $cnt,
                        min    => $heights[0],
                        median => $median,
                        max    => $heights[-1],
                    };
                    if ($heights[0] < $FLOOR_SMALLEST_PT) {
                        push @findings, sprintf(
                            "[legibility-below-floor] smallest word '%s' is %.1f pt (< %.0f pt smallest-text floor in references/poster-layout.md)",
                            $words[0][1], $heights[0], $FLOOR_SMALLEST_PT
                        );
                    }
                    if ($word_stats->{median} < $FLOOR_BODY_PT) {
                        push @warnings, sprintf(
                            "[legibility-body-floor] median word bbox height %.1f pt is below %.0f pt body floor",
                            $word_stats->{median}, $FLOOR_BODY_PT
                        );
                    }
                    if ($word_stats->{max} < $FLOOR_TITLE_PT) {
                        push @warnings, sprintf(
                            "[legibility-title-floor] largest word bbox height %.1f pt is below %.0f pt takeaway/title floor (bbox height reads slightly under nominal pt; verify title scale)",
                            $word_stats->{max}, $FLOOR_TITLE_PT
                        );
                    }
                }
            }
        }
    }

    my %f_seen;
    @findings = sort grep { !$f_seen{$_}++ } @findings;
    my %w_seen;
    @warnings = sort grep { !$w_seen{$_}++ } @warnings;

    print "# Poster Check (cycle: $cycle)\n";
    printf "Plan: size=%s | orientation=%s | size_confirmed=%s\n",
        ($size_str ne '' ? $size_str : '?'),
        ($ori_str ne '' ? $ori_str : '?'),
        ($size_confirmed ne '' ? $size_confirmed : 'UNCONFIRMED');
    print "PDF ($pdf_path): $pdf_info_summary\n";
    printf "Graphics resolved: %d\n", scalar(@graphics_resolved);
    for my $gr (@graphics_resolved) {
        my ($lno, $target, $resolved_rel) = @$gr;
        print "  - poster.tex:$lno: $target -> $resolved_rel\n";
    }

    print "\n## Legibility (pdftotext -bbox vs poster-layout.md floors)\n";
    printf "Floors: smallest >= %.0f pt | body >= %.0f pt | headers >= %.0f pt | title/takeaway >= %.0f pt\n",
        $FLOOR_SMALLEST_PT, $FLOOR_BODY_PT, $FLOOR_HEADER_PT, $FLOOR_TITLE_PT;
    if (!defined $word_stats) {
        print "(not measured)\n";
    } else {
        printf "Words: %d | min=%.1f pt | median=%.1f pt | max=%.1f pt\n",
            $word_stats->{count}, $word_stats->{min}, $word_stats->{median}, $word_stats->{max};
        print "10 smallest words:\n";
        my $idx = 0;
        for my $w (@smallest_words) {
            $idx++;
            my ($h_pt, $word, $x_pt, $y_pt) = @$w;
            my $flag = ($h_pt < $FLOOR_SMALLEST_PT) ? ' [BELOW 20pt FLOOR]' : '';
            printf "  %2d. %6.2f pt  %s  (x=%.1f, y=%.1f)%s\n",
                $idx, $h_pt, py_repr($word), $x_pt, $y_pt, $flag;
        }
    }

    if (@degraded) {
        print "\n## Degraded checks\n";
        for my $item (@degraded) {
            print "- DEGRADED: $item\n";
        }
    }

    if (@warnings) {
        print "\n## Warnings\n";
        for my $item (@warnings) {
            print "- WARN: $item\n";
        }
    }

    printf "\n## Findings (%d)\n", scalar(@findings);
    if (!@findings) {
        print "(none)\n";
    } else {
        for my $item (@findings) {
            print "- $item\n";
        }
    }

    return @findings ? 2 : 0;
}

sub print_usage {
    my ($fh) = @_;
    print {$fh} "usage: $PROG [-h] [--cycle CYCLE] [--pdf PDF]\n\n"
        . "Verify POSTER_PLAN.md, poster.tex, graphics, PDF size, and word legibility.\n\n"
        . "options:\n"
        . "  -h, --help     show this help message and exit\n"
        . "  --cycle CYCLE  Cycle name under cycls/<cycle>/ (default: active cycle: from notes/story.md).\n"
        . "  --pdf PDF      Path to compiled poster PDF (default: wkdrs/builds/poster/poster.pdf).\n";
}

sub main {
    my @argv = map { dec_utf8($_) } @_;
    my ($help, $cycle_arg, $pdf_arg) = (0, undef, undef);
    my $ok = GetOptionsFromArray(
        \@argv,
        'h|help'  => \$help,
        'cycle=s' => \$cycle_arg,
        'pdf=s'   => \$pdf_arg,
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
        print STDERR "$PROG: error: unrecognized arguments: " . join(' ', @argv) . "\n";
        return 2;
    }

    my $root_raw = realpath(getcwd());
    if (!defined $root_raw) {
        print STDERR "error: cannot resolve current directory: $!\n";
        return 1;
    }
    my $root = dec_utf8($root_raw);
    if (!path_is_dir(join_path($root, 'manus'))) {
        print STDERR "error: run from the paper root (manus/ absent)\n";
        return 1;
    }

    my $rc;
    my $ok_run = eval {
        my $cycle = resolve_cycle($root, $cycle_arg);
        $rc = run_poster_check($root, $cycle, $pdf_arg);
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
