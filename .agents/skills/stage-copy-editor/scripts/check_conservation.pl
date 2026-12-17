#!/usr/bin/env perl
# Verify exact conservation of protected LaTeX content across copy-editing passes.
#
# Strictly read-only on repository files.
#
# Usage:
#   check_conservation.pl <before-tex> <after-tex>
#   check_conservation.pl --git [path ...]
#
# Checks exact conservation of:
#   - numeric tokens in prose
#   - math spans ($...$, $$...$$, \(...\), \[...\], equation*/align*/gather*/multline*/...)
#   - citation, reference, and label keys (\cite*, \nocite, \ref, \eqref, \autoref,
#     \figref, \tabref, \eqnref, \algref, \cref, \Cref, \label)
#   - % src: comment lines
#   - \todo{...} markers and arguments
#   - for manus/tabs/ and manus/figs/ float files: byte-identical non-\caption lines
#
# Exit codes: 0 = conserved, 2 = violations found, 1 = error.
# Core Perl 5 only (zero CPAN, zero Python).

use strict;
use warnings;
use utf8;
use Cwd qw(abs_path getcwd);
use Encode qw(decode encode FB_DEFAULT);
use Fcntl qw(O_RDONLY S_ISREG);
use File::Spec ();
use IPC::Open3 qw(open3);
use Symbol qw(gensym);

# ── Repository-specific configuration (top-level for STORY reuse) ────────────
my @DEFAULT_GIT_DIRS = ('manus/secs', 'manus/tabs', 'manus/figs');
my %FLOAT_PARENT_KEY = ('manus/tabs' => 1, 'manus/figs' => 1);
my $SKIP_REL_PREFIX  = 'manus/figs/srcs/';

my %NON_KEY_CITE_COMMANDS = map { $_ => 1 } qw(
    citetext citestyle citesetup citeform citeleft citeright
    citemid citepunct citecolor citenumber citeindex
);

my %MATH_ENVS = map { $_ => 1 } qw(
    equation equation*
    align align*
    gather gather*
    multline multline*
    eqnarray eqnarray*
    flalign flalign*
    alignat alignat*
    displaymath math
);

my %REF_COMMANDS = map { $_ => 1 } qw(
    ref eqref autoref figref tabref eqnref
    algref cref Cref pageref nameref
);

my %MASK_ONLY_COMMANDS = map { $_ => 1 } qw(
    input include includegraphics bibliography bibliographystyle
);

my $NUM_RE = qr/
    (?:(?<![A-Za-z0-9_.)}\]\x{2013}\x{2014}-])[+-])?
    (?:[0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]+)?|[0-9]+(?:\.[0-9]+)?|(?<![A-Za-z0-9_.])\.[0-9]+)
    (?:[eE][+-]?[0-9]+)?
/x;
# ─────────────────────────────────────────────────────────────────────────────

sub usage {
    my ($fh) = @_;
    print {$fh} <<"USAGE";
Usage: check_conservation.pl [--kind auto|sec|tab|fig] <before-tex> <after-tex>
       check_conservation.pl --git [--kind auto|sec|tab|fig] [path ...]

Verify exact conservation of numbers, math, cite/ref/label keys, % src:
comments, \\todo{}, and float non-\\caption lines.
Exit codes: 0 = conserved, 2 = violations found, 1 = error.
USAGE
}

sub ensure_regular_file {
    my ($path) = @_;
    if (!-e $path && !-l $path) {
        die "missing file: $path\n";
    }
    my @st = stat($path);
    die "cannot stat file: $path ($!)\n" unless @st;
    if (!S_ISREG($st[2])) {
        die "not a regular file: $path\n";
    }
}

sub read_bytes_safe {
    my ($path) = @_;
    ensure_regular_file($path);
    sysopen(my $fh, $path, O_RDONLY) or die "cannot open $path: $!\n";
    binmode($fh);
    my $buf = '';
    while (1) {
        my $n = sysread($fh, my $chunk, 1024 * 1024);
        if (!defined $n) {
            close($fh);
            die "cannot read $path: $!\n";
        }
        last if $n == 0;
        $buf .= $chunk;
    }
    close($fh);
    return $buf;
}

