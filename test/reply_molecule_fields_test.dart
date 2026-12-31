import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/chat_history.dart';
import 'package:hexa/deepseek.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Simulate the full IDs tested against the bundled OpenChemLib in depict.test.js.
Future<List<String?>> _identify(List<String> values) async => [
  for (final value in values)
    switch (value) {
      'OCC' || 'C(C)O' => 'CCO',
      'N[C@H](C(=O)O)C' => 'N[C@@H](C)C(=O)O',
      'C1CC' || 'not-smiles' => null,
      _ => value,
    },
];

Future<ChatMessage> _send(
  Map<String, Object?> body, {
  bool stream = false,
  IdentifyMolecules? identify = _identify,
}) async {
  var calls = 0;
  final client = DeepSeekClient(
    identifyMolecules: identify,
    createClient: () => MockClient((request) async {
      calls++;
      final data = jsonEncode({
        'choices': [
          {
            (stream ? 'delta' : 'message'): {'content': jsonEncode(body)},
            'finish_reason': 'stop',
          },
        ],
      });
      return http.Response(
        stream ? 'data: $data\n\ndata: [DONE]\n\n' : data,
        200,
        headers: {
          'content-type': stream
              ? 'text/event-stream; charset=utf-8'
              : 'application/json; charset=utf-8',
        },
      );
    }),
  );
  final result = await client.answer(
    apiKey: 'fixture',
    messages: const [ChatMessage(ChatRole.user, '画出所给结构')],
    stream: stream,
  );
  expect(calls, 1);
  return result;
}

Map<String, Object?> _body(Map<String, Object?> fields) => {
  'markdown': '保留正文',
  'molecules': [
    {'name': '结构', ...fields},
  ],
};

