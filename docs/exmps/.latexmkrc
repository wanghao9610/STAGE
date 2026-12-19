# Allow direct `latexmk` invocations inside docs/exmps/ to resolve stys/stage.*
# and stage.bst from ../../manus without an out-of-tree symlink.
# Keep '.' and docs/exmps/ first so ./main.tex never resolves to ../../manus/main.tex.
use Cwd qw(abs_path getcwd);
use File::Basename qw(dirname);

my $exmps_dir = (-f __FILE__) ? abs_path(dirname(__FILE__)) : getcwd();
my $manus_dir = abs_path("$exmps_dir/../../manus");
if (defined $manus_dir && -d $manus_dir) {
    my $cur_tex = $ENV{TEXINPUTS} // '';
    $cur_tex .= ':' if $cur_tex ne '' && $cur_tex !~ /:\z/;
    $ENV{TEXINPUTS} = ".:$exmps_dir:$manus_dir:$manus_dir/stys//:$cur_tex";

    my $cur_bst = $ENV{BSTINPUTS} // '';
    $cur_bst .= ':' if $cur_bst ne '' && $cur_bst !~ /:\z/;
    $ENV{BSTINPUTS} = ".:$manus_dir/stys//:$cur_bst";
}
my $cur_bib = $ENV{BIBINPUTS} // '';
$cur_bib .= ':' if $cur_bib ne '' && $cur_bib !~ /:\z/;
$ENV{BIBINPUTS} = ".:$exmps_dir:$cur_bib";
