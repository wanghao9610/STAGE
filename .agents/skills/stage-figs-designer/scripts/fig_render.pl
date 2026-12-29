#!/usr/bin/env perl
# Zero-Python figure/table renderer, on-page previewer, contact-sheet builder,
# and column-width prober for STAGE.
#
# Core Perl 5 + standard CLI tools (Chrome/Chromium, Poppler, latexmk/TeX Live).
# Zero Python, zero jq, zero CPAN.
#
# Subcommands:
#   html    <src.html> [out.pdf] [--fonts DIR ...] [--scale 3] [--no-png]
#           [--render-yml PATH] [--width PT]
#   table   <src.tex> <out.pdf> --width <pt> [--main manus/main.tex] [--scale 3]
#           [--no-png] [--engine ENGINE]
#   onpage  <asset> <out.png> --label <lbl> [--main manus/main.tex]
#           [--chapter FILE] [--width <pt>] [--end <text>] [--dpi 144]
#           [--caption FILE] [--engine ENGINE]
#   grid    <out.png> LABEL=IMG ... [--per-row 2] [--width 1500]
#   pages    <doc.pdf> <out.png> [--pages 1 2 ...] [--range 1-8]
#            [--per-row 4] [--dpi 110]
#   measure  [--main manus/main.tex] [--template cycls/<cycle>/template]
#            [--engine ENGINE]
#   pptx     <src.html|src.svg> <out.pptx> [--slide-size paper|16x9]
#            [--render-yml PATH] [...] (forwards to sibling fig_pptx.pl export)
#   pptx-pdf <src.pptx> [out.pdf] [--soffice PATH] [--external-pdf PATH]
#            [--render-yml PATH] [...] (forwards to sibling fig_pptx.pl to-pdf)
#
# Exit codes: 0 = ok, 1 = error (pptx-pdf forwards exit code 2 when degraded).

use strict;
use warnings;
use utf8;

use Cwd qw(getcwd realpath abs_path);
use Digest::SHA ();
use Encode qw(decode encode FB_DEFAULT);
use Fcntl qw(S_ISREG O_RDONLY O_NONBLOCK);
use File::Basename qw(dirname basename);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path remove_tree);
use File::Spec ();
use File::Temp qw(tempdir);
use Getopt::Long qw(GetOptionsFromArray :config no_ignore_case permute);
use IPC::Open3 qw(open3);
use POSIX qw(strftime);
use Symbol qw(gensym);
use Time::HiRes qw(time sleep);

binmode(STDOUT, ':encoding(UTF-8)');
binmode(STDERR, ':encoding(UTF-8)');

# ==============================================================================
# Repo-specific configuration constants (STAGE defaults; isolate for STORY reuse)
# ==============================================================================
my %CFG = (
    prog_name       => 'fig_render.pl',
    default_main    => 'manus/main.tex',
    default_engine  => 'pdflatex',
    default_scale   => 3,
    default_dpi     => 144,
    default_per_row => 2,
    default_grid_w  => 1500,
    default_pages_r => 4,
    default_pages_d => 110,
    measure_marker  => 'STAGE_MEASURE',
    manus_dir       => 'manus',
    fig_pptx_script => 'fig_pptx.pl',
);

my @CLEANUP_FILES;
END {
    for my $f (@CLEANUP_FILES) {
        if (defined($f) && -e $f) {
            unlink $f;
        }
    }
}

# ==============================================================================
# Low-level path, I/O, URI, .env, and subprocess helpers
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

