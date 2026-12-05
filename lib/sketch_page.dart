import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'hexa_motion.dart';
import 'hexa_typography.dart';
import 'molecule_canvas.dart';
import 'molecule_renderer.dart';
import 'motion_zoom.dart';
import 'sketch_tools.dart';

enum SketchQuestionRole {
  reference('用于提问', '已确认的结构 SMILES'),
  start('用作起始物', '已确认起始物 SMILES'),
  target('用作目标产物', '已确认目标产物 SMILES');

  const SketchQuestionRole(this.label, this.promptLabel);

  final String label;
  final String promptLabel;
}

class SketchPage extends StatefulWidget {
  const SketchPage({
    super.key,
    required this.draw,
    this.initial,
    this.initialDraft,
    this.onDraftChanged,
    this.scope,
    this.source,
    this.confirmLabel,
    this.onQuestion,
    this.bottomNavigationBar,
  });

  final DrawMolecules draw;
  final String? initial;
  final String? initialDraft;
  final ValueChanged<String>? onDraftChanged;
  final String? scope;
  final Future<Uint8List>? source;
  final String? confirmLabel;
  final void Function(String, SketchQuestionRole)? onQuestion;
  final Widget? bottomNavigationBar;

  @override
  State<SketchPage> createState() => _SketchPageState();
}

class _SketchPageState extends State<SketchPage> {
  static const _asset = 'assets/chemistry/sketch.html';
  static const _engineError = '绘图画布暂不可用，请重试。';
  WebViewController? _controller;
  late String? _drawingDraft = widget.initialDraft;
  String? _message;
  SketchTool _activeTool = SketchTool.bond;
  bool _opened = false;
  bool _ready = false;
  bool _busy = false;
  bool _previewing = false;
  bool _openingFailed = false;
  bool _referenceVisible = false;

  @override
  void initState() {
    super.initState();
    if (WebViewPlatform.instance != null) unawaited(_open());
  }

