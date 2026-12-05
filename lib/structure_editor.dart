import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:material_ui/material_ui.dart';

import 'hexa_motion.dart';
import 'motion_zoom.dart';
import 'hexa_typography.dart';
import 'molecule_canvas.dart';
import 'molecule_renderer.dart';
import 'sketch_page.dart';

class StructureEditor extends StatefulWidget {
  const StructureEditor({
    super.key,
    required this.draw,
    this.initial,
    this.source,
    this.title,
    this.confirmLabel = '确认结构并带入对话',
    this.instructions,
    this.previewInitial = false,
    this.onRetry,
    this.onReplaceSource,
    this.recognizeReference,
    this.recognizeLabel = '框选并离线识别',
    this.showManualInitially = true,
    this.onEnterName,
    this.allowSketch = false,
    this.onConfirm,
  });

  final DrawMolecules draw;
  final String? initial;
  final XFile? source;
  final String? title;
  final String confirmLabel;
  final String? instructions;
  final bool previewInitial;
  final VoidCallback? onRetry;
  final VoidCallback? onReplaceSource;
  final Future<String?> Function(BuildContext)? recognizeReference;
  final String recognizeLabel;
  final bool showManualInitially;
  final VoidCallback? onEnterName;
  final bool allowSketch;
  final ValueChanged<String>? onConfirm;

  @override
  State<StructureEditor> createState() => _StructureEditorState();
}

class _StructureEditorState extends State<StructureEditor> {
  String? _sketchDraft;
  String? _sketchSource;
  static const _previewLabel = 'SMILES 预览结构';

  late final _input = TextEditingController(text: widget.initial);
  late final Future<Uint8List>? _source = widget.source?.readAsBytes();
  MoleculeDrawing? _drawing;
  String? _checked;
  String? _error;
  bool _loading = false;
  bool _recognizing = false;
  late bool _showSmiles = widget.showManualInitially;

