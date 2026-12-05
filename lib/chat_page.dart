import 'dart:async' show unawaited;

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart'
    show GrowthDirection, RenderSliver, ScrollDirection;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'answer_text.dart';
import 'attachment_vision.dart';
import 'chat_attachment.dart';
import 'chat_history.dart';
import 'deepseek.dart';
import 'deepseek_setup_tutorial.dart';
import 'hexa_motion.dart';
import 'hexa_typography.dart';
import 'molecule_renderer.dart';
import 'molecule_structure_view.dart';
import 'motion_disclosure.dart';
import 'offline_structure.dart';
import 'offline_structure_page.dart';
import 'sketch_page.dart';
import 'structure_crop.dart';
import 'structure_editor.dart';
import 'synthesis_route.dart';
import 'synthesis_route_view.dart';
import 'worksheet_correction.dart';
import 'worksheet_attachment_page.dart';
import 'worksheet_repair_page.dart';
import 'worksheet_scope.dart';
import 'worksheet_scroll.dart';

const _storageKey = 'deepseek_api_key';
const _setupTutorialKey = 'deepseek_setup_tutorial_seen';
const _example = '为什么三级卤代烃更容易发生 SN1 反应？';
const _routeExample = '设计一条由苯合成苯酚的路线';
const _moleculeExample = '画出阿司匹林并标出官能团';

enum _AttachmentAction { photos, files, offlineStructure, smiles }

enum _HistoryKeyboard { inactive, panelOpen, dismissing }

typedef _RouteSupplement = ({
  int sourceIndex,
  String label,
  String endpoint,
  DraftAttachment photo,
});

typedef _WorksheetRepair = ({int sourceIndex, WorksheetCorrection correction});
typedef _ChatDraft = ({
  TextEditingValue input,
  List<DraftAttachment> attachments,
});

const _aspirin = MoleculeStructure('阿司匹林', 'CC(=O)Oc1ccccc1C(=O)O');
const _groupName = r'(?:官能团|羧基|酯基|酰胺基|羟基|醛基|羰基|\bfunctional groups?\b)';
const _labelAction =
    r'(?:标出|标注|标明|标示|标记|标上|标一下|圈出|圈注|高亮|(?:图上|图中|图里)指出|\b(?:mark|label|highlight)\b)';
const _labelNegation =
    r"(?:不要|不用|无需|不必|不需要|不想|别|do not|don't|without|no need to)";
final _groupLabelRequest = RegExp(
  '$_labelAction.{0,20}$_groupName|$_groupName.{0,12}$_labelAction',
  caseSensitive: false,
);
final _groupLabelOptOut = RegExp(
  '(?:$_labelNegation.{0,12}|不)$_labelAction.{0,20}$_groupName'
  '|$_groupName.{0,6}(?:$_labelNegation.{0,12}|不)$_labelAction',
  caseSensitive: false,
);
final _questionClauses = RegExp(
  r'[,，。！？；;.!?\n]|并(?:说明|解释|讨论|分析|介绍)|\band\s+(?:explain|describe|discuss)\b',
  caseSensitive: false,
);
final _diagramRequest = RegExp(
  r'合成|路线|绘[制图]|画出|结构式|官能团|synthesi[sz]e|synthesis|draw',
  caseSensitive: false,
);

bool _requestsFunctionalGroupLabels(String question) {
  final clauses = question.split(_questionClauses);
  return !clauses.any(_groupLabelOptOut.hasMatch) &&
      clauses.any(_groupLabelRequest.hasMatch);
}

const _demoRoute = SynthesisRoute(MoleculeStructure('苯', 'c1ccccc1'), [
  SynthesisStep(
    '硝化',
    'HNO₃ / H₂SO₄',
    MoleculeStructure('硝基苯', '[O-][N+](=O)c1ccccc1'),
  ),
  SynthesisStep('还原', 'Fe / HCl', MoleculeStructure('苯胺', 'Nc1ccccc1')),
  SynthesisStep(
    '重氮化',
    'NaNO₂ / HCl，低温',
    MoleculeStructure('氯化苯重氮盐', 'N#[N+]c1ccccc1.[Cl-]'),
  ),
  SynthesisStep('水解', 'H₂O，加热', MoleculeStructure('苯酚', 'Oc1ccccc1')),
]);

class ChatPage extends StatefulWidget {
  const ChatPage({
    super.key,
    required this.deepSeek,
    required this.storage,
    required this.drawMolecules,
    this.drawRouteMolecules,
    required this.history,
    this.pickAttachments = pickChatAttachments,
    this.pickRenewalAttachments = pickWorksheetAttachments,
    this.font,
    this.onFontChanged,
  });

  final DeepSeekClient deepSeek;
  final FlutterSecureStorage storage;
  final DrawMolecules drawMolecules;
  final DrawMolecules? drawRouteMolecules;
  final ChatHistory history;
  final PickChatAttachments pickAttachments;
  final PickChatAttachments pickRenewalAttachments;
  final ValueNotifier<HexaFont>? font;
  final Future<bool> Function(HexaFont)? onFontChanged;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _draft = TextEditingController();
  var _tab = 0;
  var _openedSketch = false;
  final _composerFocus = FocusNode();
  final _scroll = WorksheetScrollController();
  final _worksheetHeadings = <(int, String), GlobalKey>{};
  GlobalKey _worksheetCenter = GlobalKey();
  int? _worksheetAnchorReply;
  int _worksheetJump = 0;
  bool _latestScrollQueued = false;
  final _history = <ChatSession>[];
  final _attachments = <DraftAttachment>[];
  final _parkedDrafts = <ChatSession, _ChatDraft>{};
  Future<void> _thumbnailQueue = Future.value();
  List<DraftAttachment> _sendingAttachments = const [];
  ChatSession _demoChat = ChatSession.start(true);
  ChatSession _liveChat = ChatSession.start(false);
  bool _demo = true;
  bool _keySaved = false;
  bool _setupTutorialSeen = false;
  bool _loading = true;
  bool _sending = false;
  bool _picking = false;
  bool _uploading = false;
  bool _historyReadable = true;
  _HistoryKeyboard _historyKeyboard = _HistoryKeyboard.inactive;
  static const _offlineStructure = OfflineStructure();
  final _offlineStructureAvailable = ValueNotifier<bool?>(null);
  (ChatMessage, XFile)? _worksheetImage;
  ChatCancellation? _sendCancellation;
  ChatCancellation? _batchCancellation;
  (int, int)? _batchProgress;

  ChatCancellation? get _activeCancellation =>
      _batchCancellation ?? _sendCancellation;
  final _partialAnswer = ValueNotifier('');
  String? _error;
  bool _retryDraft = false;
  bool _hasNewReply = false;
  (String, int)? _latestReply;

  ChatSession get _chat => _demo ? _demoChat : _liveChat;
  List<ChatMessage> get _messages => _chat.messages;

  void _switchChat(ChatSession session) {
    if (identical(_chat, session)) return;
    _worksheetHeadings.clear();
    _worksheetCenter = GlobalKey();
    _worksheetAnchorReply = null;
    _worksheetJump++;
    if (_draft.text.isNotEmpty || _attachments.isNotEmpty) {
      _parkedDrafts[_chat] = (
        input: _draft.value,
        attachments: List.of(_attachments),
      );
    }
    _demo = session.demo;
    if (session.demo) {
      _demoChat = session;
    } else {
      _liveChat = session;
    }
    final draft = _parkedDrafts.remove(session);
    _draft.value = draft?.input ?? TextEditingValue.empty;
    _attachments
      ..clear()
      ..addAll(draft?.attachments ?? const []);
    _latestReply = null;
    _error = null;
    _retryDraft = false;
    _hasNewReply = false;
  }

