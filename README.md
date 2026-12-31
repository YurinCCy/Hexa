# Hexa

面向 Android 和 iOS 的中文有机化学助教 App（Flutter）。支持文字提问、拍题/选题图、指定题号作答、核对和修正结构式，以及在设备上离线识别单个分子。

- 在线问答使用你自己的 DeepSeek API Key，默认模型为 `deepseek-flash`。
- 离线识别使用内置的 MolParser-Mobile V2，图片留在设备本机。
- 化学结构校验和绘图使用 OpenChemLib。

## 文档

日常只需要看这几份：

| 文档 | 说明 |
| --- | --- |
| [docs/handoff.md](docs/handoff.md) | 当前进度、下一步要做的事、已知问题 |
| [AGENTS.md](AGENTS.md) | 给 Codex / 开发者的规则与防跑偏约定 |
| [docs/guide.md](docs/guide.md) | 用户使用说明（配置 Key、选图、修正结构） |
| [docs/development.md](docs/development.md) | 离线模型准备、Android / iOS 正式包构建步骤 |

历史实验、评测数据和旧路线图已归档到 `docs/archive/`，完整问题流水见 [ISSUES.md](ISSUES.md)。

## 常用命令

准备离线模型后（见 [docs/development.md](docs/development.md#准备-android-和-ios-的离线模型)）：

```powershell
# 运行到设备或模拟器
flutter run

# 打包 Android 64 位正式包
flutter build apk --release --split-per-abi --target-platform android-arm64

# 静态检查与测试
flutter analyze --no-pub
flutter test --no-pub
npm test --prefix tools/chemistry
```

改动 `tools/chemistry/` 下的生成器后，记得同步运行：

```powershell
npm run build --prefix tools/chemistry
```

## 注意

- 发送题图到在线问答会上传资料并可能产生 DeepSeek 账户费用。
- AI 生成的答案可能出错，关键结构和反应条件请对照原图核对。
- 不要在提交中放入 API Key、签名文件、私人题图或模型权重。
