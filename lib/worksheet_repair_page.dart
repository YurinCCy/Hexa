import 'package:file_selector/file_selector.dart' show XFile;
import 'package:material_ui/material_ui.dart';

import 'chat_attachment.dart';
import 'compound_name_page.dart';
import 'hexa_motion.dart';
import 'molecule_renderer.dart';
import 'offline_structure.dart';
import 'offline_structure_page.dart';
import 'structure_editor.dart';
import 'synthesis_route.dart';
import 'worksheet_correction.dart';

class WorksheetRepairPage extends StatefulWidget {
  const WorksheetRepairPage({
    super.key,
    required this.initial,
    required this.draw,
    required this.pickAttachments,
    this.image,
    this.candidates,
    this.sourceName,
    this.offlineRecognizer,
    this.pickLocalPhoto = pickOfflineStructurePhoto,
    this.saveDraft,
    this.hasSavedDraft = false,
    this.recalculateBlockedReason,
    this.attachmentsExpired,
    this.renewAttachments,
  });

  final WorksheetCorrection initial;
  final DrawMolecules draw;
  final PickChatAttachments pickAttachments;
  final XFile? image;
  final WorksheetCandidates? candidates;
  final String? sourceName;
  final OfflineStructure? offlineRecognizer;
  final Future<XFile?> Function() pickLocalPhoto;
  final Future<bool> Function(WorksheetCorrection)? saveDraft;
  final bool hasSavedDraft;
  final String? recalculateBlockedReason;
  final bool Function()? attachmentsExpired;
  final Future<({XFile? image})?> Function(BuildContext)? renewAttachments;

  @override
  State<WorksheetRepairPage> createState() => _WorksheetRepairPageState();
}

class _WorksheetRepairPageState extends State<WorksheetRepairPage> {
  static const _emptyMaterial = (smiles: null, description: null);
  late final _excludedMaterials = widget.initial.excludedMaterialCandidates
      .toSet();
  List<MoleculeStructure> get _detectedMaterials =>
      widget.candidates
          ?.withoutMaterials(_excludedMaterials.toList())
          .materials ??
      const [];
  late final _materials = [
    ...widget.initial.startingMaterials,
    for (
      var index = widget.initial.startingMaterials.length;
      index < _requiredMaterials && index < WorksheetCorrection.maxMaterials;
      index++
    )
      _emptyMaterial,
  ];
  int get _requiredMaterials => _detectedMaterials.length;
  late String? _target = widget.initial.target;
  late String? _targetDescription = widget.initial.targetDescription;
  late XFile? _image = widget.image;
  bool _picking = false;
  bool _saving = false;
  bool _renewing = false;
  String? _error;

  Future<void> _renew() async {
    setState(() => _renewing = true);
    try {
      final restored = await widget.renewAttachments!(context);
      if (restored != null && mounted) {
        _image ??= restored.image;
        HexaMotion.showNotice(
          context,
          const SnackBar(content: Text('原题附件已更新，可继续重算。')),
        );
      }
    } finally {
      if (mounted) setState(() => _renewing = false);
    }
  }

