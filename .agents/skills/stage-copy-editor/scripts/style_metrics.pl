#!/usr/bin/env perl
# Measure prose style dials and check Never words/terms on LaTeX manuscript files.
#
# Strictly read-only on repository files. Matches definitions in
# `.agents/skills/stage-copy-editor/references/style-profile.md` while fixing:
#   1. Strips TeX '%' comments before every metric and Never scan.
#   2. Preserves prose following \parahead{...} and \item / \item[...].
#   3. Strips inline math, citations, refs, and labels before word counts and regexes.
#   4. Handles scoped runs and missing PDF / pdfinfo cleanly for math density.
#   5. Uses exact table-header filtering for `## Never` in notes/style.md and skips LaTeX keys.
#   6. Checks `Never` terms from `## Terminology canon` in notes/notation.md.
#
# Usage:
#   style_metrics.pl [--style notes/style.md] [--notation notes/notation.md]
#                    [--pdf wkdrs/builds/main.pdf] [file ...]
#
# Exit codes: 0 = measured cleanly (no Never violations), 2 = Never word/term violations, 1 = error.

use strict;
use warnings;
use utf8;

use Cwd qw(abs_path);
use Encode qw(decode FB_DEFAULT);
use Fcntl qw(S_ISREG);
use File::Basename qw(basename);
use File::Spec;
use Getopt::Long qw(GetOptionsFromArray :config no_ignore_case permute);
use IPC::Open3 qw(open3);
use POSIX qw(floor ceil);
use Symbol qw(gensym);

binmode STDOUT, ':encoding(UTF-8)';
binmode STDERR, ':encoding(UTF-8)';

# === Repository-specific configuration (shared with STORY; override per repo) ===
my $PROG_NAME             = 'style_metrics.pl';
my $DEFAULT_SECS_DIR      = 'manus/secs';
my $DEFAULT_STYLE_PATH    = 'notes/style.md';
my $DEFAULT_NOTATION_PATH = 'notes/notation.md';
my $DEFAULT_PDF_PATH      = 'wkdrs/builds/main.pdf';
my $DEFAULT_BUILDS_DIR    = 'wkdrs/builds';

my %DISPLAY_MATH_ENVS = map { $_ => 1 } (
    'equation', 'equation*',
    'align', 'align*',
    'gather', 'gather*',
    'multline', 'multline*',
    'flalign', 'flalign*',
    'alignat', 'alignat*',
    'eqnarray', 'eqnarray*',
    'displaymath',
);

my %SKIP_PROSE_ENVS = (
    %DISPLAY_MATH_ENVS,
    map { $_ => 1 } (
        'algorithm', 'algorithm*', 'algorithmic',
        'tabular', 'tabular*', 'tabularx', 'NiceTabular', 'NiceTabular*', 'NiceTabularX',
        'tikzpicture', 'pgfpicture', 'verbatim', 'lstlisting', 'minted', 'promptbox',
    )
);

my %KEY_STRIP_COMMANDS = map { $_ => 1 } (
    'ref', 'eqref', 'autoref', 'figref', 'tabref', 'eqnref',
    'algref', 'cref', 'Cref', 'pageref', 'nameref',
    'label', 'input', 'include', 'includegraphics',
    'bibliography', 'bibliographystyle', 'url', 'nolinkurl',
    'nocite', 'parencite', 'textcite', 'autocite',
    'begin', 'end',
);

my %UNWRAP_TEXT_COMMANDS = map { $_ => 1 } (
    'textbf', 'textit', 'emph', 'texttt', 'textsc', 'textrm', 'textsf',
    'text', 'underline', 'headbf', 'mbox',
);

my $VOICE_RE = qr/\b(we|our|us)\b/iu;

my $HEDGE_RE = qr/\b(?:we believe|it seems|it appears|arguably|somewhat|to some extent|may be able|it is worth noting|presumably|seemingly|might potentially|could potentially)\b/iu;

my $TRANSITION_RE = qr/\b(?:however|moreover|furthermore|additionally|in addition|therefore|thus|consequently|nevertheless|nonetheless|meanwhile|conversely|in contrast|on the other hand|as a result|for example|for instance|specifically|in particular|firstly|secondly|thirdly|finally|in summary|to summarize)\b/iu;

my $STRUCTURAL_ONLY_RE = qr/^\s*\\(?:begin|end|label|input|include|includegraphics|section|subsection|subsubsection|paragraph|subparagraph|bibliography|bibliographystyle|centering|toprule|midrule|bottomrule|hline|cline|FloatBarrier|vspace|hspace|setlength|renewcommand|newcommand|providecommand|tablestyle|bandedtable|topstrut|botstrut|papertoc|appendixtoc|tableofcontents|rowcolor|caption|subcaption)\*?(?:\[[^\]]*\])?(?:\{.*\})?\s*$/;

