# Hexa 开发约定

Hexa 是面向 Android 和 iOS 的中文有机化学助教。目标很明确：**让学生少操作、拿对答案、看懂理由**。

## 防跑偏规则（最重要）

- **交付优先**：优先改产品代码和修真实问题，不要把“新建离线实验脚本、写评测报告、重组文档”当成进展。
- **一次只做一件事**：每次任务聚焦一个具体问题，补最小必要的测试。不要顺手扩写新框架、新编号体系或长篇验证历史。
- **禁止擅自造轮子**：未明确要求时，禁止新增 `tools/chemistry/r0xx*` 类实验脚本，禁止改写 `docs/` 目录结构，禁止改 `docs/archive/`。
- **汇报要短**：收尾只说改了什么、跑了什么检查、还有什么没验。不要堆砌免责声明或内部代号。
- **不发未授权请求**：真实 DeepSeek API 调用、更换线上模型、迁移历史数据或改变图片去向前，先问清楚。

## 化学与结构底线

- 从图片识别出的结构先当作候选，**只有用户确认或明确提供的结构**才能进入后续问答。
- 确定的结构用异构 SMILES 或 Molfile 表达，按化学图比较（不要直接比 SMILES 字符串），用 OpenChemLib 校验和绘图。
- 关键结构缺失、有冲突或证据不足时保留“待核对”，支持重绘、修正和单独重算。
- 整页修正要绑定原题附件、题号和目标序号；重算时保留已确认的端点，不要污染另一端或历史来源。

## 工程底线

- Android 和 iOS 常规版共用 Flutter 流程和同一套离线模型/词表；离线选图只留在设备本机，不得作为聊天附件恢复。
- 主要代码集中在 `lib/chat_page.dart`、`lib/attachment_vision.dart`、`lib/deepseek.dart`、`lib/structure_review.dart`、`lib/molecule_renderer.dart`，优先复用现有组件。
- 保持简洁中文界面，兼顾深浅主题、大字体、键盘遮挡、无障碍和减弱动态效果。
- 保持历史会话向后兼容，守住 API Key 的安全存储边界；日志不记录 Key、题图、文件引用和对话内容。
- 保护原始附件，请求支持取消，失败时保留草稿。

## 提交前检查

按改动范围运行：

- `flutter analyze --no-pub`
- `flutter test --no-pub`（或先跑相关测试文件）
- 改了 `tools/chemistry/` 时运行 `npm run build --prefix tools/chemistry` 和 `npm test --prefix tools/chemistry`，并一并提交打包后的 `assets/chemistry/`。
