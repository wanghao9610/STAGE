#!/usr/bin/env perl
# Zero-Python, cross-harness editable PPTX exporter, PDF converter, and
# provenance migrator for STAGE (stage-figs-designer).
#
# Core Perl 5 + standard CLI tools (Chrome/Chromium, Poppler, optional soffice).
# Zero Python, zero jq, zero CPAN, zero Node.
#
# Subcommands:
#   export <src.html|src.svg> <out.pptx> [--fonts DIR ...]
#          [--slide-size paper|16x9] [--scale 3] [--flat] [--strict-vector]
#          [--source-for-hash PATH] [--sources-md PATH] [--render-yml PATH]
#          [--anon] [--json-dump PATH] [--from-scene-json PATH]
#   to-pdf <src.pptx> [out.pdf] [--soffice PATH] [--external-pdf PATH]
#          [--scale 3] [--no-png] [--render-yml PATH] [--width PT]
#          [--superseded-source PATH]
#   extract-sources <src.html|src.py|src.tex> <out.sources.md>
#                   [--existing PATH] [--merge]
#
# Exit codes: 0 = ok, 1 = error, 2 = degraded (e.g. soffice missing in to-pdf).

use strict;
use warnings;
use utf8;

use Cwd qw(getcwd realpath);
use Digest::SHA ();
use Encode qw(decode encode FB_DEFAULT);
use Fcntl qw(S_ISREG O_RDONLY O_NONBLOCK);
use File::Basename qw(dirname basename);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec ();
use File::Temp qw(tempdir);
use Getopt::Long qw(GetOptionsFromArray :config no_ignore_case permute);
use IO::Compress::Zip qw(ZIP_CM_DEFLATE ZIP_CM_STORE $ZipError);
use IPC::Open3 qw(open3);
use JSON::PP ();
use MIME::Base64 qw(decode_base64);
use POSIX qw(strftime floor ceil acos tan);
use Symbol qw(gensym);
use Time::HiRes qw(time sleep);

binmode(STDOUT, ':encoding(UTF-8)');
binmode(STDERR, ':encoding(UTF-8)');

# ==============================================================================
# Repo-specific configuration constants (STAGE defaults; isolate for STORY reuse)
# ==============================================================================
my %CFG = (
    prog_name         => 'fig_pptx.pl',
    manus_dir         => 'manus',
    srcs_dir          => 'manus/figs/srcs',
    evidence_root     => 'mates',
    default_scale     => 3,
    emu_per_pt        => 12700,
    slide_min_emu     => 914400,     # 72 pt (1 in), ECMA-376 ST_SlideSizeCoordinate min
    slide_max_emu     => 51206400,   # 4032 pt (56 in), ECMA-376 ST_SlideSizeCoordinate max
    slide_16x9_w_emu  => 12192000,   # 960 pt (13.333 in)
    slide_16x9_h_emu  => 6858000,    # 540 pt (7.5 in)
    slide_16x9_margin => 0.05,       # 5% safe margin on each side
    pptx_renderer     => 'stage-ooxml-chrome',
);