sub abs_path_maybe {
    my ($p) = @_;
    my $abs = File::Spec->file_name_is_absolute($p)
        ? $p
        : File::Spec->catfile(dec_utf8(getcwd()), $p);
    my $rp = realpath(fs_path($abs));
    return defined($rp) ? dec_utf8($rp) : File::Spec->canonpath($abs);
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

sub write_bytes {
    my ($path, $bytes) = @_;
    my $parent = dirname(fs_path($path));
    make_path($parent) unless -d $parent;
    open(my $fh, '>:raw', fs_path($path)) or die "cannot write $path: $!\n";
    print {$fh} $bytes;
    close($fh) or die "cannot close $path: $!\n";
    return $path;
}

sub write_text {
    my ($path, $text) = @_;
    return write_bytes($path, encode('UTF-8', $text));
}

sub sha256_file {
    my ($path) = @_;
    my $bytes = safe_read_bytes($path);
    my $sha = Digest::SHA->new(256);
    $sha->add($bytes);
    return $sha->hexdigest;
}

sub path_to_file_uri {
    my ($path) = @_;
    my $abs = abs_path_maybe($path);
    my $utf8_bytes = encode('UTF-8', $abs);
    $utf8_bytes =~ s{([^A-Za-z0-9\-_.~/:])}{sprintf('%%%02X', ord($1))}ge;
    $utf8_bytes = "/$utf8_bytes" unless $utf8_bytes =~ m{\A/};
    return "file://$utf8_bytes";
}

sub html_escape {
    my ($s) = @_;
    $s //= '';
    $s =~ s/&/&amp;/g;
    $s =~ s/</&lt;/g;
    $s =~ s/>/&gt;/g;
    $s =~ s/"/&quot;/g;
    return $s;
}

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

sub find_repo_root {
    my ($start) = @_;
    my $dir = defined($start) ? abs_path_maybe($start) : dec_utf8(realpath(getcwd()));
    $dir = dirname($dir) if -f fs_path($dir);
    my $cur = $dir;
    for (1 .. 10) {
        return $cur if -d fs_path(join_path($cur, $CFG{manus_dir})) || -f fs_path(join_path($cur, '.env'));
        my $parent = dirname($cur);
        last if $parent eq $cur;
        $cur = $parent;
    }
    return dec_utf8(realpath(getcwd()));
}

sub read_env_value {
    my ($root, $key, $default) = @_;
    $default = '' unless defined $default;
    if (defined $ENV{$key} && $ENV{$key} ne '') {
        return dec_utf8($ENV{$key});
    }
    my $env_file = join_path($root, '.env');
    return $default unless -f fs_path($env_file);
    my $text = eval { safe_read_text($env_file) };
    return $default if $@ || !defined($text);
    my $val;
    for my $raw (split_lines($text)) {
        my $line = $raw;
        $line =~ s/\r\z//;
        if ($line =~ /\A\s*(?:export\s+)?\Q$key\E=(.*)\z/) {
            $val = trim($1);
        }
    }
    return $default if !defined($val) || $val eq '';
    if (length($val) >= 2) {
        my ($f, $l) = (substr($val, 0, 1), substr($val, -1));
        if (($f eq '"' && $l eq '"') || ($f eq "'" && $l eq "'")) {
            $val = substr($val, 1, length($val) - 2);
        }
    }
    return $val;
}

sub find_in_path {
    my ($cmd) = @_;
    return $cmd if File::Spec->file_name_is_absolute($cmd) && -f fs_path($cmd) && -x fs_path($cmd);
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
    my $timeout = $opts{timeout} // 120;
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
        return (124, decode('UTF-8', $stdout_bytes, FB_DEFAULT), "command timed out after ${timeout}s");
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

sub prepend_kpath {
    my ($prefix, $current) = @_;
    $current //= '';
    return "$prefix:" if $current eq '';
    return ($current =~ /:\z/) ? "$prefix:$current" : "$prefix:$current:";
}

sub copy_tree_filtered {
    my ($src, $dst) = @_;
    my %skip_dirs  = map { $_ => 1 } ('.git', 'wkdrs', '.build');
    my $skip_re    = qr/\.(?:aux|log|fls|fdb_latexmk|synctex\.gz|out|toc|bbl|blg)\z/i;

    make_path(fs_path($dst));
    opendir(my $dh, fs_path($src)) or die "cannot open directory $src: $!\n";
    my @entries = sort grep { $_ ne '.' && $_ ne '..' } map { dec_utf8($_) } readdir($dh);
    closedir($dh);

    for my $name (@entries) {
        my $s = join_path($src, $name);
        my $d = join_path($dst, $name);
        if (-d fs_path($s)) {
            next if $skip_dirs{$name};
            copy_tree_filtered($s, $d);
        } elsif (-f fs_path($s)) {
            next if $name =~ $skip_re;
            my $bytes = safe_read_bytes($s);
            write_bytes($d, $bytes);
        }
    }
}

# ==============================================================================
# Pure-Perl OpenType/TrueType (SFNT) parser: name + OS/2 + post tables
# ==============================================================================
sub decode_sfnt_name_bytes {
    my ($raw, $platform_id, $encoding_id) = @_;
    if ($platform_id == 0 || ($platform_id == 3 && ($encoding_id == 1 || $encoding_id == 10 || $encoding_id == 0))) {
        my $s = decode('UTF-16BE', $raw, FB_DEFAULT);
        $s =~ s/\x00//g;
        return trim($s);
    }
    if ($platform_id == 1 && $encoding_id == 0) {
        my $enc = Encode::find_encoding('MacRoman') ? 'MacRoman' : 'ISO-8859-1';
        my $s = decode($enc, $raw, FB_DEFAULT);
        $s =~ s/\x00//g;
        return trim($s);
    }
    my $s = decode('ISO-8859-1', $raw, FB_DEFAULT);
    $s =~ s/\x00//g;
    return trim($s);
}

sub name_record_priority {
    my ($plat, $enc, $lang) = @_;
    return 1 if $plat == 3 && ($enc == 1 || $enc == 10) && $lang == 0x0409;
    return 2 if $plat == 0;
    return 3 if $plat == 3 && ($enc == 1 || $enc == 10);
    return 4 if $plat == 1 && $enc == 0 && $lang == 0;
    return 5 if $plat == 1 && $enc == 0;
    return 6 if $plat == 3;
    return 7;
}

sub parse_sfnt_font {
    my ($font_path) = @_;
    my $data = safe_read_bytes($font_path);
    my $len  = length($data);
    return undef if $len < 12;

    my ($sfnt_ver, $num_tables) = unpack('a4 n', substr($data, 0, 6));
    return undef unless $sfnt_ver eq "\x00\x01\x00\x00" || $sfnt_ver eq 'OTTO' || $sfnt_ver eq 'true';
    return undef if $num_tables == 0 || 12 + 16 * $num_tables > $len;

    my %tables;
    for my $i (0 .. $num_tables - 1) {
        my ($tag, undef, $off, $tlen) = unpack('a4 N N N', substr($data, 12 + 16 * $i, 16));
        next if $off + $tlen > $len;
        $tables{$tag} = [ $off, $tlen ];
    }

    # Parse 'name' table: ID 16 (Preferred Family) fallback ID 1 (Font Family)
    my $family;
    if (exists $tables{'name'}) {
        my ($noff, $nlen) = @{ $tables{'name'} };
        if ($nlen >= 6) {
            my (undef, $count, $str_off) = unpack('n n n', substr($data, $noff, 6));
            my (%best_val, %best_prio);
            for my $i (0 .. $count - 1) {
                my $rec_pos = $noff + 6 + 12 * $i;
                last if $rec_pos + 12 > $noff + $nlen;
                my ($plat, $enc, $lang, $name_id, $slen, $soff) = unpack('n6', substr($data, $rec_pos, 12));
                next unless $name_id == 16 || $name_id == 1;
                my $spos = $noff + $str_off + $soff;
                next if $spos + $slen > $len || $slen == 0;
                my $decoded = decode_sfnt_name_bytes(substr($data, $spos, $slen), $plat, $enc);
                next if $decoded eq '';
                my $prio = name_record_priority($plat, $enc, $lang);
                if (!exists($best_prio{$name_id}) || $prio < $best_prio{$name_id}) {
                    $best_prio{$name_id} = $prio;
                    $best_val{$name_id}  = $decoded;
                }
            }
            $family = $best_val{16} // $best_val{1};
        }
    }
    return undef unless defined($family) && $family ne '';

    # Parse 'OS/2' table: usWeightClass (offset 4) and fsSelection (offset 62)
    my $weight    = 400;
    my $is_italic = 0;
    if (exists $tables{'OS/2'}) {
        my ($ooff, $olen) = @{ $tables{'OS/2'} };
        if ($olen >= 6) {
            my $w = unpack('n', substr($data, $ooff + 4, 2));
            $weight = $w if $w > 0;
        }
        if ($olen >= 64) {
            my $fs_sel = unpack('n', substr($data, $ooff + 62, 2));
            $is_italic = 1 if ($fs_sel & 1);
        }
    }

    # Parse 'post' table: italicAngle (offset 4, Fixed 16.16)
    if (exists $tables{'post'}) {
        my ($poff, $plen) = @{ $tables{'post'} };
        if ($plen >= 8) {
            my $italic_angle_raw = unpack('N', substr($data, $poff + 4, 4));
            $is_italic = 1 if $italic_angle_raw != 0;
        }
    }

    return {
        family => $family,
        weight => $weight,
        style  => ($is_italic ? 'italic' : 'normal'),
        path   => abs_path_maybe($font_path),
    };
}

sub build_font_face_css {
    my (@font_dirs) = @_;
    my %rules;
    my %families;

    for my $dir (@font_dirs) {
        next unless defined($dir) && $dir ne '' && -d fs_path($dir);
        my @files;
        find(
            {
                wanted => sub {
                    return unless -f $_;
                    my $p = dec_utf8($File::Find::name);
                    push @files, $p if $p =~ /\.(?:ttf|otf)\z/i;
                },
                no_chdir => 1,
            },
            fs_path($dir)
        );
        for my $f (sort @files) {
            my $meta = eval { parse_sfnt_font($f) };
            next if $@ || !defined($meta);
            my $fam = $meta->{family};
            my $esc_fam = $fam;
            $esc_fam =~ s/\\/\\\\/g;
            $esc_fam =~ s/"/\\"/g;
            my $uri = path_to_file_uri($meta->{path});
            my $key = join("\0", $fam, sprintf('%04d', $meta->{weight}), $meta->{style});
            $rules{$key} = sprintf(
                '@font-face{font-family:"%s";font-weight:%d;font-style:%s;src:url("%s")}',
                $esc_fam, $meta->{weight}, $meta->{style}, $uri
            );
            $families{$fam} = 1;
        }
    }

    return ('', []) unless %rules;
    my $css = '<style>' . join('', map { $rules{$_} } sort keys %rules) . '</style>';
    return ($css, [ sort keys %families ]);
}

# ==============================================================================
# Chrome / Poppler / LaTeX helpers
# ==============================================================================
sub resolve_chrome {
    my ($root) = @_;
    my $explicit;
    if (defined $ENV{CHROME} && $ENV{CHROME} ne '') {
        $explicit = dec_utf8($ENV{CHROME});
    } else {
        my $from_env = read_env_value($root, 'CHROME', '');
        $explicit = $from_env if $from_env ne '';
    }
    if (defined $explicit) {
        my $found = find_in_path($explicit);
        return $found if defined $found;
        die "CHROME points to missing or non-executable browser: $explicit\n";
    }

    my @path_names = (
        'google-chrome', 'google-chrome-stable', 'chromium',
        'chromium-browser', 'chrome', 'microsoft-edge',
    );
    for my $name (@path_names) {
        my $found = find_in_path($name);
        return $found if defined $found;
    }

    my @abs_cands = (
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
        '/Applications/Chromium.app/Contents/MacOS/Chromium',
        '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
        '/usr/bin/google-chrome',
        '/usr/bin/chromium',
        '/usr/bin/chromium-browser',
        '/mnt/c/Program Files/Google/Chrome/Application/chrome.exe',
        '/mnt/c/Program Files (x86)/Google/Chrome/Application/chrome.exe',
    );
    for my $cand (@abs_cands) {
        return $cand if -f fs_path($cand) && -x fs_path($cand);
    }

    return undef;
}

sub run_chrome_print_pdf {
    my ($chrome_bin, $html_path, $pdf_path) = @_;
    die "No Chrome or Chromium found. Install one, or set CHROME in environment or .env.\n"
        unless defined $chrome_bin;

    my $pdf_abs = abs_path_maybe($pdf_path);
    make_path(dirname(fs_path($pdf_abs))) unless -d dirname(fs_path($pdf_abs));
    my $uri = path_to_file_uri($html_path);
    my @sandbox = ($> == 0) ? ('--no-sandbox') : ();

    my $last_err = '';
    for my $attempt (0 .. 2) {
        my $profile = dec_utf8(tempdir('stage-chrome-XXXXXX', TMPDIR => 1, CLEANUP => 1));
        my $start = int(time());
        my @cmd = (
            $chrome_bin,
            @sandbox,
            '--headless',
            '--disable-gpu',
            '--allow-file-access-from-files',
            '--hide-scrollbars',
            "--user-data-dir=$profile",
            '--no-first-run',
            '--no-default-browser-check',
            '--no-pdf-header-footer',
            '--virtual-time-budget=8000',
            '--run-all-compositor-stages-before-draw',
            "--print-to-pdf=$pdf_abs",
            $uri,
        );
        my ($rc, $out, $err) = run_cmd(\@cmd, timeout => 90);
        if ($rc == 0 && -f fs_path($pdf_abs) && -s fs_path($pdf_abs)) {
            return $pdf_abs;
        }
        if (-f fs_path($pdf_abs) && -s fs_path($pdf_abs)) {
            my @st = stat(fs_path($pdf_abs));
            if (@st && $st[9] >= $start) {
                return $pdf_abs;
            }
        }
        $last_err = trim($err || $out || "chrome exited with code $rc");
        sleep(1.5) if $attempt < 2;
    }
    die "Chrome PDF print failed after 3 attempts: $last_err\n";
}

sub pdf_to_png_page {
    my ($pdf_path, $out_png, $dpi, $page_num) = @_;
    $dpi      //= 216;
    $page_num //= 1;
    my $pdftoppm = find_in_path('pdftoppm');
    if (!defined $pdftoppm) {
        return (0, 'pdftoppm not installed — PNG preview skipped');
    }
    my $out_abs = abs_path_maybe($out_png);
    make_path(dirname(fs_path($out_abs))) unless -d dirname(fs_path($out_abs));
    my $prefix = $out_abs;
    my $rename_needed = 0;
    if ($prefix =~ s/\.png\z//i) {
        # pdftoppm -singlefile appends .png directly
    } else {
        $rename_needed = 1;
    }
    my ($rc, $out, $err) = run_cmd(
        [ $pdftoppm, '-png', '-r', "$dpi", '-f', "$page_num", '-l', "$page_num", '-singlefile', $pdf_path, $prefix ],
        timeout => 60
    );
    if ($rc != 0) {
        die "pdftoppm failed (exit $rc): " . trim($err || $out) . "\n";
    }
    my $generated = "$prefix.png";
    if ($rename_needed && -f fs_path($generated)) {
        rename(fs_path($generated), fs_path($out_abs))
            or die "cannot move $generated to $out_abs: $!\n";
    }
    die "pdftoppm exited 0 but did not produce $out_abs\n" unless -f fs_path($out_abs);
    return (1, $out_abs);
}

sub query_pdfinfo_summary {
    my ($pdf_path) = @_;
    my $pdfinfo = find_in_path('pdfinfo');
    return undef unless defined $pdfinfo;
    my ($rc, $out) = run_cmd([ $pdfinfo, $pdf_path ], timeout => 30);
    return undef if $rc != 0;
    my $pages = ($out =~ /^Pages:\s*(\d+)\s*$/m) ? int($1) : undef;
    my $rot   = ($out =~ /^Page rot:\s*(-?\d+)\s*$/m) ? ((int($1) % 360) + 360) % 360 : 0;
    my ($w, $h);
    if ($out =~ /^Page size:\s*([0-9.]+)\s*x\s*([0-9.]+)\s*pts/m) {
        ($w, $h) = ($1 + 0.0, $2 + 0.0);
        ($w, $h) = ($h, $w) if $rot == 90 || $rot == 270;
    }
    return { pages => $pages, width => $w, height => $h };
}

sub detect_magic_engine {
    my ($tex_path) = @_;
    return '' unless -f fs_path($tex_path);
    my $text = eval { safe_read_text($tex_path) };
    return '' if $@ || !defined($text);
    my $lno = 0;
    for my $raw (split_lines($text)) {
        $lno++;
        last if $lno > 20;
        my $line = $raw;
        $line =~ s/\A\x{feff}// if $lno == 1;
        $line =~ s/\r\z//;
        if ($line =~ /\A\s*%\s*!tex\s+(?:ts-)?program\s*=\s*(pdflatex|xelatex|lualatex)\s*\z/i) {
            return lc($1);
        }
    }
    return '';
}

sub resolve_latex_engine {
    my ($root, $cli_engine, $main_tex) = @_;
    my $eng = '';
    if (defined $cli_engine && $cli_engine ne '') {
        $eng = lc(trim($cli_engine));
    } elsif (defined $ENV{LATEX_ENGINE} && $ENV{LATEX_ENGINE} ne '') {
        $eng = lc(trim(dec_utf8($ENV{LATEX_ENGINE})));
    } else {
        my $dotenv_eng = lc(trim(read_env_value($root, 'LATEX_ENGINE', '')));
        my $magic_eng  = defined($main_tex) ? detect_magic_engine($main_tex) : '';
        $eng = $dotenv_eng || $magic_eng || $CFG{default_engine};
    }
    my %flag_map = (
        pdflatex => '-pdf',
        xelatex  => '-xelatex',
        lualatex => '-lualatex',
    );
    die "unsupported LATEX_ENGINE '$eng' (use pdflatex, xelatex, or lualatex)\n"
        unless exists $flag_map{$eng};
    return ($eng, $flag_map{$eng});
}

sub strip_tex_comment {
    my ($line) = @_;
    my @ch = split //, $line;
    my $bs = 0;
    for my $idx (0 .. $#ch) {
        if ($ch[$idx] eq '%' && ($bs % 2) == 0) {
            return $idx > 0 ? join('', @ch[0 .. $idx - 1]) : '';
        }
        $bs = ($ch[$idx] eq '\\') ? $bs + 1 : 0;
    }
    return $line;
}

sub extract_uncommented_preamble {
    my ($tex_text) = @_;
    my @out;
    for my $raw (split_lines($tex_text)) {
        my $code = strip_tex_comment($raw);
        if ($code =~ /\\begin\s*\{document\}/) {
            my ($before) = split /\\begin\s*\{document\}/, $code, 2;
            push @out, $before if defined($before) && trim($before) ne '';
            return join("\n", @out) . "\n";
        }
        push @out, $raw;
    }
    die "could not find uncommented \\begin{document} in main TeX file\n";
}

sub consume_balanced_braces {
    my ($text, $pos, $open_ch, $close_ch) = @_;
    my $n = length($text);
    return (undef, $pos) if $pos >= $n || substr($text, $pos, 1) ne $open_ch;
    my $depth = 0;
    my $i = $pos;
    while ($i < $n) {
        my $c = substr($text, $i, 1);
        if ($c eq '\\' && $i + 1 < $n) {
            $i += 2;
            next;
        }
        if ($c eq $open_ch) {
            $depth++;
        } elsif ($c eq $close_ch) {
            $depth--;
            if ($depth == 0) {
                return (substr($text, $pos + 1, $i - $pos - 1), $i + 1);
            }
        }
        $i++;
    }
    return (undef, $pos);
}

sub strip_macro_with_args {
    my ($text, $cmd_re, $allow_opt) = @_;
    my $out = '';
    my $pos = 0;
    my $n   = length($text);
    while ($pos < $n) {
        if (substr($text, $pos) =~ /\G(.*?)(\\(?:$cmd_re)\*?)/sgc) {
            my $prefix = $1;
            my $match_len = length($1) + length($2);
            my $after = $pos + $match_len;
            # Ensure not escaped backslash before command
            my $bs = 0;
            my $k = length($prefix) - 1;
            while ($k >= 0 && substr($prefix, $k, 1) eq '\\') { $bs++; $k--; }
            if (($bs % 2) == 1) {
                $out .= $prefix . $2;
                $pos = $after;
                next;
            }
            $out .= $prefix;
            my $p = $after;
            while ($p < $n && substr($text, $p, 1) =~ /[ \t\r\n]/) { $p++; }
            if ($allow_opt && $p < $n && substr($text, $p, 1) eq '[') {
                my ($opt, $p2) = consume_balanced_braces($text, $p, '[', ']');
                if (defined $opt) {
                    $p = $p2;
                    while ($p < $n && substr($text, $p, 1) =~ /[ \t\r\n]/) { $p++; }
                }
            }
            if ($p < $n && substr($text, $p, 1) eq '{') {
                my ($arg, $p2) = consume_balanced_braces($text, $p, '{', '}');
                if (defined $arg) {
                    $pos = $p2;
                    next;
                }
            }
            $out .= $2;
            $pos = $after;
        } else {
            $out .= substr($text, $pos);
            last;
        }
    }
    return $out;
}

sub unwrap_table_float {
    my ($tex) = @_;
    my $body = $tex;
    if ($body =~ /\\begin\s*\{table\*?\}/) {
        $body =~ s/\\begin\s*\{table\*?\}(?:\s*\[[^\]]*\])?//g;
        $body =~ s/\\end\s*\{table\*?\}//g;
        $body = strip_macro_with_args($body, 'caption|captionof', 1);
        $body = strip_macro_with_args($body, 'label', 0);
    }
    return trim($body);
}

sub read_image_dimensions {
    my ($path) = @_;
    my $bytes = eval { safe_read_bytes($path) };
    return (undef, undef) if $@ || !defined($bytes);
    my $len = length($bytes);
    # PNG: 8-byte signature + IHDR chunk (width, height at bytes 16..23)
    if ($len >= 24 && substr($bytes, 0, 8) eq "\x89PNG\r\n\x1a\n") {
        my ($w, $h) = unpack('N N', substr($bytes, 16, 8));
        return ($w, $h) if $w > 0 && $h > 0;
    }
    # JPEG: scan SOF0/SOF1/SOF2 markers
    if ($len >= 4 && substr($bytes, 0, 2) eq "\xFF\xD8") {
        my $pos = 2;
        while ($pos + 4 < $len) {
            last unless ord(substr($bytes, $pos, 1)) == 0xFF;
            my $marker = ord(substr($bytes, $pos + 1, 1));
            $pos += 2;
            next if $marker == 0xFF || $marker == 0x00 || $marker == 0x01 || ($marker >= 0xD0 && $marker <= 0xD9);
            last if $pos + 2 > $len;
            my $seg_len = unpack('n', substr($bytes, $pos, 2));
            last if $seg_len < 2 || $pos + $seg_len > $len;
            if ($marker == 0xC0 || $marker == 0xC1 || $marker == 0xC2) {
                if ($seg_len >= 7) {
                    my ($h, $w) = unpack('n n', substr($bytes, $pos + 3, 4));
                    return ($w, $h) if $w > 0 && $h > 0;
                }
                last;
            }
            $pos += $seg_len;
        }
    }
    return (undef, undef);
}

# ==============================================================================
# Subcommand 1: html
# ==============================================================================
sub cmd_html {
    my (@argv) = @_;
    my @fonts_cli;
    my ($scale, $no_png, $render_yml, $width_opt, $help) = ($CFG{default_scale}, 0, undef, undef, 0);
    my $ok = GetOptionsFromArray(
        \@argv,
        'h|help'       => \$help,
        'fonts=s@'     => \@fonts_cli,
        'scale=f'      => \$scale,
        'no-png'       => \$no_png,
        'render-yml=s' => \$render_yml,
        'width=f'      => \$width_opt,
    );
    if (!$ok || $help) {
        my $fh = $help ? \*STDOUT : \*STDERR;
        print {$fh} "usage: $CFG{prog_name} html <src.html> [out.pdf] [--fonts DIR ...] [--scale 3] [--no-png] [--render-yml PATH] [--width PT]\n";
        return $help ? 0 : 1;
    }
    die "html requires <src.html> [out.pdf]\n" if @argv < 1 || @argv > 2;
    my $src_arg = $argv[0];
    my $src_abs = ensure_regular_file($src_arg);
    my $out_pdf = defined($argv[1]) ? $argv[1] : do {
        my $p = $src_abs;
        $p =~ s/\.(?:html|htm)\z//i;
        "$p.pdf";
    };
    my $out_pdf_abs = abs_path_maybe($out_pdf);
    my $root = find_repo_root($src_abs);

    # Collect font directories in ascending precedence order (later wins):
    #   1. .env / ENV FIG_FONTS_DIR
    #   2. Sibling multi-file figure folder (or parent folder when not srcs/)
    #   3. Explicit --fonts DIR ...
    my @font_dirs;
    my $env_fonts = read_env_value($root, 'FIG_FONTS_DIR', '');
    if ($env_fonts ne '') {
        for my $entry (split /:/, $env_fonts) {
            my $e = trim($entry);
            next if $e eq '';
            my $cand = File::Spec->file_name_is_absolute($e) ? $e : join_path($root, $e);
            push @font_dirs, $cand if -d fs_path($cand);
        }
    }

    my $src_dir  = dirname($src_abs);
    my $src_base = basename($src_abs);
    (my $src_stem = $src_base) =~ s/\.(?:html|htm)\z//i;
    if (basename($src_dir) ne 'srcs') {
        push @font_dirs, $src_dir;
        my $sub_fonts = join_path($src_dir, 'fonts');
        push @font_dirs, $sub_fonts if -d fs_path($sub_fonts);
    }
    for my $sib (join_path($src_dir, $src_stem), join_path($src_dir, "$src_stem.assets")) {
        push @font_dirs, $sib if -d fs_path($sib);
    }
    for my $fd (@fonts_cli) {
        my $cand = abs_path_maybe($fd);
        die "--fonts directory not found: $fd\n" unless -d fs_path($cand);
        push @font_dirs, $cand;
    }

    my ($font_css, $families) = build_font_face_css(@font_dirs);
    my $html_text = safe_read_text($src_abs);
    my $injected  = $html_text;
    if ($font_css ne '') {
        if ($injected =~ s/(<head\b[^>]*>)/$1$font_css/i) {
            # injected right after <head>
        } else {
            $injected = $font_css . $injected;
        }
    }

    my $tmp_html = join_path($src_dir, ".$src_stem.tmp.$$.html");
    push @CLEANUP_FILES, $tmp_html;
    write_text($tmp_html, $injected);

    my $chrome_bin = resolve_chrome($root);
    my $render_ok = eval {
        run_chrome_print_pdf($chrome_bin, $tmp_html, $out_pdf_abs);
        1;
    };
    my $render_err = $@;
    unlink fs_path($tmp_html) if -e fs_path($tmp_html);
    die $render_err unless $render_ok;

    my $png_note = '';
    if (!$no_png) {
        my $png_path = $out_pdf_abs;
        $png_path =~ s/\.pdf\z//i;
        $png_path .= '.png';
        my $dpi = int(72.0 * $scale + 0.5);
        my ($ok_png, $detail) = pdf_to_png_page($out_pdf_abs, $png_path, $dpi, 1);
        if ($ok_png) {
            $png_note = " | png: $detail (${dpi} DPI)";
        } else {
            $png_note = " | DEGRADED: $detail";
        }
    }

    my $target_w = $width_opt;
    if (!defined $target_w && $html_text =~ /\@page\s*\{[^}]*\bsize\s*:\s*([0-9.]+)\s*pt/is) {
        $target_w = $1 + 0.0;
    }

    if (defined $render_yml && $render_yml ne '') {
        my $render_yml_abs = abs_path_maybe($render_yml);
        my $out_pdf_dir    = dirname($out_pdf_abs);
        (my $out_pdf_stem  = basename($out_pdf_abs)) =~ s/\.pdf\z//i;
        my $yml_dir        = dirname($render_yml_abs);
        my $yml_base       = basename($render_yml_abs);
        (my $yml_stem      = $yml_base) =~ s/\.render\.yml\z//i;
        my $has_companion_pptx = (
            -f fs_path(join_path($src_dir, "$src_stem.pptx"))
            || -f fs_path(join_path($out_pdf_dir, "$out_pdf_stem.pptx"))
            || -f fs_path(join_path($out_pdf_dir, "$src_stem.pptx"))
            || ($yml_stem ne $yml_base && -f fs_path(join_path($yml_dir, "$yml_stem.pptx")))
        ) ? 1 : 0;

        my @preserved_pptx_lines;
        if (-f fs_path($render_yml_abs) && $has_companion_pptx) {
            my $old_text = eval { safe_read_text($render_yml_abs) };
            if (!$@ && defined $old_text) {
                my $old_meta = parse_flat_yml($old_text);
                for my $k (qw(pptx_source_sha256 pptx_sha256 pptx_renderer pptx_exported)) {
                    if (defined $old_meta->{$k} && $old_meta->{$k} ne '') {
                        my $v = $old_meta->{$k};
                        if ($v =~ /[\s#'"]/) {
                            $v =~ s/\\/\\\\/g;
                            $v =~ s/"/\\"/g;
                            $v = qq{"$v"};
                        }
                        push @preserved_pptx_lines, "$k: $v\n";
                    }
                }
            }
        }

        my $src_sha = sha256_file($src_abs);
        my $out_sha = sha256_file($out_pdf_abs);
        my $today   = strftime('%Y-%m-%d', localtime());
        my $yml = "source_sha256: $src_sha\n"
                . "output_sha256: $out_sha\n"
                . "renderer: chrome-headless\n"
                . "rendered: $today\n";
        if (defined $target_w) {
            $yml .= sprintf("target_width_pt: %.2f\n", $target_w);
        }
        $yml .= join('', @preserved_pptx_lines);
        write_text($render_yml_abs, $yml);
    }

    my $info = query_pdfinfo_summary($out_pdf_abs);
    my $dim_s = '';
    if (defined $info && defined $info->{width} && defined $info->{height}) {
        $dim_s = sprintf(' (%.1f x %.1f pt, %s page(s))', $info->{width}, $info->{height}, $info->{pages} // '?');
    }
    print "rendered: $out_pdf_abs$dim_s$png_note\n";
    if (@$families) {
        print 'fonts injected: ' . join(', ', @$families) . "\n";
    }
    return 0;
}

# ==============================================================================
# Subcommand 2: table
# ==============================================================================
sub cmd_table {
    my (@argv) = @_;
    my ($width, $main_arg, $scale, $no_png, $engine_arg, $help)
        = (undef, $CFG{default_main}, $CFG{default_scale}, 0, undef, 0);
    my $ok = GetOptionsFromArray(
        \@argv,
        'h|help'   => \$help,
        'width=f'  => \$width,
        'main=s'   => \$main_arg,
        'scale=f'  => \$scale,
        'no-png'   => \$no_png,
        'engine=s' => \$engine_arg,
    );
    if (!$ok || $help) {
        my $fh = $help ? \*STDOUT : \*STDERR;
        print {$fh} "usage: $CFG{prog_name} table <src.tex> <out.pdf> --width <pt> [--main manus/main.tex] [--scale 3] [--no-png] [--engine ENGINE]\n";
        return $help ? 0 : 1;
    }
    die "table requires <src.tex> <out.pdf>\n" if @argv != 2;
    die "table requires --width <pt> (> 0)\n" unless defined($width) && $width > 0;

    my $src_abs  = ensure_regular_file($argv[0]);
    my $out_pdf  = abs_path_maybe($argv[1]);
    my $main_abs = ensure_regular_file($main_arg);
    my $root     = find_repo_root($main_abs);

    my $latexmk = find_in_path('latexmk');
    die "latexmk not found on PATH; install TeX Live or MacTeX.\n" unless defined $latexmk;
    my ($engine, $engine_flag) = resolve_latex_engine($root, $engine_arg, $main_abs);

    my $tmp      = dec_utf8(tempdir('stage-table-XXXXXX', TMPDIR => 1, CLEANUP => 1));
    my $copy_dir = join_path($tmp, 'manus');
    copy_tree_filtered(dirname($main_abs), $copy_dir);

    my $main_text = safe_read_text($main_abs);
    my $preamble  = extract_uncommented_preamble($main_text);
    my $tab_body  = unwrap_table_float(safe_read_text($src_abs));

    my $pic_tex = join_path($copy_dir, 'picture.tex');
    my $w_str   = sprintf('%.4f', $width);
    $w_str =~ s/0+\z//;
    $w_str =~ s/\.\z//;
    write_text($pic_tex, $preamble . <<"END_TEX");
\\begin{document}
\\pagestyle{empty}
\\hoffset=-1in \\voffset=-1in
\\setbox0=\\vbox{\\hsize=${w_str}pt \\linewidth=\\hsize \\columnwidth=\\hsize \\centering
$tab_body
\\par}
\\ifdefined\\pdfpagewidth
  \\pdfpagewidth=\\wd0 \\pdfpageheight=\\dimexpr\\ht0+\\dp0\\relax
\\else\\ifdefined\\pagewidth
  \\pagewidth=\\wd0 \\pageheight=\\dimexpr\\ht0+\\dp0\\relax
\\else
  \\special{papersize=\\the\\wd0,\\the\\dimexpr\\ht0+\\dp0\\relax}%
\\fi\\fi
\\shipout\\vbox{\\box0}
\\csname \@\@end\\endcsname
END_TEX

    my %env = %ENV;
    $env{TEXINPUTS} = prepend_kpath(".:$copy_dir/stys//", $env{TEXINPUTS});
    $env{BSTINPUTS} = prepend_kpath(".:$copy_dir/stys//", $env{BSTINPUTS});

    my ($rc, $out, $err) = run_cmd(
        [ $latexmk, $engine_flag, '-interaction=nonstopmode', 'picture.tex' ],
        cwd     => $copy_dir,
        env     => \%env,
        timeout => 120,
    );
    my $pic_pdf = join_path($copy_dir, 'picture.pdf');
    if (!-f fs_path($pic_pdf)) {
        my $tail = substr(($err || $out || "latexmk exited $rc"), -1500);
        die "table LaTeX compilation failed ($engine, exit $rc): $tail\n";
    }

    make_path(dirname(fs_path($out_pdf))) unless -d dirname(fs_path($out_pdf));
    copy(fs_path($pic_pdf), fs_path($out_pdf)) or die "cannot copy $pic_pdf to $out_pdf: $!\n";

    my $png_note = '';
    if (!$no_png) {
        my $png_path = $out_pdf;
        $png_path =~ s/\.pdf\z//i;
        $png_path .= '.png';
        my $dpi = int(72.0 * $scale + 0.5);
        my ($ok_png, $detail) = pdf_to_png_page($out_pdf, $png_path, $dpi, 1);
        $png_note = $ok_png ? " | png: $detail (${dpi} DPI)" : " | DEGRADED: $detail";
    }

    my $info = query_pdfinfo_summary($out_pdf);
    my $dim_s = '';
    if (defined $info && defined $info->{width} && defined $info->{height}) {
        $dim_s = sprintf(' (%.1f x %.1f pt, %s page(s))', $info->{width}, $info->{height}, $info->{pages} // '?');
    }
    print "table: $out_pdf$dim_s$png_note\n";
    return 0;
}

# ==============================================================================
# Subcommand 3: onpage
# ==============================================================================
sub norm_letters {
    my ($s) = @_;
    $s //= '';
    $s =~ s/[\s\-–—]+//g;
    return lc($s);
}

sub find_newlabel_in_aux {
    my ($aux_dir, $main_base, $label) = @_;
    my @queue = (join_path($aux_dir, "$main_base.aux"));
    my %visited;
    while (@queue) {
        my $af = shift @queue;
        next if $visited{$af}++ || !-f fs_path($af);
        my $txt = eval { safe_read_text($af) };
        next if $@ || !defined($txt);
        if ($txt =~ /\\newlabel\{\Q$label\E\}\{\{((?:[^{}]|\{[^{}]*\})*)\}\{(\d+)\}/) {
            return ($1, int($2));
        }
        while ($txt =~ /\\\@input\{([^}]+)\}/g) {
            push @queue, join_path($aux_dir, $1);
        }
    }
    return (undef, undef);
}

sub replace_float_asset_in_tex {
    my ($tex_text, $label, $is_table, $asset_rel_or_body, $width, $caption_override) = @_;
    my $lbl_tok = "\\label{$label}";
    my $lbl_idx = index($tex_text, $lbl_tok);
    return undef if $lbl_idx < 0;

    my $kind = $is_table ? 'table' : 'figure';
    my $before = substr($tex_text, 0, $lbl_idx);
    my $after  = substr($tex_text, $lbl_idx);

    # Locate enclosing \begin{figure|table[*]} ... \end{figure|table[*]}
    my ($env_start, $env_name);
    while ($before =~ /\\begin\{(${kind}\*?)\}/g) {
        $env_start = $-[0];
        $env_name  = $1;
    }

    if (!defined $env_start) {
        # Fallback: standalone file without outer float; replace directly
        if ($is_table) {
            return $asset_rel_or_body;
        }
        my $inc_opts = defined($width) ? "[width=${width}pt]" : '[width=\linewidth]';
        my $out = $tex_text;
        $out =~ s/\\includegraphics\*?(?:\[[^\]]*\])?\{[^}]*\}/\\includegraphics${inc_opts}{$asset_rel_or_body}/;
        return $out;
    }

    my $after_end_pos;
    if ($after =~ /\\end\{\Q$env_name\E\}/) {
        $after_end_pos = $+[0];
    } else {
        die "unclosed \\begin{$env_name} around $lbl_tok\n";
    }

    my $float_block = substr($tex_text, $env_start, ($lbl_idx - $env_start) + $after_end_pos);
    my $prefix      = substr($tex_text, 0, $env_start);
    my $suffix      = substr($tex_text, $lbl_idx + $after_end_pos);

    if (defined $caption_override) {
        if ($float_block =~ /\\caption/) {
            # Replace first \caption[...]{...} with override, preserving \label{$label} even if nested inside \caption
            $float_block = strip_macro_with_args($float_block, 'caption', 1);
            if ($float_block =~ /\\label\{\Q$label\E\}/) {
                $float_block =~ s/\\label\{\Q$label\E\}/\\caption{$caption_override}\n\\label{$label}/;
            } else {
                $float_block =~ s/(\\end\{\Q$env_name\E\})/\\caption{$caption_override}\n\\label{$label}\n$1/;
            }
        }
    }

    if ($is_table) {
        my $raw_tab = $asset_rel_or_body;
        if ($raw_tab =~ /\\begin\s*\{table\*?\}/ && $raw_tab =~ /\\label\{\Q$label\E\}/) {
            return $prefix . $raw_tab . $suffix;
        }
        my $tab_body = unwrap_table_float($raw_tab);
        my $wrapped = defined($width)
            ? "\\begin{minipage}{${width}pt}\\centering\n$tab_body\n\\end{minipage}"
            : $tab_body;
        if ($float_block =~ /\\begin\{(?:tabularx?|NiceTabular\*?|NiceTabularX|longtable)\}.*?\\end\{(?:tabularx?|NiceTabular\*?|NiceTabularX|longtable)\}/s) {
            $float_block =~ s/\\begin\{(?:tabularx?|NiceTabular\*?|NiceTabularX|longtable)\}.*?\\end\{(?:tabularx?|NiceTabular\*?|NiceTabularX|longtable)\}/$wrapped/s;
        } else {
            $float_block =~ s/(\\end\{\Q$env_name\E\})/$wrapped\n$1/;
        }
        return $prefix . $float_block . $suffix;
    }

    # Figure graphic replacement
    my $inc_opts = defined($width) ? "[width=${width}pt]" : undef;
    if ($float_block =~ /\\includegraphics\*?(\[[^\]]*\])?\{[^}]*\}/) {
        my $opts_use = defined($inc_opts) ? $inc_opts : ($1 // '[width=\linewidth]');
        $float_block =~ s/\\includegraphics\*?(?:\[[^\]]*\])?\{[^}]*\}/\\includegraphics${opts_use}{$asset_rel_or_body}/;
    } else {
        my $opts_use = defined($inc_opts) ? $inc_opts : '[width=\linewidth]';
        $float_block =~ s/(\\begin\{\Q$env_name\E\}(?:\[[^\]]*\])?)/$1\n\\centering\n\\includegraphics${opts_use}{$asset_rel_or_body}/;
    }
    return $prefix . $float_block . $suffix;
}

