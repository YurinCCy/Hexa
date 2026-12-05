# Hexa 有机化学对照实验

## 历史真实 API 证据

下列总数从第 43–44 节脱敏记录重新核对。22 道原题的题号、原判分和可归因错误由 [原题索引](../tools/chemistry/fixtures/historical-22.json) 固定。16 道重发题按待核对状态筛选，其 1/16（6.25%）仅描述该子集。记录的耗时跨越不同执行入口，有些请求并行。 [历史记录](../ISSUES.md#L645)

| 实验来源 | 模型 | 实际题数 | 完全正确 | Chat 请求 | 输入 / 生成 / 总 Token | 耗时 |
| --- | --- | ---: | ---: | ---: | --- | --- |
| 第 43 节原图完整链路，4 张图 | `deepseek-flash` | 22 | 整批严格分数缺失 | 17 | 58,189 / 18,062 / 76,251 | 75.88 秒，平均每页 18.97 秒 |
| 第 44 节整题合并基线，含沿用的 6 道未重发题 | `deepseek-flash` | 22 | **3/22（13.6%）** | 重发阶段 21 | 11,908 / 12,013 / 23,921（仅重发） | 重发记录累计 67.50 秒 |
| 人工文字直调子集，含格式重试 | `deepseek-flash` | 13 道重发子题及 1 道补发文字对照 | 纳入第 44 节逐题合并判定 | 17 | 详见逐请求报告 | 分页记录耗时，缺少统一测量口径 |

- 第 44 节有 18 道作答错误或不完整，1 道缺少完整作答。完全作答率的独立标注缺失。已收到实质作答的 21 道题中有 3 道完全正确（14.3%）。
- 人工文字直调记录有 14/17 请求拿到可解析答复，包含同一题的多次尝试。1 次因 `length` 截断，2 次 `stop` 后解析失败。图 3 第 19 题可确认「结构连接正确，立体结论错误」，图 2 第 22 题可确认「文字与 SMILES 不一致」。历史记录无法可靠计算完整的题面、机理、弯箭头、选择性和一致性分母。
- 第 43 节三条已展示路线中两条经人工确认有错误步骤。第 45 节的保存响应回放中，三条不同的错误路线未展示，两个正确对照仍展示，另有一个隔离用例单独验证叔醇氧化。完整化学错误候选数及真实误拒绝分母缺失，无法计算整体误放行率或误拒绝率。
- 历史缺少推理 Token、可见输出 Token、准确账单和逐次连接结束证据。将全部输入按 Flash 峰时缓存未命中价估算，第 43 节约 $0.039，第 44 节重发约 $0.018，均按当前价格折算且只含模型 Token。 [DeepSeek 计费](https://api-docs.deepseek.com/quick_start/pricing/)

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

A 的八次解题回复均被 App 解析，B 两份原始答复均为合法 JSON。这次主要损失出现在化学内容和交付覆盖。图 2 第 17 题的 A 图形与 5-(氨甲基)哌啶-2-酮等价，卡片名称同时写成 4 位和 6 位，整题一致性计失败。第 20 题只展示了一个空位的候选，整题计不完整。A 的五个图 4 回答有实质作答，逐题均发现错误。第 44 节的 3/22 包含 16 道人工核对重发，本次 A 是从原图直接走生产流程。两种工作流的分数分别报告。B 每页只有一次新采样，A/B 差异含模型采样波动。同一份 A 首轮原答与最终交付的差异可从已有配对记录检查，涉及重试的条目需要保留该变量。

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

现有 5 道路线题、原分子图基准和历史评分文件继续可用。新增 16 道独立自编题覆盖目标题型，公开教材依据逐题列出，无法排除模型训练见过相似教材题。`grade-answers.mjs` 可重算历史指标和独立评分；缺少原题输入时，历史索引仍保存 22 道小问。 [既有评测](../README.md#复现实测和离线对照) · [独立题和参考](../tools/chemistry/fixtures/independent-answers.json)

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

## 本轮验证

| 检查 | 结果 |
| --- | --- |
| Flutter 静态分析 | `flutter analyze --no-pub` 通过。 |
| Flutter 回归 | 212 项通过。对照入口编译通过，默认跳过两个付费测试。 |
| 化学资产构建 | `npm run build --prefix tools/chemistry` 通过。 |
| 化学工具测试 | 37 项通过，含 5 项独立评测和确定性规则测试。 |
| 历史离线重算 | 22 道试题、3 道正确、21 次请求和 23,921 Token 与原记录一致。 |
| 既有路线离线回放 | 原有 5 道文字题记录中 3 道完整图端点匹配，1 道路线不完整，1 道未运行。人工化学项仍未审。 |
| Android 与 iOS 发布验收 | 本轮未执行正式构建或真机实测。 |
