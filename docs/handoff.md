# Hexa 开发交接

2026 年 12 月 5 日。生产配置继续使用标准 `deepseek-flash`，当前开发版本为 `1.5.2+51`。本次同步包含整页核验与绘图修复、DeepSeek 传输与重试修复，以及独立模型评测和真实接口结果。2026 年 12 月 6 日补充：P0 路线错误拦截与 P1 填空名称／结构校验已完成代码、回归测试和本地验证。Android 和 iOS 正式包仍待分别验收。 [版本](../pubspec.yaml) · [问题记录](../ISSUES.md) · [实验报告](chemistry-benchmark.md)

## 当前状态

| 已完成 | 仍需关注 |
| --- | --- |
| 路线步骤增加限碳物料、腈还原、直接醇氧化及内酯／酸酐冲突检查；P0 另补环酮取代位次、氢化物认领双键水合、分子内羟醛与烷基化的骨架守恒检查。填空按顺序保留空位，并记录独立读图和规则校验的失败阶段。 | P0 的三类错误在离线回归中均已转为待核对，但尚未用原图 4 复测。整页题图的端点和中间体核验仍有漏检。 |
| 格式重试保留原模型与推理配置。受损流式回复保留可读正文，结构待核对。填空与文字绘图都会核对已知名称与完整分子图；P1 另核对未展开基团、内酰胺／环酮位次与正文声明。 | 填空冲突的拦截尚未在真实原图上复测；名称与结构校验仍受已知化合物名称表的覆盖限制。 |
| 统一包的绘图、路线详情及重算交互已有对应源码与生成资产。现有本地历史与附件格式可继续使用。 | 双端正式包和真机走查需要补验。 |
| A–G 对照入口、16 道独立参考题、原 22 题索引和离线评分已入库。 | 日常复现优先使用仓库自编题、模拟响应和可公开题源。原题材料与真实 API 报告保存在本地。 |

真实复测共 29 次模型请求、4 次上传。四页原图完整链路返回全部 22 题，严格正确 **0/22**，16 道待核对或缺完整作答，6 道可确认错误。此前 **3/22** 的历史结果包含 16 道人工核对重发，分别保留两种口径。两道独立文字题中 Flash max 和 Pro max 各答对 2/2。固定 12,000 生成 Token 的额外试验中，Flash high 的两题主要结构正确，严格判分 1/2；两次 max 都因推理占满预算而未得到可见答案。每个设置只有一次观测。 [真实接口结果](chemistry-benchmark.md)

## R01 工程基线

