# Hexa 审查与验证记录

2026 年 11 月 30 日。审查基线为 Hexa 1.3.9。本目录是工作区快照，缺少 Git 元数据。

## 主要发现和处理

| 优先级 | 发现 | 本轮处理 |
| --- | --- | --- |
| 最高 | 清点模型和作答模型可以同时把 R/R 读成 R/S。原先的分子标识一致性检查会放行。 | OpenChemLib 从候选分子计算 CIP 描述符，与图上识读到的 R/S、E/Z 进行计数对照。明确冲突时拦截。整页中的多手性中心若缺少足够构型标签，保留待核对状态。 |
| 最高 | 候选有合法 SMILES 仍可能画错原图。冲突发生后学生过去无法直接修正候选。 | 显示候选和可用选区，支持预览、编辑、重新校验和重试。含未知原子的候选无法通过确认。用户采纳后才将 SMILES 加入下一条提问。 |
| 高 | 旧图片可能在无关追问中再次进入模型上下文。流式数据先缓存在内存，提交期间无法停止。 | 无关追问省略旧附件。普通文字逐步显示，结构和路线优先展示完整结果。停止时关闭请求客户端并保留草稿及已有上传引用。首次图片作答超时会先中止本次 HTTP 请求，再进入有限的格式恢复。 |
| 高 | 多目标文本合成题可能把不同目标串接，错误条件还可能在结构比对成功时显示。 | 复用已有的分题结果协议，明确要求每个目标独立作答。约束产物预测、竞争反应、后处理、价态和电荷的讲解。缺少可靠结构的普通题可以给出待核对原因并省略依赖该结构的结论。 |
| 中 | 附件难以在提交前复查，历史难定位，深色主题下结构和文字需要分别处理。 | 图片在草稿中可查看、放大、旋转和裁剪。历史可按提问搜索。跟随系统主题，黑色键线保持在白底绘图区。 |

### 图像、转写与推理