void main() {
  for (final field in ['smiles', 'isomeric_smiles', '异构 smiles']) {
    test('reads $field and persists only smiles', () async {
      final reply = await _send(
        _body({field: ' CCO '}),
        stream: field == '异构 smiles',
      );
      expect(reply.molecules.single.smiles, 'CCO');
      expect(reply.text, '保留正文');
      final saved = ChatSession.start(false)
        ..messages.addAll([const ChatMessage(ChatRole.user, '画图'), reply]);
      final json = saved.toJson();
      final body = jsonDecode(
        (json['messages'] as List).last['content'] as String,
      );
      expect(body['molecules'], [
        {'name': '结构', 'smiles': 'CCO'},
      ]);
      expect(
        ChatSession.parse(json)!.messages.last.molecules.single.smiles,
        'CCO',
      );
    });
  }

  test('uses graph identity, keeps the standard representation and batches aliases', () async {
    var checks = 0;
    final reply = await _send(
      {
        'markdown': '正文',
        'molecules': [
          {
            'name': 'A',
            'smiles': 'OCC',
            '异构 smiles': 'CCO',
            'isomeric_smiles': 'C(C)O',
          },
          {
            'name': 'B',
            '异构 smiles': 'N[C@H](C(=O)O)C',
            'isomeric_smiles': 'N[C@@H](C)C(=O)O',
          },
        ],
      },
      identify: (values) {
        checks++;
        return _identify(values);
      },
    );
    expect(checks, 1);
    expect(reply.molecules.map((m) => m.smiles), ['OCC', 'N[C@@H](C)C(=O)O']);
  });

  test('conflicting connectivity, stereo, charge or isotope cannot bypass review through Markdown', () async {
    for (final (a, b) in [
      ('CCO', 'COC'),
      ('N[C@@H](C)C(=O)O', 'N[C@H](C)C(=O)O'),
      ('CC/C=C/CC', r'CC/C=C\CC'),
      ('[NH3+]CC(=O)[O-]', 'NCC(=O)O'),
      ('C[13C](=O)O', '[13CH3]C(=O)O'),
    ]) {
      final reply = await _send(
        _body({'smiles': a, 'isomeric_smiles': b})
          ..['markdown'] = '正文 SMILES: $a',
      );
      expect(reply.text, contains('正文'));
      expect(reply.text, contains('待核对'));
      expect(reply.molecules, isEmpty);
    }
  });

  test('no fallback from an explicit unknown or invalid candidate', () async {
    for (final fields in <Map<String, Object?>>[
      {'smiles': null, 'isomeric_smiles': 'CCO'},
      {'smiles': '', '异构 smiles': 'CCO'},
      {'smiles': 42, '异构 smiles': 'CCO'},
      {'smiles': 'C1CC', '异构 smiles': 'CCO'},
      {'isomeric_smiles': 'C1CC'},
      {'异构 smiles': 'C1CC', 'isomeric_smiles': 'CCO'},
      {'isomeric_smiles': 'CCO', '异构 smiles': null},
      {
        '异构 smiles': ['CCO'],
      },
      {'isomeric_smiles': 'C' * 401},
      {'isomeric_smiles': 'CCO extra'},
      {'isomeric_smiles': 'CO', '异构 smiles': 'CCO'},
    ]) {
      final reply = await _send(_body(fields));
      expect(reply.molecules, isEmpty);
      expect(reply.text, contains('保留正文'));
      expect(reply.text, contains('待核对'));
    }
    for (final fields in <Map<String, Object?>>[
      {},
      {'other_smiles': 'CCO'},
      {'SMILES': 'CCO'},
    ]) {
      final reply = await _send(_body(fields));
      expect(reply.molecules, isEmpty);
      expect(reply.text, '保留正文');
    }
  });

  test(
    'does not accept unverifiable alternatives or resurrect a named fallback',
    () async {
      for (final identify in <IdentifyMolecules?>[
        null,
        (_) async => [],
        (_) async => throw StateError('unavailable'),
      ]) {
        final reply = await _send(
          _body({'name': '邻硝基甲苯', 'isomeric_smiles': 'CCO'}),
          identify: identify,
        );
        expect(reply.molecules, isEmpty);
        expect(reply.text, contains('待核对'));
      }
    },
  );

  test(
    'keeps ordinary neighbors and rejects an incomplete mixture as one unit',
    () async {
      final reply = await _send({
        'markdown': '说明',
        'molecules': [
          {'name': 'A', '异构 smiles': 'CCO'},
          {
            'name': 'B',
            'smiles': null,
            'components': [
              {'name': '甲', 'smiles': 'CO'},
              {'name': '乙', 'isomeric_smiles': 'C1CC'},
            ],
          },
          {
            'name': 'C',
            'smiles': null,
            'components': [
              {'name': '甲', '异构 smiles': 'CO'},
              {'name': '乙', 'isomeric_smiles': 'CCO'},
            ],
          },
        ],
      });
      expect(reply.molecules.map((m) => m.name), ['A', 'C']);
      expect(reply.molecules.last.components.map((m) => m.smiles), [
        'CO',
        'CCO',
      ]);
      expect(reply.text, contains('待核对'));
    },
  );

  test(
    'answers keep the position of a disputed blank and source materials',
    () async {
      final result = await _send({
        'answers': [
          {
            'label': '16',
            'kind': 'completion',
            'markdown': '填空',
            'source_starting_materials': [
              {'name': 'A', '异构 smiles': 'CC'},
            ],
            'molecules': [
              {'name': '(a)', 'smiles': 'CCO', '异构 smiles': 'COC'},
              {'name': '(b)', 'isomeric_smiles': 'CO'},
            ],
          },
        ],
      });
      final answer = result.answers.single;
      expect(answer.molecules.map((m) => m.smiles), [null, 'CO']);
      expect(answer.sourceStart, 'CC');
      expect(answer.text, contains('待核对'));
    },
  );

  test('route starts, inputs and products use the same resolver', () async {
    final body = {
      'markdown': '步骤说明',
      'route': {
        'start': {'name': 'A', '异构 smiles': 'CC'},
        'steps': [
          {
            'reaction': '转化',
            'substrates': [
              {'name': 'B', 'isomeric_smiles': 'O'},
            ],
            'product': {'name': 'C', 'isomeric_smiles': 'CCO'},
          },
        ],
      },
    };
    final result = await _send(body);
    expect(result.route!.start.smiles, 'CC');
    expect(result.route!.steps.single.substrates.single.smiles, 'O');
    expect(result.route!.steps.single.product.smiles, 'CCO');
    final step = ((body['route'] as Map)['steps'] as List).single;
    step['product']['smiles'] = 'COC';
    body['molecules'] = [
      {'name': 'C', 'smiles': 'COC'},
    ];
    final held = await _send(body);
    expect(held.route, isNull);
    expect(held.routeReviewPending, isTrue);
    expect(held.molecules, isEmpty);
    expect(held.text, contains('步骤说明'));
    expect(held.text, contains('待核对'));
  });

  test(
    'a rejected worksheet molecule cannot return from saved Markdown',
    () async {
      final result = await _send({
        'answers': [
          {
            'label': '1',
            'markdown': '正文 SMILES: CCO',
            'molecules': [
              {'name': 'A', 'smiles': 'CCO', '异构 smiles': 'COC'},
            ],
          },
          {
            'label': '2',
            'markdown': '另一题',
            'molecules': [
              {'name': 'B', '异构 smiles': 'CC'},
            ],
          },
        ],
      });
      final saved = ChatSession.start(false)
        ..messages.addAll([const ChatMessage(ChatRole.user, '两题'), result]);
      final restored = ChatSession.parse(saved.toJson())!.messages.last;
      for (final reply in [result, restored]) {
        expect(reply.answers.first.text, contains('待核对'));
        expect(reply.answers.first.molecules, isEmpty);
        expect(reply.answers.last.text, '另一题');
        expect(reply.answers.last.molecules.single.smiles, 'CC');
      }
    },
  );

  test('a cancelled graph check propagates cancellation', () async {
    await expectLater(
      _send(
        _body({'异构 smiles': 'CCO'}),
        identify: (_) async => throw const ChatCancelled(),
      ),
      throwsA(isA<ChatCancelled>()),
    );
  });

  test('historical nonstandard keys are not reinterpreted', () {
    final session = ChatSession.parse({
      'id': 'old',
      'updatedAt': '2026-12-01T00:00:00Z',
      'demo': false,
      'messages': [
        {'role': 'user', 'content': '旧题'},
        {
          'role': 'assistant',
          'content': jsonEncode(_body({'异构 smiles': 'CCO'})),
        },
      ],
    });
    expect(session!.messages.last.molecules.single.smiles, isNull);
    expect(session.messages.last.text, '保留正文');
  });
}
