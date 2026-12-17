#!/usr/bin/env perl
# Deterministic citation extraction, BibTeX hygiene, note resolution, and audit freshness.
#
# Run from the paper root. Strictly read-only on repository files.
#
# Subcommands:
#   scan [--section <tex-path> ...]
#       Extract all TeX citations, parse manus/bibs/reference.bib, check bib hygiene,
#       resolve reading notes (notes/refs/ and MANIFEST-registered mates/*/metds/refs/),
#       and group citing sentences by bibkey with note path and depth.
#   snapshot
#       Print one `inputs_sha256: v1:<sha256>` frontmatter line binding a CITES audit
#       to current manuscript, bibliography, reading notes, and registered mates refs.
#   check [report ...] [--has-current-all]
#       Verify CITES_*.md reports against current inputs.
#
# Exit codes: 0 = clean/ok/current, 2 = findings/stale, 1 = error/unknown.

use strict;
use warnings;
use utf8;

use Cwd qw(abs_path getcwd);
use Digest::SHA ();
use Encode qw(decode encode FB_DEFAULT);
use Fcntl qw(S_ISREG);
use File::Basename qw(basename dirname);
use File::Spec;

binmode STDOUT, ':encoding(UTF-8)';
binmode STDERR, ':encoding(UTF-8)';

# === Repository-specific configuration (shared with STORY; override per repo) ===
my $PROG_NAME        = 'cite_check.pl';
my $ROOT_MARKER_DIR  = 'manus';
my $MAIN_TEX_REL     = 'manus/main.tex';
my $BIB_REL          = 'manus/bibs/reference.bib';
my $REFS_DIR_REL     = 'notes/refs';
my $REFS_INDEX_REL   = 'notes/refs/refs_index.md';
my $MANIFEST_REL     = 'mates/MANIFEST.md';
my $MATES_PREFIX     = 'mates/';
my $REPORTS_DIR_REL  = 'wkdrs/reports';
my $REPORT_GLOB_RE   = qr/\ACITES_.*\.md\z/;
my $DIGEST_PREFIX    = "STAGE cites audit inputs v1\0";
my @MANUS_SUBDIRS    = (['secs', 1], ['tabs', 1], ['figs', 0]);
my $TABS_PREFIX      = 'manus/tabs/';
my $FIGS_PREFIX      = 'manus/figs/';

# Natbib / TeX commands starting with \cite or \Cite that do NOT take citekeys.
my %NON_KEY_CITE_COMMANDS = map { $_ => 1 } (
    'citetext',
    'citestyle',
    'citesetup',
    'citeform',
    'citeleft',
    'citeright',
    'citemid',
    'citepunct',
    'citecolor',
    'citenumber',
    'citeindex',
);

