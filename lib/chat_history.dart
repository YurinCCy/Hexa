import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'chat_attachment.dart';
import 'deepseek.dart';
import 'synthesis_route.dart';
import 'worksheet_correction.dart';

class ChatSession {
  ChatSession(this.id, this.demo, this.updatedAt, [List<ChatMessage>? messages])
    : messages = messages ?? [];

  factory ChatSession.start(bool demo) {
    final now = DateTime.now();
    return ChatSession(
      '${demo ? 'demo' : 'live'}-${now.microsecondsSinceEpoch}',
      demo,
      now,
    );
  }

  final String id;
  final bool demo;
  DateTime updatedAt;
  final List<ChatMessage> messages;
  final worksheetDrafts = <(int, String), WorksheetCorrection>{};
  final worksheetAttachmentRenewals = <(int, int), ChatAttachment>{};

  String get title => messages.first.text;

  List<ChatAttachment> worksheetAttachments(int sourceIndex) => [
    for (final (index, original) in messages[sourceIndex].attachments.indexed)
      worksheetAttachmentRenewals[(sourceIndex, index)] ?? original,
  ];

  Map<String, Object?> toJson() => {
    'id': id,
    'demo': demo,
    'updatedAt': updatedAt.toIso8601String(),
    'messages': [for (final message in messages) message.toJson()],
    if (worksheetDrafts.isNotEmpty)
      'worksheet_drafts': [
        for (final entry in worksheetDrafts.entries)
          {'source_index': entry.key.$1, ...entry.value.toJson()},
      ],
    if (worksheetAttachmentRenewals.isNotEmpty)
      'worksheet_attachment_renewals': [
        for (final entry in worksheetAttachmentRenewals.entries)
          {
            'source_index': entry.key.$1,
            'attachment_index': entry.key.$2,
            'original_file_id':
                messages[entry.key.$1].attachments[entry.key.$2].fileId,
            'attachment': entry.value.toJson(),
          },
      ],
  };