sub cmd_onpage {
    my (@argv) = @_;
    my ($label, $main_arg, $chapter_arg, $width, $end_text, $dpi, $caption_arg, $engine_arg, $help)
        = (undef, $CFG{default_main}, undef, undef, undef, $CFG{default_dpi}, undef, undef, 0);
    my $ok = GetOptionsFromArray(
        \@argv,
        'h|help'    => \$help,
        'label=s'   => \$label,
        'main=s'    => \$main_arg,
        'chapter=s' => \$chapter_arg,
        'width=f'   => \$width,
        'end=s'     => \$end_text,
        'dpi=i'     => \$dpi,
        'caption=s' => \$caption_arg,
        'engine=s'  => \$engine_arg,
    );
    if (!$ok || $help) {
        my $fh = $help ? \*STDOUT : \*STDERR;
        print {$fh} "usage: $CFG{prog_name} onpage <asset> <out.png> --label <lbl> [--main manus/main.tex] [--chapter FILE] [--width PT] [--end TEXT] [--dpi 144] [--caption FILE]\n";
        return $help ? 0 : 1;
    }
    die "onpage requires <asset> <out.png>\n" if @argv != 2;
    die "onpage requires --label <lbl>\n" unless defined($label) && trim($label) ne '';
    $label = trim($label);
    $label =~ s/\A\\label\{(.*)\}\z/$1/;

    my $asset_abs = ensure_regular_file($argv[0]);
    my $out_png   = abs_path_maybe($argv[1]);
    my $main_abs  = ensure_regular_file($main_arg);
    my $root      = find_repo_root($main_abs);

    my $latexmk = find_in_path('latexmk');
    die "latexmk not found on PATH; install TeX Live or MacTeX.\n" unless defined $latexmk;
    my ($engine, $engine_flag) = resolve_latex_engine($root, $engine_arg, $main_abs);

    my $caption_override;
    if (defined $caption_arg && $caption_arg ne '') {
        $caption_override = trim(safe_read_text(ensure_regular_file($caption_arg)));
    }

    my $tmp      = dec_utf8(tempdir('stage-onpage-XXXXXX', TMPDIR => 1, CLEANUP => 1));
    my $copy_dir = join_path($tmp, 'manus');
    copy_tree_filtered(dirname($main_abs), $copy_dir);

    my $is_table = ($asset_abs =~ /\.tex\z/i) ? 1 : 0;
    my $replacement;
    if ($is_table) {
        $replacement = safe_read_text($asset_abs);
    } else {
        my ($ext) = ($asset_abs =~ /(\.[^.\/]+)\z/);
        $ext //= '.pdf';
        my $slot_rel = "_onpage_asset$ext";
        copy(fs_path($asset_abs), fs_path(join_path($copy_dir, $slot_rel)))
            or die "cannot copy $asset_abs into temp manuscript: $!\n";
        $replacement = $slot_rel;
    }

    # Find and patch the .tex file containing \label{$label} in temp copy
    my @tex_files;
    find(
        {
            wanted => sub {
                return unless -f $_;
                my $p = dec_utf8($File::Find::name);
                push @tex_files, $p if $p =~ /\.tex\z/i;
            },
            no_chdir => 1,
        },
        fs_path($copy_dir)
    );
    my $patched = 0;
    for my $tf (sort @tex_files) {
        my $txt = safe_read_text($tf);
        next if index($txt, "\\label{$label}") < 0;
        my $updated = replace_float_asset_in_tex($txt, $label, $is_table, $replacement, $width, $caption_override);
        if (defined $updated) {
            write_text($tf, $updated);
            $patched = 1;
            last;
        }
    }
    die "label '\\label{$label}' not found in manuscript copy under " . dirname($main_abs) . "\n"
        unless $patched;

    my $main_name = basename($main_abs);
    (my $main_base = $main_name) =~ s/\.tex\z//i;
    my $copy_main = join_path($copy_dir, $main_name);

    # Optional --chapter trimming (fast single-chapter preview)
    if (defined $chapter_arg && $chapter_arg ne '') {
        my $chap_stem = basename($chapter_arg);
        $chap_stem =~ s/\.tex\z//i;
        my $mtxt = safe_read_text($copy_main);
        my @new_lines;
        for my $line (split_lines($mtxt)) {
            if ($line =~ /\A\s*\\(?:input|include)\{(?:chaps|secs)\/([^}]+)\}/) {
                my $tgt = $1;
                $tgt =~ s/\.tex\z//i;
                if ($tgt ne $chap_stem) {
                    push @new_lines, "% [onpage --chapter skipped] $line";
                    next;
                }
            }
            push @new_lines, $line;
        }
        write_text($copy_main, join("\n", @new_lines) . "\n");
    }

    my %env = %ENV;
    $env{TEXINPUTS} = prepend_kpath(".:$copy_dir/stys//", $env{TEXINPUTS});
    $env{BSTINPUTS} = prepend_kpath(".:$copy_dir/stys//", $env{BSTINPUTS});

    my ($rc, $out, $err) = run_cmd(
        [ $latexmk, $engine_flag, '-interaction=nonstopmode', $main_name ],
        cwd     => $copy_dir,
        env     => \%env,
        timeout => 180,
    );

    my $pdf_file = join_path($copy_dir, "$main_base.pdf");
    my $log_file = join_path($copy_dir, "$main_base.log");
    if (!-f fs_path($pdf_file)) {
        my $tail = substr(($err || $out || "latexmk exited $rc"), -800);
        die "onpage build produced no PDF (exit $rc): $tail\n";
    }

    my $undef_count = 0;
    if (-f fs_path($log_file)) {
        my $ltxt = safe_read_text($log_file);
        my @u = ($ltxt =~ /(?:Reference|Citation)\s+`[^']*'\s+.*undefined/g);
        $undef_count = scalar @u;
    }

    my ($float_num, $page_num) = find_newlabel_in_aux($copy_dir, $main_base, $label);
    die "could not locate \\newlabel{$label} in $main_base.aux\n" unless defined $page_num;

    my $info = query_pdfinfo_summary($pdf_file);
    my $total_pages = defined($info) && defined($info->{pages}) ? $info->{pages} : '?';

    my $kind_label = $is_table ? 'table' : 'figure';
    printf "exit %d, %s pages, %d undefined, %s %s on page %d\n",
        $rc, $total_pages, $undef_count, $kind_label, ($float_num // '?'), $page_num;

    if (defined $end_text && trim($end_text) ne '') {
        my $pdftotext = find_in_path('pdftotext');
        if (!defined $pdftotext) {
            print "body_end_page: degraded (pdftotext absent)\n";
        } else {
            my ($trc, $tout) = run_cmd([ $pdftotext, $pdf_file, '-' ], timeout => 30);
            my $needle = norm_letters($end_text);
            my $found_pg = '?';
            if ($trc == 0 && defined $tout) {
                my @pg_texts = split /\f/, $tout;
                for my $i (0 .. $#pg_texts) {
                    if (index(norm_letters($pg_texts[$i]), $needle) >= 0) {
                        $found_pg = $i + 1;
                        last;
                    }
                }
            }
            print "body_end_page: $found_pg\n";
        }
    }

    my ($ok_png, $detail) = pdf_to_png_page($pdf_file, $out_png, $dpi, $page_num);
    if (!$ok_png) {
        die "onpage cannot render PNG: $detail\n";
    }
    print "$detail\n";
    return 0;
}

# ==============================================================================
# Subcommand 4: grid and pages
# ==============================================================================
sub build_grid_html {
    my ($items, $per_row, $cell_w) = @_;
    my $gap  = 32;
    my $head = 44;

    my @cells;
    for my $it (@$items) {
        my ($label, $img_path) = @$it;
        my ($iw, $ih) = read_image_dimensions($img_path);
        my $cell_h = (defined($iw) && defined($ih) && $iw > 0)
            ? int($ih * ($cell_w / $iw) + 0.5)
            : int($cell_w * 0.75 + 0.5);
        push @cells, {
            label => $label,
            uri   => path_to_file_uri($img_path),
            w     => $cell_w,
            h     => $cell_h,
        };
    }

    my $cols = (@cells < $per_row) ? scalar(@cells) : $per_row;
    my $canvas_w = $cols * ($cell_w + $gap) + $gap;

    my @rows;
    for (my $i = 0; $i < @cells; $i += $per_row) {
        my $end = ($i + $per_row - 1 < $#cells) ? ($i + $per_row - 1) : $#cells;
        push @rows, [ @cells[$i .. $end] ];
    }

    my $canvas_h = $gap;
    my @row_html;
    for my $row (@rows) {
        my $max_h = 0;
        for my $c (@$row) {
            $max_h = $c->{h} if $c->{h} > $max_h;
        }
        $canvas_h += $head + $max_h + $gap;
        my @cell_divs;
        for my $c (@$row) {
            my $lbl = html_escape($c->{label});
            my $uri = html_escape($c->{uri});
            push @cell_divs,
                qq{<div class="cell" style="width:${cell_w}pt;">}
              . qq{<div class="lbl">$lbl</div>}
              . qq{<div class="frame"><img src="$uri" style="width:${cell_w}pt;height:$c->{h}pt;"/></div>}
              . qq{</div>};
        }
        push @row_html, '<div class="row">' . join('', @cell_divs) . '</div>';
    }

    my $html = <<"END_HTML";
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8"/>
<style>
\@page { size: ${canvas_w}pt ${canvas_h}pt; margin: 0; }
* { box-sizing: border-box; margin: 0; padding: 0; }
body { background: #ffffff; color: #14181e; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif; padding: ${gap}pt; width: ${canvas_w}pt; }
.row { display: flex; gap: ${gap}pt; margin-bottom: ${gap}pt; align-items: flex-start; }
.cell { display: flex; flex-direction: column; }
.lbl { height: ${head}pt; line-height: ${head}pt; font-size: 24pt; font-weight: 700; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.frame { border: 1pt solid #d8dee6; background: #ffffff; line-height: 0; }
img { display: block; }
</style>
</head>
<body>
@{[ join("\n", @row_html) ]}
</body>
</html>
END_HTML
    return ($html, $canvas_w, $canvas_h);
}

sub render_grid_items {
    my ($root, $out_png, $items, $per_row, $cell_w) = @_;
    die "grid requires at least one LABEL=IMG item\n" unless @$items;
    my $out_abs = abs_path_maybe($out_png);
    make_path(dirname(fs_path($out_abs))) unless -d dirname(fs_path($out_abs));

    my $chrome_bin  = eval { resolve_chrome($root) };
    my $chrome_err  = $@;
    my $pdftoppm    = find_in_path('pdftoppm');
    my $montage_bin = find_in_path('montage');

    if (defined $chrome_bin && defined $pdftoppm) {
        my $tmp = dec_utf8(tempdir('stage-grid-XXXXXX', TMPDIR => 1, CLEANUP => 1));
        my ($html, $cw, $ch) = build_grid_html($items, $per_row, $cell_w);
        my $html_path = join_path($tmp, 'grid.html');
        my $pdf_path  = join_path($tmp, 'grid.pdf');
        write_text($html_path, $html);
        run_chrome_print_pdf($chrome_bin, $html_path, $pdf_path);
        my ($ok_png, $detail) = pdf_to_png_page($pdf_path, $out_abs, 72, 1);
        die "grid rasterization failed: $detail\n" unless $ok_png;
        printf "grid: %d item(s) -> %s (%d x %d px)\n", scalar(@$items), $detail, $cw, $ch;
        return 0;
    }

    if (defined $montage_bin) {
        my @cmd = ($montage_bin, '-background', 'white', '-fill', '#14181e', '-pointsize', '24');
        for my $it (@$items) {
            push @cmd, '-label', $it->[0], $it->[1];
        }
        push @cmd, '-tile', "${per_row}x", '-geometry', "${cell_w}x+20+20", $out_abs;
        my ($rc, $out, $err) = run_cmd(\@cmd, timeout => 120);
        if ($rc != 0 || !-f fs_path($out_abs)) {
            die "montage fallback failed (exit $rc): " . trim($err || $out) . "\n";
        }
        printf "grid (montage): %d item(s) -> %s\n", scalar(@$items), $out_abs;
        return 0;
    }

    if ($chrome_err) {
        $chrome_err =~ s/\s+\z//;
        die "$chrome_err (and ImageMagick 'montage' fallback is not installed)\n";
    }
    die "grid requires headless Chrome + pdftoppm, or ImageMagick 'montage' on PATH.\n";
}

sub cmd_grid {
    my (@argv) = @_;
    my ($per_row, $width, $help) = ($CFG{default_per_row}, $CFG{default_grid_w}, 0);
    my $ok = GetOptionsFromArray(
        \@argv,
        'h|help'    => \$help,
        'per-row=i' => \$per_row,
        'width=i'   => \$width,
    );
    if (!$ok || $help) {
        my $fh = $help ? \*STDOUT : \*STDERR;
        print {$fh} "usage: $CFG{prog_name} grid <out.png> LABEL=IMG ... [--per-row 2] [--width 1500]\n";
        return $help ? 0 : 1;
    }
    die "grid requires <out.png> and at least one LABEL=IMG\n" if @argv < 2;
    die "--per-row must be >= 1\n" if $per_row < 1;
    die "--width must be >= 50\n"  if $width < 50;

    my $out_png = shift @argv;
    my @items;
    for my $spec (@argv) {
        my ($lbl, $img);
        if (index($spec, '=') >= 0) {
            ($lbl, $img) = split /=/, $spec, 2;
        } else {
            $img = $spec;
            $lbl = basename($img);
            $lbl =~ s/\.[^.]+\z//;
        }
        my $img_abs = ensure_regular_file($img);
        push @items, [ $lbl, $img_abs ];
    }
    my $root = find_repo_root(getcwd());
    return render_grid_items($root, $out_png, \@items, $per_row, $width);
}

sub parse_page_range_spec {
    my ($spec) = @_;
    my @out;
    for my $part (split /,/, ($spec // '')) {
        my $p = trim($part);
        next if $p eq '';
        if ($p =~ /\A(\d+)-(\d+)\z/) {
            my ($a, $b) = (int($1), int($2));
            die "invalid page range '$p'\n" if $a < 1 || $b < $a;
            push @out, ($a .. $b);
        } elsif ($p =~ /\A(\d+)\z/) {
            my $n = int($1);
            die "invalid page number '$p'\n" if $n < 1;
            push @out, $n;
        } else {
            die "invalid page specification '$p'\n";
        }
    }
    return @out;
}

sub cmd_pages {
    my (@raw_argv) = @_;
    # Pre-collect space-separated integers after --pages (e.g. --pages 1 2 3)
    my (@argv, @pages_specs);
    my $i = 0;
    while ($i < @raw_argv) {
        my $a = $raw_argv[$i];
        if ($a eq '--pages') {
            $i++;
            my $got = 0;
            while ($i < @raw_argv && $raw_argv[$i] =~ /\A\d+(?:,\d+)*\z/) {
                push @pages_specs, $raw_argv[$i++];
                $got = 1;
            }
            die "--pages requires at least one page number\n" unless $got;
        } elsif ($a =~ /\A--pages=(.+)\z/) {
            push @pages_specs, $1;
            $i++;
        } else {
            push @argv, $a;
            $i++;
        }
    }

    my ($range_spec, $per_row, $dpi, $help) = (undef, $CFG{default_pages_r}, $CFG{default_pages_d}, 0);
    my $ok = GetOptionsFromArray(
        \@argv,
        'h|help'    => \$help,
        'range=s'   => \$range_spec,
        'per-row=i' => \$per_row,
        'dpi=i'     => \$dpi,
    );
    if (!$ok || $help) {
        my $fh = $help ? \*STDOUT : \*STDERR;
        print {$fh} "usage: $CFG{prog_name} pages <doc.pdf> <out.png> [--pages 1 2 ...] [--range 1-8] [--per-row 4] [--dpi 110]\n";
        return $help ? 0 : 1;
    }
    die "pages requires <doc.pdf> <out.png>\n" if @argv != 2;
    die "--per-row must be >= 1\n" if $per_row < 1;
    die "--dpi must be >= 36\n"    if $dpi < 36;

    my $doc_abs = ensure_regular_file($argv[0]);
    my $out_png = abs_path_maybe($argv[1]);
    my $root    = find_repo_root($doc_abs);

    my $pdftoppm = find_in_path('pdftoppm');
    die "pdftoppm not found on PATH; install Poppler.\n" unless defined $pdftoppm;

    my @selected;
    for my $ps (@pages_specs) {
        push @selected, parse_page_range_spec($ps);
    }
    if (defined $range_spec && $range_spec ne '') {
        push @selected, parse_page_range_spec($range_spec);
    }

    my $tmp = dec_utf8(tempdir('stage-pages-XXXXXX', TMPDIR => 1, CLEANUP => 1));
    my @items;

    if (!@selected) {
        my $info = query_pdfinfo_summary($doc_abs);
        if (defined $info && defined $info->{pages} && $info->{pages} > 0) {
            @selected = (1 .. $info->{pages});
        }
    }

    if (@selected) {
        my %seen;
        @selected = grep { !$seen{$_}++ } @selected;
        for my $p (@selected) {
            my $img = join_path($tmp, sprintf('page_%04d.png', $p));
            my ($ok_p, $detail) = pdf_to_png_page($doc_abs, $img, $dpi, $p);
            die "failed rendering page $p: $detail\n" unless $ok_p;
            push @items, [ "page $p", $detail ];
        }
    } else {
        my $prefix = join_path($tmp, 'page');
        my ($rc, $out, $err) = run_cmd([ $pdftoppm, '-png', '-r', "$dpi", $doc_abs, $prefix ], timeout => 120);
        die "pdftoppm failed (exit $rc): " . trim($err || $out) . "\n" if $rc != 0;
        opendir(my $dh, fs_path($tmp)) or die "opendir $tmp: $!\n";
        my @pngs = sort grep { /\Apage-\d+\.png\z/ } map { dec_utf8($_) } readdir($dh);
        closedir($dh);
        die "pdftoppm produced no page PNGs for $doc_abs\n" unless @pngs;
        for my $f (@pngs) {
            my ($num) = ($f =~ /\Apage-0*(\d+)\.png\z/);
            push @items, [ "page " . ($num // '?'), join_path($tmp, $f) ];
        }
    }

    my ($first_w) = read_image_dimensions($items[0][1]);
    my $cell_w = (defined($first_w) && $first_w >= 100) ? $first_w : 600;
    return render_grid_items($root, $out_png, \@items, $per_row, $cell_w);
}

# ==============================================================================
# Subcommand 5: measure
# ==============================================================================
sub find_template_probe_tex {
    my ($tpl_dir) = @_;
    my (@tex_files, @cls_files);
    find(
        {
            wanted => sub {
                return unless -f $_;
                my $p = dec_utf8($File::Find::name);
                push @tex_files, $p if $p =~ /\.tex\z/i;
                push @cls_files, $p if $p =~ /\.cls\z/i;
            },
            no_chdir => 1,
        },
        fs_path($tpl_dir)
    );
    my @ranked;
    for my $tf (sort @tex_files) {
        my $txt = eval { safe_read_text($tf) };
        next if $@ || !defined($txt);
        my $has_doc = 0;
        my $has_cls = 0;
        for my $raw (split_lines($txt)) {
            my $code = strip_tex_comment($raw);
            $has_cls = 1 if $code =~ /\\documentclass\b/;
            $has_doc = 1 if $code =~ /\\begin\s*\{document\}/;
        }
        next unless $has_cls && $has_doc;
        my $base = lc(basename($tf));
        my $prio = ($base eq 'main.tex') ? 1
                 : ($base =~ /template|example|sample|paper/) ? 2
                 : 3;
        push @ranked, [ $prio, $tf ];
    }
    if (@ranked) {
        @ranked = sort { $a->[0] <=> $b->[0] || $a->[1] cmp $b->[1] } @ranked;
        return ('tex', $ranked[0][1]);
    }
    if (@cls_files) {
        my @sorted_cls = sort @cls_files;
        return ('cls', $sorted_cls[0]);
    }
    die "no .tex or .cls template file found under $tpl_dir\n";
}

sub cmd_measure {
    my (@argv) = @_;
    my ($main_arg, $template_arg, $engine_arg, $help) = ($CFG{default_main}, undef, undef, 0);
    my $ok = GetOptionsFromArray(
        \@argv,
        'h|help'     => \$help,
        'main=s'     => \$main_arg,
        'template=s' => \$template_arg,
        'engine=s'   => \$engine_arg,
    );
    if (!$ok || $help) {
        my $fh = $help ? \*STDOUT : \*STDERR;
        print {$fh} "usage: $CFG{prog_name} measure [--main manus/main.tex] [--template cycls/<cycle>/template] [--engine ENGINE]\n";
        return $help ? 0 : 1;
    }
    die "measure takes no positional arguments\n" if @argv;

    my $root = find_repo_root(getcwd());
    my $tmp  = dec_utf8(tempdir('stage-measure-XXXXXX', TMPDIR => 1, CLEANUP => 1));
    my $probe_dir = join_path($tmp, 'probe');

    my ($preamble, $source_label, $engine_hint_tex, $kpath_extra);
    if (defined $template_arg && $template_arg ne '') {
        my $tpl_abs = abs_path_maybe($template_arg);
        die "--template directory not found: $template_arg\n" unless -d fs_path($tpl_abs);
        copy_tree_filtered($tpl_abs, $probe_dir);
        my ($kind, $picked) = find_template_probe_tex($probe_dir);
        if ($kind eq 'tex') {
            $preamble = extract_uncommented_preamble(safe_read_text($picked));
            $engine_hint_tex = $picked;
        } else {
            my $cls_name = basename($picked);
            $cls_name =~ s/\.cls\z//i;
            $preamble = "\\documentclass{$cls_name}\n";
        }
        $source_label = $template_arg;
        $kpath_extra  = ".:$probe_dir//";
    } else {
        my $main_abs = ensure_regular_file($main_arg);
        copy_tree_filtered(dirname($main_abs), $probe_dir);
        $preamble = extract_uncommented_preamble(safe_read_text($main_abs));
        $engine_hint_tex = $main_abs;
        $source_label = $main_arg;
        $kpath_extra  = ".:$probe_dir/stys//";
    }

    my ($engine, $engine_flag) = resolve_latex_engine($root, $engine_arg, $engine_hint_tex);
    my $latexmk = find_in_path('latexmk');
    my $tex_bin = find_in_path($engine);
    die "neither latexmk nor $engine found on PATH; install TeX Live or MacTeX.\n"
        unless defined($latexmk) || defined($tex_bin);

    my $marker = $CFG{measure_marker};
    my $probe_tex = join_path($probe_dir, '_stage_measure.tex');
    write_text($probe_tex, $preamble . <<"END_PROBE");
\\begin{document}
\\makeatletter
\\typeout{$marker: textwidth=\\the\\textwidth\\space columnwidth=\\the\\columnwidth\\space twocolumn=\\if\@twocolumn 1\\else 0\\fi}
\\makeatother
\\mbox{}
\\end{document}
END_PROBE

    my %env = %ENV;
    $env{TEXINPUTS} = prepend_kpath($kpath_extra, $env{TEXINPUTS});
    $env{BSTINPUTS} = prepend_kpath($kpath_extra, $env{BSTINPUTS});

    my @cmd = defined($latexmk)
        ? ($latexmk, $engine_flag, '-interaction=nonstopmode', '_stage_measure.tex')
        : ($tex_bin, '-interaction=nonstopmode', '_stage_measure.tex');

    my ($rc, $out, $err) = run_cmd(\@cmd, cwd => $probe_dir, env => \%env, timeout => 120);

    my $combined = ($out // '') . "\n" . ($err // '');
    my $log_path = join_path($probe_dir, '_stage_measure.log');
    if (-f fs_path($log_path)) {
        $combined .= "\n" . safe_read_text($log_path);
    }

    my ($tw, $cw, $tc);
    if ($combined =~ /\Q$marker\E:\s*textwidth=([0-9.]+)pt\s+columnwidth=([0-9.]+)pt(?:\s+twocolumn=([01]))?/) {
        ($tw, $cw, $tc) = ($1 + 0.0, $2 + 0.0, $3);
    } else {
        my $tail = substr(trim($err || $out || "exit $rc"), -800);
        die "measure probe did not emit $marker (exit $rc): $tail\n";
    }

    my $cols = (($tw > 0 && $cw < 0.75 * $tw) || (defined($tc) && $tc eq '1')) ? 2 : 1;
    printf "source: %s\n", $source_label;
    printf "textwidth_pt: %.2f\n", $tw;
    printf "columnwidth_pt: %.2f\n", $cw;
    printf "columns: %d\n", $cols;
    return 0;
}

# ==============================================================================
# Subcommand 6: pptx & pptx-pdf (thin forwarders to sibling fig_pptx.pl)
# ==============================================================================
sub forward_to_fig_pptx {
    my ($target_subcmd, @argv) = @_;
    my $self_rp = realpath(fs_path($0));
    die "cannot resolve path to $CFG{prog_name}\n" unless defined $self_rp;
    my $fig_pptx_path = join_path(dirname(dec_utf8($self_rp)), $CFG{fig_pptx_script});
    ensure_regular_file($fig_pptx_path);
    my @cmd = ($^X, fs_path($fig_pptx_path), $target_subcmd, map { fs_path($_) } @argv);
    my $status = system(@cmd);
    if ($status == -1) {
        die "failed to execute $fig_pptx_path: $!\n";
    }
    if ($status & 127) {
        return 128 + ($status & 127);
    }
    return $status >> 8;
}

sub cmd_pptx {
    my (@argv) = @_;
    return forward_to_fig_pptx('export', @argv);
}

sub cmd_pptx_pdf {
    my (@argv) = @_;
    return forward_to_fig_pptx('to-pdf', @argv);
}

# ==============================================================================
# CLI dispatcher
# ==============================================================================
sub print_main_usage {
    my ($fh) = @_;
    print {$fh} <<"END_USAGE";
usage: $CFG{prog_name} <subcommand> [options]

Subcommands:
  html     <src.html> [out.pdf] [--fonts DIR ...] [--scale 3] [--no-png] [--render-yml PATH]
  table    <src.tex> <out.pdf> --width <pt> [--main manus/main.tex] [--scale 3]
  onpage   <asset> <out.png> --label <lbl> [--main manus/main.tex] [--width <pt>] [--end <text>] [--dpi 144]
  grid     <out.png> LABEL=IMG ... [--per-row 2] [--width 1500]
  pages    <doc.pdf> <out.png> [--pages 1 2 ...] [--range 1-8] [--per-row 4] [--dpi 110]
  measure  [--main manus/main.tex] [--template cycls/<cycle>/template]
  pptx     <src.html|src.svg> <out.pptx> [--slide-size paper|16x9] [--render-yml PATH] [...]
  pptx-pdf <src.pptx> [out.pdf] [--soffice PATH] [--external-pdf PATH] [--render-yml PATH] [...]
END_USAGE
}

sub main {
    my @argv = map { dec_utf8($_) } @_;
    if (!@argv || $argv[0] eq '-h' || $argv[0] eq '--help') {
        print_main_usage(@argv ? \*STDOUT : \*STDERR);
        return @argv ? 0 : 1;
    }

    my $subcmd = shift @argv;
    my %dispatch = (
        html       => \&cmd_html,
        table      => \&cmd_table,
        onpage     => \&cmd_onpage,
        grid       => \&cmd_grid,
        pages      => \&cmd_pages,
        measure    => \&cmd_measure,
        pptx       => \&cmd_pptx,
        'pptx-pdf' => \&cmd_pptx_pdf,
    );
    if (!exists $dispatch{$subcmd}) {
        print STDERR "$CFG{prog_name}: error: unknown subcommand '$subcmd'\n";
        print_main_usage(\*STDERR);
        return 1;
    }

    my $rc;
    my $ok = eval {
        $rc = $dispatch{$subcmd}->(@argv);
        1;
    };
    if (!$ok) {
        my $err = $@ || 'unknown error';
        $err =~ s/\s+\z//;
        print STDERR "$CFG{prog_name} $subcmd: error: $err\n";
        return 1;
    }
    return $rc;
}

exit(main(@ARGV));
