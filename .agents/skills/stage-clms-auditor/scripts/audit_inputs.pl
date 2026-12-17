#!/usr/bin/env perl
# Bind a claims audit to repository contents, never to calendar dates.
#
# Run from the paper root. `snapshot` prints one frontmatter field; `check`
# reads CLAIMS reports and writes nothing. Exit 0: current, 2: changed,
# 1: unknown/error. The digest is deliberately project-wide even for a scoped
# audit: it proves freshness, not coverage or correctness, which remain the
# auditor's decisions.
#
# Core Perl 5 only (zero CPAN, zero Python).

use strict;
use warnings;
use Cwd qw(abs_path getcwd);
use Digest::SHA ();
use Encode qw(decode encode FB_CROAK);
use Fcntl qw(O_RDONLY S_ISREG);
use File::Spec ();

# ── Repository-specific configuration (top-level for STORY reuse) ────────────
my $DIGEST_DOMAIN          = "STAGE claims audit inputs v1\0";
my $ROOT_MARKER_DIR        = 'manus';
my $ROOT_MARKER_LABEL      = 'paper root (manus/ absent)';
my @FIXED_INPUTS           = (
    'manus/main.tex',
    'notes/claims.md',
    'notes/outline.md',
    'notes/adopt.md',
    'mates/MANIFEST.md',
);
my @REQUIRED_MANUS_SUBDIRS = ('secs', 'tabs', 'figs');
my %SKIP_MANUS_ROOT_DIRS   = (stys => 1);
my $INCLUDE_ALL_SUBDIR     = 'figs';
my $MANIFEST_REL           = 'mates/MANIFEST.md';
my $MANIFEST_PREFIX        = 'mates/';
my $DEFAULT_REPORTS_DIR    = 'wkdrs/reports';
my $DEFAULT_REPORT_RE      = qr/\ACLAIMS_.*\.md\z/;
my $NO_REPORT_MSG          = 'unknown: no claims audit report';
# ─────────────────────────────────────────────────────────────────────────────

sub usage {
    my ($fh) = @_;
    print {$fh} <<"USAGE";
Usage: audit_inputs.pl snapshot
       audit_inputs.pl check [--has-current-all] [REPORT ...]

Bind a claims audit to repository contents, never to calendar dates.
Exit codes: 0 = current, 2 = changed/stale, 1 = unknown/error.
USAGE
}

