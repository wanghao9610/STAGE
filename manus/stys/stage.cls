%% manus/stys/stage.cls — STAGE's default document class: a minimalist,
%% all-serif editorial academic preprint look.
%%
%% This file owns the LOOK: page geometry, typography, the open title header,
%% running header/footer, headings, captions, floats, and bibliography style.
%% It is the layer a venue's format replaces when stage-subm-packer converts a
%% manuscript; manus/main.tex keeps \documentclass{stys/stage}.
%%
%% It does NOT own the macros the writing skills emit. Those — \todo above all,
%% plus \parahead, \cmark, \tablestyle, \figref, and friends — live in
%% manus/stys/stage.sty, which main.tex loads next and which survives the swap.
%%
%% Class options
%%   onecolumn | twocolumn   column layout (default onecolumn)
%%   anon                    render the title header anonymously: authors become
%%                           "Anonymous Authors"; affiliations, contribution
%%                           notes, logo, footer, date, and links are suppressed
%%   10pt | 11pt | 12pt      base font size (default 11pt onecolumn, 10pt twocolumn)
%%   a4paper | letterpaper   paper size (default a4paper)
%%   compactbib              use \footnotesize and tight \bibsep in onecolumn too
%%                           (twocolumn enables this automatically)
%%   everything else         forwarded to article unchanged
\NeedsTeXFormat{LaTeX2e}
\ProvidesClass{stys/stage}[2026/12/20 STAGE minimalist editorial preprint class]

%% ---------------------------------------------------------------------------
%% Options
%% ---------------------------------------------------------------------------
\newif\ifsa@anon
\newif\ifsa@twocol
\newif\ifsa@fontsize
\newif\ifsa@papersize
\newif\ifsa@compactbib
\sa@anonfalse
\sa@twocolfalse
\sa@fontsizefalse
\sa@papersizefalse
\sa@compactbibfalse

\DeclareOption{anon}{\sa@anontrue}
\DeclareOption{twocolumn}{\sa@twocoltrue\PassOptionsToClass{twocolumn}{article}}
\DeclareOption{onecolumn}{\sa@twocolfalse\PassOptionsToClass{onecolumn}{article}}
\DeclareOption{compactbib}{\sa@compactbibtrue}
\DeclareOption{10pt}{\sa@fontsizetrue\PassOptionsToClass{10pt}{article}}
\DeclareOption{11pt}{\sa@fontsizetrue\PassOptionsToClass{11pt}{article}}
\DeclareOption{12pt}{\sa@fontsizetrue\PassOptionsToClass{12pt}{article}}
\DeclareOption{a4paper}{\sa@papersizetrue\PassOptionsToClass{a4paper}{article}}
\DeclareOption{letterpaper}{\sa@papersizetrue\PassOptionsToClass{letterpaper}{article}}
\DeclareOption{a5paper}{\sa@papersizetrue\PassOptionsToClass{a5paper}{article}}
\DeclareOption{b5paper}{\sa@papersizetrue\PassOptionsToClass{b5paper}{article}}
\DeclareOption{legalpaper}{\sa@papersizetrue\PassOptionsToClass{legalpaper}{article}}
\DeclareOption{executivepaper}{\sa@papersizetrue\PassOptionsToClass{executivepaper}{article}}
\DeclareOption*{\PassOptionsToClass{\CurrentOption}{article}}
\ProcessOptions\relax

\ifsa@papersize\else
  \PassOptionsToClass{a4paper}{article}
\fi
\ifsa@fontsize\else
  \ifsa@twocol
    \PassOptionsToClass{10pt}{article}
  \else
    \PassOptionsToClass{11pt}{article}
  \fi
\fi

\LoadClass{article}

%% ---------------------------------------------------------------------------
%% Page geometry and paragraph rhythm
%% ---------------------------------------------------------------------------
%% - onecolumn: spacious A4 editorial margins (2.45 cm) and airy paragraph skip
%% - twocolumn: compact conference-ready margins (1.80 cm) with classic indent
\if@twocolumn
  \RequirePackage[
    top=2.32cm,
    bottom=2.46cm,
    left=1.80cm,
    right=1.80cm,
    columnsep=0.68cm,
    headheight=15pt,
    headsep=15.5pt,
    footskip=29.1pt
  ]{geometry}
  \setlength{\parindent}{1em}
  \setlength{\parskip}{0pt}