sub is_float_tex_path {
    my ($path_str) = @_;
    my $norm = $path_str;
    $norm =~ s{\\}{/}g;
    my @parts = grep { $_ ne '' && $_ ne '.' } split m{/}, $norm;
    return 0 if @parts < 3 || $parts[-1] !~ /\.tex\z/;
    my $parent = "$parts[-3]/$parts[-2]";
    return $FLOAT_PARENT_KEY{$parent} ? 1 : 0;
}

sub strip_tex_comment {
    my ($line) = @_;
    my $bs = 0;
    my $len = length($line);
    for (my $idx = 0; $idx < $len; $idx++) {
        my $ch = substr($line, $idx, 1);
        if ($ch eq '%' && $bs % 2 == 0) {
            return (substr($line, 0, $idx), substr($line, $idx));
        }
        $bs = ($ch eq '\\') ? $bs + 1 : 0;
    }
    return ($line, '');
}

sub split_code_and_src_comments {
    my ($text) = @_;
    my @code_lines;
    my @src_comments;
    my @raw_lines = ($text =~ /[^\n]*\n|[^\n]+/g);
    for my $raw (@raw_lines) {
        my $nl = (substr($raw, -1) eq "\n") ? "\n" : '';
        (my $line = $raw) =~ s/[\r\n]+\z//;
        my ($code, $comment) = strip_tex_comment($line);
        push @code_lines, $code . $nl;
        if ($comment ne '' && $comment =~ /\A%\s*src\b/) {
            $comment =~ s/\s+\z//;
            push @src_comments, $comment;
        }
    }
    return (join('', @code_lines), \@src_comments);
}

sub skip_ws {
    my ($text, $pos) = @_;
    my $n = length($text);
    while ($pos < $n) {
        my $ch = substr($text, $pos, 1);
        last unless ($ch eq ' ' || $ch eq "\t" || $ch eq "\n" || $ch eq "\r");
        $pos++;
    }
    return $pos;
}

sub consume_balanced {
    my ($text, $pos, $open_ch, $close_ch) = @_;
    my $n = length($text);
    return (undef, $pos) if $pos >= $n || substr($text, $pos, 1) ne $open_ch;
    my $depth = 0;
    my $brace_depth = 0;
    my $start = $pos + 1;
    my $i = $pos;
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
                    return (substr($text, $start, $i - $start), $i + 1) if $depth == 0;
                }
            }
        } else {
            if ($ch eq $open_ch) {
                $depth++;
            } elsif ($ch eq $close_ch) {
                $depth--;
                return (substr($text, $start, $i - $start), $i + 1) if $depth == 0;
            }
        }
        $i++;
    }
    return (undef, $pos);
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

sub is_ascii_alpha {
    my ($ch) = @_;
    return ($ch =~ /\A[A-Za-z]\z/) ? 1 : 0;
}

sub extract_todos {
    my ($code) = @_;
    my (@todos, @spans);
    my $n = length($code);
    my $i = 0;
    while ($i < $n) {
        if (substr($code, $i, 1) ne '\\') {
            $i++;
            next;
        }
        my $bs_start = $i;
        while ($i < $n && substr($code, $i, 1) eq '\\') {
            $i++;
        }
        next if ($i - $bs_start) % 2 == 0;
        my $cmd_start = $i - 1;
        my $name_start = $i;
        while ($i < $n && is_ascii_alpha(substr($code, $i, 1))) {
            $i++;
        }
        next if substr($code, $name_start, $i - $name_start) ne 'todo';
        my $p = skip_ws($code, $i);
        if ($p < $n && substr($code, $p, 1) eq '{') {
            my ($arg, $end_p) = consume_balanced($code, $p, '{', '}');
            if (defined $arg) {
                $arg =~ s/\r\n/\n/g;
                push @todos, "\\todo{$arg}";
                push @spans, [$cmd_start, $end_p];
                $i = $end_p;
                next;
            }
        }
    }
    return (\@todos, \@spans);
}

