# 写作工作流 Skill 指南

**语言：** [English](writing-workflow-skills.md) | 简体中文

本文件是 `writing-workflow-skills.md` 的中文对照版，随英文版同步维护，供人阅读；两版冲突时以英文版为准。

STAGE 提供十六个彼此衔接的写作工作流 skill，把导入的证据和一个故事，变成一篇带可审计主张（claim）链的、已投出的论文：一个与研究项目配对好的仓库、一份每个文件都有指纹的只读证据库、一个贡献即被跟踪主张的故事、一份带页数预算的提纲、对着证据起草的章节、由证据生成而非手敲的表格、带可编辑源文件的图、核实过的参考文献、不碰数字的散文打磨、每个数字与每条引用都被审计、一份按 venue 自身格式写的模拟评审、一份带跟踪承诺的回复，一个冻结、打包好的投稿，以及把录用结果带进展厅的那张海报。

本指南每个 skill 一段紧凑的话。所有 skill 共用的规则——git、红线、`.env` 与构建工具链、日期、解析、委派、对话、产物登记表、编造边界、布局、项目记忆、harness 钩子——住在 [writing-workflow-conventions.md](writing-workflow-conventions.md)；各 skill 引用它的 § 编号。起草、润色和清晰度评审共同使用其[自然写作契约](writing-workflow-conventions.md#human-writing-contract)中守住证据边界的标准。本目录由上游管理：只在 STAGE 模板仓库里改它，绝不在某个论文实例里改——`execs/update.sh` 会覆盖它。

## 流水线

```text
一份已有的草稿，或一个全新的仓库
  → stage-proj-adopt: 把它接进 STAGE —— STAR 配对、venue、资产盘点，
    草稿里已有的数字登记为 unsourced 主张

证据（一个配对的 STAR 仓库，或手工投放的文件）
  → stage-evid-curator: 快照并登记 —— 指纹写进 mates/MANIFEST.md

故事
  → stage-stry-coach: story.md + 播下种子的主张记录表 + 用户确认的 venue.yml
  → stage-outl-planner: 带页数预算的提纲、章节骨架、记号表种子
  → stage-refs-curator: 阅读笔记 + 一份干净的 reference.bib

  ┌─ 起草循环 —— 按节、按表、按图重入 ─────────────────────────────────────┐
  │  → stage-sect-drafter: 起草一节；没有指纹的数字 → \todo               │
  │  → stage-tabs-builder: 表格只来自 mates/ 证据，每行一条 % src:        │
  │  → stage-figs-designer: 图的源文件 → 渲染出的 PDF → 图文件            │
  │  → stage-copy-editor: 自然表达 —— 守住含义、证据与数字                   │
  └────────────────────────────────────────────────────────────────────────┘

审计 —— 便宜，随时重跑
  → stage-clms-auditor: 手稿里每个数字 ⇄ 一条带指纹的证据条目
  → stage-cite-auditor: 每个 \cite key 与每条断言 ⇄ 一份阅读笔记

投稿周期 —— 每个 cycls/<venue>_<year>/ 对应一次 venue 尝试
  → stage-peer-reviewer: 五视角模拟评审组，真实评审的格式
  → stage-resp-writer: 评审 → 逐点记录表 → 回复 + 承诺复选框
  → stage-subm-packer: 构建+lint 把关、清单、转成 venue 自己的模板、打包、
    SUBMISSION 记录、freeze/<cycle>_<date> tag
  → stage-pstr-builder: 一句结论、verified 的主张、复用的图 →
    cycls/<cycle>/poster/ + 一道按印刷尺寸量出来的可读性闸

  ⌾ stage-flow-status: 任何时刻读上面的一切 ——
    现在到哪了，以及唯一的下一步动作连同它的确切命令
```

这份清单读起来像一趟直线，但工作流不是线性的。`stage-proj-adopt` 只跑一次，而且除了 `.env` 之外，只有在存在一份要吸收的旧草稿时才要紧。证据导入在上游结果移动时随时重来——指纹和 `import.sh --diff` 就是为此而设。起草循环按节重入，也按每条评审承诺重入；审计被设计成在每次触及数字或引用的改动之后重跑。周期类 skill 按每次 venue 尝试重复：一次被拒会针对同一本记录表开出新的 `cycls/<venue>_<year>/`，其中 `weakened` 与 `unsourced` 的主张是最先要修的东西。离开一段时间之后，`stage-flow-status` 是回到论文里的路。

![STAGE 写作工作流：十五个 skill 的调用顺序与一个横向通读的 skill、各自写出什么，以及起草循环与拒稿回流如何闭合](../../srcs/stage-writing-workflow.png)

## 怎么调用

| 工具 | skill 目录 | 调用方式 | 例子 |
| --- | --- | --- | --- |
| Antigravity | `.agents/skills/` | `/stage-<name>` | `/stage-sect-drafter 01_intro` |
| Claude Code | `.claude/skills/` | `/stage-<name>` | `/stage-sect-drafter 01_intro` |
| Codex | `.agents/skills/` | `$stage-<name>` | `$stage-sect-drafter 01_intro` |
| Cursor | `.cursor/skills/` | `/stage-<name>` | `/stage-sect-drafter 01_intro` |
| Devin | `.agents/skills/` | `/stage-<name>` | `/stage-sect-drafter 01_intro` |
| DSH | `.dsh/skills/` | `/skill:stage-<name>` | `/skill:stage-sect-drafter 01_intro` |
| Kimi Code | `.kimi-code/skills/` | `/skill:stage-<name>` | `/skill:stage-sect-drafter 01_intro` |
| Pi | `.pi/skills/` | `/stage-<name>` | `/stage-sect-drafter 01_intro` |
| Qwen Code | `.qwen/skills/` | `/stage-<name>` | `/stage-sect-drafter 01_intro` |

九种 harness 都带同样的十六个 skill；Antigravity、Codex 与 Devin 直接读取 `.agents/skills/`。工具中立的共用 skill 文件只在 `.agents/skills/` 存一份；命名 harness 树逐字节一致时链接过去，只有原生调用方式或工具措辞不同的文件才保留实文件。`/stage` 命令遵循同一归属规则：完整清单与路由策略放在 `.agents/commands/stage.md`，Claude、Cursor、Pi 与 Qwen 保留原生参数适配层，Codex、DSH 与 Kimi 保留各自的原生插件或命令包，Antigravity 与 Devin 保留包装 skill。有本 harness 的 skill 副本就跟它走；没有时，中立副本也可安全使用。

六个 skill——`stage-proj-adopt`、`stage-stry-coach`、`stage-outl-planner`、`stage-resp-writer`、`stage-subm-packer`、`stage-pstr-builder`——是仅限显式调用（slash-only）：通用路由 `/stage` 绝不会自行启动它们——只有在被显式点名（或由下文你亲自输入的 `/stage-auto <目标>` 授权）时才运行，因为每一个都坐在一个属于作者的决定上。命名 harness 的清单用 `disable-model-invocation: true` 强制它；Codex 的 `allow_implicit_invocation: false` 放在 `.codex/skills/`，再链接进 `.agents/skills/`；Devin 在 `.devin/skills/` 下用 `triggers: [user]` 包装覆盖六个标 † 的 skill；Antigravity 则以规约里的 † 标记守住这六个 skill，并在 `.agy/skills/` 下守住 `/stage` 与 `/stage-auto`。另外十个在任务明显匹配时也可以由 agent 选用。每次运行都以报告和下一步的准确命令结束，自己不会接着启动别的运行：请求状态、审计或评审，就停在那份报告；继续推进是下文 `/stage-auto` 的事，或者由你明确要求某次运行接着做（规约 §11.4）。章节参数按编号、文件 slug 或标题对着 `notes/outline.md` 解析（规约 §5）；当前周期是 `notes/story.md` 里的 `cycle:` 字段。

有一条命令在名册之外：`stage-auto <目标> [involve=<level>]` 追求一个写明的目标，例如 `stage-auto 方法章节起草完成且其中数字审计完毕`。输入它即代表你显式授权本次目标运行启动目标所需的全部十六个 skill——包括六个标 † 的仅限显式调用 skill（`stage-proj-adopt`、`stage-stry-coach`、`stage-outl-planner`、`stage-resp-writer`、`stage-subm-packer`、`stage-pstr-builder`）——每次启动只做一个工作单元。它先运行 `stage-flow-status`（若只有授权之外的动作——例如一次证据导入或红线投稿上传——才能达成目标，它只打印那条命令，什么也不启动），再接手推进目标的下一步：十个未标记 skill 通过宿主原生机制启动；标 † 的 skill 则先用一行公告（匹配内容与目标），再分派一个子代理完整读取该宿主所属的 `SKILL.md` 并带上解析后的 `involve=<level>` 执行，把 `what matched → what ran → what it wrote` 记入决策记录，并在多轮对话重入时维护按目标记录的问答台账（Q&A ledger）；不推进目标的动作只列出、不执行，改为启动负责目标下一步的 skill，或负责其第一个缺失输入的 skill。目标检查通过时它停下；遇到专为留给你做选择的模式（`stage-refs-curator discover` 或 `position`、`stage-copy-editor style`、`stage-peer-reviewer extern=`）、红线动作、无人能答的强制确认点或问题（无头运行时原样报告并停下）、只读或无头模式下尚未经你确认的 venue 数值、只有你能推进的工作（待导入的证据、你尚未确认兑现的承诺）、既有未提交共享状态文件或本次调用中更早运行留成未提交且下一次运行要写的文件（先提交，再敲同一条命令）、同一次启动的重复、一整轮没有任何改动（多轮对话推进到该目标问答台账中的新问题除外），或一个失败动作的修复也失败时同样停下。只要求状态、审计或评审的目标，只启动产出那份报告的 skill，下一步轮到别的 skill 时就打印它的命令。每个强制确认点与作者专属事实决策照常询问，被启动的每个 skill 保留各自的提交步骤，目标运行中的任何一步都不导入证据（`mates/`）、不写收到的评审、不编造 venue 事实，也不提交、推送或上传到本机之外（规约 §11.5）。在活跃的协同多 Agent 会话中，或当目标可拆分为互不重叠的独立章节、图、表、阅读笔记或审计范围时，协调者可按规约 §6 并行推进这些互斥单元，同时保持单写者账本、构建/lint 验收、确认关口与单次提交边界不变。

每个 skill 都共用同一个参数形状——`<skill> [TARGET] [DESCRIPTION] [involve=<level>]`。`involve=low|medium|high` 最先被剥离，它设定这次运行问到什么程度（规约 §7.7）——它不会收回你已经给出的批准，也不会替你给出你没给的批准；每个 skill 都会剥它。目标照上面的规则解析。剩下的一切是一句描述：用你自己的话说明这次运行是为了什么——`/stage-sect-drafter 04_experiments 消融才是重点，开篇就摆出来`。它承载你的意图、你划的界限，以及你明确给出的授权：它可以把运行引到该 skill 自己的某条路径上，也可以提供运行随后记下的文字；一句要求执行某个明确操作的清楚请求——比如 `and commit it`——就预先回答了这个操作的提问，而背景交代或含糊的偏好什么也不回答。它绝不回答任何强制确认点（规约 §7.7），绝不替一个有歧义的章节名下结论，绝不放行一个没有指纹的数字，也绝不授权红线上的任何一件事。被描述引到某条路径上的运行，要在写任何东西之前说清自己走的是哪条，这样读错一次只赔一行字，而不是一处错改。若某个 skill 的首参数本身就是自由文本——`stage-refs-curator` 收论文标题，`stage-tabs-builder` 与 `stage-figs-designer` 收还没有提纲行的表或图的用途——那个参数就是描述。完整规则见[规约 §7.13](writing-workflow-conventions.md)。

在协同多 Agent 会话中，STAGE 不新增额外斜杠命令，也不强加固定角色表：团队拓扑、按独立章节/图/表/文献/审计项拆分、临时 helper 与同伴协商完全自由，仅以五条硬边界约束每位参与者——不自动扩权（六个 `†` skill、强制确认点、STOP 红线与 `involve` 语义不变）、skill 作为结果契约并守住 §9 零编造红线与 `mates/` 只读、默认在主工作区按互斥文件所有权编辑（隔离工作区副本须先合回并通过 `execs/run.sh` 与 `execs/scpts/lint.sh` 验收再清理）、共享账本与单次提交归协调者单写，以及独立盲审/审计（`stage-peer-reviewer`、数字与引文核查）隔离起草上下文并设 2–3 轮无收敛熔断。完整契约见[规约 §6](writing-workflow-conventions.md)；九套宿主的能力分级适配（含 `/swarm`、`/teamwork` 的 `involve=` 钩子解析与具体模型固定、`agy 1.6.2+` 下 `invoke_subagent` 默认严格 `inherit` 且支持作者显式指定 Gemini 具体模型与独立 `SessionStart` `--resolve` 溯源，以及四档内置模型的按需内联 `run_workflow`）见[规约 §13](writing-workflow-conventions.md)。

## 各个 skill

### stage-proj-adopt

Slash-only。通过一次访谈把一个新的或已有的论文仓库接进 STAGE：配对的 STAR/研究仓库写入 `.env` 的 `RESEARCH_HOME`、目标 venue、以及已经存在些什么。面对一个被接入的 tex 项目，它盘点文件、提出它们如何映射进这套布局——动手之前先确认——并把找到的证据转交 `stage-evid-curator`。草稿里已经躺着的数字被登记为 `unsourced` 主张，这让既有正文变成一份显式的审计待办，而不是无声的债。写 `notes/adopt.md`，其中记下的目标 venue 由 `stage-stry-coach` 在开启周期时作为推荐项提出；从不写 `cycls/**`。

### stage-evid-curator

证据关口。为 STAR 来源跑 `execs/scpts/import.sh`（内容未变时保留原 `imported:` 日期）；把手工投放的文件登记到 `mates/manual/` 下，在 `mates/MANIFEST.md` 里写成 `manual` 条目，来源用自由文本写明（"results emailed by X, 2026-08-01"）；用 `import.sh --diff` 查上游过期，并用 `import.sh --verify` 做离线磁盘 SHA-256 完整性与未登记文件检查。它绝不原地编辑证据内容——证据出了问题，要么在来源处修好再导入，要么就一直显形在那里。

### stage-stry-coach

Slash-only。以对话为先的故事塑形：有 STAR 配对提供导入的 idea 文档与 digest 时它先读，否则就访谈，直到 pitch、问题、核心想法、贡献与 venue 理由在 `notes/story.md` 里彼此立得住。每条贡献点名它的 claim ID，记录表 `notes/claims.md` 以这些主张为种子建立，状态 `proposed`。它同时创建 `cycls/<cycle>/venue.yml`——页数上限、截稿日期、回复格式——且只用用户确认过的数字：skill 绝不臆造 venue 规则（规约 §9c）。

### stage-outl-planner

Slash-only。把定稿的故事变成论文的骨架：`notes/outline.md`，其中章节表的页数预算加起来不超 venue 上限，另有图计划、表计划、以及主张→章节的分配；骨架文件 `manus/secs/<nn>_<slug>.tex`，每个开头以注释块写着它的章节简介，对应的 `\input` 行在 `main.tex` 里取消注释，`figs/00_teaser.tex` 生成之后标题下的首图位置也一并取消注释；以及一份播好种子的 `notes/notation.md`。跑完这一次，论文就以真实结构编译得出来，而之后每个 skill 都知道什么该放哪、每节必须扛哪些主张。

### stage-sect-drafter

**每次调用起草或修订一节**，按规约 §5 解析。它装载该节的简介、映射到该节主张的证据、相关的记录表行、`notes/notation.md` 与可选的作者文风档案，然后按自然写作契约写 tex。段落先给出具体主张，技术术语保持稳定；段落级检查清理集中出现的公式化支架，同时不改变受保护内容。任何缺 `mates/` 指纹的数字都写成 `\todo{...}`——没有第三种状态（规约 §9a）。收尾时它更新记录表（`Stated in`，状态 → `drafted`）、把新符号追加进记号表、并更新该节的提纲行，于是起草一节就把整套账目一起带动了。

### stage-tabs-builder

**只从 `mates/` 证据**生成 `manus/tabs/*.tex`：`booktabs` 风格（按 `references/table-design.md`，正文 `0x_*` 表格默认带色带样式——局部清零 `\aboverulesep`/`\belowrulesep`、从 `notes/style.md` `## Visual` 或 `stage.sty` 的 `Light*` 取色调表头与浅色交替带、普通单元格放垂直撑杆、可选行内比例条或色标辅助数值；附录 `1x_*` 表格保持简洁开放三线样式），每个数据行一条 `% src: mates/<...>#<anchor>` 注释，每个缺失取值一个 `\todo` 单元格，每个含 `\todo` 的数据行开出（或翻转）一条 `unsourced` 主张；支持在 `lint.sh` 前通过 `fig_render.pl table`（及 `onpage`）做紧裁切 3× 预览。它更新提纲的 Tables 行与记录表。把数字手敲进表格，正是这个 skill 存在要杀掉的失败模式——它建出来的表，`stage-clms-auditor` 可以逐行重新审计，不需要哪个人记得某个数是哪来的。

### stage-figs-designer

它拥有图的清单（提纲的 Figures 表）、整篇论文的视觉系统（`notes/style.md` 的 `## Visual`——色板锁定、精选字体、通过 `fig_render.pl measure` 实测的 `1col`/`2col` 版心宽度、正文不重复的主/备图表形态，以及 `mates/manual/` 中登记的视觉参考图；与 `stage-copy-editor` 按节共管 `notes/style.md` 并原样保留其散文各节）以及每张图的全程：用途、`manus/figs/srcs/` 下可编辑的源文件（跨九套宿主通用的 HTML/SVG `.html` 经 `fig_render.pl html` 由无头 Chrome 渲染矢量 PDF、基于 `references/plot-kit.md` 的精确磅值 Matplotlib `.py`、TikZ `.tex`、Draw.io `.drawio`、宿主支持时的可选本地一页 `.pptx`，或者用于导入美术素材的 MANIFEST 条目）、与源文件并列的渲染 PDF（配 `.render.yml` 哈希校验与 `fig_check.pl` 分级印刷质检及 `strays` 孤立数字门禁，硬拦截多页、未嵌字体/Type 3 字体、过小字号、裁边、文字重叠与无出处印刷数字），以及图文件 `manus/figs/<nn>_<slug>.tex`——含 float、label 与每句数字均带 `% src:` 行的图题，图题陈述的主张记入 `notes/claims.md`——由所在章节用一行 `\input` 引入。跨九套宿主均支持用零 Python 的 `fig_pptx.pl` 执行 `pptx FIGURE`（导出 1:1 论文伴生 `.pptx` 到 `manus/figs/srcs/` 或 16:9 汇报宽屏版到 git 忽略的 `wkdrs/figs_pptx/`）与 `adopt-pptx FIGURE`（按 `references/pptx-bridge.md` 将手工微调的 `.pptx` 回流接管为主源，自动迁移 `.sources.md`、保留旧代码源为只读参考、经 `soffice` 或 PowerPoint/Keynote `--external-pdf` 过 `fig_check.pl` 门禁，并对 `.py` 数据图强制二次确认与 `--strays` 数字门禁）。按需支持在 git 忽略的 `wkdrs/figs_studio/<nn>_<slug>/` 下运行 `explore`（多候选并行探索 + 中立拼图）、`refine`（快照回滚/三路提升/四路配色/建议清单）与冷启动盲审 `proof` 工作室流程（`references/studio-workflow.md`），涉及正文句子的同步需求记入 `tasks/figs_handover.md`。每个渲染出的 PDF 要么有源文件、要么有 manifest 条目；没有出处的 PDF 不会存在。teaser 图（`main.tex` 标题下 `[htb]` 槽位里的 `figs/00_teaser.tex`）有专属检查清单——它必须符合视觉工艺契约、通过 `fig_check.pl`，并由作者在该图文件里写下自足图题。

### stage-refs-curator

参考文献的卫生与阅读笔记库。它给 `manus/bibs/reference.bib` 去重、保持 key 与 venue 字段一致，把新读的论文收成 `notes/refs/<ABBREV>.md` 笔记（其中 Citable facts 一节精确到足以拿来审计）外加一条索引行与一条 bib 条目，并做相关工作定位：一份工作属于哪个簇、关于它有什么可以拿来说。当 STAR 配对导入过 `metds/refs/` 时，它以那些笔记为种子，而不是从零开始。转换出来的笔记会带上上游笔记的 `depth:`，上游只略读过的论文因此仍然看得出是略读，不会混成这里读过的。

没有配对可播种时，`discover` 就是冷启动的路，也是唯一一个按主题检索的模式：它从 `notes/story.md`、主张记录表，以及已经起草的那些章节里构建画像，每个适用的种类各出一条查询，只要还能翻出新东西就继续；结果太薄时走引文图去长，但绝不让扩展吃自己翻出来的东西，带回排好序的候选，每条都已抓到记录。然后它停下来提问——什么能进参考文献底盘，在任何 involve 档位下都是作者的决定，检索翻出来的东西在被挑中之前一律不进 bib、也不进笔记。作者挑中的走原样不变的收录流程；被放过的记进索引，好让下一轮提议点别的；每条查询连同命中数一并记录，落空的也记。除此之外，实时检索只留给 `stage-peer-reviewer`，两个 skill 在同一份引用完整性约定之下工作（规约 §9b），包括周期匿名时退到只用主题词这条。

### stage-copy-editor

打磨那一遍，作用于一节或整篇手稿：清晰度、流畅度、自然的学术表达、对着 `notes/notation.md` 的一致性（术语规范、缩写首次使用），以及朝提纲预算裁短篇幅。编辑前先冻结事实、数字、key、来源锚点、todo、归属、主张强度和证据要求的限定语；随后判断模式组合及其修辞作用，在段落尺度重写，而不是照禁词表换词。编辑后逐项对照受保护清单；无法证明含义未变的地方只报告、不施行。最后运行构建和 lint，散文警告仍只供复核。它无法就地修掉的系统性问题写进 `wkdrs/reports/POLISH_<date>.md`，并以比报告留得更久的复选框记入 `tasks/polish_followups.md`，好让这些问题被刻意处理，而不是被顺手抹平。

它也是论文的腔调被写下来的地方。`style` 模式把作者的行文偏好记进 `notes/style.md` 的散文各节（规约 §8.11——并原样保留 `stage-figs-designer` 负责的 `## Visual` 节）：九个档位覆盖句长与节奏、语态、段落开头、过渡方式、限定语、罗列形式、时态和数学密度；另有一份讲句式的 prefer/avoid 清单、这篇论文不用的那些词，以及这些结论所依据的样例——来路是访谈、作者指定的段落、或者一个命名预设。散文档位只约束 `manus/` 正文，而且压不过任何东西：§9 最先，其次是记号规范，再次是 venue 的格式，最后才是它，所以没有任何档位能授权一个数字或改变一句话断言了什么，而样例给的是档位、不是句子。`stage-sect-drafter` 起草时读它；打磨那一遍对着它量出手稿的数并如实报告，绝不把一个档位变成闸门。没人要求就没有散文档案，它不存在是默认状态，不是缺口。

### stage-clms-auditor

数字审计。它从 `manus/main.tex`、`manus/tabs/`、`manus/figs/*.tex`、`manus/figs/srcs/`（`*.sources.md`、`*.py`、`*.tex`）与 `manus/secs/` 里抽出每个数字，顺着 `% src:` 注释与记录表证据链接把每个数字追到一条带指纹的 `mates/` 条目，并为每个数字给出判定：matched、mismatched 或 unsourced。它据此翻转记录表状态（`verified` / `unsourced`），用 `import.sh --diff` 检查上游过期并用 `import.sh --verify` 核验离线磁盘完整性，整篇审计写 `wkdrs/reports/CLAIMS_<date>.md`（局部审计写 `CLAIMS_<date>_<scope>.md`，不覆盖当天整篇报告），并为每次失败在 `tasks/claims_followups.md` 开一条结构化待办。报告的 `inputs_sha256:` 绑定手稿、记录表、提纲、接入记录与已登记证据的内容；证据刷新后，即使主张仍为 `verified`，旧审计也会失效。数字动过就跑它——它很便宜，而且它就是最终论文的数字之所以可信的原因。

### stage-cite-auditor

引用这一侧的对应物：借由 `cite_check.pl`，每个 `\cite` key 都必须能在 bib 里解析；手稿关于某个被引工作作出的每条断言，都必须能对着一份阅读笔记核查（`notes/refs/`，或 `mates/MANIFEST.md` 已登记且经 `import.sh --verify` 核验的导入 refs）——核查不了的断言会被标出，绝不静默修改；一遍缺引用扫描覆盖那些明显需要支撑的说法；bib 字段过一遍卫生检查。整篇审计写 `wkdrs/reports/CITES_<date>.md`（局部审计写 `CITES_<date>_<scope>.md`）并带 `inputs_sha256:` 新鲜度指纹，为每处失败在 `tasks/cites_followups.md` 记一条结构化复选框。它与 `stage-clms-auditor` 一起，从两端合上编造边界：我们自己的数字，以及我们关于别人的陈述。

### stage-peer-reviewer

一个模拟程序委员会。panel 模式派出五个视角——新颖性与相关工作、技术可靠性、实验严谨性与可复现性、清晰度与呈现、以及一个魔鬼代言人（构建最强的诚实拒稿理由，并裁定它能否熬过 rebuttal）——每个视角都带着问题清单、一份引用完整性约定（提到的引用要么在论文自己的 bib 白名单里，要么由一次记录在案的实时抓取核实过；记忆永远不是来源），以及运行目录下它自己要写的那一份评审文件，外加它的抓取缓存。只有视角 1、3、5 执行外部检索（视角 2 与 4 严格离线并在需要时写 `leads`），礼貌速率最多按三位并发检索员分摊；只要 `venue.yml` 未确认或 `anonymized:` 留空，以及 `anonymized: true`、`ANON=true` 或未公开的 `extern=`，保密模式默认开启；每位检索评审员在跑查询之前就写下"什么样的命中能结算它"并原样缓存 `curl` 响应，主席检查原始缓存并亲自套用判据后才允许点名一条引用（§6.6）。主席核验每一个锚点、综合出一份带显式 `W1`/`M1`/`Q1` 编号的综合评审，并按锚定的评分档打分——按 `venue.yml` 的 `scale:` 取 6 分制会议刻度（`conference` 映射到 `conference-6`）或期刊决定档——带硬性封顶（已核实、且未被讨论的前作已经做了核心贡献，分数封顶在 2）与一个诚实的置信度；`quick` 跑单遍版本。持久产物是 `cycls/<cycle>/reviews/SIM_REVIEW_<date>.md`，其中每条 weakness 点名它攻击的 claim ID——正是这一点让 `stage-resp-writer` 能把模拟评审与真实评审解析进同一本逐点记录表；各视角评审与引用审计住在本次运行的 `wkdrs/reports/` 目录。它绝不编辑手稿：它负责攻击，起草循环负责回答。

其中的清晰度视角还会使用自然写作契约：宣传式过度宣称、模糊归因、术语轮换、各节重复模板、泛化结论和聊天机器人残留都作为带锚点的呈现问题报告，绝不被说成 AI 作者身份的证明。

`extern=<path>` 把同一个评审组指向一篇本仓库没有写的论文——别人请你审的那份 PDF。五个视角、引用完整性约定、锚定的评分档与封顶表都不变；掉下去的是那些只对我们自己这篇论文才成立的东西。没有周期要解析，也没有记录表可攻击，所以 venue 与它的刻度在给评审组下简介之前问一次，而 `attacked_claims` 保持为空。没有构建——文件交过来是什么样就读什么样。检索默认走保密模式，因为一篇送到审稿人手上的论文，在它的主人说不是之前就还在审中，而一条带着它标题的查询会告诉检索日志谁在审什么。报告是 `wkdrs/` 下的一份 `REFEREE_<date>.md`，或者 `out=` 指定的目录：绝不进 `cycls/<cycle>/reviews/`，那个目录被 `stage-resp-writer` 读成*本篇*收到的评审。不提交、也不登记，因为给别人投稿写的审稿意见书不是本篇论文的阶段之一——运行会把这一点说出来，也会说明 `wkdrs/` 是可重新生成的，想留住报告就得把它拷出去。

### stage-resp-writer

Slash-only。把评审解析成一本逐点记录表——真实的 `received_*.md` 文件（由用户投放进 `cycls/<cycle>/reviews/`）和/或 `SIM_*` 文件——把每条评审意见映射到它攻击的主张与回答它的证据；在 venue 官方的 `response_limit` 之内起草回复；真实评审一到，回复只回答它们，模拟评审的意见点留在逐点记录表里备用，并主动询问是否撤回尚未关闭的 `SIM-*` 准备项；真实评审的每一条承诺记入 `tasks/<cycle>_promises.md`（模拟评审准备项记入不阻断打包的 `tasks/<cycle>_sim_promises.md`）；把让步掉的主张在记录表里降级为 `weakened`（撤回该主张的最后一条让步时可经用户确认恢复为 `drafted`），手稿仍在陈述的每一条再配一个复选框，要求按让步后的强度重述。写 `cycls/<cycle>/response/RESPONSE_<date>.md`。对评审人许下的承诺变成一条被跟踪的任务，而不是一个愿望。

### stage-subm-packer

Slash-only。预检与打包：`preflight.pl gate`、`import.sh --verify`、`run.sh` 构建、`lint.sh`（当 `venue.yml` 指定了模板包时使用 `--skip-page-limit`）与 `audit_figs.pl`（对活跃图的渲染 PDF 强制检查嵌入非 Type 3 字体、零裁边/重叠与零无出处 `strays` 数字）必须通过，venue 模板转换及其 `page_limit_main` 硬关口先于交互式放行与 venue 清单核对运行，图表检查齐备，经 `preflight.pl verify-pkg --compile`（阻止 `.html`/`.css`/`.js`/`.map.md`/`.pptx`/`.py`/`.drawio` 等可编辑图源进入源码包）独立编译验证的包——PDF 与可直接投稿的源码——落到 `wkdrs/builds/` 下，同时通过 `fig_render.pl pages` 输出正文 4 拼页节奏总览图 `wkdrs/builds/layout_pages_<cycle>.png`。`tasks/claims_followups.md` 中未关闭的 `unsourced`、`mismatched` 与 `dead evidence link` 条目以及 `notes/claims.md` 中已陈述的 `unsourced` 主张硬阻断打包；完整性扫描列出仍处在 `weakened` 的主张、最近一次数字审计未核验的 `performance` 或 `factual` 主张、缺失或过期的整篇 `CLAIMS_*` / `CITES_*` 审计以及其余未关闭跟进项作为可记录放行的软发现，SUBMISSION 记录连同放行一并列出它们。它写 `cycls/<cycle>/SUBMISSION_<date>.md` 记录什么投到了哪里，并创建 git tag `freeze/<cycle>_<date>`——冻结 tag 唯一的出处（规约 §1）。它同样拒绝一个 `notes/adopt.md` 的 `backfilled:` 仍为空的被接入仓库（空待办的新建仓库标记 `backfilled: n/a` 直接通过）——那是唯一一种 `lint.sh` 会在一堆追不到任何东西的数字之上读出"干净"的状态（规约 §9a）。camera-ready 模式还会在 `tasks/<cycle>_promises.md` 仍有未勾选的框时拒绝打包，回应一封 response letter 的期刊修订稿的评审包也是如此：对评审人的承诺要在任何东西发出去之前兑现。

论文取得 venue 自己的形状也在这里发生。`convert` 模式读用户提供的官方模板包——解包进 `cycls/<cycle>/template/`，与该周期的 `venue.yml` 并列，而 `template:` 指名的是模板包里那个 class——并在 `wkdrs/` 下生成一份能在 `TEXINPUTS="" BSTINPUTS=""` 下独立编译的副本：模板包支持文件与精简的 `compat.sty` 放副本根目录，标题、作者与 abstract 用模板包自己的宏，`stys/stage.sty` 逐字带过去——那一层本来就是为跨模板存活而建的。`manus/` 永不被编辑，也不往里新增任何东西——模板包待在 `lint.sh` 会扫 `\todo` 与身份泄漏的那棵树之外——而副本每次运行都从头重新生成，所以没有第二份真值源，也没有漂移。模板绝不去抓、也绝不凭记忆重建——管数字的那条边界同样管版式（规约 §9）。`convert` 刻意跳过所有冻结关口：把论文塞进页数上限要转很多次，而每一次都发生在手稿里还有 `\todo` 的时候。`page_limit_main` 量的是转换出的副本的页数，不是预印本构建的页数。转换替你做不了的事——被丢掉的 `\keywords`、需要拍板的附录顺序——会变成 `tasks/<cycle>_venue.md` 里的一行 `- [ ]`，各自点名由哪个 skill 来修。那份清单是被更新而不是被重新生成的，所以拍板过的条目不会再冒出来；而且与 `tasks/<cycle>_promises.md` 不同，它里面未勾选的框不阻断任何东西：那些是发现，不是对评审人的承诺。

### stage-pstr-builder

Slash-only。海报不是把论文重新灌进一张更大的纸——它是取舍，而做这个取舍就是这个 skill 的全部。`plan` 从 `notes/story.md` 的 pitch 提炼出一句核心结论，走一遍 `notes/claims.md` 取到达 `verified` 的行（以及所关联的 `performance` 主张全部达到 `verified` 的 `drafted` 态 `contribution` 行），提议出承载贡献的那几条，并把其余的记为可见的排除项，好让后来的运行不再翻已定的案；写任何东西之前由用户确认。`render` 把这份计划变成 `cycls/<cycle>/poster/poster.tex`——一个计划分区一个块，主张的措辞取自记录表那一行而不是重新论证一遍，图从 `manus/figs/srcs/` 原样引入（支持 `.pdf`/`.png`/`.jpg`/`.jpeg`/`.eps`）或原样复用 `manus/figs/` 的内联 TikZ——并编译进 `wkdrs/builds/poster_<cycle>/`。这里从不新画美术素材：一张在海报尺寸下失效的图，是给 `stage-figs-designer` 的发现。

两条边界让它是一个 STAGE skill，而不是一个通用海报工具。数字带 `% src:` 注释指向带指纹的 `mates/` 证据，与表格行的做法完全一致；而手稿的第三种状态在这里不存在——`check`（由 `poster_check.pl`、`import.sh --verify` 与 `audit_inputs.pl check --has-current-all` 支撑）遇到 `\todo`、被篡改证据、未嵌入或 Type 3 字体、文字裁边或重叠，或过期的数字审计就硬失败，因为标记是给没人印出来的草稿用的，而这张纸是要印的。可读性也是算术而不是观感：纸张尺寸是用户确认过、记在海报计划里的事实，所以有效字号按印刷尺寸折算，对着这个 skill 自带的 `references/poster-layout.md` 里的下限核对，并点名纸面上最小的那处文字连同其量出的字号（同时分区点缀色可与 `notes/style.md` `## Visual` `### Palette` 协调一致）。海报还是唯一不继承 `ANON` 的产物——它带作者名，因为你就站在它旁边；这也正是它放在 `cycls/` 而绝不放在 `manus/` 的原因，后者是 `lint.sh` 搜捕身份泄漏的那棵树。会议给了官方海报模板包就逐字节照抄且从不编辑；只给了尺寸，就用自带的 `tikzposter` 模板按该尺寸出图（美制 `36 × 48` / `48 × 36` in 通过显式 `geometry` 覆写），而模板包绝不抓取、也绝不凭记忆重建（规约 §9）。

### stage-flow-status

整条流程的只读地图：按提纲给出每节、每图、每表的状态；按状态给出主张覆盖计数；证据新鲜度；refs 数量；周期状态；最近一次构建与 lint 结果；以及**一个**下一步动作，连同它确切的命令。它什么都不写——连报告都不写。回到论文时跑它、决定下一步之前跑它，或者当你脑子里的状态和磁盘上的状态可能已经错开时跑它。

## 各处定义在哪

- 共享规则与 § 编号：[writing-workflow-conventions.md](writing-workflow-conventions.md) —— 产物登记表是 §8，编造边界是 §9，布局是 §10。
- skill 本身：只在 `.agents/skills/` 下以工具中立形式编写（Antigravity、Codex 与 Devin 直接加载），再机械移植到六套具名 harness 技能树；仅属于某个 harness 的行为放进该树的适配 rules 或带锚点的 overrides。
- 面向用户的总览与快速上手：仓库 [README.zh-CN](../../../README.zh-CN.md)。