  Future<void> _open() async {
    setState(() {
      _ready = false;
      _openingFailed = false;
      _message = null;
      _activeTool = SketchTool.bond;
    });
    try {
      final controller = WebViewController();
      setState(() => _controller = controller);
      final loaded = Completer<void>();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setBackgroundColor(Colors.white);
      await controller.addJavaScriptChannel(
        'HexaSketchEvents',
        onMessageReceived: (event) {
          if (!mounted ||
              !identical(_controller, controller) ||
              event.message.length > 100000) {
            return;
          }
          _drawingDraft = event.message;
          widget.onDraftChanged?.call(event.message);
        },
      );
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            return uri?.scheme == 'file' && uri!.path.endsWith('/$_asset')
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onPageFinished: (_) {
            if (!loaded.isCompleted) loaded.complete();
          },
        ),
      );
      await controller.loadFlutterAsset(_asset);
      await loaded.future.timeout(const Duration(seconds: 12));
      final result = await _call(
        controller,
        'load(${jsonEncode({'smiles': _opened ? null : widget.initial?.trim(), 'draft': _drawingDraft})})',
      );
      if (!mounted) return;
      setState(() {
        _opened = true;
        _ready = true;
        _message = result['issue'] != null ? '无法导入当前结构。可以在画布上重新绘制。' : null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _openingFailed = true;
          _message = _engineError;
        });
      }
    }
  }

  Future<Map<String, dynamic>> _call(
    WebViewController controller,
    String method,
  ) async {
    final raw = await controller
        .runJavaScriptReturningResult('hexaSketch.$method')
        .timeout(const Duration(seconds: 10));
    final value = jsonDecode(raw as String);
    return (value is String ? jsonDecode(value) : value)
        as Map<String, dynamic>;
  }

  Future<void> _operate(Future<void> Function(WebViewController) action) async {
    if (!_ready || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action(_controller!);
    } catch (_) {
      if (mounted) {
        setState(() {
          _ready = false;
          _openingFailed = true;
          _message = _engineError;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _selectTool(SketchTool tool) {
    unawaited(
      _operate((controller) async {
        await _call(controller, 'selectTool(${tool.slot})');
        if (mounted && !tool.isAction) setState(() => _activeTool = tool);
      }),
    );
  }

  Future<void> _importSmiles() async {
    var draft = '';
    final smiles = await showMotionDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('导入 SMILES'),
        content: TextField(
          autofocus: true,
          maxLength: 400,
          maxLines: 3,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.visiblePassword,
          style: const TextStyle(fontFamily: hexaSmilesFont),
          decoration: const InputDecoration(
            labelText: 'SMILES',
            helperText: '导入成功后会替换当前画布。',
          ),
          onChanged: (value) => draft = value.trim(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (draft.isNotEmpty) Navigator.pop(context, draft);
            },
            child: const Text('导入'),
          ),
        ],
      ),
    );
    if (!mounted || smiles == null) return;
    await _operate((controller) async {
      final result = await _call(
        controller,
        'load(${jsonEncode({'smiles': smiles})})',
      );
      if (mounted && result['issue'] != null) {
        setState(() => _message = _issue(result['issue']));
      }
    });
  }

  String _issue(Object? issue) => switch (issue) {
    'empty' => '请先绘制一个分子。',
    'size' => '结构超过当前支持的大小，画稿仍在画布上。',
    'invalid' => '无法读取这个结构，请检查 SMILES、键和价态。',
    'unsupported' => '结构含占位原子、查询条件或扩展标记。请补全为明确的分子。',
    _ => '常规 SMILES 无法保留这份结构的全部信息。画稿仍在画布上。',
  };

  Future<void> _preview() async {
    if (!_ready || _busy || !HexaMotion.canOpenRoute(context)) return;
    setState(() => _previewing = true);
    try {
      await _operate(_showPreview);
    } finally {
      if (mounted) setState(() => _previewing = false);
    }
  }

  Future<void> _showPreview(WebViewController controller) async {
    final result = await _call(controller, 'preview()');
    if (!mounted) return;
    final smiles = result['smiles'];
    if (smiles is! String) {
      setState(() => _message = _issue(result['issue']));
      return;
    }
    final initial = widget.confirmLabel == null ? null : widget.initial?.trim();
    final drawing = await _drawPreview(smiles);
    if (!mounted) return;
    if (drawing == null) {
      setState(() => _message = '暂时无法重绘结构，请重试预览。');
      return;
    }
    final original = switch (initial) {
      null || '' => null,
      _ when initial == smiles => drawing,
      _ => await _drawPreview(initial),
    };
    if (!mounted) return;
    final comparing = initial != null && initial.isNotEmpty;
    final role = await showMotionDialog<SketchQuestionRole>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('结构预览'),
        scrollable: true,
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.scope case final scope?
                  when widget.confirmLabel != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(scope),
                ),
              if (comparing) ...[
                const Text('编辑前'),
                if (original != null)
                  MoleculeCanvas(
                    svg: original.svg,
                    label: '编辑前的结构',
                    height: 96,
                    zoomable: false,
                  )
                else
                  SelectableText(
                    initial,
                    style: const TextStyle(fontFamily: hexaSmilesFont),
                  ),
                const SizedBox(height: 12),
                const Text('编辑后'),
              ],
              MoleculeCanvas(
                svg: drawing.svg,
                label: comparing ? '编辑后的结构' : '绘图生成的结构',
                height: 146,
                zoomable: false,
              ),
              ...drawing.stereoNotes.map(Text.new),
              const SizedBox(height: 12),
              const Text('SMILES'),
              SelectableText(
                smiles,
                style: const TextStyle(fontFamily: hexaSmilesFont),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: smiles));
              if (!dialog.mounted) return;
              HexaMotion.showNotice(
                dialog,
                const SnackBar(content: Text('已复制 SMILES')),
              );
            },
            child: const Text('复制 SMILES'),
          ),
          if (widget.confirmLabel case final label?)
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialog, SketchQuestionRole.reference),
              child: Text(label),
            )
          else if (widget.onQuestion != null) ...[
            PopupMenuButton<SketchQuestionRole>(
              tooltip: '选择作为起始物或目标产物',
              onSelected: (role) => Navigator.pop(dialog, role),
              itemBuilder: (_) => [
                for (final role in [
                  SketchQuestionRole.start,
                  SketchQuestionRole.target,
                ])
                  PopupMenuItem(value: role, child: Text(role.label)),
              ],
              child: const Padding(
                padding: EdgeInsets.all(10),
                child: Text('指定用途'),
              ),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialog, SketchQuestionRole.reference),
              child: const Text('用于提问'),
            ),
          ],
        ],
      ),
    );
    if (!mounted || role == null) return;
    if (widget.confirmLabel != null) {
      Navigator.pop(context, smiles);
    } else {
      widget.onQuestion?.call(smiles, role);
    }
  }

  Future<MoleculeDrawing?> _drawPreview(String smiles) async {
    try {
      final drawing = (await widget.draw([smiles], annotate: false)).single;
      return drawing?.issue == null && drawing?.svg.isNotEmpty == true
          ? drawing
          : null;
    } catch (_) {
      return null;
    }
  }

  Widget _referencePreview(Future<Uint8List> source) => Flexible(
    child: Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 112),
        child: Material(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: SizedBox.expand(
            child: FilledButton.tonal(
              onPressed: _busy ? null : () => _showReference(source),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.all(4),
                shape: const RoundedRectangleBorder(),
              ),
              child: FutureBuilder<Uint8List>(
                future: source,
                builder: (_, snapshot) {
                  if (snapshot.data case final bytes?) {
                    return Image.memory(
                      bytes,
                      fit: BoxFit.contain,
                      semanticLabel: '放大参考图片',
                      errorBuilder: (_, _, _) => const Text('无法显示参考图片'),
                    );
                  }
                  return Text(snapshot.hasError ? '无法读取参考图片' : '正在加载参考图片…');
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );

  void _showReference(Future<Uint8List> source) {
    if (!HexaMotion.canOpenRoute(context)) return;
    Navigator.of(context).push<void>(
      MotionPageRoute<void>(
        reduced: HexaMotion.reduced(context),
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('参考图片')),
          body: SafeArea(
            child: FutureBuilder<Uint8List>(
              future: source,
              builder: (_, snapshot) {
                if (snapshot.data case final bytes?) {
                  return SizedBox.expand(
                    child: MotionZoom(
                      maxScale: 6,
                      child: Image.memory(
                        bytes,
                        semanticLabel: '分子原图',
                        errorBuilder: (_, _, _) =>
                            const Center(child: Text('无法显示参考图片')),
                      ),
                    ),
                  );
                }
                return Center(
                  child: Text(snapshot.hasError ? '无法读取参考图片' : '正在加载参考图片…'),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _drawingArea(
    BuildContext context, {
    required bool disabled,
    required bool compact,
  }) {
    final colors = Theme.of(context).colorScheme;
    final selectTool = disabled ? null : _selectTool;
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SketchShortcuts(active: _activeTool, onSelect: selectTool),
            const Divider(height: 1),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SketchToolRail(active: _activeTool, onSelect: selectTool),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (_controller case final controller?)
                          IgnorePointer(
                            ignoring: disabled,
                            child: WebViewWidget(
                              key: ObjectKey(controller),
                              controller: controller,
                            ),
                          ),
                        if (!_ready)
                          ColoredBox(
                            color: colors.surfaceContainerLowest,
                            child: Center(
                              child: Semantics(
                                liveRegion: true,
                                child: _controller == null && !_openingFailed
                                    ? const Text('此设备暂不支持结构编辑。')
                                    : _message == null
                                    ? const Text('正在打开画布…')
                                    : Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(_message!),
                                          TextButton(
                                            onPressed: _open,
                                            child: const Text('重新打开画布'),
                                          ),
                                        ],
                                      ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_ready && !compact) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _activeTool.hint ?? '当前工具 · ${_activeTool.label}',
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final disabled = !_ready || _busy;
    final compact = MediaQuery.sizeOf(context).height < 460;
    return Scaffold(
      appBar: AppBar(
        title: const Text('绘图'),
        actions: [
          if (widget.source != null)
            IconButton(
              tooltip: _referenceVisible ? '收起参考图片' : '对照参考图片',
              isSelected: _referenceVisible,
              onPressed: _busy
                  ? null
                  : () {
                      if (compact) {
                        _showReference(widget.source!);
                      } else {
                        setState(() => _referenceVisible = !_referenceVisible);
                      }
                    },
              icon: const Icon(Icons.image_outlined),
              selectedIcon: const Icon(Icons.image),
            ),
          IconButton(
            tooltip: '导入 SMILES',
            onPressed: disabled ? null : _importSmiles,
            icon: const Icon(Icons.file_download_outlined),
          ),
        ],
      ),
      bottomNavigationBar: widget.bottomNavigationBar,
      body: SafeArea(
        bottom: widget.bottomNavigationBar == null,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.scope case final scope?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Tooltip(
                        message: scope,
                        excludeFromSemantics: true,
                        child: Text(
                          scope,
                          style: theme.textTheme.labelLarge,
                          maxLines: compact ? 1 : 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  if (!compact && _referenceVisible && widget.source != null)
                    _referencePreview(widget.source!),
                  Expanded(
                    flex: 3,
                    child: _drawingArea(
                      context,
                      disabled: disabled,
                      compact: compact,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_message case final message? when _ready)
                    Semantics(
                      liveRegion: true,
                      child: Text(message, maxLines: compact ? 2 : null),
                    ),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton.tonalIcon(
                      onPressed: disabled ? null : _preview,
                      icon: const Icon(Icons.science_outlined),
                      label: Text(_previewing ? '正在校验…' : '预览结构'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
