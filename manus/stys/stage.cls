%% manus/stys/stage.cls — STAGE's default document class: a minimalist,
%% all-serif editorial academic preprint look.
%%
%% This file owns the LOOK: page geometry, typography, the open title header,
%% running header/footer, headings, captions, floats, visual callout boxes,
%% and bibliography style. It is the layer a venue's format replaces when
%% stage-subm-packer converts a manuscript; manus/main.tex keeps
%% \documentclass{stys/stage}.
%%
%% It does NOT own the macros the writing skills emit. Those — \todo above all,
%% plus \parahead, \cmark, \tablestyle, \bandedtable, theorems, listings,
%% \figref, and venue-portable fallbacks — live in manus/stys/stage.sty, which
%% main.tex loads next and which survives the swap.
%%
%% Class options
%%   onecolumn | twocolumn   column layout (default onecolumn)
%%   anon                    render anonymously: authors become "Anonymous
%%                           Authors"; affiliations, contribution notes, logo,
%%                           footer, date, links, pdfauthor, acknowledgments,
%%                           and contributions environments are suppressed
%%   toc                     insert standalone \papertoc page after \maketitle
%%   numbers | authoryear    natbib citation style (default numbers)
%%   nobib | biblatex        skip natbib so biblatex or a custom bib can load
%%   10pt | 11pt | 12pt      base font size (default 11pt onecolumn, 10pt twocolumn)
%%   a4paper | letterpaper   paper size (default a4paper)
%%   compactbib              use \footnotesize and tight \bibsep in onecolumn too
%%                           (twocolumn enables this automatically)
%%   everything else         forwarded to article unchanged
\NeedsTeXFormat{LaTeX2e}
\ProvidesClass{stys/stage}[2026/12/25 STAGE minimalist editorial preprint class]

%% ---------------------------------------------------------------------------
%% Options
%% ---------------------------------------------------------------------------
\newif\ifsa@anon
\newif\ifsa@toc
\newif\ifsa@twocol
\newif\ifsa@fontsize
\newif\ifsa@papersize
\newif\ifsa@compactbib
\newif\ifsa@authoryear
\newif\ifsa@natbib
\sa@anonfalse
\sa@tocfalse
\sa@twocolfalse
\sa@fontsizefalse
\sa@papersizefalse
\sa@compactbibfalse
\sa@authoryearfalse
\sa@natbibtrue

\DeclareOption{anon}{\sa@anontrue}
\DeclareOption{toc}{\sa@toctrue}
\DeclareOption{twocolumn}{\sa@twocoltrue\PassOptionsToClass{twocolumn}{article}}
\DeclareOption{onecolumn}{\sa@twocolfalse\PassOptionsToClass{onecolumn}{article}}
\DeclareOption{compactbib}{\sa@compactbibtrue}
\DeclareOption{numbers}{\sa@authoryearfalse\sa@natbibtrue}
\DeclareOption{authoryear}{\sa@authoryeartrue\sa@natbibtrue}
\DeclareOption{nobib}{\sa@natbibfalse}
\DeclareOption{biblatex}{\sa@natbibfalse}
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
%% - onecolumn: comfortable editorial measure on A4 (2.90 cm L/R → ~78-82 cpl)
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
    top=2.50cm,
    bottom=2.62cm,
    left=2.90cm,
    right=2.90cm,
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

%% Ragged bottom in both layouts with soft widow/orphan penalties so floats and
%% short subsections never stretch column spacing or trigger Underfull \vbox.
\widowpenalty=300
\clubpenalty=300
\displaywidowpenalty=300
\raggedbottom

%% Top-align float-only columns and pages cleanly without per-manuscript hacks.
\setlength{\@fptop}{0pt}
\setlength{\@fpsep}{12pt}
\setlength{\@dblfptop}{0pt}
\setlength{\@dblfpsep}{12pt}

%% ---------------------------------------------------------------------------
%% Editorial typography: XCharter + XCharter math + Source Sans Pro + Inconsolata
%% ---------------------------------------------------------------------------
%% Load amsmath/amsfonts/amssymb/mathtools/amsthm before font and math packages
%% so newtxmath integrates cleanly; load bm after newtxmath so bold math binds.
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
  \IfFileExists{sourcesanspro.sty}{%
    \RequirePackage[scale=0.92]{sourcesanspro}%
  }{%
    \IfFileExists{inter.sty}{%
      \RequirePackage[scale=0.88]{inter}%
    }{}%
  }%
  \IfFileExists{zi4.sty}{%
    \RequirePackage[scaled=0.90]{zi4}%
  }{%
    \renewcommand*\ttdefault{cmvtt}%
  }%
\else
  %% Pass no-math to fontspec and load newtxmath before XCharter sets TU
  %% fontspec families so XeLaTeX and LuaLaTeX compile with zero OT1 warnings
  %% and matching XCharter math glyphs.
  \PassOptionsToPackage{no-math}{fontspec}
  \IfFileExists{XCharter.sty}{%
    \IfFileExists{newtxmath.sty}{%
      \let\Bbbk\relax
      \let\openbox\relax
      \RequirePackage[xcharter,vvarbb]{newtxmath}%
    }{}%
    \RequirePackage{XCharter}%
    \@ifpackageloaded{fontspec}{%
      \IfFontExistsTF{SourceSansPro-Regular.otf}{%
        \setsansfont{SourceSansPro}[%
          Extension=.otf,%
          UprightFont=*-Regular,%
          ItalicFont=*-RegularIt,%
          BoldFont=*-Bold,%
          BoldItalicFont=*-BoldIt,%
          Scale=0.92%
        ]%
      }{%
        \IfFontExistsTF{Inter-Regular.otf}{%
          \setsansfont{Inter}[%
            Extension=.otf,%
            UprightFont=*-Regular,%
            ItalicFont=*-Italic,%
            BoldFont=*-Bold,%
            BoldItalicFont=*-BoldItalic,%
            Scale=0.88%
          ]%
        }{}%
      }%
      \IfFontExistsTF{Inconsolatazi4-Regular.otf}{%
        \setmonofont{Inconsolatazi4}[%
          Extension=.otf,%
          UprightFont=*-Regular,%
          BoldFont=*-Bold,%
          AutoFakeSlant=0.18,%
          Scale=0.90%
        ]%
      }{}%
      %% Clear Extension=.otf left in defaultfontfeatures by XCharter.sty so
      %% user system fonts resolve cleanly later.
      \defaultfontfeatures{Ligatures=TeX}%
    }{}%
  }{%
    \RequirePackage{lmodern}%
  }%