sub extract_math_spans {
    my ($code, $skip_ranges) = @_;
    my $n = length($code);
    my @skipped = (0) x $n;
    for my $r (@$skip_ranges) {
        my ($s, $e) = @$r;
        $e = $n if $e > $n;
        for (my $k = $s; $k < $e; $k++) {
            $skipped[$k] = 1;
        }
    }

    my (@math_texts, @math_ranges);
    my $i = 0;
    while ($i < $n) {
        if ($skipped[$i]) {
            $i++;
            next;
        }
        my $ch = substr($code, $i, 1);

        if ($ch eq '\\' && leading_backslashes($code, $i) % 2 == 0) {
            if ($i + 1 < $n) {
                my $nx = substr($code, $i + 1, 1);
                if ($nx eq '[' || $nx eq '(') {
                    my $close_seq = $nx eq '[' ? '\\]' : '\\)';
                    my $j = $i + 2;
                    my $found = -1;
                    while ($j < $n) {
                        my $idx = index($code, $close_seq, $j);
                        last if $idx == -1;
                        if (leading_backslashes($code, $idx) % 2 == 0) {
                            $found = $idx + 2;
                            last;
                        }
                        $j = $idx + 1;
                    }
                    if ($found != -1) {
                        my $span = substr($code, $i, $found - $i);
                        $span =~ s/\r\n/\n/g;
                        push @math_texts, $span;
                        push @math_ranges, [$i, $found];
                        $i = $found;
                        next;
                    }
                }
            }

            if (substr($code, $i, 6) eq '\\begin' && ($i + 6 == $n || !is_ascii_alpha(substr($code, $i + 6, 1)))) {
                my $p = skip_ws($code, $i + 6);
                if ($p < $n && substr($code, $p, 1) eq '{') {
                    my ($env_name, $after_env) = consume_balanced($code, $p, '{', '}');
                    if (defined $env_name && $MATH_ENVS{$env_name}) {
                        my $end_re = qr/\\end\s*\{\Q$env_name\E\}/;
                        my $found = -1;
                        pos($code) = $after_env;
                        while ($code =~ /$end_re/g) {
                            my $m_start = $-[0];
                            my $m_end   = $+[0];
                            if (leading_backslashes($code, $m_start) % 2 == 0) {
                                $found = $m_end;
                                last;
                            }
                        }
                        if ($found != -1) {
                            my $span = substr($code, $i, $found - $i);
                            $span =~ s/\r\n/\n/g;
                            push @math_texts, $span;
                            push @math_ranges, [$i, $found];
                            $i = $found;
                            next;
                        }
                    }
                }
            }
        }

        if ($ch eq '$' && leading_backslashes($code, $i) % 2 == 0) {
            if ($i + 1 < $n && substr($code, $i + 1, 1) eq '$') {
                my $j = $i + 2;
                my $found = -1;
                while ($j < $n) {
                    my $idx = index($code, '$$', $j);
                    last if $idx == -1;
                    if (leading_backslashes($code, $idx) % 2 == 0) {
                        $found = $idx + 2;
                        last;
                    }
                    $j = $idx + 1;
                }
                if ($found != -1) {
                    my $span = substr($code, $i, $found - $i);
                    $span =~ s/\r\n/\n/g;
                    push @math_texts, $span;
                    push @math_ranges, [$i, $found];
                    $i = $found;
                    next;
                }
            } else {
                my $j = $i + 1;
                my $found = -1;
                while ($j < $n) {
                    my $idx = index($code, '$', $j);
                    last if $idx == -1;
                    if (leading_backslashes($code, $idx) % 2 == 0) {
                        $found = $idx + 1;
                        last;
                    }
                    $j = $idx + 1;
                }
                if ($found != -1) {
                    my $span = substr($code, $i, $found - $i);
                    $span =~ s/\r\n/\n/g;
                    push @math_texts, $span;
                    push @math_ranges, [$i, $found];
                    $i = $found;
                    next;
                }
            }
        }

        $i++;
    }
    return (\@math_texts, \@math_ranges);
}

