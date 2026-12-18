#!/usr/bin/env perl
# Deterministic PDF print-quality, font, collision, and stray-number checker.
#
# Strictly read-only. Core Perl 5 + Poppler CLI (pdfinfo, pdffonts, pdftotext).
# Zero Python, zero jq, zero CPAN.
#
# Usage:
#   fig_check.pl FIGURE.pdf [--width PT] [--floor PT] [--tol-warn PT]
#                [--sources FILE ...] [--strays | --no-strays]
#                [--allow-numbers N1,N2,...] [--quiet]
#
# Exit codes: 0 = clean (may include warnings/degraded notes), 2 = hard findings, 1 = error.

use strict;
use warnings;
use utf8;

use Cwd qw(getcwd realpath);
use Encode qw(decode encode FB_DEFAULT);
use Fcntl qw(S_ISREG O_RDONLY O_NONBLOCK);
use File::Spec ();
use IPC::Open3 qw(open3);
use Symbol qw(gensym);

binmode(STDOUT, ':encoding(UTF-8)');
binmode(STDERR, ':encoding(UTF-8)');

# ==============================================================================
# Repo-specific configuration constants (STAGE defaults; isolate for STORY reuse)
# ==============================================================================
my %CFG = (
    prog_name        => 'fig_check.pl',
    default_floor_pt => 7.0,
    default_tol_warn => 2.0,
);

my $NUMBER_RE     = qr/(?<![\w.])\d[\d,]*(?:\.\d+)?|(?<![\w\d])\.\d+/;
my $SOURCE_NUM_RE = qr/(?<![\w.])\d+(?:\.\d+)?[eE][+-]?\d+|(?<![\w.])\d[\d,]*(?:\.\d+)?|(?<![\w\d])\.\d+/;
my $FONT_TYPE_RE  = qr/(?:CID\s+Type\s+0C(?:\s+\(OT\))?|CID\s+Type\s+0|CID\s+TrueType(?:\s+\(OT\))?|Type\s+1C(?:\s+\(OT\))?|Type\s+1|Type\s+3|TrueType(?:\s+\(OT\))?)/;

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

sub split_lines {
    my ($text) = @_;
    return () if !defined($text) || $text eq '';
    my @lines = split /(?:\r\n|\n|\r)/, $text, -1;
    pop @lines if $text =~ /(?:\r\n|\n|\r)\z/;
    return @lines;
}