\else
  \RequirePackage[
    top=2.54cm,
    bottom=2.68cm,
    left=2.45cm,
    right=2.45cm,
    headheight=15pt,
    headsep=16pt,
    footskip=30.6pt
  ]{geometry}
  \RequirePackage[skip=0.52\baselineskip,indent=0pt]{parskip}
\fi

\RequirePackage{textcomp}
\RequirePackage{placeins}
\RequirePackage{setspace}
\RequirePackage{etoolbox}
\RequirePackage{iftex}
\RequirePackage[english]{babel}

%% Two-column aligns bottoms to the baseline grid; onecolumn stays ragged with
%% soft widow/orphan penalties so large floats never stretch paragraph spacing.
\widowpenalty=300
\clubpenalty=300
\displaywidowpenalty=300
\if@twocolumn
  \flushbottom
\else
  \raggedbottom
\fi

%% ---------------------------------------------------------------------------
%% All-serif typography: XCharter + XCharter math + Inconsolata monospace
%% ---------------------------------------------------------------------------
%% Load amsmath/amsfonts/amssymb before font/math packages so newtxmath
%% integrates cleanly; load bm after newtxmath so bold math binds to it.
\RequirePackage{amsmath,amsfonts,amssymb,mathtools,amsthm}

\ifPDFTeX
  \RequirePackage[utf8]{inputenc}
  \IfFileExists{XCharter.sty}{%
    \RequirePackage{XCharter}%
    \IfFileExists{newtxmath.sty}{%
      \let\Bbbk\relax
      \let\openbox\relax
      \RequirePackage[xcharter,vvarbb]{newtxmath}%
    }{}%
  }{%
    \RequirePackage[T1]{fontenc}%
    \RequirePackage{lmodern}%
  }%
  \IfFileExists{zi4.sty}{%
    \RequirePackage[scaled=0.90]{zi4}%
  }{%
    \renewcommand*\ttdefault{cmvtt}%
  }%
\else
  \RequirePackage{lmodern}
  \IfFileExists{XCharter.sty}{%
    \RequirePackage{XCharter}%
    \@ifpackageloaded{fontspec}{%
      \IfFontExistsTF{Inconsolatazi4-Regular.otf}{%
        \setmonofont{Inconsolatazi4}[%
          Extension=.otf,%
          UprightFont=*-Regular,%
          BoldFont=*-Bold,%
          AutoFakeSlant=0.18,%
          Scale=0.90%
        ]%
      }{}%
    }{}%
  }{}%
\fi

\RequirePackage{bm}
\RequirePackage{microtype}

\newdimen\sa@gridstep
\newskip\sa@secbefore
\if@twocolumn
  \linespread{1.04}\normalsize
  \sa@gridstep=\baselineskip
  \sa@secbefore=\sa@gridstep plus 0.35\sa@gridstep minus 0.15\sa@gridstep
  \geometry{heightrounded}
\else
  \linespread{1.12}\normalsize
  \geometry{heightrounded}
\fi

%% ---------------------------------------------------------------------------
%% Floats, tables, lists, utilities
%% ---------------------------------------------------------------------------
%% Content-level packages are loaded again by stys/stage.sty without options so
%% section and table files also compile under a venue class.
\RequirePackage{xspace}
\RequirePackage{graphicx}
\RequirePackage{subcaption}
\RequirePackage{booktabs}
\RequirePackage{array}
\RequirePackage{tabularx}
\RequirePackage{multirow}
\RequirePackage{makecell}
\RequirePackage{colortbl}
\RequirePackage{nicematrix}
\RequirePackage{siunitx}
\RequirePackage{enumitem}
\RequirePackage{pifont}

\setlist[itemize]{
  leftmargin=1.4em,
  itemsep=2.5pt,
  topsep=4pt,
  parsep=0pt,
  label={\raisebox{0.12ex}{\scriptsize\color{mutedfg}\textbullet}}
}
\setlist[enumerate]{
  leftmargin=1.6em,
  itemsep=2.5pt,
  topsep=4pt,
  parsep=0pt
}

