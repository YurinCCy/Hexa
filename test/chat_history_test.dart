import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/chat_attachment.dart';
import 'package:hexa/chat_history.dart';
import 'package:hexa/deepseek.dart';
import 'package:hexa/synthesis_route.dart';
import 'package:hexa/worksheet_correction.dart';

void main() {
  test(
    'Saving or removing readable history retains raw records that fail parsing',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'hexa-history-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = File(
        '${directory.path}${Platform.pathSeparator}hexa-history.v1.json',
      );
      final good = ChatSession('readable', false, DateTime(2026), const [
        ChatMessage(ChatRole.user, '问题'),
        ChatMessage(ChatRole.assistant, '', batchIncomplete: true),
      ]);
      final unreadable = {
        ...good.toJson(),
        'id': 'unreadable',
        'messages': [
          {'role': 'user', 'content': '保留原文'},
          {'role': 'assistant', 'content': '{'},
        ],
      };
      await path.writeAsString(jsonEncode([good.toJson(), unreadable]));
      final history = FileChatHistory(directory: () async => directory);
      final loaded = await history.load();
      expect(loaded.single.messages.last.batchIncomplete, isTrue);
      expect(history.unreadableRecordCount, 1);
      final firstSave = history.save(loaded);
      final deleteReadable = history.save([]);
      await Future.wait([firstSave, deleteReadable]);
      expect(jsonDecode(await path.readAsString()), [unreadable]);
      expect(await path.exists(), isTrue);
    },
  );

  test(
    'Local history round trips roles, mode, and mixture components',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'hexa-history-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = FileChatHistory(directory: () async => directory);
      expect(await store.load(), isEmpty);
      final route = SynthesisRoute.parse({
        'start': {'name': '起始物', 'smiles': 'CC'},
        'steps': [
          {
            'reaction': '分离',
            'product': {
              'name': '两个成分',
              'smiles': null,
              'components': [
                {'name': '成分甲', 'smiles': 'CCO'},
                {'name': '成分乙', 'smiles': 'CC=O'},
              ],
            },
          },
        ],
      });
      final live = ChatSession('live', false, DateTime(2026, 11, 28, 12), [
        ChatMessage(
          ChatRole.user,
          '问题',
          attachments: [
            ChatAttachment(
              name: '题图.png',
              fileId: 'file-api-test',
              isImage: true,
              expiresAt: DateTime(2026, 12, 28),
            ),
          ],
        ),
        ChatMessage(ChatRole.assistant, '解析', route: route),
      ]);
      final demo = ChatSession('demo', true, DateTime(2026, 11, 28, 13), const [
        ChatMessage(ChatRole.user, '示例'),
        ChatMessage(ChatRole.assistant, '演示回答'),
      ]);
      live.worksheetDrafts[(0, '目标 1')] = const WorksheetCorrection(
        '目标 1',
        start: 'CC',
        startDescription: '乙烷',
      );
      live.worksheetDrafts[(0, '目标 2')] = const WorksheetCorrection(
        '目标 2',
        targetDescription: '位次待查',
      );
      await store.save([live]);
      await store.save([live, demo]);
      final sessions = await FileChatHistory(directory: () async => directory)
          .load();
      expect(sessions.map((session) => session.id), ['demo', 'live']);
      expect(sessions.first.demo, isTrue);
      expect(sessions.last.title, '问题');
      expect(
        sessions.last.worksheetDrafts[(0, '目标 1')]?.startDescription,
        '乙烷',
      );
      expect(
        sessions.last.worksheetDrafts[(0, '目标 2')]?.targetDescription,
        '位次待查',
      );
      expect(sessions.first.worksheetDrafts, isEmpty);
      final user = sessions.last.messages.first;
      expect(user.attachments.single.name, '题图.png');
      expect(user.attachments.single.isImage, isTrue);
      expect(user.toRequestJson(DateTime(2026, 12, 27))['content'], [
        {'type': 'file', 'file_id': 'file-api-test'},
        {'type': 'text', 'text': '问题'},
      ]);
      final expired = user.toRequestJson(DateTime(2026, 12, 28));
      expect(expired['content'], contains('题图.png'));
      expect(expired['content'], isNot(contains('file-api-test')));
      expect(
        sessions.last.messages.last.route!.steps.single.product.species.map(
          (item) => item.smiles,
        ),
        ['CCO', 'CC=O'],
      );
    },
  );
}
