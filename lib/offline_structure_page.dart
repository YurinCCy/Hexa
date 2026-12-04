import 'dart:async';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:material_ui/material_ui.dart';

import 'chat_attachment.dart';
import 'hexa_motion.dart';
import 'molecule_renderer.dart';
import 'offline_structure.dart';
import 'structure_crop.dart';
import 'structure_editor.dart';

Future<XFile?> _cropForOffline(
  BuildContext context,
  XFile file,
  String? scopeLabel,
) => Navigator.of(context).push(
  MotionPageRoute<XFile>(
    builder: (_) => StructureCropPage(
      file: file,
      reviewLabel: scopeLabel,
      forOfflineRecognition: true,
    ),
    reduced: HexaMotion.reduced(context),
  ),
);

Future<String?> recognizeOfflineStructure(
  BuildContext context, {
  required XFile original,
  required OfflineStructure recognizer,
  required DrawMolecules draw,
  required String confirmLabel,
  String? scopeLabel,
  Future<XFile?> Function()? pickNewReference,
}) async {
  final selection = await _cropForOffline(context, original, scopeLabel);
  if (!context.mounted || selection == null) return null;
  return Navigator.of(context).push(
    MotionPageRoute<String>(
      builder: (_) => OfflineStructurePage(
        original: original,
        selection: selection,
        recognizer: recognizer,
        draw: draw,
        confirmLabel: confirmLabel,
        scopeLabel: scopeLabel,
        pickNewReference: pickNewReference,
      ),
      reduced: HexaMotion.reduced(context),
    ),
  );
}

class OfflineStructurePage extends StatefulWidget {
  const OfflineStructurePage({
    super.key,
    required this.original,
    required this.selection,
    required this.recognizer,
    required this.draw,
    required this.confirmLabel,
    this.scopeLabel,
    this.pickNewReference,
  });

  final XFile original;
  final XFile selection;
  final OfflineStructure recognizer;
  final DrawMolecules draw;
  final String confirmLabel;
  final String? scopeLabel;
  final Future<XFile?> Function()? pickNewReference;

  @override
  State<OfflineStructurePage> createState() => _OfflineStructurePageState();
}

class _OfflineStructurePageState extends State<OfflineStructurePage> {
  static int _nextId = 0;
  late XFile _original = widget.original;
  late XFile _selection = widget.selection;
  String? _id;
  String? _candidate;
  String? _error;
  bool _manual = false;
  bool _choosing = false;
  bool _reading = false;
  bool _stopped = false;

  @override
  void initState() {
    super.initState();
    unawaited(_recognize());
  }

  Future<void> _recognize() async {
    final id = '${_nextId++}';
    setState(() {
      _id = id;
      _candidate = null;
      _error = null;
      _manual = false;
      _reading = true;
      _stopped = false;
    });
    try {
      final image = await _selection.readAsBytes();
      if (!mounted || _id != id) return;
      setState(() => _reading = false);
      final candidate = await widget.recognizer.recognize(id, image);
      if (mounted && _id == id) setState(() => _candidate = candidate);
    } on OfflineFailure catch (error) {
      if (mounted && _id == id) setState(() => _error = error.message);
    } catch (_) {
      if (mounted && _id == id) setState(() => _error = '无法读取选区，请重新框选。');
    } finally {
      if (mounted && _id == id) setState(() => _id = null);
    }
  }

  void _cancelRecognition() {
    final id = _id;
    if (id == null) return;
    setState(() {
      _id = null;
      _stopped = true;
    });
    unawaited(widget.recognizer.cancel(id));
  }

  Future<void> _recrop({bool replace = false}) async {
    if (_choosing) return;
    _choosing = true;
    try {
      final photo = replace ? await widget.pickNewReference!() : _original;
      if (!mounted || photo == null) return;
      final selection = await _cropForOffline(
        context,
        photo,
        widget.scopeLabel,
      );
      if (!mounted || selection == null) return;
      _original = photo;
      _selection = selection;
      await _recognize();
    } on AttachmentFailure catch (error) {
      _showSourceError(error.message);
    } catch (_) {
      _showSourceError('无法打开参考图片，请重试。');
    } finally {
      _choosing = false;
    }
  }

  void _showSourceError(String message) {
    if (mounted) {
      HexaMotion.showNotice(context, SnackBar(content: Text(message)));
    }
  }

  @override
  void dispose() {
    if (_id case final id?) unawaited(widget.recognizer.cancel(id));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final candidate = _candidate;
    final scope = widget.scopeLabel;
    final replace = widget.pickNewReference == null
        ? null
        : () => _recrop(replace: true);
    if (candidate != null || _manual) {
      final instructions = candidate == null
          ? '对照选区输入 SMILES，再预览结构。'
          : '请对照原图核对原子、取代位置和立体键。可绘图修正或修改 SMILES。';
      return StructureEditor(
        draw: widget.draw,
        source: _selection,
        initial: candidate,
        previewInitial: candidate != null,
        instructions: scope == null ? instructions : '$scope\n$instructions',
        title: '核对离线结构',
        confirmLabel: widget.confirmLabel,
        onRetry: _recrop,
        onReplaceSource: replace,
        allowSketch: true,
        showManualInitially: scope == null || _manual,
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('离线识别结构')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (scope != null) ...[
                    Text(scope, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                  ],
                  MotionSize(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_id != null)
                          MotionStatus(
                            _reading ? '正在读取选区' : '正在本机识别选区',
                            waiting: true,
                          )
                        else if (_stopped)
                          const MotionStatus('已停止识别。可重新框选或手动输入。')
                        else if (_error case final error?)
                          MotionStatus(error, failed: true),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_id != null)
                    TextButton(
                      onPressed: _cancelRecognition,
                      child: const Text('取消识别'),
                    )
                  else
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      children: [
                        FilledButton(
                          onPressed: _recrop,
                          child: const Text('重新框选'),
                        ),
                        if (replace != null)
                          TextButton(
                            onPressed: replace,
                            child: const Text('换近照'),
                          ),
                        TextButton(
                          onPressed: () => setState(() => _manual = true),
                          child: const Text('手动输入 SMILES'),
                        ),
                      ],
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