sub usage {
    return <<"END_USAGE";
usage: $PROG_NAME [-h] [--style STYLE] [--notation NOTATION] [--pdf PDF] [files ...]

Measure prose style dials and Never words/terms over manuscript .tex files.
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

sub path_exists_or_symlink {
    my ($path) = @_;
    my @lst = lstat($path);
    return scalar(@lst) > 0;
}

sub ensure_regular_file {
    my ($path) = @_;
    if (!path_exists_or_symlink($path)) {
        die "missing file: $path\n";
    }
    my @st = stat($path);
    if (!@st) {
        die "cannot stat file: $path: $!\n";
    }
    if (!S_ISREG($st[2])) {
        die "not a regular file: $path\n";
    }
    return 1;
}

sub safe_read_text {
    my ($path) = @_;
    ensure_regular_file($path);
    open my $fh, '<:raw', $path or die "cannot open $path: $!\n";
    local $/;
    my $bytes = <$fh>;
    close $fh;
    $bytes = '' unless defined $bytes;
    return decode('UTF-8', $bytes, FB_DEFAULT);
}

sub split_lines {
    my ($text) = @_;
    return () if !defined($text) || $text eq '';
    my @lines = split /\r\n|\n|\r/, $text, -1;
    pop @lines if @lines && $lines[-1] eq '';
    return @lines;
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

sub strip_tex_comment {
    my ($line) = @_;
    my $bs  = 0;
    my $len = length($line);
    for (my $idx = 0; $idx < $len; $idx++) {
        my $ch = substr($line, $idx, 1);
        if ($ch eq '%' && $bs % 2 == 0) {
            return substr($line, 0, $idx);
        }
        $bs = ($ch eq '\\') ? $bs + 1 : 0;
    }
    return $line;
}

sub leading_backslashes {
    my ($text, $idx) = @_;
    my $c = 0;
    my $j = $idx - 1;
    while ($j >= 0 && substr($text, $j, 1) eq '\\') {
        $c++;
        $j--;
    }
    return $c;
}

sub skip_ws {
    my ($text, $pos) = @_;
    my $n = length($text);
    while ($pos < $n) {
        my $ch = substr($text, $pos, 1);
        last unless $ch eq ' ' || $ch eq "\t";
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

sub strip_inline_math {
    my ($line) = @_;
    my @out;
    my $n = length($line);
    my $i = 0;
    while ($i < $n) {
        my $ch = substr($line, $i, 1);
        if ($ch eq '$' && leading_backslashes($line, $i) % 2 == 0) {
            if ($i + 1 < $n && substr($line, $i + 1, 1) eq '$') {
                my $j     = $i + 2;
                my $found = -1;
                while ($j < $n) {
                    my $idx = index($line, '$$', $j);
                    last if $idx == -1;
                    if (leading_backslashes($line, $idx) % 2 == 0) {
                        $found = $idx + 2;
                        last;
                    }
                    $j = $idx + 1;
                }
                if ($found != -1) {
                    push @out, ' ';
                    $i = $found;
                    next;
                }
            } else {
                my $j     = $i + 1;
                my $found = -1;
                while ($j < $n) {
                    my $idx = index($line, '$', $j);
                    last if $idx == -1;
                    if (leading_backslashes($line, $idx) % 2 == 0) {
                        $found = $idx + 1;
                        last;
                    }
                    $j = $idx + 1;
                }
                if ($found != -1) {
                    push @out, ' ';
                    $i = $found;
                    next;
                }
            }
        }
        if ($ch eq '\\' && $i + 1 < $n && substr($line, $i + 1, 1) eq '(' && leading_backslashes($line, $i) % 2 == 0) {
            my $j     = $i + 2;
            my $found = -1;
            while ($j < $n) {
                my $idx = index($line, '\\)', $j);
                last if $idx == -1;
                if (leading_backslashes($line, $idx) % 2 == 0) {
                    $found = $idx + 2;
                    last;
                }
                $j = $idx + 1;
            }
            if ($found != -1) {
                push @out, ' ';
                $i = $found;
                next;
            }
        }
        push @out, $ch;
        $i++;
    }
    return join('', @out);
}

sub strip_keys_and_macros {
    my ($line, $strip_math, $unwrap_text) = @_;
    $strip_math  = 1 unless defined $strip_math;
    $unwrap_text = 1 unless defined $unwrap_text;

    my $s = $strip_math ? strip_inline_math($line) : $line;
    my @out;
    my $n = length($s);
    my $i = 0;
    while ($i < $n) {
        my $ch = substr($s, $i, 1);
        if ($ch ne '\\') {
            push @out, $ch;
            $i++;
            next;
        }
        my $bs_start = $i;
        while ($i < $n && substr($s, $i, 1) eq '\\') {
            $i++;
        }
        my $bs_count = $i - $bs_start;
        if ($bs_count % 2 == 0) {
            push @out, ' ';
            next;
        }
        my $name_start = $i;
        while ($i < $n && substr($s, $i, 1) =~ /\p{L}/) {
            $i++;
        }
        my $cmd = substr($s, $name_start, $i - $name_start);
        if ($cmd eq '') {
            if ($i < $n) {
                push @out, substr($s, $i, 1);
                $i++;
            }
            next;
        }

        my $is_cite = ($cmd =~ /\A[Cc]ite[A-Za-z]*\z/ && lc($cmd) ne 'citetext') ? 1 : 0;
        if ($is_cite || $KEY_STRIP_COMMANDS{$cmd} || $cmd eq 'todo') {
            my $pos = $i;
            if ($pos < $n && substr($s, $pos, 1) eq '*') {
                $pos++;
            }
            while (1) {
                my $p2 = skip_ws($s, $pos);
                if ($p2 < $n && substr($s, $p2, 1) eq '[') {
                    my ($opt, $p3) = consume_balanced($s, $p2, '[', ']');
                    last if !defined $opt;
                    $pos = $p3;
                } else {
                    last;
                }
            }
            my $p2 = skip_ws($s, $pos);
            if ($p2 < $n && substr($s, $p2, 1) eq '{') {
                my ($arg, $end_pos) = consume_balanced($s, $p2, '{', '}');
                if (defined $arg) {
                    $pos = $end_pos;
                    if ($cmd eq 'algref' && $pos < $n && substr($s, $pos, 1) eq '{') {
                        my (undef, $end_pos2) = consume_balanced($s, $pos, '{', '}');
                        $pos = $end_pos2;
                    }
                }
            }
            push @out, ' ';
            $i = $pos;
            next;
        }

        if ($cmd eq 'href' || $cmd eq 'textcolor') {
            my $p = skip_ws($s, $i);
            if ($p < $n && substr($s, $p, 1) eq '{') {
                my (undef, $p2) = consume_balanced($s, $p, '{', '}');
                my $p3 = skip_ws($s, $p2);
                if ($p3 < $n && substr($s, $p3, 1) eq '{') {
                    my ($txt, $p4) = consume_balanced($s, $p3, '{', '}');
                    if (defined $txt) {
                        push @out, ' ' . strip_keys_and_macros($txt, $strip_math, $unwrap_text) . ' ';
                        $i = $p4;
                        next;
                    }
                }
            }
            push @out, ' ';
            next;
        }

        if ($unwrap_text && $UNWRAP_TEXT_COMMANDS{$cmd}) {
            my $p = skip_ws($s, $i);
            if ($p < $n && substr($s, $p, 1) eq '{') {
                my ($txt, $p2) = consume_balanced($s, $p, '{', '}');
                if (defined $txt) {
                    push @out, strip_keys_and_macros($txt, $strip_math, $unwrap_text);
                    $i = $p2;
                    next;
                }
            }
        }

        push @out, ' ';
    }

    my $cleaned = join('', @out);
    $cleaned =~ tr/{}~/   /;
    $cleaned =~ s/\s+/ /g;
    return trim($cleaned);
}

sub strip_leading_parahead_or_item {
    my ($line) = @_;
    my $s = $line;
    $s =~ s/^[ \t]+//;

    if (index($s, '\\parahead') == 0) {
        my $rest_pos = length('\\parahead');
        if ($rest_pos < length($s) && substr($s, $rest_pos, 1) =~ /\p{L}/) {
            return $line;
        }
        my $p = skip_ws($s, $rest_pos);
        if ($p < length($s) && substr($s, $p, 1) eq '{') {
            my (undef, $end_p) = consume_balanced($s, $p, '{', '}');
            my $rest = substr($s, $end_p);
            $rest =~ s/^[ \t]+//;
            return $rest;
        }
        my $rest = substr($s, $rest_pos);
        $rest =~ s/^[ \t]+//;
        return $rest;
    }

    if (index($s, '\\item') == 0) {
        my $rest_pos = length('\\item');
        if ($rest_pos < length($s) && substr($s, $rest_pos, 1) =~ /\p{L}/) {
            return $line;
        }
        my $p = skip_ws($s, $rest_pos);
        if ($p < length($s) && substr($s, $p, 1) eq '[') {
            my (undef, $end_p) = consume_balanced($s, $p, '[', ']');
            my $rest = substr($s, $end_p);
            $rest =~ s/^[ \t]+//;
            return $rest;
        }
        my $rest = substr($s, $rest_pos);
        $rest =~ s/^[ \t]+//;
        return $rest;
    }

    return $line;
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

sub parse_style_md {
    my ($text) = @_;
    my %dials;
    my @never_rows;
    my $section     = '';
    my $in_table    = 0;
    my $header_seen = 0;
    my %col_map;

    for my $raw (split_lines($text)) {
        (my $line = $raw) =~ s/\r\z//;
        if ($line =~ /^##\s+(.*)$/) {
            $section     = lc(trim($1));
            $in_table    = 0;
            $header_seen = 0;
            %col_map     = ();
            next;
        }
        my $cells = split_md_row($line);
        if (!defined $cells) {
            if ($in_table) {
                $in_table    = 0;
                $header_seen = 0;
                %col_map     = ();
            }
            next;
        }
        next if is_md_separator($cells);

        if (!$header_seen) {
            my @lower = map { lc(trim($_)) } @$cells;
            my $dial_idx = index_of(\@lower, 'dial');
            my $set_idx  = index_of(\@lower, 'setting');
            if (index($section, 'dials') == 0 && $dial_idx >= 0 && $set_idx >= 0) {
                $in_table    = 1;
                $header_seen = 1;
                %col_map     = (dial => $dial_idx, setting => $set_idx);
                next;
            }
            if (index($section, 'never') == 0 && @lower && $lower[0] eq 'never') {
                $in_table    = 1;
                $header_seen = 1;
                %col_map     = (never => 0, use => (scalar(@lower) > 1 ? 1 : -1));
                next;
            }
            next;
        }

        next unless $in_table;
        if (index($section, 'dials') == 0) {
            my ($d_idx, $s_idx) = ($col_map{dial}, $col_map{setting});
            if ($d_idx < @$cells && $s_idx < @$cells) {
                my $dname = lc(strip_chars(trim($cells->[$d_idx]), '`'));
                my $sval  = strip_chars(trim($cells->[$s_idx]), '`');
                if ($dname ne '') {
                    $dials{$dname} = $sval;
                }
            }
        } elsif (index($section, 'never') == 0) {
            my ($n_idx, $u_idx) = ($col_map{never}, $col_map{use});
            if ($n_idx < @$cells) {
                my $term = strip_chars(strip_chars(trim($cells->[$n_idx]), '`'), "\"'");
                my $repl = ($u_idx >= 0 && $u_idx < @$cells) ? trim($cells->[$u_idx]) : '';
                if ($term ne '' && $term ne "\x{2014}" && $term ne '-') {
                    push @never_rows, [ $term, $repl ];
                }
            }
        }
    }

    return (\%dials, \@never_rows);
}

sub parse_notation_never {
    my ($text) = @_;
    my @entries;
    my $section     = '';
    my $in_table    = 0;
    my $header_seen = 0;
    my $use_col     = -1;
    my $never_col   = -1;

    for my $raw (split_lines($text)) {
        (my $line = $raw) =~ s/\r\z//;
        if ($line =~ /^##\s+(.*)$/) {
            $section     = lc(trim($1));
            $in_table    = 0;
            $header_seen = 0;
            next;
        }
        my $cells = split_md_row($line);
        if (!defined $cells) {
            if ($in_table) {
                $in_table    = 0;
                $header_seen = 0;
            }
            next;
        }
        next if is_md_separator($cells);

        if (!$header_seen) {
            my @lower = map { lc(trim($_)) } @$cells;
            my $u_idx = index_of(\@lower, 'use');
            my $n_idx = index_of(\@lower, 'never');
            if ((index($section, 'terminology') >= 0 || index($section, 'canon') >= 0 || $section eq '')
                && $u_idx >= 0 && $n_idx >= 0)
            {
                $in_table    = 1;
                $header_seen = 1;
                $use_col     = $u_idx;
                $never_col   = $n_idx;
            }
            next;
        }

        next unless $in_table;
        if ($use_col < @$cells && $never_col < @$cells) {
            my $use_val   = strip_chars(trim($cells->[$use_col]), '`');
            my $raw_never = trim($cells->[$never_col]);
            if ($raw_never eq '' || $raw_never eq "\x{2014}" || $raw_never eq '-' || $raw_never eq 'none' || $raw_never eq 'n/a') {
                next;
            }
            for my $piece (split /[,;\/]/, $raw_never) {
                my $term = strip_chars(strip_chars(trim($piece), '`'), "\"'");
                my $lt   = lc($term);
                if ($term ne '' && $lt ne "\x{2014}" && $lt ne '-' && $lt ne 'none' && $lt ne 'n/a') {
                    push @entries, [ $term, $use_val ];
                }
            }
        }
    }

    return \@entries;
}

sub compile_term_regex {
    my ($term) = @_;
    my $escaped = quotemeta($term);
    my $prefix  = (length($term) && substr($term, 0, 1) =~ /[\p{L}\p{N}_]/)  ? '\b' : '';
    my $suffix  = (length($term) && substr($term, -1, 1) =~ /[\p{L}\p{N}_]/) ? '\b' : '';
    return qr/${prefix}${escaped}${suffix}/iu;
}

sub count_words {
    my ($clean_prose) = @_;
    my $count = 0;
    for my $tok (split /\s+/, $clean_prose) {
        next if $tok eq '';
        $count++ if $tok =~ /[\p{L}\p{N}]/;
    }
    return $count;
}

sub percentile {
    my ($sorted_ref, $pct) = @_;
    my $n = scalar(@$sorted_ref);
    return 0.0 if $n == 0;
    return 0.0 + $sorted_ref->[0] if $n == 1;
    my $k = ($n - 1) * $pct;
    my $f = floor($k);
    my $c = ceil($k);
    return 0.0 + $sorted_ref->[int($k)] if $f == $c;
    return $sorted_ref->[$f] * ($c - $k) + $sorted_ref->[$c] * ($k - $f);
}

sub find_executable {
    my ($name) = @_;
    my $path_env = $ENV{PATH};
    return undef unless defined $path_env;
    for my $dir (split /:/, $path_env) {
        $dir = '.' if $dir eq '';
        my $cand = File::Spec->catfile($dir, $name);
        return $cand if -f $cand && -x $cand;
    }
    return undef;
}

sub get_pdf_pages {
    my ($pdf_path) = @_;
    if (!path_exists_or_symlink($pdf_path)) {
        return (undef, "PDF not found ($pdf_path)");
    }
    eval { ensure_regular_file($pdf_path); };
    if ($@) {
        (my $err = $@) =~ s/\n\z//;
        return (undef, $err);
    }
    my $pdfinfo = find_executable('pdfinfo');
    if (!defined $pdfinfo) {
        return (undef, 'pdfinfo not installed');
    }

    my $stdout = '';
    my $rc     = -1;
    eval {
        local $SIG{ALRM} = sub { die "pdfinfo timed out\n"; };
        alarm(30);
        my $err_fh = gensym;
        my $pid    = open3(my $in_fh, my $out_fh, $err_fh, $pdfinfo, $pdf_path);
        close $in_fh;
        {
            local $/;
            $stdout = <$out_fh>;
            my $err_txt = <$err_fh>;
        }
        close $out_fh;
        close $err_fh;
        waitpid($pid, 0);
        $rc = $?;
        alarm(0);
    };
    my $eval_err = $@;
    alarm(0);
    if ($eval_err) {
        die $eval_err;
    }
    if ($rc != 0) {
        return (undef, "pdfinfo failed on $pdf_path");
    }
    $stdout = '' unless defined $stdout;
    if ($stdout !~ /^Pages:\s*([0-9]+)\s*$/m) {
        return (undef, "pdfinfo reported no Pages for $pdf_path");
    }
    my $pages = int($1);
    if ($pages <= 0) {
        return (undef, "PDF has $pages pages");
    }
    return ($pages, undef);
}

sub analyze_files {
    my ($files_ref, $never_rules_ref) = @_;
    my @word_counts;
    my $voice_hits         = 0;
    my $hedge_hits         = 0;
    my $transition_hits    = 0;
    my $parahead_count     = 0;
    my $itemize_count      = 0;
    my $enumerate_count    = 0;
    my $display_math_count = 0;
    my @never_hits;

    my @compiled_rules;
    for my $rule (@$never_rules_ref) {
        my ($term, $repl, $source) = @$rule;
        push @compiled_rules, [ $term, $repl, $source, compile_term_regex($term) ];
    }

    for my $fpath (@$files_ref) {
        my $text            = safe_read_text($fpath);
        my @skip_stack;
        my $in_bracket_math = 0;
        my $in_dollar_math  = 0;

        my @lines = split_lines($text);
        my $lno   = 0;
        for my $raw (@lines) {
            $lno++;
            (my $line = $raw) =~ s/\r\z//;
            my $code = strip_tex_comment($line);
            next if trim($code) eq '';

            (my $masked = $code) =~ s/\\\\/\x01\x01/g;

            my @ph = ($masked =~ /\\parahead(?![A-Za-z])/g);
            $parahead_count += scalar(@ph);
            my @it = ($masked =~ /\\begin\s*\{itemize\}/g);
            $itemize_count += scalar(@it);
            my @en = ($masked =~ /\\begin\s*\{enumerate\}/g);
            $enumerate_count += scalar(@en);

            my @dm_env = ($masked =~ /\\begin\s*\{(?:equation|align|gather|multline|flalign|alignat|eqnarray|displaymath)\*?\}/g);
            $display_math_count += scalar(@dm_env);
            my @dm_br = ($masked =~ /\\\[/g);
            $display_math_count += scalar(@dm_br);

            my $was_dollar_math = $in_dollar_math;
            my @unesc_dd;
            while ($masked =~ /\$\$/g) {
                my $pos = $-[0];
                if (leading_backslashes($masked, $pos) % 2 == 0) {
                    push @unesc_dd, $pos;
                }
            }
            if (@unesc_dd) {
                for my $_dd (@unesc_dd) {
                    if (!$in_dollar_math) {
                        $display_math_count++;
                    }
                    $in_dollar_math = !$in_dollar_math;
                }
            }

            my $key_clean = strip_keys_and_macros($code, 1, 1);
            if ($key_clean ne '' && @compiled_rules) {
                for my $cr (@compiled_rules) {
                    my ($term, $repl, $source, $rx) = @$cr;
                    if ($key_clean =~ $rx) {
                        push @never_hits, [ $fpath, $lno, $term, $repl, $source, $key_clean ];
                    }
                }
            }

            my @opens  = ($masked =~ /\\begin\s*\{([^}]+)\}/g);
            my @closes = ($masked =~ /\\end\s*\{([^}]+)\}/g);

            my $was_skipping = (scalar(@skip_stack) > 0 || $in_bracket_math || $was_dollar_math) ? 1 : 0;
            for my $env (@opens) {
                if ($SKIP_PROSE_ENVS{$env}) {
                    push @skip_stack, $env;
                }
            }
            if (index($masked, '\\[') >= 0 && index($masked, '\\]') < 0) {
                $in_bracket_math = 1;
            } elsif (index($masked, '\\]') >= 0) {
                $in_bracket_math = 0;
            }
            for my $env (@closes) {
                if (@skip_stack && $skip_stack[-1] eq $env) {
                    pop @skip_stack;
                } else {
                    for my $idx (0 .. $#skip_stack) {
                        if ($skip_stack[$idx] eq $env) {
                            splice(@skip_stack, $idx, 1);
                            last;
                        }
                    }
                }
            }

            next if $was_skipping || @skip_stack || $in_bracket_math || $in_dollar_math;
            if (index($masked, '\\[') >= 0 && index($masked, '\\]') >= 0) {
                $code =~ s/\\\[.*?\\\]/ /g;
            }

            my $prose_candidate = strip_leading_parahead_or_item($code);
            next if trim($prose_candidate) eq '';
            next if $prose_candidate =~ $STRUCTURAL_ONLY_RE;

            my $clean_prose = strip_keys_and_macros($prose_candidate, 1, 1);
            my $wc          = count_words($clean_prose);
            next if $wc == 0;

            push @word_counts, $wc;
            $voice_hits++      if $clean_prose =~ $VOICE_RE;
            $hedge_hits++      if $clean_prose =~ $HEDGE_RE;
            $transition_hits++ if $clean_prose =~ $TRANSITION_RE;
        }
    }

    @never_hits = sort {
           $a->[0] cmp $b->[0]
        || $a->[1] <=> $b->[1]
        || lc($a->[2]) cmp lc($b->[2])
        || $a->[4] cmp $b->[4]
    } @never_hits;

    return {
        word_counts        => \@word_counts,
        voice_hits         => $voice_hits,
        hedge_hits         => $hedge_hits,
        transition_hits    => $transition_hits,
        parahead_count     => $parahead_count,
        itemize_count      => $itemize_count,
        enumerate_count    => $enumerate_count,
        display_math_count => $display_math_count,
        never_hits         => \@never_hits,
    };
}

sub classify_sentence_length {
    my ($med) = @_;
    return 'short'  if $med <= 22;
    return 'medium' if $med <= 30;
    return 'long';
}

sub list_tex_in_dir {
    my ($dir) = @_;
    return () unless -d $dir;
    opendir my $dh, $dir or die "cannot open directory $dir: $!\n";
    my @names = sort grep { !/^\./ && /\.tex\z/ } readdir($dh);
    closedir $dh;
    return map { norm_display_path("$dir/$_") } @names;
}

sub main {
    my @argv = @_;
    my ($style_arg, $notation_arg, $pdf_arg, $help);

    my $ok = GetOptionsFromArray(
        \@argv,
        'style=s'    => \$style_arg,
        'notation=s' => \$notation_arg,
        'pdf=s'      => \$pdf_arg,
        'h|help'     => \$help,
    );
    if (!$ok) {
        print STDERR usage();
        return 2;
    }
    if ($help) {
        print usage();
        return 0;
    }

    my (@files, $is_scoped, $dials, @never_rules, $style_status, $notation_status, $metrics);

    eval {
        my @default_secs = list_tex_in_dir($DEFAULT_SECS_DIR);

        if (@argv) {
            @files = map { norm_display_path($_) } @argv;
            for my $f (@files) {
                ensure_regular_file($f);
            }
            my %resolved_given = map { (abs_path($_) // $_) => 1 } @files;
            my %resolved_all   = map { (abs_path($_) // $_) => 1 } @default_secs;
            my $same = 0;
            if (%resolved_all && scalar(keys %resolved_given) == scalar(keys %resolved_all)) {
                $same = 1;
                for my $k (keys %resolved_all) {
                    if (!$resolved_given{$k}) {
                        $same = 0;
                        last;
                    }
                }
            }
            $is_scoped = !$same;
        } else {
            if (!@default_secs) {
                die "__NO_TARGETS__\n";
            }
            @files = @default_secs;
            for my $f (@files) {
                ensure_regular_file($f);
            }
            $is_scoped = 0;
        }

        $dials        = {};
        @never_rules  = ();
        $style_status = 'absent';
        my $style_path = defined($style_arg) ? norm_display_path($style_arg) : $DEFAULT_STYLE_PATH;
        if (path_exists_or_symlink($style_path)) {
            my ($parsed_dials, $style_never) = parse_style_md(safe_read_text($style_path));
            $dials = $parsed_dials;
            for my $row (@$style_never) {
                push @never_rules, [ $row->[0], $row->[1], $style_path ];
            }
            $style_status = "loaded ($style_path)";
        } elsif (defined $style_arg) {
            die "style file not found: $style_arg\n";
        }

        $notation_status = 'absent';
        my $notation_path = defined($notation_arg) ? norm_display_path($notation_arg) : $DEFAULT_NOTATION_PATH;
        if (path_exists_or_symlink($notation_path)) {
            my $not_never = parse_notation_never(safe_read_text($notation_path));
            for my $row (@$not_never) {
                push @never_rules, [ $row->[0], $row->[1], $notation_path ];
            }
            $notation_status = "loaded ($notation_path)";
        } elsif (defined $notation_arg) {
            die "notation file not found: $notation_arg\n";
        }

        $metrics = analyze_files(\@files, \@never_rules);
    };
    if ($@) {
        (my $err = $@) =~ s/\n\z//;
        if ($err eq '__NO_TARGETS__') {
            print STDERR "error: no target files given and no $DEFAULT_SECS_DIR/*.tex found\n";
            return 1;
        }
        print STDERR "error: $err\n";
        return 1;
    }

    my @wcs            = sort { $a <=> $b } @{ $metrics->{word_counts} };
    my $tot            = scalar(@wcs);
    my $list_total     = $metrics->{itemize_count} + $metrics->{enumerate_count};
    my $parahead_count = $metrics->{parahead_count};
    my $eq_count       = $metrics->{display_math_count};

    my $target_tag = sub {
        my ($dial_name) = @_;
        my $val = $dials->{$dial_name};
        return (defined($val) && $val ne '') ? " (target: $val)" : '';
    };

    my $scope_word = $is_scoped ? 'scoped' : 'whole-manuscript';
    printf "# Style Metrics (%d file(s), %s)\n", scalar(@files), $scope_word;
    printf "Files: %s\n", join(', ', @files);
    printf "Style profile: %s | Notation canon: %s\n", $style_status, $notation_status;
    printf "Prose lines measured: %d\n", $tot;

    print "\n## Dials\n";
    if ($tot == 0) {
        printf "- sentence length%s: not measured \x{2014} 0 prose lines\n", $target_tag->('sentence length');
        printf "- sentence rhythm%s: not measured \x{2014} 0 prose lines\n", $target_tag->('sentence rhythm');
        printf "- voice%s: not measured \x{2014} 0 prose lines\n", $target_tag->('voice');
        printf "- transitions%s: not measured \x{2014} 0 prose lines\n", $target_tag->('transitions');
        printf "- hedging%s: not measured \x{2014} 0 prose lines\n", $target_tag->('hedging');
    } else {
        my $med = ($tot % 2 == 1)
            ? (0.0 + $wcs[int($tot / 2)])
            : (($wcs[$tot / 2 - 1] + $wcs[$tot / 2]) / 2.0);
        my $sum = 0;
        $sum += $_ for @wcs;
        my $mean = $sum / $tot;
        my $stdev = 0.0;
        if ($tot > 1) {
            my $sq = 0.0;
            $sq += ($_ - $mean) ** 2 for @wcs;
            $stdev = sqrt($sq / $tot);
        }
        my $cv      = ($mean > 0) ? ($stdev / $mean) : 0.0;
        my $p25     = percentile(\@wcs, 0.25);
        my $p75     = percentile(\@wcs, 0.75);
        my $iqr     = $p75 - $p25;
        my $short_n = scalar(grep { $_ <= 22 } @wcs);
        my $med_n   = scalar(grep { $_ > 22 && $_ <= 30 } @wcs);
        my $long_n  = scalar(grep { $_ > 30 } @wcs);
        my $band    = classify_sentence_length($med);

        printf "- sentence length%s: median %.1f words [%s] (mean %.1f, min %d, max %d)\n",
            $target_tag->('sentence length'), $med, $band, $mean, $wcs[0], $wcs[-1];
        printf "- sentence rhythm%s: IQR %.1f (p25=%.1f, p75=%.1f), stdev %.1f, CV %.2f [short=%d, medium=%d, long=%d] (judgment-assisted)\n",
            $target_tag->('sentence rhythm'), $iqr, $p25, $p75, $stdev, $cv, $short_n, $med_n, $long_n;
        my $fp_rate = 100.0 * $metrics->{voice_hits} / $tot;
        printf "- voice%s: %.1f per 100 sentences (%d/%d we/our/us)\n",
            $target_tag->('voice'), $fp_rate, $metrics->{voice_hits}, $tot;
        my $tr_rate = 100.0 * $metrics->{transition_hits} / $tot;
        printf "- transitions%s: %.1f per 100 sentences (%d/%d explicit connectives; judgment-assisted)\n",
            $target_tag->('transitions'), $tr_rate, $metrics->{transition_hits}, $tot;
        my $hg_rate = 100.0 * $metrics->{hedge_hits} / $tot;
        printf "- hedging%s: %.1f per 100 sentences (%d/%d hedged sentences)\n",
            $target_tag->('hedging'), $hg_rate, $metrics->{hedge_hits}, $tot;
    }

    printf "- enumeration%s: \\parahead=%d, lists=%d (itemize=%d, enumerate=%d)\n",
        $target_tag->('enumeration'), $parahead_count, $list_total,
        $metrics->{itemize_count}, $metrics->{enumerate_count};

    if ($is_scoped && !defined($pdf_arg)) {
        printf "- math density%s: not measured per page \x{2014} scoped run (%d display-math env(s) in scope; pass --pdf or run over all %s/*.tex)\n",
            $target_tag->('math density'), $eq_count, $DEFAULT_SECS_DIR;
    } else {
        my $pdf_path = defined($pdf_arg) ? norm_display_path($pdf_arg) : $DEFAULT_PDF_PATH;
        if (!defined($pdf_arg) && !-e $pdf_path && -d $DEFAULT_BUILDS_DIR) {
            if (opendir my $dh, $DEFAULT_BUILDS_DIR) {
                my @reg_pdfs;
                for my $name (readdir($dh)) {
                    next unless $name =~ /\.pdf\z/;
                    my $cand = norm_display_path("$DEFAULT_BUILDS_DIR/$name");
                    my @st   = stat($cand);
                    next unless @st && S_ISREG($st[2]);
                    push @reg_pdfs, [ $st[9], $name, $cand ];
                }
                closedir $dh;
                if (@reg_pdfs) {
                    @reg_pdfs = sort { $b->[0] <=> $a->[0] || $a->[1] cmp $b->[1] } @reg_pdfs;
                    $pdf_path = $reg_pdfs[0][2];
                }
            }
        }
        my ($pages, $reason);
        eval { ($pages, $reason) = get_pdf_pages($pdf_path); };
        if ($@) {
            (my $err = $@) =~ s/\n\z//;
            print STDERR "error: $err\n";
            return 1;
        }
        if (!defined $pages) {
            printf "- math density%s: not measured \x{2014} %s (%d display-math env(s) counted)\n",
                $target_tag->('math density'), $reason, $eq_count;
        } else {
            printf "- math density%s: %.2f per page (%d display-math env(s) / %d page(s) in %s)\n",
                $target_tag->('math density'), $eq_count / $pages, $eq_count, $pages, $pdf_path;
        }
    }

    my $never_hits = $metrics->{never_hits};
    printf "\n## Never violations (%d)\n", scalar(@$never_hits);
    if (!@$never_hits) {
        print "(none)\n";
    } else {
        for my $hit (@$never_hits) {
            my ($fstr, $lno, $term, $repl, $source, $snippet) = @$hit;
            my $use_note   = ($repl ne '') ? " -> use: $repl" : '';
            my $short_snip = (length($snippet) <= 120) ? $snippet : substr($snippet, 0, 117) . '...';
            printf "- %s:%d: \"%s\" (%s%s) | %s\n", $fstr, $lno, $term, $source, $use_note, $short_snip;
        }
    }

    return scalar(@$never_hits) ? 2 : 0;
}

exit main(@ARGV);