sub extract_keys_and_mask_ranges {
    my ($code) = @_;
    my (@keys, @mask_ranges);
    my $n = length($code);
    my $i = 0;
    while ($i < $n) {
        if (substr($code, $i, 1) ne '\\') {
            $i++;
            next;
        }
        my $bs_start = $i;
        while ($i < $n && substr($code, $i, 1) eq '\\') {
            $i++;
        }
        next if ($i - $bs_start) % 2 == 0;
        my $cmd_start = $i - 1;
        my $name_start = $i;
        while ($i < $n && is_ascii_alpha(substr($code, $i, 1))) {
            $i++;
        }
        my $cmd = substr($code, $name_start, $i - $name_start);
        if ($cmd eq '') {
            $i++;
            next;
        }

        my $is_cite = (
            $cmd =~ /\A(?:[Cc]ite[a-zA-Z]*|nocite|parencite|textcite|autocite)\z/
            && !$NON_KEY_CITE_COMMANDS{lc($cmd)}
        ) ? 1 : 0;
        my $is_ref       = $REF_COMMANDS{$cmd} ? 1 : 0;
        my $is_label     = ($cmd eq 'label') ? 1 : 0;
        my $is_mask_only = $MASK_ONLY_COMMANDS{$cmd} ? 1 : 0;

        next unless ($is_cite || $is_ref || $is_label || $is_mask_only);

        my $pos = $i;
        $pos++ if $pos < $n && substr($code, $pos, 1) eq '*';
        while (1) {
            my $p2 = skip_ws($code, $pos);
            if ($p2 < $n && substr($code, $p2, 1) eq '[') {
                my ($opt, $p3) = consume_balanced($code, $p2, '[', ']');
                last unless defined $opt;
                $pos = $p3;
            } else {
                last;
            }
        }
        my $p2 = skip_ws($code, $pos);
        next if $p2 >= $n || substr($code, $p2, 1) ne '{';
        my ($arg, $end_pos) = consume_balanced($code, $p2, '{', '}');
        next unless defined $arg;

        if ($is_cite) {
            for my $k (split /,/, $arg) {
                $k =~ s/\A\s+|\s+\z//g;
                next if $k eq '';
                if ($cmd eq 'nocite' && $k eq '*') {
                    push @keys, 'nocite:*';
                } else {
                    push @keys, "cite:$k";
                }
            }
        } elsif ($is_ref) {
            for my $k (split /,/, $arg) {
                $k =~ s/\A\s+|\s+\z//g;
                push @keys, "ref:$k" if $k ne '';
            }
            if ($cmd eq 'algref' && $end_pos < $n && substr($code, $end_pos, 1) eq '{') {
                my ($arg2, $end_pos2) = consume_balanced($code, $end_pos, '{', '}');
                if (defined $arg2) {
                    $arg2 =~ s/\A\s+|\s+\z//g;
                    push @keys, "ref:$arg2" if $arg2 ne '';
                    $end_pos = $end_pos2;
                }
            }
        } elsif ($is_label) {
            (my $lbl = $arg) =~ s/\A\s+|\s+\z//g;
            push @keys, "label:$lbl" if $lbl ne '';
        }

        if ($is_cite) {
            push @mask_ranges, [$p2, $end_pos];
        } else {
            push @mask_ranges, [$cmd_start, $end_pos];
        }
        $i = $end_pos;
    }
    return (\@keys, \@mask_ranges);
}

sub extract_numeric_tokens {
    my ($code, $mask_ranges) = @_;
    my @chars = split //, $code;
    my $n = scalar @chars;
    for my $r (@$mask_ranges) {
        my ($s, $e) = @$r;
        $e = $n if $e > $n;
        for (my $k = $s; $k < $e; $k++) {
            $chars[$k] = ' ' if $chars[$k] ne "\n";
        }
    }
    my $masked = join('', @chars);
    my @nums = ($masked =~ /$NUM_RE/g);
    return \@nums;
}

sub consume_balanced_comment_aware {
    my ($text, $pos, $open_ch, $close_ch) = @_;
    my $n = length($text);
    return (undef, $pos) if $pos >= $n || substr($text, $pos, 1) ne $open_ch;
    my $depth = 0;
    my $brace_depth = 0;
    my $start = $pos + 1;
    my $i = $pos;
    my $in_comment = 0;
    while ($i < $n) {
        my $ch = substr($text, $i, 1);
        if ($in_comment) {
            $in_comment = 0 if $ch eq "\n";
            $i++;
            next;
        }
        if ($ch eq '%' && leading_backslashes($text, $i) % 2 == 0) {
            $in_comment = 1;
            $i++;
            next;
        }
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
                    return (substr($text, $start, $i - $start), $i + 1) if $depth == 0;
                }
            }
        } else {
            if ($ch eq $open_ch) {
                $depth++;
            } elsif ($ch eq $close_ch) {
                $depth--;
                return (substr($text, $start, $i - $start), $i + 1) if $depth == 0;
            }
        }
        $i++;
    }
    return (undef, $pos);
}

