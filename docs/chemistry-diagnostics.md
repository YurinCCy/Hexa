# Hexa 有机化学正确率专项诊断

2026 年 12 月 5 日，基线为 Hexa 1.5.2+51。第 44 节的历史结果是 **3/22 完全正确（13.6%）**。代码审计定位到重试降级、流式中断后结构可能被保留、普通绘图缺少名称与分子图核对三处应用问题。授权复测后，原图 A 组返回 22 个题号，严格得分 **0/22**，包括 16 道待核对题；历史 3/22 来自包含人工重发的流程，两组分别记录。详见 [原始实测记录](../ISSUES.md#44-人工核对待核对项并逐题重发2026-12-05) 和 [实验结果](chemistry-benchmark.md)。

## 实际请求与数据流

| 环节 | 当前入口和行为 | 可验证的边界 |
| --- | --- | --- |
| 用户输入及附件 | 聊天页 `_send` 上传原文件，`prepareAttachmentViews` 对应上传字节生成有界补图。附件分析、文字作答以及绑定原题的单题重算各走对应客户端入口。 [发送入口](../lib/chat_page.dart#L1427) · [补充视图](../lib/attachment_vision.dart#L16) · [重算](../lib/deepseek.dart#L1224) | 测试覆盖上传字节一致性、超大图补图上限、历史附件过期及作用域。保留的近期文本和上轮助手回答可能影响追问，尚无该 22 题由上下文污染导致错误的证据。 |
| 视觉与题面 | `DeepSeekClient.answer` 用原始文件、相关补图和本次问题构建上下文。`_scanQuestions` 清点题号、题型、空位和约束，按需读反应证据及复核端点。回答仍可读原图。 [上下文与清点](../lib/deepseek.dart#L1646) · [清点请求](../lib/deepseek.dart#L2690) | 清点、作答和盲读复核可共享模型偏差。历史复核能证明若干题读错结构；缺少完整逐次输入，无法定位每个错键在哪次读图产生。 |
| Prompt 与请求 | `_baseTutor` 含化学分析原则和条件不足的处理，`_structureInstructions` 同时要求 Markdown、异构 SMILES、步骤、路线及后处理。附件 `_attachmentTutor` 加入清点、填空、端点、题号和电子箭头协议。 `_chatRequest` 组装实际 HTTP JSON。 [Prompt](../lib/deepseek.dart#L606) · [附件 Prompt](../lib/deepseek.dart#L698) · [请求构造](../lib/deepseek.dart#L2651) | 单次解题同时承载读图、化学求解和结构编码。题目未写当量时要求指出缺失条件，历史回答仍假设恰好一当量。Prompt 冗长或结构格式造成的独立影响待同题消融。 |
| 解析与恢复 | `_readEnvelope`、`_readStream` 区分最终 `content`、结束原因和供应商可用的用量。`_readCompletion` 处理 JSON、Markdown、围栏和截断时可恢复的段落。恢复时使用原题和有限的格式或冲突提示。 [传输及解析](../lib/deepseek.dart#L4626) · [有界重试](../lib/deepseek.dart#L1921) | 空内容、HTTP 信封不可读、JSON 语法错误、协议内字段缺失及一部分化学冲突有不同诊断。重试保留已选模型、推理档位及预算。 |
| 化学验证和后处理 | `SynthesisRoute.parse` 有兼容旧回答的结构、银盐和后处理规则，`_groundRouteExplanations` 对有限的水解图进行说明补充。题图候选走 `VisibleStereo` 和完整分子标识，路线还经 `_checkRouteSteps`、限碳和具名物料检查。 [路线解析](../lib/synthesis_route.dart#L243) · [说明补充](../lib/deepseek.dart#L2566) · [路线校验](../lib/deepseek.dart#L4290) · [立体复核](../lib/structure_review.dart#L5) | CIP 标签数量有助于找矛盾。位置互换、选择性、完整电子流和路线实际可行性仍需额外证据。没有原始响应与处理后同一段的对应记录，无法证实这 22 题的正确原答被已有后处理改坏。 |
| 展示与评分 | `MoleculeRenderer` 调用随包 OpenChemLib；路线、普通结构和未确定槽位使用既有聊天展示。新评测用同一引擎计算图标识，再由人工对照固定题意和 Key 不可见的答案。 [绘图与分子事实](../lib/molecule_renderer.dart#L117) · [评测实现](../tools/chemistry/grade-answers.mjs) | 能渲染的图也可能是另一种合法分子。图正确也可能伴随错误机理、条件或正文。 |

## DeepSeek 配置核查

| 项目 | 应用 HTTP 配置与核验结论 |
| --- | --- |
| 服务与模型 | 直接发往 `https://api.deepseek.com/chat/completions`，同域 `/files` 上传。没有聚合商、客户端自动路由或第三方回退。官方模型表把 `deepseek-flash` 指向 V4.1 Flash，官方旗舰 `deepseek-v4-pro` 当前只支持文本。历史请求只保留部分模型名与诊断，无法追溯每次后端快照。 |
| Thinking | 常规聊天没有传入内部 mode，标准路径和附件路径显式 `thinking.type=disabled`。内部 Flash/Pro 推理模式显式启用并传 `high`。官方支持 `low`、`high`、`max`，显式 `thinking.type` 决定开关。`max` 和 32,768 Token 实验预算仅在对照入口启用。 |
| Token 和超时 | 常规文本结构化 5,000，文字 Markdown 回退 2,000，内部推理文字 16,000，整页 12,000，单题重算 3,600。普通文字请求总时限 90 秒，内部高推理与附件总计 3 分钟。图片首次作答可用 75 秒，重算每次 55 秒。模型生成预算与推理共享，`completion_tokens` 可能包含推理及安全检查；只有服务商返回明细时才计算可见输出 Token。 |
| 格式和流式 | 常规文字首轮 JSON、流式。含待校验端点的文字题格式重试保留结构协议，允许用文本传输返回 JSON。图片首轮用文本承载分题 JSON，格式恢复启用 JSON 模式。JSON 模式有可能在 `stop` 时只返回空格，`length` 表示达到生成预算或上下文边界。客户端未发送 `temperature` 或 `top_p`。 |
| 观测 | 生产诊断记录请求阶段、出站配置、白名单内的服务商模型 ID、状态、耗时、结束原因、用量、校验计数及重试原因。`reasoning_content` 只记录是否出现。对照脚本按开关在本地保存脱敏最终回答和处理后结构，默认只保存元数据。 |

[DeepSeek Chat Completions](https://api-docs.deepseek.com/api/create-chat-completion/) · [Thinking](https://api-docs.deepseek.com/guides/thinking_mode/) · [JSON 输出](https://api-docs.deepseek.com/guides/json_mode/) · [模型能力与价格](https://api-docs.deepseek.com/quick_start/pricing/)

## 根因与证据

| 归因 | 已确认的证据与复现 | 改动或剩余验证 |
| --- | --- | --- |
| 模型化学推理与知识 | 图 2 第 18 题的人工抄题直接作答仍假设一当量。第 22 题第二空正文与编码差一个亚甲基。图 3 第 19 题正确的连接图配上错误的对映体结论。图 4 的腈还原把氮变成羟甲基。直接作答的脱敏结构与文字保存在第 44 节记录，酸碱、区域选择和机理要分别评分。 [原记录](../ISSUES.md#L666) · [酯的格氏加成](https://openstax.org/books/organic-chemistry/pages/21-6-chemistry-of-esters) · [腈的还原](https://openstax.org/books/organic-chemistry/pages/20-7-chemistry-of-nitriles) | 已能确认读图以外的问题。Flash 在不同难度、推理档位和纯文本条件下的错误率待 A–G 实测。 |
| 视觉转写 | 第 39 节的图 2 第 21 题把烯酮读短一个末端甲基，图 4 六元环一度候选为五元环。四图第 43 节首轮都读齐编号，16/22 待核对。 [第 39 节](../ISSUES.md#L512) · [第 43 节](../ISSUES.md#L645) | 当前没有完整图像和逐字段金标准可供重新对齐。已保存候选与读题错误属于历史观测。 |
| API 配置 | 增加 MockClient 断言实际出站请求，标准附件本来就关闭 Thinking。原格式重试显式把所选 Pro/Flash Thinking 降回标准 Flash。 [重试构造](../lib/deepseek.dart#L1959) · [回归测试](../test/deepseek_recovery_test.dart) | 保留所选模式、完整原题和 16,000 推理预算。首轮无可用回复时文字回退转为非流式，普通和结构化答复沿用各自协议。真实历史用量均值约 1,139 只用于成本盘点。 |
| 解析与传输 | 脱敏记录可复算，人工文字直调 17 次中 2 次 `stop` 后 `FormatException`，1 次 `length` 后 `FormatException`（图 2 第 21 题，该请求输出 2,400 Token）。四图完整流程的 17 次历史调用没有 `length` 记录。原流解析遇到损坏事件会跳过，缺终止原因仍可把拼出的结构当完整结果。 [历史记录](../ISSUES.md#L645) · [流式处理](../lib/deepseek.dart#L4748) | 模拟回归覆盖空白 JSON、坏流事件及缺结束原因。保留可读正文，暂停用受损流数据绘图。历史两次 `stop` 失败的原始正文缺失，无法在无效转义、空格输出和其他格式之间归因。 |
| Prompt | 代码已包含条件不足时分情况说明的要求；同一次附件作答还要求读图、生成结构、编号、路线、箭头及 JSON。清点阶段故意只转写端点、题型和限制，不能充当完整题面。 [现有指令](../lib/deepseek.dart#L606) | 历史已有 JSON 字段示例影响可解析率的实测（第 38 节）。新简洁化学 Prompt、纯文本与二段结构化先走实验入口。化学正确率的相对提升尚未验证。 [第 38 节](../ISSUES.md#L496) |
| 校验和后处理 | 第 43 节三条放行路线中，两条实际步骤错误。第 45 节工作区已有环状酸酐、普通腈还原、PCC 和额外碳源的定向规则，保存响应中三条不同错误路线均已被拦。此前一般文字绘图的独立 `molecules` 分支仍缺少具名候选的身份核对。 [历史回放](../ISSUES.md#L691) · [新名称核验](../lib/deepseek.dart#L4127) | 普通文字结构已复用精确名称表和完整图标识。出现明确冲突时保留正文并暂停冲突绘图，等价 SMILES 可通过。没有可比名称或结构解析失败时记录证据不足。正文任意自由文字、缺少的原子映射及复杂分子的对称性结论仍需单独人工核对。 |

## 变更范围与恢复

- `lib/deepseek.dart` 修复格式重试、判定损坏 SSE、补充脱敏诊断，并对普通文字的具名分子做本地身份比对。选用高推理模式后，发生格式回退时可能额外产生该档费用。普通标准模式维持原模型及预算。新身份核对增加一批本地调用。具名结构中盐形、电荷或额外立体标注有差异时会要求核对。
- `lib/molecule_renderer.dart` 复用分子事实的解码入口，基准读取与 App 相同的 OpenChemLib 数据。没有引入 RDKit 或第二套生产规则。离线评分器新增化学式、原子及同位素计数、电荷、CIP 与有映射键变化检查。完整反应须由复核人明确标记，简化的产物反应式保留未核验状态。
- `test/deepseek_recovery_test.dart` 与 `tools/chemistry/comparison.test.mjs` 合计新增 8 个用例。覆盖请求模式保持、SSE 恢复、分子一致性、A/B 消融对齐、用量字段、评分分母、映射与金标准结构。 [测试记录](chemistry-benchmark.md#本轮验证)
- 实验文件在 `tools/chemistry/`，用 `deepseek_benchmark.dart` 走 A，`compare-models.mjs` 直调，`grade-answers.mjs` 离线评分。两套题目分开。现有 `chemistry-rubric.json`、原题历史与存储格式沿用。回滚时可独立撤回本轮 Dart 修复、测试和评测入口；工作区原有修改须单独保留。无需迁移、清除数据或改写附件。

## 模型和架构取舍

Flash 继续作为当前默认配置。文字 E/F 各答对两道独立题。四图 A/B 的 21 份模型回复均以 `stop` 结束，其中 A 仍放行三条化学步骤或真实端点错误的路线。图 2 文字题的 Flash `high` 在一个 12,000 Token 的对照中完成两题，Flash 和 Pro 的 `max` 均把预算全部花在推理而截断。优先处理路线真实端点和相邻步骤、填空名称与图的一致性，并单独对照 `high` 与更高预算下的 `max` 能否稳定输出。复杂机理、多手性中心、多步合成和受限碳源题仍需扩样。上线时图像转写和路由方案须确认正确率、延迟、成本及回退行为。二段结构化需以独立参考检查化学结论是否保持、结构一致性是否提高。 [逐题实测与预算结果](chemistry-benchmark.md)