- **图像处理**。普通 JPEG/PNG/GIF/WebP 保留原始字节上传。HEIC 在设备上转成 PNG，可能先缩至 2048 像素。整页保留原附件，按版式附加重叠局部视图。手动裁剪保留白色边距、输出 PNG，并提高了长边上限。裁剪、旋转、放大和平台解码都不能恢复源图片已经缺失的楔键或字样。DeepSeek 会在推理前按像素数调整尺寸，`detail: original` 也受模型的预处理约束。 [DeepSeek Vision 文档](https://api-docs.deepseek.com/guides/vision/)
- **视觉转写**。`deepseek-flash` 在当前接口支持真实图像内容。单分子选区走结构转写与文字 OCR，整页走分题清点、作答和端点复核。OCR 只读取可见标签。来自同一模型的多次结果仍可能共享偏差。套用同一规则的校验可以发现矛盾，仍有可能漏掉位置异构、匹配分布相同但位置对调的构型，以及模型完全漏报的特征。 [DeepSeek Vision 文档](https://api-docs.deepseek.com/guides/vision/)
- **化学推理**。本机绘图和图等价判断不验证试剂、反应条件、机理、选择性和后处理。教材层面抽查了本次答案的酮还原和缩酮水解。四条已显示路线的核心转化成立。低清版第 3 题把 NaBH₄ 和 LiAlH₄ 放进同一条笼统后处理说明，缺少按试剂区分的操作条件。它适合作为课堂转化解释，实验步骤还需单独审查。 [OpenStax 酮还原](https://openstax.org/books/organic-chemistry/pages/19-7-nucleophilic-addition-of-hydride-and-grignard-reagents-alcohol-formation) · [OpenStax 缩醛形成和水解](https://openstax.org/books/organic-chemistry/pages/19-10-nucleophilic-addition-of-alcohols-acetal-formation)

### 专用识别引擎

| 工具 | 调研和取舍 |
| --- | --- |
| OpenChemLib | 已是 Flutter 端的 BSD 3-Clause 绘图与结构校验依赖。继续用于价态、化学图等价和 CIP 核对，边缘场景仍需对照。 |
| RDKit | BSD 3-Clause，可用于化学合法性、分子描述符和参考评估。项目已有可用的本机校验，双引擎维护需有实际增益。当前环境未成功安装 Python 包。 [RDKit 文档](https://www.rdkit.org/docs/RDKit_Book.html) · [许可](https://github.com/rdkit/rdkit/blob/master/license.txt) |
| MolScribe | MIT 发布的图像到图模型，返回原子位置、键、Molfile 和置信度。建议在隔离桌面环境测印刷单分子和键级误差。官方示例权重 1.13 GB，需 PyTorch，移动端不打包。当前环境未成功安装 Python 包，未跑模型。 [实现](https://github.com/thomas0809/MolScribe) · [权重](https://huggingface.co/yujieq/MolScribe/blob/main/swin_base_char_aux_1m.pth) |
| DECIMER | MIT 源代码，印刷模型约 300 MB，有独立手写模型和出版物版面分割组件。适合作为手绘和整页分割候选，实际接入前需核对选择的权重许可、运行环境和延时。当前未跑模型。 [识别](https://github.com/Kohulan/DECIMER-Image_Transformer) · [分割](https://github.com/Kohulan/DECIMER-Image-Segmentation) · [手绘数据](https://zenodo.org/records/6631818) |
| MolVec 0.9.8 | 以 Java 在本机实际运行。可输出 Molfile，有些清晰裁剪能识别；低清、重复手性标记和电荷的表现不足以在手机端自动采用。仓库与发布包的许可证声明存在差异，所以发布包未纳入项目。已提供离线对照和候选生成命令。 [项目](https://github.com/ncats/molvec) · [许可证差异](https://github.com/ncats/molvec/issues/38) |
| RxnScribe | 研究实现面向反应图中分子、试剂及关系的提取。适合作为后续反应版面试验；还需化学结构 OCR 和对齐。 [项目](https://github.com/thomas0809/RxnScribe) |

## 真实 DeepSeek 前后对照

Android 模拟器使用同一张自编四题合成卷及其低清副本，每版、每种清晰度各调用一次。旧版数据来自已保存的 1.3.9 真机链路记录，新数据经授权用已配置的现有账号提交，试题字节 SHA-256 在手机端核对。耗时从点击发送到保存回答，包含上传、清点、作答、重试和复核。连接图对比分别去除立体信息，保留键级、电荷和同位素。完整结构要求起始物和目标均匹配，待核对保留在四题分母中。 [对照数据](tools/chemistry/fixtures/worksheet-runs.json) · [评分代码](tools/chemistry/worksheet-benchmark.mjs)

| 版本和题图 | 两端连接图匹配 | 两端完整结构匹配 | 展示错误路线 | 待核对 | 耗时 |
| --- | --- | --- | --- | --- | --- |
| 1.3.9 清晰 | 3/4 | 2/4 | 第 2 题 | 第 1 题 | 20 秒 |
| 本轮清晰 | 2/4 | 2/4 | 0 | 第 1、2 题 | 28 秒 |
| 1.3.9 低清 | 2/4 | 1/4 | 第 2 题 | 第 1、4 题 | 26 秒 |
| 本轮低清 | 2/4 | 2/4 | 0 | 第 1、2 题 | 28 秒 |

两张图显式指定立体构型的都是第 1、2 题。两版正确展示这些题的路线均为 0/2。新清晰版的复核请求收到碳数和环尺寸，却未收到 R/S 字段，因此保守拦截。新低清版第 4 题一次通过，样本量不足以归因于这次代码修改。旧清晰版失去的一个连接图匹配项对应原先构型错误的路线。

本轮清晰版和低清版各 5 次 Chat Completions 调用，合计分别为 20,445 和 15,129 Token，含供应商返回的输入和输出 Token，不含附件上传计费。旧版的 Token 计数未保存。核心转化人工抽查通过 4/4 条已展示路线，答对且展示为 4/8 道提交题。两版全量答案、移动设备峰值内存和成本差额仍缺少数据。

## 独立 MolVec 小样本

26 个有参考 SMILES 的单结构区域，含清晰和低清裁剪、不同类型环系、芳香取代位置、R/S、E/Z、离子、同位素和合成手绘风格图。裁剪位置按人工参考固定，再在清晰与低清图上按比例取区域。样本用于能力对照，真实手写卷和拍摄导致的透视与反光仍需补样。 [题图和清单](tools/chemistry/fixtures/structures.json)

完整结构 10/26，连接图 10/26，显式立体样本完整识别 1/10。7/26 未得到可解析的结构，另有 9/26 可解析但错误。低清裁剪 0/8 完整匹配。Windows 上一次单 JVM 批处理的逐样本中位数 85 ms，P95 573 ms，采样 JVM 堆峰值约 191 MiB，包含 JVM 启动的总耗时 7.38 秒。投入生产前需要扩大与分层抽样。 [实际输出和逐样本耗时](tools/chemistry/fixtures/molvec-0.9.8-observations.json)

## 工程验证

基线 49 项 Flutter 测试和 11 项绘图测试通过。本轮最终代码通过 Dart 格式检查、Flutter 静态分析、54 项 Flutter 测试和 12 项绘图测试。用普通入口 `lib/main.dart` 成功构建 Android 调试 APK。

真实复测走 Android 模拟器上的选图、发送及答案保存流程。复测后的界面修改通过本地回归检验。模拟器恢复了备份 APK，安装包哈希与复测前一致。此工作区为 Windows，iOS 构建和真机交互待验证。

## 首轮优先项

1. 用印刷论文、真实手写、手机拍照和反应路线分别比较 MolScribe、DECIMER 的候选及错放风险。先固定公开或获授权的盲测集，量化连接、键级、立体构型和每图延时，再选择本地或用户授权的部署方式。
2. 在待核对的合成题卡直接为指定端点保存人工修正的结构和来源，用它重做对应小题。当前可以在分子识别卡修改结构并用于新问题。
3. 加入条件、机理和后处理的可重复教材题集。绘图方面先验证 LaTeX 和化学公式符号，再引入带明确原子映射的机理绘制。当前使用结构化分子 SVG、路线箭头和 Markdown 解释电子转移。
4. 完成 iOS 真机、弱网、线上计费和长对话资源测试。持久化历史目前仍使用应用私有目录中的 JSON，后续可按数据量选择索引和损坏文件恢复策略。

## 后续实现与回归

整页路线卡现在可以修正一个或两个端点。重算请求沿用原题附件和条件，输出按题号及目标序号限定。已确认结构写入历史，并在本机用含立体化学的分子标识比对。确认双端点后跳过读图清点。只确认单端点时先从原图读另一端，读图不可靠时在作答请求前停止。API 失败或被取消后可重新打开同一题卡继续。修正后的题作为同一会话的新记录，保留其他题及输入框草稿。

正常整页作答的格式恢复仍能重读缺失的原题。已收到部分路线时，重试提示仅列需要补齐的小题，即使没有检测到左右分栏。调试诊断记录清点、转写、复核和作答阶段的耗时及供应商返回的 Token 统计，日志使用状态、计数和耗时数据。旧整页复测的耗时与本轮单题重算不能直接比较。

5 道化学题的评分表已加入资料库。旧实际回复的离线评分能检出戊-2-烯合成把两个目标串接的问题。另三道已有记录的路线通过首尾结构比对，包含银氨氧化、茚酮还原和缩酮水解。条件、机理和后处理仍按人工评分项分别判断。提示词现在要求箭头给出一条完整可行的主要方案，并在列出替代试剂时写各自的后处理。 [评分标准](tools/chemistry/fixtures/chemistry-rubric.json) · [历史真实回复](tools/chemistry/fixtures/chemistry-recorded-responses.json)

从公开 DECIMER 手绘图按固定哈希排序取 12 张，保留原 PNG、参考异构 SMILES 和许可证归属。MolVec 本机运行取得完整结构 1/12、连接图 1/12、显式立体结构 0/2，5 张无法产生可解析结构，另外 6 张可解析但有误。逐图处理中位数 590 ms，P95 9,547 ms，采样 JVM 堆最大值约 245 MiB。该公开数据适合检查真实手绘输入，不能排除与已有模型训练数据重叠。 [来源和抽样方法](tools/chemistry/fixtures/hand-drawn/README.md) · [逐图结果](tools/chemistry/fixtures/hand-drawn/molvec-0.9.8-observations.json)

### 本轮真实单题重算

复用低清自编题图第 2 题，人工确认两个 R/R 端点后，在 Android 模拟器用真实 DeepSeek 接口重算。开发期间前两次分别发出 1 和 2 次请求，结果均待核对。针对输出字段和题号协议做修正后，最终复测用 1 次请求显示了路线，起始物和产物均与原题参考完整匹配。端到端 13.418 秒，接口阶段 5.259 秒，供应商返回 1,201 输入 Token 和 403 输出 Token。未对完整实验操作做验证。模拟器已恢复原 APK 并核对哈希。 [真实重算记录](tools/chemistry/fixtures/worksheet-repair-run.json)

### 专业模型本机对照

在 Windows CPU 上对固定样本执行真实推理，按化学图比较结构和立体构型。逐图时间和内存采样反映本次机器负载，受同期构建和其他进程影响。DECIMER 与 MolScribe 的内存列为进程 RSS 的最大采样值，MolVec 的 JVM 堆统计单独记录。

| 引擎与样本 | 完整结构 | 连接图 | 显式立体结构 | 失败 | 逐图中位数 | 最大采样 RSS |
| --- | --- | --- | --- | --- | --- | --- |
| MolScribe 1.1.1 · 自编裁剪 | 22/26 | 23/26 | 9/10 | 0 | 7.87 秒 | 约 665 MiB |
| DECIMER 2.8.1 印刷模型 · 自编裁剪 | 21/26 | 23/26 | 8/10 | 0 | 8.61 秒 | 约 2.30 GiB |
| MolScribe 1.1.1 · 公开手绘 | 2/12 | 2/12 | 0/2 | 1 | 8.19 秒 | 约 665 MiB |
| DECIMER 2.8.1 印刷模型 · 公开手绘 | 11/12 | 11/12 | 2/2 | 1 | 7.80 秒 | 约 2.31 GiB |
| DECIMER 2.8.1 手绘模型 · 公开手绘 | 11/12 | 11/12 | 2/2 | 0 | 9.84 秒 | 约 1.93 GiB |

自编低清裁剪的完整匹配为 MolScribe 6/8、DECIMER 印刷模型 7/8。两种印刷模型在 26 个样本中达成 19 个完整结构一致，19 个均与参考匹配。其余 7 个如果采取一致才放行的规则，需要人工核对。同样规则用于公开手绘时只覆盖 2/12。两套样本规模较小，本轮没有用 DeepSeek 完整重跑同一批裁剪图。专业引擎保留为离线评估路径，生产接入仍需训练集之外的手写样本、真实手机拍照、整页布局、延时和部署验证。 [MolScribe 自编结果](tools/chemistry/fixtures/molscribe-1.1.1-observations.json) · [DECIMER 自编结果](tools/chemistry/fixtures/decimer-2.8.1-observations.json) · [公开手绘结果目录](tools/chemistry/fixtures/hand-drawn)

DECIMER 的两个版本在这 12 张公开手绘图中匹配了相同的 11 张。在剩下的样本上，印刷模型返回无法解析的候选，手绘模型返回可以解析但连接错误的候选。这组结果支持继续评估 DECIMER，仍不足以证明要为手绘单独部署模型。 [印刷模型逐图输出](tools/chemistry/fixtures/hand-drawn/decimer-printed-2.8.1-observations.json) · [手绘模型逐图输出](tools/chemistry/fixtures/hand-drawn/decimer-hand-drawn-2.8.1-observations.json)

### 本轮工程验证

静态分析、62 项 Flutter 测试、12 项绘图测试和普通 Android 调试构建均通过。新增回归覆盖选中目标的修正、端点镜像拦截、缺省端点复核、记录重开、保留草稿、模拟弱网超时及 4,032 × 3,024 图像处理。Android 真实接口验证使用模拟器。iOS 真机、真实弱网和结构化电子转移绘图仍待验证。

## 手机离线识别可行性试验

使用缓存的 DECIMER 2.8.1 印刷模型权重和 Windows CPU 离线试验。原 SavedModel 没有公开推理签名，模型自带已追踪的调用函数，输入是 512 × 512 × 3 浮点图像，输出是识别 token 和分数。图中包含解码循环及动态 TensorList 操作。原 Python 推理还在图外做裁剪、灰度与尺寸预处理、词表解码和结构字符串转换，移植时也需要复现。

包装输入后尝试用 LiteRT 内建算子转换，120 秒内未生成模型。直接转换原推理函数并允许 Select TensorFlow Ops 的试验，在 25.1 秒时触发本机内存保护，转换进程树的采样 RSS 合计约 3.17 GiB。该数字是 Windows 上的转换开销。两次试验均未生成可验证的移动模型，也未测得手机推理的耗时或内存。 [LiteRT 算子兼容性](https://developers.google.com/edge/litert/conversion/tensorflow/ops_select)

## Hexa 1.4.0 Android 离线识别

1.3.9 的手机端可离线绘制 SMILES，图片识别走 DeepSeek。1.4.0 的 Android 试用包增加选区到 SMILES 的本机推理。选择 MolParser-Mobile V2 是因为原权重约 20 MB，CPU 版 ONNX 可拆成图像编码器和带 KV 缓存的解码器，复用 Flutter 的裁剪和 OpenChemLib 的校验、重绘。转换后的两张 FP32 图合计 40,573,809 字节，使用 ONNX Runtime Android 1.22.0。权重版本 `11d114da4b66d1a98843f94dd4e9b208ea10645d`，许可 CC BY-NC-SA 4.0。 [模型卡](https://huggingface.co/UniParser/MolParser-Mobile-V2/tree/11d114da4b66d1a98843f94dd4e9b208ea10645d) · [ONNX Runtime 移动部署](https://onnxruntime.ai/docs/tutorials/mobile/)

对 38 张固定裁剪，缓存解码与 Transformers 4.46.3 BART 的无缓存参考对照 771 个逐 token 决策，全部相同。使用相同参考结构、裁剪范围和评估口径，Windows CPU 的 ONNX 结果如下。耗时含预处理和解码，模型会话已初始化。失败含无法解析的候选，分母含所有样本。

| 测试集 | 完整结构 | 连接图 | 立体结构 | 失败 | 可解析但错误 | P50 / P95 | 最大采样 RSS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 26 张自编裁剪 | 21/26 | 24/26 | 7/10 | 0/26 | 5 | 56 / 99 ms | 182.2 MiB |
| 12 张公开手绘 | 9/12 | 10/12 | 1/2 | 1/12 | 2 | 85 / 116 ms | 182.1 MiB |

低清子集完整匹配 6/8，两个错误均为漏读构型。其余自编错误包含把 E 烯烃识别成双键构型未指定的结构、漏读链端碳、错连桥环。手绘样本还出现了立体键误读与元素误识。公开手绘规模小，无法排除与训练数据重叠。DeepSeek 1.3.9 未在这 38 张图上形成配对基线，本轮结果用于衡量离线模式和现有专业引擎的取舍。 [自编逐图结果](tools/chemistry/fixtures/molparser-mobile-v2-windows-observations.json) · [手绘逐图结果](tools/chemistry/fixtures/hand-drawn/molparser-mobile-v2-windows-observations.json)

### Android 断网复测

在 Android 17 x86_64 模拟器上开启飞行模式，关闭 Wi-Fi 和移动数据，确认系统没有默认网络。调试基准程序调用 App 的同一个原生识别通道。38 张固定裁剪的结果与上表逐图一致。自编题首次推理 3.27 秒，26 张的 P50/P95 为 509/1,044 ms，手绘的 P50/P95 为 487/635 ms。每次推理都创建并释放模型会话。整个调试进程的峰值 RSS 为 540.4 MiB，包含 Flutter 和原生运行时。另测空白图，设备在图像处理阶段拒绝识别。 [Android 自编逐图记录](tools/chemistry/fixtures/molparser-mobile-v2-android-observations.json) · [Android 手绘逐图记录](tools/chemistry/fixtures/hand-drawn/molparser-mobile-v2-android-observations.json)

端到端试用发现 360 × 150 的同位素图在旧的放大加白边流程里从 `[13CH3]CO` 变为 `CCO`。新入口对选区保留原像素，尺寸超过限制时才缩小。修正后，在断网模拟器的独立发布模式包中，从文件选择、裁剪、原图对照及重绘一直走到确认复制。同位素乙醇和双手性中心的酒石酸均与参考结构匹配。

本机候选必须人工确认。OpenChemLib 解析失败、解码截断、扩展标注和占位原子均无法直接确认。当前入口没有反应角色或整页分割能力。离线选图独立于在线附件恢复，用户确认后可复制 SMILES 或加入草稿。通过 `flutter analyze`、65 项 Flutter 测试、OpenChemLib 资产构建和 12 项绘图测试，通过 ARM64 和 x86_64 APK 构建与签名校验。低端 Android 真机的速度、内存和相机拍照场景，以及 iOS 版本，仍需独立验证。DeepSeek 最终解题正确率沿用既有审查记录。

## Hexa 1.4.1 离线结构修正

当时的附件菜单随离线模型的可用性切换识别入口。后续版本删除了独立的在线选区转写和 OCR 请求。历史记录沿用原格式，仅提供本地核对。 [问题记录](ISSUES.md#16-已隐藏的在线识别分子入口重新出现)

起始物和目标产物修正页复用参考图、本机裁剪与重绘。题号、目标序号和端点贯穿框选与确认。选区只供本机识别，确认后只回填当前端点。用户可以重新框选、换近照或修改 SMILES，点击「仅重算本题」才发起在线解题。

无默认网络的 x86_64 Android 模拟器验收包使用自编题图验证了单一离线菜单，以及同一目标的双手性中心起始物、目标产物从框选到确认回填的流程。两个结果分别与 `clear-rr-start`、`clear-rr-target` 参考结构相符。`flutter analyze`、68 项 Flutter 测试、OpenChemLib 资产构建、12 项绘图测试、两个 Android 安装包的签名及模型校验均通过。

## Hexa 1.4.2 保存修正与中文名称

修正草稿以会话、原题消息和完整题目标签为范围。两端点和核对备注保存在现有本机会话文件中的可选字段，旧会话仍可载入。保存无网络请求。成功得到通过端点校验的路线后，清除该目标的草稿，其他目标可继续编辑。

名称入口使用本机词表。67 个名称及别名全部通过 OpenChemLib 的解析和重绘检查。位次或构型不明时，界面提示补全。词表外的自由描述保留为核对备注，待用户确认对应结构或清除备注后再重算。

通过 `flutter analyze`、69 项 Flutter 测试、OpenChemLib 资产构建和 12 项绘图测试。回归测试覆盖两个目标独立保存、历史文件读取、名称歧义、备注暂存和在线重算后清除对应草稿。ARM64 和 x86_64 安装包通过签名、包哈希及内置模型哈希校验。

在无默认网络、未配置 API Key 的独立 x86_64 Android 模拟器验收包中，第一个目标以「乙醇」重绘并确认起始物，第二个目标保存待核对备注。强制停止并重启应用后，原会话重新显示两个目标各自的草稿。

## Hexa 1.4.3 批量重算、格氏试剂绘图和图标

同一会话中有两项或更多可提交草稿时，输入框上方显示重算入口。各项按保存顺序沿用各自的原题附件、目标标签和端点校验。已完成的答案立即留在会话里，停止后未完成的草稿仍可编辑。使用模拟接口验证了两项均完成，以及首项完成后取消第二项的结果和草稿状态。

用户反馈的 `c1(CC([Mg+](Br))(C)C)ccccc1` 能被 OpenChemLib 读入，但 `validate()` 报 `atom valence exceeded`。路线绘图仅对这类单正电镁同时与碳、末端卤素形成单键的输入生成标记过的连接示意。原 SMILES 保持可查，原有结构标识和端点验证仍拒绝该输入。回归同时验证了其他错误价态仍被拒绝。在提示中补充了格氏试剂的 SMILES 表示、碳级数以及原料碳数限制的检查。路线示意只处理结构的可视化。

Android 和 iOS 图标改为蓝底白色六元环。检查了 Android 打包的自适应图标和全部 iOS 图标槽位的 PNG 尺寸及颜色模式。`flutter analyze`、71 项 Flutter 测试、OpenChemLib 资产构建、13 项绘图测试和两种 Android 签名 APK 构建通过。

断网 Android x86_64 模拟器的独立验收包使用本机 WebView 展开了反馈中的格氏试剂，绘制了连接示意并展示原 SMILES。一次点击重算按钮后，两条模拟回复分别通过本机端点校验，界面显示「已完成 2/2 项」。

## Hexa 1.4.27 常规 Android 安装包

2026 年 12 月 3 日，使用常规 Gradle 配置构建了 ARM64 和 x86_64 APK。两个包的应用 ID 和签名与上一版一致。APK 内的编码器、解码器、词表及许可说明均通过 SHA-256 对照。缺少模型时，默认构建会报告缺失文件。显式关闭模型打包时，Gradle 的预构建检查通过。Flutter 静态分析通过。 [安装包校验值](build/releases/Hexa-1.4.27-SHA256SUMS.txt) · [随包模型说明](build/releases/Hexa-1.4.27-model-notice.txt)

在 Android x86_64 模拟器打开飞行模式并确认系统没有活动默认网络。通过常规安装包的附件菜单选择离线识别，使用固定题集中带碳同位素标记的乙醇图。一次识别得到参考结构 `[13CH3]CO` 并完成本机重绘。从提交选区到检查重绘约 7.8 秒，含界面轮询。本轮只作打包后的冒烟测试，未采样内存，未在 ARM64 真机上复测。 [题图](tools/chemistry/fixtures/labeled-ethanol.png)

## Android 与 iOS 常规版离线识别对齐

iOS 接入与 Android 相同的 MolParser-Mobile V2 模型、词表和 ONNX Runtime 1.22.0。两端复用 Flutter 的文件选取、核对、编辑和确认流程。iOS 的 ONNX Runtime 取自 Microsoft 发布的 NuGet 包，提取时校验包的 SHA-256，并保留设备与模拟器框架和运行时许可。 [Microsoft ONNX Runtime 1.22.0](https://www.nuget.org/packages/Microsoft.ML.OnnxRuntime/1.22.0)

本轮在 Windows 通过静态分析、133 项 Flutter 测试、化学绘图资产构建和 19 项化学工具测试。静态核对了 Xcode 目标的源码、资源和框架引用、模型文件与 Android APK 的一致性，以及缺失资源时的构建报错。原生桥接代码已用实际运行时头文件做语法核对。iOS XCTest 使用同一张带标记的乙醇图核对识别结果，并覆盖无效图片与取消。iOS 的 Xcode 编译、XCTest 执行、签名和 iPhone 断网实测待在 macOS 上完成。
