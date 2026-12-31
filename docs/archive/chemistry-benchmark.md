# 化学评测方法与诊断

[首页](../README.md) · [单题验收](product.md#单题验收口径) · [历史实验](validation-history.md)

## 选择评测方式

- 检查选题、展示、取消与恢复，用模拟回复走查，按 UX 任务记录。
- 检查分子图与立体结构，用固定样本和人工参考，分别记录完整结构、连接图和失败。
- 检查模型推理质量和实际费用，先确认独立参考、授权范围与停止预算。历史结果仅代表当轮配置。

[离线对照](#复现实测和离线对照) · [实验分组](#ag-对照设计) · [复现与计费](#复现与计费) · [评分口径](#评分口径) · [历史结果](#历史真实-api-证据) · [专项诊断](#专项诊断)

默认使用本地样本。真实请求前须确认题目、次数和费用。下方 A–G 为早期基准分组，与 [AI-006](validation-history.md#ai-006-求解与结构编码离线对照) 的分组含义不同。

## 复现实测和离线对照

```sh
node tools/chemistry/worksheet-benchmark.mjs
node tools/chemistry/r06-paired.mjs
node tools/chemistry/r062-crops.mjs
node tools/chemistry/benchmark.mjs --molvec /path/to/molvec-0.9.8-jar-with-dependencies.jar
node tools/chemistry/benchmark.mjs --image /path/to/molvec.jar /path/to/cropped-image.png
node tools/chemistry/benchmark.mjs --predictions /path/to/predictions.json
node tools/chemistry/grade-routes.mjs tools/chemistry/fixtures/chemistry-recorded-responses.json
```

[IMG-001 配对回放](validation-history.md#img-001-历史端点配对) 只读固定清单和历史记录。按版本、题图、题号、起点或目标对齐。`paired` 只含双方可解析的端点，`netFullGain` 是仅本地正确数减仅在线正确数。`localOnPending` 单列线上待核对时的候选质量，`noOnlineRecord` 列出缺测样本。两端都匹配才计该题端点完整，未评价反应步骤。

[IMG-002 固定裁剪](../tools/chemistry/fixtures/r062/README.md) 分开汇报原回归、扩充开发及独立验收三组。对比 MolParser 与 MolScribe 两个本地模型。`degradation` 逐结构列出由对转错和由错转对的低清样本。`common` 仅在双方可解析时比较错误结构是否相同，未运行和失败另列。不同分层可能重叠，不相加。

MolVec 对照需要本机 Java 11 或更新版本，使用 [Maven Central 的 0.9.8 发布包](https://central.sonatype.com/artifact/gov.nih.ncats/molvec/0.9.8)。`--image` 从单结构裁剪图生成待确认 SMILES，可复制到 Hexa 中预览。`--predictions` 接受以样本 ID 为键的 JSON，每个值包含 `smiles`，可选填 `milliseconds`、`heapBytes` 或 `rssBytes`。评估分母包含所有参考样本，未运行的样本与运行后无法解析的样本分别统计。题图、结构参考和实测结果见 [审查报告](validation-history.md#主要发现和处理)。

可在各自隔离的 Python 3.10 环境中使用同一套裁剪和评分工具。DECIMER 2.8.1 从 `PYSTOW_HOME` 读取权重缓存，MolScribe 1.1.1 使用可信的本地权重及其声明兼容的 PyTorch。命令只在本机处理输入图。

```sh
python tools/chemistry/ocsr_benchmark.py decimer decimer-predictions.json
python tools/chemistry/ocsr_benchmark.py molscribe molscribe-predictions.json --checkpoint /path/to/swin_base_char_aux_1m.pth
python tools/chemistry/ocsr_benchmark.py decimer-hand-drawn hand-predictions.json --manifest tools/chemistry/fixtures/hand-drawn/manifest.json
python tools/chemistry/ocsr_benchmark.py molparser-mobile-v2 mobile-predictions.json --checkpoint ./local-model-assets/ocsr
node tools/chemistry/benchmark.mjs --predictions hand-predictions.json --manifest tools/chemistry/fixtures/hand-drawn/manifest.json
```

题图评测记录结构的连接与完整构型、错误放行和待核对。文字路线评测按同一套参考比较首尾与独立目标，单列未运行、失败、待核对、漏答、错误放行及 Token 缺失。条件、机理和后处理需要对照 [化学评分表](../tools/chemistry/fixtures/chemistry-rubric.json) 逐项核查。可在结果 JSON 的各题写入 `review` 数组，按评分表顺序填 `pass` 或 `fail`，空项保持未核查。

## A–G 对照设计

在专项审计阶段，A–G 尚无真实新增请求。上面的 E/F 文字试跑使用已确认的独立样本。下表列出各组的实验设计。

| 组 | 对照方式 |
| --- | --- |
| A | 现有 Flutter 上传、补图、清点、作答、复核和 OpenChemLib。结果带安全的阶段数据。 |
| B | 使用 A 首轮答案请求体原样直调，绕过 App 解析与校验。 |
| C | B 保留题面、Prompt、传输与输出格式，启用 `max` 并把生成预算设为 32,768。 |
| D | C 更换精简化学 Prompt，使用纯文本回答，保留来自 A 的题面和首轮上下文。 |
| E | D 改为经核对的完整文字题面，移除原图与 App 清点上下文。 |
| F | E 使用官方 `deepseek-v4-pro`，其他请求控制相同。 |
| G | 另一旗舰通过显式配置的 Chat Completions 兼容 HTTPS 端点，按其官方文档设置参数。只使用标准化文字。 |

消融入口 `thinking`（B→启用 high）、`effort`（high→max）、`budget`（只增大 B 的预算）、`transport`（只切换 C 是否流式）、`format`（只切换 C 的 API 输出格式）、`prompt`（较短的结构化提示，保留 C 的 API 格式）、`structure` 对 D（只增加异构 SMILES 要求）、`context` 对 E（追加经过确认的历史上下文）。图片组首轮可能已经是文本传输。此时 `format` 已与 C 相同，应改在 JSON 基线上做格式消融。比较 D/E 时同时减少机器清点信息，应记录这个差异；隔离识图可在 D 的同样上下文内只替换图片部分，逐项核对转写。通过 `split` 对 E 使用第二次编码请求，逐题复核原化学结论是否被改写。用 A 同一请求的原回答与 App 处理结果检查后处理。A 发生解题重试时，原回答与最后结果之间同时包含额外模型推理，不能作为单变量后处理证据。

## 复现与计费

现有 5 道路线题、原分子图基准和历史评分文件继续可用。新增 16 道独立自编题覆盖目标题型，公开教材依据逐题列出，无法排除模型训练见过相似教材题。`grade-answers.mjs` 可重算历史指标和独立评分；缺少原题输入时，历史索引仍保存 22 道小问。 [既有评测](#复现实测和离线对照) · [独立题和参考](../tools/chemistry/fixtures/independent-answers.json)

```powershell
node tools/chemistry/grade-answers.mjs --history-dir build/reports
node tools/chemistry/compare-models.mjs --cases tools/chemistry/fixtures/independent-answers.json --ids sn2-inversion,three-carbon-synthesis --groups E,F,G
```

第二条仅生成请求计划。选定的两题配对 E/F 预计 4 次、约 $0.39，按每次 16,000 输入 Token、32,768 生成 Token 的峰时未命中价估算。整个独立集的 E/F 是 32 次、约 $3.12；多组消融、A 的上传和额外请求、G 与重复轮次需在开跑前单独估算。`--repeats` 可增加轮次，`--ids` 可固定抽样。模型请求的成本计划用输入估计和生成上限，账单随实际输入、缓存命中和时段变化。 [DeepSeek 计费](https://api-docs.deepseek.com/quick_start/pricing/)

直调入口实际执行需显式传 `--execute`、`--max-requests`、`--max-estimated-usd` 和新建的 `--out` 路径，并由本地进程已有 `DEEPSEEK_API_KEY` 进行鉴权。只有选择 `--save-answers` 才额外保存脱敏最终回答。G 使用独立的 `HEXA_COMPARE_OTHER_URL`、`HEXA_COMPARE_OTHER_MODEL`、`HEXA_COMPARE_OTHER_KEY`、`HEXA_COMPARE_OTHER_INPUT_USD`、`HEXA_COMPARE_OTHER_OUTPUT_USD` 和 `HEXA_COMPARE_OTHER_OPTIONS`。`OPTIONS` 是供应商确认支持的 JSON 配置，需含 `max_tokens`。只发送获得评测授权的非敏感试题，记录放在本地忽略的 `build/chemistry/`。

当前 Flutter 真流程取 `HEXA_COMPARISON_CASES` 指定的 JSON 文件，`HEXA_COMPARISON_IDS` 可选。每条包含安全的唯一 `id`、`question`、可选原始 `image` 路径、可选人工核对的 `standardizedQuestion`。纯文字题可直接共用给定的 `standardizedQuestion`。整页图一条请求下多个小问，其评分条目通过 `requestId` 指向页面 ID，各自保留原小问 `id`。正式评测应校验原图 SHA-256，与同一份未改的参考答案和题号表一起保存。

```powershell
flutter test --no-pub --dart-define=HEXA_RUN_PAIRED_COMPARISON=true tools/chemistry/deepseek_benchmark.dart
```

A 入口经过显式环境开关调用真实服务，需先设置 `HEXA_COMPARISON_A_MAX_REQUESTS`，计数包含上传。设置 `HEXA_COMPARISON_GROUPS` 时在 A 完成后将同一个首轮 HTTP 请求体经标准输入交给独立进程。请求体可能包含授权测试图片和短时文件引用，仅驻留进程内。子进程默认生成 B–G 计划。运行直调另需 `HEXA_RUN_DIRECT_COMPARISON=1`、`HEXA_COMPARISON_DIRECT_MAX_REQUESTS` 和 `HEXA_COMPARISON_DIRECT_MAX_ESTIMATED_USD`。启用 `HEXA_COMPARISON_SAVE_ANSWERS=1` 后可在 `*-A.json` 查看模型原始最终文字与 App 处理后的结构数据。报告不输出凭证、完整题图、文件引用或推理正文。Flutter 基准默认关闭两个真实测试入口。

## 评分口径

人工复核在固定题意和参考依据上独立给每项判断。`--review` 接收 JSON 数组，每条按 `id`、`group`、`repetition` 对应一次答复，`checks` 内为布尔判定，`complete` 记录是否完整作答。可填原样 `encodedSmiles` 和独立从正文确定的 `describedSmiles`，后者没有足够语义证据时留空。按题目顺序匹配产物槽；对未规定顺序的指定样本按无序集合比较，并考虑计量重复。严格分数要求所有适用人工项、完整作答及可核查的结构编码与一致性均通过；原题填空必须使用其原有判分规则，评分清单需要明确声明 `requiresEncoding`。

```powershell
node tools/chemistry/grade-answers.mjs --fixtures tools/chemistry/fixtures/independent-answers.json --run build/chemistry/my-run.json --review build/chemistry/my-review.json
```

- 评分输出逐项分母，含题面转写、产物、反应类型、条件、中间体、机理、箭头起终点、区域/化学/立体选择性、R/S 与 E/Z、连接图、异构 SMILES、正文一致性、路线、题目限制、JSON 及完整作答。纯文本组在对应结构未提供且题目未要求编码时，结构编码指标留空。未运行和已运行待审分开，存在待审时严格合计率留空。
- 当校验问题的真值可独立确认时，可填 `gate` 的 `pass` 或 `hold` 以及 `gateTruth`。误放行分母为真值不合格且已判定的样本，误拒绝分母为真值合格且已判定的样本。`--raw-a` 可评阅仅有一次解题调用的原始 A 响应，复核记录使用 `A-raw` 分组；此视图不产生新请求。
- 反应只有在明确配平、产物和副产物齐全时才提交 `equation.complete=true`。两侧用 `{ "smiles": "...", "coefficient": 1 }` 数组。工具检查元素和同位素、电荷、可用映射及观察到的键变化。电子箭头应按已对齐的原子与步骤人工评阅。可附多种错误标签。OpenChemLib 负责结构规则，化学可行性由独立复核给出。
- 用量报告分别记录输入、推理、可见输出、生成总数与总 Token，均保留有计量请求数。记录请求耗时和价格估计，未提供字段保留空值。每轮分别输出完整分母、逐题结果及失败分类。

<details>
<summary>需要单独授权的五题推理评测</summary>

### 内部推理评测

三种模式的文字题对照默认跳过。主动设置 `DEEPSEEK_API_KEY` 环境变量并执行下列命令，会向现有 DeepSeek 接口发送评分表中的 5 道文字题，每种模式各跑一轮，失败恢复可能增加请求。命令只读取仓库的题目，结果存到 `build/chemistry/`，包括每题的耗时和可用的 Token 数据。用离线对照中的 `grade-routes.mjs` 命令读取生成的 JSON 可得到并列结果。

```sh
flutter test --no-pub --dart-define=HEXA_RUN_LIVE_BENCHMARK=true tools/chemistry/deepseek_benchmark.dart
```

</details>

<details>
<summary>2026 年 12 月 5 日　历史 API 结果和固定预算对照</summary>

## 历史真实 API 证据

下列总数从 LOG-043 至 LOG-044 脱敏记录重新核对。22 道原题的题号、原判分和可归因错误由 [原题索引](../tools/chemistry/fixtures/historical-22.json) 固定。16 道重发题按待核对状态筛选，其 1/16（6.25%）仅描述该子集。记录的耗时跨越不同执行入口，有些请求并行。 [历史记录](../ISSUES.md#log-043-四张原题图真实接口复测2026-12-05)

| 实验来源 | 模型 | 实际题数 | 完全正确 | Chat 请求 | 输入 / 生成 / 总 Token | 耗时 |
| --- | --- | ---: | ---: | ---: | --- | --- |
| LOG-043 原图完整链路，4 张图 | `deepseek-flash` | 22 | 整批严格分数缺失 | 17 | 58,189 / 18,062 / 76,251 | 75.88 秒，平均每页 18.97 秒 |
| LOG-044 整题合并基线，含沿用的 6 道未重发题 | `deepseek-flash` | 22 | **3/22（13.6%）** | 重发阶段 21 | 11,908 / 12,013 / 23,921（仅重发） | 重发记录累计 67.50 秒 |
| 人工文字直调子集，含格式重试 | `deepseek-flash` | 13 道重发子题及 1 道补发文字对照 | 纳入 LOG-044 逐题合并判定 | 17 | 详见逐请求报告 | 分页记录耗时，缺少统一测量口径 |

- LOG-044 有 18 道作答错误或不完整，1 道缺少完整作答。完全作答率的独立标注缺失。已收到实质作答的 21 道题中有 3 道完全正确（14.3%）。
- 人工文字直调记录有 14/17 请求拿到可解析答复，包含同一题的多次尝试。1 次因 `length` 截断，2 次 `stop` 后解析失败。图 3 第 19 题可确认「结构连接正确，立体结论错误」，图 2 第 22 题可确认「文字与 SMILES 不一致」。历史记录无法可靠计算完整的题面、机理、弯箭头、选择性和一致性分母。
- LOG-043 三条已展示路线中两条经人工确认有错误步骤。 LOG-045 的保存响应回放中，三条不同的错误路线未展示，两个正确对照仍展示，另有一个隔离用例单独验证叔醇氧化。完整化学错误候选数及真实误拒绝分母缺失，无法计算整体误放行率或误拒绝率。
- 历史缺少推理 Token、可见输出 Token、准确账单和逐次连接结束证据。将全部输入按 Flash 峰时缓存未命中价估算， LOG-043 约 $0.039， LOG-044 重发约 $0.018，均按当前价格折算且只含模型 Token。 [DeepSeek 计费](https://api-docs.deepseek.com/quick_start/pricing/)

## 真实文字试跑 E/F（2026-12-05）

经授权，由 Android x86_64 只读模拟器中临时评测入口直接调用官方 Chat Completions API。使用 Hexa 应用内已有凭证。两组使用相同的标准文字题面、精简 Prompt、`thinking=enabled`、`reasoning_effort=max`、`max_tokens=32768`、非流式纯文本。每题每模型一次，共 4 个 HTTP 200，均以 `stop` 结束。输入题是 SN2 构型反转和限制其他有机原料碳数的 1-戊醇合成。按预先固定的题目检查项评分，两种模型均答对两题。这次没有覆盖独立集其余 14 题，也不能用来计算原 22 题的改善幅度。

| 组 | 模型 | 完全正确 | 输入 / 推理 / 可见 Token | 总 Token | 单次耗时，SN2 / 合成 | 峰时未命中价折算 |
| --- | --- | ---: | --- | ---: | --- | ---: |
| E | `deepseek-flash` | 2/2 | 331 / 12,594 / 1,194 | 14,119 | 43.29 / 24.21 秒 | $0.0166 |
| F | `deepseek-v4-pro` | 2/2 | 463 / 10,327 / 718 | 11,508 | 18.62 / 93.70 秒 | $0.0443 |

用量合计 25,627 Token，按峰时缓存未命中价约 $0.061。F 组另有 128 个缓存命中输入 Token，该折算没有扣除这部分优惠。SN2 两份回答均给出 R 构型及两条电子箭头的起终点。合成两份均给出合规的两碳来源和后处理。Pro 的合成解释从原丙基端沿链给出 C4/C5，按 1-戊醇命名应从羟基端编号。碳源与完整结构明确，原评分项未指定数字位次。单题耗时方向因题而异，每题只有一次观测。纯文本题未要求异构 SMILES 或 JSON，相应指标不适用。脱敏回答及逐项判分在 `build/reports/hexa-20261205-ef-pilot.json`、`hexa-20261205-ef-pilot-review.json` 和 `hexa-20261205-ef-pilot-score.json`。 [DeepSeek 模型价格](https://api-docs.deepseek.com/quick_start/pricing/)

## 四张原图 A/B 复测（2026-12-05）

从原项目会话定位四张附件的本机文件，逐一核对 Windows 源文件和 Android 测试入口读取字节的 SHA-256。A 走现有 Flutter 上传、补图、清点、证据读取、作答、校验和重试。B 对前两页各直接提交一次 A 首轮解题阶段的同一个 HTTP JSON 请求体，在内存中沿用本次上传的文件引用；B 的结果是再次采样。两组均使用 `deepseek-flash`、显式关闭 Thinking。A 返回全部 22 个题号。四次上传和 21 次模型请求均为 HTTP 200，模型结束原因全部为 `stop`。

| 组 | 实测范围 | 完全正确 | 待核对或缺完整作答 | 明确错误 | 模型请求 | 输入 / 生成 / 总 Token | 耗时 |
| --- | --- | ---: | ---: | ---: | ---: | --- | ---: |
| A | 四页 22 题 | 0/22 | 16 | 6 | 19，另 4 次上传 | 64,910 / 18,804 / 83,714 | 累计 93.33 秒，每页均值 23.33 秒 |
| B | 前两页 11 题，另外 11 题未运行 | 0/11 | 0 | 11 | 2 | 8,863 / 5,405 / 14,268 | 累计 21.97 秒，每页均值 10.99 秒 |

A 的八次解题回复均被 App 解析，B 两份原始答复均为合法 JSON。这次主要损失出现在化学内容和交付覆盖。图 2 第 17 题的 A 图形与 5-(氨甲基)哌啶-2-酮等价，卡片名称同时写成 4 位和 6 位，整题一致性计失败。第 20 题只展示了一个空位的候选，整题计不完整。A 的五个图 4 回答有实质作答，逐题均发现错误。 LOG-044 的 3/22 包含 16 道人工核对重发，本次 A 是从原图直接走生产流程。两种工作流的分数分别报告。B 每页只有一次新采样，A/B 差异含模型采样波动。同一份 A 首轮原答与最终交付的差异可从已有配对记录检查，涉及重试的条目需要保留该变量。

- **图 2 第 18 题**。A 首轮写成单苯基醇，重试的文字写出了两个苯基连在同一碳上的二醇，所填 `SMILES` 却含 `Ph` 简写并把两个苯基分配到了不同位置。B 声称进行了双加成，却给出的结构仍多一个羧基。A 保留待核对。 [酯的格氏反应](https://openstax.org/books/organic-chemistry/pages/21-6-chemistry-of-esters)
- **图 2 第 22 题**。A 首轮、A 重试与 B 均把最终产物少写一个亚甲基。B 的第一空正确。A 保留待核对。 [乙酰乙酸酯合成](https://openstax.org/books/organic-chemistry/pages/22-7-alkylation-of-enolate-ions)
- **图 4 三条已展示的路线均经人工判为错误**。五、1 的末端图匹配，所列 LiAlH₄ 无法把环外不饱和酯变成所画的邻位二醇。五、2 的偕取代位置从原图相对羰基的 3 位移成 4 位，完整分子图比对不等价。五、3 的末端图匹配，但己二醛的羟醛步骤偷换了羰基与羟甲基位置，后续烷基化也没有依据使原有羟甲基消失。 [羟醛反应](https://openstax.org/books/organic-chemistry/pages/23-1-carbonyl-condensations-the-aldol-reaction)
- **图 4 两道问答**。都把环己酮和乙酸乙酯的供体、受体角色颠倒，无法得到题图的 2-乙酰基环己酮。部分关于酯水解或产物去质子化的描述成立。 [交叉 Claisen 缩合](https://openstax.org/books/organic-chemistry/pages/23-8-mixed-claisen-condensations)

A/B 合计 97,982 Token，按峰时缓存未命中价折算约 $0.051，只计模型 Token。推理与可见 Token 的单独字段缺失。脱敏原文、逐题评审和计数验证见 `build/reports/hexa-20261205-worksheet-ab.json`、`hexa-20261205-worksheet-ab-review.json`、`hexa-20261205-worksheet-ab-score.json`。 [DeepSeek 模型价格](https://api-docs.deepseek.com/quick_start/pricing/)

## 第 18、22 题固定预算对照（2026-12-05）

原图 A/B 结束后，按另行确认的授权，用相同的人工核对题面与化学 Prompt 发送图 2 第 18、22 题。每次请求同时包含两道题。生成预算固定为 `max_tokens=12000`，纯文本、非流式。Flash 比较关闭 Thinking、`high` 和 `max`；在 `max` 配置下又测试一次 Pro。四次均为 HTTP 200。每个设置只有一轮，Flash `off`、`high` 与 `max` 的对照结果适用于这两题和该预算。

| 配置 | 严格正确 | 最终结构判对 | 结束原因 | 输入 / 推理 / 可见 Token | 总 Token | 耗时 |
| --- | ---: | ---: | --- | --- | ---: | ---: |
| Flash，关闭 Thinking | 0/2 | 1/2 | `stop` | 231 / 缺失 / 缺失 | 1,205 | 5.05 秒 |
| Flash，`high` | 1/2 | 2/2 | `stop` | 256 / 6,498 / 744 | 7,498 | 37.47 秒 |
| Flash，`max` | 0/2 | 0/2 | `length` | 256 / 12,000 / 0 | 12,256 | 54.25 秒 |
| Pro，`max` | 0/2 | 0/2 | `length` | 322 / 12,000 / 0 | 12,322 | 114.84 秒 |

- 关闭 Thinking 时，第 18 题文字推演提到双加成，最终仍只画一个苯基。第 22 题开头少一个亚甲基，最后自行改写成正确的结构，但正文继续把苄基丙酮的别名归给少一个亚甲基的化合物，严格一致性未通过。 [NIST 分子名称](https://webbook.nist.gov/cgi/cbook.cgi?ID=C2550267)
- Flash `high` 的两个预期结构均正确。第 18 题按足量给出了正确的主要产物，同时把一当量的羟基酮写成确定产物，并提出把开环后的烷氧负离子当作游离羟基额外消耗试剂。严格评分中，该题产物项通过、条件解释项失败。第 22 题全项通过。 [酯的格氏反应](https://openstax.org/books/organic-chemistry/pages/21-6-chemistry-of-esters)
- 两次 `max` 把 12,000 个生成 Token 全用于推理，最终答案为空。其严格得分失败来自截断，化学内容未能评阅。提高推理档位时需要一起验证生成预算和可见作答率。 [DeepSeek Chat Completions](https://api-docs.deepseek.com/api/create-chat-completion/)

本组 33,281 Token，按峰时缓存未命中价约 $0.072。文字 E/F、原图 A/B 和本组共 29 次模型请求、4 次上传，合计 156,890 Token。模型 Token 峰时未命中价折算约 $0.185，账单随缓存和时段变化。报告保存在 `build/reports/hexa-20261205-worksheet-thinking.json`，同文件名前缀下另有 `-rubric`、`-review`、`-score`。 [DeepSeek 模型价格](https://api-docs.deepseek.com/quick_start/pricing/)

三组实测完成后关闭临时 Android 会话，重新以只读方式启动模拟器，确认设备原 Hexa APK 摘要与测试前一致。工作区常规 APK 摘要也与测试前一致。本轮实测覆盖两道独立 E/F 题、四页原图 A、前两页 B，以及第 18、22 题固定预算对照。全量扩样、同题上额外隔离纯文本与结构化提示及独立编码、第三方 G 组和 Android/iOS 正式发布验收仍待进行。

## 历史对照验证

| 检查 | 结果 |
| --- | --- |
| Flutter 静态分析 | `flutter analyze --no-pub` 通过。 |
| Flutter 回归 | 212 项通过。对照入口编译通过，默认跳过两个付费测试。 |
| 化学资产构建 | `npm run build --prefix tools/chemistry` 通过。 |
| 化学工具测试 | 37 项通过，含 5 项独立评测和确定性规则测试。 |
| 历史离线重算 | 22 道试题、3 道正确、21 次请求和 23,921 Token 与原记录一致。 |
| 既有路线离线回放 | 原有 5 道文字题记录中 3 道完整图端点匹配，1 道路线不完整，1 道未运行。人工化学项仍未审。 |
| Android 与 iOS 发布验收 | 本轮未执行正式构建或真机实测。 |

</details>

<details>
<summary>2026 年 12 月 5 日　数据流、配置核查、错误归因与回退</summary>

## 专项诊断

2026 年 12 月 5 日，基线为 Hexa 1.5.2+51。 LOG-044 的历史结果是 **3/22 完全正确（13.6%）**。代码审计定位到重试降级、流式中断后结构可能被保留、普通绘图缺少名称与分子图核对三处应用问题。授权复测后，原图 A 组返回 22 个题号，严格得分 **0/22**，包括 16 道待核对题；历史 3/22 来自包含人工重发的流程，两组分别记录。详见 [原始实测记录](../ISSUES.md#log-044-人工核对待核对项并逐题重发2026-12-05) 和 [实验结果](#历史真实-api-证据)。

### 实际请求与数据流

| 环节 | 当前入口和行为 | 可验证的边界 |
| --- | --- | --- |
| 用户输入及附件 | 聊天页 `_send` 上传原文件，`prepareAttachmentViews` 对应上传字节生成有界补图。附件分析、文字作答以及绑定原题的单题重算各走对应客户端入口。 [发送入口](../lib/chat_page.dart#L1427) · [补充视图](../lib/attachment_vision.dart#L16) · [重算](../lib/deepseek.dart#L1224) | 测试覆盖上传字节一致性、超大图补图上限、历史附件过期及作用域。保留的近期文本和上轮助手回答可能影响追问，尚无该 22 题由上下文污染导致错误的证据。 |
| 视觉与题面 | `DeepSeekClient.answer` 用原始文件、相关补图和本次问题构建上下文。`_scanQuestions` 清点题号、题型、空位和约束，按需读反应证据及复核端点。回答仍可读原图。 [上下文与清点](../lib/deepseek.dart#L1646) · [清点请求](../lib/deepseek.dart#L2690) | 清点、作答和盲读复核可共享模型偏差。历史复核能证明若干题读错结构；缺少完整逐次输入，无法定位每个错键在哪次读图产生。 |
| Prompt 与请求 | `_baseTutor` 含化学分析原则和条件不足的处理，`_structureInstructions` 同时要求 Markdown、异构 SMILES、步骤、路线及后处理。附件 `_attachmentTutor` 加入清点、填空、端点、题号和电子箭头协议。 `_chatRequest` 组装实际 HTTP JSON。 [Prompt](../lib/deepseek.dart#L606) · [附件 Prompt](../lib/deepseek.dart#L698) · [请求构造](../lib/deepseek.dart#L2651) | 单次解题同时承载读图、化学求解和结构编码。题目未写当量时要求指出缺失条件，历史回答仍假设恰好一当量。Prompt 冗长或结构格式造成的独立影响待同题消融。 |
| 解析与恢复 | `_readEnvelope`、`_readStream` 区分最终 `content`、结束原因和供应商可用的用量。`_readCompletion` 处理 JSON、Markdown、围栏和截断时可恢复的段落。恢复时使用原题和有限的格式或冲突提示。 [传输及解析](../lib/deepseek.dart#L4626) · [有界重试](../lib/deepseek.dart#L1921) | 空内容、HTTP 信封不可读、JSON 语法错误、协议内字段缺失及一部分化学冲突有不同诊断。重试保留已选模型、推理档位及预算。 |
| 化学验证和后处理 | `SynthesisRoute.parse` 有兼容旧回答的结构、银盐和后处理规则，`_groundRouteExplanations` 对有限的水解图进行说明补充。题图候选走 `VisibleStereo` 和完整分子标识，路线还经 `_checkRouteSteps`、限碳和具名物料检查。 [路线解析](../lib/synthesis_route.dart#L243) · [说明补充](../lib/deepseek.dart#L2566) · [路线校验](../lib/deepseek.dart#L4290) · [立体复核](../lib/structure_review.dart#L5) | CIP 标签数量有助于找矛盾。位置互换、选择性、完整电子流和路线实际可行性仍需额外证据。没有原始响应与处理后同一段的对应记录，无法证实这 22 题的正确原答被已有后处理改坏。 |
| 展示与评分 | `MoleculeRenderer` 调用随包 OpenChemLib；路线、普通结构和未确定槽位使用既有聊天展示。新评测用同一引擎计算图标识，再由人工对照固定题意和 Key 不可见的答案。 [绘图与分子事实](../lib/molecule_renderer.dart#L117) · [评测实现](../tools/chemistry/grade-answers.mjs) | 能渲染的图也可能是另一种合法分子。图正确也可能伴随错误机理、条件或正文。 |

### DeepSeek 配置核查

| 项目 | 应用 HTTP 配置与核验结论 |
| --- | --- |
| 服务与模型 | 直接发往 `https://api.deepseek.com/chat/completions`，同域 `/files` 上传。没有聚合商、客户端自动路由或第三方回退。官方模型表把 `deepseek-flash` 指向 V4.1 Flash，官方旗舰 `deepseek-v4-pro` 当前只支持文本。历史请求只保留部分模型名与诊断，无法追溯每次后端快照。 |
| Thinking | 常规聊天没有传入内部 mode，标准路径和附件路径显式 `thinking.type=disabled`。内部 Flash/Pro 推理模式显式启用并传 `high`。官方支持 `low`、`high`、`max`，显式 `thinking.type` 决定开关。`max` 和 32,768 Token 实验预算仅在对照入口启用。 |
| Token 和超时 | 常规文本结构化 5,000，文字 Markdown 回退 2,000，内部推理文字 16,000，整页 12,000，单题重算 3,600。普通文字请求总时限 90 秒，内部高推理与附件总计 3 分钟。图片首次作答可用 75 秒，重算每次 55 秒。模型生成预算与推理共享，`completion_tokens` 可能包含推理及安全检查；只有服务商返回明细时才计算可见输出 Token。 |
| 格式和流式 | 常规文字首轮 JSON、流式。含待校验端点的文字题格式重试保留结构协议，允许用文本传输返回 JSON。图片首轮用文本承载分题 JSON，格式恢复启用 JSON 模式。JSON 模式有可能在 `stop` 时只返回空格，`length` 表示达到生成预算或上下文边界。客户端未发送 `temperature` 或 `top_p`。 |
| 观测 | 生产诊断记录请求阶段、出站配置、白名单内的服务商模型 ID、状态、耗时、结束原因、用量、校验计数及重试原因。`reasoning_content` 只记录是否出现。对照脚本按开关在本地保存脱敏最终回答和处理后结构，默认只保存元数据。 |

[DeepSeek Chat Completions](https://api-docs.deepseek.com/api/create-chat-completion/) · [Thinking](https://api-docs.deepseek.com/guides/thinking_mode/) · [JSON 输出](https://api-docs.deepseek.com/guides/json_mode/) · [模型能力与价格](https://api-docs.deepseek.com/quick_start/pricing/)

### 根因与证据

| 归因 | 已确认的证据与复现 | 改动或剩余验证 |
| --- | --- | --- |
| 模型化学推理与知识 | 图 2 第 18 题的人工抄题直接作答仍假设一当量。第 22 题第二空正文与编码差一个亚甲基。图 3 第 19 题正确的连接图配上错误的对映体结论。图 4 的腈还原把氮变成羟甲基。直接作答的脱敏结构与文字保存在 LOG-044 记录，酸碱、区域选择和机理要分别评分。 [原记录](../ISSUES.md#log-044-人工核对待核对项并逐题重发2026-12-05) · [酯的格氏加成](https://openstax.org/books/organic-chemistry/pages/21-6-chemistry-of-esters) · [腈的还原](https://openstax.org/books/organic-chemistry/pages/20-7-chemistry-of-nitriles) | 已能确认读图以外的问题。Flash 在不同难度、推理档位和纯文本条件下的错误率待 A–G 实测。 |
| 视觉转写 | LOG-039 的图 2 第 21 题把烯酮读短一个末端甲基，图 4 六元环一度候选为五元环。四图 LOG-043 首轮都读齐编号，16/22 待核对。 [LOG-039](../ISSUES.md#log-039-四张有机化学题图的在线回归2026-12-04) · [LOG-043](../ISSUES.md#log-043-四张原题图真实接口复测2026-12-05) | 当前没有完整图像和逐字段金标准可供重新对齐。已保存候选与读题错误属于历史观测。 |
| API 配置 | 增加 MockClient 断言实际出站请求，标准附件本来就关闭 Thinking。原格式重试显式把所选 Pro/Flash Thinking 降回标准 Flash。 [重试构造](../lib/deepseek.dart#L1959) · [回归测试](../test/deepseek_recovery_test.dart) | 保留所选模式、完整原题和 16,000 推理预算。首轮无可用回复时文字回退转为非流式，普通和结构化答复沿用各自协议。真实历史用量均值约 1,139 只用于成本盘点。 |
| 解析与传输 | 脱敏记录可复算，人工文字直调 17 次中 2 次 `stop` 后 `FormatException`，1 次 `length` 后 `FormatException`（图 2 第 21 题，该请求输出 2,400 Token）。四图完整流程的 17 次历史调用没有 `length` 记录。原流解析遇到损坏事件会跳过，缺终止原因仍可把拼出的结构当完整结果。 [历史记录](../ISSUES.md#log-043-四张原题图真实接口复测2026-12-05) · [流式处理](../lib/deepseek.dart#L4748) | 模拟回归覆盖空白 JSON、坏流事件及缺结束原因。保留可读正文，暂停用受损流数据绘图。历史两次 `stop` 失败的原始正文缺失，无法在无效转义、空格输出和其他格式之间归因。 |
| Prompt | 代码已包含条件不足时分情况说明的要求；同一次附件作答还要求读图、生成结构、编号、路线、箭头及 JSON。清点阶段故意只转写端点、题型和限制，不能充当完整题面。 [现有指令](../lib/deepseek.dart#L606) | 历史已有 JSON 字段示例影响可解析率的实测（LOG-038）。新简洁化学 Prompt、纯文本与二段结构化先走实验入口。化学正确率的相对提升尚未验证。 [LOG-038](../ISSUES.md#log-038-追查已确认目标与生成路线终点不一致) |
| 校验和后处理 | LOG-043 三条放行路线中，两条实际步骤错误。 LOG-045 工作区已有环状酸酐、普通腈还原、PCC 和额外碳源的定向规则，保存响应中三条不同错误路线均已被拦。此前一般文字绘图的独立 `molecules` 分支仍缺少具名候选的身份核对。 [历史回放](../ISSUES.md#log-045-路线错误放行与填空诊断修复2026-12-05) · [新名称核验](../lib/deepseek.dart#L4127) | 普通文字结构已复用精确名称表和完整图标识。出现明确冲突时保留正文并暂停冲突绘图，等价 SMILES 可通过。没有可比名称或结构解析失败时记录证据不足。正文任意自由文字、缺少的原子映射及复杂分子的对称性结论仍需单独人工核对。 |

### 变更范围与恢复

- `lib/deepseek.dart` 修复格式重试、判定损坏 SSE、补充脱敏诊断，并对普通文字的具名分子做本地身份比对。选用高推理模式后，发生格式回退时可能额外产生该档费用。普通标准模式维持原模型及预算。新身份核对增加一批本地调用。具名结构中盐形、电荷或额外立体标注有差异时会要求核对。
- `lib/molecule_renderer.dart` 复用分子事实的解码入口，基准读取与 App 相同的 OpenChemLib 数据。没有引入 RDKit 或第二套生产规则。离线评分器新增化学式、原子及同位素计数、电荷、CIP 与有映射键变化检查。完整反应须由复核人明确标记，简化的产物反应式保留未核验状态。
- `test/deepseek_recovery_test.dart` 与 `tools/chemistry/comparison.test.mjs` 合计新增 8 个用例。覆盖请求模式保持、SSE 恢复、分子一致性、A/B 消融对齐、用量字段、评分分母、映射与金标准结构。 [测试记录](#历史对照验证)
- 实验文件在 `tools/chemistry/`，用 `deepseek_benchmark.dart` 走 A，`compare-models.mjs` 直调，`grade-answers.mjs` 离线评分。两套题目分开。现有 `chemistry-rubric.json`、原题历史与存储格式沿用。回滚时可独立撤回本轮 Dart 修复、测试和评测入口；工作区原有修改须单独保留。无需迁移、清除数据或改写附件。

### 模型和架构取舍

Flash 继续作为当前默认配置。文字 E/F 各答对两道独立题。四图 A/B 的 21 份模型回复均以 `stop` 结束，其中 A 仍放行三条化学步骤或真实端点错误的路线。图 2 文字题的 Flash `high` 在一个 12,000 Token 的对照中完成两题，Flash 和 Pro 的 `max` 均把预算全部花在推理而截断。优先处理路线真实端点和相邻步骤、填空名称与图的一致性，并单独对照 `high` 与更高预算下的 `max` 能否稳定输出。复杂机理、多手性中心、多步合成和受限碳源题仍需扩样。上线时图像转写和路由方案须确认正确率、延迟、成本及回退行为。二段结构化需以独立参考检查化学结论是否保持、结构一致性是否提高。 [逐题实测与预算结果](#历史真实-api-证据)

</details>