\fi

\RequirePackage{bm}
\ifXeTeX
  \RequirePackage[final,protrusion=true]{microtype}
\else
  \RequirePackage[final,protrusion=true,expansion=true,stretch=10,shrink=10,tracking=smallcaps]{microtype}
\fi

\if@twocolumn
  \linespread{1.04}\normalsize
  \geometry{heightrounded}
\else
  \linespread{1.12}\normalsize
  \geometry{heightrounded}
\fi

%% ---------------------------------------------------------------------------
%% Editorial ink palette and optional restrained accent themes
%% ---------------------------------------------------------------------------
%% Headings, titles, and body text remain pure editorial ink. \papercolor sets
%% the restrained accent applied to hyperlinks, citations, and metadata icons:
%%   black (charcoal ink, default) | blue (calm slate blue) |
%%   green (deep pine) | slate (cool slate)
\RequirePackage{xcolor}

\definecolor{inkfg}{HTML}{111111}
\definecolor{mutedfg}{HTML}{52525B}
\definecolor{headerfg}{HTML}{18181B}
\definecolor{rulefg}{HTML}{52525B}
\definecolor{rulemid}{HTML}{71717A}
\definecolor{iconfg}{HTML}{3F3F46}
\definecolor{dotfg}{HTML}{A1A1AA}
\definecolor{rulelight}{HTML}{D4D4D8}
\definecolor{rulehair}{HTML}{E4E4E7}
\definecolor{surfacebg}{HTML}{F7F8FA}

\definecolor{stageblack}{HTML}{1F2937}
\definecolor{stageblue}{HTML}{1E4B7A}
\definecolor{stagegreen}{HTML}{1D5A4A}
\definecolor{stageslate}{HTML}{334155}
\colorlet{accentcolor}{stageblack}