sub is_finite_float {
    my ($s) = @_;
    return defined($s) && $s =~ /\A[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?\z/;
}

sub ensure_regular_file {
    my ($path) = @_;
    my $fs = fs_path($path);
    my @lst = lstat($fs);
    die "missing file: $path\n" unless @lst;
    my @st = stat($fs);
    die "missing file: $path ($!)\n" unless @st;
    die "not a regular file: $path\n" unless S_ISREG($st[2]);
    my $rp = realpath($fs);
    die "cannot resolve path: $path ($!)\n" unless defined $rp;
    return dec_utf8($rp);
}

sub safe_read_bytes {
    my ($path) = @_;
    ensure_regular_file($path);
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
    my ($path) = @_;
    return decode('UTF-8', safe_read_bytes($path), FB_DEFAULT);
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

# ==============================================================================
# Pure-Perl parsers: pdffonts, pdftotext -bbox XML, geometry, and strays()
# ==============================================================================
sub parse_pdffonts {
    my ($text) = @_;
    my @fonts;
    my $seen_sep = 0;
    for my $raw (split_lines($text)) {
        my $line = $raw;
        $line =~ s/\r\z//;
        next if trim($line) eq '';
        if (!$seen_sep) {
            if ($line =~ /\A-{3,}/) {
                $seen_sep = 1;
            }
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

sub parse_xml_attrs {
    my ($attr_str) = @_;
    my %attrs;
    return \%attrs unless defined $attr_str;
    while ($attr_str =~ /([A-Za-z_][\w.:-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')/g) {
        $attrs{ lc($1) } = defined($2) ? $2 : $3;
    }
    return \%attrs;
}

sub parse_bbox_xml {
    my ($xml_text) = @_;
    my $cleaned = $xml_text // '';
    $cleaned =~ s/<!DOCTYPE[^>]*>//i;
    $cleaned =~ s/<!--.*?-->//gs;

    my @pages;
    my @words;
    my $has_explicit_lines = ($cleaned =~ /<(?:[A-Za-z_][\w.-]*:)?line\b/i) ? 1 : 0;

    my $page_idx = 0;
    my $line_seq = 0;
    my $cur_line_id = 0;

    # Tokenize relevant tags in document order to preserve page & optional line grouping.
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
                push @pages, { index => $page_idx, width => $pw, height => $ph };
            } elsif ($tag eq 'line') {
                $line_seq++;
                $cur_line_id = $line_seq;
            }
        } elsif (defined $4) {
            my ($attr_str, $body) = ($4, $5);
            my $text = trim(decode_xml_entities($body));
            next if $text eq '';
            my $a = parse_xml_attrs($attr_str);
            next unless defined $a->{xmin} && defined $a->{ymin} && defined $a->{xmax} && defined $a->{ymax};
            my ($xmin_s, $ymin_s, $xmax_s, $ymax_s) = map { trim($a->{$_}) } qw(xmin ymin xmax ymax);
            next unless is_finite_float($xmin_s) && is_finite_float($ymin_s)
                     && is_finite_float($xmax_s) && is_finite_float($ymax_s);
            my ($xmin, $ymin, $xmax, $ymax) = ($xmin_s + 0.0, $ymin_s + 0.0, $xmax_s + 0.0, $ymax_s + 0.0);
            my $w = $xmax - $xmin;
            my $h = $ymax - $ymin;
            next if $w < 0 || $h < 0;
            my $rotated = (length($text) >= 2 && $w > 0 && $h > 2.0 * $w) ? 1 : 0;
            my $eff_size = $rotated ? $w : $h;
            push @words, {
                text     => $text,
                xmin     => $xmin,
                ymin     => $ymin,
                xmax     => $xmax,
                ymax     => $ymax,
                w        => $w,
                h        => $h,
                rotated  => $rotated,
                eff_size => $eff_size,
                page     => ($page_idx > 0 ? $page_idx : 1),
                line_id  => $has_explicit_lines ? $cur_line_id : 0,
            };
        }
    }

    # Infer line grouping when pdftotext -bbox omits <line> elements.
    if (!$has_explicit_lines && @words) {
        my $lid = 0;
        my $prev;
        for my $wd (@words) {
            if (!defined $prev || $wd->{page} != $prev->{page} || $wd->{rotated} != $prev->{rotated}) {
                $lid++;
            } elsif (!$wd->{rotated}) {
                my $yc_p = 0.5 * ($prev->{ymin} + $prev->{ymax});
                my $yc_c = 0.5 * ($wd->{ymin} + $wd->{ymax});
                my $min_h = $prev->{h} < $wd->{h} ? $prev->{h} : $wd->{h};
                my $max_h = $prev->{h} > $wd->{h} ? $prev->{h} : $wd->{h};
                my $same_band = ($min_h > 0 && abs($yc_c - $yc_p) <= 0.35 * $min_h && $max_h <= 1.5 * $min_h);
                my $advances  = ($wd->{xmin} >= $prev->{xmax} - 2.0);
                if (!$same_band || !$advances) {
                    $lid++;
                }
            } else {
                my $xc_p = 0.5 * ($prev->{xmin} + $prev->{xmax});
                my $xc_c = 0.5 * ($wd->{xmin} + $wd->{xmax});
                my $min_w = $prev->{w} < $wd->{w} ? $prev->{w} : $wd->{w};
                my $max_w = $prev->{w} > $wd->{w} ? $prev->{w} : $wd->{w};
                my $same_band = ($min_w > 0 && abs($xc_c - $xc_p) <= 0.35 * $min_w);
                my $similar   = ($min_w > 0 && $max_w <= 1.5 * $min_w);
                if (!$same_band || !$similar) {
                    $lid++;
                }
            }
            $wd->{line_id} = $lid;
            $prev = $wd;
        }
    }

    return (\@pages, \@words);
}

sub shrunk_ink_box {
    my ($wd) = @_;
    my ($x0, $y0, $x1, $y1) = ($wd->{xmin}, $wd->{ymin}, $wd->{xmax}, $wd->{ymax});
    if ($wd->{rotated}) {
        my $w = $x1 - $x0;
        my $ix0 = $x0 + 0.20 * $w;
        my $ix1 = $x1 - 0.20 * $w;
        my $iy0 = $y0 + 0.3;
        my $iy1 = $y1 - 0.3;
        return ($ix0, $iy0, $ix1, $iy1);
    }
    my $h = $y1 - $y0;
    my $ix0 = $x0 + 0.3;
    my $ix1 = $x1 - 0.3;
    my $iy0 = $y0 + 0.20 * $h;
    my $iy1 = $y1 - 0.20 * $h;
    return ($ix0, $iy0, $ix1, $iy1);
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
    return 1 if $ta eq $tb;
    return 1 if index($ta, $tb) >= 0 || index($tb, $ta) >= 0;
    return 0;
}

sub check_strays {
    my ($printed_text, $source_files, $allow_numbers) = @_;
    my %held_map;

    for my $sf (@$source_files) {
        my $txt = safe_read_text($sf);
        while ($txt =~ /$SOURCE_NUM_RE/g) {
            my $raw = $&;
            $raw =~ s/,+\z//;
            my $stripped = $raw;
            $stripped =~ s/[,.]//g;
            next if $stripped eq '';
            my $num_s = $raw;
            $num_s =~ s/,//g;
            next unless is_finite_float($num_s);
            my $val = $num_s + 0.0;
            $held_map{$val} = 1;
        }
    }

    for my $allow (@$allow_numbers) {
        my $num_s = trim($allow);
        $num_s =~ s/,//g;
        next unless is_finite_float($num_s);
        $held_map{ $num_s + 0.0 } = 1;
    }

    my @held_vals = keys %held_map;

    my %seen_printed;
    my $norm_text = join(' ', split /\s+/, ($printed_text // ''));
    while ($norm_text =~ /$NUMBER_RE/g) {
        my $raw = $&;
        $raw =~ s/,+\z//;
        my $stripped = $raw;
        $stripped =~ s/[,.]//g;
        next if $stripped eq '';
        $seen_printed{$raw} = 1;
    }

    my @odd;
    for my $n (sort keys %seen_printed) {
        my $num_s = $n;
        $num_s =~ s/,//g;
        next unless is_finite_float($num_s);
        my $v = $num_s + 0.0;
        my $d = ($n =~ /\.(\d+)\z/) ? length($1) : 0;
        next unless ($d > 0 || $v >= 20);
        my $tol = 0.5001 * (10 ** (-$d));
        my $matched = 0;
        for my $x (@held_vals) {
            if (abs($x - $v) <= $tol || abs(100.0 * $x - $v) <= $tol) {
                $matched = 1;
                last;
            }
        }
        push @odd, $n unless $matched;
    }
    return @odd;
}

# ==============================================================================
# Main verification routine
# ==============================================================================
sub run_check {
    my ($opts) = @_;
    my $pdf_arg = $opts->{pdf};
    my $pdf_path = ensure_regular_file($pdf_arg);

    # Validate --sources files upfront (fails fast with exit 1 on missing/FIFO).
    my @source_paths;
    for my $sf (@{ $opts->{sources} }) {
        push @source_paths, ensure_regular_file($sf);
    }

    my (@facts, @errors, @warnings, @degraded);
    my ($info_w, $info_h, $info_pages);

    # 1. pdfinfo check: page count and slot width
    my $pdfinfo_bin = find_in_path('pdfinfo');
    if (!defined $pdfinfo_bin) {
        push @degraded, 'pdfinfo not installed — page count and slot width not checked';
    } else {
        my ($rc, $out, $err) = run_cmd([ $pdfinfo_bin, $pdf_path ], timeout => 30);
        if ($rc != 0) {
            push @errors, "[pdfinfo-error] pdfinfo failed on $pdf_arg: " . trim($err || $out);
        } else {
            $info_pages = ($out =~ /^Pages:\s*(\d+)\s*$/m) ? int($1) : undef;
            my $rot = ($out =~ /^Page rot:\s*(-?\d+)\s*$/m) ? ((int($1) % 360) + 360) % 360 : 0;
            if ($out =~ /^Page size:\s*([0-9.]+)\s*x\s*([0-9.]+)\s*pts/m) {
                $info_w = $1 + 0.0;
                $info_h = $2 + 0.0;
                if ($rot == 90 || $rot == 270) {
                    ($info_w, $info_h) = ($info_h, $info_w);
                }
                push @facts, sprintf(
                    'page: %.1f x %.1f pt, %s page(s)',
                    $info_w, $info_h, (defined $info_pages ? $info_pages : '?')
                );
            } else {
                push @facts, sprintf('page: unknown size, %s page(s)', (defined $info_pages ? $info_pages : '?'));
            }

            if (!defined($info_pages) || $info_pages != 1) {
                push @errors, sprintf(
                    '[pdf-page-count] expected 1 page, pdfinfo reported %s',
                    (defined $info_pages ? $info_pages : 'unknown')
                );
            }

            if (defined $opts->{width} && defined $info_w) {
                my $target = $opts->{width};
                my $diff   = abs($info_w - $target);
                my $rel    = ($target > 0) ? ($diff / $target) : 0.0;
                if ($rel > 0.25) {
                    push @errors, sprintf(
                        '[pdf-width-severe] width %.1f pt differs from target slot %.1f pt by %.1f%% (> 25%%)',
                        $info_w, $target, $rel * 100.0
                    );
                } elsif ($diff > $opts->{tol_warn}) {
                    push @warnings, sprintf(
                        '[pdf-width-drift] width %.1f pt differs from target slot %.1f pt by %.2f pt (> %.2f pt)',
                        $info_w, $target, $diff, $opts->{tol_warn}
                    );
                }
            }
        }
    }

    # 2. pdffonts check: font embedding and Type 3 glyph programs
    my $pdffonts_bin = find_in_path('pdffonts');
    if (!defined $pdffonts_bin) {
        push @degraded, 'pdffonts not installed — font embedding and Type 3 checks not checked';
    } else {
        my ($rc, $out, $err) = run_cmd([ $pdffonts_bin, $pdf_path ], timeout => 30);
        if ($rc != 0) {
            push @errors, "[pdffonts-error] pdffonts failed on $pdf_arg: " . trim($err || $out);
        } else {
            my @fonts = parse_pdffonts($out);
            my $unemb = 0;
            my $type3 = 0;
            for my $f (@fonts) {
                if ($f->{type} =~ /\AType\s*3\z/i) {
                    $type3++;
                    push @errors, "[pdf-font-type3] Type 3 font '$f->{name}' (bitmap/Type 3 glyphs rejected by venues)";
                }
                if ($f->{emb} eq 'no') {
                    $unemb++;
                    push @errors, "[pdf-font-unembedded] font '$f->{name}' ($f->{type}) is not embedded (emb=no)";
                }
            }
            push @facts, sprintf(
                'fonts: %d total, %d unembedded, %d Type 3',
                scalar(@fonts), $unemb, $type3
            );
        }
    }

    # 3. pdftotext -bbox check: min type size, clipping, overlap, and strays()
    my $pdftotext_bin = find_in_path('pdftotext');
    if (!defined $pdftotext_bin) {
        push @degraded, 'pdftotext not installed — min type size, clipping, overlap, and strays not checked';
    } else {
        my ($rc, $out, $err) = run_cmd([ $pdftotext_bin, '-bbox', $pdf_path, '-' ], timeout => 30);
        if ($rc != 0) {
            push @errors, "[pdftotext-error] pdftotext -bbox failed on $pdf_arg: " . trim($err || $out);
        } else {
            my ($pages, $words) = parse_bbox_xml($out);
            my %page_dims;
            for my $pg (@$pages) {
                if (defined $pg->{width} && defined $pg->{height}) {
                    $page_dims{ $pg->{index} } = [ $pg->{width}, $pg->{height} ];
                }
            }
            if (!%page_dims && defined $info_w && defined $info_h) {
                $page_dims{1} = [ $info_w, $info_h ];
            }

            if (!@$words) {
                push @degraded, 'pdftotext -bbox extracted 0 words (text may be outlined or rasterized — type/clipping/overlap/strays degraded)';
            } else {
                my $floor = $opts->{floor};
                my @sizes = sort { $a <=> $b } map { $_->{eff_size} } @$words;
                my $cnt   = scalar @sizes;
                my $med   = ($cnt % 2 == 1)
                    ? $sizes[ int(($cnt - 1) / 2) ]
                    : 0.5 * ($sizes[ int($cnt / 2) - 1 ] + $sizes[ int($cnt / 2) ]);
                push @facts, sprintf(
                    'type: %d word(s), min=%.2f pt, median=%.2f pt, max=%.2f pt (floor=%.1f pt)',
                    $cnt, $sizes[0], $med, $sizes[-1], $floor
                );

                # Min font size and edge clipping
                for my $wd (@$words) {
                    my $sz = $wd->{eff_size};
                    my $snippet = substr($wd->{text}, 0, 40);
                    if ($sz < $floor - 1.5) {
                        push @errors, sprintf(
                            "[pdf-type-tiny] word '%s' is %.2f pt (< %.2f pt hard limit for floor %.1f pt)",
                            $snippet, $sz, $floor - 1.5, $floor
                        );
                    } elsif ($sz < $floor - 0.1) {
                        push @warnings, sprintf(
                            "[pdf-type-small] word '%s' is %.2f pt (below floor %.1f pt)",
                            $snippet, $sz, $floor
                        );
                    }

                    my $dims = $page_dims{ $wd->{page} } || (defined($info_w) && defined($info_h) ? [ $info_w, $info_h ] : undef);
                    if (defined $dims) {
                        my ($pw, $ph) = @$dims;
                        if ($wd->{xmin} < -0.5 || $wd->{ymin} < -0.5
                            || $wd->{xmax} > $pw + 0.5 || $wd->{ymax} > $ph + 0.5)
                        {
                            push @errors, sprintf(
                                "[pdf-text-clipped] word '%s' bbox (%.1f,%.1f,%.1f,%.1f) extends outside page (%.1f x %.1f pt)",
                                $snippet, $wd->{xmin}, $wd->{ymin}, $wd->{xmax}, $wd->{ymax}, $pw, $ph
                            );
                        }
                    }
                }

                # Text-on-text overlap (shrunk ink-box intersection)
                my @boxes = map { [ shrunk_ink_box($_) ] } @$words;
                my $nw = scalar @$words;
                for (my $i = 0; $i < $nw; $i++) {
                    my $wa = $words->[$i];
                    my $ba = $boxes[$i];
                    for (my $j = $i + 1; $j < $nw; $j++) {
                        my $wb = $words->[$j];
                        next if $wa->{page} != $wb->{page};
                        next if $wa->{line_id} == $wb->{line_id};
                        next if is_halo_pair($wa->{text}, $wb->{text});
                        my $bb = $boxes[$j];
                        my $area = rect_intersect_area(@$ba, @$bb);
                        next if $area < 0.3;
                        my $sa = substr($wa->{text}, 0, 28);
                        my $sb = substr($wb->{text}, 0, 28);
                        if ($area > 0.8) {
                            push @errors, sprintf(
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

                # Stray printed numbers check
                my $do_strays = defined($opts->{strays})
                    ? $opts->{strays}
                    : (@source_paths > 0 ? 1 : 0);
                if ($do_strays) {
                    my $plain = join(' ', map { $_->{text} } @$words);
                    my @odd = check_strays($plain, \@source_paths, $opts->{allow_numbers});
                    if (@odd) {
                        push @errors, '[stray-number] printed number(s) absent from sources: ' . join(', ', @odd);
                    }
                }
            }
        }
    }

    my %e_seen;
    @errors = sort grep { !$e_seen{$_}++ } @errors;
    my %w_seen;
    @warnings = sort grep { !$w_seen{$_}++ } @warnings;
    my %d_seen;
    @degraded = grep { !$d_seen{$_}++ } @degraded;

    if (!$opts->{quiet}) {
        print "fig_check: $pdf_arg\n";
        for my $f (@facts) {
            print "  $f\n";
        }
    }
    for my $e (@errors) {
        print "  ERROR $e\n";
    }
    for my $w (@warnings) {
        print "  WARN  $w\n";
    }
    for my $d (@degraded) {
        print "  DEGRADED: $d\n";
    }
    if (!$opts->{quiet} || @errors || @warnings || @degraded) {
        printf "  %d error(s), %d warning(s), %d degraded\n",
            scalar(@errors), scalar(@warnings), scalar(@degraded);
    }

    return @errors ? 2 : 0;
}

# ==============================================================================
# CLI parsing and entrypoint
# ==============================================================================
sub print_usage {
    my ($fh) = @_;
    print {$fh} <<"END_USAGE";
usage: $CFG{prog_name} FIGURE.pdf [--width PT] [--floor PT] [--tol-warn PT]
                    [--sources FILE ...] [--strays | --no-strays]
                    [--allow-numbers N1,N2,...] [--quiet] [-h]

Check a figure PDF for page count, slot width, font embedding, Type 3 fonts,
minimum text size, edge clipping, text-on-text overlap, and stray numbers.

Exit codes: 0 = clean/warn/degraded, 2 = hard findings, 1 = error.
END_USAGE
}

sub parse_cli {
    my (@argv) = @_;
    my %opts = (
        pdf           => undef,
        width         => undef,
        floor         => $CFG{default_floor_pt},
        tol_warn      => $CFG{default_tol_warn},
        sources       => [],
        strays        => undef,
        allow_numbers => [],
        quiet         => 0,
        help          => 0,
    );

    my $i = 0;
    my $n = scalar @argv;
    while ($i < $n) {
        my $arg = $argv[$i];
        if ($arg eq '-h' || $arg eq '--help') {
            $opts{help} = 1;
            return \%opts;
        } elsif ($arg eq '-q' || $arg eq '--quiet') {
            $opts{quiet} = 1;
            $i++;
        } elsif ($arg eq '--strays') {
            $opts{strays} = 1;
            $i++;
        } elsif ($arg eq '--no-strays') {
            $opts{strays} = 0;
            $i++;
        } elsif ($arg =~ /\A--(width|floor|tol-warn)(?:=(.*))?\z/) {
            my ($k, $val) = ($1, $2);
            if (!defined $val) {
                die "--$k requires a numeric argument\n" if $i + 1 >= $n;
                $val = $argv[++$i];
            }
            die "--$k requires a valid number, got '$val'\n" unless is_finite_float($val);
            my $key = ($k eq 'tol-warn') ? 'tol_warn' : $k;
            $opts{$key} = $val + 0.0;
            $i++;
        } elsif ($arg =~ /\A--allow-numbers(?:=(.*))?\z/) {
            my $val = $1;
            if (!defined $val) {
                die "--allow-numbers requires an argument\n" if $i + 1 >= $n;
                $val = $argv[++$i];
            }
            for my $tok (split /,/, $val) {
                my $t = trim($tok);
                push @{ $opts{allow_numbers} }, $t if $t ne '';
            }
            $i++;
        } elsif ($arg =~ /\A--sources(?:=(.*))?\z/) {
            my $val = $1;
            if (defined $val) {
                push @{ $opts{sources} }, $val if $val ne '';
                $i++;
            } else {
                die "--sources requires at least one file path\n" if $i + 1 >= $n;
                push @{ $opts{sources} }, $argv[++$i];
                $i++;
                # Consume additional space-separated source files when FIGURE.pdf is already known.
                if (defined $opts{pdf}) {
                    while ($i < $n && $argv[$i] !~ /\A-/) {
                        push @{ $opts{sources} }, $argv[$i];
                        $i++;
                    }
                }
            }
        } elsif ($arg eq '--') {
            $i++;
            while ($i < $n) {
                die "unexpected positional argument: $argv[$i]\n" if defined $opts{pdf};
                $opts{pdf} = $argv[$i++];
            }
        } elsif ($arg =~ /\A-/) {
            die "unknown option: $arg\n";
        } else {
            if (!defined $opts{pdf}) {
                $opts{pdf} = $arg;
            } else {
                die "unexpected positional argument: $arg\n";
            }
            $i++;
        }
    }

    die "missing required FIGURE.pdf argument\n" unless defined $opts{pdf} && $opts{pdf} ne '';
    return \%opts;
}

sub main {
    my @argv = map { dec_utf8($_) } @_;
    my $opts;
    my $ok_parse = eval {
        $opts = parse_cli(@argv);
        1;
    };
    if (!$ok_parse) {
        my $err = $@ || 'invalid arguments';
        $err =~ s/\s+\z//;
        print STDERR "$CFG{prog_name}: error: $err\n";
        print_usage(\*STDERR);
        return 1;
    }
    if ($opts->{help}) {
        print_usage(\*STDOUT);
        return 0;
    }

    my $rc;
    my $ok_run = eval {
        $rc = run_check($opts);
        1;
    };
    if (!$ok_run) {
        my $err = $@ || 'unknown error';
        $err =~ s/\s+\z//;
        print STDERR "$CFG{prog_name}: error: $err\n";
        return 1;
    }
    return $rc;
}

exit(main(@ARGV));