  @override
  void initState() {
    super.initState();
    _loadKeyStatus();
    _loadOfflineStructureAvailability();
    _scroll.addListener(_updateNewReply);
    _composerFocus.addListener(_restoreComposerKeyboard);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_historyKeyboard == _HistoryKeyboard.dismissing &&
        MediaQuery.viewInsetsOf(context).bottom == 0) {
      _historyKeyboard = _HistoryKeyboard.inactive;
    }
    if (!HexaMotion.reduced(context) || !_scroll.hasClients) return;
    final position = _scroll.position as WorksheetScrollPosition;
    final target = position.answerScrollTarget;
    if (target == null && !position.isScrollingToLatest) return;
    final chat = _chat;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(_chat, chat) ||
          !_scroll.hasClients ||
          !HexaMotion.reduced(context)) {
        return;
      }
      final position = _scroll.position as WorksheetScrollPosition;
      if (target != null && position.answerScrollTarget == target) {
        _jumpToWorksheetAnswer(target.$1, target.$2);
      } else if (target == null && position.isScrollingToLatest) {
        position.jumpTo(0);
      }
    });
  }

  bool get _nearLatest =>
      !_scroll.hasClients ||
      !_scroll.position.hasContentDimensions ||
      _scroll.position.extentBefore <= 120;

  void _updateNewReply() {
    if (_hasNewReply && _nearLatest) {
      setState(() => _hasNewReply = false);
    }
  }

  void _restoreComposerKeyboard() {
    if (_historyKeyboard == _HistoryKeyboard.dismissing &&
        _composerFocus.hasFocus) {
      setState(() => _historyKeyboard = _HistoryKeyboard.inactive);
    }
  }

  Future<void> _loadOfflineStructureAvailability() async {
    final available = await _offlineStructure.available();
    if (mounted) _offlineStructureAvailable.value = available;
  }

  Future<void> _loadKeyStatus() async {
    try {
      final history = widget.history;
      final savedChats = await history.load();
      if (!mounted) return;
      _history.addAll(savedChats);
      if (history is FileChatHistory && history.unreadableRecordCount > 0) {
        _error = '有 ${history.unreadableRecordCount} 条历史暂时无法打开，原记录已保留。';
      }
    } catch (_) {
      if (!mounted) return;
      _historyReadable = false;
      _error = '本机历史暂时无法读取。';
    }
    try {
      final saved = await widget.storage.containsKey(key: _storageKey);
      try {
        _setupTutorialSeen = await widget.storage.containsKey(
          key: _setupTutorialKey,
        );
      } catch (_) {
        // An unavailable tutorial preference does not prevent Key setup.
      }
      if (!mounted) return;
      setState(() {
        _keySaved = saved;
        _demo = !saved;
        _loading = false;
      });
      if (saved) await _recoverPhotos();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '设备安全存储暂时不可用。你仍可试用演示。';
        _loading = false;
      });
    }
  }

  Future<void> _recoverPhotos() async {
    final current = _chat.id;
    try {
      final files = await recoverChatPhotos();
      if (mounted && !_picking && !_sending && current == _chat.id) {
        await _addAttachments(files, current);
      }
    } on AttachmentFailure catch (error) {
      if (mounted && current == _chat.id) {
        setState(() => _error = error.message);
      }
    } catch (_) {
      if (mounted && current == _chat.id) {
        setState(() => _error = '无法恢复相册选择，请重新选图。');
      }
    }
  }

  Future<void> _pickAttachments({bool structuresOnly = false}) async {
    if (!HexaMotion.canOpenRoute(context)) return;
    final hasRoom = _attachments.length < maxChatAttachments;
    final canUpload = !_demo && _keySaved;
    FocusScope.of(context).unfocus();
    final source = await showMotionSheet<_AttachmentAction>(
      context: context,
      builder: (context) => ValueListenableBuilder(
        valueListenable: _offlineStructureAvailable,
        builder: (context, offlineAvailable, _) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.7,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!structuresOnly && canUpload && hasRoom) ...[
                    const _MenuSection('上传题目'),
                    ListTile(
                      leading: const Icon(Icons.photo_outlined),
                      title: const Text('选择图片'),
                      onTap: () =>
                          Navigator.pop(context, _AttachmentAction.photos),
                    ),
                    ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: const Text('选择文件'),
                      onTap: () =>
                          Navigator.pop(context, _AttachmentAction.files),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Text('发送后由 DeepSeek 读取。最多 4 个附件，每个 20 MB。'),
                    ),
                  ],
                  const _MenuSection('识别分子'),
                  if (offlineAvailable == true)
                    ListTile(
                      leading: const Icon(Icons.document_scanner_outlined),
                      title: const Text('离线识别分子'),
                      subtitle: const Text('在本机识别一张选区，无需联网'),
                      onTap: () => Navigator.pop(
                        context,
                        _AttachmentAction.offlineStructure,
                      ),
                    ),
                  if (offlineAvailable == false)
                    const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      child: Text('此设备没有启用离线识别，可手动输入 SMILES。'),
                    ),
                  const _MenuSection('输入结构'),
                  ListTile(
                    leading: const Icon(Icons.science_outlined),
                    title: const Text('输入 SMILES'),
                    onTap: () =>
                        Navigator.pop(context, _AttachmentAction.smiles),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!mounted || source == null || _sending || _picking) return;
    if (source == _AttachmentAction.smiles) {
      await _editStructure();
      return;
    }
    if (source == _AttachmentAction.offlineStructure) {
      await _recognizeOffline();
      return;
    }
    final current = _chat.id;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final files = await widget.pickAttachments(
        source == _AttachmentAction.files
            ? AttachmentSource.files
            : AttachmentSource.photos,
        maxChatAttachments - _attachments.length,
      );
      await _addAttachments(files, current);
    } on AttachmentFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开选择器，请重试。');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _recognizeOffline() async {
    final current = _chat.id;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final original = await pickOfflineStructurePhoto();
      if (!mounted || original == null || current != _chat.id) return;
      final smiles = await recognizeOfflineStructure(
        context,
        original: original,
        recognizer: _offlineStructure,
        draw: widget.drawMolecules,
        confirmLabel: _demo || !_keySaved ? '确认并复制 SMILES' : '确认并加入问题草稿',
      );
      if (!mounted || smiles == null || current != _chat.id) return;
      if (_demo || !_keySaved) {
        await Clipboard.setData(ClipboardData(text: smiles));
        if (!mounted) return;
        HexaMotion.showNotice(
          context,
          const SnackBar(content: Text('已复制确认后的 SMILES')),
        );
      } else {
        _useRecognizedStructure(smiles);
      }
    } on AttachmentFailure catch (error) {
      if (mounted && current == _chat.id) {
        setState(() => _error = error.message);
      }
    } catch (_) {
      if (mounted && current == _chat.id) {
        setState(() => _error = '无法完成离线选图，请重试。');
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<XFile?> _openStructureCrop(
    XFile file, {
    String? reviewLabel,
    bool editAttachment = false,
  }) => Navigator.of(context).push(
    MotionPageRoute<XFile>(
      builder: (_) => StructureCropPage(
        file: file,
        reviewLabel: reviewLabel,
        editAttachment: editAttachment,
      ),
      reduced: HexaMotion.reduced(context),
    ),
  );

  Future<void> _previewDraftImage(DraftAttachment attachment) async {
    final result = await _openStructureCrop(
      attachment.file,
      editAttachment: true,
    );
    if (!mounted || result == null || identical(result, attachment.file)) {
      return;
    }
    try {
      final updated = await DraftAttachment.read(result);
      if (!mounted) return;
      final index = _attachments.indexOf(attachment);
      if (index == -1) return;
      _thumbnailQueue = updated.prepareThumbnail(_thumbnailQueue);
      setState(() {
        _attachments[index] = updated;
        _error = null;
      });
    } on AttachmentFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _addAttachments(List<XFile> files, String chatId) async {
    if (files.isEmpty || !mounted || chatId != _chat.id) return;
    final staged = <DraftAttachment>[];
    String? error;
    for (final file in files) {
      if (_attachments.length + staged.length >= maxChatAttachments) {
        error ??= '每条消息最多可添加 $maxChatAttachments 个附件。';
        break;
      }
      try {
        staged.add(await DraftAttachment.read(file));
      } on AttachmentFailure catch (failure) {
        error ??= failure.message;
      }
    }
    if (!mounted || _sending || chatId != _chat.id) return;
    final accepted = staged.take(maxChatAttachments - _attachments.length);
    for (final file in accepted) {
      _thumbnailQueue = file.prepareThumbnail(_thumbnailQueue);
    }
    setState(() {
      _attachments.addAll(accepted);
      _error = error;
    });
  }

  Future<void> _pickReviewPhoto(int sourceIndex, QuestionAnswer answer) async {
    if (_loading || _sending || _picking || !_keySaved || _demo) return;
    final chat = _chat;
    if (_worksheetExpired(chat, sourceIndex)) {
      setState(() => _error = '请先在「修正结构」中重新上传原题，再补传近照。');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _picking = true;
      _error = null;
    });
    _RouteSupplement? supplement;
    try {
      final photos = await widget.pickAttachments(AttachmentSource.photos, 1);
      if (!mounted || photos.isEmpty) return;
      final original = await DraftAttachment.read(photos.first);
      if (!original.isImage) throw const AttachmentFailure('请选择一张结构近照。');
      if (!mounted) return;
      final selection = await _openStructureCrop(
        original.file,
        reviewLabel: answer.label,
      );
      if (!mounted || selection == null) return;
      final photo = identical(selection, original.file)
          ? original
          : await DraftAttachment.read(selection);
      if (!mounted) return;
      final confirmed = await showMotionDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('补传近照'),
          content: Text('将「${photo.name}」随原题发给 DeepSeek，只核对「${answer.label}」。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('上传并核对'),
            ),
          ],
        ),
      );
      if (confirmed == true) {
        if (!mounted) return;
        if (_worksheetExpired(chat, sourceIndex)) {
          setState(() => _error = '请先在「修正结构」中重新上传原题，再补传近照。');
          return;
        }
        final start = answer.routeNote.contains('起始物');
        final target = answer.routeNote.contains('目标');
        supplement = (
          sourceIndex: sourceIndex,
          label: answer.label,
          endpoint: start == target
              ? '待核对结构'
              : start
              ? '起始物'
              : '目标产物',
          photo: photo,
        );
      }
    } on AttachmentFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '无法选择结构近照，请重试。');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
    if (mounted && supplement != null) await _send('', supplement: supplement);
  }

  bool _worksheetExpired(ChatSession chat, int sourceIndex) => chat
      .worksheetAttachments(sourceIndex)
      .any((file) => file.expiredAt(DateTime.now()));

  Future<({XFile? image})?> _renewWorksheet(
    BuildContext page,
    ChatSession chat,
    int sourceIndex,
    String label,
  ) async {
    final source = chat.messages[sourceIndex];
    final now = DateTime.now();
    final expired = {
      for (final (index, file)
          in chat.worksheetAttachments(sourceIndex).indexed)
        if (file.expiredAt(now)) index: file,
    };
    if (expired.isEmpty) return (image: null);
    final restored = await Navigator.of(page).push<Map<int, DraftAttachment>>(
      MotionPageRoute(
        builder: (_) => WorksheetAttachmentPage(
          label: label,
          question: source.text,
          attachments: expired,
          pickAttachments: widget.pickRenewalAttachments,
          upload: (file, cancellation) async {
            final key = await cancellation.wait(
              widget.storage.read(key: _storageKey),
            );
            if (key == null || key.isEmpty) {
              throw const ChatFailure('请在设置中保存 DeepSeek API Key。');
            }
            return widget.deepSeek.upload(
              apiKey: key,
              attachment: file,
              cancellation: cancellation,
            );
          },
          save: (attachments) =>
              _saveWorksheetRenewal(chat, sourceIndex, attachments),
        ),
        reduced: HexaMotion.reduced(page),
      ),
    );
    if (!mounted ||
        !identical(chat, _chat) ||
        restored == null ||
        _worksheetExpired(chat, sourceIndex)) {
      return null;
    }
    final image = source.attachments.where((file) => file.isImage).length == 1
        ? restored.values.where((file) => file.isImage).singleOrNull?.file
        : null;
    if (image != null) setState(() => _worksheetImage = (source, image));
    return (image: image);
  }

  Future<void> _saveWorksheetRenewal(
    ChatSession chat,
    int sourceIndex,
    Map<int, ChatAttachment> attachments,
  ) async {
    if (!mounted ||
        !_historyReadable ||
        _loading ||
        _sending ||
        !identical(chat, _chat) ||
        !_history.contains(chat)) {
      throw const ChatFailure('本机历史暂时无法更新。所选文件和修正草稿已保留。');
    }
    final renewals = chat.worksheetAttachmentRenewals;
    final previous = {
      for (final index in attachments.keys)
        index: renewals[(sourceIndex, index)],
    };
    setState(() => _loading = true);
    try {
      for (final entry in attachments.entries) {
        renewals[(sourceIndex, entry.key)] = entry.value;
      }
      await widget.history.save(_history);
    } catch (_) {
      for (final entry in previous.entries) {
        final key = (sourceIndex, entry.key);
        if (entry.value case final known?) {
          renewals[key] = known;
        } else {
          renewals.remove(key);
        }
      }
      throw const ChatFailure('无法保存原题的新附件引用。所选文件和修正草稿已保留，请重试。');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  int? _reviewSourceIndex(int replyIndex) {
    for (var index = replyIndex - 1; index >= 0; index -= 2) {
      final prompt = _messages[index];
      if (prompt.legacyStructureReading) continue;
      if (prompt.worksheetSourceIndex case final source?) return source;
      if (prompt.attachments.isNotEmpty) {
        return prompt.attachments.any((file) => file.isImage) ? index : null;
      }
      if (index == replyIndex - 1 && !prompt.referencesWorksheet) break;
    }
    return null;
  }

  _WorksheetProgress? _worksheetProgress(
    int sourceIndex,
    int replyIndex,
    QuestionAnswer answer,
  ) {
    if (!answer.synthesis) return null;
    var draft = _chat.worksheetDrafts[(sourceIndex, answer.label)];
    int? resultIndex;
    (WorksheetCorrection, QuestionAnswer)? lastAttempt;
    int? lastAttemptIndex;
    final lastCompletedPrompt = (_messages.length ~/ 2) * 2 - 2;
    for (var index = lastCompletedPrompt; index > sourceIndex; index -= 2) {
      final request = _messages[index];
      final correction = request.worksheetCorrection;
      if (request.worksheetSourceIndex != sourceIndex ||
          correction == null ||
          correction.label != answer.label) {
        continue;
      }
      final result = _messages[index + 1].answers
          .where((result) => result.label == answer.label)
          .firstOrNull;
      if (result == null) continue;
      lastAttempt ??= (correction, result);
      lastAttemptIndex ??= index + 1;
      if (result.hasDrawableRoute) {
        resultIndex = index + 1;
        break;
      }
    }
    if (lastAttempt case (final correction, final result)
        when result.needsRouteReview) {
      draft ??= correction;
    }
    if (resultIndex != null &&
        resultIndex >= replyIndex &&
        (draft == null || resultIndex == replyIndex)) {
      final superseded = resultIndex > replyIndex;
      return _WorksheetProgress(
        superseded ? '已重算' : '已按确认结构重算',
        Icons.check_circle_outline,
        superseded
            ? _WorksheetProgressState.superseded
            : _WorksheetProgressState.recalculated,
        resultIndex: resultIndex,
      );
    }
    if (draft != null) {
      final requiredCount =
          _worksheetCandidates(
            _chat,
            sourceIndex,
            answer.label,
          )?.materials.length ??
          0;
      final materialCount = draft.startingMaterials.length;
      final materialsConfirmed =
          draft.materialsConfirmed && materialCount >= requiredCount;
      if (_sending &&
          _messages.length.isOdd &&
          _messages.last.worksheetSourceIndex == sourceIndex &&
          _messages.last.worksheetCorrection?.label == answer.label) {
        return _WorksheetProgress(
          materialsConfirmed && draft.target != null ? '结构已确认，正在重算' : '正在重算',
          Icons.sync,
          _WorksheetProgressState.recalculating,
        );
      }
      if (materialsConfirmed && draft.target != null) {
        if (lastAttempt case (final submitted, final result)
            when result.needsRouteReview &&
                listEquals(
                  submitted.startingMaterials,
                  draft.startingMaterials,
                ) &&
                submitted.target == draft.target) {
          return _WorksheetProgress(
            '路线待重试',
            Icons.fact_check_outlined,
            _WorksheetProgressState.recalculationNeedsReview,
            resultIndex: lastAttemptIndex,
            reviewAnswer: replyIndex == lastAttemptIndex ? result : null,
            confirmedMaterials: true,
            confirmedTarget: true,
          );
        }
        return const _WorksheetProgress(
          '结构核对完成 · 待重算',
          Icons.check_circle_outline,
          _WorksheetProgressState.awaitingRecalculation,
        );
      }
      final label = switch ((materialsConfirmed, draft.target != null)) {
        (true, _) => '起始物已确认 · 目标待核对',
        (_, true) =>
          materialCount > 1 || requiredCount > 1
              ? '目标已确认 · 原料待核对'
              : '目标已确认 · 起始物待核对',
        _ when draft.hasIncompleteMaterials => '题设原料尚未全部确认',
        _ => '有待核对的备注',
      };
      return _WorksheetProgress(
        label,
        Icons.bookmark_outline,
        _WorksheetProgressState.draft,
        confirmedMaterials: materialsConfirmed,
        confirmedTarget: draft.target != null,
      );
    }
    return answer.needsRouteReview
        ? const _WorksheetProgress(
            '结构待核对',
            Icons.fact_check_outlined,
            _WorksheetProgressState.needsReview,
          )
        : null;
  }

  void _jumpToWorksheetAnswer(int replyIndex, String label) {
    if (!_scroll.hasClients ||
        replyIndex < 0 ||
        replyIndex >= _messages.length) {
      return;
    }
    _worksheetJump++;
    final key = _worksheetHeadings.putIfAbsent((
      replyIndex,
      label,
    ), GlobalKey.new);
    FocusScope.of(context).unfocus();
    final position = _scroll.position as WorksheetScrollPosition;
    RenderBox? headingBox() {
      // Sliver layout can detach a lazy child before its key is unregistered.
      final heading = (key.currentContext as Element?)?.renderObject;
      return heading is RenderBox && heading.attached && heading.hasSize
          ? heading
          : null;
    }

    double? rowHeight;
    double? visibleOffset({bool measure = false}) {
      final heading = headingBox();
      if (heading == null) return null;
      final (row, sliver) = worksheetMessageLayout(heading);
      if (row is! RenderBox || sliver == null) return null;
      final rowOffset = sliver.childScrollOffset(row);
      if (rowOffset == null) return null;
      final padding = (sliver.parent as RenderSliver).childScrollOffset(
        sliver,
      )!;
      final top =
          14 -
          sliver.constraints.viewportMainAxisExtent -
          heading.getTransformTo(row).getTranslation().y;
      if (sliver.constraints.growthDirection == GrowthDirection.reverse) {
        return top - padding - rowOffset;
      }
      if (measure) rowHeight = row.size.height;
      // Layout can recycle the next row while the heading is still on screen.
      // Use the last measured height when its offset is unavailable.
      final olderRow = sliver.childAfter(row);
      final rowEnd = olderRow == null
          ? null
          : sliver.childScrollOffset(olderRow);
      if (rowEnd != null) rowHeight = rowEnd - rowOffset;
      final height = rowHeight;
      return height == null ? null : top + padding + rowOffset + height;
    }

    if (!HexaMotion.reduced(context)) {
      position.scrollToAnswer(
        (replyIndex, label),
        visibleOffset,
        () => visibleOffset(measure: true),
      );
      return;
    }

    final offset = visibleOffset(measure: true);
    if (offset != null) {
      position.jumpToAnswer(offset, visibleOffset);
      return;
    }

    final center = _worksheetCenter;
    position.recenterOnLayout(
      answerOffset: () {
        final heading = headingBox();
        if (heading == null) return null;
        final (row, sliver) = worksheetMessageLayout(heading);
        if (sliver == null ||
            sliver.constraints.growthDirection != GrowthDirection.reverse ||
            sliver.childScrollOffset(row) != 0) {
          return null;
        }
        // The target is the first message below the viewport's center. Its
        // local heading position is available without measuring skipped replies.
        return 14 -
            sliver.constraints.viewportMainAxisExtent -
            heading.getTransformTo(row).getTranslation().y;
      },
      olderExtent: () {
        final sliver = (center.currentContext as Element?)?.renderObject;
        return sliver is RenderSliver ? sliver.geometry?.scrollExtent : null;
      },
    );
    setState(() => _worksheetAnchorReply = replyIndex);
  }

  WorksheetCandidates? _worksheetCandidates(
    ChatSession chat,
    int sourceIndex,
    String label,
  ) {
    var materials = const <MoleculeStructure>[];
    MoleculeStructure? target;
    String? materialConstraint;
    for (
      var index = sourceIndex;
      index + 1 < chat.messages.length;
      index += 2
    ) {
      if (index != sourceIndex &&
          chat.messages[index].worksheetSourceIndex != sourceIndex) {
        continue;
      }
      final answer = chat.messages[index + 1].answers
          .where((item) => item.label == label)
          .firstOrNull;
      final candidates = answer?.reviewCandidates;
      if (candidates != null) {
        final confirmed = chat.messages[index].worksheetCorrection;
        if (confirmed?.materialsConfirmed != true) {
          if (candidates.materials.length >= materials.length &&
                  materialConstraint == null ||
              candidates.materialConstraint != null &&
                  candidates.materials.isNotEmpty) {
            materials = candidates.materials;
          }
          materialConstraint =
              candidates.materialConstraint ?? materialConstraint;
        }
        if (confirmed?.target == null) target = candidates.target ?? target;
      }
    }
    final excluded =
        chat
            .worksheetDrafts[(sourceIndex, label)]
            ?.excludedMaterialCandidates ??
        const [];
    return materials.isEmpty && target == null && materialConstraint == null
        ? null
        : WorksheetCandidates(
            materials: materials,
            target: target,
            materialConstraint: materialConstraint,
          ).withoutMaterials(excluded);
  }

  Future<void> _editWorksheet(int sourceIndex, QuestionAnswer answer) async {
    if (_loading ||
        _sending ||
        _picking ||
        _demo ||
        !HexaMotion.canOpenRoute(context)) {
      return;
    }
    final chat = _chat;
    final source = chat.messages[sourceIndex];
    bool expired() => _worksheetExpired(chat, sourceIndex);
    final draft = chat.worksheetDrafts[(sourceIndex, answer.label)];
    final candidates =
        _worksheetCandidates(chat, sourceIndex, answer.label) ??
        answer.reviewCandidates;
    final previous = chat.messages.reversed
        .where((message) => message.worksheetSourceIndex == sourceIndex)
        .map((message) => message.worksheetCorrection)
        .whereType<WorksheetCorrection>()
        .where((correction) => correction.label == answer.label)
        .firstOrNull;
    FocusScope.of(context).unfocus();
    final correction = await Navigator.of(context).push(
      MotionPageRoute<WorksheetCorrection>(
        builder: (_) => ValueListenableBuilder(
          valueListenable: _offlineStructureAvailable,
          builder: (context, offlineAvailable, _) => WorksheetRepairPage(
            initial: draft ?? previous ?? WorksheetCorrection(answer.label),
            candidates: candidates,
            saveDraft: (correction) =>
                _saveWorksheetDraft(chat, sourceIndex, correction),
            hasSavedDraft: draft != null,
            attachmentsExpired: expired,
            renewAttachments: !_keySaved
                ? null
                : (page) =>
                      _renewWorksheet(page, chat, sourceIndex, answer.label),
            recalculateBlockedReason: !_keySaved
                ? '可先保存修正。重算需要在设置中配置 DeepSeek。'
                : null,
            draw: widget.drawMolecules,
            pickAttachments: widget.pickAttachments,
            image: _worksheetImage?.$1 == source ? _worksheetImage?.$2 : null,
            sourceName: source.attachments
                .where((attachment) => attachment.isImage)
                .map((attachment) => attachment.name)
                .join('、'),
            offlineRecognizer: offlineAvailable == true
                ? _offlineStructure
                : null,
          ),
        ),
        reduced: HexaMotion.reduced(context),
      ),
    );
    if (!mounted || _chat.id != chat.id || correction == null) return;
    final saved = await _saveWorksheetDraft(chat, sourceIndex, correction);
    if (!mounted || _chat.id != chat.id) return;
    if (!saved) {
      chat.worksheetDrafts[(sourceIndex, correction.label)] = correction;
    }
    if (expired()) {
      setState(() => _error = '原题附件已过期。请在「修正结构」中重新上传原题。');
      return;
    }
    await _send('', repair: (sourceIndex: sourceIndex, correction: correction));
  }

  void _openOriginalWorksheet(int sourceIndex, String label) {
    if (!HexaMotion.canOpenRoute(context)) return;
    final source = _messages[sourceIndex];
    final activeAttachments = _chat.worksheetAttachments(sourceIndex);
    final original = _messages[sourceIndex + 1].answers
        .where((answer) => answer.label == label)
        .firstOrNull;
    Navigator.of(context).push<void>(
      MotionPageRoute<void>(
        reduced: HexaMotion.reduced(context),
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('原题记录')),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(label, style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 8),
                    SelectableText(source.text),
                    if (source.attachments.isNotEmpty)
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final (index, attachment)
                              in source.attachments.indexed)
                            _AttachmentTag(
                              name:
                                  identical(
                                    attachment,
                                    activeAttachments[index],
                                  )
                                  ? attachment.name
                                  : '${attachment.name}（已重传）',
                              isImage: attachment.isImage,
                              expired: activeAttachments[index].expiredAt(
                                DateTime.now(),
                              ),
                            ),
                        ],
                      ),
                    if (original != null) ...[
                      const Divider(height: 24),
                      _AssistantReply(
                        message: ChatMessage(
                          ChatRole.assistant,
                          '',
                          answers: [original],
                        ),
                        drawMolecules: widget.drawMolecules,
                        drawRouteMolecules:
                            widget.drawRouteMolecules ?? widget.drawMolecules,
                        annotate: _requestsFunctionalGroupLabels(source.text),
                        showReviewUpload: false,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<bool> _saveWorksheetDraft(
    ChatSession chat,
    int sourceIndex,
    WorksheetCorrection correction,
  ) async {
    if (!_historyReadable || _loading || _sending || _chat.id != chat.id) {
      return false;
    }
    final key = (sourceIndex, correction.label);
    final previous = chat.worksheetDrafts[key];
    setState(() => _loading = true);
    try {
      if (correction.hasDraftContent) {
        chat.worksheetDrafts[key] = correction;
      } else {
        chat.worksheetDrafts.remove(key);
      }
      await widget.history.save(_history);
      return true;
    } catch (_) {
      if (previous == null) {
        chat.worksheetDrafts.remove(key);
      } else {
        chat.worksheetDrafts[key] = previous;
      }
      return false;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _canSendCorrection(
    ChatSession chat,
    _WorksheetRepair item, {
    bool requireCurrentAttachment = true,
  }) {
    if (item.sourceIndex < 0 ||
        item.sourceIndex >= chat.messages.length ||
        item.sourceIndex.isOdd ||
        chat.messages[item.sourceIndex].legacyStructureReading ||
        !item.correction.hasConfirmedStructure ||
        item.correction.hasIncompleteMaterials ||
        item.correction.hasUnresolvedDescription) {
      return false;
    }
    final expected =
        _worksheetCandidates(
          chat,
          item.sourceIndex,
          item.correction.label,
        )?.materials.length ??
        0;
    if (item.correction.startingMaterials.length < expected) return false;
    final attachments = chat.worksheetAttachments(item.sourceIndex);
    final now = DateTime.now();
    return attachments.any((file) => file.isImage) &&
        (!requireCurrentAttachment ||
            !attachments.any((file) => file.expiredAt(now)));
  }

  Map<(int, String), WorksheetCorrection> _savedWorksheetCorrections(
    ChatSession chat, {
    bool pendingOnly = false,
  }) {
    final latest = <(int, String), WorksheetCorrection>{};
    final seen = <(int, String)>{};
    for (var i = (chat.messages.length ~/ 2) * 2 - 2; i >= 0; i -= 2) {
      final message = chat.messages[i];
      final source = message.worksheetSourceIndex;
      final correction = message.worksheetCorrection;
      if (source == null ||
          correction == null ||
          message.legacyStructureReading) {
        continue;
      }
      final result = chat.messages[i + 1].answers
          .where((answer) => answer.label == correction.label)
          .firstOrNull;
      final key = (source, correction.label);
      if (result != null &&
          seen.add(key) &&
          (!pendingOnly || result.needsRouteReview)) {
        latest[key] = correction;
      }
    }
    return {
      ...chat.worksheetDrafts,
      for (final entry in latest.entries)
        if (!chat.worksheetDrafts.containsKey(entry.key))
          entry.key: entry.value,
    };
  }

  List<_WorksheetRepair> _readyCorrections(ChatSession chat) => [
    for (final entry in _savedWorksheetCorrections(
      chat,
      pendingOnly: true,
    ).entries)
      if (_canSendCorrection(chat, (
        sourceIndex: entry.key.$1,
        correction: entry.value,
      )))
        (sourceIndex: entry.key.$1, correction: entry.value),
  ];

  Future<void> _recalculateSaved({
    (int, String)? selected,
    String requestText = '',
  }) async {
    if (_loading ||
        _sending ||
        _picking ||
        _batchCancellation != null ||
        _demo ||
        !_keySaved) {
      return;
    }
    final chat = _chat;
    if (selected != null) {
      final correction = _savedWorksheetCorrections(chat)[selected];
      if (correction == null) return;
      final item = (sourceIndex: selected.$1, correction: correction);
      if (!_canSendCorrection(chat, item, requireCurrentAttachment: false)) {
        return;
      }
      FocusScope.of(context).unfocus();
      if (_worksheetExpired(chat, item.sourceIndex)) {
        if (await _renewWorksheet(
              context,
              chat,
              item.sourceIndex,
              correction.label,
            ) ==
            null) {
          return;
        }
      }
      if (!mounted ||
          !identical(_chat, chat) ||
          !_canSendCorrection(chat, item)) {
        return;
      }
      await _send(requestText, repair: item);
      return;
    }
    final ready = _readyCorrections(chat);
    if (ready.isEmpty) return;
    FocusScope.of(context).unfocus();
    if (ready.length == 1) {
      await _send('', repair: ready.single);
      return;
    }
    final cancellation = ChatCancellation();
    setState(() {
      _batchCancellation = cancellation;
      _batchProgress = (1, ready.length);
    });
    var completed = 0;
    try {
      for (final (index, item) in ready.indexed) {
        if (!mounted || _chat.id != chat.id || cancellation.cancelled) break;
        if (!_canSendCorrection(chat, item)) continue;
        setState(() => _batchProgress = (index + 1, ready.length));
        final previousLength = chat.messages.length;
        await _send('', repair: item, batchCancellation: cancellation);
        if (chat.messages.length == previousLength + 2 &&
            chat.messages.last.answers.any(
              (answer) =>
                  answer.label == item.correction.label &&
                  answer.hasDrawableRoute,
            )) {
          completed++;
        }
      }
    } finally {
      final wasCancelled = cancellation.cancelled;
      cancellation.cancel();
      if (mounted) {
        setState(() {
          _batchCancellation = null;
          _batchProgress = null;
        });
        if (_chat.id == chat.id) {
          final remaining = ready.length - completed;
          final status = wasCancelled ? '已停止，完成' : '已完成';
          HexaMotion.showNotice(
            context,
            SnackBar(
              content: Text(
                '$status $completed/${ready.length} 项${remaining == 0 ? '' : '，其余修正草稿已保留'}。',
              ),
            ),
          );
        }
      }
    }
  }

  ChatMessage _withWorksheet(
    ChatSession chat,
    int messageIndex, {
    _RouteSupplement? supplement,
  }) {
    final message = chat.messages[messageIndex];
    if (message.legacyStructureReading) return message;
    final index = message.worksheetSourceIndex;
    if (index == null) {
      if (message.attachments.isEmpty) return message;
      return ChatMessage(
        message.role,
        message.text,
        attachments: chat.worksheetAttachments(messageIndex),
      );
    }
    final source = chat.messages[index];
    final content = supplement == null
        ? message.worksheetCorrection?.userMessage ?? message.text
        : '请只重新核对并解答「${supplement.label}」，沿用原题的限制。'
              '附件先列原题，最后一个附件是${supplement.endpoint}的补传近照。近照只用来核对指定结构，题号和目标顺序以原题为准。'
              '如仍无法确认结构，请继续标记待核对。\n\n原提问\n${source.text}';
    return ChatMessage(
      message.role,
      content,
      worksheetSourceIndex: index,
      attachments: [
        ...chat.worksheetAttachments(index),
        ...message.attachments,
      ],
    );
  }

  Future<WorksheetAttachmentMatch?> _chooseWorksheetAttachment(
    List<WorksheetAttachmentMatch> matches,
  ) => showDialog<WorksheetAttachmentMatch>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('选择本次要使用的原题附件'),
      children: [
        for (final match in matches)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, match),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(match.attachment.name),
                Text(
                  '第 ${match.sourceIndex ~/ 2 + 1} 次提问 · 附件 ${match.attachmentIndex + 1}'
                  '${match.attachment.expiredAt(DateTime.now()) ? ' · 已过期' : ''}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
      ],
    ),
  );

  Future<bool> _retryFromComposer(String input) async {
    final request = WorksheetRetryRequest.parse(input);
    final chat = _chat;
    if (request == null ||
        !_keySaved ||
        _demo ||
        !chat.messages.any(
          (message) => message.attachments.any((item) => item.isImage),
        )) {
      return false;
    }
    final currentSource = _reviewSourceIndex(chat.messages.length - 1);
    if (!request.hasSelector && currentSource == null) return false;
    final matches = [
      for (final entry in _savedWorksheetCorrections(chat).entries)
        if (entry.value.materialsConfirmed &&
            entry.value.target != null &&
            (request.hasSelector || entry.key.$1 == currentSource) &&
            request.matches(entry.key.$2) &&
            _canSendCorrection(chat, (
              sourceIndex: entry.key.$1,
              correction: entry.value,
            ), requireCurrentAttachment: false))
          entry.key,
    ];
    if (matches.isEmpty) {
      setState(() => _error = '找不到原料和产物均已确认的目标。请核对重算的题号和目标序号。');
      return true;
    }
    final selected = matches.length == 1
        ? matches.single
        : await showDialog<(int, String)>(
            context: context,
            builder: (context) => SimpleDialog(
              title: const Text('要重算哪个目标？'),
              children: [
                for (final key in matches)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, key),
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(key.$2),
                      subtitle: Text(
                        '第 ${key.$1 ~/ 2 + 1} 条提问 · ${chat.messages[key.$1].attachments.first.name}',
                      ),
                    ),
                  ),
              ],
            ),
          );
    if (mounted &&
        identical(_chat, chat) &&
        selected != null &&
        _draft.text.trim() == input) {
      await _recalculateSaved(selected: selected, requestText: input);
    }
    return true;
  }

  Future<void> _send(
    String value, {
    _RouteSupplement? supplement,
    _WorksheetRepair? repair,
    ChatCancellation? batchCancellation,
  }) async {
    final input = value.trim();
    final scoped = supplement != null || repair != null;
    final sourceIndex = supplement?.sourceIndex ?? repair?.sourceIndex;
    final files = repair != null
        ? <DraftAttachment>[]
        : supplement == null
        ? List.of(_attachments)
        : [supplement.photo];
    if ((input.isEmpty && files.isEmpty && repair == null) ||
        _loading ||
        _sending ||
        _picking ||
        (_batchCancellation != null && batchCancellation == null)) {
      return;
    }
    if (!scoped && files.isEmpty && await _retryFromComposer(input)) return;
    if (!mounted) return;
    final fromComposer = !scoped || (repair != null && input.isNotEmpty);
    final question = repair != null
        ? input.isEmpty
              ? repair.correction.userMessage
              : input
        : supplement != null
        ? '补传近照 · ${supplement.label}'
        : input.isEmpty
        ? '请按顺序解答附件中的每一道题和小问。'
        : input;

    final chat = _chat;
    final messages = chat.messages;
    final cancellation = batchCancellation ?? ChatCancellation();
    _sendCancellation = cancellation;
    setState(() {
      messages.add(
        ChatMessage(
          ChatRole.user,
          question,
          worksheetSourceIndex: sourceIndex,
          worksheetCorrection: repair?.correction,
        ),
      );
      if (fromComposer) _draft.clear();
      _error = null;
      _retryDraft = false;
      _partialAnswer.value = '';
      _sending = true;
      _sendingAttachments = files;
      _uploading = files.any(
        (file) => file.uploaded?.expiredAt(DateTime.now()) ?? true,
      );
    });
    if (batchCancellation == null || _nearLatest) _scrollToBottom();

    WorksheetAttachmentMatch? selectedWorksheet;
    try {
      final ChatMessage answer;
      if (_demo) {
        answer = switch (question) {
          _moleculeExample => const ChatMessage(
            ChatRole.assistant,
            '阿司匹林又称乙酰水杨酸，含**羧基**和**酯基（乙酸酯）**两个官能团。两者位于苯环的相邻位置。',
            molecules: [_aspirin],
          ),
          _routeExample => const ChatMessage(
            ChatRole.assistant,
            '## 苯到苯酚\n\n通过**硝化、还原、重氮化和水解**，将苯环上的氢间接换成羟基。\n\n'
            '1. 先引入硝基，再还原为氨基。\n'
            '2. 将苯胺转成重氮盐，水解后得到苯酚。',
            route: _demoRoute,
          ),
          _example => const ChatMessage(
            ChatRole.assistant,
            '**SN1 反应的慢步骤**是离去基团脱离，生成碳正离子。三级底物生成的三级碳正离子更稳定，因此这一步通常更有利。\n\n'
            '三级底物位阻也较大，会阻碍 SN2 所需的背面进攻。判断实际反应时，还要结合溶剂、离去基团和是否存在竞争消除。',
          ),
          _ => const ChatMessage(
            ChatRole.assistant,
            '演示模式使用固定示例。配置 DeepSeek API Key 后，即可获取这道题的回答。',
          ),
        };
      } else {
        final key = await cancellation.wait(
          widget.storage.read(key: _storageKey),
        );
        if (key == null || key.isEmpty) {
          throw const ChatFailure('请在设置中保存 DeepSeek API Key。');
        }
        if (files.isNotEmpty) {
          final uploaded = <ChatAttachment>[];
          for (final attachment in files) {
            final previous = attachment.uploaded;
            final reference =
                previous != null && !previous.expiredAt(DateTime.now())
                ? previous
                : await cancellation.wait(
                    widget.deepSeek.upload(
                      apiKey: key,
                      attachment: attachment,
                      cancellation: cancellation,
                    ),
                  );
            if (!mounted) return;
            attachment.uploaded = reference;
            uploaded.add(reference);
          }
          setState(() {
            messages[messages.length - 1] = ChatMessage(
              ChatRole.user,
              question,
              attachments: uploaded,
              worksheetSourceIndex: sourceIndex,
            );
            _uploading = false;
          });
        }
        if (repair != null) {
          answer = await cancellation.wait(
            widget.deepSeek.repairWorksheet(
              apiKey: key,
              original: _withWorksheet(chat, repair.sourceIndex),
              correction: repair.correction,
              sourceCandidates: messages[repair.sourceIndex + 1].answers
                  .where((answer) => answer.label == repair.correction.label)
                  .firstOrNull
                  ?.reviewCandidates,
              cancellation: cancellation,
            ),
          );
        } else {
          final conversation = supplement == null
              ? [
                  for (var index = 0; index < messages.length; index++)
                    _withWorksheet(chat, index),
                ]
              : [
                  _withWorksheet(
                    chat,
                    messages.length - 1,
                    supplement: supplement,
                  ),
                ];
          final imageViews = supplement == null && files.isNotEmpty
              ? await cancellation.wait(
                  prepareAttachmentViews(
                    files,
                    uploaded: messages.last.attachments,
                    cancelled: () => cancellation.cancelled,
                  ),
                )
              : const <AttachmentView>[];
          if (!mounted) return;
          answer = await cancellation.wait(
            widget.deepSeek.answer(
              apiKey: key,
              messages: conversation,
              stream: true,
              imageViews: imageViews,
              reviewLabel: supplement?.label,
              chooseWorksheetAttachment: _chooseWorksheetAttachment,
              onWorksheetAttachment: (match) => selectedWorksheet = match,
              cancellation: cancellation,
              onProgress: files.isEmpty && !_diagramRequest.hasMatch(question)
                  ? (markdown) {
                      if (!mounted ||
                          cancellation.cancelled ||
                          _partialAnswer.value == markdown) {
                        return;
                      }
                      _partialAnswer.value = markdown;
                    }
                  : null,
            ),
          );
        }
      }
      cancellation.check();
      if (!mounted) return;
      _sendCancellation = null;
      final showNewReply = !_nearLatest;
      setState(() {
        if (selectedWorksheet case final selected?) {
          final source = messages[selected.sourceIndex];
          final useOriginal = source.attachments.length == 1;
          messages[messages.length - 1] = ChatMessage(
            ChatRole.user,
            question,
            worksheetSourceIndex: useOriginal ? selected.sourceIndex : null,
            attachments: useOriginal ? const [] : [selected.attachment],
          );
        }
        _latestReply = _partialAnswer.value.isEmpty
            ? (chat.id, messages.length)
            : null;
        _partialAnswer.value = '';
        messages.add(answer);
        _hasNewReply = showNewReply;
        if (repair != null &&
            answer.answers.any(
              (result) =>
                  result.label == repair.correction.label &&
                  result.hasDrawableRoute,
            )) {
          chat.worksheetDrafts.remove((
            repair.sourceIndex,
            repair.correction.label,
          ));
        }
        if (!scoped) {
          _attachments.clear();
          final originalPhoto = files
              .where((file) => file.isImage)
              .singleOrNull;
          if (originalPhoto != null) {
            _worksheetImage = (
              messages[messages.length - 2],
              originalPhoto.file,
            );
          }
        }
        chat.updatedAt = DateTime.now();
        _history.removeWhere((item) => item.id == chat.id);
        _history.insert(0, chat);
      });
      if (_historyReadable) {
        try {
          await widget.history.save(_history);
        } catch (_) {
          if (mounted) setState(() => _error = '本次对话未能保存到本机历史。');
        }
      } else {
        setState(() => _error = '本机历史无法读取，本次对话暂未保存。');
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        messages.removeLast();
        _partialAnswer.value = '';
        if (fromComposer) _draft.text = input;
        _retryDraft =
            fromComposer && error is! ChatCancelled && _keySaved && !_demo;
        _error = error is ChatCancelled
            ? repair == null
                  ? '已停止。草稿和附件已保留。'
                  : '已停止。本题确认的结构已保留。'
            : error is ChatFailure
            ? error.message
            : !scoped
            ? '暂时无法回答。请再次发送。'
            : '暂时无法核对。请从对应的路线卡重试。';
      });
    } finally {
      _sendCancellation = null;
      if (mounted) {
        setState(() {
          _sending = false;
          _sendingAttachments = const [];
          _uploading = false;
        });
        if (_nearLatest) _scrollToBottom();
      }
    }
  }

  void _scrollToBottom() {
    if (_latestScrollQueued) return;
    _latestScrollQueued = true;
    final chat = _chat;
    final jump = _worksheetJump;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _latestScrollQueued = false;
      if (!mounted ||
          !identical(_chat, chat) ||
          jump != _worksheetJump ||
          !_scroll.hasClients ||
          (_scroll.position as WorksheetScrollPosition).answerScrollTarget !=
              null ||
          _scroll.position.userScrollDirection != ScrollDirection.idle) {
        return;
      }
      _reachLatest();
    });
  }

  void _viewNewReply() {
    _worksheetJump++;
    _reachLatest();
  }

  void _reachLatest() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position as WorksheetScrollPosition;
    if (_worksheetAnchorReply != null) {
      position.recenterOnLayout();
      setState(() => _worksheetAnchorReply = null);
    } else if (position.extentBefore >= 0.5) {
      if (HexaMotion.reduced(context)) {
        position.jumpTo(0);
      } else {
        position.scrollToLatest();
      }
    }
  }

  Widget _chatList(IndexedWidgetBuilder itemBuilder) {
    final center = _worksheetCenter;
    final count = _messages.length + 1;
    final anchor = _worksheetAnchorReply;
    final split = anchor == null ? 0 : count - anchor;

    SliverList segment(int start, int step, int length) => SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) => itemBuilder(context, start + step * index),
        childCount: length,
        semanticIndexCallback: (_, index) => start + step * index,
        findChildIndexCallback: (key) {
          final int index;
          if (key == const ValueKey('streaming-reply')) {
            index = 0;
          } else if (key is ValueKey<int>) {
            index = _messages.length - key.value;
          } else {
            return null;
          }
          final local = (index - start) * step;
          return local >= 0 && local < length ? local : null;
        },
      ),
    );

    return CustomScrollView(
      key: ValueKey(_chat.id),
      controller: _scroll,
      reverse: true,
      center: center,
      semanticChildCount: count,
      slivers: [
        if (split > 0)
          SliverPadding(
            key: const ValueKey('chat-newer'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            sliver: segment(split - 1, -1, split),
          ),
        SliverPadding(
          key: center,
          padding: EdgeInsets.fromLTRB(16, 12, 16, split == 0 ? 16 : 0),
          sliver: segment(split, 1, count - split),
        ),
      ],
    );
  }

  void _useRecognizedStructure(
    String smiles, {
    SketchQuestionRole role = SketchQuestionRole.reference,
  }) {
    final existing = _draft.text.trimRight();
    final reference = '${role.promptLabel}：$smiles';
    if (existing.split('\n').contains(reference)) return;
    final text = existing.isEmpty
        ? '$reference\n'
        : '$existing\n\n$reference\n';
    _draft.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _selectTab(int index) {
    if (_tab == index) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _tab = index;
      _openedSketch |= index == 1;
    });
  }

  Widget _tabs() => NavigationBar(
    height: 60 + (MediaQuery.textScalerOf(context).scale(12) - 12).clamp(0, 22),
    animationDuration: HexaMotion.duration(context, HexaMotion.micro),
    selectedIndex: _tab,
    onDestinationSelected: _selectTab,
    destinations: const [
      NavigationDestination(
        icon: Icon(Icons.chat_bubble_outline),
        selectedIcon: Icon(Icons.chat_bubble),
        label: '问答',
      ),
      NavigationDestination(
        icon: Icon(Icons.edit_outlined),
        selectedIcon: Icon(Icons.edit),
        label: '绘图',
      ),
    ],
  );

  Future<void> _editStructure([ChatMessage? message]) async {
    if (!HexaMotion.canOpenRoute(context)) return;
    final chat = _chat;
    final candidate = message?.molecules.singleOrNull?.smiles;
    final smiles = await Navigator.of(context).push(
      MotionPageRoute<String>(
        builder: (_) => StructureEditor(
          draw: widget.drawMolecules,
          initial: candidate,
          title: message == null ? null : '核对结构',
          instructions: message == null
              ? null
              : [
                  '本次无法查看原选区，请依据手边的题图核对。',
                  if (message.text.isNotEmpty) message.text,
                  '请核对原子、取代位置、电荷和立体键。',
                ].join('\n'),
          previewInitial: candidate != null,
          showManualInitially: candidate == null,
        ),
        reduced: HexaMotion.reduced(context),
      ),
    );
    if (mounted && identical(_chat, chat) && smiles != null) {
      _useRecognizedStructure(smiles);
    }
  }

  Future<void> _openSettings() async {
    if (!HexaMotion.canOpenRoute(context)) return;
    FocusScope.of(context).unfocus();
    final change = await Navigator.of(context).push(
      MotionPageRoute<_KeyChange>(
        reduced: HexaMotion.reduced(context),
        builder: (context) => _KeySettings(
          keySaved: _keySaved,
          demo: _demo,
          showSetupTutorial: !_keySaved && !_setupTutorialSeen,
          onTutorialShown: _rememberSetupTutorial,
          font: widget.font,
          onFontChanged: widget.onFontChanged,
        ),
      ),
    );
    if (!mounted || change == null) return;

    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      switch (change.action) {
        case _KeyAction.save:
          await widget.storage.write(key: _storageKey, value: change.value!);
        case _KeyAction.delete:
          await widget.storage.delete(key: _storageKey);
        case _KeyAction.toggleDemo:
          break;
      }
      if (!mounted) return;
      setState(() {
        switch (change.action) {
          case _KeyAction.save:
            _keySaved = true;
            _switchChat(_liveChat);
          case _KeyAction.delete:
            _keySaved = false;
            _switchChat(_demoChat);
          case _KeyAction.toggleDemo:
            _switchChat(_demo ? _liveChat : _demoChat);
        }
      });
      _scrollToBottom();
    } catch (_) {
      if (mounted) {
        setState(() => _error = '无法更新设备上的 API Key。请重试。');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _rememberSetupTutorial() async {
    if (_setupTutorialSeen) return;
    _setupTutorialSeen = true;
    try {
      await widget.storage.write(key: _setupTutorialKey, value: 'true');
    } catch (_) {
      // Keep the in-memory preference for this launch.
    }
  }

  void _newChat() {
    FocusScope.of(context).unfocus();
    setState(() => _switchChat(ChatSession.start(_demo || !_keySaved)));
    _scrollToBottom();
  }

  Future<void> _openHistory() async {
    if (_historyKeyboard == _HistoryKeyboard.panelOpen ||
        !HexaMotion.canOpenRoute(context)) {
      return;
    }
    FocusScope.of(context).unfocus();
    final drafts = {
      if (_draft.text.isNotEmpty || _attachments.isNotEmpty)
        _chat: _historyDraft(_draft.text, _attachments),
      for (final entry in _parkedDrafts.entries)
        entry.key: _historyDraft(
          entry.value.input.text,
          entry.value.attachments,
        ),
    };
    final sessions = [
      ...drafts.keys.where((chat) => !_history.contains(chat)),
      ..._history,
    ];
    final width = MediaQuery.sizeOf(context).width;
    Future<ChatSession?>? dismissed;
    Widget history(BuildContext routeContext) {
      dismissed ??= ModalRoute.of<ChatSession>(routeContext)?.completed;
      return _HistorySheet(
        sessions: sessions,
        drafts: drafts,
        current: _chat,
        onDelete: _deleteHistory,
      );
    }

    setState(() => _historyKeyboard = _HistoryKeyboard.panelOpen);
    ChatSession? session;
    try {
      session = await (width >= 840
          ? showMotionDialog<ChatSession>(
              context: context,
              sidePanel: true,
              builder: (context) => Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 360,
                  height: double.infinity,
                  child: Material(
                    color: Theme.of(context).colorScheme.surfaceContainerLowest,
                    borderRadius: const BorderRadius.horizontal(
                      right: Radius.circular(18),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: history(context),
                  ),
                ),
              ),
            )
          : showMotionSheet<ChatSession>(
              context: context,
              useSafeArea: true,
              builder: (context) => LayoutBuilder(
                builder: (context, constraints) => SizedBox(
                  height: constraints.maxHeight < 560
                      ? constraints.maxHeight
                      : constraints.maxHeight * 0.78,
                  child: history(context),
                ),
              ),
            ));
      await dismissed;
    } finally {
      if (mounted) {
        final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
        setState(() {
          _historyKeyboard = keyboardVisible && !_composerFocus.hasFocus
              ? _HistoryKeyboard.dismissing
              : _HistoryKeyboard.inactive;
          if (session case final selected?) _switchChat(selected);
        });
        if (session != null) _scrollToBottom();
      }
    }
  }

  _HistoryDraft _historyDraft(String text, List<DraftAttachment> attachments) =>
      (text: text.trim(), files: [for (final file in attachments) file.name]);

  Future<void> _deleteHistory(ChatSession chat) async {
    final remaining = _history.where((item) => item.id != chat.id).toList();
    setState(() => _loading = true);
    try {
      if (_historyReadable && _history.contains(chat)) {
        await widget.history.save(remaining);
      }
      if (!mounted) return;
      setState(() {
        if (_chat.id == chat.id) {
          _draft.clear();
          _attachments.clear();
          _error = null;
        }
        if (_demoChat.id == chat.id) _demoChat = ChatSession.start(true);
        if (_liveChat.id == chat.id) _liveChat = ChatSession.start(false);
        _parkedDrafts.remove(chat);
        if (chat.messages.contains(_worksheetImage?.$1)) {
          _worksheetImage = null;
        }
        if (_latestReply?.$1 == chat.id) _latestReply = null;
        _history.removeWhere((item) => item.id == chat.id);
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _composerStatus(BuildContext context, bool online) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    if (!online) return Text(_demo ? '离线演示' : '未配置 DeepSeek Key', style: style);

    const model = 'DeepSeek · ${DeepSeekClient.modelName}';
    const notice = '回答由 AI 生成，可能有错误。';
    return LayoutBuilder(
      builder: (context, constraints) {
        final combined = '$model  ·  $notice';
        final width = TextPainter.computeWidth(
          text: TextSpan(
            text: combined,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        );
        if (width <= constraints.maxWidth) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(model, style: style),
              Text('  ·  ', style: style),
              Text(notice, style: style),
            ],
          );
        }
        return Tooltip(
          message: model,
          child: Text(notice, style: style),
        );
      },
    );
  }

  @override
  void dispose() {
    _activeCancellation?.cancel();
    _offlineStructureAvailable.dispose();
    _partialAnswer.dispose();
    _draft.dispose();
    _composerFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final disabled =
        _loading || _sending || _picking || _batchCancellation != null;
    final online = !_demo && _keySaved;
    final onlineHome = online && _messages.isEmpty;
    final ready = _demo || !_keySaved
        ? const <_WorksheetRepair>[]
        : _readyCorrections(_chat);
    final renewable = <(int, String)>{
      if (online)
        for (final entry in _savedWorksheetCorrections(
          _chat,
          pendingOnly: true,
        ).entries)
          if (entry.value.materialsConfirmed &&
              entry.value.target != null &&
              _canSendCorrection(_chat, (
                sourceIndex: entry.key.$1,
                correction: entry.value,
              ), requireCurrentAttachment: false) &&
              _worksheetExpired(_chat, entry.key.$1))
            entry.key,
    };
    final window = MediaQuery.of(context);
    // History owns its keyboard. Keep the chat's resting safe area while the
    // panel is open and as its keyboard finishes dismissing.
    final chatWindow = _historyKeyboard == _HistoryKeyboard.inactive
        ? window
        : window.copyWith(
            viewInsets: window.viewInsets.copyWith(bottom: 0),
            padding: window.padding.copyWith(bottom: window.viewPadding.bottom),
          );
    final keyboardInset = chatWindow.viewInsets.bottom;
    final compactComposer = chatWindow.size.height - keyboardInset < 360;
    final waitingLabel = switch (_batchProgress) {
      (final current, final total) => '正在重算第 $current 项，共 $total 项',
      _ when _sending && _uploading => '正在上传附件',
      _ when _sending && _messages.lastOrNull?.worksheetCorrection != null =>
        '正在重算本题',
      _ when _sending && _sendingAttachments.isNotEmpty => '正在读取题目并生成回答',
      _ when _sending && _messages.lastOrNull?.role == ChatRole.user =>
        '正在生成回答',
      _ => null,
    };
    final page = Scaffold(
      bottomNavigationBar: keyboardInset == 0 ? _tabs() : null,
      appBar: AppBar(
        backgroundColor: colors.surface,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Hexa'),
            Text('有机化学助教', style: theme.textTheme.labelMedium),
          ],
        ),
        actions: [
          MotionPress(
            builder: (states) => IconButton(
              statesController: states,
              onPressed: disabled ? null : _openHistory,
              icon: const Icon(Icons.history),
              tooltip: '历史对话',
            ),
          ),
          ValueListenableBuilder(
            valueListenable: _draft,
            builder: (context, draft, _) => MotionPress(
              builder: (states) => IconButton(
                statesController: states,
                onPressed:
                    disabled ||
                        (onlineHome &&
                            draft.text.isEmpty &&
                            _attachments.isEmpty)
                    ? null
                    : _newChat,
                icon: const Icon(Icons.note_add_outlined),
                tooltip: '新对话',
              ),
            ),
          ),
          MotionPress(
            builder: (states) => IconButton(
              statesController: states,
              onPressed: disabled ? null : _openSettings,
              icon: const Icon(Icons.settings_outlined),
              tooltip: '设置',
            ),
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            children: [
              Expanded(
                child: _messages.isEmpty
                    ? _Welcome(
                        onExample: disabled ? null : _send,
                        showSetup: !online,
                        onConfigure: disabled ? null : _openSettings,
                        onRecognize: disabled
                            ? null
                            : () => _pickAttachments(structuresOnly: true),
                      )
                    : NotificationListener<ScrollStartNotification>(
                        onNotification: (notification) {
                          if (notification.depth == 0 &&
                              notification.dragDetails != null) {
                            _worksheetJump++;
                          }
                          return false;
                        },
                        child: _chatList((context, index) {
                          if (index == 0) {
                            return ValueListenableBuilder(
                              key: const ValueKey('streaming-reply'),
                              valueListenable: _partialAnswer,
                              builder: (context, text, _) => text.isEmpty
                                  ? const SizedBox.shrink()
                                  : Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        16,
                                        0,
                                        16,
                                        14,
                                      ),
                                      child: AnswerText(
                                        text: text,
                                        folded: false,
                                        streaming: true,
                                      ),
                                    ),
                            );
                          }
                          final messageIndex = _messages.length - index;
                          final message = _messages[messageIndex];
                          final question = message.role == ChatRole.user;
                          final sourceIndex =
                              !question &&
                                  message.answers.any(
                                    (answer) => answer.synthesis,
                                  )
                              ? _reviewSourceIndex(messageIndex)
                              : null;
                          final originalIndex = question || messageIndex == 0
                              ? null
                              : _messages[messageIndex - 1]
                                    .worksheetSourceIndex;
                          final readyLabels = {
                            for (final item in ready)
                              if (item.sourceIndex == sourceIndex &&
                                  (messageIndex == item.sourceIndex + 1 ||
                                      _messages[messageIndex - 1]
                                              .worksheetCorrection
                                              ?.label ==
                                          item.correction.label ||
                                      !_messages[item.sourceIndex + 1].answers
                                          .any(
                                            (answer) =>
                                                answer.label ==
                                                item.correction.label,
                                          )))
                                item.correction.label,
                            if (sourceIndex != null)
                              for (final answer in message.answers)
                                if (renewable.contains((
                                  sourceIndex,
                                  answer.label,
                                )))
                                  answer.label,
                          };
                          final latest =
                              _latestReply == (_chat.id, messageIndex);
                          if (latest) _latestReply = null;
                          final pendingAttachments =
                              question &&
                              _sending &&
                              messageIndex == _messages.length - 1 &&
                              message.attachments.isEmpty;
                          final tags = [
                            for (final (index, file)
                                in message.attachments.indexed)
                              _AttachmentTag(
                                name: file.name,
                                isImage: file.isImage,
                                expired:
                                    (_chat.worksheetAttachmentRenewals[(
                                              messageIndex,
                                              index,
                                            )] ??
                                            file)
                                        .expiredAt(DateTime.now()),
                              ),
                            if (pendingAttachments)
                              for (final file in _sendingAttachments)
                                _AttachmentTag(
                                  name: file.name,
                                  isImage: file.isImage,
                                ),
                          ];
                          final annotate =
                              !question &&
                              messageIndex > 0 &&
                              _requestsFunctionalGroupLabels(
                                _messages[messageIndex - 1].text,
                              );
                          return Align(
                            key: ValueKey(messageIndex),
                            alignment: question
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: MotionEntrance(
                              enabled: latest,
                              child: Container(
                                constraints: BoxConstraints(
                                  maxWidth: question ? 500 : 640,
                                ),
                                margin: EdgeInsets.fromLTRB(
                                  question ? 36 : 0,
                                  0,
                                  0,
                                  14,
                                ),
                                padding: EdgeInsets.symmetric(
                                  horizontal: question ? 16 : 0,
                                  vertical: 14,
                                ),
                                decoration: BoxDecoration(
                                  color: question
                                      ? colors.primaryContainer
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: question
                                    ? Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          if (tags.isNotEmpty)
                                            Wrap(spacing: 6, children: tags),
                                          SelectableText(
                                            message.text,
                                            style: theme.textTheme.bodyLarge
                                                ?.copyWith(
                                                  height: 1.5,
                                                  color:
                                                      colors.onPrimaryContainer,
                                                ),
                                          ),
                                        ],
                                      )
                                    : _AssistantReply(
                                        message: message,
                                        drawMolecules: widget.drawMolecules,
                                        drawRouteMolecules:
                                            widget.drawRouteMolecules ??
                                            widget.drawMolecules,
                                        annotate: annotate,
                                        onEditStructure: disabled
                                            ? null
                                            : () => _editStructure(message),
                                        showReviewUpload: sourceIndex != null,
                                        repairProgress: sourceIndex == null
                                            ? null
                                            : (answer) => _worksheetProgress(
                                                sourceIndex,
                                                messageIndex,
                                                answer,
                                              ),
                                        historyKey: PageStorageKey((
                                          _chat.id,
                                          messageIndex,
                                        )),
                                        onOpenResult: _jumpToWorksheetAnswer,
                                        onNavigateToAnswer: (label) =>
                                            _jumpToWorksheetAnswer(
                                              messageIndex,
                                              label,
                                            ),
                                        resultHeading: (label) =>
                                            _worksheetHeadings.putIfAbsent((
                                              messageIndex,
                                              label,
                                            ), GlobalKey.new),
                                        readyLabels: readyLabels,
                                        onRecalculate:
                                            disabled || sourceIndex == null
                                            ? null
                                            : (label) => _recalculateSaved(
                                                selected: (sourceIndex, label),
                                              ),
                                        batchCount:
                                            sourceIndex != null &&
                                                messageIndex == sourceIndex + 1
                                            ? ready.length
                                            : 0,
                                        onRecalculateBatch: disabled
                                            ? null
                                            : _recalculateSaved,
                                        reviewCandidatesFor: sourceIndex == null
                                            ? null
                                            : (answer) => _worksheetCandidates(
                                                _chat,
                                                sourceIndex,
                                                answer.label,
                                              ),
                                        onCorrectRoute:
                                            sourceIndex == null ||
                                                disabled ||
                                                _demo
                                            ? null
                                            : (answer) => _editWorksheet(
                                                sourceIndex,
                                                answer,
                                              ),
                                        onReviewUpload:
                                            sourceIndex == null ||
                                                disabled ||
                                                _demo ||
                                                !_keySaved
                                            ? null
                                            : (answer) => _pickReviewPhoto(
                                                sourceIndex,
                                                answer,
                                              ),
                                        onOpenOriginal: originalIndex == null
                                            ? null
                                            : (answer) =>
                                                  _openOriginalWorksheet(
                                                    originalIndex,
                                                    answer.label,
                                                  ),
                                      ),
                              ),
                            ),
                          );
                        }),
                      ),
              ),
              MotionSize(
                child: Column(
                  children: [
                    if (_hasNewReply)
                      TextButton.icon(
                        onPressed: _viewNewReply,
                        icon: const Icon(Icons.south),
                        label: const Text('查看新回复'),
                      ),
                    if (waitingLabel != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                        child: MotionStatus(waitingLabel, waiting: true),
                      ),
                    if (_error case final error?)
                      Semantics(
                        liveRegion: true,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                          child: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            children: [
                              Text(
                                error,
                                style: TextStyle(
                                  color: error.startsWith('已停止')
                                      ? colors.onSurfaceVariant
                                      : colors.error,
                                ),
                              ),
                              if (!_keySaved && !_demo)
                                TextButton(
                                  onPressed: disabled ? null : _openSettings,
                                  child: const Text('配置 DeepSeek'),
                                )
                              else if (_retryDraft)
                                TextButton(
                                  onPressed: disabled
                                      ? null
                                      : () => _send(_draft.text),
                                  child: const Text('重新发送'),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (keyboardInset == 0) _composerStatus(context, online),
                    const SizedBox(height: 4),
                    if (!_sending && _attachments.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: compactComposer ? 44 : 88,
                          ),
                          child: SingleChildScrollView(
                            primary: false,
                            child: Wrap(
                              spacing: 6,
                              children: [
                                for (final file in _attachments)
                                  _AttachmentTag(
                                    name: file.name,
                                    isImage: file.isImage,
                                    draft: file,
                                    onPreview: disabled || !file.isImage
                                        ? null
                                        : () => _previewDraftImage(file),
                                    onRemove: disabled
                                        ? null
                                        : () => setState(
                                            () => _attachments.remove(file),
                                          ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        MotionPress(
                          builder: (states) => IconButton(
                            statesController: states,
                            tooltip: '添加附件',
                            onPressed: disabled
                                ? null
                                : () => _pickAttachments(),
                            icon: const Icon(Icons.attach_file),
                          ),
                        ),
                        Expanded(
                          child: TextField(
                            controller: _draft,
                            focusNode: _composerFocus,
                            enabled: !disabled,
                            minLines: 1,
                            maxLines: compactComposer ? 2 : 4,
                            maxLength: 4000,
                            decoration: InputDecoration(
                              hintText: '输入有机化学问题',
                              counterText: '',
                              fillColor: HexaMotion.focusFill(context),
                              enabledBorder: onlineHome
                                  ? OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(16),
                                      borderSide: BorderSide(
                                        color: colors.onSurfaceVariant,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ValueListenableBuilder(
                          valueListenable: _draft,
                          builder: (context, draft, _) => MotionPress(
                            builder: (states) => IconButton.filled(
                              statesController: states,
                              tooltip: _activeCancellation == null
                                  ? '发送'
                                  : '停止请求',
                              onPressed:
                                  _activeCancellation?.cancel ??
                                  (disabled ||
                                          (draft.text.trim().isEmpty &&
                                              _attachments.isEmpty)
                                      ? null
                                      : () => _send(draft.text)),
                              icon: MotionIcon(
                                _activeCancellation == null
                                    ? Icons.arrow_upward
                                    : Icons.stop,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return IndexedStack(
      index: _tab,
      sizing: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: _tab != 0,
          child: TickerMode(
            enabled: _tab == 0,
            child: MediaQuery(data: chatWindow, child: page),
          ),
        ),
        if (_openedSketch)
          ExcludeFocus(
            excluding: _tab != 1,
            child: TickerMode(
              enabled: _tab == 1,
              child: SketchPage(
                draw: widget.drawMolecules,
                bottomNavigationBar: _tabs(),
                onQuestion: disabled
                    ? null
                    : (smiles, role) {
                        _useRecognizedStructure(smiles, role: role);
                        _selectTab(0);
                      },
              ),
            ),
          ),
      ],
    );
  }
}

enum _WorksheetProgressState {
  draft,
  needsReview,
  awaitingRecalculation,
  recalculating,
  recalculationNeedsReview,
  recalculated,
  superseded,
}

class _WorksheetProgress {
  const _WorksheetProgress(
    this.label,
    this.icon,
    this.state, {
    this.resultIndex,
    this.reviewAnswer,
    this.confirmedMaterials = false,
    this.confirmedTarget = false,
  });

  final String label;
  final IconData icon;
  final _WorksheetProgressState state;
  final int? resultIndex;
  final QuestionAnswer? reviewAnswer;
  final bool confirmedMaterials;
  final bool confirmedTarget;

  bool get superseded => state == _WorksheetProgressState.superseded;
}

class _AssistantReply extends StatelessWidget {
  const _AssistantReply({
    required this.message,
    required this.drawMolecules,
    required this.drawRouteMolecules,
    required this.annotate,
    required this.showReviewUpload,
    this.onEditStructure,
    this.onReviewUpload,
    this.onCorrectRoute,
    this.repairProgress,
    this.reviewCandidatesFor,
    this.onOpenOriginal,
    this.historyKey,
    this.onOpenResult,
    this.onNavigateToAnswer,
    this.resultHeading,
    this.readyLabels = const {},
    this.onRecalculate,
    this.batchCount = 0,
    this.onRecalculateBatch,
  });

  final ChatMessage message;
  final DrawMolecules drawMolecules;
  final DrawMolecules drawRouteMolecules;
  final bool annotate;
  final bool showReviewUpload;
  final VoidCallback? onEditStructure;
  final ValueChanged<QuestionAnswer>? onReviewUpload;
  final ValueChanged<QuestionAnswer>? onCorrectRoute;
  final _WorksheetProgress? Function(QuestionAnswer)? repairProgress;
  final WorksheetCandidates? Function(QuestionAnswer)? reviewCandidatesFor;
  final ValueChanged<QuestionAnswer>? onOpenOriginal;
  final PageStorageKey<Object>? historyKey;
  final void Function(int, String)? onOpenResult;
  final ValueChanged<String>? onNavigateToAnswer;
  final GlobalKey Function(String)? resultHeading;
  final Set<String> readyLabels;
  final ValueChanged<String>? onRecalculate;
  final int batchCount;
  final VoidCallback? onRecalculateBatch;

  Iterable<Widget> _content(
    String text,
    SynthesisRoute? route,
    List<MoleculeStructure> molecules, {
    List<String?> blankNotes = const [],
  }) sync* {
    if (route != null) {
      yield SynthesisRouteView(
        route: route,
        drawMolecules: drawRouteMolecules,
        annotate: annotate,
      );
      if (text.isNotEmpty) yield const SizedBox(height: 8);
    } else if (molecules.isNotEmpty) {
      yield MoleculeStructureView(
        molecules: molecules,
        drawMolecules: drawMolecules,
        annotate: annotate,
      );
    }
    for (final (index, note) in blankNotes.indexed) {
      yield Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text('第 ${index + 1} 空 · ${note ?? '结构已核对'}'),
      );
    }
    if (text.isNotEmpty) {
      yield AnswerText(
        text: text,
        folded: route != null || molecules.isNotEmpty,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final allAnswers = [
      for (final answer in message.answers)
        (answer, repairProgress?.call(answer)),
    ];
    final completed = [
      for (final (answer, progress) in allAnswers)
        if (progress?.superseded == true) (answer, progress!.resultIndex!),
    ];
    final firstResult = completed.isEmpty
        ? null
        : completed.reduce((first, next) => next.$2 < first.$2 ? next : first);
    final answers = [
      for (final entry in allAnswers)
        if (entry.$2?.superseded != true) entry,
    ];
    final firstReady = answers
        .where((entry) => readyLabels.contains(entry.$1.label))
        .firstOrNull
        ?.$1
        .label;
    final pending = answers
        .where(
          (entry) => switch (entry.$2?.state) {
            _WorksheetProgressState.draft ||
            _WorksheetProgressState.needsReview ||
            _WorksheetProgressState.awaitingRecalculation ||
            _WorksheetProgressState.recalculating ||
            _WorksheetProgressState.recalculationNeedsReview => true,
            _ => entry.$1.needsRouteReview,
          },
        )
        .length;
    final text = completed.isEmpty
        ? [
            if (message.text.isNotEmpty) message.text,
            if (message.batchIncomplete &&
                !message.text.contains(worksheetIncompleteNotice))
              worksheetIncompleteNotice,
          ].join('\n\n')
        : message.text
              .split('\n\n')
              .where((part) => part.trim() != worksheetIncompleteNotice)
              .join('\n\n');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ..._content(
          message.legacyStructureReading ? '' : text,
          message.route,
          message.molecules,
        ),
        if (message.legacyStructureReading) ...[
          if (message.text.isNotEmpty)
            Semantics(liveRegion: true, child: Text(message.text)),
          if (message.molecules.singleOrNull?.smiles case final String smiles)
            SelectableText(
              smiles,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: hexaSmilesFont,
              ),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.tonal(
              onPressed: onEditStructure,
              child: Text(message.molecules.isEmpty ? '手动输入 SMILES' : '核对结构'),
            ),
          ),
        ],
        if (firstResult case (final answer, final replyIndex))
          _WorksheetResultSummary(
            key: historyKey,
            pending: pending,
            onOpenResult: () => onOpenResult!(replyIndex, answer.label),
            navigation: answers.length > 1
                ? _questionNavigation(context, answers, compact: true)
                : null,
            entries: [
              for (final (answer, replyIndex) in completed)
                (
                  label: answer.label,
                  open: () => onOpenResult!(replyIndex, answer.label),
                  content: (context) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (answer.needsRouteReview)
                        _worksheetStatusCard(
                          context,
                          answer,
                          null,
                          historical: true,
                        )
                      else ...[
                        if (answer.routeNote.isNotEmpty) Text(answer.routeNote),
                        ..._content(
                          answer.text,
                          answer.route,
                          answer.molecules,
                          blankNotes: answer.blankNotes,
                        ),
                        if (answer.electronArrows.isNotEmpty)
                          _ElectronTransfers(arrows: answer.electronArrows),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        if (answers.length > 1 && firstResult == null)
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: _questionNavigation(context, answers),
            ),
          ),
        for (final (index, (answer, progress)) in answers.indexed) ...[
          if (index > 0 || (firstResult == null && text.isNotEmpty))
            const Divider(height: 24)
          else if (firstResult != null)
            const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(
              key: resultHeading?.call(answer.label),
              container: true,
              header: true,
              child: Text(answer.label, style: theme.textTheme.titleMedium),
            ),
          ),
          if (progress != null &&
              progress.state != _WorksheetProgressState.awaitingRecalculation &&
              progress.state != _WorksheetProgressState.recalculating &&
              progress.state !=
                  _WorksheetProgressState.recalculationNeedsReview)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Chip(
                visualDensity: VisualDensity.compact,
                avatar: Icon(progress.icon, size: 17),
                label: Text(progress.label),
              ),
            ),
          if (progress?.state == _WorksheetProgressState.awaitingRecalculation)
            _worksheetStatusCard(
              context,
              answer,
              progress,
              recalculation: _recalculationActions(answer.label, firstReady),
            )
          else if (progress?.state == _WorksheetProgressState.recalculating)
            Semantics(
              liveRegion: true,
              child: Text(progress!.label, style: theme.textTheme.bodyMedium),
            )
          else if (progress?.state ==
                  _WorksheetProgressState.recalculationNeedsReview &&
              progress?.reviewAnswer == null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () =>
                    onOpenResult?.call(progress!.resultIndex!, answer.label),
                icon: const Icon(Icons.arrow_forward),
                label: const Text('查看最近重算结果'),
              ),
            )
          else if (progress?.reviewAnswer case final review?)
            _worksheetStatusCard(
              context,
              review,
              progress,
              recalculation: _recalculationActions(
                answer.label,
                firstReady,
                retry: true,
              ),
            )
          else ...[
            if (answer.needsRouteReview)
              _worksheetStatusCard(
                context,
                answer,
                progress,
                recalculation: _recalculationActions(answer.label, firstReady),
              )
            else if (answer.routeNote.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  answer.routeNote,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            if (!answer.needsRouteReview) ...[
              ..._content(
                answer.text,
                answer.route,
                answer.molecules,
                blankNotes: answer.blankNotes,
              ),
              if (answer.electronArrows.isNotEmpty)
                _ElectronTransfers(arrows: answer.electronArrows),
              ..._recalculationActions(answer.label, firstReady),
            ],
          ],
          if (onOpenOriginal case final open?)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => open(answer),
                icon: const Icon(Icons.article_outlined),
                label: const Text('查看原题记录'),
              ),
            ),
          if (showReviewUpload &&
              answer.hasDrawableRoute &&
              progress?.state !=
                  _WorksheetProgressState.awaitingRecalculation &&
              progress?.state != _WorksheetProgressState.recalculating &&
              progress?.reviewAnswer == null &&
              onCorrectRoute != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => onCorrectRoute!(answer),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('修正结构'),
              ),
            ),
        ],
      ],
    );
  }

  Widget _questionNavigation(
    BuildContext context,
    List<(QuestionAnswer, _WorksheetProgress?)> answers, {
    bool compact = false,
  }) {
    final theme = Theme.of(context);
    return PopupMenuButton<String>(
      tooltip: compact ? '题目导航' : '跳转到题目',
      position: PopupMenuPosition.under,
      popUpAnimationStyle: HexaMotion.menuStyle(context),
      onSelected: onNavigateToAnswer,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      icon: compact ? const Icon(Icons.list_alt_outlined) : null,
      itemBuilder: (_) => [
        for (final (answer, progress) in answers)
          PopupMenuItem(
            value: answer.label,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(answer.label),
                  if (progress?.label ??
                          (answer.needsRouteReview ? '待核对' : null)
                      case final status?)
                    Text(
                      status,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
      child: compact
          ? null
          : Ink(
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.list_alt_outlined, size: 18),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text('题目导航', style: theme.textTheme.titleSmall),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.expand_more, size: 18),
                  ],
                ),
              ),
            ),
    );
  }

  List<Widget> _recalculationActions(
    String label,
    String? firstReady, {
    bool retry = false,
  }) => [
    if (readyLabels.contains(label))
      FilledButton.tonalIcon(
        onPressed: onRecalculate == null ? null : () => onRecalculate!(label),
        icon: const Icon(Icons.refresh),
        label: Text(retry ? '使用已确认结构重试' : '发送修正并重算'),
      ),
    if (batchCount > 1 && label == firstReady)
      TextButton(
        onPressed: onRecalculateBatch,
        child: Text('重算已保存的 $batchCount 项'),
      ),
  ];

  Widget _worksheetStatusCard(
    BuildContext context,
    QuestionAnswer answer,
    _WorksheetProgress? progress, {
    bool historical = false,
    List<Widget> recalculation = const [],
  }) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final state = progress?.state;
    final ready = state == _WorksheetProgressState.awaitingRecalculation;
    final confirmedMaterials = progress?.confirmedMaterials == true;
    final confirmedTarget = progress?.confirmedTarget == true;
    final confirmed = confirmedMaterials && confirmedTarget;
    final candidates = ready || confirmed
        ? null
        : (historical ? null : reviewCandidatesFor?.call(answer)) ??
              answer.reviewCandidates;
    final color = switch ((ready, dark)) {
      (true, false) => const Color(0xffe4f4e7),
      (true, true) => const Color(0xff1d352a),
      (false, false) => const Color(0xfffff0d4),
      (false, true) => const Color(0xff392910),
    };
    final title = switch (state) {
      _WorksheetProgressState.awaitingRecalculation => '结构核对完成',
      _WorksheetProgressState.recalculationNeedsReview => '本次未生成通过核验的路线',
      _ => historical ? '当时的核对提示' : '路线待核对',
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: historical ? Colors.transparent : color,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: historical
            ? const EdgeInsets.only(bottom: 12)
            : const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (ready)
              Row(
                children: [
                  Icon(
                    Icons.check_circle_outline,
                    size: 18,
                    color: theme.colorScheme.tertiary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(title, style: theme.textTheme.titleSmall),
                  ),
                ],
              )
            else
              Text(
                title,
                style: historical
                    ? theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      )
                    : theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
              ),
            const SizedBox(height: 8),
            if (ready)
              Text('题设原料和目标产物均已确认，等待重算合成路线。', style: theme.textTheme.bodyMedium)
            else
              _WorksheetReviewNote(
                key: ValueKey(answer.routeNote),
                text: answer.routeNote,
              ),
            if (confirmed) ...[
              const SizedBox(height: 6),
              Text('题设原料和目标产物已确认。', style: theme.textTheme.bodySmall),
            ],
            if (candidates != null)
              _candidateStructures(
                context,
                answer.label,
                WorksheetCandidates(
                  materials: confirmedMaterials
                      ? const []
                      : candidates.materials,
                  target: confirmedTarget ? null : candidates.target,
                  materialConstraint: candidates.materialConstraint,
                ),
              ),
            if (showReviewUpload && !historical) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ...recalculation,
                  MotionPress(
                    builder: (states) => TextButton.icon(
                      statesController: states,
                      onPressed: onCorrectRoute == null
                          ? null
                          : () => onCorrectRoute!(answer),
                      icon: const Icon(Icons.edit_outlined),
                      label: Text(confirmed ? '编辑已确认结构' : '修正结构'),
                    ),
                  ),
                  if (!ready && !confirmed)
                    MotionPress(
                      builder: (states) => TextButton.icon(
                        statesController: states,
                        onPressed: onReviewUpload == null
                            ? null
                            : () => onReviewUpload!(answer),
                        icon: const Icon(Icons.add_photo_alternate_outlined),
                        label: const Text('补传近照'),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _candidateStructures(
    BuildContext context,
    String answerLabel,
    WorksheetCandidates candidates,
  ) {
    final entries = [
      for (final (index, item) in candidates.materials.indexed)
        (candidates.materials.length == 1 ? '起始物' : '原料 ${index + 1}', item),
      if (candidates.target case final target?) ('目标产物', target),
    ];
    if (entries.isEmpty && candidates.materialConstraint == null) {
      return const SizedBox.shrink();
    }
    final drawings = [
      for (final (_, item) in entries)
        if (item.smiles != null) item,
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (candidates.materialConstraint case final constraint?) ...[
            Text('选料限制', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            Text(constraint, style: Theme.of(context).textTheme.bodyMedium),
            if (entries.isNotEmpty) const SizedBox(height: 14),
          ],
          if (entries.isNotEmpty) ...[
            Text(
              '当前识别候选 · 待人工确认',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
          ],
          for (final (label, item) in entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '$label · ',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (label != item.name)
                      TextSpan(
                        text:
                            '${item.name}${item.smiles == null ? '（结构未读出）' : ''}',
                      )
                    else
                      TextSpan(
                        text: item.smiles ?? '结构未读出',
                        style: item.smiles == null
                            ? null
                            : const TextStyle(fontFamily: hexaSmilesFont),
                      ),
                  ],
                ),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          if (drawings.isNotEmpty) ...[
            const Divider(height: 24),
            MotionDisclosure(
              key: PageStorageKey((
                historyKey?.value,
                answerLabel,
                'candidates',
              )),
              title: '查看候选结构',
              inline: true,
              body: MoleculeStructureView(
                molecules: drawings,
                drawMolecules: drawMolecules,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _WorksheetResultSummary extends StatefulWidget {
  const _WorksheetResultSummary({
    super.key,
    required this.pending,
    required this.onOpenResult,
    required this.entries,
    this.navigation,
  });

  final int pending;
  final VoidCallback onOpenResult;
  final Widget? navigation;
  final List<({String label, VoidCallback open, WidgetBuilder content})>
  entries;

  @override
  State<_WorksheetResultSummary> createState() =>
      _WorksheetResultSummaryState();
}

class _WorksheetResultSummaryState extends State<_WorksheetResultSummary> {
  static const _cardPadding = EdgeInsets.fromLTRB(16, 14, 16, 8);

  final _anchor = WorksheetDisclosureAnchor();
  final _recordStorage = PageStorageBucket();
  bool? _storedExpanded;

  bool get _expanded => _storedExpanded ?? false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _storedExpanded ??=
        PageStorage.maybeOf(context)?.readState(context) as bool? ?? false;
  }

  void _toggleHistory() {
    final opening = !_expanded;
    _anchor.begin(context, opening: opening);
    setState(() => _storedExpanded = opening);
    PageStorage.maybeOf(context)?.writeState(context, opening);
  }

  void _openResult(VoidCallback open) {
    _anchor.cancel();
    open();
  }

  @override
  void dispose() {
    _anchor.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: _cardPadding,
        child: MotionDisclosureTransition(
          expanded: _expanded,
          maintainState: false,
          body: Builder(builder: _buildHistoryBody),
          builder: (context, progress, body) {
            _anchor.update(
              progress,
              heightOutsideHeader: _cardPadding.vertical,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [_buildHeader(context, progress), ?body],
            );
          },
        ),
      ),
    );
    return _anchor.track(card);
  }

  Widget _buildHeader(BuildContext context, double progress) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      key: _anchor.headerKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                Icons.check_circle_outline,
                size: 20,
                color: colors.tertiary,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${widget.entries.length} 个目标已重算',
                    style: theme.textTheme.titleSmall,
                  ),
                  if (widget.pending > 0) ...[
                    const SizedBox(height: 2),
                    Text(
                      '${widget.pending} 个待处理',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            ?widget.navigation,
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.tonalIcon(
              onPressed: () => _openResult(widget.onOpenResult),
              iconAlignment: IconAlignment.end,
              icon: const Icon(Icons.arrow_forward, size: 18),
              label: const Text('查看最新答案'),
            ),
            Semantics(
              expanded: _expanded,
              child: TextButton.icon(
                onPressed: _toggleHistory,
                iconAlignment: IconAlignment.end,
                style: TextButton.styleFrom(
                  foregroundColor: colors.onSurfaceVariant,
                ),
                icon: MotionDisclosureChevron(progress, size: 18),
                label: Text(_expanded ? '收起原题记录' : '展开原题记录'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildHistoryBody(BuildContext context) {
    final dividerColor = Theme.of(context).colorScheme.outlineVariant;
    return PageStorage(
      bucket: _recordStorage,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final entry in widget.entries) ...[
              Divider(height: 16, color: dividerColor),
              Semantics(
                hint: '查看最新答案',
                child: TextButton(
                  onPressed: () => _openResult(entry.open),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  child: Row(
                    children: [
                      Expanded(child: Text(entry.label)),
                      const SizedBox(width: 8),
                      const Icon(Icons.arrow_forward, size: 18),
                    ],
                  ),
                ),
              ),
              KeyedSubtree(
                key: PageStorageKey(entry.label),
                child: entry.content(context),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ElectronTransfers extends StatelessWidget {
  const _ElectronTransfers({required this.arrows});

  final List<ElectronArrow> arrows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card.filled(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('电子转移', style: theme.textTheme.titleSmall),
            for (final arrow in arrows)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  label: '电子从${arrow.from}移向${arrow.to}',
                  excludeSemantics: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: Text(arrow.from)),
                      const SizedBox(width: 6),
                      CustomPaint(
                        size: const Size(30, 22),
                        painter: _ElectronArrowPainter(
                          theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(child: Text(arrow.to)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ElectronArrowPainter extends CustomPainter {
  const _ElectronArrowPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    canvas.drawPath(
      Path()
        ..moveTo(2, 17)
        ..cubicTo(7, 3, 21, 3, 27, 16)
        ..moveTo(26, 9)
        ..lineTo(27, 16)
        ..lineTo(20, 14),
      paint,
    );
  }

  @override
  bool shouldRepaint(_ElectronArrowPainter oldDelegate) =>
      color != oldDelegate.color;
}

class _WorksheetReviewNote extends StatefulWidget {
  const _WorksheetReviewNote({super.key, required this.text});

  final String text;

  @override
  State<_WorksheetReviewNote> createState() => _WorksheetReviewNoteState();
}

class _WorksheetReviewNoteState extends State<_WorksheetReviewNote> {
  static const _previewLines = 4;
  final _anchor = WorksheetDisclosureAnchor();
  bool _expanded = false;

  void _toggle() {
    _anchor.begin(context, opening: !_expanded);
    setState(() => _expanded = !_expanded);
  }

  @override
  void dispose() {
    _anchor.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.6);
    return LayoutBuilder(
      builder: (context, constraints) {
        final defaults = DefaultTextStyle.of(context);
        final text = Text(widget.text, style: style);
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: defaults.style.merge(style)),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
          textWidthBasis: defaults.textWidthBasis,
          textHeightBehavior:
              defaults.textHeightBehavior ??
              DefaultTextHeightBehavior.maybeOf(context),
          maxLines: _previewLines,
          ellipsis: '…',
        )..layout(maxWidth: constraints.maxWidth);
        if (!painter.didExceedMaxLines) {
          painter.dispose();
          return text;
        }
        final previewHeight = painter.height;
        painter
          ..maxLines = null
          ..ellipsis = null
          ..layout(maxWidth: constraints.maxWidth);
        final previewFraction = previewHeight / painter.height;
        painter.dispose();
        return _anchor.track(
          MotionDisclosureTransition(
            expanded: _expanded,
            body: text,
            preview: Text(
              widget.text,
              style: style,
              maxLines: _previewLines,
              overflow: TextOverflow.ellipsis,
            ),
            previewFraction: previewFraction,
            builder: (context, progress, body) {
              _anchor.update(progress, heightOutsideHeader: previewHeight);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Semantics(
                      key: _anchor.headerKey,
                      expanded: _expanded,
                      child: TextButton.icon(
                        onPressed: _toggle,
                        iconAlignment: IconAlignment.end,
                        icon: MotionDisclosureChevron(progress, size: 18),
                        label: Text(_expanded ? '收起说明' : '展开完整说明'),
                      ),
                    ),
                  ),
                  ?body,
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _AttachmentTag extends StatelessWidget {
  const _AttachmentTag({
    required this.name,
    required this.isImage,
    this.expired = false,
    this.draft,
    this.onPreview,
    this.onRemove,
  });

  final String name;
  final bool isImage;
  final bool expired;
  final DraftAttachment? draft;
  final VoidCallback? onPreview;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final label = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 190),
      child: Text(
        expired ? '$name（已过期）' : name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
    final fallback = Icon(
      isImage ? Icons.photo_outlined : Icons.description_outlined,
      size: 16,
    );
    final thumbnail = draft?.thumbnail;
    final icon = thumbnail != null
        ? FutureBuilder<Uint8List?>(
            future: thumbnail,
            builder: (context, snapshot) {
              final bytes = snapshot.data;
              if (bytes == null) return fallback;
              return ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.memory(
                  bytes,
                  width: 24,
                  height: 24,
                  fit: BoxFit.contain,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => fallback,
                ),
              );
            },
          )
        : fallback;
    return onRemove == null
        ? Chip(avatar: icon, label: label)
        : InputChip(
            avatar: icon,
            label: label,
            onPressed: onPreview,
            deleteButtonTooltipMessage: '移除 $name',
            onDeleted: onRemove,
          );
  }
}

class _MenuSection extends StatelessWidget {
  const _MenuSection(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
    child: Semantics(
      header: true,
      child: Text(label, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}

class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.onExample,
    required this.showSetup,
    required this.onConfigure,
    required this.onRecognize,
  });

  final ValueChanged<String>? onExample;
  final bool showSetup;
  final VoidCallback? onConfigure;
  final VoidCallback? onRecognize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = colors.brightness == Brightness.dark
        ? colors.primary
        : const Color(0xff4c5d91);
    final button = OutlinedButton.styleFrom(
      foregroundColor: accent,
      minimumSize: const Size(48, 40),
      side: BorderSide(color: colors.outline),
      shape: const StadiumBorder(),
    );
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 24),
              Icon(Icons.science_outlined, size: 32, color: accent),
              const SizedBox(height: 14),
              Text(
                '一起推导反应机理',
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                showSetup ? '用例题体验结构式、合成路线和机理。' : '从结构、机理或立体化学问题开始。',
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 20),
              for (final (index, example) in [
                _moleculeExample,
                _routeExample,
                _example,
              ].indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: MotionEntrance(
                    delay: HexaMotion.stagger * index,
                    distance: 5,
                    child: MotionPress(
                      builder: (states) => OutlinedButton.icon(
                        statesController: states,
                        style: button,
                        onPressed: onExample == null
                            ? null
                            : () => onExample!(example),
                        icon: const Icon(Icons.arrow_outward),
                        label: Text(example),
                      ),
                    ),
                  ),
                ),
              if (showSetup) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: onConfigure,
                      icon: const Icon(Icons.settings_outlined),
                      label: const Text('配置 DeepSeek'),
                    ),
                    OutlinedButton.icon(
                      onPressed: onRecognize,
                      icon: const Icon(Icons.document_scanner_outlined),
                      label: const Text('识别分子'),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}

typedef _HistoryDraft = ({String text, List<String> files});

class _HistorySheet extends StatefulWidget {
  const _HistorySheet({
    required this.sessions,
    required this.drafts,
    required this.current,
    required this.onDelete,
  });

  final List<ChatSession> sessions;
  final Map<ChatSession, _HistoryDraft> drafts;
  final ChatSession current;
  final Future<void> Function(ChatSession) onDelete;

  @override
  State<_HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends State<_HistorySheet>
    with SingleTickerProviderStateMixin {
  final _search = TextEditingController();
  final _results = ScrollController();
  late final _sessions = [...widget.sessions];
  late final _removal = AnimationController(
    vsync: this,
    duration: HexaMotion.removal,
    value: 1,
  );
  late final _removalProgress = _removal.drive(
    CurveTween(curve: HexaMotion.reverseDepart),
  );
  ChatSession? _removing;
  bool _deleting = false;
  bool _confirmingDeletion = false;
  bool _deleteFailed = false;

  String _title(ChatSession chat) {
    if (chat.messages.isNotEmpty) return chat.title;
    final draft = widget.drafts[chat];
    return draft != null && draft.text.isNotEmpty
        ? draft.text
        : draft?.files.firstOrNull ?? '未发送草稿';
  }

  bool _matches(ChatSession chat, String query) {
    bool contains(String value) => value.toLowerCase().contains(query);
    final draft = widget.drafts[chat];
    return (draft != null &&
            (contains(draft.text) || draft.files.any(contains))) ||
        chat.messages.any(
          (message) =>
              message.role == ChatRole.user &&
              (contains(message.text) ||
                  message.attachments.any((file) => contains(file.name))),
        );
  }

  void _updateSearch() {
    if (_results.hasClients) _results.jumpTo(0);
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = HexaMotion.reduced(context);
    if (_removal.isAnimating && reduced) {
      _removal.stop(canceled: false);
      _removal.value = 0;
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _results.dispose();
    _removal.dispose();
    super.dispose();
  }

  Future<void> _confirmDeletion(ChatSession chat) async {
    if (_confirmingDeletion || _deleting) return;
    _confirmingDeletion = true;
    try {
      await _deleteIfConfirmed(chat);
    } finally {
      _confirmingDeletion = false;
    }
  }

  Future<void> _deleteIfConfirmed(ChatSession chat) async {
    final confirmed = await showMotionDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这条对话？'),
        content: Text(
          widget.drafts.containsKey(chat)
              ? '${_title(chat)}\n\n此对话的未发送文字和附件也会删除。'
              : _title(chat),
          maxLines: 6,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      _deleting = true;
      _deleteFailed = false;
    });
    try {
      await widget.onDelete(chat);
      if (!mounted) return;
      if (!HexaMotion.reduced(context)) {
        setState(() => _removing = chat);
        await _removal.reverse(from: 1).orCancel;
        if (!mounted) return;
      }
      _sessions.remove(chat);
    } on TickerCanceled {
      return;
    } catch (_) {
      if (mounted) setState(() => _deleteFailed = true);
    } finally {
      if (mounted) {
        setState(() {
          _removing = null;
          _deleting = false;
        });
      }
    }
  }

  Widget _row(ChatSession chat, {required bool active}) {
    final date = MaterialLocalizations.of(context)
        .formatCompactDate(chat.updatedAt);
    return ListTile(
      title: Text(_title(chat), maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (identical(chat, widget.current)) '当前会话',
          if (widget.drafts.containsKey(chat)) '有未发送草稿',
          chat.demo ? '离线演示' : 'DeepSeek',
          date,
        ].join(' · '),
      ),
      trailing: PopupMenuButton<bool>(
        tooltip: '对话操作',
        enabled: active,
        popUpAnimationStyle: HexaMotion.menuStyle(context),
        onSelected: (_) => _confirmDeletion(chat),
        itemBuilder: (context) => const [
          PopupMenuItem(value: true, child: Text('删除对话')),
        ],
      ),
      onTap: active ? () => Navigator.pop(context, chat) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = _search.text.trim().toLowerCase();
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final matches = query.isEmpty
        ? _sessions
        : _sessions.where((session) => _matches(session, query)).toList();
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
            child: Semantics(
              header: true,
              child: Text('历史对话', style: theme.textTheme.titleLarge),
            ),
          ),
          if (_sessions.isNotEmpty)
            Padding(
              key: const ValueKey('history-search'),
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                onChanged: (_) => _updateSearch(),
                onSubmitted: (_) => FocusScope.of(context).unfocus(),
                decoration: InputDecoration(
                  hintText: '搜索提问或文件名',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _search.clear();
                            _updateSearch();
                          },
                        ),
                ),
              ),
            ),
          MotionSize(
            child: Column(
              children: [
                if (_deleting) const MotionProgress('正在删除对话'),
                if (_deleteFailed)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        '无法删除对话，请重试。',
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            // Let the platform insets resize the results in place so both the
            // sheet's edge and its search field stay anchored during IME motion.
            child: Padding(
              padding: EdgeInsets.only(bottom: keyboardInset),
              child: matches.isEmpty
                  ? Align(
                      alignment: AlignmentDirectional.topStart,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _sessions.isEmpty ? '暂无历史对话' : '未找到匹配的对话',
                          ),
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: _results,
                      itemCount: matches.length,
                      findChildIndexCallback: (key) {
                        final index = matches.indexWhere(
                          (chat) => ValueKey(chat.id) == key,
                        );
                        return index < 0 ? null : index;
                      },
                      itemBuilder: (context, index) {
                        final chat = matches[index];
                        final removing = identical(chat, _removing);
                        return SizeTransition(
                          key: ValueKey(chat.id),
                          sizeFactor: removing
                              ? _removalProgress
                              : kAlwaysCompleteAnimation,
                          alignment: Alignment.topCenter,
                          child: ExcludeSemantics(
                            excluding: removing,
                            child: _row(chat, active: !_deleting),
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _KeyAction { save, delete, toggleDemo }

class _KeyChange {
  const _KeyChange(this.action, [this.value]);

  final _KeyAction action;
  final String? value;
}

class _KeySettings extends StatefulWidget {
  const _KeySettings({
    required this.keySaved,
    required this.demo,
    required this.showSetupTutorial,
    required this.onTutorialShown,
    this.font,
    this.onFontChanged,
  });

  final bool keySaved;
  final bool demo;
  final bool showSetupTutorial;
  final Future<void> Function() onTutorialShown;
  final ValueNotifier<HexaFont>? font;
  final Future<bool> Function(HexaFont)? onFontChanged;

  @override
  State<_KeySettings> createState() => _KeySettingsState();
}

class _KeySettingsState extends State<_KeySettings> {
  final _key = TextEditingController();
  final _keyField = GlobalKey();
  String? _pasteError;
  bool _savingFont = false;
  bool _fontSaveFailed = false;

  @override
  void initState() {
    super.initState();
    if (widget.showSetupTutorial) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openSetupTutorial());
      });
    }
  }

  Future<void> _openSetupTutorial() async {
    if (!HexaMotion.canOpenRoute(context)) return;
    FocusScope.of(context).unfocus();
    final tutorial = showDeepSeekSetupTutorial(context);
    unawaited(widget.onTutorialShown());
    if (await tutorial != true || !mounted) return;
    if (_keyField.currentContext case final field? when field.mounted) {
      await HexaMotion.reveal(field, alignment: 0.5);
    }
  }

  Future<void> _changeFont(HexaFont? font) async {
    if (font == null || _savingFont) return;
    setState(() {
      _savingFont = true;
      _fontSaveFailed = false;
    });
    final saved = await widget.onFontChanged!(font);
    if (!mounted) return;
    setState(() {
      _savingFont = false;
      _fontSaveFailed = !saved;
    });
  }

  Future<void> _paste() async {
    FocusScope.of(context).unfocus();
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      final text = data?.text?.trim();
      if (text == null || text.isEmpty) {
        setState(() => _pasteError = '剪贴板里没有可粘贴的文字。');
        return;
      }
      _key.text = text;
      setState(() => _pasteError = null);
    } on PlatformException {
      if (mounted) setState(() => _pasteError = '无法读取剪贴板。请重试。');
    }
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (widget.font case final font?
                    when widget.onFontChanged != null) ...[
                  Text('显示字体', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  ValueListenableBuilder<HexaFont>(
                    valueListenable: font,
                    builder: (context, current, _) => Card.filled(
                      elevation: 0,
                      color: colors.surfaceContainerLow,
                      margin: EdgeInsets.zero,
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          for (final choice in HexaFont.values)
                            ListTile(
                              selected: current == choice,
                              selectedTileColor: colors.secondaryContainer,
                              leading: Icon(
                                current == choice
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_unchecked,
                              ),
                              title: Text(choice.label),
                              onTap: _savingFont || current == choice
                                  ? null
                                  : () => _changeFont(choice),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (_fontSaveFailed)
                    Semantics(
                      liveRegion: true,
                      child: const Text('无法保存显示字体，请重试。'),
                    ),
                  const SizedBox(height: 24),
                ],
                Text('DeepSeek', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Card.filled(
                  elevation: 0,
                  color: colors.surfaceContainerLow,
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          widget.keySaved ? 'API Key 已配置' : 'API Key 未配置',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Key 保存在系统安全存储中。发送问题时，当前问题和最近最多四轮对话会发送给 DeepSeek，费用由你的账户承担。',
                        ),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            onPressed: _openSetupTutorial,
                            icon: const Icon(Icons.help_outline),
                            label: const Text('查看配置教程'),
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          key: _keyField,
                          controller: _key,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          onChanged: (_) {
                            if (_pasteError != null) {
                              setState(() => _pasteError = null);
                            }
                          },
                          decoration: InputDecoration(
                            labelText: widget.keySaved
                                ? '替换 API Key'
                                : 'DeepSeek API Key',
                            errorText: _pasteError,
                            fillColor: HexaMotion.focusFill(context),
                            suffixIcon: IconButton(
                              tooltip: '粘贴 Key',
                              onPressed: _paste,
                              icon: const Icon(Icons.content_paste),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        ValueListenableBuilder(
                          valueListenable: _key,
                          builder: (context, key, _) {
                            final value = key.text.trim();
                            return FilledButton(
                              onPressed: RegExp(r'^[!-~]+$').hasMatch(value)
                                  ? () => Navigator.pop(
                                      context,
                                      _KeyChange(_KeyAction.save, value),
                                    )
                                  : null,
                              child: const Text('同意并保存'),
                            );
                          },
                        ),
                        if (widget.keySaved)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: colors.error,
                              ),
                              onPressed: _confirmDelete,
                              child: const Text('删除 Key'),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (widget.keySaved) ...[
                  const SizedBox(height: 24),
                  Text('使用模式', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Card.filled(
                    elevation: 0,
                    color: colors.surfaceContainerLow,
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      leading: Icon(
                        widget.demo
                            ? Icons.cloud_outlined
                            : Icons.science_outlined,
                      ),
                      title: Text(widget.demo ? '使用 DeepSeek' : '试用演示'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.pop(
                        context,
                        const _KeyChange(_KeyAction.toggleDemo),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showMotionDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除 API Key？'),
        content: const Text('删除后将返回离线演示。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除 Key'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      Navigator.pop(context, const _KeyChange(_KeyAction.delete));
    }
  }
}
