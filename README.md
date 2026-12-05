# Hexa

Hexa 是面向 Android 和 iOS 的中文有机化学问答 App。

开发协作者可从[当前进度与交接清单](docs/handoff.md)查看待办优先级、复现命令和发布验收条件。

## 运行

连接 Android 设备或启动模拟器，然后运行 `flutter run`。构建和调试 iOS 需要 macOS 和 Xcode。

1. 打开 App 后点选「画出阿司匹林并标出官能团」或「设计一条由苯合成苯酚的路线」，试用离线结构式和路线图。
2. 点「配置 DeepSeek」。首次打开设置时，教程会引导你从 [DeepSeek 开放平台](https://platform.deepseek.com/api_keys) 创建并复制 API Key，再回到设置选择「粘贴 Key」和「同意并保存」。之后可随时在设置里点「查看配置教程」。
3. 输入有机化学问题并发送。真实问答使用 `deepseek-flash`，发送当前问题和最近最多四轮对话。明确追问较早的题图时也会带上仍有效的原附件引用。

API Key 保存在设备的系统安全存储中。请求通过 HTTPS 直达 DeepSeek，费用由提供 Key 的账户承担。App 启动后进入新对话。完成的对话保存在本机，可从顶部「历史对话」搜索、打开或删除。切换会话时，本次运行期间的未发送文字和附件会随会话保留，可以从历史打开。普通文字回复在生成时逐步显示。生成或上传期间可点「停止请求」，应用保留草稿和附件。

在线聊天的输入框上方会提示「回答由 AI 生成，可能有错误。」分题回答不完整时会标明，重新打开历史记录时仍会显示该状态。

使用输入框旁的附件按钮可从相册或系统文件选择器添加题目资料。每条消息最多 4 个附件，每个最多 20 MB。支持 JPEG、PNG、GIF、WebP 图片以及 PDF、Word、PowerPoint、Excel、TXT、Markdown、CSV 和 JSON。草稿中的图片有本机缩略图，点开可预览、放大、旋转或重新裁剪。点击发送时，资料上传到 DeepSeek，文档会按图文版式解析，解析可能产生费用。附件中的多道题按原题号分别呈现，用户可以指定题号或范围。本机历史保存文件名和引用，新上传的附件还保存本机校验摘要。DeepSeek 端的附件会在 30 天后过期。

## 离线识别单个分子

Android 和 iOS 常规构建使用同一套 MolParser-Mobile V2 权重和词表。打开附件菜单，选「离线识别分子」，从设备选择图片并框住一个分子。应用在本机生成候选，在同一页展示原图和重绘结果。请核对原子、连接位置、形式电荷和立体键。修改 SMILES 后需重新预览。

没有 API Key 时可确认并复制 SMILES。配置 DeepSeek 后可把确认的 SMILES 加入草稿，点发送才会提交草稿。离线入口不把图片加入附件。识别过程中可取消，停止或失败后可在同一页重新框选或手动输入。请将反应式或整页题裁成单个分子再用此入口。手写、低清和含立体构型的结果尤其需要核对。

没有离线模型时，可从附件菜单选「输入 SMILES」，由本机 OpenChemLib 重绘。识别功能在本机运行。旧识别记录可打开并本地核对，只有你明确确认并发送的 SMILES 才会带入新提问。

## 修正整页题图中的一题

1. 在对应小题的路线卡打开「修正结构」，选择「修正起始物」或「修正目标产物」。
2. 在支持离线模型的设备上，点「框选并离线识别」，从当前参考图选出指定端点。缺少原图时可用「选图并离线识别」。对照原图与重绘，确认后只回填当前端点。也可重新框选、换近照、手动输入或修改 SMILES。用于离线核对的图片只留在本机。
3. 题干用文字写出物质时，可点「输入物质名称」。本机词表会绘制常见名称对应的候选结构，遇到位次或构型歧义会提示补全。词表未覆盖的描述可以保留为核对备注，确认结构或清除备注后再重算。
4. 点「保存修正」可在本机保存当前端点或备注，并返回继续核对其他目标。重新打开会话可继续编辑，各目标的修正独立保存。
5. 准备好后点「仅重算本题」。重算沿用原附件和题设条件，结果在同一对话追加为独立记录。原先的分题结果、输入框草稿和其他附件保留。若原题附件过期，在「修正结构」里点「重新上传原题」。有文件摘要时，Hexa 会核对文件内容；旧记录缺少摘要时，请预览完整题图并核对题号和目标。重传成功后回到原修正页继续重算，已确认的结构与原题记录保留。

同一会话至少有两项可提交的草稿时，待重算卡片会提供「重算已保存的 N 项」。Hexa 按保存顺序逐项请求 DeepSeek，每项继续使用自己的原题附件和已确认结构。备注待核对或附件已过期的草稿留待处理。停止请求时，已得到的答案和未完成的修正都会保留。

确认两个端点后，重算直接复用这些结构，并用含立体化学的完整分子标识核验路线首尾。如果路线未通过核验，确认状态会保留，可从失败卡片点「使用已确认结构重试」。也可在聊天框输入「重算六、2（目标 2）」等明确指令，有多个匹配目标时先选择。原题附件已过期时，重新上传原题即可继续。只确认一个端点时，系统会先读取另一端，再核验路线。

合成路线回复先显示路线图和折叠的解题说明。展开路线后可以按步查看试剂、条件及结构图，点图中的放大按钮查看细节。混合物节点会分别绘制已知成分。图中的结构来自 SMILES，由 App 用 OpenChemLib 在本机绘制。结构图反映输入的连接关系，化学路线仍需结合教材核对。

遇到把镁写作 `[Mg+]` 并同时与一个碳和末端卤素成单键的格氏试剂，路线可显示带标记的 R–Mg–X 连接示意。展开路线可查阅原 SMILES。结构确认和端点校验仍使用严格校验。

分子问答直接显示二维结构式。若输入未指定可能存在的手性中心的构型，结构图下方会显示「立体构型未指定」。当前提问明确要求标注时，App 使用本机子结构匹配高亮已支持的常见官能团。可展开「解题说明」查看文字解析。离线阿司匹林示例已按 [PubChem CID 2244](https://pubchem.ncbi.nlm.nih.gov/compound/2244) 核对。

应用界面和回答正文默认使用寒蝉端黑宋。在「设置 → 显示字体」可切换系统无衬线，选择保存在本机。两套预设都使用公式补充字体，结构图采用绘图库字形。字体许可见 [SIL OFL 1.1](assets/fonts/ChillDuanHeiSong-OFL.txt)。

## 界面动效

- `lib/hexa_motion.dart` 集中维护时长、曲线、弹簧和减弱动态效果策略。按钮通过原有 Material 控件获得按压状态，展开和按压弹簧从当前位置与速度转向新目标。
- 路线详情使用平台页面过渡。历史底栏保留拖动返回，删除项收合后由相邻项目补位。
- 展开说明时立即显示完整正文。回看旧消息时，新回答通过「查看新回复」提示。系统启用减弱动态效果时，空间动画跳到终态，加载保留静态状态提示。

## 检查

```sh
flutter pub get
flutter analyze
flutter test
```

绘图资源随 App 分发。修改 `tools/chemistry/depict.js` 后，运行 `npm ci --prefix tools/chemistry` 和 `npm run build --prefix tools/chemistry` 重新生成 App 资产。OpenChemLib 使用 BSD 3-Clause 许可，见 [随包许可](assets/chemistry/OpenChemLib.LICENSE)。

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

## 复现实测和离线对照

```sh
node tools/chemistry/worksheet-benchmark.mjs
node tools/chemistry/benchmark.mjs --molvec /path/to/molvec-0.9.8-jar-with-dependencies.jar
node tools/chemistry/benchmark.mjs --image /path/to/molvec.jar /path/to/cropped-image.png
node tools/chemistry/benchmark.mjs --predictions /path/to/predictions.json
node tools/chemistry/grade-routes.mjs tools/chemistry/fixtures/chemistry-recorded-responses.json
```

MolVec 对照需要本机 Java 11 或更新版本，使用 [Maven Central 的 0.9.8 发布包](https://central.sonatype.com/artifact/gov.nih.ncats/molvec/0.9.8)。`--image` 从单结构裁剪图生成待确认 SMILES，可复制到 Hexa 中预览。`--predictions` 接受以样本 ID 为键的 JSON，每个值包含 `smiles`，可选填 `milliseconds`、`heapBytes` 或 `rssBytes`。评估分母包含所有参考样本，未运行的样本与运行后无法解析的样本分别统计。题图、结构参考和实测结果见 [审查报告](AUDIT.md)。

可在各自隔离的 Python 3.10 环境中使用同一套裁剪和评分工具。DECIMER 2.8.1 从 `PYSTOW_HOME` 读取权重缓存，MolScribe 1.1.1 使用可信的本地权重及其声明兼容的 PyTorch。命令只在本机处理输入图。

```sh
python tools/chemistry/ocsr_benchmark.py decimer decimer-predictions.json
python tools/chemistry/ocsr_benchmark.py molscribe molscribe-predictions.json --checkpoint /path/to/swin_base_char_aux_1m.pth
python tools/chemistry/ocsr_benchmark.py decimer-hand-drawn hand-predictions.json --manifest tools/chemistry/fixtures/hand-drawn/manifest.json
python tools/chemistry/ocsr_benchmark.py molparser-mobile-v2 mobile-predictions.json --checkpoint ./local-model-assets/ocsr
node tools/chemistry/benchmark.mjs --predictions hand-predictions.json --manifest tools/chemistry/fixtures/hand-drawn/manifest.json
```

题图评测记录结构的连接与完整构型、错误放行和待核对。文字路线评测按同一套参考比较首尾与独立目标，单列未运行、失败、待核对、漏答、错误放行及 Token 缺失。条件、机理和后处理需要对照 [化学评分表](tools/chemistry/fixtures/chemistry-rubric.json) 逐项核查。可在结果 JSON 的各题写入 `review` 数组，按评分表顺序填 `pass` 或 `fail`，空项保持未核查。

### 内部推理评测

三种模式的文字题对照默认跳过。主动设置 `DEEPSEEK_API_KEY` 环境变量并执行下列命令，会向现有 DeepSeek 接口发送评分表中的 5 道文字题，每种模式各跑一轮，失败恢复可能增加请求。命令只读取仓库的题目，结果存到 `build/chemistry/`，包括每题的耗时和可用的 Token 数据。用本节的 `grade-routes.mjs` 命令读取生成的 JSON 可得到并列结果。

```sh
flutter test --no-pub --dart-define=HEXA_RUN_LIVE_BENCHMARK=true tools/chemistry/deepseek_benchmark.dart
```