# Byte-level caption stripping (operates on raw byte strings without UTF-8 flag).
sub strip_caption_bodies_bytes {
    my ($raw_bytes) = @_;
    my $n = length($raw_bytes);
    my $out = '';
    my $i = 0;
    my $caption_idx = 0;
    my $in_comment = 0;
    while ($i < $n) {
        my $ch = substr($raw_bytes, $i, 1);
        if ($in_comment) {
            $out .= $ch;
            $in_comment = 0 if $ch eq "\n";
            $i++;
            next;
        }
        if ($ch eq '%' && leading_backslashes($raw_bytes, $i) % 2 == 0) {
            $in_comment = 1;
            $out .= $ch;
            $i++;
            next;
        }
        if ($ch eq '\\' && leading_backslashes($raw_bytes, $i) % 2 == 0) {
            my $tail = substr($raw_bytes, $i, 20);
            if ($tail =~ /\A\\((?:sub)?caption)\b/) {
                my $cname = $1;
                my $pos = $i + 1 + length($cname);
                my $p_opt = skip_ws($raw_bytes, $pos);
                my $has_opt = 0;
                if ($p_opt < $n && substr($raw_bytes, $p_opt, 1) eq '[') {
                    my ($opt_val, $p_after_opt) = consume_balanced_comment_aware($raw_bytes, $p_opt, '[', ']');
                    if (defined $opt_val) {
                        $has_opt = 1;
                        $pos = $p_after_opt;
                    }
                }
                my $p_arg = skip_ws($raw_bytes, $pos);
                if ($p_arg < $n && substr($raw_bytes, $p_arg, 1) eq '{') {
                    my ($arg_val, $p_after_arg) = consume_balanced_comment_aware($raw_bytes, $p_arg, '{', '}');
                    if (defined $arg_val) {
                        my $marker = "\\$cname";
                        $marker .= "[<CAPTION_OPT_$caption_idx>]" if $has_opt;
                        $marker .= "{<CAPTION_BODY_$caption_idx>}";
                        $out .= $marker;
                        $caption_idx++;
                        $i = $p_after_arg;
                        next;
                    }
                }
            }
        }
        $out .= $ch;
        $i++;
    }
    return $out;
}

sub make_counter {
    my ($arr) = @_;
    my %c;
    $c{$_}++ for @$arr;
    return \%c;
}

sub extract_inventory {
    my ($raw_bytes) = @_;
    my $text = decode('UTF-8', $raw_bytes, FB_DEFAULT);
    my ($code, $src_comments) = split_code_and_src_comments($text);
    my ($todos, $todo_ranges) = extract_todos($code);
    my ($math_spans, $math_ranges) = extract_math_spans($code, $todo_ranges);
    my ($keys, $key_ranges) = extract_keys_and_mask_ranges($code);
    my @all_masks = (@$todo_ranges, @$math_ranges, @$key_ranges);
    my $nums = extract_numeric_tokens($code, \@all_masks);
    return {
        numeric      => make_counter($nums),
        math         => make_counter($math_spans),
        keys         => make_counter($keys),
        src_comments => make_counter($src_comments),
        todos        => make_counter($todos),
    };
}

sub diff_counters {
    my ($before_c, $after_c) = @_;
    my %all = map { $_ => 1 } (keys %$before_c, keys %$after_c);
    my (@removed, @added);
    for my $item (sort keys %all) {
        my $b = $before_c->{$item} || 0;
        my $a = $after_c->{$item}  || 0;
        if ($b > $a) {
            push @removed, [$item, $b - $a];
        } elsif ($a > $b) {
            push @added, [$item, $a - $b];
        }
    }
    return (\@removed, \@added);
}

sub simple_line_diff {
    my ($b_text, $a_text, $from_lbl, $to_lbl) = @_;
    my @b = ($b_text =~ /[^\n]*\n|[^\n]+/g);
    my @a = ($a_text =~ /[^\n]*\n|[^\n]+/g);
    my @out = ("--- $from_lbl\n", "+++ $to_lbl\n");
    my $max = @b > @a ? scalar @b : scalar @a;
    my $shown = 0;
    for (my $i = 0; $i < $max; $i++) {
        my $bl = $i < @b ? $b[$i] : undef;
        my $al = $i < @a ? $a[$i] : undef;
        next if defined($bl) && defined($al) && $bl eq $al;
        if (defined $bl) {
            my $s = $bl;
            $s .= "\n" if substr($s, -1) ne "\n";
            push @out, "-$s";
            $shown++;
        }
        if (defined $al) {
            my $s = $al;
            $s .= "\n" if substr($s, -1) ne "\n";
            push @out, "+$s";
            $shown++;
        }
        last if $shown >= 40;
    }
    return '' unless $shown;
    my $body = join('', @out);
    $body =~ s/\n\z//;
    return $body;
}

