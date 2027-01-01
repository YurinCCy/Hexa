import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/chat_attachment.dart';
import 'package:hexa/chat_history.dart';
import 'package:hexa/deepseek.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Replay {
  final systems = <String>[];
  final answers = <String>[];
  final instructions = <String>[];
  String? evidence;
  List? lastMessages;

  Future<ChatMessage> run(
    List<String> kinds, {
    String question = '答这张题图',
    List<ChatMessage> history = const [],
    List<String>? inventory,
    bool malformed = false,
    bool omitLast = false,
    ChatCancellation? cancel,
  }) async {
    final client = DeepSeekClient(
      identifyMolecules: (values) async => values,
      createClient: () => MockClient((request) async {
        final messages = jsonDecode(request.body)['messages'] as List;
        final system = messages.first['content'] as String;
        systems.add(system);
        if (const bool.fromEnvironment('REPORT_PROMPT_LENGTHS')) {
          // Fixture-only counts. Never output request bodies.
          debugPrintSynchronously(
            '$kinds stage=${systems.length} chars=${system.length}',
          );
        }
        if (system.contains('本轮只记录原题题号')) {
          return _reply({
            'questions': [
              for (final (i, kind) in (inventory ?? kinds).indexed)
                {
                  'label': '${i + 1}',
                  'kind': kind,
                  if (kind == 'completion') 'blanks': 1,
                  if (kind == 'synthesis')
                    'targets': [
                      {'smiles': 'CCO'},
                    ],
                },
            ],
          });
        }
        if (system.contains('独立核对这些题号对应的反应')) {
          evidence = system;
          return _reply({
            'checks': [
              for (final (i, kind) in kinds.indexed)
                if (kind == 'mechanism')
                  {
                    'question_id': '${i + 1}',
                    'reactants': ['O'],
                    'product': '[OH3+]',
                  }
                else if (kind == 'completion')
                  {
                    'question_id': '${i + 1}',
                    'blanks': ['CCO'],
                    'blank_checks': [
                      {
                        'reactants': ['C=C'],
                      },
                    ],
                  },
            ],
          });
        }
        answers.add(system);
        lastMessages = messages;
        instructions.add(messages.last['content'] as String);
        cancel?.cancel();
        if (malformed && answers.length == 1) return _reply('');
        if (kinds.isEmpty) {
          if (question.contains('画出')) {
            return _reply({
              'markdown': '乙醇',
              'molecules': [
                {'name': '乙醇', 'smiles': 'CCO'},
              ],
            });
          }
          return _reply({'markdown': '芳香性与环状共轭有关。'});
        }
        final items = [
          for (final (i, kind) in kinds.indexed)
            if (!omitLast ||
                (answers.length == 1
                    ? i < kinds.length - 1
                    : i == kinds.length - 1))
              {
                'question_id': '${i + 1}',
                'label': '${i + 1}',
                'kind': kind,
                'synthesis': kind == 'synthesis',
                'markdown': '第 ${i + 1} 题解析',
                if (kind == 'completion') ...{
                  'molecules': [
                    {'name': '(a) 乙醇', 'smiles': 'CCO'},
                  ],
                  'blank_inputs': [
                    ['C=C'],
                  ],
                },
                if (kind == 'mechanism') ...{
                  'source_starting_materials': [
                    {'name': '水', 'smiles': 'O'},
                  ],
                  'source_target': '[OH3+]',
                  'electron_arrows': [
                    {'from': '氧孤对电子', 'to': '质子'},
                  ],
                },
                if (kind == 'synthesis') ...{
                  'source_target': 'CCO',
                  'route': {
                    'start': {'name': '乙烯', 'smiles': 'C=C'},
                    'steps': [
                      {
                        'reaction': '水合',
                        'product': {'name': '乙醇', 'smiles': 'CCO'},
                      },
                    ],
                  },
                },
              },
        ];
        return _reply({'question_count': items.length, 'answers': items});
      }),
    );
    return client.answer(
      apiKey: 'fixture',
      cancellation: cancel,
      messages: [
        ...history,
        ChatMessage(
          ChatRole.user,
          question,
          attachments: [
            if (kinds.isNotEmpty)
              ChatAttachment(
                name: '题图.jpg',
                fileId: 'file-api-fixture',
                isImage: true,
                expiresAt: DateTime.now().add(const Duration(days: 1)),
              ),
          ],
        ),
      ],
    );
  }
}