my $EV_PREFIX     = "$CFG{evidence_root}/";
my $HTML_SRC_RE   = qr/<!--\s*src:\s*(.*?)-->/;
my $LINE_SRC_RE   = qr/(?:%|#)\s*src:\s*(.*)$/;
my $MATES_PATH_RE = qr/\Q$EV_PREFIX\E([^\s#>,;`'"()]+)/;
my $PI            = 3.14159265358979323846;

my @CLEANUP_FILES;
END {
    for my $f (@CLEANUP_FILES) {
        if (defined($f) && -e $f) {
            unlink $f;
        }
    }
}

# ==============================================================================
# Low-level path, I/O, URI, .env, YAML, and subprocess helpers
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
    return undef;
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

sub sha256_bytes {
    my ($bytes) = @_;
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

sub file_uri_to_path {
    my ($uri) = @_;
    return undef unless defined($uri) && $uri =~ m{\Afile://(.*)\z}i;
    my $rest = $1;
    $rest =~ s{\Alocalhost(?=/|\z)}{}i;
    $rest =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge;
    return dec_utf8($rest);
}

sub xml_escape {
    my ($s) = @_;
    $s //= '';
    # Strip illegal XML 1.0 control characters
    $s =~ s/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]//g;
    $s =~ s/&/&amp;/g;
    $s =~ s/</&lt;/g;
    $s =~ s/>/&gt;/g;
    $s =~ s/"/&quot;/g;
    $s =~ s/'/&apos;/g;
    return $s;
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

sub parse_flat_yml_ordered {
    my ($text) = @_;
    my (@order, %kv);
    return (\@order, \%kv) unless defined $text;
    for my $raw (split_lines($text)) {
        my $line = trim($raw);
        next if $line eq '' || substr($line, 0, 1) eq '#';
        if ($line =~ /\A([A-Za-z0-9_.-]+)\s*:\s*(.*)\z/) {
            my ($k, $v) = ($1, trim($2));
            if (length($v) >= 2) {
                my ($f, $l) = (substr($v, 0, 1), substr($v, -1));
                if (($f eq '"' && $l eq '"') || ($f eq "'" && $l eq "'")) {
                    $v = substr($v, 1, length($v) - 2);
                }
            }
            push @order, $k unless exists $kv{$k};
            $kv{$k} = $v;
        }
    }
    return (\@order, \%kv);
}

sub format_flat_yml_ordered {
    my ($order, $kv) = @_;
    my $out = '';
    for my $k (@$order) {
        next unless exists $kv->{$k} && defined $kv->{$k};
        $out .= "$k: $kv->{$k}\n";
    }
    return $out;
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
# Chrome / Poppler / LibreOffice (soffice) resolvers & runners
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

sub resolve_soffice {
    my ($root, $cli_soffice) = @_;
    my $explicit;
    if (defined $cli_soffice && $cli_soffice ne '') {
        $explicit = $cli_soffice;
    } elsif (defined $ENV{SOFFICE} && $ENV{SOFFICE} ne '') {
        $explicit = dec_utf8($ENV{SOFFICE});
    } else {
        my $from_env = read_env_value($root, 'SOFFICE', '');
        $explicit = $from_env if $from_env ne '';
    }
    if (defined $explicit) {
        my $found = find_in_path($explicit);
        return $found if defined $found;
        die "SOFFICE points to missing or non-executable binary: $explicit\n";
    }

    for my $name ('soffice', 'libreoffice') {
        my $found = find_in_path($name);
        return $found if defined $found;
    }

    my @abs_cands = (
        '/Applications/LibreOffice.app/Contents/MacOS/soffice',
        '/usr/bin/soffice',
        '/usr/bin/libreoffice',
        '/usr/local/bin/soffice',
    );
    for my $cand (@abs_cands) {
        return $cand if -f fs_path($cand) && -x fs_path($cand);
    }

    return undef;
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

sub run_chrome_dump_dom {
    my ($chrome_bin, $html_path, $win_w, $win_h) = @_;
    die "No Chrome or Chromium found. Install one, or set CHROME in environment or .env.\n"
        unless defined $chrome_bin;

    my $uri = path_to_file_uri($html_path);
    my @sandbox = ($> == 0) ? ('--no-sandbox') : ();
    my @size_arg = (defined($win_w) && defined($win_h) && $win_w > 0 && $win_h > 0)
        ? ("--window-size=${win_w},${win_h}")
        : ();

    my $last_err = '';
    for my $attempt (0 .. 2) {
        my $profile = dec_utf8(tempdir('stage-pptx-chrome-XXXXXX', TMPDIR => 1, CLEANUP => 1));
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
            @size_arg,
            '--virtual-time-budget=8000',
            '--dump-dom',
            $uri,
        );
        my ($rc, $out, $err) = run_cmd(\@cmd, timeout => 90);
        if ($rc == 0 && defined($out) && $out =~ /stage-pptx-scene/) {
            return $out;
        }
        $last_err = trim($err || $out || "chrome exited with code $rc");
        sleep(1.0) if $attempt < 2;
    }
    die "Chrome --dump-dom failed after 3 attempts: $last_err\n";
}

sub run_chrome_screenshot_transparent {
    my ($chrome_bin, $html_path, $png_path, $win_w, $win_h, $scale) = @_;
    die "No Chrome or Chromium found for fallback rasterization. Install one, or set CHROME in environment or .env.\n"
        unless defined $chrome_bin;

    $win_w = 1 if !defined($win_w) || $win_w < 1;
    $win_h = 1 if !defined($win_h) || $win_h < 1;
    $scale = $CFG{default_scale} if !defined($scale) || $scale <= 0;

    my $png_abs = abs_path_maybe($png_path);
    make_path(dirname(fs_path($png_abs))) unless -d dirname(fs_path($png_abs));
    my $uri = path_to_file_uri($html_path);
    my @sandbox = ($> == 0) ? ('--no-sandbox') : ();

    my $last_err = '';
    for my $attempt (0 .. 1) {
        my $profile = dec_utf8(tempdir('stage-pptx-shot-XXXXXX', TMPDIR => 1, CLEANUP => 1));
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
            '--default-background-color=00000000',
            "--force-device-scale-factor=$scale",
            "--window-size=${win_w},${win_h}",
            "--screenshot=$png_abs",
            $uri,
        );
        my ($rc, $out, $err) = run_cmd(\@cmd, timeout => 60);
        if ($rc == 0 && -f fs_path($png_abs) && -s fs_path($png_abs)) {
            return $png_abs;
        }
        $last_err = trim($err || $out || "chrome exited with code $rc");
        sleep(0.8) if $attempt < 1;
    }
    die "Chrome transparent fallback screenshot failed: $last_err\n";
}

# ==============================================================================
# Provenance (src:) extraction & .sources.md helpers
# ==============================================================================
sub extract_src_anchors_from_text {
    my ($text) = @_;
    my (@anchors, %seen);
    return @anchors unless defined $text;
    for my $raw (split_lines($text)) {
        my $line = $raw;
        $line =~ s/\r\z//;
        my @payloads;
        while ($line =~ /$HTML_SRC_RE/g) {
            push @payloads, trim($1);
        }
        if (!@payloads && $line =~ /$LINE_SRC_RE/) {
            push @payloads, trim($1);
        }
        for my $payload (@payloads) {
            next if $payload eq '';
            next unless $payload =~ /$MATES_PATH_RE/;
            my $norm = "% src: $payload";
            next if $seen{$norm}++;
            push @anchors, $norm;
        }
    }
    return @anchors;
}

sub collect_speaker_notes_sources {
    my (%opts) = @_;
    my (@anchors, %seen, @extra_lines);
    my $add_file = sub {
        my ($path) = @_;
        return unless defined($path) && $path ne '' && -f fs_path($path);
        my $txt = eval { safe_read_text($path) };
        return if $@ || !defined($txt);
        for my $a (extract_src_anchors_from_text($txt)) {
            next if $seen{$a}++;
            push @anchors, $a;
        }
        if ($path =~ /\.sources\.md\z/i) {
            for my $raw (split_lines($txt)) {
                my $l = trim($raw);
                if ($l =~ /\brole:\s*illustrative-only\b/i) {
                    push @extra_lines, $l;
                }
            }
        }
    };

    $add_file->($opts{src});
    $add_file->($opts{source_for_hash});
    $add_file->($opts{sources_md});

    my @lines = ('[Sources]');
    if (@anchors) {
        push @lines, @anchors;
    } else {
        push @lines, '(No mates/ evidence anchors — conceptual or illustrative figure.)';
    }
    if (@extra_lines) {
        push @lines, @extra_lines;
    }
    return join("\n", @lines);
}

# ==============================================================================
# Stage 1: SVG wrapping & inline ES6 DOM/SVG scene graph extractor
# ==============================================================================
sub parse_css_length_to_pt {
    my ($raw, $unitless_factor) = @_;
    $unitless_factor //= 0.75;
    return undef unless defined $raw;
    my $s = trim($raw);
    return undef unless $s =~ /\A([0-9]+(?:\.[0-9]+)?)\s*(pt|px|in|cm|mm|pc)?\z/i;
    my ($val, $unit) = ($1 + 0.0, lc($2 // ''));
    return $val                   if $unit eq 'pt';
    return $val * 0.75            if $unit eq 'px';
    return $val * 72.0            if $unit eq 'in';
    return $val * (72.0 / 2.54)   if $unit eq 'cm';
    return $val * (72.0 / 25.4)   if $unit eq 'mm';
    return $val * 12.0            if $unit eq 'pc';
    return $val * $unitless_factor;
}

sub wrap_svg_in_html {
    my ($svg_text) = @_;
    my $body = $svg_text;
    $body =~ s/\A\x{feff}//;
    $body =~ s/\A\s*<\?xml\b[^>]*\?>\s*//is;
    $body =~ s/\A\s*<!DOCTYPE\b[^>]*>\s*//is;

    my ($w_pt, $h_pt);
    if ($body =~ /<svg\b([^>]*)>/is) {
        my $attrs = $1;
        my ($w_attr) = ($attrs =~ /\bwidth\s*=\s*["']([^"']+)["']/i);
        my ($h_attr) = ($attrs =~ /\bheight\s*=\s*["']([^"']+)["']/i);
        my ($vb_attr) = ($attrs =~ /\bviewBox\s*=\s*["']([^"']+)["']/i);

        my ($vb_w, $vb_h);
        if (defined $vb_attr) {
            my @nums = grep { /\S/ } split /[\s,]+/, trim($vb_attr);
            if (@nums >= 4 && $nums[2] > 0 && $nums[3] > 0) {
                ($vb_w, $vb_h) = ($nums[2] + 0.0, $nums[3] + 0.0);
            }
        }
        $w_pt = parse_css_length_to_pt($w_attr, 0.75) if defined $w_attr;
        $h_pt = parse_css_length_to_pt($h_attr, 0.75) if defined $h_attr;
        if (!defined($w_pt) && defined($vb_w)) {
            $w_pt = $vb_w * 0.75;
        }
        if (!defined($h_pt) && defined($vb_h)) {
            $h_pt = $vb_h * 0.75;
        }
        if (defined($w_pt) && !defined($h_pt) && defined($vb_w) && defined($vb_h) && $vb_w > 0) {
            $h_pt = $w_pt * ($vb_h / $vb_w);
        }
        if (!defined($w_pt) && defined($h_pt) && defined($vb_w) && defined($vb_h) && $vb_h > 0) {
            $w_pt = $h_pt * ($vb_w / $vb_h);
        }
    }
    $w_pt ||= 480.0;
    $h_pt ||= 300.0;

    my $w_s = sprintf('%.4f', $w_pt); $w_s =~ s/\.?0+\z//;
    my $h_s = sprintf('%.4f', $h_pt); $h_s =~ s/\.?0+\z//;

    return <<"END_HTML";
<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
\@page { size: ${w_s}pt ${h_s}pt; margin: 0; }
* { box-sizing: border-box; }
html, body { width: ${w_s}pt; height: ${h_s}pt; margin: 0; padding: 0; overflow: hidden; background: #ffffff; }
svg { display: block; width: ${w_s}pt; height: ${h_s}pt; }
</style>
</head>
<body>
$body
</body>
</html>
END_HTML
}

sub detect_page_size_pt_from_html {
    my ($html) = @_;
    if ($html =~ /\@page\s*\{[^}]*\bsize\s*:\s*([0-9.]+)\s*(pt|px|in|cm|mm)\s+([0-9.]+)\s*(pt|px|in|cm|mm)/is) {
        my $w = parse_css_length_to_pt("$1$2", 1.0);
        my $h = parse_css_length_to_pt("$3$4", 1.0);
        return ($w, $h) if defined($w) && defined($h) && $w > 0 && $h > 0;
    }
    return (undef, undef);
}

sub build_scene_extractor_script {
    return <<'END_JS';
<script data-stage-pptx-extractor="1">
(function() {
  "use strict";
  const PX_TO_PT = 72.0 / 96.0;
  const SVG_NS = "http://www.w3.org/2000/svg";
  const XLINK_NS = "http://www.w3.org/1999/xlink";

  function roundN(v, d) {
    if (!Number.isFinite(v)) return 0;
    const m = Math.pow(10, d === undefined ? 3 : d);
    return Math.round(v * m) / m;
  }

  function parseOpacity(raw) {
    if (raw === null || raw === undefined || raw === "") return 1;
    const n = parseFloat(raw);
    return Number.isFinite(n) ? Math.max(0, Math.min(1, n)) : 1;
  }

  function parseLenPt(raw, unitlessFactor) {
    if (raw === null || raw === undefined) return null;
    const s = String(raw).trim();
    const m = /^([+-]?(?:\d+(?:\.\d*)?|\.\d+))\s*(pt|px|in|cm|mm|pc)?$/i.exec(s);
    if (!m) return null;
    const v = parseFloat(m[1]);
    const u = (m[2] || "").toLowerCase();
    if (u === "pt") return v;
    if (u === "px") return v * 0.75;
    if (u === "in") return v * 72;
    if (u === "cm") return v * (72 / 2.54);
    if (u === "mm") return v * (72 / 25.4);
    if (u === "pc") return v * 12;
    return v * (unitlessFactor === undefined ? 0.75 : unitlessFactor);
  }

  function parseCssColor(str) {
    if (!str) return { hex: null, alpha: 0 };
    const s = String(str).trim().toLowerCase();
    if (!s || s === "none" || s === "transparent" || s === "rgba(0, 0, 0, 0)") {
      return { hex: null, alpha: 0 };
    }
    let m = /^#([0-9a-f]{3})$/.exec(s);
    if (m) {
      const h = m[1];
      return { hex: "#" + (h[0]+h[0]+h[1]+h[1]+h[2]+h[2]).toUpperCase(), alpha: 1 };
    }
    m = /^#([0-9a-f]{6})$/.exec(s);
    if (m) return { hex: "#" + m[1].toUpperCase(), alpha: 1 };
    m = /^#([0-9a-f]{8})$/.exec(s);
    if (m) {
      const a = parseInt(m[1].slice(6, 8), 16) / 255;
      return { hex: "#" + m[1].slice(0, 6).toUpperCase(), alpha: roundN(a, 4) };
    }
    m = /^rgba?\(\s*([0-9.]+)\s*[,\s]\s*([0-9.]+)\s*[,\s]\s*([0-9.]+)(?:\s*[,\/]\s*([0-9.]+%?))?\s*\)$/.exec(s);
    if (m) {
      const r = Math.max(0, Math.min(255, Math.round(parseFloat(m[1]))));
      const g = Math.max(0, Math.min(255, Math.round(parseFloat(m[2]))));
      const b = Math.max(0, Math.min(255, Math.round(parseFloat(m[3]))));
      let a = 1;
      if (m[4] !== undefined) {
        a = m[4].endsWith("%") ? parseFloat(m[4]) / 100 : parseFloat(m[4]);
      }
      if (a <= 0.001) return { hex: null, alpha: 0 };
      const hex = "#" + [r, g, b].map(x => x.toString(16).padStart(2, "0")).join("").toUpperCase();
      return { hex: hex, alpha: roundN(Math.max(0, Math.min(1, a)), 4) };
    }
    return { hex: null, alpha: 0 };
  }

  function resolvePrimaryFont(fontFamilyStr) {
    if (!fontFamilyStr) return "Arial";
    const genericMap = {
      "serif": "Georgia",
      "sans-serif": "Arial",
      "monospace": "Menlo",
      "ui-monospace": "Menlo",
      "system-ui": "Helvetica Neue",
      "-apple-system": "Helvetica Neue",
      "blinkmacsystemfont": "Helvetica Neue",
      "cursive": "Georgia",
      "fantasy": "Georgia"
    };
    const parts = fontFamilyStr.split(",").map(p => p.trim().replace(/^["']|["']$/g, "")).filter(Boolean);
    for (const p of parts) {
      if (!genericMap[p.toLowerCase()]) return p;
    }
    if (parts.length > 0) {
      return genericMap[parts[0].toLowerCase()] || parts[0];
    }
    return "Arial";
  }

  function isBoldWeight(w) {
    if (!w) return false;
    const s = String(w).toLowerCase();
    if (s === "bold" || s === "bolder") return true;
    const n = parseInt(s, 10);
    return Number.isFinite(n) && n >= 600;
  }

  function parseDashArray(raw, scaleFactor) {
    if (!raw || raw === "none") return null;
    const nums = String(raw).trim().split(/[\s,]+/).map(v => parseFloat(v)).filter(v => Number.isFinite(v) && v >= 0);
    if (!nums.length || nums.every(v => v === 0)) return null;
    const f = scaleFactor || 1;
    return nums.map(v => roundN(v * f, 3));
  }

  function getRotationDeg(ctm) {
    if (!ctm) return 0;
    const ang = Math.atan2(ctm.b, ctm.a) * (180 / Math.PI);
    return Math.abs(ang) < 0.05 ? 0 : roundN(ang, 3);
  }

  function getCtmScale(ctm) {
    if (!ctm) return { sx: 1, sy: 1, avg: 1 };
    const sx = Math.hypot(ctm.a, ctm.b);
    const sy = Math.hypot(ctm.c, ctm.d);
    const det = Math.abs(ctm.a * ctm.d - ctm.b * ctm.c);
    const avg = det > 0 ? Math.sqrt(det) : ((sx + sy) / 2 || 1);
    return { sx: sx || 1, sy: sy || 1, avg: avg || 1 };
  }

  function transformPt(ctm, x, y) {
    if (!ctm) return [x * PX_TO_PT, y * PX_TO_PT];
    return [
      (ctm.a * x + ctm.c * y + ctm.e) * PX_TO_PT,
      (ctm.b * x + ctm.d * y + ctm.f) * PX_TO_PT
    ];
  }

  function parseSvgPathData(d) {
    if (!d) return [];
    const len = d.length;
    let pos = 0;
    function skipSep() {
      while (pos < len && /[\s,]/.test(d[pos])) pos++;
    }
    function readNum() {
      skipSep();
      if (pos >= len) return null;
      const m = /^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?/.exec(d.slice(pos));
      if (!m) return null;
      pos += m[0].length;
      return parseFloat(m[0]);
    }
    function readFlag() {
      skipSep();
      if (pos >= len) return null;
      const ch = d[pos];
      if (ch === "0" || ch === "1") {
        pos++;
        return ch === "1" ? 1 : 0;
      }
      return null;
    }
    function hasNum() {
      skipSep();
      if (pos >= len) return false;
      return /^[+-]?(?:\d|\.\d)/.test(d.slice(pos));
    }

    const cmds = [];
    let cx = 0, cy = 0, sx = 0, sy = 0;
    let prevCmd = "", prevCx = 0, prevCy = 0;

    function arcToCubic(x1, y1, rx, ry, phiDeg, fA, fS, x2, y2) {
      const segs = [];
      if (Math.abs(x1 - x2) < 1e-9 && Math.abs(y1 - y2) < 1e-9) return segs;
      rx = Math.abs(rx); ry = Math.abs(ry);
      if (rx < 1e-9 || ry < 1e-9) {
        segs.push(["L", x2, y2]);
        return segs;
      }
      const rad = (phiDeg % 360) * Math.PI / 180;
      const cosP = Math.cos(rad), sinP = Math.sin(rad);
      const dx2 = (x1 - x2) / 2, dy2 = (y1 - y2) / 2;
      const x1p = cosP * dx2 + sinP * dy2;
      const y1p = -sinP * dx2 + cosP * dy2;
      let rx2 = rx * rx, ry2 = ry * ry;
      const x1p2 = x1p * x1p, y1p2 = y1p * y1p;
      const lam = x1p2 / rx2 + y1p2 / ry2;
      if (lam > 1) {
        const s = Math.sqrt(lam);
        rx *= s; ry *= s;
        rx2 = rx * rx; ry2 = ry * ry;
      }
      const den = rx2 * y1p2 + ry2 * x1p2;
      const num = Math.max(0, rx2 * ry2 - den);
      let coef = den > 1e-12 ? Math.sqrt(num / den) : 0;
      if (fA === fS) coef = -coef;
      const cxp = coef * (rx * y1p / ry);
      const cyp = -coef * (ry * x1p / rx);
      const acx = cosP * cxp - sinP * cyp + (x1 + x2) / 2;
      const acy = sinP * cxp + cosP * cyp + (y1 + y2) / 2;
      function vecAng(ux, uy, vx, vy) {
        const dot = ux * vx + uy * vy;
        const vlen = Math.hypot(ux, uy) * Math.hypot(vx, vy);
        const c = Math.max(-1, Math.min(1, dot / (vlen || 1)));
        let ang = Math.acos(c);
        if (ux * vy - uy * vx < 0) ang = -ang;
        return ang;
      }
      const ux = (x1p - cxp) / rx, uy = (y1p - cyp) / ry;
      const vx = (-x1p - cxp) / rx, vy = (-y1p - cyp) / ry;
      const t1 = vecAng(1, 0, ux, uy);
      let dt = vecAng(ux, uy, vx, vy);
      if (!fS && dt > 0) dt -= 2 * Math.PI;
      if (fS && dt < 0) dt += 2 * Math.PI;
      const n = Math.max(1, Math.ceil(Math.abs(dt) / (Math.PI / 2)));
      const step = dt / n;
      for (let k = 0; k < n; k++) {
        const a1 = t1 + k * step;
        const a2 = a1 + step;
        const alpha = (4 / 3) * Math.tan(step / 4);
        const p1x = Math.cos(a1), p1y = Math.sin(a1);
        const p2x = Math.cos(a2), p2y = Math.sin(a2);
        const cp1u = p1x - alpha * p1y, cp1v = p1y + alpha * p1x;
        const cp2u = p2x + alpha * p2y, cp2v = p2y - alpha * p2x;
        const mapP = (u, v) => [
          acx + cosP * rx * u - sinP * ry * v,
          acy + sinP * rx * u + cosP * ry * v
        ];
        const c1 = mapP(cp1u, cp1v);
        const c2 = mapP(cp2u, cp2v);
        const pe = (k === n - 1) ? [x2, y2] : mapP(p2x, p2y);
        segs.push(["C", c1[0], c1[1], c2[0], c2[1], pe[0], pe[1]]);
      }
      return segs;
    }

    while (pos < len) {
      skipSep();
      if (pos >= len) break;
      let cmd;
      if (/^[AaCcHhLlMmQqSsTtVvZz]$/.test(d[pos])) {
        cmd = d[pos++];
      } else {
        if (!prevCmd) break;
        cmd = prevCmd === "M" ? "L" : (prevCmd === "m" ? "l" : prevCmd);
      }
      const upper = cmd.toUpperCase();
      const rel = cmd !== upper;
      if (upper === "Z") {
        cmds.push(["Z"]);
        cx = sx; cy = sy;
        prevCmd = cmd;
        continue;
      }
      if (upper === "M") {
        let first = true;
        while (hasNum()) {
          let x = readNum(), y = readNum();
          if (x === null || y === null) break;
          if (rel) { x += cx; y += cy; }
          if (first) {
            cmds.push(["M", x, y]);
            sx = x; sy = y;
            first = false;
          } else {
            cmds.push(["L", x, y]);
          }
          cx = x; cy = y;
        }
        prevCmd = cmd;
      } else if (upper === "L") {
        while (hasNum()) {
          let x = readNum(), y = readNum();
          if (x === null || y === null) break;
          if (rel) { x += cx; y += cy; }
          cmds.push(["L", x, y]);
          cx = x; cy = y;
        }
        prevCmd = cmd;
      } else if (upper === "H") {
        while (hasNum()) {
          let x = readNum();
          if (x === null) break;
          if (rel) x += cx;
          cmds.push(["L", x, cy]);
          cx = x;
        }
        prevCmd = cmd;
      } else if (upper === "V") {
        while (hasNum()) {
          let y = readNum();
          if (y === null) break;
          if (rel) y += cy;
          cmds.push(["L", cx, y]);
          cy = y;
        }
        prevCmd = cmd;
      } else if (upper === "C") {
        while (hasNum()) {
          let x1 = readNum(), y1 = readNum(), x2 = readNum(), y2 = readNum(), x = readNum(), y = readNum();
          if (y === null) break;
          if (rel) { x1 += cx; y1 += cy; x2 += cx; y2 += cy; x += cx; y += cy; }
          cmds.push(["C", x1, y1, x2, y2, x, y]);
          prevCx = x2; prevCy = y2;
          cx = x; cy = y;
        }
        prevCmd = cmd;
      } else if (upper === "S") {
        while (hasNum()) {
          let x1 = (prevCmd === "C" || prevCmd === "c" || prevCmd === "S" || prevCmd === "s") ? (2 * cx - prevCx) : cx;
          let y1 = (prevCmd === "C" || prevCmd === "c" || prevCmd === "S" || prevCmd === "s") ? (2 * cy - prevCy) : cy;
          let x2 = readNum(), y2 = readNum(), x = readNum(), y = readNum();
          if (y === null) break;
          if (rel) { x2 += cx; y2 += cy; x += cx; y += cy; }
          cmds.push(["C", x1, y1, x2, y2, x, y]);
          prevCx = x2; prevCy = y2;
          cx = x; cy = y;
          prevCmd = cmd;
        }
      } else if (upper === "Q") {
        while (hasNum()) {
          let x1 = readNum(), y1 = readNum(), x = readNum(), y = readNum();
          if (y === null) break;
          if (rel) { x1 += cx; y1 += cy; x += cx; y += cy; }
          cmds.push(["Q", x1, y1, x, y]);
          prevCx = x1; prevCy = y1;
          cx = x; cy = y;
        }
        prevCmd = cmd;
      } else if (upper === "T") {
        while (hasNum()) {
          let x1 = (prevCmd === "Q" || prevCmd === "q" || prevCmd === "T" || prevCmd === "t") ? (2 * cx - prevCx) : cx;
          let y1 = (prevCmd === "Q" || prevCmd === "q" || prevCmd === "T" || prevCmd === "t") ? (2 * cy - prevCy) : cy;
          let x = readNum(), y = readNum();
          if (y === null) break;
          if (rel) { x += cx; y += cy; }
          cmds.push(["Q", x1, y1, x, y]);
          prevCx = x1; prevCy = y1;
          cx = x; cy = y;
          prevCmd = cmd;
        }
      } else if (upper === "A") {
        while (hasNum()) {
          const rx = readNum(), ry = readNum(), rot = readNum();
          const fA = readFlag(), fS = readFlag();
          let x = readNum(), y = readNum();
          if (y === null || fS === null) break;
          if (rel) { x += cx; y += cy; }
          const segs = arcToCubic(cx, cy, rx, ry, rot, fA, fS, x, y);
          for (const sg of segs) cmds.push(sg);
          cx = x; cy = y;
        }
        prevCmd = cmd;
      } else {
        break;
      }
    }
    return cmds;
  }

  function transformPathToPagePtD(rawD, ctm) {
    const cmds = parseSvgPathData(rawD);
    if (!cmds.length) return "";
    const parts = [];
    for (const c of cmds) {
      const op = c[0];
      if (op === "Z") {
        parts.push("Z");
      } else if (op === "M" || op === "L") {
        const p = transformPt(ctm, c[1], c[2]);
        parts.push(op + " " + roundN(p[0], 3) + " " + roundN(p[1], 3));
      } else if (op === "Q") {
        const p1 = transformPt(ctm, c[1], c[2]);
        const p2 = transformPt(ctm, c[3], c[4]);
        parts.push("Q " + roundN(p1[0], 3) + " " + roundN(p1[1], 3) + " " + roundN(p2[0], 3) + " " + roundN(p2[1], 3));
      } else if (op === "C") {
        const p1 = transformPt(ctm, c[1], c[2]);
        const p2 = transformPt(ctm, c[3], c[4]);
        const p3 = transformPt(ctm, c[5], c[6]);
        parts.push(
          "C " + roundN(p1[0], 3) + " " + roundN(p1[1], 3) +
          " " + roundN(p2[0], 3) + " " + roundN(p2[1], 3) +
          " " + roundN(p3[0], 3) + " " + roundN(p3[1], 3)
        );
      }
    }
    return parts.join(" ");
  }

  function extractUrlId(val) {
    if (!val || val === "none") return null;
    const m = /url\(\s*["']?#([^"')]+)["']?\s*\)/.exec(String(val));
    return m ? m[1] : null;
  }

  function resolveMarkerEnd(markerCssVal, strokeWidthUser) {
    const id = extractUrlId(markerCssVal);
    if (!id) return null;
    const mk = document.getElementById(id);
    if (!mk) return null;
    let type = "stealth";
    const mw = parseFloat(mk.getAttribute("markerWidth") || "6");
    const mh = parseFloat(mk.getAttribute("markerHeight") || "6");
    const units = (mk.getAttribute("markerUnits") || "strokeWidth").toLowerCase();
    const sw = Math.max(strokeWidthUser || 1, 0.2);
    const relW = units === "userspaceonuse" ? (mw / sw) : mw;
    const relH = units === "userspaceonuse" ? (mh / sw) : mh;

    if (mk.querySelector("circle, ellipse")) {
      type = "oval";
    } else {
      const shape = mk.querySelector("path, polygon, polyline");
      if (shape) {
        const tag = shape.tagName.toLowerCase();
        const fill = getComputedStyle(shape).fill;
        if (tag === "polyline" || (fill && (fill === "none" || fill === "transparent"))) {
          type = "arrow";
        } else {
          let pts = [];
          if (tag === "path") {
            const cmds = parseSvgPathData(shape.getAttribute("d") || "");
            for (const c of cmds) {
              if (c[0] === "M" || c[0] === "L") pts.push([c[1], c[2]]);
            }
          } else {
            const nums = (shape.getAttribute("points") || "").trim().split(/[\s,]+/).map(parseFloat).filter(Number.isFinite);
            for (let k = 0; k + 1 < nums.length; k += 2) pts.push([nums[k], nums[k + 1]]);
          }
          if (pts.length === 3) {
            type = "triangle";
          } else if (pts.length >= 4) {
            // Distinguish stealth (indented back vertex) vs diamond (4 extremes)
            const xs = pts.map(p => p[0]);
            const ys = pts.map(p => p[1]);
            const minX = Math.min(...xs), maxX = Math.max(...xs);
            const minY = Math.min(...ys), maxY = Math.max(...ys);
            const midY = (minY + maxY) / 2;
            const indented = pts.some(p => p[0] > minX + 0.05 * (maxX - minX) && p[0] < maxX - 0.1 * (maxX - minX) && Math.abs(p[1] - midY) < 0.25 * (maxY - minY));
            type = indented ? "stealth" : "diamond";
          }
        }
      }
    }
    const lenCode = relW <= 4.2 ? "sm" : (relW <= 7.5 ? "med" : "lg");
    const wCode   = relH <= 3.8 ? "sm" : (relH <= 6.5 ? "med" : "lg");
    return { type: type, w: wCode, len: lenCode };
  }

  function resolveSvgPaint(paintVal, el) {
    if (!paintVal || paintVal === "none") return { kind: "none" };
    const id = extractUrlId(paintVal);
    if (id) {
      const ref = document.getElementById(id);
      if (!ref) return { kind: "none" };
      const tag = ref.tagName.toLowerCase();
      if (tag === "lineargradient") {
        const stops = Array.from(ref.querySelectorAll("stop"));
        if (stops.length === 2) {
          const parsedStops = stops.map(st => {
            const stCs = getComputedStyle(st);
            let off = st.getAttribute("offset") || "0";
            let pos = off.endsWith("%") ? parseFloat(off) / 100 : parseFloat(off);
            if (!Number.isFinite(pos)) pos = 0;
            const c = parseCssColor(stCs.stopColor || st.getAttribute("stop-color") || "#000000");
            const op = parseOpacity(stCs.stopOpacity !== "" ? stCs.stopOpacity : st.getAttribute("stop-opacity"));
            const cAlpha = Number.isFinite(c.alpha) ? c.alpha : 1;
            return { pos: roundN(Math.max(0, Math.min(1, pos)), 4), color: c.hex || "#000000", opacity: roundN(cAlpha * op, 4) };
          });
          const x1 = parseFloat(ref.getAttribute("x1") || "0");
          const y1 = parseFloat(ref.getAttribute("y1") || "0");
          const x2 = parseFloat(ref.getAttribute("x2") || "100");
          const y2 = parseFloat(ref.getAttribute("y2") || "0");
          const ang = (Math.atan2(y2 - y1, x2 - x1) * 180 / Math.PI + 360) % 360;
          return { kind: "linear-gradient", grad: { type: "linear", angle: roundN(ang, 2), stops: parsedStops } };
        }
        return { kind: "fallback", reason: "multi-stop-gradient" };
      }
      if (tag === "radialgradient") return { kind: "fallback", reason: "radial-gradient" };
      if (tag === "pattern") return { kind: "fallback", reason: "svg-pattern" };
      return { kind: "fallback", reason: "svg-paint-server" };
    }
    const c = parseCssColor(paintVal);
    if (!c.hex) return { kind: "none" };
    return { kind: "color", hex: c.hex, alpha: c.alpha };
  }

  function parseSimpleCssLinearGradient(bgImg) {
    if (!bgImg || bgImg === "none") return null;
    if (/radial-gradient|conic-gradient|repeating-/i.test(bgImg)) {
      return { fallback: "complex-gradient" };
    }
    const m = /^linear-gradient\((.*)\)$/i.exec(bgImg.trim());
    if (!m) return null;
    // Split top-level commas (respecting rgb(...) parens)
    const parts = [];
    let cur = "", depth = 0;
    for (const ch of m[1]) {
      if (ch === "(") depth++;
      else if (ch === ")") depth--;
      if (ch === "," && depth === 0) {
        parts.push(cur.trim());
        cur = "";
      } else {
        cur += ch;
      }
    }
    if (cur.trim()) parts.push(cur.trim());
    let angle = 90; // CSS default "to bottom" = 180deg CSS = 90deg OOXML (top->bottom)
    let stopStart = 0;
    if (parts.length >= 3) {
      const dir = parts[0].toLowerCase();
      let matchedDir = true;
      const degM = /^([+-]?[0-9.]+)deg$/.exec(dir);
      if (degM) {
        // CSS 0deg = bottom->top (270deg OOXML), CSS 90deg = left->right (0deg OOXML)
        angle = (parseFloat(degM[1]) - 90 + 360) % 360;
      } else if (dir === "to right") angle = 0;
      else if (dir === "to bottom") angle = 90;
      else if (dir === "to left") angle = 180;
      else if (dir === "to top") angle = 270;
      else if (dir === "to bottom right" || dir === "to right bottom") angle = 45;
      else if (dir === "to bottom left" || dir === "to left bottom") angle = 135;
      else if (dir === "to top left" || dir === "to left top") angle = 225;
      else if (dir === "to top right" || dir === "to right top") angle = 315;
      else matchedDir = false;
      if (matchedDir) stopStart = 1;
    }
    const rawStops = parts.slice(stopStart);
    if (rawStops.length !== 2) return { fallback: "multi-stop-gradient" };
    const stops = rawStops.map((rs, idx) => {
      const pctM = /\s+([0-9.]+)%\s*$/.exec(rs);
      const colStr = pctM ? rs.slice(0, pctM.index).trim() : rs.trim();
      const pos = pctM ? parseFloat(pctM[1]) / 100 : (idx === 0 ? 0 : 1);
      const c = parseCssColor(colStr);
      return c.hex ? { pos: roundN(pos, 4), color: c.hex, opacity: c.alpha } : null;
    });
    if (stops.some(s => !s)) return { fallback: "complex-gradient" };
    return { grad: { type: "linear", angle: roundN(angle, 2), stops: stops } };
  }

  function detectCanvasSizePt() {
    let wPt = null, hPt = null;
    // 1. Check @page rule in stylesheets / <style> tags
    const styles = Array.from(document.querySelectorAll("style"));
    for (const st of styles) {
      const txt = st.textContent || "";
      const m = /@page\s*\{[^}]*\bsize\s*:\s*([0-9.]+\s*(?:pt|px|in|cm|mm))\s+([0-9.]+\s*(?:pt|px|in|cm|mm))/i.exec(txt);
      if (m) {
        wPt = parseLenPt(m[1], 1);
        hPt = parseLenPt(m[2], 1);
        if (wPt > 0 && hPt > 0) break;
      }
    }
    // 2. Fallback to root SVG or body bounding rect
    if (!wPt || !hPt) {
      const rootSvg = document.body ? document.body.querySelector(":scope > svg") : null;
      const target = rootSvg || document.body;
      if (target) {
        const r = target.getBoundingClientRect();
        if (r.width > 0 && r.height > 0) {
          wPt = r.width * PX_TO_PT;
          hPt = r.height * PX_TO_PT;
        }
      }
    }
    return {
      width_pt: roundN(wPt || 480, 3),
      height_pt: roundN(hPt || 300, 3)
    };
  }

  function detectBackgroundHex() {
    const bodyBg = document.body ? parseCssColor(getComputedStyle(document.body).backgroundColor) : { hex: null };
    if (bodyBg.hex) return bodyBg.hex;
    const htmlBg = document.documentElement ? parseCssColor(getComputedStyle(document.documentElement).backgroundColor) : { hex: null };
    if (htmlBg.hex) return htmlBg.hex;
    return "#FFFFFF";
  }

  function collectStyleDefsHtml() {
    let out = "";
    for (const st of document.querySelectorAll("style")) {
      out += st.outerHTML;
    }
    return out;
  }

  function escapeHtmlAttr(s) {
    return String(s || "").replace(/&/g, "&amp;").replace(/"/g, "&quot;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }

  function computeFilterBleedPt(cs) {
    let padPt = 12;
    const f = (cs && cs.filter) ? String(cs.filter) : "";
    const dsRe = /drop-shadow\(([^)]+)\)/gi;
    let m;
    while ((m = dsRe.exec(f)) !== null) {
      const lens = m[1].match(/[+-]?(?:\d+(?:\.\d*)?|\.\d+)\s*(?:px|pt|in|cm|mm)/gi) || [];
      const pts = lens.map(s => Math.abs(parseLenPt(s, 0.75) || 0));
      const ox = pts[0] || 0, oy = pts[1] || 0, blur = pts[2] || 0;
      const needed = Math.max(ox, oy) + blur * 2.5 + 4;
      if (needed > padPt) padPt = needed;
    }
    const blurRe = /blur\(\s*([0-9.]+\s*(?:px|pt|in|cm|mm)?)\s*\)/gi;
    while ((m = blurRe.exec(f)) !== null) {
      const b = Math.abs(parseLenPt(m[1], 0.75) || 0);
      const needed = b * 3.0 + 4;
      if (needed > padPt) padPt = needed;
    }
    return roundN(Math.min(padPt, 48), 2);
  }

  function expandFallbackBoxPt(origBoxPt, fbReason, cs) {
    if (fbReason !== "filter") {
      return { capBox: origBoxPt, padL: 0, padT: 0 };
    }
    const padPt = computeFilterBleedPt(cs);
    const padL = roundN(Math.min(padPt, Math.max(0, origBoxPt.x)), 3);
    const padT = roundN(Math.min(padPt, Math.max(0, origBoxPt.y)), 3);
    const capBox = {
      x: roundN(origBoxPt.x - padL, 3),
      y: roundN(origBoxPt.y - padT, 3),
      w: roundN(origBoxPt.w + padL + padPt, 3),
      h: roundN(origBoxPt.h + padT + padPt, 3)
    };
    return { capBox: capBox, padL: padL, padT: padT };
  }

  function buildIsolatedFallbackHtml(el, capBoxPt, isSvgNode, origBoxPt, padLPt, padTPt) {
    const wPx = Math.max(1, Math.ceil(capBoxPt.w / PX_TO_PT));
    const hPx = Math.max(1, Math.ceil(capBoxPt.h / PX_TO_PT));
    const leftPx = capBoxPt.x / PX_TO_PT;
    const topPx = capBoxPt.y / PX_TO_PT;
    const stylesHtml = collectStyleDefsHtml();

    if (isSvgNode) {
      const ownerSvg = el.ownerSVGElement || el;
      const clone = el.cloneNode(true);
      // Hide text inside fallback layer so live editable text sits on top
      if (clone.querySelectorAll) {
        clone.querySelectorAll("text, tspan").forEach(t => t.setAttribute("visibility", "hidden"));
      }
      let defsHtml = "";
      if (ownerSvg && ownerSvg.querySelectorAll) {
        ownerSvg.querySelectorAll("defs").forEach(d => { defsHtml += d.outerHTML; });
      }
      // Compute full CTM from element's parent to screen px so node lands at (padLPx, padTPx) in snippet
      const pCtm = (el.parentNode && el.parentNode.getScreenCTM) ? el.parentNode.getScreenCTM() : null;
      let matStr = "";
      if (pCtm) {
        const tx = pCtm.e - leftPx;
        const ty = pCtm.f - topPx;
        matStr = `matrix(${pCtm.a} ${pCtm.b} ${pCtm.c} ${pCtm.d} ${tx} ${ty})`;
      } else {
        matStr = `translate(${-leftPx} ${-topPx})`;
      }
      return `<!doctype html><html><head><meta charset="utf-8">${stylesHtml}<style>html,body{margin:0;padding:0;width:${wPx}px;height:${hPx}px;overflow:hidden;background:transparent!important;}</style></head><body><svg xmlns="${SVG_NS}" width="${wPx}" height="${hPx}" viewBox="0 0 ${wPx} ${hPx}">${defsHtml}<g transform="${matStr}">${clone.outerHTML}</g></svg></body></html>`;
    } else {
      const elemBox = origBoxPt || capBoxPt;
      const elemWPx = Math.max(1, elemBox.w / PX_TO_PT);
      const elemHPx = Math.max(1, elemBox.h / PX_TO_PT);
      const offLPx = (padLPt || 0) / PX_TO_PT;
      const offTPx = (padTPt || 0) / PX_TO_PT;
      const clone = el.cloneNode(true);
      // Hide text in clone while keeping background/effects visible
      const hideText = (node) => {
        if (node.nodeType === 1) {
          node.style.setProperty("color", "transparent", "important");
          node.style.setProperty("-webkit-text-fill-color", "transparent", "important");
          for (const ch of node.childNodes) hideText(ch);
        }
      };
      hideText(clone);
      clone.style.setProperty("position", "fixed", "important");
      clone.style.setProperty("box-sizing", "border-box", "important");
      clone.style.setProperty("left", roundN(offLPx, 3) + "px", "important");
      clone.style.setProperty("top", roundN(offTPx, 3) + "px", "important");
      clone.style.setProperty("right", "auto", "important");
      clone.style.setProperty("bottom", "auto", "important");
      clone.style.setProperty("margin", "0px", "important");
      clone.style.setProperty("width", roundN(elemWPx, 3) + "px", "important");
      clone.style.setProperty("height", roundN(elemHPx, 3) + "px", "important");

      // Wrap clone in lightweight ancestor shells preserving tag/id/class/data-* so descendant CSS selectors still match
      let wrapped = clone.outerHTML;
      const neutralStyle = "display:block!important;position:static!important;margin:0!important;padding:0!important;border:none!important;background:transparent!important;background-image:none!important;box-shadow:none!important;filter:none!important;backdrop-filter:none!important;clip-path:none!important;mask:none!important;overflow:visible!important;transform:none!important;opacity:1!important;width:auto!important;height:auto!important;";
      let anc = el.parentElement;
      while (anc && anc !== document.body && anc !== document.documentElement) {
        const atag = anc.tagName.toLowerCase();
        let attrs = "";
        if (anc.id) attrs += ` id="${escapeHtmlAttr(anc.id)}"`;
        const cls = anc.getAttribute("class");
        if (cls) attrs += ` class="${escapeHtmlAttr(cls)}"`;
        for (const a of Array.from(anc.attributes || [])) {
          if (a.name.startsWith("data-")) {
            attrs += ` ${a.name}="${escapeHtmlAttr(a.value)}"`;
          }
        }
        wrapped = `<${atag}${attrs} style="${neutralStyle}">${wrapped}</${atag}>`;
        anc = anc.parentElement;
      }

      const htmlCls = (document.documentElement && document.documentElement.getAttribute("class")) ? ` class="${escapeHtmlAttr(document.documentElement.getAttribute("class"))}"` : "";
      const bodyId  = (document.body && document.body.id) ? ` id="${escapeHtmlAttr(document.body.id)}"` : "";
      const bodyCls = (document.body && document.body.getAttribute("class")) ? ` class="${escapeHtmlAttr(document.body.getAttribute("class"))}"` : "";
      return `<!doctype html><html${htmlCls}><head><meta charset="utf-8">${stylesHtml}<style>html,body{margin:0!important;padding:0!important;width:${wPx}px!important;height:${hPx}px!important;overflow:hidden!important;background:transparent!important;}</style></head><body${bodyId}${bodyCls}>${wrapped}</body></html>`;
    }
  }

  function describeNode(el) {
    const tag = el.tagName ? el.tagName.toLowerCase() : "node";
    const id = el.getAttribute && el.getAttribute("id");
    const cls = el.getAttribute && el.getAttribute("class");
    if (id) return `${tag}#${id}`;
    if (cls) return `${tag}.${String(cls).trim().split(/\s+/)[0]}`;
    return tag;
  }

  const usedFonts = new Set();

  function checkSvgClipPathFallback(el, cs) {
    const cp = cs.clipPath || el.getAttribute("clip-path");
    if (!cp || cp === "none") return null;
    const id = extractUrlId(cp);
    if (!id) return "clip-path";
    const clipEl = document.getElementById(id);
    if (!clipEl) return null;
    const kids = Array.from(clipEl.children).filter(c => c.tagName.toLowerCase() !== "title" && c.tagName.toLowerCase() !== "desc");
    if (kids.length === 1 && kids[0].tagName.toLowerCase() === "rect") {
      // Allow rectangular axis clips (e.g. Matplotlib plot area) when element stays inside clip rect
      const rEl = kids[0];
      const rx = parseFloat(rEl.getAttribute("x") || "0");
      const ry = parseFloat(rEl.getAttribute("y") || "0");
      const rw = parseFloat(rEl.getAttribute("width") || "0");
      const rh = parseFloat(rEl.getAttribute("height") || "0");
      const ctm = el.getScreenCTM();
      if (ctm && rw > 0 && rh > 0) {
        const p1x = ctm.a * rx + ctm.c * ry + ctm.e;
        const p1y = ctm.b * rx + ctm.d * ry + ctm.f;
        const p2x = ctm.a * (rx + rw) + ctm.c * (ry + rh) + ctm.e;
        const p2y = ctm.b * (rx + rw) + ctm.d * (ry + rh) + ctm.f;
        const cLeft = Math.min(p1x, p2x), cRight = Math.max(p1x, p2x);
        const cTop  = Math.min(p1y, p2y), cBot   = Math.max(p1y, p2y);
        const elRect = el.getBoundingClientRect();
        const tol = 3.0; // px
        if (elRect.left >= cLeft - tol && elRect.right <= cRight + tol &&
            elRect.top >= cTop - tol && elRect.bottom <= cBot + tol) {
          return null;
        }
      }
    }
    return "clip-path";
  }

  function extractSvgText(el, inheritOpacity) {
    const cs = getComputedStyle(el);
    const baseOpacity = parseOpacity(cs.opacity) * (inheritOpacity === undefined ? 1 : inheritOpacity);
    if (baseOpacity <= 0.001) return [];
    const ctm = el.getScreenCTM();
    const scale = getCtmScale(ctm);
    const rot = getRotationDeg(ctm);

    const anchorRaw = (cs.textAnchor || el.getAttribute("text-anchor") || "start").toLowerCase();
    const align = anchorRaw === "middle" ? "center" : (anchorRaw === "end" ? "right" : "left");

    const runs = [];
    function collectRuns(node, parentCs, curOp) {
      for (const ch of node.childNodes) {
        if (ch.nodeType === 3) {
          const raw = ch.nodeValue || "";
          if (!raw) continue;
          const norm = raw.replace(/\s+/g, " ");
          if (!norm) continue;
          const c = parseCssColor(parentCs.fill);
          const fillOp = parseOpacity(parentCs.fillOpacity);
          const fAlpha = c.alpha * fillOp * curOp;
          if (!c.hex || c.alpha <= 0.001 || fAlpha <= 0.001) continue;
          const font = resolvePrimaryFont(parentCs.fontFamily);
          usedFonts.add(font);
          const sizePt = roundN(parseFloat(parentCs.fontSize) * scale.sy * PX_TO_PT, 2);
          const lsRaw = parentCs.letterSpacing;
          const lsPt = (lsRaw && lsRaw !== "normal") ? roundN(parseFloat(lsRaw) * scale.sx * PX_TO_PT, 3) : 0;
          runs.push({
            text: norm,
            font: font,
            size_pt: sizePt > 0 ? sizePt : 8,
            bold: isBoldWeight(parentCs.fontWeight),
            italic: (parentCs.fontStyle || "").toLowerCase() === "italic" || (parentCs.fontStyle || "").toLowerCase() === "oblique",
            color: c.hex,
            opacity: roundN(Math.max(0, Math.min(1, fAlpha)), 4),
            letter_spacing_pt: lsPt
          });
        } else if (ch.nodeType === 1 && ch.tagName.toLowerCase() === "tspan") {
          const tcs = getComputedStyle(ch);
          if (tcs.display === "none" || tcs.visibility === "hidden") continue;
          const tOp = curOp * parseOpacity(tcs.opacity);
          if (tOp <= 0.001) continue;
          // Detect explicit line break via tspan dy or y change
          const dy = parseFloat(ch.getAttribute("dy") || "0");
          if (runs.length > 0 && Number.isFinite(dy) && Math.abs(dy) > 2) {
            runs[runs.length - 1].text += "\n";
          }
          collectRuns(ch, tcs, tOp);
        }
      }
    }
    collectRuns(el, cs, baseOpacity);

    if (!runs.length) return [];
    // Trim leading whitespace of first run and trailing whitespace of last run
    runs[0].text = runs[0].text.replace(/^\s+/, "");
    runs[runs.length - 1].text = runs[runs.length - 1].text.replace(/\s+$/, "");
    const cleanRuns = runs.filter(r => r.text.length > 0);
    if (!cleanRuns.length) return [];

    const rect = el.getBoundingClientRect();
    let rx = rect.left * PX_TO_PT;
    let ry = rect.top * PX_TO_PT;
    let rw = rect.width * PX_TO_PT;
    let rh = rect.height * PX_TO_PT;

    // For rotated text, compute unrotated box around visual center
    if (Math.abs(rot) > 0.1) {
      try {
        const bb = el.getBBox();
        const cx = (rect.left + rect.width / 2) * PX_TO_PT;
        const cy = (rect.top + rect.height / 2) * PX_TO_PT;
        rw = bb.width * scale.sx * PX_TO_PT;
        rh = bb.height * scale.sy * PX_TO_PT;
        rx = cx - rw / 2;
        ry = cy - rh / 2;
      } catch (e) {}
    }

    const maxFont = Math.max(...cleanRuns.map(r => r.size_pt || 8));
    if (rw < 1) rw = Math.max(8, cleanRuns.map(r => r.text.length).reduce((a, b) => a + b, 0) * maxFont * 0.6);
    if (rh < 1) rh = maxFont * 1.25;

    // Add gentle horizontal slack respecting anchor so PowerPoint never clips
    const extraW = Math.max(rw * 0.14, 6);
    const padY = Math.max(0.8, maxFont * 0.12);
    const boxW = rw + extraW;
    const boxH = rh + 2 * padY;
    let boxX = rx;
    if (align === "center") boxX = (rx + rw / 2) - boxW / 2;
    else if (align === "right") boxX = (rx + rw) - boxW;
    const boxY = ry - padY;

    return [{
      type: "text",
      x: roundN(boxX, 3),
      y: roundN(boxY, 3),
      w: roundN(boxW, 3),
      h: roundN(boxH, 3),
      align: align,
      valign: "middle",
      rotation: rot,
      runs: cleanRuns
    }];
  }

  function extractSvgNode(el, inheritOpacity, overrideCtm) {
    if (!el || el.nodeType !== 1) return [];
    const tag = el.tagName.toLowerCase();
    if (["defs", "title", "desc", "metadata", "style", "script", "clippath", "mask", "marker", "lineargradient", "radialgradient", "pattern", "filter", "symbol"].includes(tag)) {
      return [];
    }
    const cs = getComputedStyle(el);
    if (cs.display === "none" || cs.visibility === "hidden") return [];
    const op = parseOpacity(cs.opacity) * (inheritOpacity === undefined ? 1 : inheritOpacity);
    if (op <= 0.001) return [];

    // Check fallback triggers on non-text SVG elements
    if (tag !== "text" && tag !== "tspan") {
      let fbReason = null;
      if (tag === "foreignobject") fbReason = "foreignObject";
      else if (cs.filter && cs.filter !== "none") fbReason = "filter";
      else if (cs.mask && cs.mask !== "none") fbReason = "mask";
      else if (cs.maskImage && cs.maskImage !== "none") fbReason = "mask";
      else {
        const cpFb = checkSvgClipPathFallback(el, cs);
        if (cpFb) fbReason = cpFb;
      }
      if (!fbReason && tag !== "g" && tag !== "svg" && tag !== "use") {
        const fp = resolveSvgPaint(cs.fill, el);
        const sp = resolveSvgPaint(cs.stroke, el);
        if (fp.kind === "fallback") fbReason = fp.reason;
        else if (sp.kind === "fallback") fbReason = sp.reason;
      }
      if (fbReason) {
        const r = el.getBoundingClientRect();
        const origBoxPt = {
          x: roundN(r.left * PX_TO_PT, 3),
          y: roundN(r.top * PX_TO_PT, 3),
          w: roundN(r.width * PX_TO_PT, 3),
          h: roundN(r.height * PX_TO_PT, 3)
        };
        const out = [];
        if (origBoxPt.w > 0.2 && origBoxPt.h > 0.2) {
          const exp = expandFallbackBoxPt(origBoxPt, fbReason, cs);
          out.push({
            type: "fallback",
            x: exp.capBox.x,
            y: exp.capBox.y,
            w: exp.capBox.w,
            h: exp.capBox.h,
            reason: fbReason,
            desc: describeNode(el),
            html: buildIsolatedFallbackHtml(el, exp.capBox, true, origBoxPt, exp.padL, exp.padT),
            png_base64: null
          });
        }
        // Keep any descendant <text> live and editable above the fallback layer
        if (tag === "g" || tag === "svg") {
          for (const txt of el.querySelectorAll("text")) {
            out.push(...extractSvgText(txt, op));
          }
        }
        return out;
      }
    }

    if (tag === "svg") {
      const out = [];
      for (const ch of el.children) {
        out.push(...extractSvgNode(ch, op, null));
      }
      return out;
    }

    if (tag === "g" || tag === "a") {
      const children = [];
      for (const ch of el.children) {
        children.push(...extractSvgNode(ch, op, null));
      }
      if (children.length >= 2) {
        const r = el.getBoundingClientRect();
        return [{
          type: "group",
          x: roundN(r.left * PX_TO_PT, 3),
          y: roundN(r.top * PX_TO_PT, 3),
          w: roundN(r.width * PX_TO_PT, 3),
          h: roundN(r.height * PX_TO_PT, 3),
          children: children
        }];
      }
      return children;
    }

    if (tag === "use") {
      const href = el.getAttribute("href") || el.getAttributeNS(XLINK_NS, "href") || "";
      if (!href.startsWith("#")) return [];
      const ref = document.getElementById(href.slice(1));
      if (!ref) return [];
      const uCtm = el.getScreenCTM();
      const ux = parseFloat(el.getAttribute("x") || "0");
      const uy = parseFloat(el.getAttribute("y") || "0");
      let combCtm = uCtm;
      if (uCtm && (ux !== 0 || uy !== 0)) {
        combCtm = uCtm.translate(ux, uy);
      }
      // Clone style context from <use> via a temporary wrapper if needed, or extract directly with CTM
      const rtag = ref.tagName.toLowerCase();
      if (rtag === "path" || rtag === "rect" || rtag === "circle" || rtag === "ellipse" || rtag === "line" || rtag === "polygon" || rtag === "polyline") {
        return extractSvgPrimitive(ref, cs, op, combCtm);
      }
      return extractSvgNode(ref, op, combCtm);
    }

    if (tag === "text") {
      return extractSvgText(el, op);
    }

    if (tag === "image") {
      const r = el.getBoundingClientRect();
      const href = el.getAttribute("href") || el.getAttributeNS(XLINK_NS, "href") || "";
      if (!href || r.width <= 0 || r.height <= 0) return [];
      return [{
        type: "image",
        x: roundN(r.left * PX_TO_PT, 3),
        y: roundN(r.top * PX_TO_PT, 3),
        w: roundN(r.width * PX_TO_PT, 3),
        h: roundN(r.height * PX_TO_PT, 3),
        src: href,
        opacity: roundN(op, 4)
      }];
    }

    if (["rect", "circle", "ellipse", "line", "polyline", "polygon", "path"].includes(tag)) {
      const ctm = overrideCtm || el.getScreenCTM();
      return extractSvgPrimitive(el, cs, op, ctm);
    }

    return [];
  }

  function extractSvgPrimitive(el, cs, op, ctm) {
    const tag = el.tagName.toLowerCase();
    const scale = getCtmScale(ctm);
    const rot = getRotationDeg(ctm);

    const fillPaint = resolveSvgPaint(cs.fill, el);
    const fillOpRaw = parseFloat(cs.fillOpacity);
    const fillOp = roundN((Number.isFinite(fillOpRaw) ? fillOpRaw : 1) * (fillPaint.alpha !== undefined ? fillPaint.alpha : 1) * op, 4);
    let fillVal = null;
    if (fillPaint.kind === "color" && fillOp > 0.001) fillVal = fillPaint.hex;
    else if (fillPaint.kind === "linear-gradient") fillVal = fillPaint.grad;

    const strokePaint = resolveSvgPaint(cs.stroke, el);
    const strokeOpRaw = parseFloat(cs.strokeOpacity);
    const strokeOp = roundN((Number.isFinite(strokeOpRaw) ? strokeOpRaw : 1) * (strokePaint.alpha !== undefined ? strokePaint.alpha : 1) * op, 4);
    const swRaw = parseFloat(cs.strokeWidth || "0");
    const nonScaling = (cs.vectorEffect || "").toLowerCase() === "non-scaling-stroke";
    const swPt = roundN(swRaw * (nonScaling ? 1 : scale.avg) * PX_TO_PT, 3);
    const strokeVal = (strokePaint.kind === "color" && swPt > 0 && strokeOp > 0.001) ? strokePaint.hex : null;
    const dash = strokeVal ? parseDashArray(cs.strokeDasharray, (nonScaling ? 1 : scale.avg) * PX_TO_PT) : null;
    const headEnd = strokeVal ? resolveMarkerEnd(cs.markerStart || el.getAttribute("marker-start"), swRaw) : null;
    const tailEnd = strokeVal ? resolveMarkerEnd(cs.markerEnd || el.getAttribute("marker-end"), swRaw) : null;

    if (!fillVal && !strokeVal) return [];

    if (tag === "rect") {
      const x = parseFloat(el.getAttribute("x") || "0");
      const y = parseFloat(el.getAttribute("y") || "0");
      const w = parseFloat(el.getAttribute("width") || "0");
      const h = parseFloat(el.getAttribute("height") || "0");
      if (w <= 0 || h <= 0) return [];
      const rxAttr = el.getAttribute("rx");
      const ryAttr = el.getAttribute("ry");
      let rx = rxAttr !== null ? parseFloat(rxAttr) : (ryAttr !== null ? parseFloat(ryAttr) : 0);
      let ry = ryAttr !== null ? parseFloat(ryAttr) : rx;
      if (!Number.isFinite(rx)) rx = 0;
      if (!Number.isFinite(ry)) ry = 0;
      const pCenter = transformPt(ctm, x + w / 2, y + h / 2);
      const pw = w * scale.sx * PX_TO_PT;
      const ph = h * scale.sy * PX_TO_PT;
      return [{
        type: "rect",
        x: roundN(pCenter[0] - pw / 2, 3),
        y: roundN(pCenter[1] - ph / 2, 3),
        w: roundN(pw, 3),
        h: roundN(ph, 3),
        rx: roundN(rx * scale.sx * PX_TO_PT, 3),
        ry: roundN(ry * scale.sy * PX_TO_PT, 3),
        fill: fillVal,
        fill_opacity: fillOp,
        stroke: strokeVal,
        stroke_width: strokeVal ? swPt : 0,
        stroke_opacity: strokeOp,
        dash: dash,
        rotation: rot
      }];
    }

    if (tag === "circle" || tag === "ellipse") {
      const cx = parseFloat(el.getAttribute("cx") || "0");
      const cy = parseFloat(el.getAttribute("cy") || "0");
      const rx = parseFloat(el.getAttribute(tag === "circle" ? "r" : "rx") || "0");
      const ry = parseFloat(el.getAttribute(tag === "circle" ? "r" : "ry") || "0");
      if (rx <= 0 || ry <= 0) return [];
      const pCenter = transformPt(ctm, cx, cy);
      const pw = 2 * rx * scale.sx * PX_TO_PT;
      const ph = 2 * ry * scale.sy * PX_TO_PT;
      return [{
        type: "ellipse",
        x: roundN(pCenter[0] - pw / 2, 3),
        y: roundN(pCenter[1] - ph / 2, 3),
        w: roundN(pw, 3),
        h: roundN(ph, 3),
        fill: fillVal,
        fill_opacity: fillOp,
        stroke: strokeVal,
        stroke_width: strokeVal ? swPt : 0,
        stroke_opacity: strokeOp,
        dash: dash,
        rotation: rot
      }];
    }

    if (tag === "line") {
      if (!strokeVal) return [];
      const x1 = parseFloat(el.getAttribute("x1") || "0");
      const y1 = parseFloat(el.getAttribute("y1") || "0");
      const x2 = parseFloat(el.getAttribute("x2") || "0");
      const y2 = parseFloat(el.getAttribute("y2") || "0");
      const p1 = transformPt(ctm, x1, y1);
      const p2 = transformPt(ctm, x2, y2);
      return [{
        type: "line",
        x1: roundN(p1[0], 3),
        y1: roundN(p1[1], 3),
        x2: roundN(p2[0], 3),
        y2: roundN(p2[1], 3),
        stroke: strokeVal,
        stroke_width: swPt,
        stroke_opacity: strokeOp,
        dash: dash,
        head_end: headEnd,
        tail_end: tailEnd
      }];
    }

    if (tag === "polyline" || tag === "polygon") {
      const nums = (el.getAttribute("points") || "").trim().split(/[\s,]+/).map(parseFloat).filter(Number.isFinite);
      if (nums.length < 4) return [];
      let rawD = `M ${nums[0]} ${nums[1]}`;
      for (let k = 2; k + 1 < nums.length; k += 2) {
        rawD += ` L ${nums[k]} ${nums[k + 1]}`;
      }
      if (tag === "polygon") rawD += " Z";
      const pageD = transformPathToPagePtD(rawD, ctm);
      if (!pageD) return [];
      return [{
        type: "path",
        d: pageD,
        fill: fillVal,
        fill_opacity: fillOp,
        stroke: strokeVal,
        stroke_width: strokeVal ? swPt : 0,
        stroke_opacity: strokeOp,
        dash: dash,
        head_end: headEnd,
        tail_end: tailEnd
      }];
    }

    if (tag === "path") {
      const rawD = el.getAttribute("d") || "";
      const pageD = transformPathToPagePtD(rawD, ctm);
      if (!pageD) return [];
      return [{
        type: "path",
        d: pageD,
        fill: fillVal,
        fill_opacity: fillOp,
        stroke: strokeVal,
        stroke_width: strokeVal ? swPt : 0,
        stroke_opacity: strokeOp,
        dash: dash,
        head_end: headEnd,
        tail_end: tailEnd
      }];
    }

    return [];
  }

  function parseCssTransformRotation(tr) {
    if (!tr || tr === "none") return 0;
    const m = /^matrix\(\s*([+-]?[0-9.eE+-]+)\s*,\s*([+-]?[0-9.eE+-]+)/.exec(tr);
    if (!m) return 0;
    const a = parseFloat(m[1]), b = parseFloat(m[2]);
    const ang = Math.atan2(b, a) * (180 / Math.PI);
    return Math.abs(ang) < 0.05 ? 0 : roundN(ang, 3);
  }

  function isInlineHtmlTag(tag) {
    return ["span", "b", "strong", "i", "em", "code", "u", "small", "sub", "sup", "a", "mark", "abbr", "br"].includes(tag);
  }

  function hasOnlyInlineOrTextChildren(el) {
    let hasText = false;
    for (const ch of el.childNodes) {
      if (ch.nodeType === 3) {
        if ((ch.nodeValue || "").trim().length > 0) hasText = true;
      } else if (ch.nodeType === 1) {
        const t = ch.tagName.toLowerCase();
        if (t === "svg" || t === "img" || !isInlineHtmlTag(t)) return false;
        const ccs = getComputedStyle(ch);
        if (ccs.display !== "inline" && t !== "br") return false;
        // Inline badge with visible background/border should be extracted as its own box
        const bg = parseCssColor(ccs.backgroundColor);
        const bw = parseFloat(ccs.borderTopWidth) + parseFloat(ccs.borderBottomWidth) + parseFloat(ccs.borderLeftWidth) + parseFloat(ccs.borderRightWidth);
        if (bg.hex || bw > 0) return false;
        if (hasOnlyInlineOrTextChildren(ch)) hasText = true;
        else if (t !== "br") return false;
      }
    }
    return hasText;
  }

  function extractDirectTextNode(textNode, parentCs, op) {
    if (!textNode || textNode.nodeType !== 3) return [];
    const raw = textNode.nodeValue || "";
    const trimmed = raw.replace(/\s+/g, " ").trim();
    if (!trimmed) return [];
    const c = parseCssColor(parentCs.color);
    const effOp = c.alpha * op;
    if (!c.hex || c.alpha <= 0.001 || effOp <= 0.001) return [];

    const startOff = raw.search(/\S/);
    if (startOff < 0) return [];
    let endOff = raw.length;
    while (endOff > startOff && /\s/.test(raw[endOff - 1])) endOff--;

    const range = document.createRange();
    range.setStart(textNode, startOff);
    range.setEnd(textNode, endOff);
    const rects = Array.from(range.getClientRects()).filter(r => r.width > 0 && r.height > 0);
    if (!rects.length) return [];

    let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
    for (const r of rects) {
      if (r.left < minX) minX = r.left;
      if (r.top < minY) minY = r.top;
      if (r.right > maxX) maxX = r.right;
      if (r.bottom > maxY) maxY = r.bottom;
    }
    const rx = minX * PX_TO_PT;
    const ry = minY * PX_TO_PT;
    const rw = (maxX - minX) * PX_TO_PT;
    const rh = (maxY - minY) * PX_TO_PT;
    if (rw <= 0.1 || rh <= 0.1) return [];

    const font = resolvePrimaryFont(parentCs.fontFamily);
    usedFonts.add(font);
    const sizePt = roundN(parseFloat(parentCs.fontSize) * PX_TO_PT, 2);
    const lsRaw = parentCs.letterSpacing;
    const lsPt = (lsRaw && lsRaw !== "normal") ? roundN(parseFloat(lsRaw) * PX_TO_PT, 3) : 0;
    const isMultiLine = rects.length > 1 && (maxY - minY) > (parseFloat(parentCs.fontSize) * 1.45);
    const boxW = isMultiLine ? (rw + 4) : (rw + Math.max(rw * 0.12, 4));

    return [{
      type: "text",
      x: roundN(rx, 3),
      y: roundN(ry - 1.0, 3),
      w: roundN(Math.max(boxW, 4), 3),
      h: roundN(Math.max(rh + 2.0, 6), 3),
      align: "left",
      valign: isMultiLine ? "top" : "middle",
      wrap: isMultiLine ? true : false,
      rotation: parseCssTransformRotation(parentCs.transform),
      runs: [{
        text: trimmed,
        font: font,
        size_pt: sizePt > 0 ? sizePt : 8,
        bold: isBoldWeight(parentCs.fontWeight),
        italic: (parentCs.fontStyle || "").toLowerCase() === "italic" || (parentCs.fontStyle || "").toLowerCase() === "oblique",
        color: c.hex,
        opacity: roundN(Math.max(0, Math.min(1, effOp)), 4),
        letter_spacing_pt: lsPt
      }]
    }];
  }

  function extractHtmlTextBlock(el, inheritOpacity) {
    const cs = getComputedStyle(el);
    const op = parseOpacity(cs.opacity) * (inheritOpacity === undefined ? 1 : inheritOpacity);
    if (op <= 0.001) return [];
    const runs = [];
    const rangeRects = [];

    function walkInline(node, parentCs, curOp) {
      for (const ch of node.childNodes) {
        if (ch.nodeType === 3) {
          const val = ch.nodeValue || "";
          const norm = val.replace(/\s+/g, " ");
          if (!norm) continue;
          const c = parseCssColor(parentCs.color);
          const effOp = c.alpha * curOp;
          if (!c.hex || c.alpha <= 0.001 || effOp <= 0.001) continue;
          const range = document.createRange();
          range.selectNodeContents(ch);
          for (const r of range.getClientRects()) {
            if (r.width > 0 && r.height > 0) rangeRects.push(r);
          }
          const font = resolvePrimaryFont(parentCs.fontFamily);
          usedFonts.add(font);
          const sizePt = roundN(parseFloat(parentCs.fontSize) * PX_TO_PT, 2);
          const lsRaw = parentCs.letterSpacing;
          const lsPt = (lsRaw && lsRaw !== "normal") ? roundN(parseFloat(lsRaw) * PX_TO_PT, 3) : 0;
          runs.push({
            text: norm,
            font: font,
            size_pt: sizePt > 0 ? sizePt : 8,
            bold: isBoldWeight(parentCs.fontWeight),
            italic: (parentCs.fontStyle || "").toLowerCase() === "italic" || (parentCs.fontStyle || "").toLowerCase() === "oblique",
            color: c.hex,
            opacity: roundN(Math.max(0, Math.min(1, effOp)), 4),
            letter_spacing_pt: lsPt
          });
        } else if (ch.nodeType === 1) {
          const t = ch.tagName.toLowerCase();
          if (t === "br") {
            if (runs.length > 0) runs[runs.length - 1].text += "\n";
          } else {
            const ccs = getComputedStyle(ch);
            if (ccs.display !== "none" && ccs.visibility !== "hidden") {
              const chOp = curOp * parseOpacity(ccs.opacity);
              if (chOp > 0.001) walkInline(ch, ccs, chOp);
            }
          }
        }
      }
    }
    walkInline(el, cs, op);
    if (!runs.length) return [];
    runs[0].text = runs[0].text.replace(/^\s+/, "");
    runs[runs.length - 1].text = runs[runs.length - 1].text.replace(/\s+$/, "");
    const cleanRuns = runs.filter(r => r.text.length > 0);
    if (!cleanRuns.length) return [];

    let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
    for (const r of rangeRects) {
      if (r.left < minX) minX = r.left;
      if (r.top < minY) minY = r.top;
      if (r.right > maxX) maxX = r.right;
      if (r.bottom > maxY) maxY = r.bottom;
    }
    const elRect = el.getBoundingClientRect();
    if (!Number.isFinite(minX)) {
      minX = elRect.left; minY = elRect.top; maxX = elRect.right; maxY = elRect.bottom;
    }
    const ta = (cs.textAlign || "left").toLowerCase();
    const align = ta === "center" ? "center" : ((ta === "right" || ta === "end") ? "right" : "left");
    const isMultiLine = rangeRects.length > 1 && (maxY - minY) > (parseFloat(cs.fontSize) * 1.45);
    const padL = parseFloat(cs.paddingLeft) || 0;
    const padR = parseFloat(cs.paddingRight) || 0;

    let rx = minX * PX_TO_PT;
    let ry = minY * PX_TO_PT;
    let rw = (maxX - minX) * PX_TO_PT;
    let rh = (maxY - minY) * PX_TO_PT;

    if (isMultiLine) {
      rx = (elRect.left + padL) * PX_TO_PT;
      rw = Math.max(rw, (elRect.width - padL - padR) * PX_TO_PT) + 2;
    } else {
      const extra = Math.max(rw * 0.12, 5);
      const newW = rw + extra;
      if (align === "center") rx = (rx + rw / 2) - newW / 2;
      else if (align === "right") rx = (rx + rw) - newW;
      rw = newW;
    }

    return [{
      type: "text",
      x: roundN(rx, 3),
      y: roundN(ry - 1.0, 3),
      w: roundN(Math.max(rw, 4), 3),
      h: roundN(Math.max(rh + 2.0, 6), 3),
      align: align,
      valign: isMultiLine ? "top" : "middle",
      wrap: isMultiLine ? true : false,
      rotation: parseCssTransformRotation(cs.transform),
      runs: cleanRuns
    }];
  }

  function borderDashFromStyle(style, widthPt) {
    const s = (style || "").toLowerCase();
    if (s === "dashed") return [roundN(Math.max(widthPt * 3, 2.5), 2), roundN(Math.max(widthPt * 2, 1.8), 2)];
    if (s === "dotted") return [roundN(Math.max(widthPt, 0.8), 2), roundN(Math.max(widthPt * 1.8, 1.5), 2)];
    return null;
  }

  function extractHtmlNode(el, inheritOpacity, isRootBody) {
    if (!el || el.nodeType !== 1) return [];
    const tag = el.tagName.toLowerCase();
    if (["head", "style", "script", "meta", "link", "title", "noscript"].includes(tag)) return [];
    if (tag === "svg") return extractSvgNode(el, inheritOpacity, null);

    const cs = getComputedStyle(el);
    if (cs.display === "none" || cs.visibility === "hidden") return [];
    const op = parseOpacity(cs.opacity) * (inheritOpacity === undefined ? 1 : inheritOpacity);
    if (op <= 0.001) return [];

    const rect = el.getBoundingClientRect();
    const boxPt = {
      x: roundN(rect.left * PX_TO_PT, 3),
      y: roundN(rect.top * PX_TO_PT, 3),
      w: roundN(rect.width * PX_TO_PT, 3),
      h: roundN(rect.height * PX_TO_PT, 3)
    };

    // Fallback detection on HTML element
    if (!isRootBody) {
      let fbReason = null;
      if (cs.filter && cs.filter !== "none") fbReason = "filter";
      else if ((cs.backdropFilter && cs.backdropFilter !== "none") || (cs.webkitBackdropFilter && cs.webkitBackdropFilter !== "none")) fbReason = "backdrop-filter";
      else if (cs.clipPath && cs.clipPath !== "none") fbReason = "clip-path";
      else if ((cs.maskImage && cs.maskImage !== "none") || (cs.webkitMaskImage && cs.webkitMaskImage !== "none")) fbReason = "mask";
      else if (cs.backgroundImage && cs.backgroundImage !== "none") {
        const gRes = parseSimpleCssLinearGradient(cs.backgroundImage);
        if (gRes && gRes.fallback) fbReason = gRes.fallback;
      }
      if (fbReason && boxPt.w > 0.2 && boxPt.h > 0.2) {
        const exp = expandFallbackBoxPt(boxPt, fbReason, cs);
        const out = [{
          type: "fallback",
          x: exp.capBox.x,
          y: exp.capBox.y,
          w: exp.capBox.w,
          h: exp.capBox.h,
          reason: fbReason,
          desc: describeNode(el),
          html: buildIsolatedFallbackHtml(el, exp.capBox, false, boxPt, exp.padL, exp.padT),
          png_base64: null
        }];
        // Keep descendant text live and editable on top of the fallback raster layer
        const walkText = (node, curOp) => {
          if (!node || node.nodeType !== 1 || curOp <= 0.001) return;
          const ncs = getComputedStyle(node);
          if (ncs.display === "none" || ncs.visibility === "hidden") return;
          if (node.tagName.toLowerCase() === "svg") {
            for (const txt of node.querySelectorAll("text")) out.push(...extractSvgText(txt, curOp));
            return;
          }
          if (hasOnlyInlineOrTextChildren(node)) {
            out.push(...extractHtmlTextBlock(node, curOp));
          } else {
            for (const ch of node.childNodes) {
              if (ch.nodeType === 3) {
                out.push(...extractDirectTextNode(ch, ncs, curOp));
              } else if (ch.nodeType === 1) {
                const ccs = getComputedStyle(ch);
                const nextOp = curOp * parseOpacity(ccs.opacity);
                if (nextOp > 0.001) walkText(ch, nextOp);
              }
            }
          }
        };
        walkText(el, op);
        return out;
      }
    }

    if (tag === "img") {
      if (boxPt.w <= 0 || boxPt.h <= 0) return [];
      const src = el.currentSrc || el.getAttribute("src") || "";
      if (!src) return [];
      return [{
        type: "image",
        x: boxPt.x,
        y: boxPt.y,
        w: boxPt.w,
        h: boxPt.h,
        src: src,
        opacity: roundN(op, 4)
      }];
    }

    const ownShapes = [];
    if (!isRootBody && boxPt.w > 0.1 && boxPt.h > 0.1) {
      let fillVal = null;
      let fillOp = op;
      const bgGrad = (cs.backgroundImage && cs.backgroundImage !== "none") ? parseSimpleCssLinearGradient(cs.backgroundImage) : null;
      if (bgGrad && bgGrad.grad) {
        fillVal = bgGrad.grad;
      } else {
        const bg = parseCssColor(cs.backgroundColor);
        if (bg.hex) {
          fillVal = bg.hex;
          fillOp = roundN(bg.alpha * op, 4);
        }
      }

      const sides = ["Top", "Right", "Bottom", "Left"].map(s => {
        const w = parseFloat(cs["border" + s + "Width"]) * PX_TO_PT;
        const st = cs["border" + s + "Style"];
        const c = parseCssColor(cs["border" + s + "Color"]);
        const valid = (w > 0 && st && st !== "none" && st !== "hidden" && c.hex);
        return { name: s, w: roundN(w, 3), style: st, hex: valid ? c.hex : null, alpha: valid ? roundN(c.alpha * op, 4) : 0 };
      });
      const activeSides = sides.filter(s => s.hex);
      const uniformBorder = (activeSides.length === 4 &&
        activeSides.every(s => s.hex === activeSides[0].hex && Math.abs(s.w - activeSides[0].w) < 0.05 && s.style === activeSides[0].style));

      const rad = parseFloat(cs.borderTopLeftRadius) * PX_TO_PT || 0;
      const rot = parseCssTransformRotation(cs.transform);

      if (fillVal || uniformBorder) {
        const isCircle = rad >= Math.min(boxPt.w, boxPt.h) * 0.49 && Math.abs(boxPt.w - boxPt.h) < 1.0;
        const strokeHex = uniformBorder ? activeSides[0].hex : null;
        const strokeW = uniformBorder ? activeSides[0].w : 0;
        const strokeOp = uniformBorder ? activeSides[0].alpha : 1;
        const dash = uniformBorder ? borderDashFromStyle(activeSides[0].style, strokeW) : null;
        ownShapes.push({
          type: isCircle ? "ellipse" : "rect",
          x: boxPt.x,
          y: boxPt.y,
          w: boxPt.w,
          h: boxPt.h,
          rx: isCircle ? 0 : roundN(rad, 3),
          ry: isCircle ? 0 : roundN(rad, 3),
          fill: fillVal,
          fill_opacity: fillOp,
          stroke: strokeHex,
          stroke_width: strokeW,
          stroke_opacity: strokeOp,
          dash: dash,
          rotation: rot
        });
      }
      if (!uniformBorder && activeSides.length > 0) {
        for (const s of activeSides) {
          let x1 = boxPt.x, y1 = boxPt.y, x2 = boxPt.x, y2 = boxPt.y;
          if (s.name === "Top") { x2 = boxPt.x + boxPt.w; }
          else if (s.name === "Bottom") { y1 = boxPt.y + boxPt.h; y2 = y1; x2 = boxPt.x + boxPt.w; }
          else if (s.name === "Left") { y2 = boxPt.y + boxPt.h; }
          else if (s.name === "Right") { x1 = boxPt.x + boxPt.w; x2 = x1; y2 = boxPt.y + boxPt.h; }
          ownShapes.push({
            type: "line",
            x1: roundN(x1, 3),
            y1: roundN(y1, 3),
            x2: roundN(x2, 3),
            y2: roundN(y2, 3),
            stroke: s.hex,
            stroke_width: s.w,
            stroke_opacity: s.alpha,
            dash: borderDashFromStyle(s.style, s.w),
            head_end: null,
            tail_end: null
          });
        }
      }
    }

    const childEls = [];
    if (hasOnlyInlineOrTextChildren(el)) {
      childEls.push(...extractHtmlTextBlock(el, op));
    } else {
      // Order element & direct text children respecting CSS z-index
      const rawChildren = [];
      let idx = 0;
      for (const node of el.childNodes) {
        if (node.nodeType === 3) {
          if ((node.nodeValue || "").trim().length > 0) {
            rawChildren.push({ kind: "text", node: node, idx: idx++, z: 0 });
          }
        } else if (node.nodeType === 1) {
          const ccs = getComputedStyle(node);
          const z = parseInt(ccs.zIndex, 10);
          rawChildren.push({ kind: "el", node: node, idx: idx++, z: (ccs.position !== "static" && Number.isFinite(z)) ? z : 0 });
        }
      }
      rawChildren.sort((a, b) => (a.z - b.z) || (a.idx - b.idx));
      for (const item of rawChildren) {
        if (item.kind === "text") {
          childEls.push(...extractDirectTextNode(item.node, cs, op));
        } else {
          childEls.push(...extractHtmlNode(item.node, op, false));
        }
      }
    }

    const combined = ownShapes.concat(childEls);
    if (!isRootBody && ownShapes.length > 0 && combined.length >= 2) {
      return [{
        type: "group",
        x: boxPt.x,
        y: boxPt.y,
        w: boxPt.w,
        h: boxPt.h,
        children: combined
      }];
    }
    return combined;
  }

  function runExtraction() {
    const canvas = detectCanvasSizePt();
    const bg = detectBackgroundHex();
    const elements = document.body ? extractHtmlNode(document.body, 1, true) : [];
    const scene = {
      width_pt: canvas.width_pt,
      height_pt: canvas.height_pt,
      background: bg,
      fonts: Array.from(usedFonts).sort(),
      elements: elements
    };
    const old = document.getElementById("stage-pptx-scene");
    if (old) old.remove();
    const sc = document.createElement("script");
    sc.id = "stage-pptx-scene";
    sc.type = "application/json";
    sc.textContent = JSON.stringify(scene).replace(/<\/script/gi, "<\\/script");
    document.body.appendChild(sc);
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", runExtraction);
  } else {
    runExtraction();
  }
})();
</script>
END_JS
}

# ==============================================================================
# Stage 2: Pure Core Perl 5 SVG Path Parser & Color/Geometry Helpers
# ==============================================================================
my %CSS_NAMED_COLORS = (
    white       => 'FFFFFF', black       => '000000', red         => 'FF0000',
    green       => '008000', blue        => '0000FF', yellow      => 'FFFF00',
    cyan        => '00FFFF', magenta     => 'FF00FF', gray        => '808080',
    grey        => '808080', silver      => 'C0C0C0', maroon      => '800000',
    navy        => '000080', teal        => '008080', olive       => '808000',
    purple      => '800080', orange      => 'FFA500', pink        => 'FFC0CB',
    brown       => 'A52A2A', lightgray   => 'D3D3D3', darkgray    => 'A9A9A9',
);

sub parse_color_hex {
    my ($raw, $extra_opacity) = @_;
    $extra_opacity = 1.0 unless defined $extra_opacity;
    return (undef, 0.0) if !defined($raw) || ref($raw);
    my $s = lc(trim($raw));
    return (undef, 0.0) if $s eq '' || $s eq 'none' || $s eq 'transparent';

    if ($s =~ /\A#([0-9a-f]{3})\z/) {
        my ($r, $g, $b) = split //, $1;
        return (uc("$r$r$g$g$b$b"), $extra_opacity);
    }
    if ($s =~ /\A#([0-9a-f]{6})\z/) {
        return (uc($1), $extra_opacity);
    }
    if ($s =~ /\A#([0-9a-f]{8})\z/) {
        my $hex = uc(substr($1, 0, 6));
        my $a   = hex(substr($1, 6, 2)) / 255.0;
        return ($hex, $a * $extra_opacity);
    }
    if ($s =~ /\Argba?\(\s*([0-9.]+)\s*[,\s]\s*([0-9.]+)\s*[,\s]\s*([0-9.]+)(?:\s*[,\/]\s*([0-9.]+%?))?\s*\)\z/) {
        my $r = int($1 + 0.5); $r = 0 if $r < 0; $r = 255 if $r > 255;
        my $g = int($2 + 0.5); $g = 0 if $g < 0; $g = 255 if $g > 255;
        my $b = int($3 + 0.5); $b = 0 if $b < 0; $b = 255 if $b > 255;
        my $a = 1.0;
        if (defined $4) {
            $a = ($4 =~ /%\z/) ? (substr($4, 0, -1) / 100.0) : ($4 + 0.0);
        }
        return (undef, 0.0) if $a <= 0.001;
        return (sprintf('%02X%02X%02X', $r, $g, $b), $a * $extra_opacity);
    }
    if (exists $CSS_NAMED_COLORS{$s}) {
        return ($CSS_NAMED_COLORS{$s}, $extra_opacity);
    }
    return (undef, 0.0);
}

sub clamp_num {
    my ($v, $lo, $hi) = @_;
    return $lo if $v < $lo;
    return $hi if $v > $hi;
    return $v;
}

sub pt_to_emu {
    my ($pt) = @_;
    return int(($pt // 0) * $CFG{emu_per_pt} + (($pt // 0) >= 0 ? 0.5 : -0.5));
}

sub svg_arc_to_cubic_perl {
    my ($x1, $y1, $rx, $ry, $phi_deg, $fA, $fS, $x2, $y2) = @_;
    return () if abs($x1 - $x2) < 1e-9 && abs($y1 - $y2) < 1e-9;
    $rx = abs($rx);
    $ry = abs($ry);
    return (['L', $x2, $y2]) if $rx < 1e-9 || $ry < 1e-9;

    my $rad  = ($phi_deg - 360.0 * int($phi_deg / 360.0)) * $PI / 180.0;
    my $cosP = cos($rad);
    my $sinP = sin($rad);
    my $dx2  = ($x1 - $x2) / 2.0;
    my $dy2  = ($y1 - $y2) / 2.0;
    my $x1p  =  $cosP * $dx2 + $sinP * $dy2;
    my $y1p  = -$sinP * $dx2 + $cosP * $dy2;

    my ($rx2, $ry2) = ($rx * $rx, $ry * $ry);
    my ($x1p2, $y1p2) = ($x1p * $x1p, $y1p * $y1p);
    my $lam = $x1p2 / $rx2 + $y1p2 / $ry2;
    if ($lam > 1.0) {
        my $s = sqrt($lam);
        $rx *= $s;
        $ry *= $s;
        ($rx2, $ry2) = ($rx * $rx, $ry * $ry);
    }

    my $den  = $rx2 * $y1p2 + $ry2 * $x1p2;
    my $num  = $rx2 * $ry2 - $den;
    $num = 0.0 if $num < 0.0;
    my $coef = ($den > 1e-12) ? sqrt($num / $den) : 0.0;
    $coef = -$coef if ($fA ? 1 : 0) == ($fS ? 1 : 0);

    my $cxp =  $coef * ($rx * $y1p / $ry);
    my $cyp = -$coef * ($ry * $x1p / $rx);
    my $cx  = $cosP * $cxp - $sinP * $cyp + ($x1 + $x2) / 2.0;
    my $cy  = $sinP * $cxp + $cosP * $cyp + ($y1 + $y2) / 2.0;

    my $vec_ang = sub {
        my ($ux, $uy, $vx, $vy) = @_;
        my $dot = $ux * $vx + $uy * $vy;
        my $len = sqrt(($ux*$ux + $uy*$uy) * ($vx*$vx + $vy*$vy));
        my $c   = clamp_num($len > 1e-12 ? ($dot / $len) : 1.0, -1.0, 1.0);
        my $ang = acos($c);
        $ang = -$ang if ($ux * $vy - $uy * $vx) < 0;
        return $ang;
    };

    my ($ux, $uy) = (($x1p - $cxp) / $rx, ($y1p - $cyp) / $ry);
    my ($vx, $vy) = ((-$x1p - $cxp) / $rx, (-$y1p - $cyp) / $ry);
    my $t1 = $vec_ang->(1.0, 0.0, $ux, $uy);
    my $dt = $vec_ang->($ux, $uy, $vx, $vy);
    $dt -= 2.0 * $PI if !$fS && $dt > 0;
    $dt += 2.0 * $PI if  $fS && $dt < 0;

    my $n = ceil(abs($dt) / ($PI / 2.0));
    $n = 1 if $n < 1;
    my $step = $dt / $n;
    my @segs;
    for my $k (0 .. $n - 1) {
        my $a1 = $t1 + $k * $step;
        my $a2 = $a1 + $step;
        my $alpha = (4.0 / 3.0) * tan($step / 4.0);
        my ($p1x, $p1y) = (cos($a1), sin($a1));
        my ($p2x, $p2y) = (cos($a2), sin($a2));
        my ($c1u, $c1v) = ($p1x - $alpha * $p1y, $p1y + $alpha * $p1x);
        my ($c2u, $c2v) = ($p2x + $alpha * $p2y, $p2y - $alpha * $p2x);
        my $map_pt = sub {
            my ($u, $v) = @_;
            return (
                $cx + $cosP * $rx * $u - $sinP * $ry * $v,
                $cy + $sinP * $rx * $u + $cosP * $ry * $v
            );
        };
        my ($c1x, $c1y) = $map_pt->($c1u, $c1v);
        my ($c2x, $c2y) = $map_pt->($c2u, $c2v);
        my ($ex,  $ey)  = ($k == $n - 1) ? ($x2, $y2) : $map_pt->($p2x, $p2y);
        push @segs, ['C', $c1x, $c1y, $c2x, $c2y, $ex, $ey];
    }
    return @segs;
}

sub parse_svg_path_perl {
    my ($d) = @_;
    return () if !defined($d) || $d eq '';

    my $len = length($d);
    my $pos = 0;
    my $skip_sep = sub {
        while ($pos < $len && substr($d, $pos, 1) =~ /[\s,]/) { $pos++; }
    };
    my $read_num = sub {
        $skip_sep->();
        return undef if $pos >= $len;
        if (substr($d, $pos) =~ /\A([+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?)/) {
            $pos += length($1);
            return $1 + 0.0;
        }
        return undef;
    };
    my $read_flag = sub {
        $skip_sep->();
        return undef if $pos >= $len;
        my $ch = substr($d, $pos, 1);
        if ($ch eq '0' || $ch eq '1') {
            $pos++;
            return int($ch);
        }
        return undef;
    };
    my $peek_is_num = sub {
        $skip_sep->();
        return 0 if $pos >= $len;
        return substr($d, $pos) =~ /\A[+-]?(?:\d|\.\d)/ ? 1 : 0;
    };

    my @cmds;
    my ($cx, $cy, $sx, $sy) = (0.0, 0.0, 0.0, 0.0);
    my ($prev_cmd, $prev_cx, $prev_cy) = ('', 0.0, 0.0);

    while ($pos < $len) {
        $skip_sep->();
        last if $pos >= $len;
        my $ch = substr($d, $pos, 1);
        my $cmd;
        if ($ch =~ /\A[AaCcHhLlMmQqSsTtVvZz]\z/) {
            $cmd = $ch;
            $pos++;
        } else {
            last if $prev_cmd eq '';
            $cmd = ($prev_cmd eq 'M') ? 'L' : (($prev_cmd eq 'm') ? 'l' : $prev_cmd);
        }

        my $upper = uc($cmd);
        my $rel   = ($cmd ne $upper) ? 1 : 0;

        if ($upper eq 'Z') {
            push @cmds, ['Z'];
            ($cx, $cy) = ($sx, $sy);
            $prev_cmd = $cmd;
            next;
        }
        if ($upper eq 'M') {
            my $first = 1;
            while ($peek_is_num->()) {
                my $x = $read_num->(); my $y = $read_num->();
                last unless defined($x) && defined($y);
                if ($rel) { $x += $cx; $y += $cy; }
                if ($first) {
                    push @cmds, ['M', $x, $y];
                    ($sx, $sy) = ($x, $y);
                    $first = 0;
                } else {
                    push @cmds, ['L', $x, $y];
                }
                ($cx, $cy) = ($x, $y);
            }
            $prev_cmd = $cmd;
        } elsif ($upper eq 'L') {
            while ($peek_is_num->()) {
                my $x = $read_num->(); my $y = $read_num->();
                last unless defined($x) && defined($y);
                if ($rel) { $x += $cx; $y += $cy; }
                push @cmds, ['L', $x, $y];
                ($cx, $cy) = ($x, $y);
            }
            $prev_cmd = $cmd;
        } elsif ($upper eq 'H') {
            while ($peek_is_num->()) {
                my $x = $read_num->();
                last unless defined $x;
                $x += $cx if $rel;
                push @cmds, ['L', $x, $cy];
                $cx = $x;
            }
            $prev_cmd = $cmd;
        } elsif ($upper eq 'V') {
            while ($peek_is_num->()) {
                my $y = $read_num->();
                last unless defined $y;
                $y += $cy if $rel;
                push @cmds, ['L', $cx, $y];
                $cy = $y;
            }
            $prev_cmd = $cmd;
        } elsif ($upper eq 'C') {
            while ($peek_is_num->()) {
                my ($x1, $y1, $x2, $y2, $x, $y) = map { $read_num->() } (1 .. 6);
                last unless defined($y);
                if ($rel) { $x1 += $cx; $y1 += $cy; $x2 += $cx; $y2 += $cy; $x += $cx; $y += $cy; }
                push @cmds, ['C', $x1, $y1, $x2, $y2, $x, $y];
                ($prev_cx, $prev_cy) = ($x2, $y2);
                ($cx, $cy) = ($x, $y);
            }
            $prev_cmd = $cmd;
        } elsif ($upper eq 'S') {
            while ($peek_is_num->()) {
                my ($x1, $y1) = ($prev_cmd =~ /\A[CcSs]\z/)
                    ? (2.0 * $cx - $prev_cx, 2.0 * $cy - $prev_cy)
                    : ($cx, $cy);
                my ($x2, $y2, $x, $y) = map { $read_num->() } (1 .. 4);
                last unless defined($y);
                if ($rel) { $x2 += $cx; $y2 += $cy; $x += $cx; $y += $cy; }
                push @cmds, ['C', $x1, $y1, $x2, $y2, $x, $y];
                ($prev_cx, $prev_cy) = ($x2, $y2);
                ($cx, $cy) = ($x, $y);
                $prev_cmd = $cmd;
            }
        } elsif ($upper eq 'Q') {
            while ($peek_is_num->()) {
                my ($x1, $y1, $x, $y) = map { $read_num->() } (1 .. 4);
                last unless defined($y);
                if ($rel) { $x1 += $cx; $y1 += $cy; $x += $cx; $y += $cy; }
                push @cmds, ['Q', $x1, $y1, $x, $y];
                ($prev_cx, $prev_cy) = ($x1, $y1);
                ($cx, $cy) = ($x, $y);
            }
            $prev_cmd = $cmd;
        } elsif ($upper eq 'T') {
            while ($peek_is_num->()) {
                my ($x1, $y1) = ($prev_cmd =~ /\A[QqTt]\z/)
                    ? (2.0 * $cx - $prev_cx, 2.0 * $cy - $prev_cy)
                    : ($cx, $cy);
                my ($x, $y) = ($read_num->(), $read_num->());
                last unless defined($y);
                if ($rel) { $x += $cx; $y += $cy; }
                push @cmds, ['Q', $x1, $y1, $x, $y];
                ($prev_cx, $prev_cy) = ($x1, $y1);
                ($cx, $cy) = ($x, $y);
                $prev_cmd = $cmd;
            }
        } elsif ($upper eq 'A') {
            while ($peek_is_num->()) {
                my $rx  = $read_num->();
                my $ry  = $read_num->();
                my $rot = $read_num->();
                my $fA  = $read_flag->();
                my $fS  = $read_flag->();
                my $x   = $read_num->();
                my $y   = $read_num->();
                last unless defined($y) && defined($fS);
                if ($rel) { $x += $cx; $y += $cy; }
                push @cmds, svg_arc_to_cubic_perl($cx, $cy, $rx, $ry, $rot, $fA, $fS, $x, $y);
                ($cx, $cy) = ($x, $y);
            }
            $prev_cmd = $cmd;
        } else {
            last;
        }
    }
    return @cmds;
}

# ==============================================================================
# Stage 2: OOXML DrawingML Builders & Package Writer
# ==============================================================================
sub xml_srgb_clr {
    my ($hex6, $opacity) = @_;
    $opacity = 1.0 unless defined $opacity;
    $opacity = clamp_num($opacity, 0.0, 1.0);
    if ($opacity < 0.999) {
        my $alpha_val = int($opacity * 100000 + 0.5);
        return qq{<a:srgbClr val="$hex6"><a:alpha val="$alpha_val"/></a:srgbClr>};
    }
    return qq{<a:srgbClr val="$hex6"/>};
}

sub xml_fill_fragment {
    my ($fill, $fill_opacity) = @_;
    $fill_opacity = 1.0 unless defined $fill_opacity;
    return '<a:noFill/>' unless defined $fill;

    if (ref($fill) eq 'HASH' && ($fill->{type} // '') eq 'linear' && ref($fill->{stops}) eq 'ARRAY' && @{ $fill->{stops} } >= 2) {
        my @gs;
        for my $st (@{ $fill->{stops} }) {
            my ($hex, $op) = parse_color_hex($st->{color}, ($st->{opacity} // 1.0) * $fill_opacity);
            next unless defined $hex;
            my $pos = int(clamp_num(($st->{pos} // 0), 0, 1) * 100000 + 0.5);
            push @gs, qq{<a:gs pos="$pos">} . xml_srgb_clr($hex, $op) . '</a:gs>';
        }
        if (@gs >= 2) {
            my $ang = (($fill->{angle} // 0) % 360 + 360) % 360;
            my $ang60 = int($ang * 60000 + 0.5);
            return '<a:gradFill><a:gsLst>' . join('', @gs) . qq{</a:gsLst><a:lin ang="$ang60" scaled="1"/></a:gradFill>};
        }
    }

    my ($hex, $op) = parse_color_hex($fill, $fill_opacity);
    return '<a:noFill/>' unless defined($hex) && $op > 0.001;
    return '<a:solidFill>' . xml_srgb_clr($hex, $op) . '</a:solidFill>';
}

sub sanitize_line_end {
    my ($end_spec) = @_;
    return undef unless defined($end_spec) && ref($end_spec) eq 'HASH';
    my %valid_types = map { $_ => 1 } qw(none triangle stealth diamond oval arrow);
    my %valid_sz    = map { $_ => 1 } qw(sm med lg);
    my $t   = lc($end_spec->{type} // 'stealth');
    $t = 'stealth' unless $valid_types{$t};
    return undef if $t eq 'none';
    my $w   = lc($end_spec->{w}   // 'med');
    my $len = lc($end_spec->{len} // 'med');
    $w   = 'med' unless $valid_sz{$w};
    $len = 'med' unless $valid_sz{$len};
    return { type => $t, w => $w, len => $len };
}

sub xml_line_fragment {
    my ($stroke, $stroke_width_pt, $stroke_opacity, $dash, $head_end, $tail_end, $scale) = @_;
    $scale //= 1.0;
    my ($hex, $op) = parse_color_hex($stroke, $stroke_opacity // 1.0);
    my $sw = ($stroke_width_pt // 0) * $scale;
    if (!defined($hex) || $sw <= 0 || $op <= 0.001) {
        return '<a:ln><a:noFill/></a:ln>';
    }

    my $w_emu = pt_to_emu($sw);
    $w_emu = 1270 if $w_emu < 1270; # >= 0.1pt minimum visible width

    my $inner = '<a:solidFill>' . xml_srgb_clr($hex, $op) . '</a:solidFill>';

    # Dash pattern (custom dash percentages relative to stroke width)
    my @dash_vals;
    if (ref($dash) eq 'ARRAY') {
        @dash_vals = grep { defined($_) && $_ > 0 } map { $_ * $scale } @$dash;
    } elsif (defined($dash) && !ref($dash) && $dash ne '' && lc($dash) ne 'none') {
        @dash_vals = grep { $_ > 0 } map { ($_ + 0.0) * $scale } grep { /\A[0-9.]+\z/ } split /[\s,]+/, trim($dash);
    }
    if (@dash_vals) {
        push @dash_vals, @dash_vals if (@dash_vals % 2) == 1;
        my @ds_tags;
        for (my $i = 0; $i + 1 < @dash_vals; $i += 2) {
            my $d_pct  = int(($dash_vals[$i]     / $sw) * 100000 + 0.5);
            my $sp_pct = int(($dash_vals[$i + 1] / $sw) * 100000 + 0.5);
            $d_pct  = 1000 if $d_pct < 1000;
            $sp_pct = 1000 if $sp_pct < 1000;
            push @ds_tags, qq{<a:ds d="$d_pct" sp="$sp_pct"/>};
        }
        $inner .= '<a:custDash>' . join('', @ds_tags) . '</a:custDash>' if @ds_tags;
    } else {
        $inner .= '<a:prstDash val="solid"/>';
    }

    $inner .= '<a:miter lim="800000"/>';

    my $he = sanitize_line_end($head_end);
    my $te = sanitize_line_end($tail_end);
    if ($he) {
        $inner .= qq{<a:headEnd type="$he->{type}" w="$he->{w}" len="$he->{len}"/>};
    }
    if ($te) {
        $inner .= qq{<a:tailEnd type="$te->{type}" w="$te->{w}" len="$te->{len}"/>};
    }

    return qq{<a:ln w="$w_emu" cap="flat">$inner</a:ln>};
}

sub rot_attr {
    my ($deg) = @_;
    return '' unless defined($deg) && abs($deg) > 0.05;
    my $norm = $deg - 360.0 * floor($deg / 360.0);
    my $val  = int($norm * 60000 + 0.5);
    return $val > 0 ? qq{ rot="$val"} : '';
}

sub sniff_image_type {
    my ($bytes) = @_;
    return ('png',  'image/png')  if length($bytes) >= 8 && substr($bytes, 0, 8) eq "\x89PNG\r\n\x1a\n";
    return ('jpg',  'image/jpeg') if length($bytes) >= 3 && substr($bytes, 0, 3) eq "\xFF\xD8\xFF";
    return ('png',  'image/png');
}

sub register_media_blob {
    my ($ctx, $bytes, $ext_hint) = @_;
    my $sha = sha256_bytes($bytes);
    if (exists $ctx->{media_by_sha}{$sha}) {
        return $ctx->{media_by_sha}{$sha};
    }
    my ($ext, $ctype) = sniff_image_type($bytes);
    $ext = $ext_hint if defined($ext_hint) && ($ext_hint eq 'png' || $ext_hint eq 'jpg') && length($bytes) < 8;
    my $idx   = ++$ctx->{media_seq};
    my $fname = "image${idx}.${ext}";
    my $rid   = 'rId' . (++$ctx->{rel_seq});
    push @{ $ctx->{media_list} }, {
        name  => "ppt/media/$fname",
        rel   => "../media/$fname",
        rid   => $rid,
        ext   => $ext,
        ctype => $ctype,
        bytes => $bytes,
    };
    $ctx->{media_by_sha}{$sha} = $rid;
    return $rid;
}

sub load_image_src_bytes {
    my ($src, $base_dir) = @_;
    return (undef, undef) if !defined($src) || $src eq '';
    if ($src =~ /\Adata:image\/(png|jpe?g);base64,(.+)\z/is) {
        my $fmt = lc($1) eq 'png' ? 'png' : 'jpg';
        my $b64 = $2;
        $b64 =~ s/\s+//g;
        return (decode_base64($b64), $fmt);
    }
    my $path = $src;
    if ($path =~ m{\Afile://}i) {
        $path = file_uri_to_path($path);
    } elsif (!File::Spec->file_name_is_absolute($path) && defined($base_dir)) {
        $path = join_path($base_dir, $path);
    }
    return (undef, undef) unless defined($path) && -f fs_path($path);
    my $bytes = eval { safe_read_bytes($path) };
    return (undef, undef) if $@ || !defined($bytes);
    my ($ext) = sniff_image_type($bytes);
    return ($bytes, $ext);
}

sub compute_element_bounds_pt {
    my ($el) = @_;
    return undef unless ref($el) eq 'HASH';
    my $t = $el->{type} // '';
    if ($t eq 'line') {
        my ($x1, $y1, $x2, $y2) = ($el->{x1}//0, $el->{y1}//0, $el->{x2}//0, $el->{y2}//0);
        my ($minx, $maxx) = ($x1 < $x2) ? ($x1, $x2) : ($x2, $x1);
        my ($miny, $maxy) = ($y1 < $y2) ? ($y1, $y2) : ($y2, $y1);
        return ($minx, $miny, $maxx, $maxy);
    }
    if ($t eq 'path') {
        my @cmds = parse_svg_path_perl($el->{d} // '');
        my ($minx, $miny, $maxx, $maxy);
        my $acc = sub {
            my ($px, $py) = @_;
            $minx = $px if !defined($minx) || $px < $minx;
            $maxx = $px if !defined($maxx) || $px > $maxx;
            $miny = $py if !defined($miny) || $py < $miny;
            $maxy = $py if !defined($maxy) || $py > $maxy;
        };
        for my $c (@cmds) {
            my $op = $c->[0];
            if ($op eq 'M' || $op eq 'L') { $acc->($c->[1], $c->[2]); }
            elsif ($op eq 'Q') { $acc->($c->[1], $c->[2]); $acc->($c->[3], $c->[4]); }
            elsif ($op eq 'C') { $acc->($c->[1], $c->[2]); $acc->($c->[3], $c->[4]); $acc->($c->[5], $c->[6]); }
        }
        return defined($minx) ? ($minx, $miny, $maxx, $maxy) : undef;
    }
    if ($t eq 'group' && ref($el->{children}) eq 'ARRAY') {
        if (defined($el->{x}) && defined($el->{y}) && ($el->{w}//0) > 0 && ($el->{h}//0) > 0) {
            return ($el->{x}, $el->{y}, $el->{x} + $el->{w}, $el->{y} + $el->{h});
        }
        my ($minx, $miny, $maxx, $maxy);
        for my $ch (@{ $el->{children} }) {
            my @b = compute_element_bounds_pt($ch);
            next unless @b == 4;
            $minx = $b[0] if !defined($minx) || $b[0] < $minx;
            $miny = $b[1] if !defined($miny) || $b[1] < $miny;
            $maxx = $b[2] if !defined($maxx) || $b[2] > $maxx;
            $maxy = $b[3] if !defined($maxy) || $b[3] > $maxy;
        }
        return defined($minx) ? ($minx, $miny, $maxx, $maxy) : undef;
    }
    if (defined($el->{x}) && defined($el->{y})) {
        return ($el->{x}, $el->{y}, $el->{x} + ($el->{w}//0), $el->{y} + ($el->{h}//0));
    }
    return undef;
}

sub render_element_xml {
    my ($el, $ctx) = @_;
    return '' unless ref($el) eq 'HASH';
    my $type  = lc($el->{type} // '');
    my $scale = $ctx->{scale};
    my $ox    = $ctx->{off_x};
    my $oy    = $ctx->{off_y};

    my $tx = sub { return pt_to_emu($ox + ($_[0] // 0) * $scale); };
    my $ty = sub { return pt_to_emu($oy + ($_[0] // 0) * $scale); };
    my $ts = sub { return pt_to_emu(($_[0] // 0) * $scale); };

    if ($type eq 'group') {
        my $children = ref($el->{children}) eq 'ARRAY' ? $el->{children} : [];
        if ($ctx->{flat}) {
            my $out = '';
            for my $ch (@$children) {
                $out .= render_element_xml($ch, $ctx);
            }
            return $out;
        }
        my $inner = '';
        for my $ch (@$children) {
            $inner .= render_element_xml($ch, $ctx);
        }
        return '' if $inner eq '';
        my @b = compute_element_bounds_pt($el);
        my ($gx, $gy, $gw, $gh) = @b == 4
            ? ($tx->($b[0]), $ty->($b[1]), $ts->($b[2] - $b[0]), $ts->($b[3] - $b[1]))
            : (0, 0, 12700, 12700);
        $gw = 12700 if $gw < 12700;
        $gh = 12700 if $gh < 12700;
        my $id = ++$ctx->{shape_id};
        $ctx->{group_count}++;
        return qq{<p:grpSp>}
             . qq{<p:nvGrpSpPr><p:cNvPr id="$id" name="Group $id"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>}
             . qq{<p:grpSpPr><a:xfrm><a:off x="$gx" y="$gy"/><a:ext cx="$gw" cy="$gh"/><a:chOff x="$gx" y="$gy"/><a:chExt cx="$gw" cy="$gh"/></a:xfrm></p:grpSpPr>}
             . $inner
             . qq{</p:grpSp>};
    }

    if ($type eq 'rect' || $type eq 'ellipse') {
        my $w_pt = $el->{w} // 0;
        my $h_pt = $el->{h} // 0;
        return '' if $w_pt <= 0 || $h_pt <= 0;
        my $x_emu = $tx->($el->{x});
        my $y_emu = $ty->($el->{y});
        my $w_emu = $ts->($w_pt); $w_emu = 1270 if $w_emu < 1270;
        my $h_emu = $ts->($h_pt); $h_emu = 1270 if $h_emu < 1270;
        my $rot   = rot_attr($el->{rotation});

        my $prst_xml;
        if ($type eq 'ellipse') {
            $prst_xml = '<a:prstGeom prst="ellipse"><a:avLst/></a:prstGeom>';
        } else {
            my $rx = $el->{rx} // 0;
            my $ry = $el->{ry} // 0;
            my $r  = ($rx > 0 && $ry > 0) ? ($rx < $ry ? $rx : $ry) : ($rx > 0 ? $rx : $ry);
            if ($r > 0.05) {
                my $min_dim = $w_pt < $h_pt ? $w_pt : $h_pt;
                my $adj = int(clamp_num($r / $min_dim, 0, 0.5) * 100000 + 0.5);
                $prst_xml = qq{<a:prstGeom prst="roundRect"><a:avLst><a:gd name="adj" fmla="val $adj"/></a:avLst></a:prstGeom>};
            } else {
                $prst_xml = '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>';
            }
        }

        my $op_all = $el->{opacity} // 1.0;
        my $fill_xml = xml_fill_fragment($el->{fill}, ($el->{fill_opacity} // 1.0) * $op_all);
        my $ln_xml   = xml_line_fragment($el->{stroke}, $el->{stroke_width}, ($el->{stroke_opacity} // 1.0) * $op_all, $el->{dash}, undef, undef, $scale);
        my $id = ++$ctx->{shape_id};
        $ctx->{elem_count}++;
        my $name = $type eq 'ellipse' ? "Ellipse $id" : "Rectangle $id";
        return qq{<p:sp>}
             . qq{<p:nvSpPr><p:cNvPr id="$id" name="$name"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>}
             . qq{<p:spPr><a:xfrm$rot><a:off x="$x_emu" y="$y_emu"/><a:ext cx="$w_emu" cy="$h_emu"/></a:xfrm>$prst_xml$fill_xml$ln_xml</p:spPr>}
             . qq{</p:sp>};
    }

    if ($type eq 'line') {
        my ($x1, $y1, $x2, $y2) = ($el->{x1}//0, $el->{y1}//0, $el->{x2}//0, $el->{y2}//0);
        my $op_all = $el->{opacity} // 1.0;
        my $ln_xml = xml_line_fragment($el->{stroke}, ($el->{stroke_width} // 1.0), ($el->{stroke_opacity} // 1.0) * $op_all, $el->{dash}, $el->{head_end}, $el->{tail_end}, $scale);
        return '' if $ln_xml eq '<a:ln><a:noFill/></a:ln>';

        my $minx = $x1 < $x2 ? $x1 : $x2;
        my $miny = $y1 < $y2 ? $y1 : $y2;
        my $dx   = abs($x2 - $x1);
        my $dy   = abs($y2 - $y1);
        my $x_emu = $tx->($minx);
        my $y_emu = $ty->($miny);
        my $w_emu = $ts->($dx);
        my $h_emu = $ts->($dy);

        my $flip = '';
        $flip .= ' flipH="1"' if $x2 < $x1;
        $flip .= ' flipV="1"' if $y2 < $y1;

        my $id = ++$ctx->{shape_id};
        $ctx->{elem_count}++;
        return qq{<p:cxnSp>}
             . qq{<p:nvCxnSpPr><p:cNvPr id="$id" name="Connector $id"/><p:cNvCxnSpPr/><p:nvPr/></p:nvCxnSpPr>}
             . qq{<p:spPr><a:xfrm$flip><a:off x="$x_emu" y="$y_emu"/><a:ext cx="$w_emu" cy="$h_emu"/></a:xfrm><a:prstGeom prst="line"><a:avLst/></a:prstGeom>$ln_xml</p:spPr>}
             . qq{</p:cxnSp>};
    }

    if ($type eq 'path') {
        my @cmds = parse_svg_path_perl($el->{d} // '');
        return '' unless @cmds;

        # Compute bounding box across all endpoints and control points so every path pt is >= 0
        my ($minx, $miny, $maxx, $maxy);
        my $acc = sub {
            my ($px, $py) = @_;
            $minx = $px if !defined($minx) || $px < $minx;
            $maxx = $px if !defined($maxx) || $px > $maxx;
            $miny = $py if !defined($miny) || $py < $miny;
            $maxy = $py if !defined($maxy) || $py > $maxy;
        };
        for my $c (@cmds) {
            my $op = $c->[0];
            if ($op eq 'M' || $op eq 'L') { $acc->($c->[1], $c->[2]); }
            elsif ($op eq 'Q') { $acc->($c->[1], $c->[2]); $acc->($c->[3], $c->[4]); }
            elsif ($op eq 'C') { $acc->($c->[1], $c->[2]); $acc->($c->[3], $c->[4]); $acc->($c->[5], $c->[6]); }
        }
        return '' unless defined $minx;

        my $x_emu = $tx->($minx);
        my $y_emu = $ty->($miny);
        my $w_emu = $ts->($maxx - $minx);
        my $h_emu = $ts->($maxy - $miny);
        $w_emu = 12700 if $w_emu < 12700; # avoid 0-extent degenerate horizontal/vertical path
        $h_emu = 12700 if $h_emu < 12700;

        my $rel_x = sub {
            my $v = $ts->($_[0] - $minx);
            return clamp_num($v, 0, $w_emu);
        };
        my $rel_y = sub {
            my $v = $ts->($_[0] - $miny);
            return clamp_num($v, 0, $h_emu);
        };

        my $path_cmds_xml = '';
        for my $c (@cmds) {
            my $op = $c->[0];
            if ($op eq 'M') {
                my ($px, $py) = ($rel_x->($c->[1]), $rel_y->($c->[2]));
                $path_cmds_xml .= qq{<a:moveTo><a:pt x="$px" y="$py"/></a:moveTo>};
            } elsif ($op eq 'L') {
                my ($px, $py) = ($rel_x->($c->[1]), $rel_y->($c->[2]));
                $path_cmds_xml .= qq{<a:lnTo><a:pt x="$px" y="$py"/></a:lnTo>};
            } elsif ($op eq 'Q') {
                my ($x1, $y1, $x2, $y2) = ($rel_x->($c->[1]), $rel_y->($c->[2]), $rel_x->($c->[3]), $rel_y->($c->[4]));
                $path_cmds_xml .= qq{<a:quadBezTo><a:pt x="$x1" y="$y1"/><a:pt x="$x2" y="$y2"/></a:quadBezTo>};
            } elsif ($op eq 'C') {
                my ($x1, $y1, $x2, $y2, $x3, $y3) = (
                    $rel_x->($c->[1]), $rel_y->($c->[2]),
                    $rel_x->($c->[3]), $rel_y->($c->[4]),
                    $rel_x->($c->[5]), $rel_y->($c->[6]),
                );
                $path_cmds_xml .= qq{<a:cubicBezTo><a:pt x="$x1" y="$y1"/><a:pt x="$x2" y="$y2"/><a:pt x="$x3" y="$y3"/></a:cubicBezTo>};
            } elsif ($op eq 'Z') {
                $path_cmds_xml .= '<a:close/>';
            }
        }
        return '' if $path_cmds_xml eq '';

        my $op_all   = $el->{opacity} // 1.0;
        my $fill_xml = xml_fill_fragment($el->{fill}, ($el->{fill_opacity} // 1.0) * $op_all);
        my $ln_xml   = xml_line_fragment($el->{stroke}, $el->{stroke_width}, ($el->{stroke_opacity} // 1.0) * $op_all, $el->{dash}, $el->{head_end}, $el->{tail_end}, $scale);
        return '' if $fill_xml eq '<a:noFill/>' && $ln_xml eq '<a:ln><a:noFill/></a:ln>';

        my $path_attrs = qq{w="$w_emu" h="$h_emu"};
        $path_attrs .= ' fill="none"' if $fill_xml eq '<a:noFill/>';
        $path_attrs .= ' stroke="0"'  if $ln_xml   eq '<a:ln><a:noFill/></a:ln>';

        my $rot = rot_attr($el->{rotation});
        my $id  = ++$ctx->{shape_id};
        $ctx->{elem_count}++;
        return qq{<p:sp>}
             . qq{<p:nvSpPr><p:cNvPr id="$id" name="Path $id"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>}
             . qq{<p:spPr><a:xfrm$rot><a:off x="$x_emu" y="$y_emu"/><a:ext cx="$w_emu" cy="$h_emu"/></a:xfrm>}
             . qq{<a:custGeom><a:avLst/><a:gdLst/><a:ahLst/><a:cxnLst/><a:rect l="0" t="0" r="r" b="b"/><a:pathLst><a:path $path_attrs>$path_cmds_xml</a:path></a:pathLst></a:custGeom>}
             . qq{$fill_xml$ln_xml</p:spPr>}
             . qq{</p:sp>};
    }

    if ($type eq 'text') {
        my $runs = ref($el->{runs}) eq 'ARRAY' ? $el->{runs} : [];
        return '' unless @$runs;

        # Group runs into paragraphs split on explicit "\n"
        my @paragraphs = ([]);
        for my $r (@$runs) {
            next unless ref($r) eq 'HASH' && defined($r->{text});
            my @segs = split /\n/, $r->{text}, -1;
            for my $si (0 .. $#segs) {
                if ($si > 0) {
                    push @paragraphs, [];
                }
                next if $segs[$si] eq '';
                push @{ $paragraphs[-1] }, { %$r, text => $segs[$si] };
            }
        }
        my $has_any = 0;
        for my $p (@paragraphs) { $has_any = 1 if @$p; }
        return '' unless $has_any;

        my %align_map  = ( left => 'l', center => 'ctr', right => 'r' );
        my %valign_map = ( top  => 't', middle => 'ctr', bottom => 'b' );
        my $algn   = $align_map{ lc($el->{align} // 'left') }    // 'l';
        my $anchor = $valign_map{ lc($el->{valign} // 'middle') } // 'ctr';
        my $wrap   = $el->{wrap} ? 'square' : 'none';

        my $p_xml = '';
        for my $p (@paragraphs) {
            my $runs_xml = '';
            for my $r (@$p) {
                my $font = trim($r->{font} // 'Arial');
                $font = 'Arial' if $font eq '';
                $ctx->{used_fonts}{$font} = 1;
                my $sz_pt = ($r->{size_pt} // 10.0) * $scale;
                my $sz_hu = int(clamp_num($sz_pt * 100.0, 100, 400000) + 0.5);
                my $b_val = $r->{bold}   ? 1 : 0;
                my $i_val = $r->{italic} ? 1 : 0;
                my $spc_attr = '';
                if (defined($r->{letter_spacing_pt}) && abs($r->{letter_spacing_pt}) > 0.005) {
                    my $spc_hu = int($r->{letter_spacing_pt} * $scale * 100.0 + ($r->{letter_spacing_pt} >= 0 ? 0.5 : -0.5));
                    $spc_attr = qq{ spc="$spc_hu"} if $spc_hu != 0;
                }
                my ($hex, $op) = parse_color_hex($r->{color} // '#000000', $r->{opacity} // 1.0);
                $hex //= '000000';
                my $esc_font = xml_escape($font);
                my $esc_txt  = xml_escape($r->{text});
                $runs_xml .= qq{<a:r><a:rPr lang="en-US" sz="$sz_hu" b="$b_val" i="$i_val"$spc_attr dirty="0">}
                           . '<a:solidFill>' . xml_srgb_clr($hex, $op) . '</a:solidFill>'
                           . qq{<a:latin typeface="$esc_font"/><a:ea typeface="$esc_font"/><a:cs typeface="$esc_font"/></a:rPr>}
                           . qq{<a:t>$esc_txt</a:t></a:r>};
            }
            $p_xml .= qq{<a:p><a:pPr algn="$algn"/>$runs_xml</a:p>};
        }

        my $x_emu = $tx->($el->{x});
        my $y_emu = $ty->($el->{y});
        my $w_emu = $ts->($el->{w} // 20); $w_emu = 12700 if $w_emu < 12700;
        my $h_emu = $ts->($el->{h} // 12); $h_emu = 12700 if $h_emu < 12700;
        my $rot   = rot_attr($el->{rotation});
        my $id    = ++$ctx->{shape_id};
        $ctx->{elem_count}++;

        return qq{<p:sp>}
             . qq{<p:nvSpPr><p:cNvPr id="$id" name="TextBox $id"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>}
             . qq{<p:spPr><a:xfrm$rot><a:off x="$x_emu" y="$y_emu"/><a:ext cx="$w_emu" cy="$h_emu"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/><a:ln><a:noFill/></a:ln></p:spPr>}
             . qq{<p:txBody><a:bodyPr wrap="$wrap" lIns="0" tIns="0" rIns="0" bIns="0" rtlCol="0" anchor="$anchor"/><a:lstStyle/>$p_xml</p:txBody>}
             . qq{</p:sp>};
    }

    if ($type eq 'image' || $type eq 'fallback') {
        my $w_pt = $el->{w} // 0;
        my $h_pt = $el->{h} // 0;
        return '' if $w_pt <= 0 || $h_pt <= 0;

        my ($bytes, $ext);
        my $descr = '';
        if ($type eq 'fallback') {
            my $reason = $el->{reason} // 'effect';
            my $desc   = $el->{desc}   // 'node';
            $descr = "fallback: $desc ($reason)";
            if (defined($el->{png_base64}) && $el->{png_base64} ne '') {
                my $b64 = $el->{png_base64};
                $b64 =~ s/\Adata:image\/[a-z0-9+.-]+;base64,//i;
                $b64 =~ s/\s+//g;
                $bytes = decode_base64($b64);
                $ext   = 'png';
                $ctx->{fallback_count}++;
                push @{ $ctx->{fallback_logs} }, "fallback: $desc ($reason) -> $ctx->{raster_scale}x transparent PNG";
            } elsif ($ctx->{strict_vector}) {
                $ctx->{fallback_count}++;
                push @{ $ctx->{fallback_logs} }, "fallback: $desc ($reason) -> skipped (--strict-vector)";
                return '';
            } elsif (defined($el->{html}) && $el->{html} ne '') {
                my $tmp_dir  = $ctx->{tmp_dir};
                my $fb_idx   = ++$ctx->{fb_seq};
                my $fb_html  = join_path($tmp_dir, "fb_${fb_idx}.html");
                my $fb_png   = join_path($tmp_dir, "fb_${fb_idx}.png");
                my $snippet  = $el->{html};
                if ($ctx->{font_css} && $ctx->{font_css} ne '') {
                    if ($snippet =~ s/(<head\b[^>]*>)/$1$ctx->{font_css}/i) {
                        # injected
                    } else {
                        $snippet = $ctx->{font_css} . $snippet;
                    }
                }
                write_text($fb_html, $snippet);
                my $win_w = ceil($w_pt * (96.0 / 72.0));
                my $win_h = ceil($h_pt * (96.0 / 72.0));
                my $chrome = $ctx->{get_chrome}->();
                run_chrome_screenshot_transparent($chrome, $fb_html, $fb_png, $win_w, $win_h, $ctx->{raster_scale});
                $bytes = safe_read_bytes($fb_png);
                $ext   = 'png';
                $ctx->{fallback_count}++;
                push @{ $ctx->{fallback_logs} }, "fallback: $desc ($reason) -> $ctx->{raster_scale}x transparent PNG";
            } else {
                return '';
            }
        } else {
            ($bytes, $ext) = load_image_src_bytes($el->{src}, $ctx->{src_dir});
            return '' unless defined($bytes) && length($bytes) > 0;
        }

        my $rid   = register_media_blob($ctx, $bytes, $ext);
        my $x_emu = $tx->($el->{x});
        my $y_emu = $ty->($el->{y});
        my $w_emu = $ts->($w_pt); $w_emu = 12700 if $w_emu < 12700;
        my $h_emu = $ts->($h_pt); $h_emu = 12700 if $h_emu < 12700;
        my $rot   = rot_attr($el->{rotation});
        my $op    = clamp_num($el->{opacity} // 1.0, 0.0, 1.0);
        my $blip_inner = ($op < 0.999)
            ? sprintf('<a:alphaModFix amt="%d"/>', int($op * 100000 + 0.5))
            : '';
        my $id = ++$ctx->{shape_id};
        $ctx->{elem_count}++;
        my $descr_attr = $descr ne '' ? (' descr="' . xml_escape($descr) . '"') : '';
        my $name = $type eq 'fallback' ? "Fallback $id" : "Picture $id";

        return qq{<p:pic>}
             . qq{<p:nvPicPr><p:cNvPr id="$id" name="$name"$descr_attr/><p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr>}
             . qq{<p:blipFill><a:blip r:embed="$rid">$blip_inner</a:blip><a:stretch><a:fillRect/></a:stretch></p:blipFill>}
             . qq{<p:spPr><a:xfrm$rot><a:off x="$x_emu" y="$y_emu"/><a:ext cx="$w_emu" cy="$h_emu"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>}
             . qq{</p:pic>};
    }

    return '';
}

sub build_ooxml_package_files {
    my ($scene, %opts) = @_;
    my $slide_size = $opts{slide_size} // 'paper';
    my $src_w_pt   = ($scene->{width_pt}  && $scene->{width_pt}  > 0) ? ($scene->{width_pt}  + 0.0) : 480.0;
    my $src_h_pt   = ($scene->{height_pt} && $scene->{height_pt} > 0) ? ($scene->{height_pt} + 0.0) : 300.0;

    my ($slide_w_emu, $slide_h_emu, $slide_type, $slide_w_pt, $slide_h_pt, $scale, $off_x, $off_y);
    if ($slide_size eq '16x9') {
        $slide_w_emu = $CFG{slide_16x9_w_emu};
        $slide_h_emu = $CFG{slide_16x9_h_emu};
        $slide_type  = 'screen16x9';
        $slide_w_pt  = $slide_w_emu / $CFG{emu_per_pt};
        $slide_h_pt  = $slide_h_emu / $CFG{emu_per_pt};
        my $m        = $CFG{slide_16x9_margin};
        my $avail_w  = $slide_w_pt * (1.0 - 2.0 * $m);
        my $avail_h  = $slide_h_pt * (1.0 - 2.0 * $m);
        my $sx       = $avail_w / $src_w_pt;
        my $sy       = $avail_h / $src_h_pt;
        $scale       = $sx < $sy ? $sx : $sy;
        $off_x       = ($slide_w_pt - $src_w_pt * $scale) / 2.0;
        $off_y       = ($slide_h_pt - $src_h_pt * $scale) / 2.0;
    } else {
        my $raw_w_emu = pt_to_emu($src_w_pt);
        my $raw_h_emu = pt_to_emu($src_h_pt);
        $slide_w_emu  = clamp_num($raw_w_emu, $CFG{slide_min_emu}, $CFG{slide_max_emu});
        $slide_h_emu  = clamp_num($raw_h_emu, $CFG{slide_min_emu}, $CFG{slide_max_emu});
        $slide_w_pt   = $slide_w_emu / $CFG{emu_per_pt};
        $slide_h_pt   = $slide_h_emu / $CFG{emu_per_pt};
        $slide_type   = 'custom';
        if ($src_w_pt > $slide_w_pt || $src_h_pt > $slide_h_pt) {
            my $sx = $slide_w_pt / $src_w_pt;
            my $sy = $slide_h_pt / $src_h_pt;
            $scale = $sx < $sy ? $sx : $sy;
        } else {
            $scale = 1.0;
        }
        $off_x = ($slide_w_pt - $src_w_pt * $scale) / 2.0;
        $off_y = ($slide_h_pt - $src_h_pt * $scale) / 2.0;
    }

    my %used_fonts;
    if (ref($scene->{fonts}) eq 'ARRAY') {
        for my $f (@{ $scene->{fonts} }) {
            $used_fonts{$f} = 1 if defined($f) && $f ne '';
        }
    }

    my $ctx = {
        scale          => $scale,
        off_x          => $off_x,
        off_y          => $off_y,
        flat           => $opts{flat} ? 1 : 0,
        strict_vector  => $opts{strict_vector} ? 1 : 0,
        raster_scale   => $opts{raster_scale} // $CFG{default_scale},
        src_dir        => $opts{src_dir},
        tmp_dir        => $opts{tmp_dir},
        font_css       => $opts{font_css} // '',
        get_chrome     => $opts{get_chrome},
        shape_id       => 1,   # id=1 reserved for root spTree group
        rel_seq        => 2,   # rId1=slideLayout1, rId2=notesSlide1
        media_seq      => 0,
        fb_seq         => 0,
        media_list     => [],
        media_by_sha   => {},
        used_fonts     => \%used_fonts,
        elem_count     => 0,
        group_count    => 0,
        fallback_count => 0,
        fallback_logs  => [],
    };

    my $shapes_xml = '';
    my $elements = ref($scene->{elements}) eq 'ARRAY' ? $scene->{elements} : [];
    for my $el (@$elements) {
        $shapes_xml .= render_element_xml($el, $ctx);
    }

    my ($bg_hex, $bg_op) = parse_color_hex($scene->{background} // '#FFFFFF', 1.0);
    my $bg_xml = defined($bg_hex)
        ? '<p:bg><p:bgPr><a:solidFill>' . xml_srgb_clr($bg_hex, $bg_op) . '</a:solidFill><a:effectLst/></p:bgPr></p:bg>'
        : '';

    my $slide1_xml = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">}
        . qq{<p:cSld>$bg_xml<p:spTree>}
        . qq{<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>}
        . qq{<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>}
        . $shapes_xml
        . qq{</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>};

    my $slide1_rels = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">}
        . qq{<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>}
        . qq{<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide" Target="../notesSlides/notesSlide1.xml"/>};
    for my $m (@{ $ctx->{media_list} }) {
        $slide1_rels .= qq{<Relationship Id="$m->{rid}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="$m->{rel}"/>};
    }
    $slide1_rels .= '</Relationships>';

    my $notes_text = $opts{notes_text} // '[Sources]';
    my $notes_p_xml = '';
    for my $line (split_lines($notes_text)) {
        my $esc = xml_escape($line);
        $notes_p_xml .= qq{<a:p><a:r><a:rPr lang="en-US" dirty="0"/><a:t>$esc</a:t></a:r></a:p>};
    }
    $notes_p_xml = '<a:p><a:endParaRPr lang="en-US"/></a:p>' if $notes_p_xml eq '';

    my $notes_slide1_xml = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<p:notes xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">}
        . qq{<p:cSld><p:spTree>}
        . qq{<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>}
        . qq{<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>}
        . qq{<p:sp><p:nvSpPr><p:cNvPr id="2" name="Slide Image Placeholder 1"/><p:cNvSpPr><a:spLocks noGrp="1" noRot="1" noChangeAspect="1"/></p:cNvSpPr><p:nvPr><p:ph type="sldImg"/></p:nvPr></p:nvSpPr><p:spPr/></p:sp>}
        . qq{<p:sp><p:nvSpPr><p:cNvPr id="3" name="Notes Placeholder 2"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/>$notes_p_xml</p:txBody></p:sp>}
        . qq{</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:notes>};

    my $notes_slide1_rels = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">}
        . qq{<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesMaster" Target="../notesMasters/notesMaster1.xml"/>}
        . qq{<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="../slides/slide1.xml"/>}
        . qq{</Relationships>};

    my $notes_master1_xml = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<p:notesMaster xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">}
        . qq{<p:cSld><p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg><p:spTree>}
        . qq{<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>}
        . qq{<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>}
        . qq{<p:sp><p:nvSpPr><p:cNvPr id="2" name="Slide Image Placeholder 1"/><p:cNvSpPr><a:spLocks noGrp="1" noRot="1" noChangeAspect="1"/></p:cNvSpPr><p:nvPr><p:ph type="sldImg"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x="685800" y="1143000"/><a:ext cx="5486400" cy="3086100"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:sp>}
        . qq{<p:sp><p:nvSpPr><p:cNvPr id="3" name="Notes Placeholder 2"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x="685800" y="4572000"/><a:ext cx="5486400" cy="3657600"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:endParaRPr lang="en-US"/></a:p></p:txBody></p:sp>}
        . qq{</p:spTree></p:cSld><p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>}
        . qq{<p:notesStyle><a:lvl1pPr marL="0" algn="l"><a:defRPr sz="1200"/></a:lvl1pPr></p:notesStyle></p:notesMaster>};

    my $notes_master1_rels = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">}
        . qq{<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/>}
        . qq{</Relationships>};

    my $slide_layout1_xml = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<p:sldLayout xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" type="blank" preserve="1">}
        . qq{<p:cSld name="Blank"><p:spTree>}
        . qq{<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>}
        . qq{<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>}
        . qq{</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>};

    my $slide_layout1_rels = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">}
        . qq{<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/>}
        . qq{</Relationships>};

    my $slide_master1_xml = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<p:sldMaster xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">}
        . qq{<p:cSld><p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg><p:spTree>}
        . qq{<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>}
        . qq{<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>}
        . qq{</p:spTree></p:cSld>}
        . qq{<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>}
        . qq{<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>}
        . qq{<p:txStyles><p:titleStyle><a:lvl1pPr algn="l"><a:defRPr sz="2400"/></a:lvl1pPr></p:titleStyle><p:bodyStyle><a:lvl1pPr algn="l"><a:defRPr sz="1400"/></a:lvl1pPr></p:bodyStyle><p:otherStyle><a:defPPr><a:defRPr lang="en-US"/></a:defPPr></p:otherStyle></p:txStyles>}
        . qq{</p:sldMaster>};

    my $slide_master1_rels = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">}
        . qq{<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>}
        . qq{<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/>}
        . qq{</Relationships>};

    my $theme1_xml = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="STAGE Theme">}
        . qq{<a:themeElements>}
        . qq{<a:clrScheme name="STAGE">}
        . qq{<a:dk1><a:srgbClr val="1C1917"/></a:dk1><a:lt1><a:srgbClr val="FFFFFF"/></a:lt1>}
        . qq{<a:dk2><a:srgbClr val="44403C"/></a:dk2><a:lt2><a:srgbClr val="F5F4F0"/></a:lt2>}
        . qq{<a:accent1><a:srgbClr val="1E4B7A"/></a:accent1><a:accent2><a:srgbClr val="9A4A2E"/></a:accent2>}
        . qq{<a:accent3><a:srgbClr val="4A7096"/></a:accent3><a:accent4><a:srgbClr val="78716C"/></a:accent4>}
        . qq{<a:accent5><a:srgbClr val="2F6F5E"/></a:accent5><a:accent6><a:srgbClr val="B47B2B"/></a:accent6>}
        . qq{<a:hlink><a:srgbClr val="1E4B7A"/></a:hlink><a:folHlink><a:srgbClr val="57534E"/></a:folHlink>}
        . qq{</a:clrScheme>}
        . qq{<a:fontScheme name="STAGE">}
        . qq{<a:majorFont><a:latin typeface="Helvetica Neue"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont>}
        . qq{<a:minorFont><a:latin typeface="Charter"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont>}
        . qq{</a:fontScheme>}
        . qq{<a:fmtScheme name="STAGE">}
        . qq{<a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst>}
        . qq{<a:lnStyleLst><a:ln w="9525"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="19050"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="25400"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst>}
        . qq{<a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>}
        . qq{<a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst>}
        . qq{</a:fmtScheme>}
        . qq{</a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>};

    my $pres_xml = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" saveSubsetFonts="1">}
        . qq{<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>}
        . qq{<p:notesMasterIdLst><p:notesMasterId r:id="rId2"/></p:notesMasterIdLst>}
        . qq{<p:sldIdLst><p:sldId id="256" r:id="rId3"/></p:sldIdLst>}
        . qq{<p:sldSz cx="$slide_w_emu" cy="$slide_h_emu" type="$slide_type"/>}
        . qq{<p:notesSz cx="6858000" cy="9144000"/>}
        . qq{<p:defaultTextStyle><a:defPPr><a:defRPr lang="en-US"/></a:defPPr></p:defaultTextStyle>}
        . qq{</p:presentation>};

    my $pres_rels = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">}
        . qq{<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/>}
        . qq{<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesMaster" Target="notesMasters/notesMaster1.xml"/>}
        . qq{<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide1.xml"/>}
        . qq{<Relationship Id="rId4" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/presProps" Target="presProps.xml"/>}
        . qq{<Relationship Id="rId5" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/viewProps" Target="viewProps.xml"/>}
        . qq{<Relationship Id="rId6" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/tableStyles" Target="tableStyles.xml"/>}
        . qq{<Relationship Id="rId7" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="theme/theme1.xml"/>}
        . qq{</Relationships>};

    my $pres_props_xml = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<p:presentationPr xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"/>};

    my $view_props_xml = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<p:viewPr xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:normalViewPr><p:restoredLeft sz="15620"/><p:restoredTop sz="94660"/></p:normalViewPr><p:slideViewPr><p:cSldViewPr><p:cViewPr varScale="1"><p:scale><a:sx n="100" d="100"/><a:sy n="100" d="100"/></p:scale><p:origin x="0" y="0"/></p:cViewPr></p:cSldViewPr></p:slideViewPr><p:gridSpacing cx="72008" cy="72008"/></p:viewPr>};

    my $table_styles_xml = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<a:tblStyleLst xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" def="{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}"/>};

    # Strict ANON hygiene: empty dc:creator and cp:lastModifiedBy
    my $iso_now = strftime('%Y-%m-%dT%H:%M:%SZ', gmtime());
    my $core_xml = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">}
        . qq{<dc:title></dc:title><dc:creator/><cp:lastModifiedBy/><cp:revision>1</cp:revision>}
        . qq{<dcterms:created xsi:type="dcterms:W3CDTF">$iso_now</dcterms:created>}
        . qq{<dcterms:modified xsi:type="dcterms:W3CDTF">$iso_now</dcterms:modified>}
        . qq{</cp:coreProperties>};

    my $pres_fmt = $slide_size eq '16x9' ? 'On-screen Show (16:9)' : 'Custom';
    my $app_xml = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">}
        . qq{<Application>STAGE OOXML</Application><PresentationFormat>$pres_fmt</PresentationFormat><Slides>1</Slides><Notes>1</Notes><HiddenSlides>0</HiddenSlides><ScaleCrop>false</ScaleCrop><LinksUpToDate>false</LinksUpToDate><SharedDoc>false</SharedDoc><HyperlinksChanged>false</HyperlinksChanged>}
        . qq{</Properties>};

    my $root_rels = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">}
        . qq{<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>}
        . qq{<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>}
        . qq{<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>}
        . qq{</Relationships>};

    my $content_types = qq{<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n}
        . qq{<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">}
        . qq{<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>}
        . qq{<Default Extension="xml" ContentType="application/xml"/>}
        . qq{<Default Extension="png" ContentType="image/png"/>}
        . qq{<Default Extension="jpg" ContentType="image/jpeg"/>}
        . qq{<Default Extension="jpeg" ContentType="image/jpeg"/>}
        . qq{<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>}
        . qq{<Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/>}
        . qq{<Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/>}
        . qq{<Override PartName="/ppt/slides/slide1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>}
        . qq{<Override PartName="/ppt/notesMasters/notesMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.notesMaster+xml"/>}
        . qq{<Override PartName="/ppt/notesSlides/notesSlide1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml"/>}
        . qq{<Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>}
        . qq{<Override PartName="/ppt/presProps.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presProps+xml"/>}
        . qq{<Override PartName="/ppt/viewProps.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.viewProps+xml"/>}
        . qq{<Override PartName="/ppt/tableStyles.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.tableStyles+xml"/>}
        . qq{<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>}
        . qq{<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>}
        . qq{</Types>};

    my @entries = (
        [ '[Content_Types].xml',                        encode('UTF-8', $content_types),      ZIP_CM_DEFLATE ],
        [ '_rels/.rels',                                encode('UTF-8', $root_rels),          ZIP_CM_DEFLATE ],
        [ 'docProps/core.xml',                          encode('UTF-8', $core_xml),           ZIP_CM_DEFLATE ],
        [ 'docProps/app.xml',                           encode('UTF-8', $app_xml),            ZIP_CM_DEFLATE ],
        [ 'ppt/presentation.xml',                       encode('UTF-8', $pres_xml),           ZIP_CM_DEFLATE ],
        [ 'ppt/_rels/presentation.xml.rels',            encode('UTF-8', $pres_rels),          ZIP_CM_DEFLATE ],
        [ 'ppt/presProps.xml',                          encode('UTF-8', $pres_props_xml),     ZIP_CM_DEFLATE ],
        [ 'ppt/viewProps.xml',                          encode('UTF-8', $view_props_xml),     ZIP_CM_DEFLATE ],
        [ 'ppt/tableStyles.xml',                        encode('UTF-8', $table_styles_xml),   ZIP_CM_DEFLATE ],
        [ 'ppt/theme/theme1.xml',                       encode('UTF-8', $theme1_xml),         ZIP_CM_DEFLATE ],
        [ 'ppt/slideMasters/slideMaster1.xml',          encode('UTF-8', $slide_master1_xml),  ZIP_CM_DEFLATE ],
        [ 'ppt/slideMasters/_rels/slideMaster1.xml.rels', encode('UTF-8', $slide_master1_rels), ZIP_CM_DEFLATE ],
        [ 'ppt/slideLayouts/slideLayout1.xml',          encode('UTF-8', $slide_layout1_xml),  ZIP_CM_DEFLATE ],
        [ 'ppt/slideLayouts/_rels/slideLayout1.xml.rels', encode('UTF-8', $slide_layout1_rels), ZIP_CM_DEFLATE ],
        [ 'ppt/notesMasters/notesMaster1.xml',          encode('UTF-8', $notes_master1_xml),  ZIP_CM_DEFLATE ],
        [ 'ppt/notesMasters/_rels/notesMaster1.xml.rels', encode('UTF-8', $notes_master1_rels), ZIP_CM_DEFLATE ],
        [ 'ppt/notesSlides/notesSlide1.xml',            encode('UTF-8', $notes_slide1_xml),   ZIP_CM_DEFLATE ],
        [ 'ppt/notesSlides/_rels/notesSlide1.xml.rels', encode('UTF-8', $notes_slide1_rels),  ZIP_CM_DEFLATE ],
        [ 'ppt/slides/slide1.xml',                      encode('UTF-8', $slide1_xml),         ZIP_CM_DEFLATE ],
        [ 'ppt/slides/_rels/slide1.xml.rels',           encode('UTF-8', $slide1_rels),        ZIP_CM_DEFLATE ],
    );

    for my $m (@{ $ctx->{media_list} }) {
        push @entries, [ $m->{name}, $m->{bytes}, ZIP_CM_STORE ];
    }

    return (
        \@entries,
        {
            slide_w_pt     => $slide_w_pt,
            slide_h_pt     => $slide_h_pt,
            elem_count     => $ctx->{elem_count},
            group_count    => $ctx->{group_count},
            fallback_count => $ctx->{fallback_count},
            fallback_logs  => $ctx->{fallback_logs},
            fonts_used     => [ sort keys %{ $ctx->{used_fonts} } ],
        }
    );
}

sub write_pptx_zip {
    my ($out_path, $entries) = @_;
    die "cannot create empty PPTX archive\n" unless @$entries;
    my $parent = dirname(fs_path($out_path));
    make_path($parent) unless -d $parent;
    my $out_fs = fs_path($out_path);

    my $z = IO::Compress::Zip->new(
        $out_fs,
        Name   => $entries->[0][0],
        Method => $entries->[0][2],
    ) or die "cannot create PPTX zip $out_path: $ZipError\n";
    $z->print($entries->[0][1]) or die "zip write failed for $entries->[0][0]: $ZipError\n";

    for my $i (1 .. $#$entries) {
        $z->newStream(
            Name   => $entries->[$i][0],
            Method => $entries->[$i][2],
        ) or die "zip newStream failed for $entries->[$i][0]: $ZipError\n";
        $z->print($entries->[$i][1]) or die "zip write failed for $entries->[$i][0]: $ZipError\n";
    }
    $z->close() or die "zip close failed for $out_path: $ZipError\n";
}

# ==============================================================================
# Subcommand 1: export
# ==============================================================================
sub cmd_export {
    my (@argv) = @_;
    my @fonts_cli;
    my (
        $slide_size, $scale, $flat, $strict_vector, $source_for_hash,
        $sources_md, $render_yml, $anon, $json_dump, $from_scene_json, $help
    ) = ('paper', $CFG{default_scale}, 0, 0, undef, undef, undef, 0, undef, undef, 0);

    my $ok = GetOptionsFromArray(
        \@argv,
        'h|help'            => \$help,
        'fonts=s@'          => \@fonts_cli,
        'slide-size=s'      => \$slide_size,
        'scale=f'           => \$scale,
        'flat'              => \$flat,
        'strict-vector'     => \$strict_vector,
        'source-for-hash=s' => \$source_for_hash,
        'sources-md=s'      => \$sources_md,
        'render-yml=s'      => \$render_yml,
        'anon'              => \$anon,
        'json-dump=s'       => \$json_dump,
        'from-scene-json=s' => \$from_scene_json,
    );
    if (!$ok || $help) {
        my $fh = $help ? \*STDOUT : \*STDERR;
        print {$fh} "usage: $CFG{prog_name} export <src.html|src.svg> <out.pptx> [--fonts DIR ...] [--slide-size paper|16x9] [--scale 3] [--flat] [--strict-vector] [--source-for-hash PATH] [--sources-md PATH] [--render-yml PATH] [--anon] [--json-dump PATH] [--from-scene-json PATH]\n";
        return $help ? 0 : 1;
    }
    die "export requires <src.html|src.svg> <out.pptx>\n" if @argv != 2;

    $slide_size = lc(trim($slide_size));
    die "invalid --slide-size '$slide_size' (use 'paper' or '16x9')\n"
        unless $slide_size eq 'paper' || $slide_size eq '16x9';
    die "--scale must be > 0\n" unless defined($scale) && $scale > 0;

    my $src_abs     = ensure_regular_file($argv[0]);
    my $out_abs     = abs_path_maybe($argv[1]);
    my $root        = find_repo_root($src_abs);
    my $src_dir     = dirname($src_abs);
    my $src_base    = basename($src_abs);
    (my $src_stem   = $src_base) =~ s/\.(?:html|htm|svg)\z//i;

    my $hash_src_abs = defined($source_for_hash) && $source_for_hash ne ''
        ? ensure_regular_file($source_for_hash)
        : $src_abs;
    my $sources_md_abs = defined($sources_md) && $sources_md ne ''
        ? ensure_regular_file($sources_md)
        : undef;

    # Guardrail: refuse writing 16x9 metadata into manus/figs/srcs/*.render.yml
    if (defined $render_yml && $render_yml ne '' && $slide_size eq '16x9') {
        my $ry_abs = abs_path_maybe($render_yml);
        my $ry_rel = rel_to_root($ry_abs, $root);
        my $srcs_pfx = "$CFG{srcs_dir}/";
        if ($render_yml =~ m{(?:\A|/)\Q$CFG{srcs_dir}\E/} || (defined($ry_rel) && index($ry_rel, $srcs_pfx) == 0)) {
            die "refusing to write --render-yml under $CFG{srcs_dir}/ in --slide-size 16x9 mode (16:9 exports are presentation-only)\n";
        }
    }

    # Collect font directories in ascending precedence order (matches fig_render.pl)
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

    my ($font_css, $injected_families) = build_font_face_css(@font_dirs);
    my $chrome_cached;
    my $get_chrome = sub {
        return $chrome_cached if defined $chrome_cached;
        $chrome_cached = resolve_chrome($root);
        die "No Chrome or Chromium found. Install one, or set CHROME in environment or .env.\n"
            unless defined $chrome_cached;
        return $chrome_cached;
    };

    my $scene;
    if (defined $from_scene_json && $from_scene_json ne '') {
        my $json_text = safe_read_text(ensure_regular_file($from_scene_json));
        $scene = eval { JSON::PP->new->utf8(0)->decode($json_text) };
        die "invalid --from-scene-json ($from_scene_json): $@\n" if $@ || ref($scene) ne 'HASH';
    } else {
        my $raw_src = safe_read_text($src_abs);
        my $html_text = ($src_abs =~ /\.svg\z/i) ? wrap_svg_in_html($raw_src) : $raw_src;
        my ($pg_w, $pg_h) = detect_page_size_pt_from_html($html_text);
        my $win_w = defined($pg_w) ? ceil($pg_w * (96.0 / 72.0)) : 1200;
        my $win_h = defined($pg_h) ? ceil($pg_h * (96.0 / 72.0)) : 800;

        my $injected = $html_text;
        if ($font_css ne '') {
            if ($injected =~ s/(<head\b[^>]*>)/$1$font_css/i) {
                # injected after <head>
            } else {
                $injected = $font_css . $injected;
            }
        }
        my $extractor_js = build_scene_extractor_script();
        if ($injected =~ s/(<\/body\s*>)/$extractor_js$1/i) {
            # injected before </body>
        } else {
            $injected .= $extractor_js;
        }

        my $tmp_html = join_path($src_dir, ".$src_stem.pptx_tmp.$$.html");
        push @CLEANUP_FILES, $tmp_html;
        write_text($tmp_html, $injected);

        my $chrome_bin = $get_chrome->();
        my $dom_out;
        my $dump_ok = eval {
            $dom_out = run_chrome_dump_dom($chrome_bin, $tmp_html, $win_w, $win_h);
            1;
        };
        my $dump_err = $@;
        unlink fs_path($tmp_html) if -e fs_path($tmp_html);
        die $dump_err unless $dump_ok;

        my $json_payload;
        if ($dom_out =~ /<script\b[^>]*\bid=["']stage-pptx-scene["'][^>]*>(.*?)<\/script>/is) {
            $json_payload = $1;
        }
        die "Chrome --dump-dom did not emit <script id=\"stage-pptx-scene\"> JSON payload\n"
            unless defined($json_payload) && trim($json_payload) ne '';

        $scene = eval { JSON::PP->new->utf8(0)->decode($json_payload) };
        die "failed to decode extracted scene JSON: $@\n" if $@ || ref($scene) ne 'HASH';
    }

    if (defined $json_dump && $json_dump ne '') {
        my $pretty = JSON::PP->new->utf8(0)->pretty(1)->canonical(1)->encode($scene);
        write_text(abs_path_maybe($json_dump), $pretty);
    }

    my $notes_text = collect_speaker_notes_sources(
        src             => $src_abs,
        source_for_hash => ($hash_src_abs ne $src_abs ? $hash_src_abs : undef),
        sources_md      => $sources_md_abs,
    );

    my $tmp_dir = dec_utf8(tempdir('stage-pptx-build-XXXXXX', TMPDIR => 1, CLEANUP => 1));
    my ($entries, $stats) = build_ooxml_package_files(
        $scene,
        slide_size    => $slide_size,
        flat          => $flat,
        strict_vector => $strict_vector,
        raster_scale  => $scale,
        src_dir       => $src_dir,
        tmp_dir       => $tmp_dir,
        font_css      => $font_css,
        get_chrome    => $get_chrome,
        notes_text    => $notes_text,
        anon          => $anon,
    );

    write_pptx_zip($out_abs, $entries);

    if (defined $render_yml && $render_yml ne '') {
        my $ry_abs = abs_path_maybe($render_yml);
        my ($order, $kv) = ([], {});
        if (-f fs_path($ry_abs)) {
            ($order, $kv) = parse_flat_yml_ordered(safe_read_text($ry_abs));
        }
        my %updates = (
            pptx_source_sha256 => sha256_file($hash_src_abs),
            pptx_sha256        => sha256_file($out_abs),
            pptx_renderer      => $CFG{pptx_renderer},
            pptx_exported      => strftime('%Y-%m-%d', localtime()),
        );
        for my $k (qw(pptx_source_sha256 pptx_sha256 pptx_renderer pptx_exported)) {
            push @$order, $k unless exists $kv->{$k};
            $kv->{$k} = $updates{$k};
        }
        write_text($ry_abs, format_flat_yml_ordered($order, $kv));
    }

    printf "exported: %s (%.2f x %.2f pt, %d element(s), %d group(s), %d fallback(s))\n",
        $out_abs, $stats->{slide_w_pt}, $stats->{slide_h_pt},
        $stats->{elem_count}, $stats->{group_count}, $stats->{fallback_count};
    if (@{ $stats->{fonts_used} }) {
        print 'fonts used: ' . join(', ', @{ $stats->{fonts_used} }) . "\n";
    }
    if (@$injected_families) {
        print 'fonts injected: ' . join(', ', @$injected_families) . "\n";
    }
    for my $flog (@{ $stats->{fallback_logs} }) {
        print "$flog\n";
    }
    return 0;
}

# ==============================================================================
# Subcommand 2: to-pdf
# ==============================================================================
sub cmd_to_pdf {
    my (@argv) = @_;
    my (
        $soffice_cli, $external_pdf, $scale, $no_png,
        $render_yml, $width_opt, $superseded_source, $help
    ) = (undef, undef, $CFG{default_scale}, 0, undef, undef, undef, 0);

    my $ok = GetOptionsFromArray(
        \@argv,
        'h|help'              => \$help,
        'soffice=s'           => \$soffice_cli,
        'external-pdf=s'      => \$external_pdf,
        'scale=f'             => \$scale,
        'no-png'              => \$no_png,
        'render-yml=s'        => \$render_yml,
        'width=f'             => \$width_opt,
        'superseded-source=s' => \$superseded_source,
    );
    if (!$ok || $help) {
        my $fh = $help ? \*STDOUT : \*STDERR;
        print {$fh} "usage: $CFG{prog_name} to-pdf <src.pptx> [out.pdf] [--soffice PATH] [--external-pdf PATH] [--scale 3] [--no-png] [--render-yml PATH] [--width PT] [--superseded-source PATH]\n";
        return $help ? 0 : 1;
    }
    die "to-pdf requires <src.pptx> [out.pdf]\n" if @argv < 1 || @argv > 2;

    my $src_abs = ensure_regular_file($argv[0]);
    my $out_pdf = defined($argv[1]) ? $argv[1] : do {
        my $p = $src_abs;
        $p =~ s/\.pptx\z//i;
        "$p.pdf";
    };
    my $out_pdf_abs = abs_path_maybe($out_pdf);
    my $root        = find_repo_root($src_abs);

    my $sup_abs;
    if (defined $superseded_source && $superseded_source ne '') {
        $sup_abs = ensure_regular_file($superseded_source);
    }

    my ($renderer, $info);

    if (defined $external_pdf && $external_pdf ne '') {
        my $ext_abs = ensure_regular_file($external_pdf);
        $info = query_pdfinfo_summary($ext_abs);
        if (defined($info) && defined($info->{pages}) && $info->{pages} != 1) {
            die "external PDF must have exactly 1 page (found $info->{pages} pages): $external_pdf\n";
        }
        make_path(dirname(fs_path($out_pdf_abs))) unless -d dirname(fs_path($out_pdf_abs));
        if ($ext_abs ne $out_pdf_abs) {
            write_bytes($out_pdf_abs, safe_read_bytes($ext_abs));
        }
        $renderer = 'external-pptx-export';
    } else {
        my $soffice_bin = resolve_soffice($root, $soffice_cli);
        if (!defined $soffice_bin) {
            print "DEGRADED: LibreOffice 'soffice' not found (checked --soffice, SOFFICE env/.env, PATH, and standard paths).\n";
            print "  Option 1 (PowerPoint / Keynote export): export a single-page PDF from $src_abs, then run:\n";
            print "    perl .agents/skills/stage-figs-designer/scripts/$CFG{prog_name} to-pdf \"$argv[0]\" \"$out_pdf\" --external-pdf /path/to/exported.pdf"
                . (defined($render_yml) ? " --render-yml \"$render_yml\"" : '')
                . (defined($superseded_source) ? " --superseded-source \"$superseded_source\"" : '')
                . "\n";
            print "  Option 2 (LibreOffice): install LibreOffice and set SOFFICE=/path/to/soffice in .env (or add soffice to PATH), then re-run.\n";
            return 2;
        }

        my $tmp     = dec_utf8(tempdir('stage-soffice-XXXXXX', TMPDIR => 1, CLEANUP => 1));
        my $profile = join_path($tmp, 'lo_profile');
        my $outdir  = join_path($tmp, 'out');
        make_path(fs_path($profile));
        make_path(fs_path($outdir));

        my @cmd = (
            $soffice_bin,
            '-env:UserInstallation=' . path_to_file_uri($profile),
            '--headless',
            '--norestore',
            '--nofirststartwizard',
            '--convert-to', 'pdf',
            '--outdir', $outdir,
            $src_abs,
        );
        my ($rc, $out, $err) = run_cmd(\@cmd, timeout => 120);
        if ($rc != 0) {
            die "soffice PDF conversion failed (exit $rc): " . trim($err || $out) . "\n";
        }

        my $stem = basename($src_abs);
        $stem =~ s/\.pptx\z//i;
        my $cand_pdf = join_path($outdir, "$stem.pdf");
        if (!-f fs_path($cand_pdf)) {
            opendir(my $dh, fs_path($outdir)) or die "cannot read $outdir: $!\n";
            my @pdfs = sort grep { /\.pdf\z/i } map { dec_utf8($_) } readdir($dh);
            closedir($dh);
            die "soffice exited 0 but produced no PDF in $outdir\n" unless @pdfs;
            $cand_pdf = join_path($outdir, $pdfs[0]);
        }

        $info = query_pdfinfo_summary($cand_pdf);
        if (defined($info) && defined($info->{pages}) && $info->{pages} != 1) {
            die "converted PDF must have exactly 1 page (found $info->{pages} pages): $src_abs\n";
        }
        make_path(dirname(fs_path($out_pdf_abs))) unless -d dirname(fs_path($out_pdf_abs));
        write_bytes($out_pdf_abs, safe_read_bytes($cand_pdf));
        $renderer = 'soffice-headless';
    }

    my $png_note = '';
    if (!$no_png) {
        my $png_path = $out_pdf_abs;
        $png_path =~ s/\.pdf\z//i;
        $png_path .= '.png';
        my $dpi = int(72.0 * $scale + 0.5);
        my ($ok_png, $detail) = pdf_to_png_page($out_pdf_abs, $png_path, $dpi, 1);
        $png_note = $ok_png ? " | png: $detail (${dpi} DPI)" : " | DEGRADED: $detail";
    }

    if (defined $render_yml && $render_yml ne '') {
        my $ry_abs = abs_path_maybe($render_yml);
        my $prev_target_w;
        if (-f fs_path($ry_abs)) {
            my (undef, $old_kv) = parse_flat_yml_ordered(safe_read_text($ry_abs));
            $prev_target_w = $old_kv->{target_width_pt}
                if defined($old_kv->{target_width_pt}) && $old_kv->{target_width_pt} =~ /\A[0-9]+(?:\.[0-9]+)?\z/;
        }

        my @order = qw(source_sha256 output_sha256 renderer rendered);
        my %kv = (
            source_sha256 => sha256_file($src_abs),
            output_sha256 => sha256_file($out_pdf_abs),
            renderer      => $renderer,
            rendered      => strftime('%Y-%m-%d', localtime()),
        );

        my $tw = defined($width_opt) ? sprintf('%.2f', $width_opt)
               : defined($prev_target_w) ? $prev_target_w
               : (defined($info) && defined($info->{width})) ? sprintf('%.2f', $info->{width})
               : undef;
        if (defined $tw) {
            push @order, 'target_width_pt';
            $kv{target_width_pt} = $tw;
        }
        if (defined $sup_abs) {
            my $sup_rel = rel_to_root($sup_abs, $root);
            push @order, 'superseded_source', 'superseded_source_sha256';
            $kv{superseded_source}        = defined($sup_rel) ? $sup_rel : $superseded_source;
            $kv{superseded_source_sha256} = sha256_file($sup_abs);
        }
        # Stale companion pptx_* keys are intentionally dropped on takeover
        write_text($ry_abs, format_flat_yml_ordered(\@order, \%kv));
    }

    my $dim_s = '';
    if (defined $info && defined $info->{width} && defined $info->{height}) {
        $dim_s = sprintf(' (%.1f x %.1f pt, %s page(s))', $info->{width}, $info->{height}, $info->{pages} // '?');
    }
    print "rendered: $out_pdf_abs$dim_s [$renderer]$png_note\n";
    return 0;
}

# ==============================================================================
# Subcommand 3: extract-sources
# ==============================================================================
sub cmd_extract_sources {
    my (@argv) = @_;
    my ($existing_path, $merge, $help) = (undef, 0, 0);
    my $ok = GetOptionsFromArray(
        \@argv,
        'h|help'     => \$help,
        'existing=s' => \$existing_path,
        'merge'      => \$merge,
    );
    if (!$ok || $help) {
        my $fh = $help ? \*STDOUT : \*STDERR;
        print {$fh} "usage: $CFG{prog_name} extract-sources <src.html|src.py|src.tex> <out.sources.md> [--existing PATH] [--merge]\n";
        return $help ? 0 : 1;
    }
    die "extract-sources requires <src> <out.sources.md>\n" if @argv != 2;

    my $src_abs = ensure_regular_file($argv[0]);
    my $out_abs = abs_path_maybe($argv[1]);
    my $src_text = safe_read_text($src_abs);
    my @src_anchors = extract_src_anchors_from_text($src_text);

    my $merge_from;
    if (defined $existing_path && $existing_path ne '') {
        $merge_from = ensure_regular_file($existing_path);
    } elsif ($merge && -f fs_path($out_abs)) {
        $merge_from = ensure_regular_file($out_abs);
    }

    my (@out_lines, %seen_anchors);
    if (defined $merge_from) {
        my $ex_text = safe_read_text($merge_from);
        for my $raw (split_lines($ex_text)) {
            my $line = $raw;
            $line =~ s/\r\z//;
            my @found = extract_src_anchors_from_text($line);
            if (@found) {
                for my $norm (@found) {
                    next if $seen_anchors{$norm}++;
                    push @out_lines, $norm;
                }
            } else {
                push @out_lines, $line;
            }
        }
        my @added;
        for my $a (@src_anchors) {
            next if $seen_anchors{$a}++;
            push @added, $a;
        }
        if (@added) {
            push @out_lines, '' if @out_lines && $out_lines[-1] ne '';
            push @out_lines, @added;
        }
    } else {
        my $src_base = basename($src_abs);
        push @out_lines, '# Figure Sources', '';
        push @out_lines, "Migrated from `$src_base` by `$CFG{prog_name} extract-sources`.", '';
        if (@src_anchors) {
            for my $a (@src_anchors) {
                next if $seen_anchors{$a}++;
                push @out_lines, $a;
            }
        } else {
            push @out_lines, 'No `mates/` evidence anchors found in source (conceptual/illustrative figure).';
        }
    }

    my $final_text = join("\n", @out_lines) . "\n";
    write_text($out_abs, $final_text);
    printf "sources: %s (%d anchor(s))\n", $out_abs, scalar(keys %seen_anchors);
    return 0;
}

# ==============================================================================
# CLI dispatcher
# ==============================================================================
sub print_main_usage {
    my ($fh) = @_;
    print {$fh} <<"END_USAGE";
usage: $CFG{prog_name} <subcommand> [options]

Subcommands:
  export          <src.html|src.svg> <out.pptx> [--fonts DIR ...] [--slide-size paper|16x9] [--scale 3] [--flat] [--strict-vector] [--source-for-hash PATH] [--sources-md PATH] [--render-yml PATH] [--anon] [--json-dump PATH] [--from-scene-json PATH]
  to-pdf          <src.pptx> [out.pdf] [--soffice PATH] [--external-pdf PATH] [--scale 3] [--no-png] [--render-yml PATH] [--width PT] [--superseded-source PATH]
  extract-sources <src.html|src.py|src.tex> <out.sources.md> [--existing PATH] [--merge]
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
        'export'          => \&cmd_export,
        'to-pdf'          => \&cmd_to_pdf,
        'extract-sources' => \&cmd_extract_sources,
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
