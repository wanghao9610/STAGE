# 可选本地 PPTX 制图管线

> 本文件是 `pptx-pipeline.md` 的中文对照版，随英文版同步维护，供人阅读；运行时装载的仍是英文版。两版冲突时，以 `pptx-pipeline.md` 为准。

仅当 `stage-figs-designer` 的第 0 步在当前运行环境中检测到本地 PPTX 制图管线时，才装载本参考文档。不具备这些本地工具的环境沿用 `SKILL.md` 中的通用 TikZ / Python / Draw.io / 已登记 `mates/` 外来图工作流。

## 1. 检测与前置依赖

在规划或构建本地 PPTX 图表前，检查本地制图管线是否可用：

- **排版器（必需）：** 已安装的 `Presentations` skill 以及 `@oai/artifact-tool`。
- **渲染器（输出最终 PDF 必需）：** 通过工作区依赖加载器解析到的 `soffice`（严禁硬编码本机路径，严禁自行安装渲染器；规约 §2、§3.5）。
- **视觉检查工具（最终质检必需）：** `slides_test.py`、`render_slides.py` 与 `view_image`。
- **示意素材生成器（可选）：** `image_gen`。

当排版器存在时，加载 `Presentations` skill 及其必需的 PowerPoint 样式与 API 说明，再调用工作区依赖加载器。将论文的图表说明视为明确的定制视觉指导：不要套用通用幻灯片模板，也不要在图中暴露幻灯片规划用语。缺少渲染器或检查工具属于降级检查：将 `Status` 保持在 `final` 以下，写明缺失的具体命令，不要用未记录的导出链路替代 PPTX→PDF 流程。

## 2. 管线规则

1. **本地唯一可编辑源是单页 PPTX。** 使用该管线新建或实质性修订的每张图都对应单页 `manus/figs/srcs/<nn>_<slug>.pptx`；`notes/outline.md` 的 `Figures` 行在 `Source` 列写该文件路径，`manus/figs/srcs/<nn>_<slug>.pdf` 由其导出。该管线可用时，`plan` 模式为本地构图把 `Source` 填为 `manus/figs/srcs/<nn>_<slug>.pptx`（外来图则填计划中的 `mates/` 路径）。审计期间保留已有的传统 TikZ、Python 与 Draw.io 源文件，仅在下次实质性修订时建议切换为 PPTX。
2. **生成像素只是示意，绝不是证据。** 仅在需要概念物体、纹理、场景或原生形状难以表达的独立科学插图时使用 `image_gen`。绝不生成曲线图、基准样本、模型定性输出、论文截屏、徽标、文字标签、数字或任何要求审稿人视为实测结果的内容。所有文字、箭头、连线、坐标轴、数据标记、图例、标注与数值都必须留在可编辑 PowerPoint 对象中。当 `ANON=true` 时，提示词不得包含论文标题、作者身份、仓库路径、未公开数值或论文原句；若无法以通用方式描述，则改用原生形状绘制。
3. **每个绘图数值与断言都经由 `.sources.md` 溯源（规约 §9a）。** 排版前先创建 `manus/figs/srcs/<nn>_<slug>.sources.md`。为每条数据系列与每条含数字或比较关系的图注主张各写一行 `% src: mates/<...>#<anchor> sha256: <hex>`，其中 `<hex>` 取自本次运行所读 `mates/MANIFEST.md` 的 `sha256:`；记录 `sha256:` 时每行只放一个 `mates/` 锚点，以便 `audit_figs.py` 逐条校验指纹，禁止用总括行覆盖多条系列。在 PPTX 演讲者备注的 `[Sources]` 区块中镜像同一套元素到锚点的映射。缺少带指纹证据的数值不得画入图中，必须在 `manus/figs/<nn>_<slug>.tex` 图注中写为 `\todo{...}`；严禁凭记忆填点、插值或绘制看似合理的曲线。
4. **生成素材保持可复现且有边界。** 每个采纳的 `image_gen` 输出存入 `manus/figs/srcs/<nn>_<slug>.assets/`；嵌入前用 `view_image` 检查，并在 `manus/figs/srcs/<nn>_<slug>.sources.md` 中记录完整提示词、预期裁剪区域与 `role: illustrative-only`。素材文件与提示词是辅助记录，`manus/figs/srcs/<nn>_<slug>.pptx` 仍是可编辑源文件并嵌入采纳后的像素。每次运行仅处理一张图以控制调用与审核范围。
5. **渲染记录基于精确哈希，而非修改时间。** 将 `manus/figs/srcs/<nn>_<slug>.pptx` 导出为 `manus/figs/srcs/<nn>_<slug>.pdf` 后，计算两者的 SHA-256 并写入 `manus/figs/srcs/<nn>_<slug>.render.yml`，包含 `source_sha256`、`output_sha256`、`renderer` 与真实日期 `rendered`（`date +%Y-%m-%d`）。绝不以文件 mtime 判断新鲜度；PPTX 已改而 PDF 未重导时即便两者都在盘上仍属过期。

