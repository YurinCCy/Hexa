# 开发、检查与构建

[首页](../README.md) · [交接](handoff.md) · [离线检查](#检查) · [Android](#构建-android-安装包) · [iOS](#构建-ios-安装包)

## 多人协作

1. **认领任务**。先读 [开发交接](handoff.md) 和 [开发约定](../AGENTS.md)。在对应的 [GitHub Issue](https://github.com/YurinCCy/Hexa/issues) 留言说明负责人、改动范围和验收方法。小改动可直接在 PR 中说明。
2. **创建分支**。从最新的 `main` 建分支，按用途使用 `feat/`、`fix/`、`test/` 或 `docs/` 前缀，例如 `test/ux-001-baseline`。每次提交聚焦一项改动，标题说明改了什么。
3. **提交 PR**。向 `main` 发起 Pull Request，关联 Issue 或路线图编号，写明改动原因、[检查结果](#检查)和未验证项。化学规则改动附正确与错误对照，涉及绘图生成器时一并提交打包资产。
4. **评审与合并**。请另一位协作者或维护者评审，处理反馈并确认 `Offline checks` 通过后再合并。合并后更新任务状态，涉及开发计划或实验结论时同步交接页和验证记录。

默认使用离线样本。真实 API 调用和私人题图使用须事先获得授权。不要在提交、Issue 或 PR 中附上密钥、签名文件、私人原图或未脱敏的日志。

## 检查

在仓库根目录运行以下命令。Flutter 和 Node.js 版本见 [CI 配置](../.github/workflows/ci.yml)。首次安装依赖需要访问软件包源。缓存齐全后，可以为依赖安装命令加上 `--offline`。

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

修改生成器后请一并提交对应的 `assets/chemistry/` 打包文件。OpenChemLib 使用 BSD 3-Clause 许可，见 [随包许可](../assets/chemistry/OpenChemLib.LICENSE)。

应用图标使用蓝底白色六元环。修改图标时，用安装了 Pillow 的 Python 运行 `python tools/icons/generate_launcher_icons.py` 更新 Android 旧版和 iOS 的 PNG，并同步 Android 自适应图标的 `launcher_ring.xml` 与 `launcher_colors.xml`。 [Android 自适应图标](https://developer.android.com/develop/ui/compose/system/icon_design_adaptive) · [Apple 图标资源](https://developer.apple.com/documentation/xcode/configuring-your-app-icon)

Android 调试包可用 `flutter build apk --debug` 构建。iOS 构建需要 macOS、Xcode 和相应签名。移动端运行无需 Python、Java 识别进程或额外服务器。

### 准备 Android 和 iOS 的离线模型

两端常规构建从项目根目录的 `local-model-assets/ocsr/` 打包模型。模型由 UniParser Team 提供，权重及此处的 ONNX 转换产物按 CC BY-NC-SA 4.0 用于非商业用途。Hexa 将其转换为 FP32 ONNX，并拆分了图像编码和逐 token 解码。Android APK 的 `assets/ocsr/NOTICE.txt` 和 iOS App 的 `ocsr/NOTICE.txt` 均保留署名、来源、许可和修改说明。 [固定模型版本](https://huggingface.co/UniParser/MolParser-Mobile-V2/commit/11d114da4b66d1a98843f94dd4e9b208ea10645d) · [权重许可](https://creativecommons.org/licenses/by-nc-sa/4.0/)

从固定版本下载 `model.safetensors` 和 `tokenizer_config.json` 到同一个目录。用独立 Python 3.10 环境安装 PyTorch 1.13.1 CPU、Torchvision 0.14.1、timm 1.0.24、safetensors 0.6.2 和 onnx 1.20.1。转换器校验权重 SHA-256，只读取张量和 JSON 文件。

```powershell
python tools/chemistry/export_mobile_ocsr.py ./local-checkpoint ./local-model-assets/ocsr
```

### 构建 Android 安装包

正式构建从本机 `android/key.properties` 读取 `storeFile`、`storePassword`、`keyAlias` 和 `keyPassword`。`storeFile` 可填写相对于 `android/` 的路径。保管好签名密钥和密码，新版本需要使用同一签名才能覆盖安装。 [Flutter 的 Android 签名说明](https://docs.flutter.dev/deployment/android#sign-the-app)

```powershell
flutter build apk --release --split-per-abi --target-platform android-arm64
```

模型资产只在首次构建前准备，之后可直接运行 Flutter 构建命令。若模型放在其他目录，可设置 `HEXA_OFFLINE_MODEL_DIR` 指向包含 `ocsr` 子目录的绝对路径。需要无模型的开发包时，可在对应构建进程中设置 `HEXA_INCLUDE_OFFLINE_MODEL=false`。常规构建若缺少模型或许可说明，会提示补齐资产。

Android 应用 ID 为 `dev.hexa.hexa`。包名和签名一致且版本号符合 Android 的更新条件时，可覆盖安装并沿用应用数据。构建需要能取得 Maven Central 的 Android ONNX Runtime 1.22.0，装好后识别的 CPU 推理、预处理和绘图均在设备上进行。64 位 Android 手机通常用 `app-arm64-v8a-release.apk`，x86_64 模拟器将目标平台改为 `android-x64`。

### 构建 iOS 安装包

在 macOS 上准备模型后，从 Microsoft 的 NuGet 发布包提取 ONNX Runtime 1.22.0 的 iOS 真机和模拟器框架，版本与 Android 一致。脚本校验发布包的 SHA-256，并保留运行时许可。 [Microsoft ONNX Runtime 1.22.0](https://www.nuget.org/packages/Microsoft.ML.OnnxRuntime/1.22.0)

```sh
curl -fL -o onnxruntime.1.22.0.nupkg \
  https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.22.0/microsoft.ml.onnxruntime.1.22.0.nupkg
python3 tools/chemistry/stage_ios_onnxruntime.py onnxruntime.1.22.0.nupkg local-ios-runtime
flutter build ios --release --no-codesign
```

用 Xcode 打开 `ios/Runner.xcworkspace`。目标系统为 iOS 15.0 或更新版本，签名后可构建安装包。

发布前在 Xcode 的 Runner 测试方案中运行离线识别测试，并在 iPhone 上开启飞行模式，通过附件菜单和「修正结构」各核对一个分子。确认选区只在本机处理，确认的 SMILES 能正常添加到草稿或回填对应端点。

## 界面动效

- `lib/hexa_motion.dart` 集中维护时长、曲线、弹簧和减弱动态效果策略。按钮通过原有 Material 控件获得按压状态，展开和按压弹簧从当前位置与速度转向新目标。
- 路线详情使用平台页面过渡。历史底栏保留拖动返回，删除项收合后由相邻项目补位。
- 展开说明时立即显示完整正文。回看旧消息时，新回答通过「查看新回复」提示。系统启用减弱动态效果时，空间动画跳到终态，加载保留静态状态提示。
