#!/usr/bin/env perl
# Deterministic submission preflight, venue-conversion scan, and package verification.
#
# Strictly read-only on repository files and package directories.
#
# Subcommands:
#   gate [--mode review|camera] [--cycle <cycle>]
#       Verify git clean tree, freeze tag availability, venue.yml confirmation and fields,
#       .env ANON mode match, notes/adopt.md backfilled gate, mates/MANIFEST.md integrity,
#       open promises (camera / response-letter), notes/claims.md statuses, and open
#       audit follow-ups (claims_followups.md / cites_followups.md).
#   convert-scan
#       Scan manus/main.tex, secs/, tabs/, figs/ for needed compat.sty packages,
#       stage.cls-only commands, and all referenced figs/srcs/ graphics.
#   verify-pkg <pkg-dir> [--anon] [--compile]
#       Check package directory for forbidden build/source files, /Users/ or /home/ leaks,
#       anonymity leaks and comment warnings (--anon), and standalone compilation with
#       clean TEXINPUTS="" BSTINPUTS="" (--compile).
#
# Exit codes: 0 = clean/ok, 2 = findings/blockers/violations, 1 = error.

use strict;
use warnings;
use utf8;

use Cwd qw(getcwd realpath);
use Digest::SHA ();
use Encode qw(decode encode FB_DEFAULT);
use Fcntl qw(S_ISREG O_RDONLY O_NONBLOCK);
use File::Spec ();
use File::Temp qw(tempdir);
use Getopt::Long qw(GetOptionsFromArray);
use IPC::Open3 qw(open3);
use POSIX qw(strftime);
use Symbol qw(gensym);

binmode(STDOUT, ':encoding(UTF-8)');
binmode(STDERR, ':encoding(UTF-8)');

my $PROG = 'preflight.pl';

my @GRAPHIC_EXTS = ('.pdf', '.png', '.jpg', '.jpeg', '.eps', '.mps', '.svg');
my %GRAPHIC_EXT_SET = map { $_ => 1 } @GRAPHIC_EXTS;

my %FORBIDDEN_DIR_NAMES = map { $_ => 1 } ('.build', 'mates', 'notes', 'tasks', 'wkdrs', '.git');
my @FORBIDDEN_FILE_EXTS = (
    '.aux', '.log', '.fls', '.fdb_latexmk', '.synctex.gz',
    '.pptx', '.py', '.drawio', '.sources.md', '.render.yml',
    '.html', '.htm', '.css', '.js', '.map.md',
);
my %FORBIDDEN_FILE_NAMES = map { $_ => 1 } ('.env', '.DS_Store');