## 3. 构建步骤（替代主流程第 3.3 步与第 4.1 步）

1. **映射证据与视觉素材。** 确定目标稿件宽度与长宽比，勾画视觉层级并标出承载数据或主张的元素。在第 3.2 步执行 `import.sh --diff` 新鲜度检查后，经由 `notes/claims.md`、`mates/MANIFEST.md` 与本次打开的证据文件逐项解析每个数据元素，在排版前写好 `manus/figs/srcs/<nn>_<slug>.sources.md`。缺少证据时路由至 `stage-evid-curator`，保持 `Status` 为 `sketch`，且不绘制缺失元素。判断 `image_gen` 是否能显著提升纯示意层：若需要，说明正在生成示意素材，规划裁剪与留白，提示词明确禁止文字、标签、数字、徽标与水印，调用 `image_gen`，用 `view_image` 检查结果，仅将采纳的文件保留在 `manus/figs/srcs/<nn>_<slug>.assets/` 并在 `manus/figs/srcs/<nn>_<slug>.sources.md` 中登记提示词、裁剪与 `role: illustrative-only`；若不需要，则全部用可编辑 PowerPoint 对象绘制。
2. **排版并检查可编辑 PPTX。** 在 `wkdrs/builds/figs/<nn>_<slug>/` 下编写临时 ES 模块调用 `@oai/artifact-tool` 生成单页 PowerPoint，输出至 `manus/figs/srcs/<nn>_<slug>.pptx`，画布尺寸按目标图表长宽比定制（除非图表本身需要，不用默认 16:9 幻灯片尺寸）。先建连线再建节点以保证连线位于图形下方，所有科学标签与数据标记保持原生可编辑对象，采纳的栅格素材仅作为示意层嵌入，并在演讲者备注中写入镜像的 `[Sources]` 区块。运行 `slides_test.py`，用 `render_slides.py` 渲染为 PNG，再用 `view_image` 全尺寸检查；修复所有非预期重叠、裁切、换行、断线、模糊裁剪、标签不一致以及与 `notes/notation.md` 的出入，且不得通过将字号缩至印刷可读下限以下来过检。
3. **导出 PDF、二次视觉核查并写 `.render.yml`。** 通过工作区依赖加载器解析 `soffice`，无头导出 `manus/figs/srcs/<nn>_<slug>.pptx` 到 `wkdrs/builds/figs/<nn>_<slug>/`，用 `pdfinfo` 确认恰好为 1 页 PDF，将该页原样复制到 `manus/figs/srcs/<nn>_<slug>.pdf`。将最终 PDF 页面渲染为图像后再次用 `view_image` 检查——仅看 PPTX 预览不能证明交付 PDF 无误。对最终 PPTX 与 PDF 计算 SHA-256，写入 `manus/figs/srcs/<nn>_<slug>.render.yml`（`source_sha256`、`output_sha256`、`renderer`、`rendered`）。对照 PPTX 备注与可见元素重读 `manus/figs/srcs/<nn>_<slug>.sources.md`。
4. **汇回主流程第 4.2–6 步。** 按 `SKILL.md` 继续编写 `manus/figs/<nn>_<slug>.tex`、更新 `notes/claims.md`、检查宿主节 `\input`，并执行单次构建与 lint 检查（`bash execs/run.sh && bash execs/scpts/lint.sh --no-build`）。在 `teaser` 运行的第 5 步检查清单中额外核对两项：(a) 每个 `image_gen` 图层明显仅作示意、无内嵌科学标签或数据，且已登记提示词与 `role: illustrative-only`；(b) `manus/figs/srcs/<nn>_<slug>.pptx` 与 `manus/figs/srcs/<nn>_<slug>.pdf` 与 `manus/figs/srcs/<nn>_<slug>.render.yml` 中的 `source_sha256`、`output_sha256` 一致，且该 PDF 正是已核查的单页导出。在第 6.2 步报告中列出 PPTX、`.sources.md`、`.render.yml`、`.assets/` 路径、所用 `image_gen` 提示词及记录的渲染哈希。

## 4. 管线产物

- `manus/figs/srcs/<nn>_<slug>.pptx` —— 每张管线构图的可编辑单页源文件。
- `manus/figs/srcs/<nn>_<slug>.sources.md` —— 可 grep 的元素映射表：每条系列或主张一行带 `sha256:` 的 `% src:` 锚点，以及标明 `role: illustrative-only` 的完整 `image_gen` 提示词。
- `manus/figs/srcs/<nn>_<slug>.assets/` —— 嵌入 PPTX 的已采纳示意栅格素材；无需时不存在。
- `manus/figs/srcs/<nn>_<slug>.render.yml` —— `source_sha256`、`output_sha256`、`renderer` 与真实渲染日期 `rendered`。
- `manus/figs/srcs/<nn>_<slug>.pdf` —— 经 `soffice` 从 PPTX 导出的单页 PDF。