  Future<void> _pickReference() async {
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final image = widget.offlineRecognizer == null
          ? await _pickManualReference()
          : await widget.pickLocalPhoto();
      if (mounted && image != null) setState(() => _image = image);
    } on AttachmentFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开参考图片。');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<XFile?> _pickManualReference() async {
    final files = await widget.pickAttachments(AttachmentSource.photos, 1);
    if (!mounted || files.isEmpty) return null;
    final item = await DraftAttachment.read(files.first);
    if (!item.isImage) throw const AttachmentFailure('请选择一张参考图片。');
    return item.file;
  }

  Future<String?> _recognizeEndpoint(
    BuildContext editor,
    OfflineStructure recognizer,
    String scope,
    String confirm,
  ) async {
    String failure;
    try {
      final original = _image ?? await widget.pickLocalPhoto();
      if (!editor.mounted || original == null) return null;
      return await recognizeOfflineStructure(
        editor,
        original: original,
        recognizer: recognizer,
        draw: widget.draw,
        scopeLabel: scope,
        confirmLabel: confirm,
        pickNewReference: widget.pickLocalPhoto,
      );
    } on AttachmentFailure catch (error) {
      failure = error.message;
    } catch (_) {
      failure = '无法打开参考图片，请重试。';
    }
    if (editor.mounted) {
      HexaMotion.showNotice(editor, SnackBar(content: Text(failure)));
    }
    return null;
  }

  String _materialLabel(int index) =>
      _materials.length == 1 ? '起始物' : '原料 ${index + 1}';

  Future<void> _edit(int? index) async {
    final label = index == null ? '目标产物' : _materialLabel(index);
    final scope = '${widget.initial.label} · $label';
    final confirm = '确认$label';
    final recognizer = widget.offlineRecognizer;
    final current = index == null ? _target : _materials[index].smiles;
    final description = index == null
        ? _targetDescription
        : _materials[index].description;
    final candidates = widget.candidates;
    final candidate = index == null
        ? candidates?.target
        : index < _requiredMaterials
        ? _detectedMaterials[index]
        : null;
    final candidateSmiles = current == null ? candidate?.smiles : null;
    final result = await Navigator.of(context).push(
      MotionPageRoute<NamedCompound>(
        builder: (editor) => StructureEditor(
          draw: widget.draw,
          initial: current ?? candidateSmiles,
          previewInitial: candidateSmiles != null,
          source: _image,
          title: '修正$label',
          instructions: scope,
          confirmLabel: confirm,
          recognizeReference: recognizer == null
              ? null
              : (editor) =>
                    _recognizeEndpoint(editor, recognizer, scope, confirm),
          recognizeLabel: _image == null ? '选图并离线识别' : '框选并离线识别',
          showManualInitially: recognizer == null || candidateSmiles != null,
          allowSketch: true,
          onConfirm: (smiles) => Navigator.pop<NamedCompound>(editor, (
            smiles: smiles,
            description: smiles == candidateSmiles ? candidate?.name : null,
          )),
          onEnterName: () async {
            final named = await Navigator.of(editor).push(
              MotionPageRoute<NamedCompound>(
                builder: (_) => CompoundNamePage(
                  scope: scope,
                  confirmLabel: confirm,
                  initial:
                      description ??
                      (candidate?.name == label ? null : candidate?.name),
                  draw: widget.draw,
                ),
                reduced: HexaMotion.reduced(editor),
              ),
            );
            if (editor.mounted && named != null) {
              Navigator.pop<NamedCompound>(editor, named);
            }
          },
        ),
        reduced: HexaMotion.reduced(context),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (index != null) {
        _materials[index] = result;
      } else {
        _target = result.smiles;
        _targetDescription = result.description;
      }
    });
  }

  WorksheetCorrection get _correction => WorksheetCorrection(
    widget.initial.label,
    materials: List.unmodifiable(_materials),
    target: _target,
    targetDescription: _targetDescription,
    excludedMaterialCandidates: List.unmodifiable(_excludedMaterials),
  );

  void _removeMaterial(int index) {
    setState(() {
      if (index < _requiredMaterials) {
        _excludedMaterials.add(
          WorksheetCandidates.materialKey(_detectedMaterials[index]),
        );
      }
      _materials.removeAt(index);
      if (_materials.length < _requiredMaterials &&
          _materials.length < WorksheetCorrection.maxMaterials) {
        _materials.add(_emptyMaterial);
      }
    });
  }

  Future<void> _saveDraft() async {
    setState(() {
      _error = null;
      _saving = true;
    });
    final saved = await widget.saveDraft!(_correction);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (!saved) _error = '无法保存到本机。当前修正仍在本页，请重试。';
    });
    if (saved && ModalRoute.of(context)?.isCurrent == true) {
      final colors = Theme.of(context).colorScheme;
      HexaMotion.showNotice(
        context,
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          elevation: 2,
          backgroundColor: colors.surfaceContainerLowest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: colors.outlineVariant),
          ),
          content: Text(
            _correction.hasDraftContent
                ? '${_correction.label} · 已保存修正'
                : '已清除修正草稿',
            style: TextStyle(color: colors.onSurface),
          ),
        ),
      );
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('修正题目结构')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                widget.initial.label,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                '已确认 ${[..._materials.map((item) => item.smiles), _target].nonNulls.length}/${_materials.length + 1} 个结构',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 12),
              if (widget.sourceName case final name? when name.isNotEmpty)
                Text('原题附件 · $name'),
              Text(
                _image == null ? '参考图尚未载入' : '当前参考图 · ${_image!.name}',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _picking || _saving ? null : _pickReference,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text(_image == null ? '选择参考图片' : '更换参考图片'),
                ),
              ),
              if (_error case final error?)
                Semantics(liveRegion: true, child: Text(error)),
              if (widget.candidates?.materialConstraint
                  case final constraint?) ...[
                const SizedBox(height: 8),
                Text(
                  '选料限制 · $constraint',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
              const SizedBox(height: 8),
              for (final (index, label, smiles, description, candidate) in [
                for (final (index, material) in _materials.indexed)
                  (
                    index,
                    _materialLabel(index),
                    material.smiles,
                    material.description,
                    index < _requiredMaterials
                        ? _detectedMaterials[index]
                        : null,
                  ),
                (
                  null,
                  '目标产物',
                  _target,
                  _targetDescription,
                  widget.candidates?.target,
                ),
              ])
                Card.filled(
                  elevation: 0,
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: Icon(
                      smiles == null
                          ? Icons.science_outlined
                          : Icons.check_circle_outline,
                      color: smiles == null
                          ? Theme.of(context).colorScheme.onSurfaceVariant
                          : Theme.of(context).colorScheme.primary,
                    ),
                    title: Text('修正$label'),
                    subtitle: smiles == null
                        ? Text(
                            description != null
                                ? '备注待核对 · $description'
                                : candidate == null
                                ? '待确认'
                                : '识别候选 · ${candidate.name}${candidate.smiles == null ? '（结构未读出）' : ''}',
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '已确认',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.tertiary,
                                ),
                              ),
                              Text(
                                description == null
                                    ? smiles
                                    : '$description\n$smiles',
                              ),
                            ],
                          ),
                    onTap: _picking || _saving ? null : () => _edit(index),
                    trailing: index != null && _materials.length > 1
                        ? IconButton(
                            tooltip: '移除$label',
                            icon: const Icon(Icons.remove_circle_outline),
                            onPressed: _picking || _saving
                                ? null
                                : () => _removeMaterial(index),
                          )
                        : smiles == null && description == null
                        ? const Icon(Icons.chevron_right)
                        : IconButton(
                            tooltip: smiles == null
                                ? '清除$label的核对备注'
                                : '清除已确认的$label',
                            icon: const Icon(Icons.clear),
                            onPressed: _picking || _saving
                                ? null
                                : () => setState(() {
                                    if (index != null) {
                                      _materials[index] = _emptyMaterial;
                                    } else {
                                      _target = null;
                                      _targetDescription = null;
                                    }
                                  }),
                          ),
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed:
                      _picking ||
                          _saving ||
                          _materials.length >= WorksheetCorrection.maxMaterials
                      ? null
                      : () => setState(() => _materials.add(_emptyMaterial)),
                  icon: const Icon(Icons.add),
                  label: const Text('添加题设原料'),
                ),
              ),
              const SizedBox(height: 8),
              const Text('可保存修正稍后继续。重算时，DeepSeek 会从原题读取未确认的结构。'),
              const SizedBox(height: 8),
              if (widget.recalculateBlockedReason case final reason?)
                Text(reason),
              if (widget.attachmentsExpired?.call() == true) ...[
                const Text('原题附件已过期。保存的修正可以继续使用。'),
                if (widget.renewAttachments != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: _picking || _saving || _renewing
                          ? null
                          : _renew,
                      icon: const Icon(Icons.upload_file_outlined),
                      label: const Text('重新上传原题'),
                    ),
                  ),
              ],
              if (_correction.hasUnresolvedDescription)
                const Text('请先确认备注对应的结构，或清除备注后从原题重新读取。'),
              if (_requiredMaterials > WorksheetCorrection.maxMaterials)
                const Text('这道题的题设原料数量超过当前可核对的上限（6 种）。')
              else if (_correction.hasIncompleteMaterials)
                const Text('题设有多种原料，请逐项确认后重算。'),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (widget.saveDraft != null)
                    FilledButton(
                      onPressed:
                          _picking ||
                              _saving ||
                              _renewing ||
                              (!_correction.hasDraftContent &&
                                  !widget.hasSavedDraft)
                          ? null
                          : _saveDraft,
                      child: Text(_saving ? '正在保存…' : '保存修正'),
                    ),
                  OutlinedButton(
                    onPressed:
                        _picking ||
                            _saving ||
                            _renewing ||
                            widget.attachmentsExpired?.call() == true ||
                            widget.recalculateBlockedReason != null ||
                            !_correction.hasConfirmedStructure ||
                            _correction.hasIncompleteMaterials ||
                            _requiredMaterials >
                                WorksheetCorrection.maxMaterials ||
                            _correction.hasUnresolvedDescription
                        ? null
                        : () => Navigator.pop(context, _correction),
                    child: const Text('仅重算本题'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