\newcommand{\sa@theme@black}{\colorlet{accentcolor}{stageblack}}
\newcommand{\sa@theme@blue}{\colorlet{accentcolor}{stageblue}}
\newcommand{\sa@theme@green}{\colorlet{accentcolor}{stagegreen}}
\newcommand{\sa@theme@slate}{\colorlet{accentcolor}{stageslate}}
\newcommand{\papercolor}[1]{%
  \@ifundefined{sa@theme@#1}{%
    \ClassError{stys/stage}{Unknown paper color `#1'}{Available colors are black, blue, green, and slate.}%
  }{%
    \csname sa@theme@#1\endcsname
    \@ifpackageloaded{hyperref}{%
      \hypersetup{linkcolor=accentcolor,citecolor=accentcolor,urlcolor=accentcolor}%
    }{}%
  }%
}
\papercolor{black}

%% Set default document ink color in the preamble so xcolor captures it as
%% \default@color (\normalcolor) across floats, tables, footnotes, and prose.
\color{inkfg}

%% ---------------------------------------------------------------------------
%% Floats, tables, lists, titlesec, and utilities
%% ---------------------------------------------------------------------------
%% Content-level packages are loaded again by stys/stage.sty with guards so
%% section and table files also compile under any venue class.
\RequirePackage{xspace}
\RequirePackage{graphicx}
\RequirePackage{caption}
\RequirePackage{subcaption}
\RequirePackage{booktabs}
\RequirePackage{array}
\RequirePackage{tabularx}
\RequirePackage{multirow}
\RequirePackage{makecell}
\RequirePackage{colortbl}
\IfFileExists{nicematrix.sty}{\RequirePackage{nicematrix}}{}
\IfFileExists{siunitx.sty}{\RequirePackage{siunitx}}{}
\if@twocolumn
  \IfFileExists{stfloats.sty}{\RequirePackage{stfloats}}{}
\fi
%% Anchor footnotes to the bottom of the text area under \raggedbottom so
%% short pages/columns do not leave excessive whitespace below footnotes.
\IfFileExists{footmisc.sty}{\RequirePackage[bottom]{footmisc}}{}
\RequirePackage{enumitem}
\RequirePackage{pifont}
\RequirePackage{url}
\RequirePackage{titlesec}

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
%% Bibliography, hyperref, editorial algorithms, cleveref, and lint page hooks
%% ---------------------------------------------------------------------------
\ifsa@natbib
  \ifsa@authoryear
    \RequirePackage[authoryear,round,sort&compress]{natbib}
  \else
    \RequirePackage[numbers,sort&compress]{natbib}
  \fi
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
\fi

\RequirePackage{hyperref}
\hypersetup{
  pdfencoding=auto,
  colorlinks=true,
  linkcolor=accentcolor,
  citecolor=accentcolor,
  urlcolor=accentcolor
}

\RequirePackage{algorithm}
\RequirePackage{algpseudocode}

%% Editorial algorithm float style replacing stock pure-black `ruled`:
%% 0.6pt rulefg top/bottom rules, 0.5pt rulemid under caption, balanced pads.
\newcommand\fs@stagealg{%
  \def\@fs@cfont{\bfseries}%
  \let\@fs@capt\floatc@ruled
  \def\@fs@pre{{\color{rulefg}\hrule height0.6pt depth0pt}\kern4pt}%
  \def\@fs@mid{\kern4pt{\color{rulemid}\hrule height0.5pt depth0pt}\kern4pt}%
  \def\@fs@post{\kern4pt{\color{rulefg}\hrule height0.6pt depth0pt}\relax}%
  \let\@fs@iftopcapt\iftrue
}
\floatstyle{stagealg}
\restylefloat{algorithm}

%% Prefix algorithm line references with <algorithm>. while keeping \theALG@line
%% purely numeric so algorithmicx's \algstore/\algrestore keep working across pages.
\renewcommand{\p@ALG@line}{\thealgorithm.}
\renewcommand{\theHALG@line}{\thealgorithm.\arabic{ALG@line}}
\renewcommand{\algorithmicrequire}{\textbf{Input:}}
\renewcommand{\algorithmicensure}{\textbf{Output:}}

\RequirePackage[capitalise,noabbrev,nameinlink]{cleveref}

%% TeX Live 2024/2025 firstaid defines \firstaid@cref@updatelabeldata without
%% \expandafter before \endcsname and omits the appendix alias for sections
%% after \appendix. Guarded so older TeX Live stays intact.
\@ifundefined{firstaid@cref@updatelabeldata}{}{%
  \renewcommand{\firstaid@cref@updatelabeldata}[1]{%
    \cref@constructprefix{#1}{\cref@result}%
    \@ifundefined{cref@#1@alias}%
      {\def\@tempa{#1}}%
      {\def\@tempa{\csname cref@#1@alias\endcsname}}%
    \protected@xdef\cref@gcurrentlabel@temp{%
      [\@tempa][\arabic{#1}][\cref@result]%
      \csname p@#1\expandafter\endcsname\csname the#1\endcsname}%
    \aftergroup\firstaid@cref@smugglelabel
  }%
}
\@ifundefined{appendix}{}{%
  \g@addto@macro\appendix{\crefalias{section}{appendix}}%
}
\crefalias{ALG@line}{line}
\crefname{assumption}{Assumption}{Assumptions}
\Crefname{assumption}{Assumption}{Assumptions}
\AtBeginDocument{%
  \g@addto@macro\ALG@beginalgorithmic{%
    \def\@currentlabel{\thealgorithm.\arabic{ALG@line}}%
    \def\@currentcounter{ALG@line}%
    \def\cref@currentlabel{[line][\arabic{ALG@line}][\cref@currentprefix]\thealgorithm.\arabic{ALG@line}}%
  }%
}

\newcommand{\sa@alg@target}{}
\newcommand{\sa@algline@ref}[1]{\hyperref[#1]{Algorithm~\ref*{#1}}}
\newcommand{\sa@algonly@ref}{\cref{\sa@alg@target}}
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

%% Add References to the table of contents and PDF bookmarks (under sa@main)
%% cleanly across natbib and [nobib] without disturbing stage@* page hooks.
\newcommand{\sa@bibheading}{%
  \section*{\leavevmode\phantomsection\addcontentsline{toc}{section}{\refname}\refname}%
}
\AtBeginDocument{%
  \@ifpackageloaded{natbib}{%
    \renewcommand{\bibsection}{%
      \sa@bibheading
      \@mkboth{\MakeUppercase{\refname}}{\MakeUppercase{\refname}}%
    }%
  }{%
    \@ifpackageloaded{biblatex}{}{%
      \patchcmd{\thebibliography}{\section*{\refname}}{\sa@bibheading}{}{}%
    }%
  }%
}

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

%% Editorial footnote rule matching rulemid hairlines (net 0pt vertical height).
\renewcommand{\footnoterule}{%
  \kern-3pt
  {\color{rulemid}\hrule width 0.30\columnwidth height 0.55pt}%
  \kern2.45pt
}

%% ---------------------------------------------------------------------------
%% Light editorial running header & footer (symmetric body head/foot rules,
%% conditional page-1 rules, rule-free plain)
%% ---------------------------------------------------------------------------
\RequirePackage{fancyhdr}

\newsavebox{\sa@headbox}
\newsavebox{\sa@logobox}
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
\newcommand{\sa@printlogo}{%
  \ifdefempty{\sa@logo}{}{%
    \begingroup
      \footnotesize
      \sbox{\sa@logobox}{\sa@logo}%
      \raisebox{\dimexpr 0.34em - 0.5\ht\sa@logobox\relax}[9pt][0pt]{\usebox{\sa@logobox}}%
    \endgroup
  }%
}
\newcommand{\sa@setheadrule}{%
  \renewcommand{\headrulewidth}{0.75pt}%
  \renewcommand{\headrule}{%
    {\color{rulemid}\hrule\@height\headrulewidth\@width\headwidth\vskip-\headrulewidth}%
  }%
}
\newcommand{\sa@setfootrule}{%
  \renewcommand{\footrulewidth}{0.75pt}%
  \if@twocolumn
    \renewcommand{\footruleskip}{2.6pt}%
  \else
    \renewcommand{\footruleskip}{2.7pt}%
  \fi
  \@ifpackagelater{fancyhdr}{2021/01/01}{%
    \renewcommand{\footrule}{%
      {\color{rulemid}\hrule\@width\headwidth\@height\footrulewidth}%
    }%
  }{%
    \renewcommand{\footrule}{%
      \vskip-\footruleskip\vskip-\footrulewidth
      {\color{rulemid}\hrule\@width\headwidth\@height\footrulewidth}%
      \vskip\footruleskip
    }%
  }%
}

\fancypagestyle{stage@body}{%
  \fancyhf{}%
  \fancyhead[C]{\sa@printrunningtitle}%
  \fancyfoot[R]{\footnotesize\textcolor{headerfg}{\thepage}}%
  \sa@setheadrule
  \sa@setfootrule
}
\fancypagestyle{stage@first}{%
  \fancyhf{}%
  \fancyhead[L]{\sa@printlogo}%
  \fancyhead[R]{\footnotesize\textcolor{headerfg}{\ifdefempty{\sa@paperdate}{\phantom{1}}{\sa@paperdate}}}%
  \fancyfoot[L]{\footnotesize\textcolor{headerfg}{\sa@paperfooter}}%
  \fancyfoot[R]{\footnotesize\phantom{1}}%
  \ifdefempty{\sa@logo}{%
    \ifdefempty{\sa@paperdate}{%
      \renewcommand{\headrulewidth}{0pt}%
      \renewcommand{\headrule}{}%
    }{%
      \sa@setheadrule
    }%
  }{%
    \sa@setheadrule
  }%
  \ifdefempty{\sa@paperfooter}{%
    \renewcommand{\footrulewidth}{0pt}%
    \renewcommand{\footrule}{}%
  }{%
    \sa@setfootrule
  }%
}
\fancypagestyle{plain}{%
  \fancyhf{}%
  \fancyfoot[R]{\footnotesize\textcolor{headerfg}{\thepage}}%
  \renewcommand{\headrulewidth}{0pt}%
  \renewcommand{\headrule}{}%
  \renewcommand{\footrulewidth}{0pt}%
  \renewcommand{\footrule}{}%
}
\pagestyle{stage@body}

%% ---------------------------------------------------------------------------
%% Headings and captions
%% ---------------------------------------------------------------------------
\if@twocolumn
  \titleformat{\section}
    {\raggedright\fontsize{12}{14.5}\selectfont\bfseries\color{inkfg}}
    {\thesection.}
    {0.55em}
    {}
  \titleformat{\subsection}
    {\raggedright\fontsize{10.5}{13}\selectfont\bfseries\color{inkfg}}
    {\thesubsection.}
    {0.50em}
    {}
  \titleformat{\subsubsection}
    {\raggedright\fontsize{9.8}{12.5}\selectfont\bfseries\itshape\color{inkfg}}
    {\thesubsubsection.}
    {0.45em}
    {}
  \titlespacing*{\section}{0pt}{1.95ex plus 0.35ex minus 0.15ex}{0.75ex plus 0.12ex}
  \titlespacing*{\subsection}{0pt}{1.55ex plus 0.25ex minus 0.12ex}{0.55ex plus 0.10ex}
  \titlespacing*{\subsubsection}{0pt}{1.25ex plus 0.20ex minus 0.10ex}{0.40ex plus 0.08ex}
\else
  \titleformat{\section}
    {\raggedright\fontsize{13.5}{16.5}\selectfont\bfseries\color{inkfg}}
    {\thesection.}
    {0.55em}
    {}
  \titleformat{\subsection}
    {\raggedright\fontsize{11.5}{14.5}\selectfont\bfseries\color{inkfg}}
    {\thesubsection.}
    {0.50em}
    {}
  \titleformat{\subsubsection}
    {\raggedright\fontsize{10.5}{13.5}\selectfont\bfseries\itshape\color{inkfg}}
    {\thesubsubsection.}
    {0.45em}
    {}
  \titlespacing*{\section}{0pt}{2.3ex plus 0.4ex minus 0.2ex}{0.95ex plus 0.15ex}
  \titlespacing*{\subsection}{0pt}{1.75ex plus 0.3ex minus 0.15ex}{0.65ex plus 0.12ex}
  \titlespacing*{\subsubsection}{0pt}{1.35ex plus 0.25ex minus 0.1ex}{0.45ex plus 0.1ex}
\fi

\DeclareCaptionLabelSeparator{bar}{\enspace\textcolor{mutedfg}{|}\enspace}
\captionsetup{
  format=plain,
  labelfont={rm,bf,color=inkfg},
  textfont={rm,color=inkfg},
  labelsep=bar,
  font=small,
  skip=7pt,
  singlelinecheck=false
}
\captionsetup[table]{position=top,skip=7pt}
\captionsetup[algorithm]{
  labelfont={rm,bf,color=inkfg},
  textfont={rm,color=inkfg},
  labelsep=bar,
  font=small
}
\captionsetup[subfigure]{
  font=footnotesize,
  labelfont=bf,
  labelsep=space,
  singlelinecheck=true
}

%% Balanced float spacing so pages breathe without excess gaps.
\setlength{\floatsep}{12pt plus 2pt minus 2pt}
\setlength{\textfloatsep}{15pt plus 2pt minus 3pt}
\setlength{\intextsep}{12pt plus 2pt minus 2pt}
\setlength{\dblfloatsep}{12pt plus 2pt minus 2pt}
\setlength{\dbltextfloatsep}{15pt plus 2pt minus 3pt}

%% ---------------------------------------------------------------------------
%% Open editorial title header & soft surfacebg abstract band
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
\newcommand{\sa@plainauthorlist}{}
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
  \ifblank{#1}{}{%
    \textsuperscript{\normalfont\scriptsize\textcolor{inkfg}{%
      \begingroup\thinmuskip=1.2mu\medmuskip=1.2mu\ensuremath{#1}\endgroup
    }}%
  }%
}
\newcommand{\sa@authorformat}[2][]{%
  {\bfseries\fontsize{10.2}{13}\selectfont\textcolor{inkfg}{#2}\sa@sups{#1}}%
}
\newcommand{\sa@affiliationformat}[2][]{%
  {\sffamily\fontsize{9.0}{12.2}\selectfont\textcolor{inkfg}{\sa@sups{#1}#2}}%
}
\newcommand{\sa@contributionformat}[2][]{%
  {\sffamily\fontsize{8.5}{11.5}\selectfont\textcolor{inkfg}{\sa@sups{#1}\textit{#2}}}%
}

%% Accent-tinted micro-icon + bold editorial label prefixes for the links row;
%% falls back gracefully to text labels when fontawesome5 is absent.
\newcommand{\sa@icon}[1]{\raisebox{-0.05ex}{\fontsize{8.0}{10.5}\selectfont#1}}
\newif\ifsa@fa
\sa@fafalse
\IfFileExists{fontawesome5.sty}{\sa@fatrue}{}
\ifsa@fa
  \RequirePackage{fontawesome5}
  \newcommand{\sa@metalabel}[2]{%
    {\normalfont\textcolor{accentcolor}{\sa@icon{#1}}}\hspace{0.26em}\textcolor{headerfg}{#2:}%
  }
  \newcommand{\sa@codeprefix}{\sa@metalabel{\faGithub}{Code}}
  \newcommand{\sa@projectprefix}{\sa@metalabel{\faGlobe}{Project}}
  \newcommand{\sa@datasetprefix}{\sa@metalabel{\faIcon[regular]{folder-open}}{Data}}
  \newcommand{\sa@modelprefix}{\sa@metalabel{\faIcon{cube}}{Model}}
  \newcommand{\sa@demoprefix}{\sa@metalabel{\faIcon[regular]{window-maximize}}{Demo}}
  \newcommand{\sa@videoprefix}{\sa@metalabel{\faIcon[regular]{play-circle}}{Video}}
  \newcommand{\sa@blogprefix}{\sa@metalabel{\faIcon[regular]{newspaper}}{Blog}}
  \newcommand{\sa@paperprefix}{\sa@metalabel{\faIcon[regular]{file-alt}}{Paper}}
  \newcommand{\sa@slidesprefix}{\sa@metalabel{\faIcon[regular]{clone}}{Slides}}
  \newcommand{\sa@contactprefix}{\sa@metalabel{\faIcon[regular]{envelope}}{Contact}}
\else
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
\fi

\newsavebox{\sa@metaitembox}
\newcommand{\sa@metadataformat}[2][]{%
  \begingroup
    \urlstyle{same}%
    \sbox{\sa@metaitembox}{%
      \ifblank{#1}{}{{\fontsize{8.1}{11}\selectfont\bfseries\textcolor{headerfg}{#1}}\hspace{0.24em}}%
      {\fontsize{8.3}{11.2}\selectfont\textcolor{accentcolor}{#2}}%
    }%
    \ifdim\wd\sa@metaitembox>\linewidth
      {%
        \ifblank{#1}{}{\mbox{\fontsize{8.1}{11}\selectfont\bfseries\textcolor{headerfg}{#1}}\nobreak\hspace{0.24em}\nobreak}%
        {\fontsize{8.3}{11.2}\selectfont\textcolor{accentcolor}{#2}}%
      }%
    \else
      \usebox{\sa@metaitembox}%
    \fi
  \endgroup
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
\newcommand{\sa@metadatasep}{\hspace{0.95em}\allowbreak}

\renewcommand{\title}[1]{\gdef\sa@title{#1}}
\newcommand{\paperlogo}[2][0.40cm]{%
  \ifblank{#2}{\gdef\sa@logo{}}{\gdef\sa@logo{\includegraphics[height=#1]{#2}}}%
}
\newcommand{\paperfooter}[1]{\gdef\sa@paperfooter{#1}}
\renewcommand{\author}[2][]{%
  \ifdefempty{\sa@authorlist}
    {\gdef\sa@authorlist{\sa@authorformat[#1]{#2}}%
     \gdef\sa@plainauthorlist{#2}}
    {\gappto\sa@authorlist{\sa@authorsep\sa@authorformat[#1]{#2}}%
     \gappto\sa@plainauthorlist{, #2}}%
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

\pdfstringdefDisableCommands{%
  \def\\{ }%
  \def\and{, }%
  \def\newline{ }%
  \def\thanks#1{}%
  \def\footnote#1{}%
  \def\sa@sups#1{}%
}

\newcommand{\sa@applyanon}{%
  \ifsa@anon
    \gdef\sa@logo{}%
    \gdef\sa@paperfooter{}%
    \gdef\sa@authorlist{\sa@authorformat{Anonymous Authors}}%
    \gdef\sa@plainauthorlist{}%
    \gdef\sa@affiliationlist{}%
    \gdef\sa@contributionlist{}%
    \gdef\sa@paperdate{}%
    \gdef\sa@metadatalist{}%
  \else
    \ifdefempty{\sa@authorlist}
      {\gdef\sa@authorlist{\sa@authorformat{Anonymous Authors}}%
       \gdef\sa@plainauthorlist{Anonymous Authors}}{}%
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
        \vspace{8.5pt}%
        {\setstretch{1.28}\sa@metadatalist\par}%
      }%
    }%
    \ifdefempty{\sa@abstract}{%
      \ifdefempty{\sa@keywords}{}{%
        \vspace{12pt}%
        {\fontsize{9.0}{12}\selectfont
          {\bfseries\textcolor{inkfg}{Keywords:}}\hspace{0.45em}%
          {\textcolor{inkfg}{\sa@keywords}}\par}%
      }%
    }{%
      \vspace{13pt}%
      \begingroup
        \setlength{\fboxsep}{\if@twocolumn 9.5pt\else 11pt\fi}%
        \setlength{\fboxrule}{0pt}%
        \noindent\colorbox{surfacebg}{%
          \begin{minipage}{\dimexpr\linewidth-2\fboxsep\relax}%
            \setlength{\parindent}{0pt}%
            \setlength{\parskip}{0.45\baselineskip}%
            {\fontsize{10.2}{12.5}\selectfont\bfseries\textcolor{inkfg}{Abstract}\par}%
            \vspace{-0.15\baselineskip}%
            {\if@twocolumn\fontsize{9.4}{13.2}\else\fontsize{10.0}{14.6}\fi\selectfont
             \color{inkfg}\sa@abstract\par}%
            \ifdefempty{\sa@keywords}{}{%
              \vspace{0.1\baselineskip}%
              {\fontsize{8.8}{11.8}\selectfont
                {\bfseries\textcolor{inkfg}{Keywords:}}\hspace{0.45em}%
                {\textcolor{inkfg}{\sa@keywords}}\par}%
            }%
          \end{minipage}%
        }%
      \endgroup\par
    }%
  \endgroup
  \FloatBarrier
}

\renewcommand{\maketitle}{%
  \sa@applyanon
  \thispagestyle{stage@first}%
  \begingroup
    \def\\{ }%
    \ifsa@anon
      \hypersetup{pdftitle={\sa@title},pdfauthor={}}%
    \else
      \hypersetup{pdftitle={\sa@title},pdfauthor={\sa@plainauthorlist}}%
    \fi
  \endgroup
  \if@twocolumn
    \twocolumn[\sa@maketitle\vspace{14pt}]%
  \else
    \sa@maketitle
    \vspace{6pt}%
  \fi
  \ifsa@toc
    \papertoc
  \fi
}

%% ---------------------------------------------------------------------------
%% Editorial technical-report environments (enhanced layer; stage.sty provides
%% zero-tcolorbox fallbacks when a venue class replaces stage.cls)
%% ---------------------------------------------------------------------------
\newif\ifsa@tcolorbox
\sa@tcolorboxfalse
\IfFileExists{tcolorbox.sty}{\sa@tcolorboxtrue}{}
\ifsa@tcolorbox
  \RequirePackage{tcolorbox}
  \tcbuselibrary{skins,breakable}
  \newtcolorbox{takeaway}[1][]{%
    enhanced,
    breakable,
    colback=surfacebg,
    colframe=rulemid,
    boxrule=0pt,
    toprule=0.6pt,
    bottomrule=0.6pt,
    arc=0pt,
    outer arc=0pt,
    left=10pt,
    right=10pt,
    top=7.5pt,
    bottom=7.5pt,
    before skip=9pt,
    after skip=9pt,
    fontupper=\small\color{inkfg},
    before upper={%
      \setlength{\parskip}{0.4\baselineskip}%
      \ifblank{#1}{}{{\bfseries\textcolor{inkfg}{#1}\par\nobreak\vspace{2.5pt}}}%
    }%
  }
  \newtcolorbox{promptbox}[1][]{%
    enhanced,
    breakable,
    boxsep=0pt,
    colback=white,
    colframe=rulemid,
    colbacktitle=surfacebg,
    coltitle=headerfg,
    boxrule=0pt,
    toprule=0.6pt,
    bottomrule=0.6pt,
    titlerule=0.4pt,
    titlerule style={rulelight},
    arc=0pt,
    outer arc=0pt,
    left=\if@twocolumn 8.5pt\else 10pt\fi,
    right=\if@twocolumn 8.5pt\else 10pt\fi,
    top=\if@twocolumn 6.5pt\else 7.5pt\fi,
    bottom=\if@twocolumn 6.5pt\else 7.5pt\fi,
    lefttitle=\if@twocolumn 8.5pt\else 10pt\fi,
    righttitle=\if@twocolumn 8.5pt\else 10pt\fi,
    toptitle=\if@twocolumn 4.2pt\else 4.6pt\fi,
    bottomtitle=\if@twocolumn 4.0pt\else 4.4pt\fi,
    before skip=9pt,
    after skip=9pt,
    fonttitle=\sffamily\footnotesize\bfseries,
    fontupper=\linespread{1.06}\footnotesize\ttfamily\raggedright\color{inkfg},
    before upper={\setlength{\parskip}{0.46\baselineskip}},
    title={#1}%
  }

  %% Seamless editorial code block for standard lstlisting / \lstinputlisting
  %% (called immediately by stage.sty after its portable \lstset so preamble
  %% user \lstset overrides still take precedence; also hooked at BeginDocument
  %% when listings is loaded without stage.sty).
  \newif\ifsa@lst@enhanced
  \sa@lst@enhancedfalse
  \newif\ifsa@lst@boxed
  \sa@lst@boxedfalse
  \newif\ifsa@lst@leftnum
  \sa@lst@leftnumfalse
  \newlength{\sa@lst@gutter}
  \newcommand{\sa@lst@lang}{}
  \newcommand{\sa@lst@extractlang}[2][]{%
    \ifblank{#1}{\def\sa@lst@lang{#2}}{\def\sa@lst@lang{#1}}%
  }
  \def\sa@lst@checkleft#1#2\@nil{%
    \ifx#1\llap\sa@lst@leftnumtrue\else\sa@lst@leftnumfalse\fi
  }
  \tcbset{
    sa@codecard/base/.style={
      enhanced,
      boxsep=0pt,
      colback=white,
      colframe=rulemid,
      colbacktitle=surfacebg,
      coltitle=headerfg,
      boxrule=0pt,
      toprule=0.6pt,
      bottomrule=0.6pt,
      titlerule=0.4pt,
      titlerule style={rulelight},
      arc=0pt,
      outer arc=0pt,
      right=\if@twocolumn 8.5pt\else 10pt\fi,
      top=4.5pt,
      bottom=5pt,
      lefttitle=\if@twocolumn 8.5pt\else 10pt\fi,
      righttitle=\if@twocolumn 8.5pt\else 10pt\fi,
      toptitle=\if@twocolumn 2.6pt\else 2.8pt\fi,
      bottomtitle=\if@twocolumn 2.4pt\else 2.6pt\fi,
      fonttitle=\sffamily\scriptsize\bfseries,
      before upper={\setlength{\parskip}{0pt}\setlength{\parindent}{0pt}}
    },
    sa@codecard/gutter/.style={
      left=\dimexpr\sa@lst@gutter+\if@twocolumn 7pt\else 8.5pt\fi\relax,
      lefttitle=\if@twocolumn 8.5pt\else 10pt\fi,
      underlay={%
        \begin{tcbclipinterior}
          \fill[surfacebg] (interior.south west) rectangle ([xshift=\sa@lst@gutter]interior.north west);
          \draw[rulehair, line width=0.4pt] ([xshift=\sa@lst@gutter]interior.south west) -- ([xshift=\sa@lst@gutter]interior.north west);
        \end{tcbclipinterior}
      }
    },
    sa@codecard/nogutter/.style={
      left=\if@twocolumn 8.5pt\else 10pt\fi,
      lefttitle=\if@twocolumn 8.5pt\else 10pt\fi
    }
  }
  \newcommand{\sa@enhance@listings}{%
    \ifsa@lst@enhanced\else
      \sa@lst@enhancedtrue
      \let\sa@orig@kv@language\KV@lst@language
      \def\KV@lst@language##1{%
        \lstKV@OptArg[]{##1}{\sa@lst@extractlang[####1]{####2}}%
        \sa@orig@kv@language{##1}%
      }%
      \lstset{%
        basicstyle=\linespread{0.96}\footnotesize\ttfamily\color{inkfg},
        keywordstyle=\bfseries\color{inkfg},
        commentstyle=\color{rulemid},
        stringstyle=\color{mutedfg},
        numberstyle=\sffamily\fontsize{6.8}{8}\selectfont\color{dotfg},
        numbers=left,
        numbersep=\if@twocolumn 11.5pt\else 14pt\fi,
        backgroundcolor={},
        frame=none,
        aboveskip=0pt,
        belowskip=0pt,
        xleftmargin=0pt,
        xrightmargin=0pt,
        framexleftmargin=0pt,
        framexrightmargin=0pt,
        framesep=0pt,
        breaklines=true,
        breakatwhitespace=true,
        showstringspaces=false,
        columns=fullflexible,
        keepspaces=true,
        upquote=true
      }%
      \lst@AddToHook{PreInit}{%
        \sa@lst@boxedfalse
        \lst@ifdisplaystyle
          \lst@ifbox\else
            \sa@lst@boxedtrue
            \setlength{\sa@lst@gutter}{\if@twocolumn 18pt\else 20.5pt\fi}%
            \ifx\lst@PlaceNumber\@empty
              \sa@lst@leftnumfalse
            \else
              \expandafter\sa@lst@checkleft\lst@PlaceNumber\@nil
            \fi
            \ifsa@lst@leftnum
              \def\sa@lst@gutteropt{sa@codecard/gutter}%
            \else
              \def\sa@lst@gutteropt{sa@codecard/nogutter}%
            \fi
            \ifx\lst@float\relax
              \def\sa@lst@breakopt{breakable}%
              \def\sa@lst@skipopt{before skip=7pt,after skip=7pt}%
              \ifx\lst@caption\relax\else
                \ifx\lst@caption\@empty\else
                  \def\sa@lst@skipopt{before skip=0pt,after skip=7pt}%
                \fi
              \fi
              \ifx\lst@title\relax\else
                \ifx\lst@title\@empty\else
                  \def\sa@lst@skipopt{before skip=0pt,after skip=7pt}%
                \fi
              \fi
            \else
              \def\sa@lst@breakopt{unbreakable}%
              \def\sa@lst@skipopt{before skip=0pt,after skip=0pt}%
            \fi
            \let\sa@lst@savedenv\@currenvir
            \edef\sa@lst@open{%
              \noexpand\begin{tcolorbox}[%
                sa@codecard/base,%
                \sa@lst@breakopt,%
                \sa@lst@skipopt,%
                \sa@lst@gutteropt,%
                title={\unexpanded\expandafter{\sa@lst@lang}}%
              ]%
            }%
            \sa@lst@open
            \let\@currenvir\sa@lst@savedenv
          \fi
        \fi
      }%
      \lst@AddToHook{DeInit}{%
        \ifsa@lst@boxed
          \let\sa@lst@savedenv\@currenvir
          \def\@currenvir{tcolorbox}%
          \end{tcolorbox}%
          \let\@currenvir\sa@lst@savedenv
          \sa@lst@boxedfalse
        \fi
      }%
    \fi
  }
  \AtBeginDocument{\@ifpackageloaded{listings}{\sa@enhance@listings}{}}
\fi

%% Anonymity-aware backmatter environments: render as clean unnumbered sections
%% normally, and discard body silently without executing tokens under [anon].
\NewDocumentEnvironment{acknowledgments}{+b}{%
  \ifsa@anon\else
    \section*{Acknowledgments}%
    #1%
  \fi
}{}
\NewDocumentEnvironment{contributions}{+b}{%
  \ifsa@anon\else
    \section*{Author Contributions}%
    #1%
  \fi
}{}

%% ---------------------------------------------------------------------------
%% Main-body TOC (\papertoc, unified \tableofcontents) & spanning appendix TOC
%% ---------------------------------------------------------------------------
\newif\ifsa@toc@wastwocol
\newif\ifsa@tocfirst
\newlength{\sa@tocindent}

\newcommand{\sa@tocdots}{%
  \nobreak\hspace{0.35em}\leaders\hbox to 0.55em{\hss\textcolor{dotfg}{.}\hss}\hfill\nobreak\hspace{0.35em}%
}

\newif\ifsa@etoc
\sa@etocfalse
\IfFileExists{etoc.sty}{\sa@etoctrue}{}
\ifsa@etoc
  \RequirePackage{etoc}
  \let\sa@etoc@tableofcontents\tableofcontents
  \AtBeginDocument{\etocdepthtag.toc{sa@main}}
  \newcommand{\sa@markappxheadtoc}{\etocdepthtag.toc{sa@appxhead}}
  \newcommand{\sa@markappendixtoc}{\etocdepthtag.toc{sa@appendix}}

  \newcommand{\sa@setpapertocstyle}{%
    \ifsa@toc@wastwocol
      \def\sa@toctitlefont{\fontsize{12.5}{15.5}\selectfont}%
      \def\sa@tocsecfont{\fontsize{10.2}{13.5}\selectfont}%
      \def\sa@tocsubsecfont{\fontsize{9.6}{13.0}\selectfont}%
    \else
      \def\sa@toctitlefont{\fontsize{13.5}{16.5}\selectfont}%
      \def\sa@tocsecfont{\fontsize{10.5}{14}\selectfont}%
      \def\sa@tocsubsecfont{\fontsize{10.0}{13.5}\selectfont}%
    \fi
    {\sa@tocsecfont\bfseries\global\sa@tocindent=1.8em\relax}%
    \etocsettocstyle{%
      \global\sa@tocfirsttrue
      \setlength{\parindent}{0pt}%
      \setlength{\parskip}{0pt}%
      \noindent{\sa@toctitlefont\bfseries\textcolor{inkfg}{Contents}}\par
      \nobreak\vspace{14pt}%
    }{%
      \par
    }%
    \etocsetstyle{section}
      {}
      {}
      {%
        \ifsa@tocfirst
          \global\sa@tocfirstfalse
        \else
          \par\addpenalty{-150}\addvspace{0.75em}%
        \fi
        \begingroup
          \sa@tocsecfont\bfseries
          \parskip=0pt\rightskip=2.4em\parfillskip=-\rightskip
          \interlinepenalty=10000
          \etocifnumbered{%
            \leftskip=\sa@tocindent\parindent=-\sa@tocindent
            \leavevmode\color{inkfg}%
            \makebox[\sa@tocindent][l]{\etocnumber}%
          }{%
            \leftskip=0pt\parindent=0pt
            \leavevmode\color{inkfg}%
          }%
          \etocname
          \nobreak\hskip 0.6em plus 1fill\nobreak
          \makebox[1.6em][r]{\etocpage}\par
        \endgroup
        \nopagebreak[3]%
      }
      {}%
    \etocsetstyle{subsection}
      {}
      {}
      {%
        \global\sa@tocfirstfalse
        \par\addvspace{0.18em}%
        \begingroup
          \sa@tocsubsecfont\normalfont
          \parskip=0pt\rightskip=2.4em\parfillskip=-\rightskip
          \interlinepenalty=10000
          \etocifnumbered{%
            \leftskip=\dimexpr\sa@tocindent+2.4em\relax\parindent=-2.4em
            \leavevmode\color{inkfg}%
            \makebox[2.4em][l]{\etocnumber}%
          }{%
            \leftskip=\sa@tocindent\parindent=0pt
            \leavevmode\color{inkfg}%
          }%
          \etocname
          \sa@tocdots
          \makebox[1.6em][r]{\etocpage}\par
        \endgroup
      }
      {}%
  }

  \newcommand{\sa@setappendixtocstyle}{%
    \if@twocolumn
      \def\sa@appxtocfont{\footnotesize}%
    \else
      \def\sa@appxtocfont{\small}%
    \fi
    {\sa@appxtocfont\bfseries\global\sa@tocindent=1.6em\relax}%
    \etocsettocstyle{%
      \global\sa@tocfirsttrue
      \setlength{\parindent}{0pt}%
      \setlength{\parskip}{0pt}%
      \noindent{\fontsize{10.0}{13}\selectfont\bfseries\textcolor{inkfg}{Appendix Contents}}\par
      \nobreak\vspace{5pt}%
    }{%
      \par\vspace{10pt}%
    }%
    \etocsetstyle{section}
      {}
      {}
      {%
        \ifsa@tocfirst
          \global\sa@tocfirstfalse
        \else
          \par\addpenalty{-150}\addvspace{0.35em}%
        \fi
        \begingroup
          \sa@appxtocfont\bfseries
          \parskip=0pt\rightskip=2.2em\parfillskip=-\rightskip
          \interlinepenalty=10000
          \etocifnumbered{%
            \leftskip=\sa@tocindent\parindent=-\sa@tocindent
            \leavevmode\color{inkfg}%
            \makebox[\sa@tocindent][l]{\etocnumber}%
          }{%
            \leftskip=0pt\parindent=0pt
            \leavevmode\color{inkfg}%
          }%
          \etocname
          \nobreak\hskip 0.5em plus 1fill\nobreak
          \makebox[1.5em][r]{\etocpage}\par
        \endgroup
        \nopagebreak[3]%
      }
      {}%
    \etocsetstyle{subsection}
      {}
      {}
      {%
        \global\sa@tocfirstfalse
        \par\addvspace{0.12em}%
        \begingroup
          \sa@appxtocfont\normalfont
          \parskip=0pt\rightskip=2.2em\parfillskip=-\rightskip
          \interlinepenalty=10000
          \etocifnumbered{%
            \leftskip=\dimexpr\sa@tocindent+2.2em\relax\parindent=-2.2em
            \leavevmode\color{inkfg}%
            \makebox[2.2em][l]{\etocnumber}%
          }{%
            \leftskip=\sa@tocindent\parindent=0pt
            \leavevmode\color{inkfg}%
          }%
          \etocname
          \sa@tocdots
          \makebox[1.5em][r]{\etocpage}\par
        \endgroup
      }
      {}%
  }

  \newcommand{\sa@papertoc@compact}{%
    \etocsettagdepth{sa@main}{subsection}%
    \etocsettagdepth{sa@appxhead}{section}%
    \etocsettagdepth{sa@appendix}{none}%
  }
  \newcommand{\sa@papertoc@all}{%
    \etocsettagdepth{sa@main}{subsection}%
    \etocsettagdepth{sa@appxhead}{section}%
    \etocsettagdepth{sa@appendix}{subsection}%
  }
  \newcommand{\sa@papertoc@main}{%
    \etocsettagdepth{sa@main}{subsection}%
    \etocsettagdepth{sa@appxhead}{none}%
    \etocsettagdepth{sa@appendix}{none}%
  }

  \newcommand{\papertoc}[1][compact]{%
    \ifblank{#1}{\def\sa@tocmode{compact}}{\def\sa@tocmode{#1}}%
    \@ifundefined{sa@papertoc@\sa@tocmode}{%
      \ClassError{stys/stage}{Unknown \string\papertoc\space mode `#1'}{%
        Available modes are compact, main, and all.}%
    }{%
      \if@twocolumn
        \sa@toc@wastwocoltrue
        \onecolumn
      \else
        \sa@toc@wastwocolfalse
        \clearpage
      \fi
      \begingroup
        \hypersetup{linkcolor=inkfg,citecolor=inkfg,urlcolor=inkfg}%
        \csname sa@papertoc@\sa@tocmode\endcsname
        \sa@setpapertocstyle
        \sa@etoc@tableofcontents
      \endgroup
      \ifsa@toc@wastwocol
        \twocolumn
      \else
        \clearpage
      \fi
    }%
  }

  \renewcommand{\tableofcontents}{\papertoc[compact]}

  \newcommand{\appendixtoc}{%
    \begingroup
      \hypersetup{linkcolor=inkfg,citecolor=inkfg,urlcolor=inkfg}%
      \etocsettagdepth{sa@main}{none}%
      \etocsettagdepth{sa@appxhead}{none}%
      \etocsettagdepth{sa@appendix}{subsection}%
      \sa@setappendixtocstyle
      \sa@etoc@tableofcontents
    \endgroup
  }