http.Response _reply(Object content) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {
          'content': content is String ? content : jsonEncode(content),
        },
        'finish_reason': 'stop',
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  for (final kinds in <List<String>>[
    [],
    ['completion'],
    ['mechanism'],
    ['discussion'],
    ['synthesis'],
    ['completion', 'mechanism', 'discussion'],
    ['completion', 'synthesis'],
    ['other'],
    ['completion', 'other'],
    ['unknown'],
  ]) {
    test('R04.3 $kinds', () async {
      final replay = _Replay();
      final result = await replay.run(
        kinds,
        question: kinds.isEmpty ? '什么是芳香性？' : '答这张题图',
      );
      // System lengths on the same pre-R04.3 fixtures were 2122 for text,
      // 5372 for worksheets and 1226 for independent reaction evidence.
      final prompt = replay.answers.single;
      expect(result.answers, hasLength(kinds.length));
      if (kinds.isEmpty) {
        expect(replay.systems, hasLength(1));
        expect(prompt.length, lessThan(2122));
        expect(prompt, contains('"markdown"'));
        expect(prompt, isNot(contains('molecules')));
        expect(prompt, isNot(contains('route')));
        expect(result.text, contains('芳香性'));
        return;
      }
      final completion = kinds.contains('completion');
      final mechanism = kinds.contains('mechanism');
      final synthesis = kinds.contains('synthesis');
      final discussion = kinds.contains('discussion');
      expect(replay.systems, hasLength(completion || mechanism ? 3 : 2));
      for (final field in [
        'question_count',
        '"answers"',
        'question_id',
        'label',
        'kind',
        'markdown',
        'source_target_configuration',
        '附件',
      ]) {
        expect(prompt, contains(field));
      }
      if (kinds.contains('other') || kinds.contains('unknown')) {
        final example = jsonDecode(
          RegExp(r'填空项示例：(\{.*\})。').firstMatch(prompt)!.group(1)!,
        ) as Map;
        expect(example['blank_inputs'], [
          ['C=C'],
          [],
        ]);
        expect(example['molecules'], hasLength(example['blank_inputs'].length));
        for (final field in [
          '填空项示例',
          '机理项示例',
          'workup',
          'material_constraint',
        ]) {
          expect(prompt, contains(field));
        }
        return;
      }
      expect(prompt.length, lessThan(5372));
      for (final field in ['blank_inputs', 'components 数组中', '印刷顺序']) {
        expect(prompt.contains(field), completion, reason: field);
      }
      for (final field in ['electron_arrows', 'from（', 'to（', 'Fischer']) {
        expect(prompt.contains(field), mechanism, reason: field);
      }
      for (final field in [
        'workup',
        'material_constraint',
        'material_clause',
        'substrates',
        'selectivity',
        'byproducts',
        'reagents',
        'steps',
        'route_note',
      ]) {
        expect(prompt.contains(field), synthesis, reason: field);
      }
      expect(prompt.contains('亲核原子'), discussion);
      if (!synthesis) expect(prompt, contains('structure_note'));
      expect(prompt, contains('电荷'));
      if (completion || mechanism) {
        final evidence = replay.evidence!;
        expect(evidence, contains('"checks"'));
        expect(evidence.contains('blank_checks'), completion);
        expect(evidence.contains('lactone_phenylgrignard'), completion);
        expect(evidence.contains('Fischer'), mechanism);
        if (completion != mechanism) expect(evidence.length, lessThan(1226));
        expect(prompt, isNot(contains('blank_checks')));
      }
      for (final (i, kind) in kinds.indexed) {
        final answer = result.answers[i];
        expect(answer.label, '${i + 1}');
        expect(answer.routeNote, isEmpty);
        if (kind == 'completion') expect(answer.molecules.single.smiles, 'CCO');
        if (kind == 'mechanism') expect(answer.electronArrows, hasLength(1));
        if (kind == 'synthesis') expect(answer.hasDrawableRoute, isTrue);
      }
    });
  }
  for (final malformed in [true, false]) {
    test('retry $malformed', () async {
      final replay = _Replay();
      final kinds = malformed ? ['completion'] : ['mechanism', 'completion'];
      final result = await replay.run(
        kinds,
        malformed: malformed,
        omitLast: !malformed,
      );
      expect(replay.systems, hasLength(4));
      expect(replay.answers, hasLength(2));
      expect(result.answers, hasLength(kinds.length));
      expect(replay.answers.first.contains('electron_arrows'), !malformed);
      final retry = replay.answers.last + replay.instructions.last;
      expect(replay.instructions.last, contains('molecules 长度必须等于题面空位数'));
      expect(replay.instructions.last, contains('不要包含题面已给出的起始物'));
      expect(retry, contains('blank_inputs'));
      expect(retry, isNot(contains('electron_arrows')));
      expect(retry, isNot(contains('路线')));
      if (!malformed) {
        expect(retry, contains('"question_id":"2"'));
        expect(retry, isNot(contains('"question_id":"1"')));
      }
    });
  }

  test('Only the missing blank is requested after a complete route', () async {
    final replay = _Replay();
    final result = await replay.run([
      'synthesis',
      'completion',
    ], omitLast: true);
    expect(replay.systems, hasLength(4));
    expect(replay.answers.first, contains('workup'));
    expect(replay.answers.last, isNot(contains('workup')));
    expect(replay.instructions.last, isNot(contains('合成路线')));
    expect(result.answers.first.hasDrawableRoute, isTrue);
    expect(result.answers.last.molecules.single.smiles, 'CCO');
  });

  test('Scope excludes synthesis before prompt selection', () async {
    final replay = _Replay();
    await replay.run(
      ['completion'],
      question: '只答第 1 题',
      inventory: ['completion', 'synthesis'],
    );
    expect(replay.systems, hasLength(3));
    expect(replay.answers.single, contains('blank_inputs'));
    expect(replay.answers.single, isNot(contains('workup')));
    expect(replay.instructions.single, isNot(contains('"label":"2"')));
  });

  test('Standalone explanations and comparisons only need prose', () async {
    for (final question in ['为什么苯有芳香性？', '亲核性和碱性有什么区别？', '共振效应是什么意思']) {
      final replay = _Replay();
      await replay.run([], question: question);
      expect(replay.systems.single, contains('"markdown"'));
      expect(replay.systems.single, isNot(contains('SMILES')));
      expect(replay.systems.single, isNot(contains('route')));
    }
  });

  test('Markdown recovery keeps the short concept prompt', () async {
    final replay = _Replay();
    await replay.run([], question: '请解释一下共振效应', malformed: true);
    expect(replay.systems, hasLength(2));
    expect(replay.answers.last, contains('Markdown'));
    expect(replay.answers.join(), isNot(contains('路线')));
  });

  test(
    'Draw follow-up retains confirmed structure after restoring history',
    () async {
      final history = ChatSession.start(false);
      history.messages.addAll(const [
        ChatMessage(ChatRole.user, '已确认的结构 SMILES：CCO'),
        ChatMessage(ChatRole.assistant, '乙醇'),
      ]);
      final restored = ChatSession.parse(
        jsonDecode(jsonEncode(history.toJson())),
      )!;
      final replay = _Replay();
      final result = await replay.run(
        [],
        question: '请解释并画出它的结构式',
        history: restored.messages,
      );
      expect(replay.systems, hasLength(1));
      expect(replay.answers.single, contains('molecules'));
      expect(replay.lastMessages![1]['content'], history.messages.first.text);
      expect(result.molecules.single.smiles, 'CCO');
    },
  );

  test(
    'Explicit route targets retain numbered answers and route constraints',
    () async {
      final replay = _Replay();
      await replay.run(
        [],
        question: '起始物 SMILES：C=C\n目标 1 SMILES：CCO\n目标 2 SMILES：CC=O',
      );
      expect(replay.systems, hasLength(1));
      final prompt = replay.answers.single;
      for (final field in [
        '每个编号各占一项',
        '对应原料',
        'workup',
        'selectivity',
        'byproducts',
        'steps',
      ]) {
        expect(prompt, contains(field));
      }
      expect(prompt, isNot(contains('普通问答 JSON 示例')));
    },
  );

  test('Ambiguous or compound requests retain all output options', () async {
    for (final question in [
      '再解释一下',
      '为什么要这样做？',
      '什么是取代反应？请画出产物',
      '请解释这个路线',
      '请解释反应机理',
      '请解释并标注官能团',
    ]) {
      final replay = _Replay();
      await replay.run([], question: question);
      expect(replay.answers.single, contains('molecules'));
      expect(replay.answers.single, contains('workup'));
    }
  });

  test('Cancellation does not start a retry', () async {
    final replay = _Replay();
    await expectLater(
      replay.run(['completion'], cancel: ChatCancellation()),
      throwsA(isA<ChatCancelled>()),
    );
    expect(replay.systems, hasLength(3));
    expect(replay.answers, hasLength(1));
  });
}