sub read_file_bytes {
    my ($path) = @_;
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

sub file_digest {
    my ($root, $rel) = @_;
    my $path = "$root/$rel";
    # An absent input is part of the snapshot; creating it invalidates the audit.
    # A dangling link or unreadable/non-regular input is unknown, not absent.
    if (!-e $path && !-l $path) {
        return 'missing';
    }
    my $real = abs_path($path);
    die "cannot resolve path: $rel\n" unless defined $real;
    if ($real ne $root && index($real, "$root/") != 0) {
        die "path escapes repository root: $rel\n";
    }
    my @st = stat($path);
    die "cannot stat $rel: $!\n" unless @st;
    if (!S_ISREG($st[2])) {
        die "not a regular file: $rel\n";
    }
    my $sha = Digest::SHA->new(256);
    sysopen(my $fh, $path, O_RDONLY) or die "cannot open $rel: $!\n";
    binmode($fh);
    while (1) {
        my $n = sysread($fh, my $chunk, 1024 * 1024);
        if (!defined $n) {
            close($fh);
            die "cannot read $rel: $!\n";
        }
        last if $n == 0;
        $sha->add($chunk);
    }
    close($fh);
    return $sha->hexdigest;
}

sub walk_manus {
    my ($root, $manus_dir, $rel_dir, $paths_ref) = @_;
    my $cur = $rel_dir eq '' ? $manus_dir : "$manus_dir/$rel_dir";
    opendir(my $dh, $cur) or die "cannot read directory $cur: $!\n";
    my @entries = sort grep { $_ ne '.' && $_ ne '..' } readdir($dh);
    closedir($dh);

    my (@dirs, @files);
    for my $name (@entries) {
        next if substr($name, 0, 1) eq '.';
        my $full = "$cur/$name";
        if (-d $full) {
            if ($rel_dir eq '' && $SKIP_MANUS_ROOT_DIRS{$name}) {
                next;
            }
            push @dirs, $name unless -l $full;
        } else {
            push @files, $name;
        }
    }

    my $in_all_subdir = (
        defined $INCLUDE_ALL_SUBDIR
        && $INCLUDE_ALL_SUBDIR ne ''
        && ($rel_dir eq $INCLUDE_ALL_SUBDIR || index($rel_dir, "$INCLUDE_ALL_SUBDIR/") == 0)
    );
    for my $name (@files) {
        if ($in_all_subdir || $name =~ /\.tex\z/) {
            my $rel = $rel_dir eq '' ? "$ROOT_MARKER_DIR/$name" : "$ROOT_MARKER_DIR/$rel_dir/$name";
            $paths_ref->{$rel} = 1;
        }
    }

    for my $d (@dirs) {
        my $sub_rel = $rel_dir eq '' ? $d : "$rel_dir/$d";
        walk_manus($root, $manus_dir, $sub_rel, $paths_ref);
    }
}

sub inputs_digest {
    my ($root) = @_;
    my %paths = map { $_ => 1 } @FIXED_INPUTS;
    my $manus_dir = "$root/$ROOT_MARKER_DIR";

    for my $dir (@REQUIRED_MANUS_SUBDIRS) {
        my $base = "$manus_dir/$dir";
        if ((-e $base || -l $base) && !-d $base) {
            die "not a directory: $ROOT_MARKER_DIR/$dir\n";
        }
    }

    walk_manus($root, $manus_dir, '', \%paths);

    my $manifest = "$root/$MANIFEST_REL";
    # Validate before reading so a FIFO cannot block a status check.
    file_digest($root, $MANIFEST_REL);
    if (-e $manifest) {
        my $raw = read_file_bytes($manifest);
        my $text = eval { decode('UTF-8', $raw, FB_CROAK) };
        die "invalid UTF-8 in $MANIFEST_REL: $@\n" if $@;
        for my $line (split /\r\n|\n|\r/, $text) {
            next unless index($line, '## ') == 0;
            my $key = substr($line, 3);
            $key =~ s/\A\s+|\s+\z//g;
            my @parts = split m{/}, $key;
            my $has_dotdot = grep { $_ eq '..' } @parts;
            if ($key eq '' || substr($key, 0, 1) eq '/' || $has_dotdot || index($key, '\\') >= 0) {
                die "invalid manifest path: '$key'\n";
            }
            $paths{"$MANIFEST_PREFIX$key"} = 1;
        }
    }

    my $sha = Digest::SHA->new(256);
    $sha->add($DIGEST_DOMAIN);
    for my $rel (sort keys %paths) {
        $sha->add(encode('UTF-8', $rel) . "\0");
        $sha->add(file_digest($root, $rel) . "\0");
    }
    return 'v1:' . $sha->hexdigest;
}

sub strip_yaml_scalar {
    my ($raw) = @_;
    my $value = $raw;
    $value =~ s/\A\s+|\s+\z//g;
    return '' if $value eq '';
    my $first = substr($value, 0, 1);
    if ($first eq "'" || $first eq '"') {
        my $end = index($value, $first, 1);
        if ($end != -1) {
            my $rest = substr($value, $end + 1);
            $rest =~ s/\A\s+|\s+\z//g;
            if ($rest eq '' || substr($rest, 0, 1) eq '#') {
                return substr($value, 1, $end - 1);
            }
        }
        return $value;
    }
    $value =~ s/(?:\A|\s+)#.*\z//;
    $value =~ s/\A\s+|\s+\z//g;
    return $value;
}

sub report_fields {
    my ($path) = @_;
    my @st = stat($path);
    die "cannot stat $path: $!\n" unless @st;
    if (!S_ISREG($st[2])) {
        die "report is not a regular file\n";
    }
    my $raw = read_file_bytes($path);
    my $text = eval { decode('UTF-8', $raw, FB_CROAK) };
    die "invalid UTF-8 in report: $@\n" if $@;
    my @lines = split /\r\n|\n|\r/, $text, -1;
    pop @lines if @lines && $lines[-1] eq '';
    if (!@lines) {
        die "report has no frontmatter\n";
    }
    my $first = $lines[0];
    $first =~ s/[ \t]+\z//;
    if ($first ne '---') {
        die "report has no frontmatter\n";
    }
    my %fields;
    for my $idx (1 .. $#lines) {
        my $line = $lines[$idx];
        (my $trimmed_r = $line) =~ s/[ \t]+\z//;
        if ($trimmed_r eq '---') {
            return \%fields;
        }
        if ($line =~ /\A(scope|inputs_sha256):\s*(.*?)\s*\z/) {
            my ($key, $value) = ($1, $2);
            if (exists $fields{$key}) {
                die "duplicate $key\n";
            }
            $fields{$key} = strip_yaml_scalar($value);
        }
    }
    die "report frontmatter is not closed\n";
}

sub main {
    my @args = @ARGV;
    my $mode;
    my $has_current_all = 0;
    my @reports;
    my $end_opts = 0;

    while (@args) {
        my $a = shift @args;
        if (!$end_opts && ($a eq '-h' || $a eq '--help')) {
            usage(*STDOUT);
            return 0;
        } elsif (!$end_opts && $a eq '--') {
            $end_opts = 1;
        } elsif (!$end_opts && $a eq '--has-current-all') {
            $has_current_all = 1;
        } elsif (!$end_opts && $a =~ /\A-/) {
            print STDERR "audit_inputs.pl: error: unrecognized argument: $a\n";
            return 2;
        } else {
            if (!defined $mode) {
                $mode = $a;
            } else {
                push @reports, $a;
            }
        }
    }

    if (!defined $mode || ($mode ne 'snapshot' && $mode ne 'check')) {
        print STDERR "audit_inputs.pl: error: mode must be 'snapshot' or 'check'\n";
        return 2;
    }
    if ($mode eq 'snapshot' && (@reports || $has_current_all)) {
        print STDERR "audit_inputs.pl: error: snapshot takes no report paths or --has-current-all\n";
        return 2;
    }

    my $root = abs_path(getcwd());
    if (!defined $root || !-d "$root/$ROOT_MARKER_DIR") {
        print STDERR "unknown: run from the $ROOT_MARKER_LABEL\n";
        return 1;
    }

    my $current = eval { inputs_digest($root) };
    if ($@) {
        (my $err = $@) =~ s/\s+\z//;
        print STDERR "unknown: cannot fingerprint audit inputs: $err\n";
        return 1;
    }

    if ($mode eq 'snapshot') {
        print "inputs_sha256: $current\n";
        return 0;
    }

    if (!@reports) {
        if (-d $DEFAULT_REPORTS_DIR && opendir(my $dh, $DEFAULT_REPORTS_DIR)) {
            my @found = sort grep { $_ =~ $DEFAULT_REPORT_RE } readdir($dh);
            closedir($dh);
            @reports = map { "$DEFAULT_REPORTS_DIR/$_" } @found;
        }
    }

    if (!@reports) {
        print "$NO_REPORT_MSG\n";
        return 1;
    }

    my $result = 0;
    my $saw_current_all = 0;
    my $had_unknown = 0;
    for my $report (@reports) {
        my $fields = eval { report_fields($report) };
        if ($@) {
            (my $err = $@) =~ s/\s+\z//;
            print "$report: unknown ($err)\n";
            $had_unknown = 1;
            $result = 1;
            next;
        }
        my $expected = exists $fields->{inputs_sha256} ? $fields->{inputs_sha256} : '';
        my $scope    = exists $fields->{scope} ? $fields->{scope} : '';
        if ($expected !~ /\Av1:[0-9a-f]{64}\z/ || $scope eq '') {
            print "$report: unknown (missing or invalid inputs_sha256 / scope; re-audit)\n";
            $had_unknown = 1;
            $result = 1;
            next;
        }
        my $state = ($expected eq $current) ? 'current' : 'stale';
        print "$report: $state (scope: $scope)\n";
        if ($state eq 'current' && $scope eq 'all') {
            $saw_current_all = 1;
        }
        if ($state eq 'stale' && $result == 0) {
            $result = 2;
        }
    }

    if ($has_current_all) {
        return 0 if $saw_current_all;
        return $had_unknown ? 1 : 2;
    }
    return $result;
}

exit(main());
