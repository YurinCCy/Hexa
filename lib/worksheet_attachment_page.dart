import 'package:material_ui/material_ui.dart';

import 'chat_attachment.dart';
import 'deepseek.dart';
import 'hexa_motion.dart';
import 'structure_crop.dart';

class WorksheetAttachmentPage extends StatefulWidget {
  const WorksheetAttachmentPage({
    super.key,
    required this.label,
    required this.question,
    required this.attachments,
    required this.pickAttachments,
    required this.upload,
    required this.save,
  });

  final String label;
  final String question;
  final Map<int, ChatAttachment> attachments;
  final PickChatAttachments pickAttachments;
  final Future<ChatAttachment> Function(DraftAttachment, ChatCancellation)
  upload;
  final Future<void> Function(Map<int, ChatAttachment>) save;

  @override
  State<WorksheetAttachmentPage> createState() =>
      _WorksheetAttachmentPageState();
}

class _WorksheetAttachmentPageState extends State<WorksheetAttachmentPage> {
  final _selected = <int, DraftAttachment>{};
  ChatCancellation? _uploadCancellation;
  bool _picking = false;
  bool _saving = false;
  bool _confirmed = false;
  String? _progress;
  String? _status;
  bool _failed = false;

  bool get _busy => _picking || _uploadCancellation != null || _saving;
  bool get _hasLegacyAttachments =>
      widget.attachments.values.any((file) => file.sha256Digest == null);

  Future<void> _pick(int index, ChatAttachment original) async {
    if (_busy) return;
    setState(() {
      _picking = true;
      _status = null;
    });
    try {
      final files = await widget.pickAttachments(
        original.isImage ? AttachmentSource.photos : AttachmentSource.files,
        1,
      );
      if (!mounted || files.isEmpty) return;
      final selection = await DraftAttachment.read(files.first);
      if (selection.isImage != original.isImage) {
        throw const AttachmentFailure('请重新选择与原附件类型一致的文件。');
      }
      if (original.sha256Digest case final digest?
          when await selection.fingerprint() != digest) {
        throw const AttachmentFailure('所选文件与原附件不一致。请选择原文件。');
      }
      if (!mounted) return;
      if (selection.isImage && original.sha256Digest == null) {
        final reviewed = await Navigator.of(context).push(
          MotionPageRoute(
            builder: (_) => StructureCropPage(
              file: selection.file,
              confirmOriginal: true,
              reviewLabel: widget.label,
            ),
            reduced: HexaMotion.reduced(context),
          ),
        );
        if (!mounted || reviewed == null) return;
      }
      setState(() {
        _selected[index] = selection;
        _confirmed = false;
      });
    } on AttachmentFailure catch (error) {
      _showStatus(error.message, failed: true);
    } catch (_) {
      _showStatus('无法读取所选文件，请重新选择。', failed: true);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _showStatus(String message, {required bool failed}) {
    if (!mounted) return;
    setState(() {
      _status = message;
      _failed = failed;
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    final cancellation = ChatCancellation();
    final renewed = <int, ChatAttachment>{};
    setState(() {
      _uploadCancellation = cancellation;
      _status = null;
      _progress = '正在准备上传';
    });
    try {
      for (final (position, index) in widget.attachments.keys.indexed) {
        cancellation.check();
        final file = _selected[index]!;
        final originalDigest = widget.attachments[index]!.sha256Digest;
        if (originalDigest != null &&
            await cancellation.wait(file.fingerprint()) != originalDigest) {
          throw const AttachmentFailure('所选文件已发生变化，请重新选择原文件。');
        }
        if (!mounted) return;
        setState(
          () => _progress = '正在上传第 ${position + 1} 个附件，共 ${_selected.length} 个',
        );
        final cached = file.uploaded;
        final reference = cached != null && !cached.expiredAt(DateTime.now())
            ? cached
            : await cancellation.wait(widget.upload(file, cancellation));
        cancellation.check();
        if (reference.expiredAt(DateTime.now())) {
          throw const ChatFailure('DeepSeek 未返回可用的附件引用，请重试。');
        }
        if (originalDigest != null &&
            reference.sha256Digest != originalDigest) {
          throw const AttachmentFailure('上传内容与原附件不一致，请重新选择原文件。');
        }
        file.uploaded = reference;
        renewed[index] = reference;
      }
      cancellation.check();
      if (!mounted) return;
      setState(() {
        _uploadCancellation = null;
        _saving = true;
        _progress = '正在保存原题附件';
      });
      await widget.save(renewed);
      if (mounted) Navigator.pop(context, Map.of(_selected));
    } on ChatCancelled {
      _showStatus('已停止上传。所选文件和修正草稿已保留。', failed: false);
    } on ChatFailure catch (error) {
      _showStatus(error.message, failed: true);
    } on AttachmentFailure catch (error) {
      _showStatus(error.message, failed: true);
    } catch (_) {
      _showStatus('无法更新原题附件。所选文件已保留，请重试。', failed: true);
    } finally {
      cancellation.cancel();
      if (mounted) {
        setState(() {
          _uploadCancellation = null;
          _saving = false;
          _progress = null;
        });
      }
    }
  }

  @override
  void dispose() {
    _uploadCancellation?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _uploadCancellation?.cancel();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('重新上传原题')),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(widget.label, style: theme.textTheme.titleLarge),
                  const SizedBox(height: 8),
                  Text(widget.question),
                  const SizedBox(height: 12),
                  const Text('请为各附件选择对应的原文件。确认后，附件会上传到 DeepSeek。'),
                  const SizedBox(height: 12),
                  for (final entry in widget.attachments.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('原附件 ${entry.key + 1} · ${entry.value.name}'),
                          if (_selected[entry.key] case final file?)
                            Text(
                              entry.value.sha256Digest == null
                                  ? '已选择 · ${file.name}'
                                  : '与原文件一致 · ${file.name}',
                              style: theme.textTheme.bodyMedium,
                            ),
                          OutlinedButton.icon(
                            onPressed: _busy
                                ? null
                                : () => _pick(entry.key, entry.value),
                            icon: Icon(
                              entry.value.isImage
                                  ? Icons.photo_outlined
                                  : Icons.description_outlined,
                            ),
                            label: Text(
                              _selected.containsKey(entry.key)
                                  ? '重新选择附件 ${entry.key + 1}'
                                  : '选择附件 ${entry.key + 1}',
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (_hasLegacyAttachments)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _confirmed,
                      onChanged:
                          _busy || _selected.length != widget.attachments.length
                          ? null
                          : (value) =>
                                setState(() => _confirmed = value ?? false),
                      title: const Text('我已核对所选文件对应原题的完整题图、题号和目标'),
                      subtitle: const Text('这条历史记录缺少部分文件的校验信息。'),
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                  MotionSize(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_progress case final label?)
                          MotionStatus(label, waiting: true),
                        if (_status case final message?)
                          MotionStatus(message, failed: _failed),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_uploadCancellation case final cancellation?)
                    OutlinedButton(
                      onPressed: cancellation.cancel,
                      child: const Text('停止上传'),
                    )
                  else
                    FilledButton(
                      onPressed:
                          _busy ||
                              _selected.length != widget.attachments.length ||
                              (_hasLegacyAttachments && !_confirmed)
                          ? null
                          : _submit,
                      child: const Text('上传原题附件'),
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