2026 年 12 月 10 日，R01 **已在 `main` 上通过 CI**。基线为 `7ff2353`，验证提交为 `6fbea85`，开发版本为 `1.5.2+51`。此次直接推送 `main` 触发的 Ubuntu 作业通过了依赖安装、化学资产重建与一致性检查、化学工具测试、Flutter 静态分析和 Flutter 测试。CI 固定 Flutter 3.50.1（Dart 3.14.0）和 Node.js 24.21.0（npm 11.19.0）。日常开发可在推送 `main` 后查看 Actions，遇到失败时使用下方命令本地复现。 [CI 配置](../.github/workflows/ci.yml) · [main 运行记录 #2](https://github.com/YurinCCy/Hexa/actions/runs/48528635425)

Windows 本地验证使用已有缓存按锁文件安装依赖。静态分析无问题，Flutter 测试 **214/214**、化学工具测试 **38/38**。两份重建的 JS 与 HEAD 逐字节一致，另在临时目录确认一致性检查能发现改动或漏纳入版本控制的资产。R01 验证的真实 API 请求为 **0**，费用为 **0**。

## R02 P0/P1 既有回归

2026 年 12 月 10 日，基于 `main` / `806cb70`（开发版本 `1.5.2+51`），本轮 **既有离线回归通过，真实验收待定**。在 Windows 上使用 Flutter 3.50.1 与 Node.js 24.21.0 复跑原修复提交中的专项用例。P0/P1 首次离线验证于 2026 年 12 月 6 日完成，基线为 `b002d75`。 [问题记录第 48 节](../ISSUES.md#48-路线错误拦截与填空名称结构校验2026-12-06)

| 检查 | 本轮结果 |
| --- | --- |
| Flutter P0 模拟回复 | 氢化物认领双键水合、双醛羟醛骨架错误、烷基化丢失羟甲基和环酮取代位次错误均被拦截，已有正确路线对照仍可展示。 |
| Flutter P1 模拟回复 | 对应第 17、18、22 题的名称冲突、未展开基团和亚甲基缺失均被拦截，已核对空位按顺序保留。等价 SMILES、构型、形式电荷和同位素的已有对照通过。 |
| OpenChemLib 打包资产 | 路线规则和环上位次回归通过，覆盖氢化物还原、分子内羟醛、烷基化、二酯脱羧、环酮及内酰胺位次。 |

```text
flutter test --no-pub --reporter expanded --name '^P[01]:' test/deepseek_recovery_test.dart
node --test --test-name-pattern '^checks hydride oxygen balance' tools/chemistry/depict.test.js
```

Flutter **2/2**、Node **1/1** 通过。真实 API 请求 **0**，费用 **0**。

### 独立正确对照

2026 年 12 月 10 日，基于 `main` / `1997251`，补充 5 组独立结构。已有 Flutter 模拟用例覆盖填空流程，部分对照使用模拟分子标识。新增用例直接调用打包的 OpenChemLib 入口，覆盖苯甲醚的芳香与 Kekulé 写法、甘氨酸两性离子的形式电荷、乙酸的碳-13 标记位置、L-丙氨酸的不同遍历顺序及 3-己烯的 E/Z 构型。 [新增用例](../tools/chemistry/depict.test.js) · [SMILES 参考规则](https://www.daylight.com/dayhtml/doc/theory/theory.smiles.html)

5 组等价写法均能绘制并得到相同的完整分子标识。电荷、同位素位置和立体构型不同的结构分别得到不同标识。忽略立体时，对映体与双键异构体的连接图分别匹配，电荷和同位素位置仍可区分。

`npm test --prefix tools/chemistry` **43/43** 通过，含新增 **5/5**。再次用上方 Flutter 命令复跑 P0/P1，**2/2** 通过。真实 API 请求 **0**，费用 **0**。回滚时移除新增的测试及本轮交接记录即可。

## 后续待办

R02 待对原图 4 和第 17、18、22 题做真实链路复测。离线验证已覆盖既有模拟回归和上述独立结构，真实题图上的错误放行和误拒绝仍待评估。真实复测须获得授权。

| 优先级 | 要做的工作 | 验收条件 |
| --- | --- | --- |
| **P2 · 对照推理档位和可见输出预算** | 固定题面、Prompt、模型及回复格式，比较 Flash `high` 和不同预算的 `max`，覆盖基础题及复杂路线。用同批题验证定向补写结构的效果，记录可见答案、截断、推理 Token、耗时和费用。 | 分开报告整题、结构、解析、误放行和缺答。至少覆盖独立参考题和代表性的历史错误。基于结果决定是否改变生产模型；涉及计费或图片去向的调整按 `AGENTS.md` 取得确认。 |
| **P3 · 双端发布验收** | 在 Android 和 iOS 的常规构建上走查附件、离线识别、框选、结构核对、单题重算、取消、历史恢复及深浅色与无障碍。检查同一模型与词表、来源和许可随包保留。 | 两端完成构建与真机检查，再决定发布。验证使用各自本地配置的凭证和签名。 |

主要入口为 [DeepSeek 请求和校验](../lib/deepseek.dart)、[OpenChemLib 规则](../tools/chemistry/depict.js)、[移动端绘图桥](../lib/molecule_renderer.dart)、[应用对照入口](../tools/chemistry/deepseek_benchmark.dart)、[直调基准](../tools/chemistry/compare-models.mjs) 和 [评分器](../tools/chemistry/grade-answers.mjs)。 [开发约定](../AGENTS.md) · [专项诊断](chemistry-diagnostics.md)

## 本地检查

使用与 CI 相同的工具链，在仓库根目录运行。首次安装依赖需要访问软件包源。缓存齐全后，可以为依赖安装命令加上 `--offline`。

```text
flutter pub get --enforce-lockfile
npm ci --no-audit --prefix tools/chemistry
npm run build --prefix tools/chemistry
git diff --exit-code --stat HEAD -- assets/chemistry/
git ls-files --others --exclude-standard -- assets/chemistry/
npm test --prefix tools/chemistry
flutter analyze --no-pub
flutter test --no-pub
```

资产一致性检查通过时，`git diff` 返回 0，`git ls-files` 无输出。

改动绘图或校验生成器时一并提交对应的 `assets/chemistry/` 打包文件。模型权重、签名配置和 API Key 使用本地文件或系统安全存储。真实测试先估算请求与费用，再使用获准的非敏感材料。本地 `build/reports/` 会保留运行证据，因此全新克隆可使用仓库中的公开、自编和模拟样本起步。构建说明见 [README](../README.md)；付费基准的参数和计费方式见 [基准运行说明](chemistry-benchmark.md#复现与计费)。