sub check_pair {
    my ($label, $before_bytes, $after_bytes, $check_non_caption) = @_;
    my @violations;
    my $before_inv = extract_inventory($before_bytes);
    my $after_inv  = extract_inventory($after_bytes);

    my @categories = (
        ['numeric',      'numeric tokens'],
        ['math',         'math spans'],
        ['keys',         'citation/ref/label keys'],
        ['src_comments', '% src: comment lines'],
        ['todos',        '\todo{...} markers'],
    );
    for my $cat (@categories) {
        my ($key, $title) = @$cat;
        my ($removed, $added) = diff_counters($before_inv->{$key}, $after_inv->{$key});
        if (@$removed || @$added) {
            my @lines = ("[$label] $title not conserved:");
            for my $r (@$removed) {
                my $suffix = $r->[1] > 1 ? " (x$r->[1])" : '';
                push @lines, "  - $r->[0]$suffix";
            }
            for my $a (@$added) {
                my $suffix = $a->[1] > 1 ? " (x$a->[1])" : '';
                push @lines, "  + $a->[0]$suffix";
            }
            push @violations, join("\n", @lines);
        }
    }

    if ($check_non_caption) {
        my $b_skel = strip_caption_bodies_bytes($before_bytes);
        my $a_skel = strip_caption_bodies_bytes($after_bytes);
        if ($b_skel ne $a_skel) {
            my $b_dec = decode('UTF-8', $b_skel, FB_DEFAULT);
            my $a_dec = decode('UTF-8', $a_skel, FB_DEFAULT);
            my $body  = simple_line_diff(
                $b_dec, $a_dec,
                "before:$label (non-caption)",
                "after:$label (non-caption)",
            );
            if ($body eq '') {
                $body = '  (byte-level difference in line endings or non-caption bytes)';
            }
            push @violations, "[$label] non-\\caption lines are not byte-identical:\n$body";
        }
    }

    return \@violations;
}

sub run_cmd_bytes {
    my (@cmd) = @_;
    my $err_fh = gensym();
    my $pid = open3(my $in_fh, my $out_fh, $err_fh, @cmd);
    close($in_fh);
    binmode($out_fh);
    binmode($err_fh);
    local $/;
    my $out = <$out_fh>;
    my $err = <$err_fh>;
    close($out_fh);
    close($err_fh);
    waitpid($pid, 0);
    my $rc = $? >> 8;
    return ($rc, defined($out) ? $out : '', defined($err) ? $err : '');
}

sub run_git {
    my ($repo_root, @args) = @_;
    return run_cmd_bytes('git', '-C', $repo_root, @args);
}

sub cmd_git_mode {
    my ($paths, $kind_override) = @_;
    my ($top_rc, $top_out, $top_err) = run_cmd_bytes('git', 'rev-parse', '--show-toplevel');
    if ($top_rc != 0) {
        die "not inside a git repository\n";
    }
    my $top_str = decode('UTF-8', $top_out, FB_DEFAULT);
    $top_str =~ s/\A\s+|\s+\z//g;
    my $repo_root = abs_path($top_str);
    die "cannot resolve git repository root\n" unless defined $repo_root;
    my $cwd = abs_path(getcwd());

    my ($head_rc) = run_git($repo_root, 'rev-parse', '--verify', 'HEAD');
    die "git HEAD does not exist\n" if $head_rc != 0;

    my %rel_set;
    if (@$paths) {
        for my $p_str (@$paths) {
            my $cand = File::Spec->file_name_is_absolute($p_str) ? $p_str : "$cwd/$p_str";
            my $abs_p = abs_path($cand);
            die "path not found or outside git repository: $p_str\n" unless defined $abs_p;
            if ($abs_p ne $repo_root && index($abs_p, "$repo_root/") != 0) {
                die "path outside git repository: $p_str\n";
            }
            my $rel = substr($abs_p, length($repo_root) + 1);
            $rel_set{$rel} = 1;
        }
    } else {
        my ($d_rc, $d_out, $d_err) = run_git($repo_root, 'diff', '--name-only', 'HEAD', '--', @DEFAULT_GIT_DIRS);
        if ($d_rc != 0) {
            my $msg = decode('UTF-8', $d_err, FB_DEFAULT);
            $msg =~ s/\A\s+|\s+\z//g;
            die(($msg ne '' ? $msg : 'git diff failed') . "\n");
        }
        my $d_txt = decode('UTF-8', $d_out, FB_DEFAULT);
        for my $line (split /\r\n|\n|\r/, $d_txt) {
            $line =~ s/\A\s+|\s+\z//g;
            next if $line eq '' || $line !~ /\.tex\z/;
            next if index($line, $SKIP_REL_PREFIX) == 0;
            $rel_set{$line} = 1;
        }
    }

    my @rel_paths = sort keys %rel_set;
    if (!@rel_paths) {
        print "OK: no modified manuscript .tex files to check.\n";
        return 0;
    }

    my @all_violations;
    for my $rel (@rel_paths) {
        my ($s_rc, $s_out) = run_git($repo_root, 'show', "HEAD:$rel");
        die "$rel is not in git HEAD\n" if $s_rc != 0;
        my $after_bytes = read_bytes_safe("$repo_root/$rel");
        my $check_nc = (
            ($kind_override eq 'tab' || $kind_override eq 'fig')
            || ($kind_override eq 'auto' && is_float_tex_path($rel))
        ) ? 1 : 0;
        my $v = check_pair($rel, $s_out, $after_bytes, $check_nc);
        push @all_violations, @$v;
    }

    if (@all_violations) {
        printf "VIOLATION: %d conservation violation(s) across %d file(s):\n",
            scalar(@all_violations), scalar(@rel_paths);
        for my $v (@all_violations) {
            print encode('UTF-8', "$v\n");
        }
        return 2;
    }

    printf "OK: conserved across %d file(s): %s\n", scalar(@rel_paths), join(', ', @rel_paths);
    return 0;
}