\else
  \let\sa@orig@tableofcontents\tableofcontents
  \newcommand{\sa@markappxheadtoc}{}
  \newcommand{\sa@markappendixtoc}{}
  \newcommand{\papertoc}[1][compact]{%
    \if@twocolumn
      \onecolumn
      \begingroup
        \hypersetup{linkcolor=inkfg,citecolor=inkfg,urlcolor=inkfg}%
        \sa@orig@tableofcontents
      \endgroup
      \twocolumn
    \else
      \clearpage
      \begingroup
        \hypersetup{linkcolor=inkfg,citecolor=inkfg,urlcolor=inkfg}%
        \sa@orig@tableofcontents
      \endgroup
      \clearpage
    \fi
  }
  \renewcommand{\tableofcontents}{\papertoc[compact]}
  \newcommand{\appendixtoc}{}
\fi

\newcommand{\sa@appendixbanner}{%
  \begingroup
    \setlength{\parindent}{0pt}%
    \setlength{\parskip}{0pt}%
    {\fontsize{14.5}{18}\selectfont\bfseries\textcolor{inkfg}{Appendix}\par}%
    \vspace{5pt}%
    {\color{rulemid}\hrule height 0.6pt}%
    \vspace{10pt}%
  \endgroup
}

\newcommand{\beginappendix}{%
  \if@twocolumn
    \appendix
    \twocolumn[\sa@appendixbanner]%
    \phantomsection
    \label{stage@appx}%
    \sa@markappxheadtoc
    \addcontentsline{toc}{section}{Appendix}%
    \sa@markappendixtoc
  \else
    \clearpage
    \appendix
    \phantomsection
    \sa@appendixbanner
    \label{stage@appx}%
    \sa@markappxheadtoc
    \addcontentsline{toc}{section}{Appendix}%
    \sa@markappendixtoc
  \fi
}