  static ChatSession? parse(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final demo = value['demo'];
    final time = value['updatedAt'];
    final rawMessages = value['messages'];
    if (id is! String ||
        demo is! bool ||
        time is! String ||
        rawMessages is! List) {
      return null;
    }
    final updatedAt = DateTime.tryParse(time);
    if (updatedAt == null || rawMessages.isEmpty || rawMessages.length.isOdd) {
      return null;
    }
    final messages = <ChatMessage>[];
    for (final (index, raw) in rawMessages.indexed) {
      if (raw case {
        'role': final String role,
        'content': final String content,
      }) {
        final partner = rawMessages[index.isEven ? index + 1 : index - 1];
        final legacyStructureReading =
            raw['structure_reading'] == true ||
            (partner is Map && partner['structure_reading'] == true);
        if (index.isEven && role == 'user') {
          final attachments = raw['attachments'];
          final worksheetSource = raw['worksheet_source_index'];
          messages.add(
            ChatMessage(
              ChatRole.user,
              content,
              legacyStructureReading: legacyStructureReading,
              worksheetSourceIndex:
                  worksheetSource is int &&
                      worksheetSource >= 0 &&
                      worksheetSource < index &&
                      worksheetSource.isEven &&
                      !messages[worksheetSource].legacyStructureReading
                  ? worksheetSource
                  : null,
              worksheetCorrection: WorksheetCorrection.parse(
                raw['worksheet_correction'],
              ),
              attachments: [
                if (attachments is List)
                  for (final item in attachments.take(maxChatAttachments))
                    ?ChatAttachment.parse(item),
              ],
            ),
          );
          continue;
        }
        if (index.isOdd && role == 'assistant') {
          final Object? body;
          try {
            body = jsonDecode(content);
          } on FormatException {
            return null;
          }
          if (body is! Map || body['markdown'] is! String) return null;
          final rawMolecules = body['molecules'];
          final rawAnswers = body['answers'];
          messages.add(
            ChatMessage(
              ChatRole.assistant,
              body['markdown'] as String,
              legacyStructureReading: legacyStructureReading,
              route: SynthesisRoute.parse(body['route']),
              routeReviewPending: body['route_review_pending'] == true,
              batchIncomplete: body['batch_incomplete'] == true,
              molecules: [
                if (rawMolecules is List)
                  for (final rawMolecule in rawMolecules)
                    ?MoleculeStructure.parse(rawMolecule),
              ],
              answers: [
                if (rawAnswers is List)
                  for (final section in rawAnswers)
                    ?QuestionAnswer.parse(section),
              ],
            ),
          );
          continue;
        }
      }
      return null;
    }
    final session = ChatSession(id, demo, updatedAt, messages);
    if (value['worksheet_drafts'] case final List rawDrafts) {
      for (final raw in rawDrafts) {
        if (raw case {'source_index': final int index}
            when index >= 0 &&
                index < messages.length &&
                index.isEven &&
                !messages[index].legacyStructureReading &&
                messages[index].attachments.any(
                  (attachment) => attachment.isImage,
                )) {
          final correction = WorksheetCorrection.parse(
            raw,
            allowNotesOnly: true,
          );
          if (correction != null) {
            session.worksheetDrafts[(index, correction.label)] = correction;
          }
        }
      }
    }
    if (value['worksheet_attachment_renewals'] case final List rawRenewals) {
      for (final raw in rawRenewals) {
        if (raw
            case {
              'source_index': final int sourceIndex,
              'attachment_index': final int attachmentIndex,
              'original_file_id': final String originalId,
              'attachment': final Object replacement,
            }
            when sourceIndex >= 0 &&
                sourceIndex < messages.length &&
                sourceIndex.isEven &&
                !messages[sourceIndex].legacyStructureReading &&
                attachmentIndex >= 0 &&
                attachmentIndex < messages[sourceIndex].attachments.length) {
          final originals = messages[sourceIndex].attachments;
          final original = originals[attachmentIndex];
          final renewed = ChatAttachment.parse(replacement);
          if (original.fileId == originalId &&
              originals.any((file) => file.isImage) &&
              renewed != null &&
              renewed.isImage == original.isImage &&
              (original.sha256Digest == null ||
                  renewed.sha256Digest == original.sha256Digest)) {
            session.worksheetAttachmentRenewals[(
                  sourceIndex,
                  attachmentIndex,
                )] =
                renewed;
          }
        }
      }
    }
    return session;
  }
}

abstract interface class ChatHistory {
  Future<List<ChatSession>> load();
  Future<void> save(List<ChatSession> sessions);
}

class FileChatHistory implements ChatHistory {
  FileChatHistory({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;
  List<Object?>? _unreadable;
  Future<void> _writeTail = Future.value();

  int get unreadableRecordCount => _unreadable?.length ?? 0;

  Future<File> _file() async {
    final directory = await _directory();
    return File(
      '${directory.path}${Platform.pathSeparator}hexa-history.v1.json',
    );
  }

  @override
  Future<List<ChatSession>> load() async {
    final file = await _file();
    if (!await file.exists()) {
      _unreadable = const [];
      return [];
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! List) throw const FormatException('Invalid chat history');
    final unreadable = <Object?>[];
    final sessions = <ChatSession>[];
    for (final value in decoded) {
      final session = ChatSession.parse(value);
      if (session == null) {
        unreadable.add(value);
      } else {
        sessions.add(session);
      }
    }
    _unreadable = unreadable;
    return sessions
      ..sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
  }

  @override
  Future<void> save(List<ChatSession> sessions) {
    final snapshot = [for (final session in sessions) session.toJson()];
    final write = _writeTail.then((_) async {
      if (_unreadable == null) await load();
      final json = jsonEncode([...snapshot, ..._unreadable!]);
      final file = await _file();
      await file.parent.create(recursive: true);
      final draft = File('${file.path}.tmp');
      await draft.writeAsString(json, flush: true);
      await draft.rename(file.path);
    });
    _writeTail = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }
}