  @override
  void initState() {
    super.initState();
    if (widget.previewInitial) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _preview();
      });
    }
  }

  Future<void> _preview({bool open = false}) async {
    final smiles = _input.text.trim();
    if (_loading || _recognizing || smiles.isEmpty) return;
    if (_drawing case final drawing? when _checked == smiles) {
      if (open) _openDrawing(drawing);
      return;
    }
    setState(() {
      _error = null;
      _loading = true;
    });
    MoleculeDrawing? drawing;
    String? error;
    if (smiles.contains('*')) {
      error = '此结构含未指定的原子。请补全后再确认。';
    } else {
      try {
        drawing = (await widget.draw([smiles], annotate: false)).single;
        if (drawing == null) error = '无法解析这个 SMILES。请检查括号、环编号和价态。';
      } catch (_) {
        error = '本机绘图暂不可用，请重试。';
      }
    }
    if (!mounted) return;
    final current = _input.text.trim() == smiles;
    setState(() {
      _loading = false;
      if (!current) return;
      _checked = smiles;
      _drawing = drawing;
      _error = error;
    });
    if (open && current && drawing != null) _openDrawing(drawing);
  }

  void _openDrawing(MoleculeDrawing drawing) {
    FocusScope.of(context).unfocus();
    MoleculeCanvas.openPreview(context, svg: drawing.svg, label: _previewLabel);
  }

  Future<void> _recognizeReference() async {
    FocusScope.of(context).unfocus();
    setState(() => _recognizing = true);
    try {
      final confirmed = await widget.recognizeReference!(context);
      if (mounted && confirmed != null) _confirm(confirmed);
    } finally {
      if (mounted) setState(() => _recognizing = false);
    }
  }

  void _confirm(String smiles) {
    if (widget.onConfirm case final confirm?) {
      confirm(smiles);
    } else {
      Navigator.pop(context, smiles);
    }
  }

  Future<void> _openSketch() async {
    if (!HexaMotion.canOpenRoute(context)) return;
    FocusScope.of(context).unfocus();
    final initial = _input.text.trim();
    if (initial != _sketchSource) _sketchDraft = null;
    _sketchSource = initial;
    final smiles = await Navigator.of(context).push<String>(
      MotionPageRoute<String>(
        reduced: HexaMotion.reduced(context),
        builder: (_) => SketchPage(
          draw: widget.draw,
          initial: initial,
          initialDraft: _sketchDraft,
          onDraftChanged: (draft) {
            if (mounted) _sketchDraft = draft;
          },
          scope: widget.instructions,
          source: _source,
          confirmLabel: widget.confirmLabel,
        ),
      ),
    );
    if (mounted && smiles != null) _confirm(smiles);
  }

  void _openSource(Uint8List bytes) {
    if (!HexaMotion.canOpenRoute(context)) return;
    Navigator.of(context).push<void>(
      MotionPageRoute<void>(
        reduced: HexaMotion.reduced(context),
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('参考图片')),
          body: SafeArea(
            child: SizedBox.expand(
              child: MotionZoom(
                maxScale: 6,
                child: RepaintBoundary(
                  child: Image.memory(bytes, semanticLabel: '分子原图'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasStructureActions =
        widget.recognizeReference != null ||
        widget.onEnterName != null ||
        widget.allowSketch;
    final source = _source;
    final drawing = _drawing;
    final showRedraw = drawing != null || widget.previewInitial;
    final original = source == null
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('参考图片', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              SizedBox(
                height: showRedraw ? 148 : 132,
                child: FutureBuilder<Uint8List>(
                  future: source,
                  builder: (context, snapshot) {
                    if (snapshot.data case final bytes?) {
                      return Material(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Image.memory(
                                bytes,
                                fit: BoxFit.contain,
                                semanticLabel: '分子原图',
                                errorBuilder: (_, _, _) => const Center(
                                  child: Text(
                                    '无法显示选区预览',
                                    style: TextStyle(color: Colors.black),
                                  ),
                                ),
                              ),
                            ),
                            Align(
                              alignment: Alignment.bottomRight,
                              child: IconButton(
                                tooltip: '放大查看参考图片',
                                color: const Color(0xff3157b7),
                                icon: const Icon(Icons.zoom_in_outlined),
                                onPressed: () => _openSource(bytes),
                              ),
                            ),
                          ],
                        ),
                      );
                    }
                    return Center(
                      child: Text(snapshot.hasError ? '无法读取选区预览' : '正在加载选区…'),
                    );
                  },
                ),
              ),
            ],
          );
    final redraw = showRedraw
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('结构重绘', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              if (drawing == null)
                Container(
                  height: original == null ? 164 : 148,
                  padding: const EdgeInsets.all(12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _loading ? '正在校验结构…' : '预览后显示结构',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                )
              else ...[
                MoleculeCanvas(
                  svg: drawing.svg,
                  label: _previewLabel,
                  height: original == null ? 164 : 148,
                ),
                for (final note in drawing.stereoNotes)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(note, style: theme.textTheme.bodyMedium),
                  ),
              ],
            ],
          )
        : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title ?? (widget.initial == null ? '输入结构' : '核对结构')),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(
              padding: const EdgeInsets.all(20),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (widget.instructions case final instructions?) ...[
                  Text(instructions, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 16),
                ],
                if (original != null && redraw != null)
                  LayoutBuilder(
                    builder: (context, constraints) =>
                        constraints.maxWidth >= 320 &&
                            MediaQuery.textScalerOf(context).scale(14) <= 20
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: original),
                              const SizedBox(width: 14),
                              Expanded(child: redraw),
                            ],
                          )
                        : Column(
                            children: [
                              original,
                              const SizedBox(height: 16),
                              redraw,
                            ],
                          ),
                  )
                else if (original != null || redraw != null)
                  (original ?? redraw!),
                if (widget.previewInitial && hasStructureActions) ...[
                  const SizedBox(height: 10),
                  Text(
                    original == null ? '请依据原题确认结构。' : '请对照原图确认结构。',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (hasStructureActions) ...[
                  if (original != null || redraw != null)
                    const SizedBox(height: 20),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      if (widget.recognizeReference != null)
                        FilledButton.tonalIcon(
                          onPressed: _recognizing ? null : _recognizeReference,
                          icon: const Icon(Icons.document_scanner_outlined),
                          label: Text(widget.recognizeLabel),
                        ),
                      if (widget.onEnterName != null)
                        OutlinedButton(
                          onPressed: _recognizing ? null : widget.onEnterName,
                          child: const Text('输入物质名称'),
                        ),
                      if (widget.allowSketch)
                        OutlinedButton.icon(
                          onPressed: _recognizing ? null : _openSketch,
                          icon: const Icon(Icons.edit_outlined),
                          label: Text(
                            _input.text.trim().isEmpty ? '绘图' : '在绘图中编辑',
                          ),
                        ),
                    ],
                  ),
                ],
                if (_showSmiles) ...[
                  if (hasStructureActions || original != null || redraw != null)
                    const SizedBox(height: 20),
                  TextField(
                    controller: _input,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontFamily: hexaSmilesFont,
                    ),
                    decoration: InputDecoration(
                      labelText: 'SMILES',
                      errorText: _error,
                    ),
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: TextInputType.visiblePassword,
                    minLines: 1,
                    maxLines: 3,
                    maxLength: 400,
                    onChanged: (_) => setState(() {
                      _drawing = null;
                      _checked = null;
                      _error = null;
                    }),
                    onSubmitted: (_) => _preview(open: true),
                  ),
                ] else if (_error case final error?)
                  Semantics(liveRegion: true, child: Text(error))
                else if (_loading)
                  Semantics(liveRegion: true, child: const Text('正在校验结构…')),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    if (_showSmiles)
                      OutlinedButton(
                        onPressed:
                            _loading ||
                                _recognizing ||
                                _input.text.trim().isEmpty
                            ? null
                            : () => _preview(open: true),
                        child: Text(_loading ? '正在校验…' : '预览结构'),
                      ),
                    if (_showSmiles || widget.recognizeReference == null)
                      FilledButton(
                        onPressed: _drawing == null || _loading || _recognizing
                            ? null
                            : () => _confirm(_checked!),
                        child: Text(widget.confirmLabel),
                      ),
                    if (!widget.showManualInitially && !_showSmiles)
                      TextButton(
                        onPressed: () => setState(() => _showSmiles = true),
                        child: Text(
                          widget.initial == null ? '手动输入 SMILES' : '修改 SMILES',
                        ),
                      ),
                    if (widget.onRetry case final retry?)
                      TextButton(onPressed: retry, child: const Text('重新框选')),
                    if (widget.onReplaceSource case final replace?)
                      TextButton(onPressed: replace, child: const Text('换近照')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