%% ---------------------------------------------------------------------------
%% Editorial ink palette and optional restrained accent themes
%% ---------------------------------------------------------------------------
%% Headings, titles, and body text remain pure editorial ink. \papercolor sets
%% the restrained accent applied to hyperlinks and citations:
%%   black (charcoal ink, default) | blue (calm slate blue) | green (deep pine)
\RequirePackage{xcolor}

\definecolor{inkfg}{HTML}{111111}
\definecolor{mutedfg}{HTML}{52525B}
\definecolor{headerfg}{HTML}{3F3F46}
\definecolor{rulefg}{HTML}{52525B}
\definecolor{iconfg}{HTML}{71717A}
\definecolor{dotfg}{HTML}{A1A1AA}
\definecolor{rulelight}{HTML}{D4D4D8}

\definecolor{stageblack}{HTML}{1F2937}
\definecolor{stageblue}{HTML}{1E4B7A}
\definecolor{stagegreen}{HTML}{1D5A4A}
\colorlet{accentcolor}{stageblack}

\newcommand{\sa@theme@black}{\colorlet{accentcolor}{stageblack}}
\newcommand{\sa@theme@blue}{\colorlet{accentcolor}{stageblue}}
\newcommand{\sa@theme@green}{\colorlet{accentcolor}{stagegreen}}
\newcommand{\papercolor}[1]{%
  \@ifundefined{sa@theme@#1}{%
    \ClassError{stys/stage}{Unknown paper color `#1'}{Available colors are black, blue, and green.}%
  }{%
    \csname sa@theme@#1\endcsname
    \@ifpackageloaded{hyperref}{%
      \hypersetup{linkcolor=accentcolor,citecolor=accentcolor,urlcolor=accentcolor}%
    }{}%
  }%
}
\papercolor{black}

\color{inkfg}

%% ---------------------------------------------------------------------------
%% Links, bibliography, algorithms, cleveref, and lint page hooks
%% ---------------------------------------------------------------------------
\RequirePackage{url}
\RequirePackage[numbers,sort&compress]{natbib}
\RequirePackage{hyperref}
\RequirePackage{algorithm}
\RequirePackage{algpseudocode}

%% Algorithm line numbers read <algorithm>.<line>, so a line label is
%% self-locating across algorithms.
\renewcommand{\theALG@line}{\thealgorithm.\arabic{ALG@line}}
\renewcommand{\theHALG@line}{\thealgorithm.\arabic{ALG@line}}
\renewcommand{\algorithmicrequire}{\textbf{Input:}}
\renewcommand{\algorithmicensure}{\textbf{Output:}}

\newcommand{\sa@alg@target}{}
\newcommand{\sa@algline@ref}[1]{Algorithm~\ref{#1}}
\newcommand{\sa@algonly@ref}{Algorithm~\ref{\sa@alg@target}}
\newcommand{\sa@algref@check}{%
  \ifx\sa@next\bgroup
    \expandafter\sa@algline@ref
  \else
    \expandafter\sa@algonly@ref
  \fi
}
\DeclareRobustCommand{\algref}[1]{%
  \def\sa@alg@target{#1}%
  \futurelet\sa@next\sa@algref@check
}

\RequirePackage[capitalise,noabbrev,nameinlink]{cleveref}

%% Page-boundary markers for execs/scpts/lint.sh.
\ifdefined\AddToHook
  \AddToHook{env/thebibliography/before}{%
    \par
    \if@firstcolumn
      \ifdim\pagetotal=0pt
        \ifdim\@colroom=\@colht
          \label{stage@refs@top}%
        \fi
      \fi
    \fi
    \label{stage@bodyend}%
  }%
  \AddToHook{env/thebibliography/begin}{%
    \label{stage@refs}%
  }%
\fi

\hypersetup{
  colorlinks=true,
  linkcolor=accentcolor,
  citecolor=accentcolor,
  urlcolor=accentcolor
}

\if@twocolumn
  \def\bibfont{\footnotesize}
  \setlength{\bibsep}{1.5pt plus 0.5pt minus 0.5pt}
\else
  \ifsa@compactbib
    \def\bibfont{\footnotesize}
    \setlength{\bibsep}{1.5pt plus 0.5pt minus 0.5pt}
  \else
    \def\bibfont{\small}
    \setlength{\bibsep}{2.5pt plus 1pt minus 0.5pt}
  \fi
\fi

%% Subtle footnote rule matching editorial hairlines.
\renewcommand{\footnoterule}{%
  \kern-3pt
  {\color{rulelight}\hrule width 0.30\columnwidth height 0.4pt}%
  \kern2.6pt
}

%% ---------------------------------------------------------------------------
%% Twin-hairline running header & footer (page 1 hides folio, supports logo/footer)
%% ---------------------------------------------------------------------------
\RequirePackage{fancyhdr}

\newsavebox{\sa@headbox}
\newcommand{\sa@shorttitle}{}
\newcommand{\shorttitle}[1]{\gdef\sa@shorttitle{#1}}
\newcommand{\sa@runningtitle}{%
  \begingroup
    \def\\{ }%
    \ifdefempty{\sa@shorttitle}{\sa@title}{\sa@shorttitle}%
  \endgroup
}
\newcommand{\sa@printrunningtitle}{%
  \sbox{\sa@headbox}{\footnotesize\textcolor{headerfg}{\sa@runningtitle}}%
  \ifdim\wd\sa@headbox>\headwidth
    \resizebox{\headwidth}{!}{\usebox{\sa@headbox}}%
  \else
    \usebox{\sa@headbox}%
  \fi
}
\newcommand{\sa@setrules}{%
  \renewcommand{\headrulewidth}{0.45pt}%
  \renewcommand{\footrulewidth}{0.45pt}%
  \if@twocolumn
    \renewcommand{\footruleskip}{2.6pt}%
  \else
    \renewcommand{\footruleskip}{2.7pt}%
  \fi
  \renewcommand{\headrule}{%
    {\color{rulefg}\hrule\@height\headrulewidth\@width\headwidth\vskip-\headrulewidth}%
  }%
  \@ifpackagelater{fancyhdr}{2021/01/01}{%
    \renewcommand{\footrule}{%
      {\color{rulefg}\hrule\@width\headwidth\@height\footrulewidth}%
    }%
  }{%
    \renewcommand{\footrule}{%
      \vskip-\footruleskip\vskip-\footrulewidth
      {\color{rulefg}\hrule\@width\headwidth\@height\footrulewidth}%
      \vskip\footruleskip
    }%
  }%
}

\fancypagestyle{stage@body}{%
  \fancyhf{}%
  \fancyhead[C]{\sa@printrunningtitle}%
  \fancyfoot[R]{\footnotesize\textcolor{headerfg}{\thepage}}%
  \sa@setrules
}
\fancypagestyle{stage@first}{%
  \fancyhf{}%
  \fancyhead[L]{\ifdefempty{\sa@logo}{}{\raisebox{0pt}[9pt][0pt]{\sa@logo}}}%
  \fancyhead[R]{\footnotesize\textcolor{headerfg}{\ifdefempty{\sa@paperdate}{\phantom{1}}{\sa@paperdate}}}%
  \fancyfoot[L]{\footnotesize\textcolor{headerfg}{\sa@paperfooter}}%
  \fancyfoot[R]{\footnotesize\phantom{1}}%
  \sa@setrules
}
\pagestyle{stage@body}

%% ---------------------------------------------------------------------------
%% Headings and captions
%% ---------------------------------------------------------------------------
\RequirePackage{titlesec}

\if@twocolumn
  \titleformat{\section}
    {\fontsize{12}{14.5}\selectfont\bfseries\color{inkfg}}
    {\thesection.}
    {0.55em}
    {}
  \titleformat{\subsection}
    {\fontsize{10.5}{13}\selectfont\bfseries\color{inkfg}}
    {\thesubsection.}
    {0.50em}
    {}
  \titleformat{\subsubsection}
    {\fontsize{9.8}{12.5}\selectfont\bfseries\color{inkfg}}
    {\thesubsubsection.}
    {0.45em}
    {}
\else
  \titleformat{\section}
    {\fontsize{13.5}{16.5}\selectfont\bfseries\color{inkfg}}
    {\thesection.}
    {0.55em}
    {}
  \titleformat{\subsection}
    {\fontsize{11.5}{14.5}\selectfont\bfseries\color{inkfg}}
    {\thesubsection.}
    {0.50em}
    {}
  \titleformat{\subsubsection}
    {\fontsize{10.5}{13.5}\selectfont\bfseries\color{inkfg}}
    {\thesubsubsection.}
    {0.45em}
    {}
\fi

\if@twocolumn
  \titlespacing*{\section}{0pt}{\sa@secbefore}{\sa@gridstep}
\else
  \titlespacing*{\section}{0pt}{2.3ex plus 0.4ex minus 0.2ex}{0.95ex plus 0.15ex}
\fi
\titlespacing*{\subsection}{0pt}{1.75ex plus 0.3ex minus 0.15ex}{0.65ex plus 0.12ex}
\titlespacing*{\subsubsection}{0pt}{1.35ex plus 0.25ex minus 0.1ex}{0.45ex plus 0.1ex}

\RequirePackage{caption}
\DeclareCaptionLabelSeparator{bar}{\enspace\textcolor{mutedfg}{|}\enspace}
\captionsetup{
  format=plain,
  labelfont={rm,md,color=inkfg},
  textfont={rm,color=inkfg},
  labelsep=bar,
  font=small,
  skip=7pt,
  singlelinecheck=false
}
\captionsetup[table]{position=top,skip=7pt}
\captionsetup[algorithm]{
  labelfont={rm,md,color=inkfg},
  textfont={rm,color=inkfg},
  labelsep=bar,
  font=small
}

%% Balanced float spacing so pages breathe without excess gaps.
\setlength{\floatsep}{12pt plus 2pt minus 2pt}
\setlength{\textfloatsep}{15pt plus 2pt minus 3pt}
\setlength{\intextsep}{12pt plus 2pt minus 2pt}
\setlength{\dblfloatsep}{12pt plus 2pt minus 2pt}
\setlength{\dbltextfloatsep}{15pt plus 2pt minus 3pt}

%% ---------------------------------------------------------------------------
%% Open editorial title header (no boxes, no abstract rules)
%% ---------------------------------------------------------------------------
%% Collected in the preamble and typeset once by \maketitle:
%%   \title{...}                 the title (\shorttitle{...} optional for header)
%%   \paperlogo[height]{file}    optional page-1 top-left logo (default 0.40cm)
%%   \paperfooter{...}           optional page-1 bottom-left note (e.g. Preprint.)
%%   \paperdate{...} / \date{}   optional page-1 top-right date
%%   \author[1,\ast]{Name}       repeatable; optional argument keys superscripts
%%   \affiliation[1]{...}        repeatable
%%   \contribution[\ast]{...}    repeatable footnote-style notes
%%   \abstract{...}              preamble command (\input{secs/00_abstract})
%%   \keywords{...}              optional comma/semicolon-separated terms
%%   \code \project \dataset \model \demo \video \blog \paper \slides
%%   \correspondence{\email{}}   compact inline metadata links row
%%   \metadata[label]{value}     arbitrary entry in the links row
\newcommand{\sa@title}{Untitled Paper}
\newcommand{\sa@logo}{}
\newcommand{\sa@paperfooter}{}
\newcommand{\sa@authorlist}{}
\newcommand{\sa@affiliationlist}{}
\newcommand{\sa@contributionlist}{}
\newcommand{\sa@abstract}{}
\newcommand{\sa@keywords}{}
\newcommand{\sa@paperdate}{}
\newcommand{\sa@metadatalist}{}

\newsavebox{\sa@titlebox}
\newsavebox{\sa@metadotbox}
\newlength{\sa@titleheightlimit}

\newcommand{\sa@sups}[1]{%
  \ifblank{#1}{}{\textsuperscript{\normalfont\scriptsize\textcolor{mutedfg}{\ensuremath{#1}}}}%
}
\newcommand{\sa@authorformat}[2][]{%
  {\bfseries\fontsize{10.2}{13}\selectfont\textcolor{inkfg}{#2}\sa@sups{#1}}%
}
\newcommand{\sa@affiliationformat}[2][]{%
  {\fontsize{9.2}{12.2}\selectfont\textcolor{mutedfg}{\sa@sups{#1}#2}}%
}
\newcommand{\sa@contributionformat}[2][]{%
  {\fontsize{8.6}{11.5}\selectfont\textcolor{mutedfg}{\sa@sups{#1}\textit{#2}}}%
}

%% Monochrome micro-icons for the links row; falls back to muted text labels
%% when fontawesome5 is absent.
\newcommand{\sa@icon}[1]{\raisebox{-0.04ex}{\fontsize{8.0}{10}\selectfont#1}}
\IfFileExists{fontawesome5.sty}{%
  \RequirePackage{fontawesome5}
  \newcommand{\sa@codeprefix}{\sa@icon{\faGithub}}
  \newcommand{\sa@projectprefix}{\sa@icon{\faIcon[regular]{compass}}}
  \newcommand{\sa@datasetprefix}{\sa@icon{\faIcon[regular]{folder-open}}}
  \newcommand{\sa@modelprefix}{\sa@icon{\faIcon{cube}}}
  \newcommand{\sa@demoprefix}{\sa@icon{\faIcon[regular]{window-maximize}}}
  \newcommand{\sa@videoprefix}{\sa@icon{\faIcon[regular]{play-circle}}}
  \newcommand{\sa@blogprefix}{\sa@icon{\faIcon[regular]{newspaper}}}
  \newcommand{\sa@paperprefix}{\sa@icon{\faIcon[regular]{file-alt}}}
  \newcommand{\sa@slidesprefix}{\sa@icon{\faIcon[regular]{clone}}}
  \newcommand{\sa@contactprefix}{\sa@icon{\faIcon[regular]{envelope}}}
}{%
  \newcommand{\sa@codeprefix}{Code:}
  \newcommand{\sa@projectprefix}{Project:}
  \newcommand{\sa@datasetprefix}{Data:}
  \newcommand{\sa@modelprefix}{Model:}
  \newcommand{\sa@demoprefix}{Demo:}
  \newcommand{\sa@videoprefix}{Video:}
  \newcommand{\sa@blogprefix}{Blog:}
  \newcommand{\sa@paperprefix}{Paper:}
  \newcommand{\sa@slidesprefix}{Slides:}
  \newcommand{\sa@contactprefix}{Contact:}
}

\newsavebox{\sa@metaitembox}
\newcommand{\sa@metadataformat}[2][]{%
  \sbox{\sa@metaitembox}{%
    \ifblank{#1}{}{{\fontsize{8.1}{10.5}\selectfont\textcolor{iconfg}{#1}}\hspace{0.38em}}%
    {\fontsize{8.4}{11}\selectfont\textcolor{accentcolor}{#2}}%
  }%
  \ifdim\wd\sa@metaitembox>\linewidth
    {%
      \ifblank{#1}{}{\mbox{\fontsize{8.1}{10.5}\selectfont\textcolor{iconfg}{#1}}\nobreak\hspace{0.38em}\nobreak}%
      {\fontsize{8.4}{11}\selectfont\textcolor{accentcolor}{#2}}%
    }%
  \else
    \usebox{\sa@metaitembox}%
  \fi
}

\newcommand{\sa@authorsep}{,\hspace{0.42em}}
%% Disappearing leader separator for affiliations so line wraps never leave a
%% trailing middot; metadata links separate with airy whitespace.
\newcommand{\sa@dotsep}{%
  \sbox{\sa@metadotbox}{\hspace{0.55em}\textcolor{dotfg}{\textperiodcentered}\hspace{0.55em}}%
  \cleaders\copy\sa@metadotbox\hskip\wd\sa@metadotbox\relax
}
\newcommand{\sa@affiliationsep}{\sa@dotsep}
\newcommand{\sa@contributionsep}{\hspace{0.85em}}
\newcommand{\sa@metadatasep}{\hspace{1.25em}\allowbreak}

\renewcommand{\title}[1]{\gdef\sa@title{#1}}
\newcommand{\paperlogo}[2][0.40cm]{%
  \ifblank{#2}{\gdef\sa@logo{}}{\gdef\sa@logo{\includegraphics[height=#1]{#2}}}%
}
\newcommand{\paperfooter}[1]{\gdef\sa@paperfooter{#1}}
\renewcommand{\author}[2][]{%
  \ifdefempty{\sa@authorlist}
    {\gdef\sa@authorlist{\sa@authorformat[#1]{#2}}}
    {\gappto\sa@authorlist{\sa@authorsep\sa@authorformat[#1]{#2}}}%
}
\newcommand{\affiliation}[2][]{%
  \ifdefempty{\sa@affiliationlist}
    {\gdef\sa@affiliationlist{\sa@affiliationformat[#1]{#2}}}
    {\gappto\sa@affiliationlist{\sa@affiliationsep\sa@affiliationformat[#1]{#2}}}%
}
\newcommand{\contribution}[2][]{%
  \ifdefempty{\sa@contributionlist}
    {\gdef\sa@contributionlist{\sa@contributionformat[#1]{#2}}}
    {\gappto\sa@contributionlist{\sa@contributionsep\sa@contributionformat[#1]{#2}}}%
}
\renewcommand{\abstract}[1]{\gdef\sa@abstract{#1}}
\newcommand{\keywords}[1]{\gdef\sa@keywords{#1}}
\newcommand{\metadata}[2][]{%
  \ifdefempty{\sa@metadatalist}
    {\gdef\sa@metadatalist{\sa@metadataformat[#1]{#2}}}
    {\gappto\sa@metadatalist{\sa@metadatasep\sa@metadataformat[#1]{#2}}}%
}

%% Visually strip leading http(s):// in printed links while keeping full href targets.
\ExplSyntaxOn
\cs_generate_variant:Nn \str_replace_all:Nnn { Nee }
\cs_new_protected:Npn \sa@displayurl #1
  {
    \str_set:Nn \l_tmpa_str {#1}
    \str_if_eq:eeTF { \str_range:Nnn \l_tmpa_str { 1 } { 8 } } { https:// }
      { \str_set:Ne \l_tmpa_str { \str_range:Nnn \l_tmpa_str { 9 } { -1 } } }
      {
        \str_if_eq:eeTF { \str_range:Nnn \l_tmpa_str { 1 } { 7 } } { http:// }
          { \str_set:Ne \l_tmpa_str { \str_range:Nnn \l_tmpa_str { 8 } { -1 } } }
          { }
      }
    \str_replace_all:Nee \l_tmpa_str { \c_backslash_str \c_hash_str } { \c_hash_str }
    \str_replace_all:Nee \l_tmpa_str { \c_backslash_str \c_percent_str } { \c_percent_str }
    \str_replace_all:Nee \l_tmpa_str { \c_backslash_str _ } { _ }
    \str_replace_all:Nee \l_tmpa_str { \c_backslash_str & } { & }
    \exp_args:NV \nolinkurl \l_tmpa_str
  }
\ExplSyntaxOff

\newcommand{\sa@metadataurl}[1]{\href{#1}{\textcolor{accentcolor}{\sa@displayurl{#1}}}}
\newcommand{\email}[1]{\href{mailto:#1}{\textcolor{accentcolor}{\nolinkurl{#1}}}}
\newcommand{\code}[1]{\metadata[\sa@codeprefix]{\sa@metadataurl{#1}}}
\newcommand{\project}[1]{\metadata[\sa@projectprefix]{\sa@metadataurl{#1}}}
\newcommand{\dataset}[1]{\metadata[\sa@datasetprefix]{\sa@metadataurl{#1}}}
\newcommand{\model}[1]{\metadata[\sa@modelprefix]{\sa@metadataurl{#1}}}
\newcommand{\demo}[1]{\metadata[\sa@demoprefix]{\sa@metadataurl{#1}}}
\newcommand{\video}[1]{\metadata[\sa@videoprefix]{\sa@metadataurl{#1}}}
\newcommand{\blog}[1]{\metadata[\sa@blogprefix]{\sa@metadataurl{#1}}}
\newcommand{\paper}[1]{\metadata[\sa@paperprefix]{\sa@metadataurl{#1}}}
\newcommand{\slides}[1]{\metadata[\sa@slidesprefix]{\sa@metadataurl{#1}}}
\newcommand{\correspondence}[1]{\metadata[\sa@contactprefix]{#1}}
\newcommand{\paperdate}[1]{\gdef\sa@paperdate{#1}}
\renewcommand{\date}[1]{\paperdate{#1}}

\newcommand{\sa@applyanon}{%
  \ifsa@anon
    \gdef\sa@logo{}%
    \gdef\sa@paperfooter{}%
    \gdef\sa@authorlist{\sa@authorformat{Anonymous Authors}}%
    \gdef\sa@affiliationlist{}%
    \gdef\sa@contributionlist{}%
    \gdef\sa@paperdate{}%
    \gdef\sa@metadatalist{}%
  \else
    \ifdefempty{\sa@authorlist}
      {\gdef\sa@authorlist{\sa@authorformat{Anonymous Authors}}}{}%
  \fi
}

\if@twocolumn
  \newcommand{\sa@titlefont}{\fontsize{18.5}{22.5}\selectfont\bfseries\color{inkfg}}
  \newcommand{\sa@compacttitlefont}{\fontsize{16.5}{20}\selectfont\bfseries\color{inkfg}}
\else
  \newcommand{\sa@titlefont}{\fontsize{20.5}{25}\selectfont\bfseries\color{inkfg}}
  \newcommand{\sa@compacttitlefont}{\fontsize{18}{22}\selectfont\bfseries\color{inkfg}}
\fi

\newcommand{\sa@settitlebox}[1]{%
  \setbox\sa@titlebox=\vbox{%
    \hsize=\linewidth
    \parindent=0pt
    \parskip=0pt
    \hyphenpenalty=10000
    \exhyphenpenalty=10000
    #1%
    \global\sa@titleheightlimit=2.65\baselineskip
    \raggedright
    \strut\sa@title\strut\par
  }%
}
\newcommand{\sa@printtitle}{%
  \begingroup
    \sa@settitlebox{\sa@titlefont}%
    \ifdim\dimexpr\ht\sa@titlebox+\dp\sa@titlebox\relax>\sa@titleheightlimit
      \sa@settitlebox{\sa@compacttitlefont}%
    \fi
    \box\sa@titlebox
  \endgroup
}

\newcommand{\sa@maketitle}{%
  \begingroup
    \setlength{\parindent}{0pt}%
    \setlength{\parskip}{0pt}%
    \if@twocolumn
      \vspace*{4pt}%
    \else
      \vspace*{\dimexpr 2pt - \topskip\relax}%
    \fi
    {%
      \raggedright
      \hyphenpenalty=10000
      \exhyphenpenalty=10000
      \sa@printtitle
      \vspace{10pt}%
      {\setstretch{1.22}\sa@authorlist\par}%
      \ifdefempty{\sa@affiliationlist}{}{%
        \vspace{4.5pt}%
        {\setstretch{1.18}\sa@affiliationlist\par}%
      }%
      \ifdefempty{\sa@contributionlist}{}{%
        \vspace{2.5pt}%
        {\setstretch{1.15}\sa@contributionlist\par}%
      }%
      \ifdefempty{\sa@metadatalist}{}{%
        \vspace{7.5pt}%
        {\setstretch{1.25}\sa@metadatalist\par}%
      }%
    }%
    \ifdefempty{\sa@abstract}{}{%
      \vspace{16pt}%
      {\fontsize{10.5}{13}\selectfont\bfseries\textcolor{inkfg}{Abstract}\par}%
      \vspace{5pt}%
      {\if@twocolumn\fontsize{9.4}{13.2}\else\fontsize{10.2}{15.0}\fi\selectfont
       \color{inkfg}\sa@abstract\par}%
    }%
    \ifdefempty{\sa@keywords}{}{%
      \ifdefempty{\sa@abstract}{\vspace{12pt}}{\vspace{6.5pt}}%
      {\fontsize{9.0}{12}\selectfont
        {\bfseries\textcolor{mutedfg}{Keywords:}}\hspace{0.45em}%
        {\textcolor{inkfg}{\sa@keywords}}\par}%
    }%
  \endgroup
  \FloatBarrier
}

\renewcommand{\maketitle}{%
  \sa@applyanon
  \thispagestyle{stage@first}%
  \begingroup
    \def\\{ }%
    \hypersetup{pdftitle={\sa@title}}%
  \endgroup
  \if@twocolumn
    \twocolumn[\sa@maketitle\vspace{16pt}]%
  \else
    \sa@maketitle
    \vspace{8pt}%
  \fi
}

%% ---------------------------------------------------------------------------
%% Appendix divider
%% ---------------------------------------------------------------------------
\newcommand{\beginappendix}{%
  \clearpage
  \appendix
  \phantomsection
  \begingroup
    \setlength{\parindent}{0pt}%
    \setlength{\parskip}{0pt}%
    {\fontsize{14.5}{18}\selectfont\bfseries\textcolor{inkfg}{Appendix}\par}%
    \vspace{6pt}%
  \endgroup
  \label{stage@appx}%
  \addcontentsline{toc}{section}{Appendix}%
}