# Macros that define/redefine commands rather than invoking a citation.
my $DEF_PREFIX_RE = qr/\\(?:new|renew|provide)command\*?\s*\{?\s*\z|\\Declare(?:Robust)?Command\*?\s*\{?\s*\z|\\(?:g|e|x)?def\s*\z|\\let\s*\z/;

# Required BibTeX fields per entry type. Arrayrefs indicate "at least one of".
my %REQUIRED_FIELDS = (
    article       => ['author', 'title', 'journal', 'year'],
    inproceedings => ['author', 'title', 'booktitle', 'year'],
    conference    => ['author', 'title', 'booktitle', 'year'],
    incollection  => ['author', 'title', 'booktitle', 'publisher', 'year'],
    book          => [['author', 'editor'], 'title', 'publisher', 'year'],
    inbook        => [['author', 'editor'], 'title', ['chapter', 'pages'], 'publisher', 'year'],
    phdthesis     => ['author', 'title', 'school', 'year'],
    mastersthesis => ['author', 'title', 'school', 'year'],
    techreport    => ['author', 'title', 'institution', 'year'],
    proceedings   => ['title', 'year'],
    booklet       => ['title'],
    manual        => ['title'],
    unpublished   => ['author', 'title', 'note'],
    misc          => ['author', 'title', 'year'],
);

sub usage {
    return <<"END_USAGE";
usage: $PROG_NAME [-h] {scan,snapshot,check} ...

Deterministic citation extraction, BibTeX hygiene, note resolution, and audit freshness.

subcommands:
  scan [--section TEX_PATH ...]    Scan citations, check bib hygiene, resolve notes.
  snapshot                         Print inputs_sha256: v1:<sha256>.
  check [reports ...] [--has-current-all]
                                   Check CITES_*.md report freshness.
END_USAGE
}

sub norm_display_path {
    my ($p) = @_;
    return '.' if !defined($p) || $p eq '';
    $p =~ s{/+}{/}g;
    $p =~ s{^(?:\./)+}{} if $p ne './' && $p ne '.';
    $p =~ s{/$}{} if length($p) > 1;
    return $p eq '' ? '.' : $p;
}

sub trim {
    my ($s) = @_;
    return '' unless defined $s;
    $s =~ s/^\s+//;
    $s =~ s/\s+$//;
    return $s;
}

sub strip_chars {
    my ($s, $chars) = @_;
    return '' unless defined $s;
    my $cc = quotemeta($chars);
    $s =~ s/^[$cc]+//;
    $s =~ s/[$cc]+$//;
    return $s;
}

sub split_lines {
    my ($text) = @_;
    return () if !defined($text) || $text eq '';
    my @lines = split /\r\n|\n|\r/, $text, -1;
    pop @lines if @lines && $lines[-1] eq '';
    return @lines;
}

sub py_repr {
    my ($s) = @_;
    $s = '' unless defined $s;
    my $has_sq = index($s, "'") >= 0;
    my $has_dq = index($s, '"') >= 0;
    my $q      = ($has_sq && !$has_dq) ? '"' : "'";
    my $out    = $s;
    $out =~ s/\\/\\\\/g;
    $out =~ s/\n/\\n/g;
    $out =~ s/\r/\\r/g;
    $out =~ s/\t/\\t/g;
    if ($q eq "'") {
        $out =~ s/'/\\'/g;
    } else {
        $out =~ s/"/\\"/g;
    }
    return $q . $out . $q;
}

sub path_exists_or_symlink {
    my ($path) = @_;
    my @lst = lstat($path);
    return scalar(@lst) > 0;
}

sub rel_to_root {
    my ($resolved, $root) = @_;
    if ($root eq '/') {
        return $resolved eq '/' ? '' : substr($resolved, 1);
    }
    if ($resolved eq $root) {
        return '';
    }
    my $prefix = "$root/";
    if (index($resolved, $prefix) != 0) {
        die "path '$resolved' is not under root '$root'\n";
    }
    return substr($resolved, length($prefix));
}

sub ensure_regular_file {
    my ($path, $root) = @_;
    if (!path_exists_or_symlink($path)) {
        die "missing file: $path\n";
    }
    my $resolved = abs_path($path);
    if (!defined $resolved) {
        die "cannot resolve path: $path: $!\n";
    }
    if (defined $root) {
        rel_to_root($resolved, $root);
    }
    my @st = stat($path);
    if (!@st) {
        die "cannot stat file: $path: $!\n";
    }
    if (!S_ISREG($st[2])) {
        die "not a regular file: $path\n";
    }
    return $resolved;
}

sub safe_read_text {
    my ($path, $root) = @_;
    ensure_regular_file($path, $root);
    open my $fh, '<:raw', $path or die "cannot open $path: $!\n";
    local $/;
    my $bytes = <$fh>;
    close $fh;
    $bytes = '' unless defined $bytes;
    return decode('UTF-8', $bytes, FB_DEFAULT);
}

sub file_digest {
    my ($root, $rel) = @_;
    my $path = "$root/$rel";
    if (!path_exists_or_symlink($path)) {
        return 'missing';
    }
    my $resolved = abs_path($path);
    if (!defined $resolved) {
        die "cannot resolve path: $rel: $!\n";
    }
    rel_to_root($resolved, $root);
    my @st = stat($path);
    if (!@st) {
        die "cannot stat file: $rel: $!\n";
    }
    if (!S_ISREG($st[2])) {
        die "not a regular file: $rel\n";
    }
    my $sha = Digest::SHA->new(256);
    open my $fh, '<:raw', $path or die "cannot open $rel: $!\n";
    my $buf;
    while (1) {
        my $n = read($fh, $buf, 1024 * 1024);
        die "read error on $rel: $!\n" unless defined $n;
        last if $n == 0;
        $sha->add($buf);
    }
    close $fh;
    return $sha->hexdigest;
}

sub strip_yaml_value {
    my ($raw) = @_;
    my $s = trim($raw);
    return '' if $s eq '';
    my $first = substr($s, 0, 1);
    if ($first eq "'" || $first eq '"') {
        my $q = $first;
        my @out;
        my $i = 1;
        my $n = length($s);
        while ($i < $n) {
            my $ch = substr($s, $i, 1);
            if ($q eq '"' && $ch eq '\\' && $i + 1 < $n) {
                push @out, substr($s, $i + 1, 1);
                $i += 2;
                next;
            }
            if ($ch eq $q) {
                return join('', @out);
            }
            push @out, $ch;
            $i++;
        }
        return strip_chars($s, "\"'");
    }
    my $n = length($s);
    for (my $idx = 0; $idx < $n; $idx++) {
        my $ch = substr($s, $idx, 1);
        if ($ch eq '#' && ($idx == 0 || substr($s, $idx - 1, 1) =~ /\s/)) {
            $s = substr($s, 0, $idx);
            last;
        }
    }
    return trim($s);
}

sub parse_frontmatter {
    my ($text) = @_;
    my @lines = split_lines($text);
    return undef unless @lines;
    (my $first = $lines[0]) =~ s/[ \t\r]+\z//;
    return undef unless $first eq '---';
    my %fields;
    for my $i (1 .. $#lines) {
        (my $line = $lines[$i]) =~ s/\r\z//;
        (my $trimmed_end = $line) =~ s/[ \t]+\z//;
        return \%fields if $trimmed_end eq '---';
        if ($line =~ /^([A-Za-z0-9_-]+):\s*(.*)$/) {
            my $key = lc($1);
            if (!exists $fields{$key}) {
                $fields{$key} = strip_yaml_value($2);
            }
        }
    }
    return undef;
}

sub report_fields {
    my ($path) = @_;
    ensure_regular_file($path);
    my $text  = safe_read_text($path);
    my @lines = split_lines($text);
    if (!@lines) {
        die "report has no frontmatter\n";
    }
    (my $first = $lines[0]) =~ s/[ \t\r]+\z//;
    if ($first ne '---') {
        die "report has no frontmatter\n";
    }
    my %fields;
    for my $i (1 .. $#lines) {
        (my $line = $lines[$i]) =~ s/\r\z//;
        (my $trimmed_end = $line) =~ s/[ \t]+\z//;
        return \%fields if $trimmed_end eq '---';
        if ($line =~ /^(scope|inputs_sha256):\s*(.*)$/) {
            my $key = $1;
            if (exists $fields{$key}) {
                die "duplicate $key\n";
            }
            $fields{$key} = strip_yaml_value($2);
        }
    }
    die "report frontmatter is not closed\n";
}

sub strip_tex_comment {
    my ($line) = @_;
    my $bs  = 0;
    my $len = length($line);
    for (my $idx = 0; $idx < $len; $idx++) {
        my $ch = substr($line, $idx, 1);
        if ($ch eq '%' && $bs % 2 == 0) {
            return (substr($line, 0, $idx), 1);
        }
        $bs = ($ch eq '\\') ? $bs + 1 : 0;
    }
    return ($line, 0);
}

sub parse_manifest_entries {
    my ($root) = @_;
    my $manifest = "$root/$MANIFEST_REL";
    return () unless path_exists_or_symlink($manifest);
    my $text = safe_read_text($manifest, $root);
    my %seen;
    for my $raw (split_lines($text)) {
        (my $line = $raw) =~ s/\r\z//;
        next unless substr($line, 0, 3) eq '## ';
        my $key   = trim(substr($line, 3));
        my @parts = grep { $_ ne '' } split m{/}, $key;
        if ($key eq ''
            || substr($key, 0, 1) eq '/'
            || (grep { $_ eq '..' } @parts)
            || index($key, '\\') >= 0)
        {
            die "invalid manifest path: " . py_repr($key) . "\n";
        }
        $seen{$key} = 1;
    }
    return sort keys %seen;
}

sub walk_dir_matching {
    my ($dir, $rel_prefix, $ext_re, $out_ref) = @_;
    opendir my $dh, $dir or die "cannot open directory $dir: $!\n";
    my @entries = sort grep { $_ ne '.' && $_ ne '..' } readdir($dh);
    closedir $dh;

    my @subdirs;
    my @files;
    for my $name (@entries) {
        next if substr($name, 0, 1) eq '.';
        my $full = "$dir/$name";
        my $rel  = ($rel_prefix eq '') ? $name : "$rel_prefix/$name";
        if (-l $full) {
            # Match os.walk(followlinks=False): symlinks to dirs are not descended; other symlinks are visited as files.
            if (-d $full) {
                next;
            }
            push @files, [$name, $full, $rel];
        } elsif (-d $full) {
            push @subdirs, [$full, $rel];
        } else {
            push @files, [$name, $full, $rel];
        }
    }

    for my $item (@files) {
        my ($name, $full, $rel) = @$item;
        next unless $name =~ $ext_re;
        push @$out_ref, [$full, $rel];
    }
    for my $sub (@subdirs) {
        walk_dir_matching($sub->[0], $sub->[1], $ext_re, $out_ref);
    }
}

sub collect_manuscript_tex {
    my ($root) = @_;
    my %files;
    my $main = "$root/$MAIN_TEX_REL";
    if (path_exists_or_symlink($main)) {
        ensure_regular_file($main, $root);
        $files{$MAIN_TEX_REL} = 1;
    }
    for my $spec (@MANUS_SUBDIRS) {
        my ($subdir, $recursive) = @$spec;
        my $rel_base = "$ROOT_MARKER_DIR/$subdir";
        my $base     = "$root/$rel_base";
        next unless path_exists_or_symlink($base);
        if (!-d $base) {
            die "not a directory: $rel_base\n";
        }
        if ($recursive) {
            my @found;
            walk_dir_matching($base, $rel_base, qr/\.tex\z/, \@found);
            for my $pair (@found) {
                ensure_regular_file($pair->[0], $root);
                $files{ $pair->[1] } = 1;
            }
        } else {
            opendir my $dh, $base or die "cannot open directory $base: $!\n";
            my @names = sort grep { $_ ne '.' && $_ ne '..' } readdir($dh);
            closedir $dh;
            for my $name (@names) {
                next if substr($name, 0, 1) eq '.' || $name !~ /\.tex\z/;
                my $full = "$base/$name";
                next if -d $full;
                ensure_regular_file($full, $root);
                $files{"$rel_base/$name"} = 1;
            }
        }
    }
    return sort keys %files;
}

sub inputs_digest {
    my ($root) = @_;
    my %paths = map { $_ => 1 } (
        $MAIN_TEX_REL,
        $BIB_REL,
        $REFS_INDEX_REL,
        $MANIFEST_REL,
    );

    for my $rel (collect_manuscript_tex($root)) {
        $paths{$rel} = 1;
    }

    my $refs_dir = "$root/$REFS_DIR_REL";
    if (path_exists_or_symlink($refs_dir)) {
        if (!-d $refs_dir) {
            die "not a directory: $REFS_DIR_REL\n";
        }
        my @found;
        walk_dir_matching($refs_dir, $REFS_DIR_REL, qr/\.md\z/, \@found);
        for my $pair (@found) {
            $paths{ $pair->[1] } = 1;
        }
    }

    # Validate manifest before reading; include registered mates/*/metds/refs/**
    file_digest($root, $MANIFEST_REL);
    for my $key (parse_manifest_entries($root)) {
        my @parts = grep { $_ ne '' } split m{/}, $key;
        if (@parts >= 4 && $parts[1] eq 'metds' && $parts[2] eq 'refs') {
            $paths{ $MATES_PREFIX . $key } = 1;
        }
    }

    my $sha = Digest::SHA->new(256);
    $sha->add($DIGEST_PREFIX);
    for my $rel (sort keys %paths) {
        $sha->add(encode('UTF-8', $rel) . "\0");
        $sha->add(file_digest($root, $rel) . "\0");
    }
    return 'v1:' . $sha->hexdigest;
}

sub build_tex_stream {
    my ($text) = @_;
    my @raw_lines = split_lines($text);
    my @code_lines;
    my @chunks;
    my @line_starts;
    my $offset           = 0;
    my $prev_had_comment = 0;

    my $idx = 0;
    for my $raw (@raw_lines) {
        $idx++;
        (my $line = $raw) =~ s/\r\z//;
        my ($code, $had_comment) = strip_tex_comment($line);
        push @code_lines, $code;
        my $code_piece = $code;
        if ($prev_had_comment) {
            $code_piece =~ s/^[ \t]+//;
        }
        push @line_starts, [ $offset, $idx ];
        if (trim($code) eq '' && !$had_comment) {
            push @chunks, "\n\n";
            $offset += 2;
        } elsif ($had_comment) {
            push @chunks, $code_piece;
            $offset += length($code_piece);
        } else {
            push @chunks, $code_piece . "\n";
            $offset += length($code_piece) + 1;
        }
        $prev_had_comment = $had_comment;
    }
    return (join('', @chunks), \@line_starts, \@code_lines);
}

sub offset_to_line {
    my ($line_starts, $offset) = @_;
    my $lo  = 0;
    my $hi  = scalar(@$line_starts) - 1;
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

sub skip_ws {
    my ($text, $pos) = @_;
    my $n = length($text);
    while ($pos < $n) {
        my $ch = substr($text, $pos, 1);
        last unless $ch eq ' ' || $ch eq "\t" || $ch eq "\n" || $ch eq "\r";
        $pos++;
    }
    return $pos;
}

sub consume_balanced {
    my ($text, $pos, $open_ch, $close_ch) = @_;
    my $n = length($text);
    return (undef, $pos) if $pos >= $n || substr($text, $pos, 1) ne $open_ch;
    my $depth       = 0;
    my $brace_depth = 0;
    my $start       = $pos + 1;
    my $i           = $pos;
    while ($i < $n) {
        my $ch = substr($text, $i, 1);
        if ($ch eq '\\' && $i + 1 < $n) {
            $i += 2;
            next;
        }
        if ($open_ch eq '[') {
            if ($ch eq '{') {
                $brace_depth++;
            } elsif ($ch eq '}' && $brace_depth > 0) {
                $brace_depth--;
            } elsif ($brace_depth == 0) {
                if ($ch eq '[') {
                    $depth++;
                } elsif ($ch eq ']') {
                    $depth--;
                    if ($depth == 0) {
                        return (substr($text, $start, $i - $start), $i + 1);
                    }
                }
            }
        } else {
            if ($ch eq $open_ch) {
                $depth++;
            } elsif ($ch eq $close_ch) {
                $depth--;
                if ($depth == 0) {
                    return (substr($text, $start, $i - $start), $i + 1);
                }
            }
        }
        $i++;
    }
    return (undef, $pos);
}

sub count_char {
    my ($s, $ch) = @_;
    my $c   = 0;
    my $pos = 0;
    while ((my $idx = index($s, $ch, $pos)) != -1) {
        $c++;
        $pos = $idx + 1;
    }
    return $c;
}

sub extract_sentence_context {
    my ($code_lines, $line_no, $is_table) = @_;
    return '' if !@$code_lines || $line_no < 1 || $line_no > @$code_lines;
    my $idx  = $line_no - 1;
    my $line = trim($code_lines->[$idx]);

    if ($is_table) {
        if ($line =~ /\\(?:sub)?caption\b/) {
            my @pieces = ($line);
            my $depth  = count_char($line, '{') - count_char($line, '}');
            my $j      = $idx + 1;
            while ($depth > 0 && $j < @$code_lines && $j < $idx + 15) {
                my $nxt = trim($code_lines->[$j]);
                push @pieces, $nxt;
                $depth += count_char($nxt, '{') - count_char($nxt, '}');
                $j++;
            }
            my $res = join(' ', @pieces);
            $res =~ s/\s+/ /g;
            return trim($res);
        }
        my $start = $idx;
        while ($start > 0) {
            my $prev = trim($code_lines->[$start - 1]);
            if ($prev eq ''
                || $prev =~ /\\\\\z/
                || $prev =~ /^\\(toprule|midrule|bottomrule|hline|cline|begin|end|caption|label)\b/)
            {
                last;
            }
            $start--;
        }
        my $end = $idx;
        while ($end < $#$code_lines && trim($code_lines->[$end]) !~ /\\\\\z/) {
            my $nxt = trim($code_lines->[$end + 1]);
            if ($nxt eq '' || $nxt =~ /^\\(toprule|midrule|bottomrule|hline|cline|end)\b/) {
                last;
            }
            $end++;
        }
        my $res = join(' ', map { trim($code_lines->[$_]) } ($start .. $end));
        $res =~ s/\s+/ /g;
        return trim($res);
    }

    if ($line ne '') {
        my $start = $idx;
        while ($start > 0) {
            my $prev = trim($code_lines->[$start - 1]);
            last if $prev eq '';
            last if $prev =~ /^\\(begin|end|section|subsection|subsubsection|paragraph|label|input|include|includegraphics|centering)\b/;
            last if $prev =~ /[.!?]['"\)\}\]]*\z/ || $prev =~ /\\\\\z/;
            last if index($prev, '\\caption') == 0 && count_char($prev, '{') <= count_char($prev, '}');
            $start--;
        }
        my $end = $idx;
        while ($end < $#$code_lines) {
            my $cur = trim($code_lines->[$end]);
            last if $cur =~ /[.!?]['"\)\}\]]*\z/ || $cur =~ /\\\\\z/;
            my $nxt = trim($code_lines->[$end + 1]);
            last if $nxt eq ''
                || $nxt =~ /^\\(begin|end|section|subsection|subsubsection|paragraph|parahead|item|label|input|include|includegraphics)\b/;
            $end++;
        }
        my $res = join(' ', map { trim($code_lines->[$_]) } ($start .. $end));
        $res =~ s/\s+/ /g;
        return trim($res);
    }
    return '';
}

sub extract_citations_from_tex {
    my ($rel_path, $text) = @_;
    my ($stream, $line_starts, $code_lines) = build_tex_stream($text);
    my $is_table = (index($rel_path, $TABS_PREFIX) == 0) ? 1 : 0;
    my @citations;
    my @nocite_stars;
    my $n = length($stream);
    my $i = 0;

    while ($i < $n) {
        if (substr($stream, $i, 1) ne '\\') {
            $i++;
            next;
        }
        my $bs_start = $i;
        while ($i < $n && substr($stream, $i, 1) eq '\\') {
            $i++;
        }
        my $bs_count = $i - $bs_start;
        next if $bs_count % 2 == 0;

        my $cmd_start  = $i - 1;
        my $name_start = $i;
        while ($i < $n && substr($stream, $i, 1) =~ /\p{L}/) {
            $i++;
        }
        my $cmd = substr($stream, $name_start, $i - $name_start);
        if ($cmd eq '') {
            $i++;
            next;
        }
        my $is_cite = ($cmd =~ /\A(?:[Cc]ite[A-Za-z]*|nocite|parencite|textcite|autocite)\z/) ? 1 : 0;
        next if !$is_cite || $NON_KEY_CITE_COMMANDS{ lc($cmd) };

        my $pstart       = ($cmd_start > 40) ? ($cmd_start - 40) : 0;
        my $prefix_slice = substr($stream, $pstart, $cmd_start - $pstart);
        next if $prefix_slice =~ $DEF_PREFIX_RE;

        my $pos = $i;
        if ($pos < $n && substr($stream, $pos, 1) eq '*') {
            $pos++;
        }
        while (1) {
            my $p2 = skip_ws($stream, $pos);
            if ($p2 < $n && substr($stream, $p2, 1) eq '[') {
                my ($opt, $p3) = consume_balanced($stream, $p2, '[', ']');
                last unless defined $opt;
                $pos = $p3;
            } else {
                last;
            }
        }
        my $p2 = skip_ws($stream, $pos);
        next if $p2 >= $n || substr($stream, $p2, 1) ne '{';
        my ($arg, $end_pos) = consume_balanced($stream, $p2, '{', '}');
        next unless defined $arg;

        my $lno       = offset_to_line($line_starts, $cmd_start);
        my $is_nocite = ($cmd eq 'nocite') ? 1 : 0;
        my @raw_keys  = grep { $_ ne '' } map { trim($_) } split /,/, $arg;
        if ($is_nocite && scalar(@raw_keys) == 1 && $raw_keys[0] eq '*') {
            push @nocite_stars, "$rel_path:$lno";
            $i = $end_pos;
            next;
        }
        my @keys = grep { !($is_nocite && $_ eq '*') } @raw_keys;
        if (@keys) {
            my $sentence = $is_nocite ? '' : extract_sentence_context($code_lines, $lno, $is_table);
            push @citations, {
                file      => $rel_path,
                line      => $lno,
                command   => '\\' . $cmd,
                keys      => \@keys,
                is_nocite => $is_nocite,
                sentence  => $sentence,
            };
        }
        $i = $end_pos;
    }

    return (\@citations, \@nocite_stars);
}

sub extract_includes_and_refs {
    my ($text) = @_;
    my ($stream) = build_tex_stream($text);
    my %inputs;
    my %refs;
    my $n = length($stream);
    my $i = 0;

    my %ref_cmds = map { $_ => 1 } (
        'ref', 'eqref', 'autoref', 'figref', 'tabref', 'eqnref', 'algref', 'cref', 'Cref'
    );

    while ($i < $n) {
        if (substr($stream, $i, 1) ne '\\') {
            $i++;
            next;
        }
        my $bs_start = $i;
        while ($i < $n && substr($stream, $i, 1) eq '\\') {
            $i++;
        }
        next if ($i - $bs_start) % 2 == 0;

        my $name_start = $i;
        while ($i < $n && substr($stream, $i, 1) =~ /\p{L}/) {
            $i++;
        }
        my $cmd = substr($stream, $name_start, $i - $name_start);
        if ($cmd eq 'input' || $cmd eq 'include') {
            my $p = skip_ws($stream, $i);
            if ($p < $n && substr($stream, $p, 1) eq '{') {
                my ($arg, $end_p) = consume_balanced($stream, $p, '{', '}');
                if (defined $arg) {
                    $inputs{ trim($arg) } = 1;
                    $i = $end_p;
                    next;
                }
            }
        } elsif ($ref_cmds{$cmd}) {
            my $p = $i;
            if ($p < $n && substr($stream, $p, 1) eq '*') {
                $p++;
            }
            $p = skip_ws($stream, $p);
            if ($p < $n && substr($stream, $p, 1) eq '{') {
                my ($arg, $end_p) = consume_balanced($stream, $p, '{', '}');
                if (defined $arg) {
                    for my $item (split /,/, $arg) {
                        my $t = trim($item);
                        $refs{$t} = 1 if $t ne '';
                    }
                    $i = $end_p;
                    next;
                }
            }
        }
    }
    return (\%inputs, \%refs);
}

sub extract_labels {
    my ($text) = @_;
    my ($stream) = build_tex_stream($text);
    my %labels;
    while ($stream =~ /(?<!\\)\\label\s*\{([^}]*)\}/g) {
        my $lbl = trim($1);
        $labels{$lbl} = 1 if $lbl ne '';
    }
    return \%labels;
}

sub normalize_title {
    my ($raw) = @_;
    return '' if !defined($raw) || $raw eq '';
    my $s = $raw;
    $s =~ s/\\['"`^~=.uvHc]\s*\{?([A-Za-z])\}?/$1/g;
    $s =~ s/\\[A-Za-z]+\*?/ /g;
    $s =~ tr/{}//d;
    $s = lc($s);
    $s =~ s/[^a-z0-9]+/ /g;
    return trim($s);
}

sub normalize_doi {
    my ($raw) = @_;
    return '' if !defined($raw) || $raw eq '';
    my $s = trim(strip_chars(trim($raw), '{}'));
    $s =~ s{^https?://(?:dx\.)?doi\.org/}{}i;
    $s =~ s/^doi:\s*//i;
    return lc(trim($s));
}

sub parse_bib {
    my ($text) = @_;
    my @line_offsets;
    my $len  = length($text);
    my $lpos = 0;
    my $lidx = 1;
    while ($lpos < $len) {
        push @line_offsets, [ $lpos, $lidx++ ];
        my $nl = index($text, "\n", $lpos);
        last if $nl == -1;
        $lpos = $nl + 1;
    }

    my @entries;
    my %strings;
    my @at_in_comments;
    my @manual_check_titles;
    my @parse_errors;

    my $in_manual_block = 0;
    my $n               = $len;
    my $i               = 0;

    my $lineno_at = sub {
        my ($off) = @_;
        return offset_to_line(\@line_offsets, $off);
    };

    my $read_value_piece = sub {
        my ($p) = @_;
        $p = skip_ws($text, $p);
        return (undef, $p) if $p >= $n;
        my $ch = substr($text, $p, 1);
        if ($ch eq '{') {
            my $depth = 0;
            my $start = $p + 1;
            my $j     = $p;
            while ($j < $n) {
                my $c = substr($text, $j, 1);
                if ($c eq '{') {
                    $depth++;
                } elsif ($c eq '}') {
                    $depth--;
                    if ($depth == 0) {
                        return (substr($text, $start, $j - $start), $j + 1);
                    }
                }
                $j++;
            }
            push @parse_errors, "unclosed brace in field value starting at line " . $lineno_at->($p);
            return (substr($text, $start), $n);
        }
        if ($ch eq '"') {
            my $depth = 0;
            my $start = $p + 1;
            my $j     = $p + 1;
            while ($j < $n) {
                my $c = substr($text, $j, 1);
                if ($c eq '\\' && $j + 1 < $n) {
                    $j += 2;
                    next;
                }
                if ($c eq '{') {
                    $depth++;
                } elsif ($c eq '}' && $depth > 0) {
                    $depth--;
                } elsif ($c eq '"' && $depth == 0) {
                    return (substr($text, $start, $j - $start), $j + 1);
                }
                $j++;
            }
            push @parse_errors, "unclosed string in field value starting at line " . $lineno_at->($p);
            return (substr($text, $start), $n);
        }
        pos($text) = $p;
        if ($text =~ /\G([^\s,})#]+)/gc) {
            my $token = $1;
            my $new_p = pos($text);
            my $val   = exists($strings{ lc($token) }) ? $strings{ lc($token) } : $token;
            return ($val, $new_p);
        }
        return ('', $p);
    };

    my $read_field_value = sub {
        my ($p) = @_;
        my @parts;
        my $piece;
        ($piece, $p) = $read_value_piece->($p);
        return ('', $p) unless defined $piece;
        push @parts, $piece;
        while (1) {
            my $p2 = skip_ws($text, $p);
            if ($p2 < $n && substr($text, $p2, 1) eq '#') {
                ($piece, $p) = $read_value_piece->($p2 + 1);
                last unless defined $piece;
                push @parts, $piece;
            } else {
                last;
            }
        }
        return (join('', @parts), $p);
    };

    while ($i < $n) {
        my $line_start = $i;
        my $nl         = index($text, "\n", $i);
        my $line_end   = ($nl == -1) ? $n : ($nl + 1);
        my $raw_line   = substr($text, $line_start, $line_end - $line_start);
        $raw_line =~ s/[\r\n]+\z//;
        (my $stripped = $raw_line) =~ s/^[ \t]+//;

        if ($stripped eq '') {
            $i = $line_end;
            next;
        }

        if (substr($stripped, 0, 1) eq '%') {
            my $lno = $lineno_at->($line_start);
            if ($stripped =~ /^%%\s*Needs\s+manual\s+check\b/i) {
                $in_manual_block = 1;
            } elsif (substr($stripped, 0, 2) eq '%%' && $in_manual_block) {
                $in_manual_block = 0;
            }

            if (index($stripped, '@') >= 0) {
                push @at_in_comments, [ $lno, $stripped ];
            }

            if ($in_manual_block && substr($stripped, 0, 2) ne '%%') {
                (my $body = $stripped) =~ s/^%+//;
                $body = trim($body);
                my $title_candidate;
                if ($body =~ /^["\x{201C}](.+?)["\x{201D}]/) {
                    $title_candidate = trim($1);
                } elsif ($body =~ /^([^\x{2014}\x{2013}]+?)\s*(?:\x{2014}|\x{2013}|--)\s*/) {
                    $title_candidate = strip_chars(trim($1), "\"'");
                }
                if (defined($title_candidate) && $title_candidate ne '') {
                    my $norm = normalize_title($title_candidate);
                    if ($norm ne '') {
                        push @manual_check_titles, [ $lno, $title_candidate, $norm ];
                    }
                }
            }
            $i = $line_end;
            next;
        }

        my $at_idx = index($text, '@', $i);
        if ($at_idx == -1 || $at_idx >= $line_end) {
            $i = $line_end;
            next;
        }

        $in_manual_block = 0;
        my $entry_line = $lineno_at->($at_idx);
        pos($text) = $at_idx;
        if ($text !~ /\G@\s*([A-Za-z]+)\s*([{(])/gc) {
            push @parse_errors, "malformed '\@' directive at line $entry_line";
            $i = $at_idx + 1;
            next;
        }

        my $etype      = lc($1);
        my $open_ch    = $2;
        my $close_ch   = ($open_ch eq '{') ? '}' : ')';
        my $body_start = pos($text);

        if ($etype eq 'preamble' || $etype eq 'comment') {
            my $depth = 1;
            my $j     = $body_start;
            my $in_q  = 0;
            while ($j < $n && $depth > 0) {
                my $c = substr($text, $j, 1);
                if ($c eq '\\' && $j + 1 < $n && $in_q) {
                    $j += 2;
                    next;
                }
                if ($c eq '"' && $depth == 1) {
                    $in_q = !$in_q;
                } elsif (!$in_q) {
                    if ($c eq $open_ch) {
                        $depth++;
                    } elsif ($c eq $close_ch) {
                        $depth--;
                    }
                }
                $j++;
            }
            if ($depth != 0) {
                push @parse_errors, "unclosed \@$etype starting at line $entry_line";
            }
            $i = $j;
            next;
        }

        if ($etype eq 'string') {
            my $j = skip_ws($text, $body_start);
            pos($text) = $j;
            if ($text =~ /\G([A-Za-z0-9_:-]+)\s*=/gc) {
                my $sname = lc($1);
                my $after = pos($text);
                my $sval;
                ($sval, $j) = $read_field_value->($after);
                $strings{$sname} = $sval;
            }
            $j = skip_ws($text, $j);
            if ($j < $n && substr($text, $j, 1) eq $close_ch) {
                $i = $j + 1;
            } else {
                my $depth = 1;
                while ($j < $n && $depth > 0) {
                    my $c = substr($text, $j, 1);
                    if ($c eq $open_ch) {
                        $depth++;
                    } elsif ($c eq $close_ch) {
                        $depth--;
                    }
                    $j++;
                }
                $i = $j;
            }
            next;
        }

        my $j         = skip_ws($text, $body_start);
        my $key_start = $j;
        while ($j < $n) {
            my $c = substr($text, $j, 1);
            last if $c eq ',' || $c eq "\r" || $c eq "\n" || $c eq $close_ch;
            $j++;
        }
        my $key = trim(substr($text, $key_start, $j - $key_start));
        if ($key eq '') {
            push @parse_errors, "missing citekey in \@$etype at line $entry_line";
        }
        $j = skip_ws($text, $j);
        if ($j < $n && substr($text, $j, 1) eq ',') {
            $j++;
        }

        my %fields;
        my $closed = 0;
        while ($j < $n) {
            $j = skip_ws($text, $j);
            last if $j >= $n;
            my $cur = substr($text, $j, 1);
            if ($cur eq $close_ch) {
                $closed = 1;
                $j++;
                last;
            }
            if ($cur eq ',') {
                $j++;
                next;
            }
            pos($text) = $j;
            if ($text !~ /\G([A-Za-z0-9_:-]+)\s*=/gc) {
                if ($cur eq '@') {
                    my $label = ($key ne '') ? $key : $etype;
                    push @parse_errors, "unclosed entry '$label' starting at line $entry_line";
                    last;
                }
                push @parse_errors, "unexpected syntax in entry '$key' at line " . $lineno_at->($j);
                while ($j < $n) {
                    my $c = substr($text, $j, 1);
                    last if $c eq ',' || $c eq $close_ch || $c eq "\n";
                    $j++;
                }
                if ($j < $n && substr($text, $j, 1) eq ',') {
                    $j++;
                }
                next;
            }
            my $fname = lc($1);
            my $after = pos($text);
            my $fval;
            ($fval, $j) = $read_field_value->($after);
            $fields{$fname} = trim($fval);
            $j = skip_ws($text, $j);
            if ($j < $n && substr($text, $j, 1) eq ',') {
                $j++;
            }
        }

        if (!$closed) {
            my $label = ($key ne '') ? $key : $etype;
            push @parse_errors, "unclosed entry '$label' starting at line $entry_line";
        }

        push @entries, {
            key    => $key,
            type   => $etype,
            line   => $entry_line,
            fields => \%fields,
        };
        $i = $j;
    }

    return {
        entries             => \@entries,
        at_in_comments      => \@at_in_comments,
        manual_check_titles => \@manual_check_titles,
        parse_errors        => \@parse_errors,
    };
}

sub is_arxiv_only {
    my ($entry) = @_;
    my $f              = $entry->{fields};
    my $archive_prefix = lc(trim($f->{archiveprefix} // ''));
    my $journal        = trim($f->{journal}          // '');
    my $booktitle      = trim($f->{booktitle}        // '');
    my $howpub         = trim($f->{howpublished}     // '');
    my $note           = trim($f->{note}             // '');
    my $eprint         = trim($f->{eprint}           // '');

    my $venue_text     = join(' ', grep { $_ ne '' } ($journal, $booktitle));
    my $venue_is_arxiv = ($venue_text =~ /\b(?:arxiv|corr)\b/i) ? 1 : 0;

    return 0 if $venue_text ne '' && !$venue_is_arxiv;
    return 1 if $archive_prefix eq 'arxiv';
    return 1 if $eprint ne '' && ($venue_text eq '' || $venue_is_arxiv);
    return 1 if $venue_is_arxiv;
    return 1 if "$howpub $note" =~ /\barxiv\b/i;
    return 0;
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

sub index_of {
    my ($arr_ref, $target) = @_;
    for my $idx (0 .. $#$arr_ref) {
        return $idx if $arr_ref->[$idx] eq $target;
    }
    return -1;
}

sub parse_refs_index_links {
    my ($index_text, $base_dir, $root) = @_;
    my %mapping;
    my @broken;
    my $in_notes_table = 0;
    my $cite_col;
    my $note_col;

    for my $raw (split_lines($index_text)) {
        (my $line = $raw) =~ s/\r\z//;
        if (substr($line, 0, 1) eq '#') {
            $in_notes_table = 0;
            $cite_col       = undef;
            $note_col       = undef;
            next;
        }
        my $cells = split_md_row($line);
        if (!defined $cells) {
            if ($in_notes_table) {
                $in_notes_table = 0;
                $cite_col       = undef;
                $note_col       = undef;
            }
            next;
        }
        next if is_md_separator($cells);
        my @lower = map { lc($_) } @$cells;
        if (!$in_notes_table) {
            my $ci = index_of(\@lower, 'citekey');
            my $ni = index_of(\@lower, 'note');
            if ($ci >= 0 && $ni >= 0) {
                $in_notes_table = 1;
                $cite_col       = $ci;
                $note_col       = $ni;
            }
            next;
        }
        next if $cite_col >= @$cells || $note_col >= @$cells;
        my $key = trim(strip_chars(trim($cells->[$cite_col]), '`'));
        next if $key eq '' || substr($key, 0, 1) eq '<';
        my $note_cell = trim($cells->[$note_col]);
        my $target;
        if ($note_cell =~ /\[[^\]]*\]\(([^)]+)\)/) {
            $target = trim($1);
        } else {
            $target = trim(strip_chars($note_cell, '`'));
        }
        next if $target eq '' || $target eq "\x{2014}" || $target eq '-' || $target eq 'none' || $target eq 'n/a';

        my $cand;
        if (index($target, 'notes/') == 0 || index($target, $MATES_PREFIX) == 0) {
            $cand = "$root/$target";
        } else {
            $cand = "$base_dir/$target";
        }
        my $resolved;
        eval { $resolved = ensure_regular_file($cand, $root); };
        if ($@) {
            push @broken, [ $key, $target ];
        } else {
            $mapping{$key} = rel_to_root($resolved, $root);
        }
    }

    return (\%mapping, \@broken);
}

sub resolve_notes {
    my ($root, $manifest_entries_ref) = @_;
    my %notes;
    my @broken_links;

    # 1. notes/refs/refs_index.md
    my $refs_dir   = "$root/$REFS_DIR_REL";
    my $index_path = "$root/$REFS_INDEX_REL";
    if (path_exists_or_symlink($index_path)) {
        my $idx_text = safe_read_text($index_path, $root);
        my ($idx_map, $idx_broken) = parse_refs_index_links($idx_text, $refs_dir, $root);
        push @broken_links, @$idx_broken;
        for my $key (sort keys %$idx_map) {
            my $rel = $idx_map->{$key};
            my $fm  = parse_frontmatter(safe_read_text("$root/$rel", $root)) || {};
            my $depth = ($fm->{depth} // '') ne '' ? $fm->{depth} : 'native';
            $notes{$key} = {
                path   => $rel,
                origin => "$REFS_DIR_REL (refs_index)",
                depth  => $depth,
            };
        }
    }

    # 2. Fallback scan of notes/refs/*.md frontmatter `bibkey:`
    if (path_exists_or_symlink($refs_dir)) {
        if (!-d $refs_dir) {
            die "not a directory: $REFS_DIR_REL\n";
        }
        my @found;
        walk_dir_matching($refs_dir, $REFS_DIR_REL, qr/\.md\z/, \@found);
        for my $pair (@found) {
            my ($full, $rel) = @$pair;
            next if basename($full) eq 'refs_index.md';
            my $fm = parse_frontmatter(safe_read_text($full, $root));
            next unless defined $fm;
            my $bkey = strip_chars(trim($fm->{bibkey} // ''), '`');
            if ($bkey ne '' && !exists $notes{$bkey}) {
                my $depth = ($fm->{depth} // '') ne '' ? $fm->{depth} : 'native';
                $notes{$bkey} = {
                    path   => $rel,
                    origin => "$REFS_DIR_REL (frontmatter)",
                    depth  => $depth,
                };
            }
        }
    }

    # 3. Registered mates/*/metds/refs/** ONLY
    my %registered_set = map { $_ => 1 } @$manifest_entries_ref;
    my @mates_ref_mds;
    for my $key (@$manifest_entries_ref) {
        my @parts = grep { $_ ne '' } split m{/}, $key;
        if (@parts >= 4 && $parts[1] eq 'metds' && $parts[2] eq 'refs' && $key =~ /\.md\z/) {
            push @mates_ref_mds, $key;
        }
    }
    @mates_ref_mds = sort @mates_ref_mds;

    # Check registered refs_index.md files under mates/*/metds/refs/ first
    for my $key (@mates_ref_mds) {
        next unless basename($key) eq 'refs_index.md';
        my $p = "$root/$MATES_PREFIX$key";
        next unless path_exists_or_symlink($p);
        my $idx_text = safe_read_text($p, $root);
        my ($idx_map, undef) = parse_refs_index_links($idx_text, dirname($p), $root);
        for my $bkey (sort keys %$idx_map) {
            my $rel = $idx_map->{$bkey};
            next unless index($rel, $MATES_PREFIX) == 0;
            my $sub_key = substr($rel, length($MATES_PREFIX));
            next unless $registered_set{$sub_key};
            if (!exists $notes{$bkey}) {
                my $fm    = parse_frontmatter(safe_read_text("$root/$rel", $root)) || {};
                my $depth = ($fm->{depth} // '') ne '' ? $fm->{depth} : 'imported';
                $notes{$bkey} = {
                    path   => $rel,
                    origin => 'mates (MANIFEST-registered)',
                    depth  => $depth,
                };
            }
        }
    }

    # Scan frontmatter of each registered mates/*/metds/refs/**/*.md
    for my $key (@mates_ref_mds) {
        next if basename($key) eq 'refs_index.md';
        my $p = "$root/$MATES_PREFIX$key";
        next unless path_exists_or_symlink($p);
        my $rel = $MATES_PREFIX . $key;
        my $fm  = parse_frontmatter(safe_read_text($p, $root));
        next unless defined $fm;
        my $bkey = strip_chars(trim($fm->{bibkey} // ''), '`');
        if ($bkey ne '' && !exists $notes{$bkey}) {
            my $depth = ($fm->{depth} // '') ne '' ? $fm->{depth} : 'imported';
            $notes{$bkey} = {
                path   => $rel,
                origin => 'mates (MANIFEST-registered)',
                depth  => $depth,
            };
        }
    }

    return (\%notes, \@broken_links);
}

sub resolve_scope_files {
    my ($root, $all_tex_ref, $section_args_ref) = @_;
    return @$all_tex_ref unless @$section_args_ref;

    my %all_tex_set = map { $_ => 1 } @$all_tex_ref;
    my %label_to_file;
    for my $rel (@$all_tex_ref) {
        if (index($rel, $TABS_PREFIX) == 0 || index($rel, $FIGS_PREFIX) == 0) {
            my $lbls = extract_labels(safe_read_text("$root/$rel", $root));
            for my $lbl (keys %$lbls) {
                $label_to_file{$lbl} = $rel;
            }
        }
    }

    my %selected;
    for my $arg (@$section_args_ref) {
        my $cand     = File::Spec->file_name_is_absolute($arg) ? $arg : "$root/$arg";
        my $resolved = ensure_regular_file($cand, $root);
        my $rel      = rel_to_root($resolved, $root);
        $selected{$rel} = 1;

        my $text = safe_read_text($resolved, $root);
        my ($inputs, $refs) = extract_includes_and_refs($text);
        for my $inc (keys %$inputs) {
            (my $inc_clean = $inc) =~ s/^[.\/]+//;
            $inc_clean .= '.tex' unless $inc_clean =~ /\.tex\z/;
            for my $candidate_rel ("$ROOT_MARKER_DIR/$inc_clean", $inc_clean) {
                if ($all_tex_set{$candidate_rel}) {
                    $selected{$candidate_rel} = 1;
                }
            }
        }
        for my $r (keys %$refs) {
            if (exists $label_to_file{$r}) {
                $selected{ $label_to_file{$r} } = 1;
            }
        }
    }

    return sort keys %selected;
}

sub cmd_scan {
    my ($root, $section_args_ref) = @_;
    my @all_tex   = collect_manuscript_tex($root);
    my @scope_tex = resolve_scope_files($root, \@all_tex, $section_args_ref);
    my %scope_set = map { $_ => 1 } @scope_tex;

    # 1. Extract citations from whole manuscript
    my @all_citations;
    my @nocite_stars;
    for my $rel (@all_tex) {
        my $text = safe_read_text("$root/$rel", $root);
        my ($cites, $stars) = extract_citations_from_tex($rel, $text);
        push @all_citations, @$cites;
        push @nocite_stars,  @$stars;
    }

    my %cited_locations;
    for my $c (@all_citations) {
        for my $k (@{ $c->{keys} }) {
            push @{ $cited_locations{$k} }, $c;
        }
    }

    # 2. Parse reference.bib
    my $bib_path   = "$root/$BIB_REL";
    my $bib_exists = path_exists_or_symlink($bib_path);
    my $bib_data;
    if ($bib_exists) {
        $bib_data = parse_bib(safe_read_text($bib_path, $root));
    } else {
        $bib_data = {
            entries             => [],
            at_in_comments      => [],
            manual_check_titles => [],
            parse_errors        => [],
        };
    }

    my $entries = $bib_data->{entries};
    my %bib_by_key;
    my %key_counts;
    my %lower_key_map;
    my %title_map;
    my %doi_map;
    my @missing_req;
    my @arxiv_only;

    for my $e (@$entries) {
        my $k = $e->{key};
        if ($k ne '') {
            push @{ $key_counts{$k} },        $e->{line};
            push @{ $lower_key_map{ lc($k) } }, [ $k, $e->{line} ];
            if (!exists $bib_by_key{$k}) {
                $bib_by_key{$k} = $e;
            }
        }
        my $disp_key = ($k ne '') ? $k : "<line $e->{line}>";
        my $ntitle   = normalize_title($e->{fields}{title} // '');
        if ($ntitle ne '') {
            push @{ $title_map{$ntitle} }, [ $disp_key, $e->{line} ];
        }
        my $ndoi = normalize_doi($e->{fields}{doi} // '');
        if ($ndoi ne '') {
            push @{ $doi_map{$ndoi} }, [ $disp_key, $e->{line} ];
        }

        my $req_spec = $REQUIRED_FIELDS{ $e->{type} } || ['title'];
        my @missing;
        for my $req (@$req_spec) {
            if (ref($req) eq 'ARRAY') {
                my $has_one = 0;
                for my $opt (@$req) {
                    if (trim($e->{fields}{$opt} // '') ne '') {
                        $has_one = 1;
                        last;
                    }
                }
                push @missing, join('/', @$req) unless $has_one;
            } else {
                if (trim($e->{fields}{$req} // '') eq '') {
                    push @missing, $req;
                }
            }
        }
        if (@missing) {
            push @missing_req, [ $disp_key, $e->{type}, $e->{line}, \@missing ];
        }

        if (is_arxiv_only($e)) {
            push @arxiv_only, $e;
        }
    }

    my @dup_keys = grep { scalar(@{ $key_counts{$_} }) > 1 } sort keys %key_counts;
    my @case_dup_keys;
    for my $lk (sort keys %lower_key_map) {
        my %uniq = map { $_->[0] => 1 } @{ $lower_key_map{$lk} };
        push @case_dup_keys, $lk if scalar(keys %uniq) > 1;
    }
    my @dup_titles = grep { scalar(@{ $title_map{$_} }) > 1 } sort keys %title_map;
    my @dup_dois   = grep { scalar(@{ $doi_map{$_} }) > 1 } sort keys %doi_map;

    my @manual_overlaps;
    for my $mc (@{ $bib_data->{manual_check_titles} }) {
        my ($lno, $raw_title, $norm_title) = @$mc;
        if (exists $title_map{$norm_title}) {
            my @matched_keys = map { $_->[0] } @{ $title_map{$norm_title} };
            push @manual_overlaps, [ $lno, $raw_title, \@matched_keys ];
        }
    }

    # 3. Diff keys against bib
    my @cited_keys     = sort keys %cited_locations;
    my @bib_keys       = sort keys %bib_by_key;
    my @undefined_keys = grep { !exists $bib_by_key{$_} } @cited_keys;
    my @uncited_keys   = grep { !exists $cited_locations{$_} } @bib_keys;

    # 4. Resolve reading notes
    my @manifest_entries = parse_manifest_entries($root);
    my ($notes_map, $broken_index_links) = resolve_notes($root, \@manifest_entries);

    my %scoped_sentences;
    for my $c (@all_citations) {
        next if $c->{is_nocite} || !$scope_set{ $c->{file} };
        for my $k (@{ $c->{keys} }) {
            push @{ $scoped_sentences{$k} }, $c;
        }
    }

    my @missing_note_keys = sort grep { !exists $notes_map->{$_} } keys %scoped_sentences;
    my @shallow_note_keys = sort grep {
        exists $notes_map->{$_} && $notes_map->{$_}{depth} eq 'abstract-and-intro'
    } keys %scoped_sentences;

    my $hygiene_count =
          scalar(@{ $bib_data->{parse_errors} })
        + scalar(@dup_keys)
        + scalar(@case_dup_keys)
        + scalar(@dup_titles)
        + scalar(@dup_dois)
        + scalar(@missing_req)
        + scalar(@{ $bib_data->{at_in_comments} })
        + scalar(@manual_overlaps)
        + scalar(@$broken_index_links);

    my $finding_count =
          scalar(@undefined_keys)
        + $hygiene_count
        + scalar(@missing_note_keys)
        + scalar(@shallow_note_keys);

    # Print structured report
    my $scope_label = @$section_args_ref ? join(', ', @scope_tex) : 'all';
    print "# Citation Scan (scope: $scope_label)\n";
    printf "Summary: %d cited key(s), %d bib entry/entries, %d undefined, %d uncited, "
         . "%d bib hygiene defect(s), %d arXiv-only, %d in-scope key(s) without note, "
         . "%d shallow (abstract-and-intro)\n",
        scalar(@cited_keys), scalar(@bib_keys), scalar(@undefined_keys), scalar(@uncited_keys),
        $hygiene_count, scalar(@arxiv_only), scalar(@missing_note_keys), scalar(@shallow_note_keys);
    if (!$bib_exists) {
        print "Note: $BIB_REL is absent.\n";
    }
    if (@nocite_stars) {
        print "Note: \\nocite{*} present at: " . join(', ', sort @nocite_stars) . "\n";
    }

    print "\n## Undefined keys\n";
    if (!@undefined_keys) {
        print "(none)\n";
    } else {
        for my $k (@undefined_keys) {
            my %loc_set;
            for my $c (@{ $cited_locations{$k} }) {
                $loc_set{"$c->{file}:$c->{line}"} = 1;
            }
            my @locs = sort keys %loc_set;
            print "- $k: " . join(', ', @locs) . "\n";
        }
    }

    print "\n## Uncited bib entries\n";
    if (!@uncited_keys) {
        print "(none)\n";
    } else {
        for my $k (@uncited_keys) {
            my $e = $bib_by_key{$k};
            print "- $k (\@$e->{type}, line $e->{line})\n";
        }
    }

    print "\n## Bib hygiene defects\n";
    if ($hygiene_count == 0) {
        print "(none)\n";
    } else {
        for my $err (@{ $bib_data->{parse_errors} }) {
            print "- [parse-error] $err\n";
        }
        for my $k (@dup_keys) {
            print "- [duplicate-key] $k at lines " . join(', ', @{ $key_counts{$k} }) . "\n";
        }
        for my $lk (@case_dup_keys) {
            my $desc = join(', ', map { "$_->[0] (line $_->[1])" } @{ $lower_key_map{$lk} });
            print "- [case-duplicate-key] $lk: $desc\n";
        }
        for my $ntitle (@dup_titles) {
            my $desc = join(', ', map { "$_->[0] (line $_->[1])" } @{ $title_map{$ntitle} });
            print "- [duplicate-title] '$ntitle': $desc\n";
        }
        for my $ndoi (@dup_dois) {
            my $desc = join(', ', map { "$_->[0] (line $_->[1])" } @{ $doi_map{$ndoi} });
            print "- [duplicate-doi] '$ndoi': $desc\n";
        }
        my @sorted_missing = sort {
               $a->[0] cmp $b->[0]
            || $a->[1] cmp $b->[1]
            || $a->[2] <=> $b->[2]
        } @missing_req;
        for my $item (@sorted_missing) {
            my ($k, $etype, $lno, $missing) = @$item;
            print "- [missing-required-fields] $k (\@$etype, line $lno): missing " . join(', ', @$missing) . "\n";
        }
        for my $item (@{ $bib_data->{at_in_comments} }) {
            my ($lno, $line_text) = @$item;
            print "- [at-in-comment] $BIB_REL:$lno: $line_text\n";
        }
        for my $item (@manual_overlaps) {
            my ($lno, $raw_title, $matched_keys) = @$item;
            print "- [manual-check-overlap] $BIB_REL:$lno: \"$raw_title\" overlaps entry/entries "
                . join(', ', sort @$matched_keys) . "\n";
        }
        my @sorted_broken = sort { $a->[0] cmp $b->[0] || $a->[1] cmp $b->[1] } @$broken_index_links;
        for my $item (@sorted_broken) {
            my ($key, $target) = @$item;
            print "- [broken-note-link] $key -> $target (missing on disk)\n";
        }
    }

    print "\n## arXiv-only entries (advisory)\n";
    if (!@arxiv_only) {
        print "(none)\n";
    } else {
        my @sorted_arxiv = sort { $a->{key} cmp $b->{key} || $a->{line} <=> $b->{line} } @arxiv_only;
        for my $e (@sorted_arxiv) {
            my $note_info = $notes_map->{ $e->{key} };
            my $note_str  = $note_info ? $note_info->{path} : 'none';
            my $eprint    = $e->{fields}{eprint} || $e->{fields}{journal} || $e->{fields}{howpublished} || '';
            print "- $e->{key} (\@$e->{type}, line $e->{line}, ref=" . py_repr($eprint) . ", note=$note_str)\n";
        }
    }

    print "\n## Citing sentences by key\n";
    if (!%scoped_sentences) {
        print "(none)\n";
    } else {
        for my $k (sort keys %scoped_sentences) {
            my $note_info = $notes_map->{$k};
            my $header_meta = $note_info
                ? "note=$note_info->{path} | origin=$note_info->{origin} | depth=$note_info->{depth}"
                : 'note=MISSING | depth=none';
            my $bib_tag = exists($bib_by_key{$k}) ? '' : ' [UNDEFINED]';
            print "\n### $k$bib_tag ($header_meta)\n";
            my @sorted_c = sort { $a->{file} cmp $b->{file} || $a->{line} <=> $b->{line} } @{ $scoped_sentences{$k} };
            for my $c (@sorted_c) {
                print "- $c->{file}:$c->{line} ($c->{command}): $c->{sentence}\n";
            }
        }
    }

    return $finding_count > 0 ? 2 : 0;
}

sub cmd_snapshot {
    my ($root) = @_;
    my $current = inputs_digest($root);
    print "inputs_sha256: $current\n";
    return 0;
}

sub cmd_check {
    my ($root, $report_args_ref, $has_current_all) = @_;
    my $current = inputs_digest($root);

    my @reports;
    if (@$report_args_ref) {
        @reports = map { norm_display_path($_) } @$report_args_ref;
    } else {
        if (-d $REPORTS_DIR_REL) {
            opendir my $dh, $REPORTS_DIR_REL or die "cannot open directory $REPORTS_DIR_REL: $!\n";
            my @names = sort grep { $_ =~ $REPORT_GLOB_RE } readdir($dh);
            closedir $dh;
            @reports = map { norm_display_path("$REPORTS_DIR_REL/$_") } @names;
        }
    }

    if (!@reports) {
        print "unknown: no citation audit report\n";
        return 1;
    }

    my $result = 0;
    my @current_all_reports;
    my $parsed_any = 0;

    for my $report (@reports) {
        eval {
            my $fields   = report_fields($report);
            my $expected = $fields->{inputs_sha256} // '';
            my $scope    = $fields->{scope}         // '';
            if ($expected !~ /\Av1:[0-9a-f]{64}\z/ || $scope eq '') {
                die "missing or invalid inputs_sha256 / scope; re-audit\n";
            }
            $parsed_any = 1;
            my $state = ($expected eq $current) ? 'current' : 'stale';
            print "$report: $state (scope: $scope)\n";
            if ($state eq 'current' && $scope eq 'all') {
                push @current_all_reports, $report;
            }
            if ($state eq 'stale' && $result == 0) {
                $result = 2;
            }
        };
        if ($@) {
            (my $err = $@) =~ s/\n\z//;
            print "$report: unknown ($err)\n";
            $result = 1;
        }
    }

    if ($has_current_all) {
        if (@current_all_reports) {
            print "has-current-all: yes (" . join(', ', @current_all_reports) . ")\n";
            return 0;
        }
        print "has-current-all: no\n";
        return $parsed_any ? 2 : 1;
    }

    return $result;
}

sub main {
    my @argv = @_;
    if (!@argv) {
        print STDERR usage();
        return 2;
    }
    if ($argv[0] eq '-h' || $argv[0] eq '--help') {
        print usage();
        return 0;
    }

    my $command = shift @argv;
    my @section_args;
    my @report_args;
    my $has_current_all = 0;

    if ($command eq 'scan') {
        my $i = 0;
        while ($i < @argv) {
            my $a = $argv[$i];
            if ($a eq '-h' || $a eq '--help') {
                print usage();
                return 0;
            } elsif ($a =~ /^--section=(.+)$/s) {
                push @section_args, $1;
                $i++;
            } elsif ($a eq '--section') {
                $i++;
                my $added = 0;
                while ($i < @argv && substr($argv[$i], 0, 1) ne '-') {
                    push @section_args, $argv[$i];
                    $added++;
                    $i++;
                }
                if ($added == 0) {
                    print STDERR "error: --section requires at least one TEX_PATH\n";
                    return 2;
                }
            } else {
                print STDERR "error: unrecognized argument for scan: $a\n";
                return 2;
            }
        }
    } elsif ($command eq 'snapshot') {
        for my $a (@argv) {
            if ($a eq '-h' || $a eq '--help') {
                print usage();
                return 0;
            }
            print STDERR "error: unrecognized argument for snapshot: $a\n";
            return 2;
        }
    } elsif ($command eq 'check') {
        my $end_opts = 0;
        for my $a (@argv) {
            if (!$end_opts && $a eq '--') {
                $end_opts = 1;
                next;
            }
            if (!$end_opts && ($a eq '-h' || $a eq '--help')) {
                print usage();
                return 0;
            }
            if (!$end_opts && $a eq '--has-current-all') {
                $has_current_all = 1;
                next;
            }
            if (!$end_opts && substr($a, 0, 1) eq '-') {
                print STDERR "error: unrecognized argument for check: $a\n";
                return 2;
            }
            push @report_args, $a;
        }
    } else {
        print STDERR "error: unknown subcommand: $command\n" . usage();
        return 2;
    }

    my $root = abs_path(getcwd());
    if (!defined($root) || !-d "$root/$ROOT_MARKER_DIR") {
        print STDERR "unknown: run from the paper root ($ROOT_MARKER_DIR/ absent)\n";
        return 1;
    }

    my $rc;
    eval {
        if ($command eq 'scan') {
            $rc = cmd_scan($root, \@section_args);
        } elsif ($command eq 'snapshot') {
            $rc = cmd_snapshot($root);
        } elsif ($command eq 'check') {
            $rc = cmd_check($root, \@report_args, $has_current_all);
        } else {
            $rc = 1;
        }
    };
    if ($@) {
        (my $err = $@) =~ s/\n\z//;
        print STDERR "error: $err\n";
        return 1;
    }
    return $rc;
}

exit main(@ARGV);