sub cmd_file_mode {
    my ($before_path, $after_path, $kind_override) = @_;
    my $before_bytes = read_bytes_safe($before_path);
    my $after_bytes  = read_bytes_safe($after_path);

    my $check_nc = (
        ($kind_override eq 'tab' || $kind_override eq 'fig')
        || ($kind_override eq 'auto' && (is_float_tex_path($before_path) || is_float_tex_path($after_path)))
    ) ? 1 : 0;
    my $label = $after_path;
    my $violations = check_pair($label, $before_bytes, $after_bytes, $check_nc);
    if (@$violations) {
        printf "VIOLATION: %d conservation violation(s) in %s:\n", scalar(@$violations), $label;
        for my $v (@$violations) {
            print encode('UTF-8', "$v\n");
        }
        return 2;
    }

    print "OK: conserved ($before_path -> $after_path)\n";
    return 0;
}

sub main {
    my @args = @ARGV;
    my $git_mode = 0;
    my $kind = 'auto';
    my @paths;
    my $end_opts = 0;

    while (@args) {
        my $a = shift @args;
        if (!$end_opts && ($a eq '-h' || $a eq '--help')) {
            usage(*STDOUT);
            return 0;
        } elsif (!$end_opts && $a eq '--') {
            $end_opts = 1;
        } elsif (!$end_opts && $a eq '--git') {
            $git_mode = 1;
        } elsif (!$end_opts && $a eq '--kind') {
            if (!@args) {
                print STDERR "check_conservation.pl: error: --kind requires a value\n";
                return 2;
            }
            $kind = shift @args;
        } elsif (!$end_opts && $a =~ /\A--kind=(.*)\z/) {
            $kind = $1;
        } elsif (!$end_opts && $a =~ /\A-/) {
            print STDERR "check_conservation.pl: error: unrecognized argument: $a\n";
            return 2;
        } else {
            push @paths, $a;
        }
    }

    if ($kind ne 'auto' && $kind ne 'sec' && $kind ne 'tab' && $kind ne 'fig') {
        print STDERR "check_conservation.pl: error: invalid --kind '$kind' (choose auto, sec, tab, fig)\n";
        return 2;
    }

    my $rc = eval {
        if ($git_mode) {
            return cmd_git_mode(\@paths, $kind);
        }
        if (scalar(@paths) != 2) {
            print STDERR "check_conservation.pl: error: provide <before-tex> <after-tex>, or use --git [path ...]\n";
            return 2;
        }
        return cmd_file_mode($paths[0], $paths[1], $kind);
    };
    if ($@) {
        (my $err = $@) =~ s/\s+\z//;
        print STDERR "error: $err\n";
        return 1;
    }
    return $rc;
}

exit(main());
