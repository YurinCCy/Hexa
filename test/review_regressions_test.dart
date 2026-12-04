import 'dart:convert';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/chat_attachment.dart';
import 'package:hexa/chat_history.dart';
import 'package:hexa/deepseek.dart';
import 'package:hexa/main.dart';
import 'package:hexa/molecule_renderer.dart';
import 'package:hexa/offline_structure.dart';
import 'package:hexa/worksheet_repair_page.dart';
import 'package:hexa/worksheet_correction.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

http.Response _reply(Object value) => http.Response(
  jsonEncode({
    'choices': [
      {
        'finish_reason': 'stop',
        'message': {'content': jsonEncode(value)},
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object> _route(
  String start,
  String target, {
  String reaction = '转化',
  String reagents = '',
}) => {
  'start': {'name': '起始物', 'smiles': start},
  'steps': [
    {
      'reaction': reaction,
      'reagents': reagents,
      'product': {'name': '产物', 'smiles': target},
    },
  ],
};

Map<String, Object> _targetAnswer(String label, String product) => {
  'label': label,
  'synthesis': true,
  'route': _route('C=C', product),
  'markdown': '说明 $label',
};

ChatAttachment _image(String name, String id, {bool expired = false}) =>
    ChatAttachment(
      name: name,
      fileId: 'file-api-$id',
      isImage: true,
      expiresAt: DateTime.utc(expired ? 2000 : 2099),
    );

void main() {
  for (final (question, start, target, mismatch) in [
    ('请从乙烯 C=C 制备乙醇 CCO，并画出路线。', 'C=C', 'C1CO1', '终点'),
    ('从乙烯出发，制备乙醇。', 'CC', 'CCO', '起始物'),
    ('以乙烯为原料合成乙醇的路线', 'C=C', 'OCC', null),
    ('起始物 SMILES：C=C\n目标产物 SMILES：F/C=C/F', 'C=C', r'F/C=C\F', '终点'),
    ('从乙烯制备乙醇', 'C=C', 'CCO', null),
    ('怎么得到它？\n已确认目标产物 SMILES：CCO', 'C=C', 'C1CO1', '终点'),
    ('从乙烯制备乙醇。目标产物：乙醇。', 'C=C', 'CCO', null),
    ('请从乙烯制备一种醇', 'C=C', 'CCO', null),
  ]) {
    test('文字合成端点核验 $question $start $target', () async {
      var calls = 0;
      final answer =
          await DeepSeekClient(
            createClient: () => MockClient((_) async {
              calls++;
              return _reply({
                'markdown': '路线步骤',
                'route': _route(start, target),
              });
            }),
            identifyMolecules: (values) async => [
              for (final value in values)
                if (value == 'OCC') 'CCO' else value,
            ],
          ).answer(
            apiKey: 'fixture',
            messages: [ChatMessage(ChatRole.user, question)],
          );
      expect(calls, 1);
      if (mismatch == null) {
        expect(answer.route?.steps.single.product.smiles, target);
        expect(answer.text, '路线步骤');
      } else {
        expect(answer.route, isNull);
        expect(answer.routeReviewPending, isTrue);
        expect(answer.text, contains(mismatch));
        expect(answer.text, isNot(contains('路线步骤')));
      }
    });
  }

  test('文本中明确写出的陌生目标在附上结构前保持待核验', () async {
    final answer =
        await DeepSeekClient(
          createClient: () => throw StateError('缺少可核验的目标时不调用模型'),
        ).answer(
          apiKey: 'fixture',
          messages: const [ChatMessage(ChatRole.user, '从乙酸乙酯制备3-甲基-2-己醇。')],
        );
    expect(answer.route, isNull);
    expect(answer.routeReviewPending, isTrue);
    expect(answer.text, contains('目标产物的 SMILES'));
  });

  for (final (description, question, payload, expected) in [
    (
      '两个目标都返回乙醇',
      '从乙烯分别制备乙醇和乙醛。',
      {
        'answers': [
          _targetAnswer('目标 1 · 乙醇', 'CCO'),
          _targetAnswer('目标 2 · 乙醛', 'CCO'),
        ],
      },
      ['CCO', null],
    ),
    (
      '编号调换顺序且两个分子均用等价 SMILES',
      '从乙烯制备乙醇和乙醛。',
      {
        'answers': [
          _targetAnswer('目标 二', 'O=CC'),
          _targetAnswer('目标 １', 'OCC'),
        ],
      },
      ['OCC', 'O=CC'],
    ),
    (
      '同一目标重复出现且另一个没有回答',
      '从乙烯制备乙醇和乙醛。',
      {
        'answers': [_targetAnswer('目标 1', 'OCC'), _targetAnswer('乙醇', 'CCO')],
      },
      ['OCC', null],
    ),
    (
      '产物名称乱序仍按名称匹配',
      '从乙烯制备乙醇和乙醛。',
      {
        'answers': [_targetAnswer('乙醛', 'CC=O'), _targetAnswer('乙醇', 'CCO')],
      },
      ['CCO', 'CC=O'],
    ),
    (
      '没有编号或产物名的路线按端点匹配',
      '从乙烯分别制备乙醇和乙醛。',
      {
        'answers': [_targetAnswer('路线甲', 'CC=O'), _targetAnswer('路线乙', 'CCO')],
      },
      ['CCO', 'CC=O'],
    ),
    (
      '只返回无分组路线时保留终点匹配的那支',
      '从乙烯制备乙醇和乙醛。',
      {'route': _route('C=C', 'CC=O')},
      [null, 'CC=O'],
    ),
    (
      '陌生目标等待用户补充结构，已知目标仍能显示',
      '从乙烯制备乙醇和2-己醇。',
      {
        'answers': [_targetAnswer('目标 1', 'CCO'), _targetAnswer('目标 2', 'CCO')],
      },
      ['CCO', null],
    ),
    (
      '明确给出带编号的 SMILES',
      '起始物 SMILES：C=C\n目标 1 SMILES：CCO\n目标 2 SMILES：CC=O',
      {
        'answers': [
          _targetAnswer('目标 1', 'CCO'),
          _targetAnswer('目标 2', 'CC=O'),
        ],
      },
      ['CCO', 'CC=O'],
    ),
    (
      '同一标签列出两个目标，起始物只为正确路线放行',
      '起始物：乙烯；目标产物：乙醇和乙醛。',
      {
        'answers': [
          {..._targetAnswer('目标 1', 'CCO'), 'route': _route('CC', 'CCO')},
          _targetAnswer('目标 2', 'CC=O'),
        ],
      },
      [null, 'CC=O'],
    ),
  ]) {
    test('多目标文字合成 $description', () async {
      var calls = 0;
      final answer =
          await DeepSeekClient(
            createClient: () => MockClient((request) async {
              calls++;
              expect(request.body, contains('每个编号各占一项'));
              return _reply({'markdown': '未核验的路线摘要', ...payload});
            }),
            identifyMolecules: (values) async => [
              for (final value in values)
                switch (value) {
                  'OCC' => 'CCO',
                  'O=CC' => 'CC=O',
                  _ => value,
                },
            ],
          ).answer(
            apiKey: 'fixture',
            messages: [ChatMessage(ChatRole.user, question)],
          );
      expect(calls, 1);
      expect(answer.route, isNull);
      expect(answer.text, isEmpty);
      expect(
        answer.answers.map((item) => item.route?.steps.last.product.smiles),
        expected,
      );
      expect(answer.batchIncomplete, expected.contains(null));
      for (final (index, item) in answer.answers.indexed) {
        expect(item.label, startsWith('目标 ${index + 1} · '));
        if (expected[index] == null) {
          expect(item.needsRouteReview, isTrue);
          expect(item.text, isEmpty);
        }
      }
    });
  }

  test('分组回复也会拦截错误终点和对应说明', () async {
    final answer =
        await DeepSeekClient(
          createClient: () => MockClient(
            (_) async => _reply({
              'markdown': '错误路线的概览',
              'answers': [
                {
                  'label': '1',
                  'synthesis': true,
                  'markdown': '错误路线的过程',
                  'route': _route('C=C', 'C1CO1'),
                },
              ],
            }),
          ),
          identifyMolecules: (values) async => values,
        ).answer(
          apiKey: 'fixture',
          messages: const [ChatMessage(ChatRole.user, '从乙烯合成乙醇。')],
        );
    expect(answer.text, isEmpty);
    expect(answer.answers.single.route, isNull);
    expect(answer.answers.single.routeNote, contains('终点'));
    expect(answer.answers.single.text, isEmpty);
  });

  test('命名旧题图只发送该文件和指定小题', () async {
    final calls = <String>[];
    final reply =
        await DeepSeekClient(
          createClient: () => MockClient((request) async {
            calls.add(request.body);
            expect(request.body, contains('file-api-alpha'));
            expect(request.body, isNot(contains('file-api-sibling')));
            expect(request.body, isNot(contains('file-api-new')));
            return calls.length == 1
                ? _reply({
                    'questions': [
                      {'label': '1', 'synthesis': false},
                      {'label': '2', 'synthesis': false},
                    ],
                  })
                : _reply({
                    'answers': [
                      {'label': '1', 'markdown': '甲卷说明'},
                      {'label': '2', 'markdown': '多余小题'},
                    ],
                  });
          }),
        ).answer(
          apiKey: 'fixture',
          messages: [
            ChatMessage(
              ChatRole.user,
              '两张旧图',
              attachments: [
                _image('甲卷.png', 'alpha'),
                _image('同次上传.png', 'sibling'),
              ],
            ),
            const ChatMessage(ChatRole.assistant, '旧回复'),
            ChatMessage(
              ChatRole.user,
              '较新附件',
              attachments: [_image('乙卷.png', 'new')],
            ),
            const ChatMessage(ChatRole.assistant, '新回复'),
            const ChatMessage(ChatRole.user, '请继续讲解原图甲卷.PNG里的第1题。'),
          ],
        );
    expect(reply.answers.single.text, '甲卷说明');
    expect(calls, hasLength(2));
  });

  test('同名附件在用户选择前不建立请求', () async {
    final older = _image('题图.png', 'first');
    final newer = _image('题图.png', 'second');
    var requests = 0;
    final prompts = [
      ChatMessage(ChatRole.user, '先上传', attachments: [older]),
      const ChatMessage(ChatRole.assistant, '回复'),
      ChatMessage(ChatRole.user, '后上传', attachments: [newer]),
      const ChatMessage(ChatRole.assistant, '回复'),
      const ChatMessage(ChatRole.user, '请解答题图.png里的第1题。'),
    ];
    final client = DeepSeekClient(
      createClient: () => MockClient((request) async {
        requests++;
        expect(request.body, contains(older.fileId));
        expect(request.body, isNot(contains(newer.fileId)));
        return _reply(
          requests == 1
              ? {
                  'questions': [
                    {'label': '1', 'synthesis': false},
                  ],
                }
              : {
                  'answers': [
                    {'label': '1', 'markdown': '第一张题图'},
                  ],
                },
        );
      }),
    );
    await expectLater(
      client.answer(apiKey: 'fixture', messages: prompts),
      throwsA(isA<ChatFailure>()),
    );
    await expectLater(
      client.answer(
        apiKey: 'fixture',
        messages: prompts,
        chooseWorksheetAttachment: (_) async => null,
      ),
      throwsA(isA<ChatCancelled>()),
    );
    expect(requests, 0);
    final reply = await client.answer(
      apiKey: 'fixture',
      messages: prompts,
      chooseWorksheetAttachment: (matches) async {
        expect(requests, 0);
        expect(matches.map((item) => item.sourceIndex), [0, 2]);
        return matches.first;
      },
    );
    expect(reply.answers.single.text, '第一张题图');
  });

  test('文件名更长或指定附件已过期时不回退到其他附件', () async {
    final client = DeepSeekClient(
      createClient: () => throw StateError('不应建立网络请求'),
    );
    for (final file in ['新甲卷.png', '「用甲卷.png」', '甲卷.png']) {
      await expectLater(
        client.answer(
          apiKey: 'fixture',
          messages: [
            ChatMessage(
              ChatRole.user,
              '两张图',
              attachments: [
                _image('甲卷.png', 'expired', expired: true),
                _image('乙卷.png', 'available'),
              ],
            ),
            const ChatMessage(ChatRole.assistant, '回复'),
            ChatMessage(ChatRole.user, '请讲解原图$file 里的第1题。'),
          ],
        ),
        throwsA(
          isA<ChatFailure>().having(
            (failure) => failure.message,
            'message',
            contains(file == '甲卷.png' ? '已过期' : '找不到'),
          ),
        ),
      );
    }
  });

  test('题干仅接受完整原料名称，已知同义名不会重复', () {
    final materials = WorksheetCandidates.readSpecifiedMaterials([
      {'name': '乙酸乙酯', 'smiles': 'CC(=O)OCC'},
      {'name': '图示原料', 'smiles': 'C=C', 'source_kind': 'drawn'},
    ], clause: '乙酰乙酸乙酯与【结构图】');
    expect(materials.map((item) => item.name), ['图示原料', '乙酰乙酸乙酯']);
    final aliases = WorksheetCandidates.readSpecifiedMaterials([
      {'name': '醋酸乙酯', 'smiles': 'CC(=O)OCC'},
      {'name': '乙酸乙酯', 'smiles': 'CC(=O)OCC'},
      {'name': '图示原料', 'smiles': 'C=C', 'source_kind': 'drawn'},
    ], clause: '乙酸乙酯与【结构图】');
    expect(aliases.map((item) => item.name), ['乙酸乙酯', '图示原料']);
  });

  for (final (reaction, reagents, expectedChecks) in [
    ('羰基还原（Wolff–Kishner）', '肼与碱', 0),
    ('羰基还原', 'Clemmensen，Zn(Hg)/HCl', 0),
    ('羰基还原', 'NaBH4', 1),
  ]) {
    test('根据实际还原类型启用醇产物校验 $reagents', () async {
      var checks = 0;
      final reply =
          await DeepSeekClient(
            createClient: () => MockClient(
              (_) async => _reply({
                'route': _route(
                  'O=C1CCCCC1',
                  'C1CCCCC1',
                  reaction: reaction,
                  reagents: reagents,
                ),
              }),
            ),
            checkRouteStructures: (steps) async {
              expect(steps.single.$1, 'simple_carbonyl_reduction');
              checks++;
              return [false];
            },
          ).answer(
            apiKey: 'fixture',
            messages: const [ChatMessage(ChatRole.user, '解释这个羰基反应。')],
          );
      expect(checks, expectedChecks);
      expect(reply.route != null, expectedChecks == 0);
    });
  }

  testWidgets('绘图保留聊天草稿，可明确标记结构为目标产物', (tester) async {
    final platform = _TestWebViewPlatform();
    WebViewPlatform.instance = platform;
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(
      HexaApp(history: _EmptyHistory(), drawMolecules: _sketchDrawing),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '怎么得到它？');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.text('绘图').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('骨架'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('芳香环'));
    await tester.pumpAndSettle();
    expect(find.text('当前工具 · 芳香环'), findsOneWidget);
    await tester.tap(find.byTooltip('元素'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('氧  O'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('虚楔'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(platform.controller.selectedToolSlots, [26, 13, 23, 17]);
    expect(find.text('点按已有键，或从手性中心拖向取代基。'), findsOneWidget);
    await tester.tap(find.text('预览结构'));
    await tester.pumpAndSettle();
    expect(find.text('CCO'), findsOneWidget);
    await tester.tap(find.text('指定用途'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('用作目标产物'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      contains('怎么得到它？\n\n已确认目标产物 SMILES：CCO'),
    );
    await tester.tap(find.text('绘图').hitTestable());
    await tester.pumpAndSettle();
    expect(platform.created, 1);
  });

  testWidgets('通过画布修正目标产物时只回填选中项', (tester) async {
    final platform = _TestWebViewPlatform();
    WebViewPlatform.instance = platform;
    final drawnStructures = <String?>[];
    WorksheetCorrection? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: WorksheetRepairPage(
          initial: const WorksheetCorrection(
            '六、2（目标 2）',
            start: 'C=C',
            target: 'CC=O',
          ),
          image: XFile.fromData(
            base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4'
              'nGMAAQAABQABDQottAAAAABJRU5ErkJggg==',
            ),
            name: '原题.png',
          ),
          draw: (smiles, {required annotate}) {
            drawnStructures.addAll(smiles);
            return _sketchDrawing(smiles, annotate: annotate);
          },
          pickAttachments: (_, _) async => [],
          offlineRecognizer: const OfflineStructure(),
          saveDraft: (correction) async {
            saved = correction;
            return true;
          },
        ),
      ),
    );
    await tester.tap(find.text('修正目标产物'));
    await tester.pumpAndSettle();
    expect(find.text('框选并离线识别'), findsOneWidget);
    expect(find.text('输入物质名称'), findsOneWidget);
    await tester.tap(find.text('在绘图中编辑'));
    await tester.pumpAndSettle();
    expect(platform.controller.sketchLoad, contains('CC=O'));
    await tester.tap(find.byTooltip('对照参考图片'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('收起参考图片'), findsOneWidget);
    final openEditor = platform.controller;
    await tester.tap(find.text('预览结构'));
    await tester.pumpAndSettle();
    final preview = find.byType(AlertDialog);
    expect(
      find.descendant(of: preview, matching: find.text('六、2（目标 2） · 目标产物')),
      findsOneWidget,
    );
    expect(find.text('编辑前'), findsOneWidget);
    expect(find.text('编辑后'), findsOneWidget);
    expect(drawnStructures.reversed.take(2), ['CC=O', 'CCO']);
    expect(platform.controller, same(openEditor));
    expect(saved, isNull);
    await tester.tap(find.text('确认目标产物'));
    await tester.pumpAndSettle();
    final save = find.text('保存修正');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(saved?.label, '六、2（目标 2）');
    expect(saved?.start, 'C=C');
    expect(saved?.target, 'CCO');
  });

  test('WebView 运行失败后重试会重建，单个结构无效时仍复用', () async {
    final platform = _TestWebViewPlatform();
    final original = WebViewPlatform.instance;
    WebViewPlatform.instance = platform;
    if (original != null) {
      addTearDown(() => WebViewPlatform.instance = original);
    }
    final renderer = MoleculeRenderer();
    expect(await renderer.identify(['CCO']), ['identity']);
    platform.controller.reply = '[null]';
    expect(await renderer.identify(['bad']), [null]);
    expect(platform.created, 1);
    platform.controller.terminated = true;
    await expectLater(
      renderer.identify(['CCO']),
      throwsA(isA<PlatformException>()),
    );
    final drawings = await renderer.draw(['CCO'], annotate: false);
    expect(drawings.single?.svg, '<svg/>');
    expect(await renderer.identify(['CCO']), ['identity']);
    expect(platform.created, 2);
  });
}

class _EmptyHistory implements ChatHistory {
  @override
  Future<List<ChatSession>> load() async => [];

  @override
  Future<void> save(List<ChatSession> sessions) async {}
}

Future<List<MoleculeDrawing?>> _sketchDrawing(
  List<String?> smiles, {
  required bool annotate,
}) async => [
  for (final _ in smiles)
    const MoleculeDrawing('<svg viewBox="0 0 10 10"></svg>'),
];

class _TestWebViewPlatform extends WebViewPlatform {
  int created = 0;
  late _TestWebViewController controller;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    created++;
    return controller = _TestWebViewController(params);
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _TestNavigationDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _TestWebViewWidget(params);
}

class _TestWebViewWidget extends PlatformWebViewWidget {
  _TestWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _TestNavigationDelegate extends PlatformNavigationDelegate {
  _TestNavigationDelegate(super.params) : super.implementation();

  PageEventCallback? onFinished;

  @override
  Future<void> setOnPageFinished(PageEventCallback callback) async {
    onFinished = callback;
  }

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback callback,
  ) async {}
}

class _TestWebViewController extends PlatformWebViewController {
  _TestWebViewController(super.params) : super.implementation();

  bool terminated = false;
  String reply = '["identity"]';
  String? sketchLoad;
  final selectedToolSlots = <int>[];
  late _TestNavigationDelegate navigation;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {}

  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async {}

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {
    navigation = handler as _TestNavigationDelegate;
  }

  @override
  Future<void> loadFlutterAsset(String key) async {
    navigation.onFinished?.call('file:///assets/$key');
  }

  @override
  Future<Object> runJavaScriptReturningResult(String javascript) async {
    if (terminated) throw PlatformException(code: 'web_process_terminated');
    if (javascript.startsWith('hexaSketch.load(')) {
      sketchLoad = javascript;
      return '{}';
    }
    if (javascript.startsWith('hexaSketch.selectTool(')) {
      selectedToolSlots.add(
        int.parse(javascript.split('(').last.split(')').first),
      );
      return '{}';
    }
    if (javascript == 'hexaSketch.preview()') return '{"smiles":"CCO"}';
    if (javascript.startsWith('hexaDrawMolecules(')) {
      return '[{"svg":"<svg/>"}]';
    }
    return reply;
  }
}