my $PATH_LEAK_RE    = qr/(?<![A-Za-z0-9_])(?:\/(?:Users|home)\/[^\s"'`}\]>]+|[A-Za-z]:\\Users\\[^\s"'`}\]>]+)/;
my $EMAIL_RE        = qr/[A-Za-z0-9._+-]+\@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}/;
my $IMAGE_AT_EXT_RE = qr/\.(?:png|jpe?g|pdf|eps|svg|tex)\z/i;

# compat.sty package triggers over comment-stripped, \\-masked TeX code.
my @COMPAT_PACKAGE_RULES = (
    [
        'algorithm',
        qr/\\begin\s*\{(?:algorithm\*?|algorithmic)\}|\\(?:State|Require|Ensure|EndFor|EndWhile|EndIf|ElsIf|Procedure|Function)(?![A-Za-z])/,
        'algorithm + algpseudocode',
    ],
    [
        'amsthm',
        qr/\\begin\s*\{(?:theorem|lemma|proposition|corollary|definition|remark|assumption|proof)\*?\}|\\(?:newtheorem|theoremstyle|newtheoremstyle)(?![A-Za-z])/,
        'amsthm',
    ],
    [
        'bm',
        qr/\\bm(?![A-Za-z])/,
        'bm',
    ],
    [
        'cleveref',
        qr/\\(?:[Cc]ref|[Cc]pageref|[Cc]refrange|name[Cc]ref|labelcref|[Cc]refname)(?![A-Za-z])/,
        'cleveref',
    ],
    [
        'enumitem',
        qr/\\begin\s*\{(?:itemize|enumerate|description)\}\s*\[|\\(?:setlist|newlist|restartlist)(?![A-Za-z])/,
        'enumitem',
    ],
    [
        'hyperref',
        qr/\\(?:href|autoref|nameref|texorpdfstring|phantomsection|hypersetup|hypertarget|hyperlink)(?![A-Za-z])/,
        'hyperref',
    ],
    [
        'listings',
        qr/\\begin\s*\{lstlisting\}|\\(?:lstinline|lstinputlisting|lstset|lstnewenvironment)(?![A-Za-z])/,
        'listings',
    ],
    [
        'mathtools',
        qr/\\(?:coloneqq|eqqcolon|DeclarePairedDelimiter|mathclap|mathllap|mathrlap|shortintertext|MoveEqLeft|xRightarrow|xLeftarrow|xhookrightarrow|prescript|vcentcolon|dblcolon|underbracket|overbracket|cramped)(?![A-Za-z])|\\begin\s*\{(?:dcases|rcases|[pbBvV]matrix\*)\}/,
        'mathtools',
    ],
    [
        'natbib',
        qr/\\(?:[Cc]ite[pt]|citealt|citealp|citeauthor|citeyear|citeyearpar|citetext|citenum|citefullauthor)(?![A-Za-z])/,
        'natbib',
    ],
    [
        'nicematrix',
        qr/\\begin\s*\{(?:NiceTabular\*?|NiceTabularX|NiceMatrix|[pb]NiceMatrix|NiceArray)\}|\\(?:CodeBefore|CodeAfter)(?![A-Za-z])/,
        'nicematrix',
    ],
    [
        'placeins',
        qr/\\FloatBarrier(?![A-Za-z])/,
        'placeins',
    ],
    [
        'siunitx',
        qr/\\(?:SI|si|num|ang|qty|unit|numlist|numrange|SIrange|qtyrange|sisetup)(?![A-Za-z])\s*[\[{]/,
        'siunitx',
    ],
    [
        'tcolorbox',
        qr/\\begin\s*\{tcolorbox\}|\\(?:tcbox|newtcolorbox|tcbset|tcblower)(?![A-Za-z])/,
        'tcolorbox',
    ],
    [
        'url',
        qr/\\(?:url|nolinkurl|path)(?![A-Za-z])\s*\{/,
        'url',
    ],
);

my $STAGE_CLS_ONLY_RE = qr/\\(shorttitle|paperlogo|paperfooter|affiliation|contribution|keywords|code|demo|project|dataset|model|video|blog|paper|slides|correspondence|email|paperdate|papercolor|paperstyle|papertheme|beginappendix|papertoc|appendixtoc|metadata|abstract)(?![A-Za-z])/;

my %ANON_LINK_MACROS = map { $_ => 1 } (
    'code', 'project', 'dataset', 'demo', 'model',
    'video', 'blog', 'paper', 'slides',
);

my %ANON_ID_MACROS = map { $_ => 1 } (
    'author', 'affiliation', 'contribution', 'correspondence',
    'email', 'paperlogo', 'paperfooter', 'metadata',
    keys %ANON_LINK_MACROS,
);

my %ANON_ACK_HEADINGS = map { $_ => 1 } (
    'section', 'subsection', 'subsubsection', 'paragraph', 'parahead',
);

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

sub path_is_symlink {
    my ($path) = @_;
    return (-l fs_path($path)) ? 1 : 0;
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
    my ($path, $root, $max_bytes) = @_;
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
        my $want = defined($max_bytes) ? ($max_bytes - length($buf)) : (1024 * 1024);
        last if defined($max_bytes) && $want <= 0;
        my $chunk = '';
        my $n = sysread($fh, $chunk, $want);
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
# YAML, .env, Markdown, and TeX parsers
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
    my $cur_list_key;
    for my $i (1 .. $#lines) {
        my $line = $lines[$i];
        $line =~ s/\r\z//;
        my $chk = $line;
        $chk =~ s/[ \t]+\z//;
        return \%fields if $chk eq '---';
        if ($line =~ /\A([A-Za-z0-9_-]+):\s*(.*)\z/) {
            my $key = lc($1);
            my $val = strip_yaml_value($2);
            if (!exists $fields{$key}) {
                $fields{$key} = $val;
            }
            $cur_list_key = ($val eq '') ? $key : undef;
        } elsif (defined $cur_list_key && $line =~ /\A\s*-\s+(.*)\z/) {
            my $item = strip_yaml_value($1);
            if ($item ne '') {
                my $prev = $fields{$cur_list_key} // '';
                $fields{$cur_list_key} = ($prev ne '') ? "$prev, $item" : $item;
            }
        } elsif ($line !~ /\A[ \t]/) {
            $cur_list_key = undef;
        }
    }
    return undef;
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

sub read_env_value {
    my ($root, $key, $default) = @_;
    $default = '' unless defined $default;
    if (defined $ENV{$key} && $ENV{$key} ne '') {
        return dec_utf8($ENV{$key});
    }
    my $env_file = join_path($root, '.env');
    return $default unless path_exists_or_symlink($env_file);
    my $text = safe_read_text($env_file, $root);
    my $val;
    for my $raw (split_lines($text)) {
        my $line = $raw;
        $line =~ s/\r\z//;
        if ($line =~ /\A\s*(?:export\s+)?\Q$key\E=(.*)\z/) {
            $val = $1;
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

sub parse_open_boxes {
    my ($text) = @_;
    my @items;
    my $cur_lno;
    my @cur_parts;
    my $in_fence = 0;

    my $flush = sub {
        if (defined $cur_lno) {
            push @items, [ $cur_lno, trim(join(' ', @cur_parts)) ];
        }
        $cur_lno   = undef;
        @cur_parts = ();
    };

    my $lno = 0;
    for my $raw (split_lines($text)) {
        $lno++;
        my $line = $raw;
        $line =~ s/\r\z//;
        if ($line =~ /\A\s*```/) {
            $in_fence = !$in_fence;
            $flush->();
            next;
        }
        next if $in_fence;
        if ($line =~ /\A\s*-\s*\[ \]\s*(.*)\z/) {
            $flush->();
            $cur_lno   = $lno;
            @cur_parts = (trim($1));
            next;
        }
        if ($line =~ /\A\s*-\s*\[[xX]\]/) {
            $flush->();
            next;
        }
        if (defined $cur_lno && $line =~ /\A\s+\S/) {
            push @cur_parts, trim($line);
            next;
        }
        $flush->();
    }
    $flush->();
    return @items;
}

sub parse_claims_table {
    my ($text) = @_;
    my @rows;
    my $headers;
    for my $raw (split_lines($text)) {
        my $line = $raw;
        $line =~ s/\r\z//;
        my $cells = split_md_row($line);
        if (!defined $cells) {
            $headers = undef;
            next;
        }
        next if is_md_separator($cells);
        if (!defined $headers) {
            my @lower = map { lc(trim($_)) } @$cells;
            my %hset  = map { $_ => 1 } @lower;
            if ($hset{id} && $hset{status}) {
                $headers = \@lower;
            }
            next;
        }
        my %row;
        my $limit = @$headers < @$cells ? scalar(@$headers) : scalar(@$cells);
        for my $i (0 .. $limit - 1) {
            $row{ $headers->[$i] } = $cells->[$i];
        }
        push @rows, \%row;
    }
    return @rows;
}

# ==============================================================================
# Subcommand: gate
# ==============================================================================
sub check_manifest_integrity {
    my ($root) = @_;
    my $manifest = join_path($root, 'mates/MANIFEST.md');
    return () unless path_exists_or_symlink($manifest);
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

    my @blockers;
    for my $key (sort keys %entries) {
        my $rec_sha = lc($entries{$key}{sha256} // '');
        my $mp      = join_path($root, 'mates', $key);
        if (!path_exists_or_symlink($mp)) {
            push @blockers, "[manifest-missing-file] mates/$key listed in mates/MANIFEST.md is absent on disk";
            next;
        }
        my $disk_sha = sha256_file($mp, $root);
        if ($rec_sha ne '' && $rec_sha ne 'n/a' && $disk_sha ne $rec_sha) {
            push @blockers,
                "[manifest-tampered] mates/$key disk sha256 (" . substr($disk_sha, 0, 12) . ") != MANIFEST.md (" . substr($rec_sha, 0, 12) . ")";
        }
    }
    return @blockers;
}

sub has_received_response {
    my ($root, $cycle) = @_;
    my $resp_dir = join_path($root, 'cycls', $cycle, 'response');
    return 0 unless path_is_dir($resp_dir);
    for my $name (list_dir_sorted($resp_dir)) {
        next unless $name =~ /\ARESPONSE_.*\.md\z/;
        my $cand = join_path($resp_dir, $name);
        my $fm = parse_frontmatter(safe_read_text($cand, $root)) || {};
        my $sources = $fm->{sources} // '';
        return 1 if $sources =~ /\breceived_/;
    }
    return 0;
}

sub check_camera_main_tex {
    my ($root) = @_;
    my $main_tex = join_path($root, 'manus/main.tex');
    return () unless path_exists_or_symlink($main_tex);
    my $text = safe_read_text($main_tex, $root);
    my ($stream, $line_starts) = build_tex_stream($text);
    my $masked = $stream;
    $masked =~ s/\\\\/\x01\x01/g;
    my @blockers;

    if ($masked =~ /\\title\s*\{\s*(Untitled\s+STAGE\s+Manuscript|Paper\s+Title)\s*\}/) {
        my $lno = offset_to_line($line_starts, $-[0]);
        push @blockers, "[camera-placeholder] manus/main.tex:$lno: still carries placeholder \\title{$1}";
    }

    if ($masked =~ /\\abstract\s*\{\s*(Abstract\s+placeholder\.?)\s*\}/i) {
        my $lno = offset_to_line($line_starts, $-[0]);
        push @blockers, "[camera-placeholder] manus/main.tex:$lno: still carries placeholder \\abstract{$1}";
    }

    if ($masked =~ /\\author(?:\[[^\]]*\])?\s*\{\s*Anonymous\s+Authors?\s*\}/i) {
        my $lno = offset_to_line($line_starts, $-[0]);
        push @blockers, "[camera-placeholder] manus/main.tex:$lno: still carries placeholder \\author{Anonymous Authors}";
    }

    if ($masked =~ /\\documentclass\s*(?:\[([^\]]*)\])?\s*\{\s*stys\/stage\s*\}/) {
        my $opt_str = $1;
        my $pos_start = $-[0];
        if (defined $opt_str && $opt_str ne '') {
            my @opts = map { trim($_) } split /,/, $opt_str;
            if (grep { $_ eq 'anon' } @opts) {
                my $lno = offset_to_line($line_starts, $pos_start);
                push @blockers, "[camera-anon-option] manus/main.tex:$lno: \\documentclass still carries the 'anon' option";
            }
        }
    }
    return @blockers;
}

sub cmd_gate {
    my ($root, $mode, $cycle_arg) = @_;
    my $cycle = resolve_cycle($root, $cycle_arg);
    my $today = strftime('%Y-%m-%d', localtime());
    my (@blockers, @soft_findings);

    # 1. Git clean tree + freeze tag
    my ($in_git_rc) = run_cmd([ 'git', '-C', $root, 'rev-parse', '--is-inside-work-tree' ], timeout => 20);
    if ($in_git_rc != 0) {
        push @blockers, '[git-missing] not inside a git working tree (cannot verify clean tree or freeze tag)';
    } else {
        my @watch_paths = (
            'manus',
            'mates',
            'notes',
            'cycls',
            "tasks/${cycle}_promises.md",
            'tasks/claims_followups.md',
            'tasks/cites_followups.md',
            "tasks/${cycle}_venue.md",
        );
        my (undef, $st_out) = run_cmd(
            [ 'git', '-C', $root, '-c', 'core.quotepath=false', 'status', '--porcelain', '--untracked-files=all', '--', @watch_paths ],
            timeout => 30,
        );
        my @dirty_lines = grep { trim($_) ne '' } split_lines($st_out);
        if (@dirty_lines) {
            push @blockers, '[dirty-tree] uncommitted changes in guarded paths: ' . join('; ', sort @dirty_lines);
        }

        my $tag_name = "freeze/${cycle}_${today}";
        my (undef, $tag_out) = run_cmd([ 'git', '-C', $root, 'tag', '-l', '--', $tag_name ], timeout => 20);
        if (grep { $_ eq $tag_name } split_lines($tag_out)) {
            push @blockers, "[freeze-tag-exists] git tag '$tag_name' already exists";
        }
    }

    # 2. venue.yml confirmation & required fields
    my $venue_path = join_path($root, 'cycls', $cycle, 'venue.yml');
    my $venue = {};
    if (!path_exists_or_symlink($venue_path)) {
        push @blockers, "[venue-missing] cycls/$cycle/venue.yml is absent";
    } else {
        $venue = parse_flat_yml(safe_read_text($venue_path, $root));
        if (($venue->{confirmed} // '') eq '') {
            push @blockers, "[venue-unconfirmed] cycls/$cycle/venue.yml 'confirmed:' is empty";
        }
        my $limit = $venue->{page_limit_main} // '';
        if ($limit !~ /\A\d+\z/) {
            push @blockers,
                "[venue-missing-field] cycls/$cycle/venue.yml 'page_limit_main:' is missing or non-numeric ("
                . py_repr($limit) . ")";
        }
        my $anon_venue = lc($venue->{anonymized} // '');
        if ($anon_venue ne 'true' && $anon_venue ne 'false') {
            push @blockers,
                "[venue-missing-field] cycls/$cycle/venue.yml 'anonymized:' must be true or false ("
                . py_repr($anon_venue) . ")";
        }
        if (($venue->{checklist} // '') eq '') {
            push @blockers, "[venue-missing-field] cycls/$cycle/venue.yml 'checklist:' is empty";
        }

        my $tmpl = trim($venue->{template} // '');
        if ($tmpl ne '' && lc($tmpl) ne 'arxiv') {
            my $tmpl_dir = join_path($root, 'cycls', $cycle, 'template');
            my $has_entries = 0;
            if (path_is_dir($tmpl_dir)) {
                my @e = list_dir_sorted($tmpl_dir);
                $has_entries = @e ? 1 : 0;
            }
            if (!$has_entries) {
                push @blockers,
                    "[template-missing] venue.yml declares template '$tmpl' but cycls/$cycle/template/ is missing or empty";
            }
        }
    }

    # 3. .env ANON match for mode
    my $anon_env = lc(read_env_value($root, 'ANON', 'false'));
    if ($anon_env ne 'true' && $anon_env ne 'false') {
        push @blockers, '[invalid-anon] .env ANON is ' . py_repr($anon_env) . ' (must be true or false)';
    } elsif ($mode eq 'review') {
        my $anon_venue = lc($venue->{anonymized} // '');
        if (($anon_venue eq 'true' || $anon_venue eq 'false') && $anon_env ne $anon_venue) {
            push @blockers,
                "[anon-mismatch] review mode needs ANON=$anon_venue (matches venue.yml anonymized: $anon_venue), "
                . "but .env/env has ANON=$anon_env";
        }
    } elsif ($mode eq 'camera') {
        if ($anon_env ne 'false') {
            push @blockers, "[anon-mismatch] camera mode requires ANON=false, but .env/env has ANON=$anon_env";
        }
        push @blockers, check_camera_main_tex($root);
    }

    # 4. notes/adopt.md backfilled gate
    my $adopt_path = join_path($root, 'notes/adopt.md');
    if (path_exists_or_symlink($adopt_path)) {
        my $adopt_fm = parse_frontmatter(safe_read_text($adopt_path, $root)) || {};
        if (($adopt_fm->{backfilled} // '') eq '') {
            push @blockers, "[adopt-not-backfilled] notes/adopt.md 'backfilled:' is empty (route to stage-clms-auditor)";
        }
    }

    # 5. mates/MANIFEST.md integrity
    push @blockers, check_manifest_integrity($root);

    # 6. Promise gate (camera OR review with response_type: response-letter + received_* response)
    my $resp_type          = lc($venue->{response_type} // '');
    my $received_resp      = has_received_response($root, $cycle);
    my $promise_gate_armed = ($mode eq 'camera') || ($resp_type eq 'response-letter' && $received_resp);
    my $promises_path      = join_path($root, "tasks/${cycle}_promises.md");
    if ($promise_gate_armed) {
        if (!path_exists_or_symlink($promises_path)) {
            if ($received_resp) {
                push @blockers,
                    "[promises-missing] tasks/${cycle}_promises.md is absent beside a response to a received review";
            }
        } else {
            for my $item (parse_open_boxes(safe_read_text($promises_path, $root))) {
                my ($lno, $desc) = @$item;
                push @blockers, "[open-promise] tasks/${cycle}_promises.md:$lno: $desc";
            }
        }
    }

    # 7. notes/claims.md statuses
    my $claims_path = join_path($root, 'notes/claims.md');
    if (path_exists_or_symlink($claims_path)) {
        for my $row (parse_claims_table(safe_read_text($claims_path, $root))) {
            my $cid       = strip_ws_bt($row->{id} // '') || '?';
            my $ctype     = lc(strip_ws_bt($row->{type} // ''));
            my $stated_in = trim($row->{'stated in'} // '');
            my $status    = lc(strip_ws_bt($row->{status} // ''));
            my $is_stated = ($stated_in ne ''
                && $stated_in ne '—'
                && $stated_in ne '-'
                && $stated_in ne '--'
                && $stated_in ne 'none'
                && $stated_in ne 'n/a') ? 1 : 0;

            if ($status eq 'unsourced') {
                if ($is_stated) {
                    push @blockers, "[claim-unsourced] notes/claims.md $cid (stated in $stated_in) is 'unsourced'";
                } else {
                    push @soft_findings, "[claim-unsourced-unstated] notes/claims.md $cid is 'unsourced' (not stated)";
                }
            } elsif (($status eq 'weakened' || $status eq 'dropped') && $is_stated) {
                push @soft_findings, "[claim-$status] notes/claims.md $cid (stated in $stated_in) is '$status'";
            } elsif ($status eq 'drafted' && $is_stated && ($ctype eq 'performance' || $ctype eq 'factual')) {
                push @soft_findings, "[claim-unverified] notes/claims.md $cid ($ctype, stated in $stated_in) is 'drafted' (not verified)";
            }
        }
    }

    # 8. tasks/claims_followups.md open boxes
    my $cf_path = join_path($root, 'tasks/claims_followups.md');
    if (path_exists_or_symlink($cf_path)) {
        for my $item (parse_open_boxes(safe_read_text($cf_path, $root))) {
            my ($lno, $desc) = @$item;
            if ($desc =~ /\bunsourced\b/i) {
                push @blockers, "[claims-followup-unsourced] tasks/claims_followups.md:$lno: $desc";
            } elsif ($desc =~ /\bmismatched\b/i) {
                push @soft_findings, "[claims-followup-mismatched] tasks/claims_followups.md:$lno: $desc";
            } else {
                push @soft_findings, "[claims-followup] tasks/claims_followups.md:$lno: $desc";
            }
        }
    }

    # 9. tasks/cites_followups.md open boxes
    my $citef_path = join_path($root, 'tasks/cites_followups.md');
    if (path_exists_or_symlink($citef_path)) {
        for my $item (parse_open_boxes(safe_read_text($citef_path, $root))) {
            my ($lno, $desc) = @$item;
            push @soft_findings, "[cites-followup] tasks/cites_followups.md:$lno: $desc";
        }
    }

    my %b_seen;
    @blockers = sort grep { !$b_seen{$_}++ } @blockers;
    my %s_seen;
    @soft_findings = sort grep { !$s_seen{$_}++ } @soft_findings;

    print "# Submission Preflight Gate (cycle: $cycle, mode: $mode, date: $today)\n";
    printf "Summary: %d blocker(s), %d soft finding(s)\n", scalar(@blockers), scalar(@soft_findings);

    printf "\n## Hard Blockers (%d)\n", scalar(@blockers);
    if (!@blockers) {
        print "(none)\n";
    } else {
        for my $b (@blockers) {
            print "- BLOCKER $b\n";
        }
    }

    printf "\n## Soft Findings (%d)\n", scalar(@soft_findings);
    if (!@soft_findings) {
        print "(none)\n";
    } else {
        for my $s (@soft_findings) {
            print "- SOFT $s\n";
        }
    }

    return (@blockers || @soft_findings) ? 2 : 0;
}

# ==============================================================================
# Subcommand: convert-scan
# ==============================================================================
sub walk_tex_recursive {
    my ($dir, $root, $files_ref) = @_;
    my @entries = list_dir_sorted($dir);
    my (@dirs, @files);
    for my $name (@entries) {
        my $p = join_path($dir, $name);
        if (path_is_dir($p)) {
            push @dirs, $name unless substr($name, 0, 1) eq '.';
        } else {
            push @files, $name;
        }
    }
    for my $name (@files) {
        next if substr($name, 0, 1) eq '.' || $name !~ /\.tex\z/;
        my $p = join_path($dir, $name);
        ensure_regular_file($p, $root);
        push @$files_ref, rel_to_root($p, $root);
    }
    for my $dname (@dirs) {
        my $dp = join_path($dir, $dname);
        next if path_is_symlink($dp);
        walk_tex_recursive($dp, $root, $files_ref);
    }
}

sub collect_manuscript_tex {
    my ($root) = @_;
    my @files;
    my $main = join_path($root, 'manus/main.tex');
    if (path_exists_or_symlink($main)) {
        ensure_regular_file($main, $root);
        push @files, 'manus/main.tex';
    }
    for my $spec ([ 'secs', 1 ], [ 'tabs', 1 ], [ 'figs', 0 ]) {
        my ($subdir, $recursive) = @$spec;
        my $base = join_path($root, 'manus', $subdir);
        next unless path_exists_or_symlink($base);
        die "not a directory: manus/$subdir\n" unless path_is_dir($base);
        if ($recursive) {
            walk_tex_recursive($base, $root, \@files);
        } else {
            for my $name (list_dir_sorted($base)) {
                next if substr($name, 0, 1) eq '.' || $name !~ /\.tex\z/;
                my $p = join_path($base, $name);
                next if path_is_dir($p);
                ensure_regular_file($p, $root);
                push @files, rel_to_root($p, $root);
            }
        }
    }
    my %seen;
    return sort grep { !$seen{$_}++ } @files;
}

sub extract_includegraphics_targets {
    my ($text) = @_;
    my ($stream, $line_starts) = build_tex_stream($text);
    my @targets;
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
        next unless $cmd eq 'includegraphics' || $cmd eq 'paperlogo';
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
        my $tgt = $arg;
        $tgt =~ s/\s+/ /g;
        $tgt = trim($tgt);
        if ($tgt ne '') {
            push @targets, [ $lno, $tgt ];
        }
        $i = $end_pos;
    }
    return @targets;
}

sub resolve_manus_graphic {
    my ($root, $target) = @_;
    my $t = $target;
    $t =~ s{\A[./]+}{};
    my @bases;
    if (index($t, 'figs/srcs/') == 0) {
        @bases = (join_path($root, 'manus', $t));
    } elsif (index($t, '/') < 0) {
        @bases = (join_path($root, 'manus/figs/srcs', $t));
    } else {
        @bases = (
            join_path($root, 'manus', $t),
            join_path($root, 'manus/figs/srcs', $t),
        );
    }
    for my $base (@bases) {
        my $has_ext    = $GRAPHIC_EXT_SET{ lc(posix_suffix($base)) } ? 1 : 0;
        my @candidates = $has_ext ? ($base) : map { $base . $_ } @GRAPHIC_EXTS;
        for my $cand (@candidates) {
            if (path_exists_or_symlink($cand)) {
                my $resolved = ensure_regular_file($cand, $root);
                return rel_to_root($resolved, $root);
            }
        }
    }
    return undef;
}

sub cmd_convert_scan {
    my ($root) = @_;
    my @tex_files = collect_manuscript_tex($root);
    my %pkg_hits;          # pkg -> [ [file, line, snippet], ... ]
    my @algref_2arg;
    my %stage_cls_cmds;    # cmd -> [ line_no, ... ]
    my %body_toc_cmds;     # cmd -> [ "file:line", ... ] hits outside manus/main.tex
    my %resolved_graphics; # rel_graphic -> [ "file:line", ... ]
    my @missing_graphics;

    for my $rel (@tex_files) {
        my $text = safe_read_text(join_path($root, $rel), $root);
        my $lno = 0;
        for my $raw (split_lines($text)) {
            $lno++;
            my $line = $raw;
            $line =~ s/\r\z//;
            my ($code) = strip_tex_comment($line);
            next if trim($code) eq '';
            my $masked = $code;
            $masked =~ s/\\\\/\x01\x01/g;

            for my $rule (@COMPAT_PACKAGE_RULES) {
                my ($pkg, $rx) = @$rule;
                if ($masked =~ /$rx/) {
                    push @{ $pkg_hits{$pkg} }, [ $rel, $lno, $& ];
                }
            }

            if ($masked =~ /\\algref\s*\{[^}]+\}\{[^}]+\}/) {
                push @algref_2arg, "$rel:$lno";
            }

            if ($rel eq 'manus/main.tex') {
                while ($masked =~ /$STAGE_CLS_ONLY_RE/g) {
                    push @{ $stage_cls_cmds{$1} }, $lno;
                }
            } else {
                while ($masked =~ /\\(papertoc|appendixtoc)(?![A-Za-z])/g) {
                    push @{ $body_toc_cmds{$1} }, "$rel:$lno";
                }
            }
        }

        for my $gt (extract_includegraphics_targets($text)) {
            my ($g_lno, $target) = @$gt;
            my $resolved = resolve_manus_graphic($root, $target);
            if (!defined $resolved) {
                push @missing_graphics, "$rel:$g_lno: $target";
            } else {
                push @{ $resolved_graphics{$resolved} }, "$rel:$g_lno";
            }
        }
    }

    print "# Conversion Scan\n";
    printf "Summary: %d .tex file(s) scanned, %d compat.sty package(s) needed, %d referenced graphic(s), %d missing graphic(s)\n",
        scalar(@tex_files), scalar(keys %pkg_hits), scalar(keys %resolved_graphics), scalar(@missing_graphics);

    print "\n## Needed compat.sty packages\n";
    if (!%pkg_hits && !@algref_2arg) {
        print "(none)\n";
    } else {
        for my $pkg (sort keys %pkg_hits) {
            my $hits  = $pkg_hits{$pkg};
            my $first = "$hits->[0][0]:$hits->[0][1] ($hits->[0][2])";
            my $extra = (@$hits > 1) ? (' (+' . (scalar(@$hits) - 1) . ' more)') : '';
            print "- $pkg: $first$extra\n";
        }
        if (@algref_2arg) {
            my $lim = @algref_2arg < 3 ? $#algref_2arg : 2;
            print '- algref (2-argument form): ' . join(', ', @algref_2arg[0 .. $lim]) . "\n";
        }
    }

    print "\n## stage.cls commands in manus/main.tex\n";
    if (!%stage_cls_cmds && !%body_toc_cmds) {
        print "(none)\n";
    } else {
        for my $cmd (sort keys %stage_cls_cmds) {
            my %lseen;
            my @ulines = sort { $a <=> $b } grep { !$lseen{$_}++ } @{ $stage_cls_cmds{$cmd} };
            print "- \\$cmd: lines " . join(', ', @ulines) . "\n";
        }
        for my $cmd (sort keys %body_toc_cmds) {
            my %hseen;
            my @uhits = grep { !$hseen{$_}++ } @{ $body_toc_cmds{$cmd} };
            print "- \\$cmd (body): " . join(', ', @uhits) . "\n";
        }
    }

    print "\n## Referenced figs/srcs graphics\n";
    if (!%resolved_graphics) {
        print "(none)\n";
    } else {
        for my $g_rel (sort keys %resolved_graphics) {
            my %rseen;
            my @urefs = sort grep { !$rseen{$_}++ } @{ $resolved_graphics{$g_rel} };
            print "- $g_rel (from " . join(', ', @urefs) . ")\n";
        }
    }

    if (@missing_graphics) {
        print "\n## Missing graphics\n";
        for my $item (sort @missing_graphics) {
            print "- MISSING $item\n";
        }
        return 2;
    }
    return 0;
}

# ==============================================================================
# Subcommand: verify-pkg
# ==============================================================================
sub is_binary_file {
    my ($path, $root) = @_;
    my $sample = safe_read_bytes($path, $root, 8192);
    return index($sample, "\x00") >= 0 ? 1 : 0;
}

sub find_real_emails {
    my ($text, $ignore_example) = @_;
    my @found;
    while ($text =~ /$EMAIL_RE/g) {
        my $addr = lc($&);
        next if $addr =~ /$IMAGE_AT_EXT_RE/;
        next if index($addr, 'anonymous') >= 0;
        next if $ignore_example && $addr =~ /\@example\.(?:com|invalid|org)\z/;
        push @found, $addr;
    }
    return @found;
}

sub extract_macros_with_args {
    my ($text, $names_set) = @_;
    my @results;
    my @ch = split //, $text;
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
        next unless $names_set->{$cmd};
        my $pos = $i;
        my $starred = 0;
        if ($pos < $n && $ch[$pos] eq '*') {
            $starred = 1;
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
        if ($p2 < $n && $ch[$p2] eq '{') {
            my ($arg, $end_pos) = consume_balanced_chars(\@ch, $p2, '{', '}');
            push @results, [ $cmd_start, $cmd, $arg, $starred ];
            # Continue scanning inside nested arguments (e.g., \correspondence{\email{...}})
            if (defined $arg) {
                $i = $p2 + 1;
                next;
            }
        } else {
            push @results, [ $cmd_start, $cmd, undef, $starred ];
        }
    }
    return @results;
}

sub is_anon_contrib_heading {
    my ($cmd, $arg, $starred) = @_;
    return 0 unless defined $arg;
    my $low = lc($arg);
    return 1 if $low =~ /authors?'?\s+contribution/;
    return 1 if $cmd eq 'section' && $starred && $low =~ /\A\s*contributions\.?\s*\z/;
    return 0;
}

sub scan_anon_tex {
    my ($rel, $text) = @_;
    my (@violations, @warnings);

    my ($stream, $line_starts) = build_tex_stream($text);
    my $masked_stream = $stream;
    $masked_stream =~ s/\\\\/\x01\x01/g;

    my $is_main = (posix_name($rel) eq 'main.tex') ? 1 : 0;
    my $doc_begin_off = -1;
    if ($is_main) {
        $doc_begin_off = ($masked_stream =~ /\\begin\s*\{\s*document\s*\}/) ? $-[0] : length($stream);
    }

    my %target_macros = (%ANON_ID_MACROS, %ANON_ACK_HEADINGS, thanks => 1, acks => 1, begin => 1);
    for my $hit (extract_macros_with_args($stream, \%target_macros)) {
        my ($off, $cmd, $arg, $starred) = @$hit;
        my $lno = offset_to_line($line_starts, $off);
        my $in_preamble = ($is_main && $off < $doc_begin_off) ? 1 : 0;
        if ($cmd eq 'author') {
            if (!defined($arg) || index(lc($arg), 'anonymous') < 0) {
                push @violations, "[anon-leak] $rel:$lno: typeset \\author without 'anonymous'";
            }
        } elsif ($ANON_LINK_MACROS{$cmd}) {
            if (defined($arg) && ($in_preamble || $arg =~ /https?:\/\/|www\./i) && index(lc($arg), 'anonymous') < 0) {
                push @violations, "[anon-leak] $rel:$lno: typeset \\$cmd without 'anonymous'";
            }
        } elsif ($ANON_ID_MACROS{$cmd}) {
            if (defined($arg) && index(lc($arg), 'anonymous') < 0) {
                push @violations, "[anon-leak] $rel:$lno: typeset \\$cmd without 'anonymous'";
            }
        } elsif ($cmd eq 'thanks') {
            if (defined $arg) {
                push @violations, "[anon-leak] $rel:$lno: typeset \\thanks{}";
            }
        } elsif ($ANON_ACK_HEADINGS{$cmd}) {
            if (defined($arg) && index(lc($arg), 'acknowledg') >= 0) {
                push @violations, "[anon-leak] $rel:$lno: typeset acknowledgments heading (\\$cmd)";
            } elsif (is_anon_contrib_heading($cmd, $arg, $starred)) {
                push @violations, "[anon-leak] $rel:$lno: typeset author-contributions heading (\\$cmd)";
            }
        } elsif ($cmd eq 'acks') {
            push @violations, "[anon-leak] $rel:$lno: typeset \\acks macro";
        } elsif ($cmd eq 'begin') {
            if (defined($arg) && lc(trim($arg)) =~ /\Aack/) {
                push @violations, "[anon-leak] $rel:$lno: typeset acknowledgments environment (\\begin{" . trim($arg) . "})";
            } elsif (defined($arg) && lc(trim($arg)) eq 'contributions') {
                push @violations, "[anon-leak] $rel:$lno: typeset author-contributions environment (\\begin{" . trim($arg) . "})";
            }
        }
    }

    my $lno = 0;
    my $line_in_preamble = $is_main ? 1 : 0;
    for my $raw (split_lines($text)) {
        $lno++;
        my $line = $raw;
        $line =~ s/\r\z//;
        my ($code, $comment) = strip_tex_comment($line);

        if ($line_in_preamble && $code =~ /\\begin\s*\{\s*document\s*\}/) {
            $line_in_preamble = 0;
        }

        if (trim($code) ne '') {
            for my $addr (find_real_emails($code, 0)) {
                push @violations, "[anon-leak] $rel:$lno: typeset email address ($addr)";
            }
        }

        if ($comment ne '') {
            if ($comment =~ /%\s*src:.*mates\//) {
                push @warnings, "[anon-src-comment] $rel:$lno: commented provenance path leaks mates/: " . trim($comment);
            } else {
                my $flagged_comment = 0;
                for my $chit (extract_macros_with_args($comment, \%target_macros)) {
                    my (undef, $cmd, $arg, $starred) = @$chit;
                    if ($ANON_LINK_MACROS{$cmd}) {
                        if (defined($arg) && ($line_in_preamble || $arg =~ /https?:\/\/|www\./i)) {
                            $flagged_comment = 1 if index(lc($arg), 'anonymous') < 0;
                        }
                    } elsif ($ANON_ID_MACROS{$cmd}) {
                        if (defined $arg) {
                            $flagged_comment = 1 if index(lc($arg), 'anonymous') < 0;
                        } elsif ($cmd eq 'author' && index(lc($comment), 'anonymous') < 0) {
                            $flagged_comment = 1;
                        }
                    } elsif ($cmd eq 'thanks' || $cmd eq 'acks') {
                        $flagged_comment = 1;
                    } elsif ($ANON_ACK_HEADINGS{$cmd} && ((defined($arg) && index(lc($arg), 'acknowledg') >= 0) || is_anon_contrib_heading($cmd, $arg, $starred))) {
                        $flagged_comment = 1;
                    } elsif ($cmd eq 'begin' && defined($arg) && (lc(trim($arg)) =~ /\Aack/ || lc(trim($arg)) eq 'contributions')) {
                        $flagged_comment = 1;
                    }
                }
                if ($flagged_comment
                    || scalar(find_real_emails($comment, 1))
                    || $comment =~ /github\.com\/[A-Za-z0-9_.-]+/)
                {
                    push @warnings, "[anon-comment] $rel:$lno: commented identity/link line: " . trim($comment);
                }
            }
        }
    }

    if (posix_name($rel) eq 'main.tex') {
        if ($masked_stream =~ /\\documentclass\s*(?:\[([^\]]*)\])?\s*\{\s*stys\/stage\s*\}/) {
            my $opt_str   = $1 // '';
            my $pos_start = $-[0];
            my @opts      = grep { $_ ne '' } map { trim($_) } split /,/, $opt_str;
            if (!grep { $_ eq 'anon' } @opts) {
                my $lno_doc = offset_to_line($line_starts, $pos_start);
                push @violations, "[anon-leak] $rel:$lno_doc: \\documentclass{stys/stage} lacks 'anon' option";
            }
        }
    }

    return (\@violations, \@warnings);
}

sub copy_tree_deref {
    my ($src, $dst) = @_;
    my $fs_dst = fs_path($dst);
    mkdir($fs_dst) or die "cannot create directory $dst: $!\n";
    for my $name (list_dir_sorted($src)) {
        my $s = join_path($src, $name);
        my $d = join_path($dst, $name);
        if (path_is_dir($s)) {
            copy_tree_deref($s, $d);
        } else {
            my $bytes = safe_read_bytes($s, undef);
            open(my $wfh, '>:raw', fs_path($d)) or die "cannot write $d: $!\n";
            print {$wfh} $bytes;
            close($wfh) or die "cannot close $d: $!\n";
        }
    }
}

sub test_clean_compile {
    my ($pkg_dir, $repo_root) = @_;
    my $main_tex = join_path($pkg_dir, 'main.tex');
    if (!path_exists_or_symlink($main_tex)) {
        return ([ '[compile-missing-main] main.tex is absent from package directory' ], []);
    }
    ensure_regular_file($main_tex, $pkg_dir);

    my $latexmk_bin = find_in_path('latexmk');
    if (!defined $latexmk_bin) {
        return ([], [ 'DEGRADED: latexmk not installed — clean-environment --compile check skipped' ]);
    }

    my $engine = lc(read_env_value($repo_root, 'LATEX_ENGINE', 'pdflatex'));
    my %flag_map = (
        pdflatex => '-pdf',
        xelatex  => '-xelatex',
        lualatex => '-lualatex',
    );
    if (!exists $flag_map{$engine}) {
        return ([ "[compile-engine] unsupported LATEX_ENGINE '$engine'" ], []);
    }

    my $tmp      = dec_utf8(tempdir('stage-verify-pkg-XXXXXX', TMPDIR => 1, CLEANUP => 1));
    my $copy_dir = join_path($tmp, 'pkg');
    copy_tree_deref($pkg_dir, $copy_dir);

    my %env = %ENV;
    $env{TEXINPUTS} = '';
    $env{BSTINPUTS} = '';
    my ($rc, $out, $err) = run_cmd(
        [ $latexmk_bin, $flag_map{$engine}, '-interaction=nonstopmode', '-halt-on-error', 'main.tex' ],
        cwd     => $copy_dir,
        env     => \%env,
        timeout => 120,
    );
    if ($rc != 0) {
        my @err_lines;
        for my $log_name ('main.log', 'main.blg') {
            my $lp = join_path($copy_dir, $log_name);
            if (-f fs_path($lp)) {
                my $ltext = safe_read_text($lp, undef);
                for my $ln (split_lines($ltext)) {
                    my $llow = lc($ln);
                    if (substr($ln, 0, 1) eq '!'
                        || index($llow, 'not found') >= 0
                        || index($llow, "couldn't open style file") >= 0)
                    {
                        push @err_lines, "$log_name: " . trim($ln);
                    }
                }
            }
        }
        my $detail;
        if (@err_lines) {
            my $lim = @err_lines < 5 ? $#err_lines : 4;
            $detail = join('; ', @err_lines[0 .. $lim]);
        } elsif (trim($err) ne '') {
            $detail = trim($err);
        } elsif (trim($out) ne '') {
            my @ol = split_lines(trim($out));
            $detail = @ol ? $ol[-1] : 'latexmk exited non-zero';
        } else {
            $detail = 'latexmk exited non-zero';
        }
        return ([ "[compile-failed] clean compilation (TEXINPUTS='' BSTINPUTS='') failed (exit $rc): $detail" ], []);
    }
    if (!-f fs_path(join_path($copy_dir, 'main.pdf'))) {
        return ([ '[compile-no-pdf] latexmk exited 0 but did not produce main.pdf' ], []);
    }
    return ([], []);
}

sub walk_verify_pkg {
    my ($cur_dir, $pkg_dir, $anon, $state) = @_;
    my @entries = list_dir_sorted($cur_dir);
    my (@dirnames, @filenames);
    for my $name (@entries) {
        my $p = join_path($cur_dir, $name);
        if (path_is_dir($p)) {
            push @dirnames, $name;
        } else {
            push @filenames, $name;
        }
    }

    my @keep_dirs;
    for my $dname (@dirnames) {
        my $dpath = join_path($cur_dir, $dname);
        my $rel_d = rel_to_root($dpath, $pkg_dir) . '/';
        if ($FORBIDDEN_DIR_NAMES{$dname} || $dname =~ /\.assets\z/) {
            push @{ $state->{violations} }, "[forbidden-dir] $rel_d";
        } else {
            push @keep_dirs, $dname;
        }
    }

    for my $fname (@filenames) {
        my $fpath = join_path($cur_dir, $fname);
        my $rel_f = rel_to_root($fpath, $pkg_dir);
        ensure_regular_file($fpath, $pkg_dir);
        $state->{files_checked}++;

        my $low = lc($fname);
        if ($FORBIDDEN_FILE_NAMES{$fname} || endswith_any($low, \@FORBIDDEN_FILE_EXTS)) {
            push @{ $state->{violations} }, "[forbidden-file] $rel_f";
        }

        next if is_binary_file($fpath, $pkg_dir);

        my $text = safe_read_text($fpath, $pkg_dir);
        my $lno  = 0;
        for my $raw (split_lines($text)) {
            $lno++;
            if ($raw =~ /$PATH_LEAK_RE/) {
                push @{ $state->{violations} }, "[path-leak] $rel_f:$lno: local path '$&'";
            }
        }

        if ($anon && endswith_any($low, [ '.tex', '.sty', '.cls', '.bib' ])) {
            if ($low =~ /\.tex\z/) {
                my ($v_anon, $w_anon) = scan_anon_tex($rel_f, $text);
                push @{ $state->{violations} }, @$v_anon;
                push @{ $state->{warnings} },   @$w_anon;
            } else {
                my $clno = 0;
                for my $raw (split_lines($text)) {
                    $clno++;
                    my $line = $raw;
                    $line =~ s/\r\z//;
                    my (undef, $comment) = strip_tex_comment($line);
                    if ($comment ne '' && $comment =~ /%\s*src:.*mates\//) {
                        push @{ $state->{warnings} },
                            "[anon-src-comment] $rel_f:$clno: commented provenance path leaks mates/: " . trim($comment);
                    }
                }
            }
        }
    }

    for my $dname (@keep_dirs) {
        my $dpath = join_path($cur_dir, $dname);
        next if path_is_symlink($dpath);
        walk_verify_pkg($dpath, $pkg_dir, $anon, $state);
    }
}

sub cmd_verify_pkg {
    my ($repo_root, $pkg_dir_arg, $anon, $do_compile) = @_;
    my $resolved_raw = realpath(fs_path($pkg_dir_arg));
    my $pkg_dir      = defined($resolved_raw) ? dec_utf8($resolved_raw) : undef;
    if (!defined($pkg_dir) || !path_is_dir($pkg_dir)) {
        die "package directory does not exist or is not a directory: $pkg_dir_arg\n";
    }

    my %state = (
        violations    => [],
        warnings      => [],
        files_checked => 0,
    );
    walk_verify_pkg($pkg_dir, $pkg_dir, $anon, \%state);

    my @violations    = @{ $state{violations} };
    my @warnings      = @{ $state{warnings} };
    my @degraded;
    my $files_checked = $state{files_checked};

    my $compile_status = 'not requested';
    if ($do_compile) {
        my ($c_viol, $c_deg) = test_clean_compile($pkg_dir, $repo_root);
        push @violations, @$c_viol;
        push @degraded,   @$c_deg;
        if (@$c_viol) {
            $compile_status = 'FAILED';
        } elsif (@$c_deg) {
            $compile_status = 'degraded';
        } else {
            $compile_status = "ok (TEXINPUTS='' BSTINPUTS='')";
        }
    }

    my %v_seen;
    @violations = sort grep { !$v_seen{$_}++ } @violations;
    my %w_seen;
    @warnings = sort grep { !$w_seen{$_}++ } @warnings;

    print "# Package Verification ($pkg_dir)\n";
    printf "Summary: %d file(s) scanned, %d violation(s), %d warning(s), anon=%s, compile=%s\n",
        $files_checked, scalar(@violations), scalar(@warnings), ($anon ? 'on' : 'off'), $compile_status;

    if (@degraded) {
        print "\n## Degraded checks\n";
        for my $item (@degraded) {
            print "- $item\n";
        }
    }

    printf "\n## Violations (%d)\n", scalar(@violations);
    if (!@violations) {
        print "(none)\n";
    } else {
        for my $v (@violations) {
            print "- $v\n";
        }
    }

    if (@warnings) {
        printf "\n## Warnings (%d)\n", scalar(@warnings);
        for my $w (@warnings) {
            print "- WARN $w\n";
        }
    }

    return @violations ? 2 : 0;
}

# ==============================================================================
# CLI parsing and main entrypoint
# ==============================================================================
sub print_main_usage {
    my ($fh) = @_;
    print {$fh} "usage: $PROG [-h] {gate,convert-scan,verify-pkg} ...\n\n"
        . "Submission preflight gate, venue-conversion scan, and package verification.\n\n"
        . "positional arguments:\n"
        . "  {gate,convert-scan,verify-pkg}\n"
        . "    gate          Run preflight gates (git clean tree, freeze tag, venue.yml, ANON, adopt, promises, claims, follow-ups).\n"
        . "    convert-scan  Scan manus/ for needed compat.sty packages and referenced figs/srcs/ graphics.\n"
        . "    verify-pkg    Verify a built submission package directory for forbidden files, path leaks, anonymity, and clean compile.\n\n"
        . "options:\n"
        . "  -h, --help      show this help message and exit\n";
}

sub print_gate_usage {
    my ($fh) = @_;
    print {$fh} "usage: $PROG gate [-h] [--mode {review,camera}] [--cycle CYCLE]\n";
}

sub print_convert_usage {
    my ($fh) = @_;
    print {$fh} "usage: $PROG convert-scan [-h]\n";
}

sub print_verify_usage {
    my ($fh) = @_;
    print {$fh} "usage: $PROG verify-pkg [-h] [--anon] [--compile] pkg_dir\n";
}

sub main {
    my @argv = map { dec_utf8($_) } @_;
    if (!@argv) {
        print_main_usage(\*STDERR);
        return 2;
    }
    if ($argv[0] eq '-h' || $argv[0] eq '--help') {
        print_main_usage(\*STDOUT);
        return 0;
    }

    my $command = shift @argv;
    my ($mode, $cycle_arg, $pkg_dir_arg, $anon, $do_compile) = ('review', undef, undef, 0, 0);

    Getopt::Long::Configure('no_ignore_case', 'bundling', 'permute');
    if ($command eq 'gate') {
        my $help = 0;
        my $ok = GetOptionsFromArray(
            \@argv,
            'h|help'  => \$help,
            'mode=s'  => \$mode,
            'cycle=s' => \$cycle_arg,
        );
        if (!$ok) {
            print_gate_usage(\*STDERR);
            return 2;
        }
        if ($help) {
            print_gate_usage(\*STDOUT);
            return 0;
        }
        if ($mode ne 'review' && $mode ne 'camera') {
            print STDERR "$PROG gate: error: argument --mode: invalid choice: '$mode' (choose from 'review', 'camera')\n";
            return 2;
        }
        if (@argv) {
            print STDERR "$PROG gate: error: unrecognized arguments: " . join(' ', @argv) . "\n";
            return 2;
        }
    } elsif ($command eq 'convert-scan') {
        my $help = 0;
        my $ok = GetOptionsFromArray(\@argv, 'h|help' => \$help);
        if (!$ok) {
            print_convert_usage(\*STDERR);
            return 2;
        }
        if ($help) {
            print_convert_usage(\*STDOUT);
            return 0;
        }
        if (@argv) {
            print STDERR "$PROG convert-scan: error: unrecognized arguments: " . join(' ', @argv) . "\n";
            return 2;
        }
    } elsif ($command eq 'verify-pkg') {
        my $help = 0;
        my $ok = GetOptionsFromArray(
            \@argv,
            'h|help'  => \$help,
            'anon'    => \$anon,
            'compile' => \$do_compile,
        );
        if (!$ok) {
            print_verify_usage(\*STDERR);
            return 2;
        }
        if ($help) {
            print_verify_usage(\*STDOUT);
            return 0;
        }
        if (@argv != 1) {
            print_verify_usage(\*STDERR);
            return 2;
        }
        $pkg_dir_arg = $argv[0];
    } else {
        print STDERR "$PROG: error: argument command: invalid choice: '$command' (choose from 'gate', 'convert-scan', 'verify-pkg')\n";
        return 2;
    }

    my $root_raw = realpath(getcwd());
    if (!defined $root_raw) {
        print STDERR "error: cannot resolve current directory: $!\n";
        return 1;
    }
    my $root = dec_utf8($root_raw);

    my $rc;
    my $ok_run = eval {
        if (($command eq 'gate' || $command eq 'convert-scan') && !path_is_dir(join_path($root, 'manus'))) {
            print STDERR "error: run from the paper root (manus/ absent)\n";
            $rc = 1;
            return 1;
        }
        if ($command eq 'gate') {
            $rc = cmd_gate($root, $mode, $cycle_arg);
        } elsif ($command eq 'convert-scan') {
            $rc = cmd_convert_scan($root);
        } elsif ($command eq 'verify-pkg') {
            $rc = cmd_verify_pkg($root, $pkg_dir_arg, $anon, $do_compile);
        } else {
            $rc = 1;
        }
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
