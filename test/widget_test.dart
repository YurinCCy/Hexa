import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/chat_attachment.dart';
import 'package:hexa/chat_history.dart';
import 'package:hexa/deepseek.dart';
import 'package:hexa/hexa_typography.dart';
import 'package:hexa/main.dart';
import 'package:hexa/molecule_renderer.dart';
import 'package:hexa/motion_disclosure.dart';
import 'package:hexa/synthesis_route.dart';
import 'package:hexa/synthesis_route_view.dart';
import 'package:hexa/worksheet_correction.dart';
import 'package:hexa/worksheet_attachment_page.dart';
import 'package:hexa/worksheet_scroll.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('输入文字题时只提供常规发送', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'test-key'});
    final models = <String>[];
    final deepSeek = DeepSeekClient(
      createClient: () => MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        models.add(body['model'] as String);
        expect(body['thinking'], {'type': 'disabled'});
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({'markdown': 'Organic chemistry.'}),
                },
                'finish_reason': 'stop',
              },
            ],
          }),
          200,
        );
      }),
    );
    await tester.pumpWidget(
      HexaApp(history: _MemoryHistory(), deepSeek: deepSeek),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('深入解题'), findsNothing);
    final composer = find.byType(TextField);
    await tester.enterText(composer, '解释芳香性');
    await tester.pumpAndSettle();
    expect(find.byTooltip('深入解题'), findsNothing);
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(models, ['deepseek-flash']);
  });

  testWidgets(
    'Online chat shows the AI notice and reports incomplete text batches',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      final history = _MemoryHistory()
        ..sessions = [
          ChatSession('partial-text', false, DateTime(2026), const [
            ChatMessage(ChatRole.user, '解释两个目标'),
            ChatMessage(
              ChatRole.assistant,
              '',
              batchIncomplete: true,
              answers: [QuestionAnswer('目标 A', '仅有目标 A 的说明。')],
            ),
          ]),
        ];
      await tester.pumpWidget(HexaApp(history: history));
      await tester.pumpAndSettle();
      expect(find.text('回答由 AI 生成，可能有错误。'), findsOneWidget);
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('解释两个目标'));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is MarkdownBody &&
              widget.data.contains(worksheetIncompleteNotice),
        ),
        findsOneWidget,
      );
    },
  );

  for (final (reducedMotion, changeWhileScrolling) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    testWidgets(
      '短原题历史跳转后保留会话顶部间距（减弱动态 $reducedMotion，中途更改 $changeWhileScrolling）',
      (tester) async {
        tester.view.physicalSize = const Size(390, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        void reduceMotion() {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
        }

        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        if (reducedMotion) reduceMotion();
        FlutterSecureStorage.setMockInitialValues({
          'deepseek_api_key': 'test-key',
        });
        const title = '短原题历史';
        const label = '重算目标';
        final history = _MemoryHistory()
          ..sessions = [
            ChatSession('short-sheet', false, DateTime(2026), [
              ChatMessage(
                ChatRole.user,
                title,
                attachments: [
                  ChatAttachment(
                    name: '短原题.png',
                    fileId: 'file-api-short-sheet',
                    isImage: true,
                    expiresAt: DateTime.utc(2099),
                  ),
                ],
              ),
              const ChatMessage(
                ChatRole.assistant,
                '',
                answers: [
                  QuestionAnswer(label, '', synthesis: true, routeNote: '待核对。'),
                ],
              ),
              const ChatMessage(
                ChatRole.user,
                '按已确认的结构重算',
                worksheetSourceIndex: 0,
                worksheetCorrection: WorksheetCorrection(
                  label,
                  start: 'CCO',
                  target: 'CC=O',
                ),
              ),
              ChatMessage(
                ChatRole.assistant,
                '',
                answers: [
                  QuestionAnswer(
                    label,
                    '',
                    synthesis: true,
                    route: SynthesisRoute(
                      const MoleculeStructure('乙醇', 'CCO'),
                      [
                        const SynthesisStep(
                          '氧化',
                          '',
                          MoleculeStructure('乙醛', 'CC=O'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              for (var turn = 0; turn < 8; turn++) ...[
                ChatMessage(ChatRole.user, '第 $turn 轮追问'),
                ChatMessage(ChatRole.assistant, '追问答复。'.padRight(80, '解')),
              ],
            ]),
          ];
        await tester.pumpWidget(
          HexaApp(
            history: history,
            drawMolecules: (smiles, {required annotate}) async => [
              for (final _ in smiles)
                const MoleculeDrawing('<svg viewBox="0 0 10 10"></svg>'),
            ],
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('历史对话'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, title));
        await tester.pumpAndSettle();

        final list = find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable && widget.axisDirection == AxisDirection.up,
        );
        final first = find.text(title);
        await tester.scrollUntilVisible(first, 300, scrollable: list);
        WorksheetScrollPosition currentPosition() =>
            tester.state<ScrollableState>(list).position
                as WorksheetScrollPosition;
        Future<void> goToStart() async {
          final position = currentPosition();
          position.jumpTo(position.maxScrollExtent);
          await tester.pumpAndSettle();
          position.jumpTo(position.maxScrollExtent);
          await tester.pumpAndSettle();
        }

        await goToStart();
        final initialTop = tester.getTopLeft(first).dy;
        expect(first.hitTestable(), findsOneWidget);
        final latest = find.text('查看最新答案').hitTestable();
        if (!reducedMotion && !changeWhileScrolling) {
          await tester.tap(latest);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 48));
          expect(currentPosition().answerScrollTarget, isNotNull);
          final gesture = await tester.startGesture(tester.getCenter(list));
          await tester.pump();
          expect(currentPosition().answerScrollTarget, isNull);
          await gesture.moveBy(const Offset(0, 44));
          await gesture.up();
          await tester.pumpAndSettle();
          await goToStart();
        }
        await tester.tap(latest);
        if (changeWhileScrolling) {
          await tester.pump();
          expect(currentPosition().answerScrollTarget, isNotNull);
          reduceMotion();
          await tester.pump();
          await tester.pump();
          expect(currentPosition().answerScrollTarget, isNull);
        }
        await tester.pumpAndSettle();
        expect(find.text(label).hitTestable(), findsOneWidget);

        await goToStart();
        expect(tester.getTopLeft(first).dy, closeTo(initialTop, 0.5));
      },
    );
  }

  for (final (hasPending, reducedMotion) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    testWidgets('重算摘要展开和答案跳转（待处理 $hasPending，减弱动态 $reducedMotion）', (
      tester,
    ) async {
      tester.view.physicalSize = hasPending
          ? const Size(360, 640)
          : const Size(390, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      if (hasPending) {
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      if (reducedMotion) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
      }
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      const title = '滚动定位验收对话';
      const sourceIndex = 4;
      const first = '六、2（目标 1）';
      const second = '六、2（目标 2）';
      const pending = '六、3';
      const firstNote = '第一项目标的原始核对说明。\n请重新查看题干。\n请核对起始物。\n请核对目标产物。';
      const archivedSmiles = 'CC(C)=O';
      final historyDrawing = Completer<void>();
      const correction = WorksheetCorrection(
        first,
        start: 'CCO',
        target: 'CC=O',
      );
      final photo = ChatAttachment(
        name: '原题.png',
        fileId: 'file-api-worksheet-summary',
        isImage: true,
        expiresAt: DateTime.utc(2099),
      );
      ChatMessage result(String label, String name) => ChatMessage(
        ChatRole.assistant,
        '',
        answers: [
          QuestionAnswer(
            label,
            '',
            synthesis: true,
            route: SynthesisRoute(const MoleculeStructure('乙醇', 'CCO'), [
              SynthesisStep('氧化', '', MoleculeStructure(name, 'CC=O')),
            ]),
          ),
        ],
      );
      final history = _MemoryHistory()
        ..sessions = [
          ChatSession.parse(
            ChatSession('sheet-summary', false, DateTime(2026), [
              const ChatMessage(ChatRole.user, title),
              ChatMessage(ChatRole.assistant, '旧回答。'.padRight(170, '解')),
              const ChatMessage(ChatRole.user, '继续复习'),
              ChatMessage(ChatRole.assistant, '旧追问答复。'.padRight(120, '解')),
              ChatMessage(ChatRole.user, '需要结构修正的整页题图', attachments: [photo]),
              ChatMessage(
                ChatRole.assistant,
                worksheetIncompleteNotice,
                answers: [
                  const QuestionAnswer(
                    first,
                    '',
                    synthesis: true,
                    routeNote: firstNote,
                  ),
                  const QuestionAnswer(
                    second,
                    '',
                    synthesis: true,
                    route: SynthesisRoute(MoleculeStructure('异丙醇', 'CC(O)C'), [
                      SynthesisStep(
                        '氧化',
                        '',
                        MoleculeStructure('旧路线产物', archivedSmiles),
                      ),
                    ]),
                  ),
                  if (hasPending)
                    const QuestionAnswer(
                      pending,
                      '',
                      synthesis: true,
                      routeNote: '仍需确认第三题的结构。',
                    ),
                  if (hasPending)
                    const QuestionAnswer(
                      '六、4',
                      '',
                      synthesis: true,
                      routeNote: '第四题待核对。',
                    ),
                ],
              ),
              const ChatMessage(
                ChatRole.user,
                '第一次修正',
                worksheetSourceIndex: sourceIndex,
                worksheetCorrection: correction,
              ),
              result(first, '上一次重算产物'),
              for (var turn = 0; turn < 9; turn++) ...[
                ChatMessage(ChatRole.user, '第 $turn 轮追问'),
                ChatMessage(
                  ChatRole.assistant,
                  '第 $turn 轮追问答复。'.padRight(95, '解'),
                ),
              ],
              const ChatMessage(
                ChatRole.user,
                '修正目标二',
                worksheetSourceIndex: sourceIndex,
                worksheetCorrection: WorksheetCorrection(
                  second,
                  start: 'CCO',
                  target: 'CC=O',
                ),
              ),
              result(second, '目标二最新产物'),
              const ChatMessage(
                ChatRole.user,
                '再次修正',
                worksheetSourceIndex: sourceIndex,
                worksheetCorrection: correction,
              ),
              result(first, '目标一最新产物'),
            ]).toJson(),
          )!,
        ];
      await tester.pumpWidget(
        HexaApp(
          history: history,
          drawMolecules: (smiles, {required annotate}) async {
            if (smiles.contains(archivedSmiles)) await historyDrawing.future;
            return [
              for (final _ in smiles)
                const MoleculeDrawing('<svg viewBox="0 0 10 10"></svg>'),
            ];
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, title));
      await tester.pumpAndSettle();

      final list = find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.up,
      );
      final summary = find.text('2 个目标已重算');
      Future<void> tapInView(Finder control) async {
        await Scrollable.ensureVisible(tester.element(control), alignment: 0.5);
        await tester.pumpAndSettle();
        await tester.tap(control.hitTestable());
        await tester.pumpAndSettle();
      }

      await tester.scrollUntilVisible(summary, 300, scrollable: list);
      await tester.pumpAndSettle();
      expect(summary, findsOneWidget);
      expect(find.text(worksheetIncompleteNotice), findsNothing);
      expect(find.text(firstNote), findsNothing);
      expect(
        find.text('仍需确认第三题的结构。'),
        hasPending ? findsOneWidget : findsNothing,
      );
      expect(find.text('目标一最新产物'), findsNothing);
      final originalSummary = find.byKey(
        const PageStorageKey<Object>(('sheet-summary', sourceIndex + 1)),
      );
      expect(
        find.descendant(of: originalSummary, matching: find.text('2 个待处理')),
        hasPending ? findsOneWidget : findsNothing,
      );
      expect(
        find.descendant(of: originalSummary, matching: find.byTooltip('题目导航')),
        hasPending ? findsOneWidget : findsNothing,
      );
      expect(find.text('题目导航'), findsNothing);
      final latest = find.descendant(
        of: originalSummary,
        matching: find.widgetWithText(FilledButton, '查看最新答案'),
      );
      final lastIndex = history.sessions.single.messages.length - 1;
      Finder reply(int index) => find.byWidgetPredicate(
        (widget) => widget is Align && widget.key == ValueKey(index),
      );
      void expectReached(Finder heading, ScrollPosition position) {
        expect(heading.hitTestable(), findsOneWidget);
        if (position.extentBefore > 0.5) {
          final distance =
              tester.getTopLeft(heading).dy - tester.getTopLeft(list).dy;
          expect(distance, inInclusiveRange(-1, 24));
        }
      }

      await Scrollable.ensureVisible(tester.element(latest), alignment: 0.5);
      await tester.pumpAndSettle();
      final position = tester.state<ScrollableState>(list).position;
      final scrolling = position.isScrollingNotifier;
      final phases = <bool>[];
      void recordScroll() => phases.add(scrolling.value);
      scrolling.addListener(recordScroll);
      final latestHeading = find.descendant(
        of: reply(lastIndex - 2),
        matching: find.text(second),
      );
      expect(latestHeading, findsNothing);
      final start = position.pixels;
      Map<int, double> visibleFollowUps() => {
        for (var turn = 0; turn < 9; turn++)
          if (find.text('第 $turn 轮追问').hitTestable().evaluate().isNotEmpty)
            turn: tester.getTopLeft(find.text('第 $turn 轮追问')).dy,
      };
      await tester.tap(latest.hitTestable());
      await tester.pump();
      if (reducedMotion) {
        expectReached(latestHeading, position);
      } else {
        expect(position.pixels, closeTo(start, 0.5));
        var previous = start;
        var previousFollowUps = visibleFollowUps();
        double? previousHeadingTop;
        var movingFrames = 0;
        for (var frame = 0; frame < 180 && scrolling.value; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          final next = position.pixels;
          final followUps = visibleFollowUps();
          for (final MapEntry(key: turn, value: top) in followUps.entries) {
            final previousTop = previousFollowUps[turn];
            if (previousTop != null) {
              expect(
                top,
                lessThanOrEqualTo(previousTop + 1),
                reason: '追问 $turn 在第 $frame 帧回退',
              );
            }
          }
          previousFollowUps = followUps;
          if (latestHeading.evaluate().isNotEmpty) {
            final headingTop = tester.getTopLeft(latestHeading).dy;
            if (previousHeadingTop != null) {
              expect(headingTop, lessThanOrEqualTo(previousHeadingTop + 1));
            }
            previousHeadingTop = headingTop;
          }
          if (previous - next > 0.5) movingFrames++;
          previous = next;
        }
        expect(movingFrames, greaterThan(4));
        expect(scrolling.value, isFalse);
      }
      await tester.pumpAndSettle();
      scrolling.removeListener(recordScroll);
      expect(phases, reducedMotion ? isEmpty : [true, false]);
      expectReached(latestHeading, position);
      expect(find.text('上一次重算产物'), findsNothing);

      await tester.scrollUntilVisible(summary, 300, scrollable: list);
      await tester.pumpAndSettle();
      final expand = find.descendant(
        of: originalSummary,
        matching: find.text('展开原题记录'),
      );
      await Scrollable.ensureVisible(tester.element(expand), alignment: 0.10);
      await tester.pumpAndSettle();
      final viewport = tester.getRect(list);
      expect(tester.getCenter(expand).dy, greaterThan(viewport.center.dy));
      final collapsedHeight = tester.getSize(originalSummary).height;
      final initialHeader = tester.getTopLeft(summary).dy;
      final collapse = find.descendant(
        of: originalSummary,
        matching: find.text('收起原题记录'),
      );
      await tester.tap(expand.hitTestable());
      await tester.pump();
      if (!reducedMotion) {
        expect(
          tester.getSize(originalSummary).height,
          closeTo(collapsedHeight, 1),
        );
        await tester.pump(const Duration(milliseconds: 100));
        final growingHeight = tester.getSize(originalSummary).height;
        expect(growingHeight, greaterThan(collapsedHeight));
        final movingHeader = tester.getTopLeft(summary).dy;
        await tester.pump();
        expect(tester.getTopLeft(summary).dy, closeTo(movingHeader, 0.5));
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          tester.getSize(originalSummary).height,
          greaterThan(growingHeight),
        );
        if (!hasPending) {
          final openingHeight = tester.getSize(originalSummary).height;
          final headerBeforeReverse = tester.getTopLeft(summary).dy;
          await tester.tap(collapse.hitTestable());
          await tester.pump();
          expect(
            tester.getSize(originalSummary).height,
            closeTo(openingHeight, 1),
          );
          await tester.pump(const Duration(milliseconds: 90));
          final closingHeight = tester.getSize(originalSummary).height;
          expect(closingHeight, lessThan(openingHeight));
          expect(
            tester.getTopLeft(summary).dy,
            closeTo(headerBeforeReverse, 1),
          );
          await tester.tap(expand.hitTestable());
          await tester.pump();
          expect(
            tester.getSize(originalSummary).height,
            closeTo(closingHeight, 1),
          );
        }
      } else {
        expect(
          tester.getSize(originalSummary).height,
          greaterThan(collapsedHeight),
        );
      }
      await tester.pump(const Duration(milliseconds: 350));
      final headerBeforeDrawing = tester.getTopLeft(summary).dy;
      historyDrawing.complete();
      await tester.pumpAndSettle();
      final settledHeader = tester.getTopLeft(summary).dy;
      expect(summary.hitTestable(), findsOneWidget);
      expect(settledHeader, greaterThan(viewport.top + 24));
      expect(settledHeader, lessThan(initialHeader));
      expect(settledHeader, closeTo(headerBeforeDrawing, 1));
      expect(find.text(firstNote).hitTestable(), findsOneWidget);
      await tester.tap(collapse.hitTestable());
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(summary).dy, closeTo(settledHeader, 1));
      expect(find.text(firstNote), findsNothing);
      await tester.tap(expand.hitTestable());
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(summary).dy, closeTo(settledHeader, 1));
      expect(find.text(firstNote).hitTestable(), findsOneWidget);
      final firstResult = find.descendant(
        of: originalSummary,
        matching: find.widgetWithText(TextButton, first),
      );
      await Scrollable.ensureVisible(
        tester.element(firstResult),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(firstResult.hitTestable());
      await tester.pumpAndSettle();
      expectReached(
        find.descendant(of: reply(lastIndex), matching: find.text(first)),
        position,
      );
      final original = find.descendant(
        of: reply(lastIndex),
        matching: find.text('查看原题记录'),
      );
      await tapInView(original);
      expect(find.text('原题记录'), findsOneWidget);
      expect(find.text('原题.png'), findsOneWidget);
      expect(find.text(firstNote), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final mode in ['全部', '停止', '仅目标 2']) {
    testWidgets('从待重算卡片提交并保留未完成草稿（$mode）', (tester) async {
      final cancelSecond = mode == '停止';
      final selectedOnly = mode == '仅目标 2';
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      const title = '批量重算的原题';
      const first = '第 2 题（目标 1）';
      const second = '第 2 题（目标 2）';
      const pending = '第 3 题';
      final chat = ChatSession('batch-repair', false, DateTime.now(), [
        ChatMessage(
          ChatRole.user,
          title,
          attachments: [
            ChatAttachment(
              name: '题图.png',
              fileId: 'file-api-batch',
              isImage: true,
              expiresAt: DateTime.utc(2099),
            ),
          ],
        ),
        const ChatMessage(
          ChatRole.assistant,
          '',
          answers: [
            QuestionAnswer(first, '', synthesis: true, routeNote: '待核对。'),
            QuestionAnswer(second, '', synthesis: true, routeNote: '待核对。'),
            QuestionAnswer(pending, '', synthesis: true, routeNote: '待核对。'),
          ],
        ),
      ]);
      chat.worksheetDrafts.addAll({
        (0, first): const WorksheetCorrection(
          first,
          start: 'CCO',
          target: 'CC=O',
        ),
        (0, second): const WorksheetCorrection(
          second,
          start: 'CCO',
          target: 'CC(=O)O',
        ),
        (0, pending): const WorksheetCorrection(
          pending,
          targetDescription: '取代位置待定',
        ),
      });
      final history = _MemoryHistory()..sessions = [chat];
      final sent = <String>[];
      final hold = Completer<http.Response>();
      await tester.pumpWidget(
        HexaApp(
          history: history,
          deepSeek: DeepSeekClient(
            identifyMolecules: (smiles) async => smiles,
            createClient: () => MockClient((request) async {
              final payload = jsonEncode(jsonDecode(request.body));
              expect(payload, contains('file-api-batch'));
              expect(payload, isNot(contains('取代位置待定')));
              final label = payload.contains(first) ? first : second;
              final target = label == first ? 'CC=O' : 'CC(=O)O';
              expect(payload, contains(label));
              expect(payload, isNot(contains(label == first ? second : first)));
              expect(payload, contains(target));
              sent.add(label);
              if (cancelSecond && label == second) return hold.future;
              return http.Response(
                jsonEncode({
                  'choices': [
                    {
                      'finish_reason': 'stop',
                      'message': {
                        'content': jsonEncode({
                          'answers': [
                            {
                              'label': label,
                              'synthesis': true,
                              'markdown': '核对后的解析',
                              'route': {
                                'start': {'name': '乙醇', 'smiles': 'CCO'},
                                'steps': [
                                  {
                                    'reaction': '氧化',
                                    'product': {'name': '产物', 'smiles': target},
                                  },
                                ],
                              },
                            },
                          ],
                        }),
                      },
                    },
                  ],
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }),
          ),
          drawMolecules: (smiles, {required annotate}) async => [
            for (final _ in smiles)
              const MoleculeDrawing('<svg viewBox="0 0 10 10"></svg>'),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '未发送的文字');
      await tester.pumpAndSettle();
      final action = selectedOnly
          ? find.text('发送修正并重算').last
          : find.text('重算已保存的 2 项');
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      await tester.tap(action);
      if (cancelSecond) {
        for (var i = 0; i < 30 && sent.length < 2; i++) {
          await tester.pump(const Duration(milliseconds: 30));
        }
        await tester.tap(find.byTooltip('停止请求'));
      }
      await tester.pumpAndSettle();
      expect(sent, selectedOnly ? [second] : [first, second]);
      expect(
        chat.worksheetDrafts.keys,
        selectedOnly
            ? [(0, first), (0, pending)]
            : cancelSecond
            ? [(0, second), (0, pending)]
            : [(0, pending)],
      );
      expect(chat.messages.length, cancelSecond || selectedOnly ? 4 : 6);
      expect(chat.messages[2].worksheetSourceIndex, 0);
      expect(
        chat.messages[2].worksheetCorrection?.label,
        selectedOnly ? second : first,
      );
      expect(
        chat.messages[3].answers.single.route?.steps.last.product.smiles,
        selectedOnly ? 'CC(=O)O' : 'CC=O',
      );
      if (!cancelSecond && !selectedOnly) {
        expect(chat.messages[4].worksheetCorrection?.label, second);
        expect(
          chat.messages[5].answers.single.route?.steps.last.product.smiles,
          'CC(=O)O',
        );
      }
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        '未发送的文字',
      );
    });
  }

  testWidgets('中文名称可核对，多目标修正独立保存且可重开', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'test-key'});
    tester.view.physicalSize = const Size(840, 940);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const title = '多目标题图';
    const first = '第 2 题（目标 1）';
    const second = '第 2 题（目标 2）';
    const note = '苯环上有两个甲基，需查清位置';
    final history = _MemoryHistory()
      ..sessions = [
        ChatSession('separate-repairs', false, DateTime.now(), [
          ChatMessage(
            ChatRole.user,
            title,
            attachments: [
              ChatAttachment(
                name: '题图.png',
                fileId: 'file-api-fixture-origin',
                isImage: true,
                expiresAt: DateTime.utc(2099),
              ),
            ],
          ),
          const ChatMessage(
            ChatRole.assistant,
            '',
            answers: [
              QuestionAnswer(first, '', synthesis: true, routeNote: '端点待核对。'),
              QuestionAnswer(second, '', synthesis: true, routeNote: '端点待核对。'),
            ],
          ),
        ]),
      ];
    final drawn = <String?>[];
    var networkCalls = 0;
    Future<void> openHistory() async {
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }

    Future<void> openCard(int index, String endpoint) async {
      final card = find.text('修正结构').at(index);
      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pumpAndSettle();
      await tester.tap(find.text('修正$endpoint'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('输入物质名称'));
      await tester.pumpAndSettle();
    }

    HexaApp app(Key key) => HexaApp(
      key: key,
      history: history,
      deepSeek: DeepSeekClient(
        createClient: () {
          networkCalls++;
          throw StateError('Saving should not open a network client');
        },
      ),
      drawMolecules: (smiles, {required annotate}) async {
        drawn.addAll(smiles);
        return [
          for (final _ in smiles)
            const MoleculeDrawing('<svg viewBox="0 0 10 10"></svg>'),
        ];
      },
    );
    await tester.pumpWidget(app(const ValueKey('before')));
    await tester.pumpAndSettle();
    await openHistory();
    await openCard(0, '起始物');
    await tester.enterText(find.byType(TextField), '丙醇');
    await tester.pump();
    await tester.tap(find.text('查找结构'));
    await tester.pumpAndSettle();
    expect(drawn, isEmpty);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '确认起始物'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('1-丙醇'));
    await tester.pumpAndSettle();
    expect(drawn, ['CCCO']);
    await tester.tap(find.text('确认起始物'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存修正'));
    await tester.pumpAndSettle();
    expect(find.text('起始物已确认 · 目标待核对'), findsOneWidget);

    await openCard(1, '目标产物');
    await tester.enterText(find.byType(TextField), note);
    await tester.pump();
    await tester.tap(find.text('查找结构'));
    await tester.pumpAndSettle();
    expect(drawn, ['CCCO']);
    expect(find.textContaining('本机词表未能确定结构'), findsOneWidget);
    expect(find.textContaining('确认结构后才能重算'), findsOneWidget);
    await tester.tap(find.text('仅保存文字备注'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '仅重算本题'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('保存修正'));
    await tester.pumpAndSettle();
    expect(networkCalls, 0);

    final restored = ChatSession.parse(
      jsonDecode(jsonEncode(history.sessions.single.toJson())),
    )!;
    expect(restored.messages, hasLength(2));
    expect(restored.worksheetDrafts[(0, first)]?.start, 'CCCO');
    expect(restored.worksheetDrafts[(0, first)]?.startDescription, '1-丙醇');
    expect(restored.worksheetDrafts[(0, first)]?.target, isNull);
    expect(restored.worksheetDrafts[(0, second)]?.target, isNull);
    expect(restored.worksheetDrafts[(0, second)]?.targetDescription, note);
    history.sessions = [restored];
    await tester.pumpWidget(app(const ValueKey('reopened')));
    await tester.pumpAndSettle();
    await openHistory();
    expect(find.text('起始物已确认 · 目标待核对'), findsOneWidget);
    expect(find.text('有待核对的备注'), findsOneWidget);
    await tester.tap(find.text('修正结构').first);
    await tester.pumpAndSettle();
    expect(find.text('1-丙醇\nCCCO'), findsOneWidget);
    expect(find.textContaining(note), findsNothing);
  });

  for (final (platform, offlineAvailable) in [
    (TargetPlatform.android, true),
    (TargetPlatform.android, false),
    (TargetPlatform.iOS, true),
    (TargetPlatform.iOS, false),
  ]) {
    testWidgets('附件菜单按模型可用性显示在 $platform（离线可用 $offlineAvailable）', (
      tester,
    ) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('hexa/offline_structure');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'available');
        return offlineAvailable;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(HexaApp(history: _MemoryHistory()));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('添加附件'));
      await tester.pumpAndSettle();
      expect(
        find.text('离线识别分子'),
        offlineAvailable ? findsOneWidget : findsNothing,
      );
      expect(find.text('在线识别分子（DeepSeek）'), findsNothing);
      expect(find.text('输入 SMILES'), findsOneWidget);
      expect(find.text('选择图片'), findsOneWidget);
      expect(find.text('选择文件'), findsOneWidget);
    });
  }

  testWidgets(
    'Shows confirmed worksheet structures while distinguishing recalculation failures',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      const title = '按图制备产物';
      const label = '六、2（目标 2）';
      const typedRetry = '我确认的目标结构完全正确。请重算六、2（目标2）';
      final session = ChatSession(
        'worksheet-correction',
        false,
        DateTime.now(),
        [
          ChatMessage(
            ChatRole.user,
            title,
            attachments: [
              ChatAttachment(
                name: '题图.png',
                fileId: 'file-api-repair',
                isImage: true,
                expiresAt: DateTime.utc(2099),
              ),
            ],
          ),
          const ChatMessage(
            ChatRole.assistant,
            '',
            answers: [
              QuestionAnswer('六、2（目标 1）', '原来的说明保留。'),
              QuestionAnswer(label, '', synthesis: true, routeNote: '构型待核对。'),
            ],
          ),
        ],
      );
      final history = _MemoryHistory()..sessions = [session];
      var calls = 0;
      await tester.pumpWidget(
        HexaApp(
          history: history,
          deepSeek: DeepSeekClient(
            createClient: () => MockClient((request) async {
              calls++;
              final data = jsonDecode(request.body) as Map;
              expect(jsonEncode(data), contains('file-api-repair'));
              expect(jsonEncode(data), contains(label));
              expect(jsonEncode(data), isNot(contains('原来的说明保留')));
              if (calls == 1) return http.Response('', 500);
              if (calls == 3) {
                expect(jsonEncode(data), contains('上次路线实际给出的末端结构是 CC=O'));
              }
              return http.Response(
                jsonEncode({
                  'choices': [
                    {
                      'finish_reason': 'stop',
                      'message': {
                        'content': jsonEncode({
                          'answers': [
                            {
                              'label': label,
                              'synthesis': true,
                              if (calls == 4 || calls == 5) ...{
                                'route_note': '还需要你再把产物的结构发一遍。',
                                'source_start': 'C=C',
                                'source_target': 'CCO',
                              } else ...{
                                'markdown': '对照确认结构作答。',
                                'route': {
                                  'start': {'name': '乙烯', 'smiles': 'C=C'},
                                  'steps': [
                                    {
                                      'reaction': '水合',
                                      'conditions': '水，酸催化',
                                      'product': {
                                        'name': '乙醇',
                                        'smiles': calls <= 3 ? 'CC=O' : 'CCO',
                                      },
                                    },
                                  ],
                                },
                              },
                            },
                          ],
                        }),
                      },
                    },
                  ],
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }),
            identifyMolecules: (smiles) async => smiles,
          ),
          drawMolecules: (smiles, {required annotate}) async => [
            for (final value in smiles)
              if (value == 'C=C' || value == 'CCO')
                const MoleculeDrawing('<svg viewBox="0 0 100 100"></svg>')
              else
                null,
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(find.text('发送修正并重算'), findsNothing);
      expect(find.text('构型待核对。'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '保留这条草稿');
      await tester.pumpAndSettle();
      await tester.tap(find.text('修正结构'));
      await tester.pumpAndSettle();
      for (final (action, confirm, smiles) in [
        ('修正起始物', '确认起始物', 'C=C'),
        ('修正目标产物', '确认目标产物', 'CCO'),
      ]) {
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), smiles);
        await tester.pump();
        await tester.tap(find.text('预览结构'));
        await tester.pumpAndSettle();
        expect(find.text('SMILES 预览结构'), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        await tester.tap(find.text(confirm));
        await tester.pumpAndSettle();
      }
      expect(calls, 0);
      await tester.tap(find.text('保存修正'));
      await tester.pumpAndSettle();
      expect(calls, 0);
      final sendCorrection = find.text('发送修正并重算');
      expect(sendCorrection, findsOneWidget);
      final confirmed = find.text('结构核对完成');
      expect(confirmed, findsOneWidget);
      expect(find.text('题设原料和目标产物均已确认，等待重算合成路线。'), findsOneWidget);
      expect(find.text('构型待核对。'), findsNothing);
      expect(find.text('补传近照'), findsNothing);
      final statusCard = tester
          .element(confirmed)
          .findAncestorWidgetOfExactType<DecoratedBox>()!;
      expect(
        find.descendant(
          of: find.byWidget(statusCard),
          matching: sendCorrection,
        ),
        findsOneWidget,
      );
      final notice = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(notice.behavior, SnackBarBehavior.floating);
      expect(notice.shape, isA<RoundedRectangleBorder>());
      expect(
        notice.backgroundColor,
        Theme.of(tester.element(confirmed)).colorScheme.surfaceContainerLowest,
      );
      expect(
        (statusCard.decoration as BoxDecoration).color,
        const Color(0xffe4f4e7),
      );
      await tester.tap(sendCorrection);
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(session.worksheetDrafts[(0, label)]?.target, 'CCO');
      await tester.tap(sendCorrection);
      await tester.pumpAndSettle();
      expect(calls, 3);
      final failed = find.text('本次未生成通过核验的路线');
      expect(failed.hitTestable(), findsOneWidget);
      expect(find.text('生成路线的最后一步产物与已确认目标不一致。'), findsOneWidget);
      expect(find.text('题设原料和目标产物已确认。'), findsWidgets);
      expect(find.text('当前识别候选 · 待人工确认'), findsNothing);
      expect(find.text('补传近照'), findsNothing);
      final failedCard = tester
          .element(failed)
          .findAncestorWidgetOfExactType<DecoratedBox>()!;
      final retryRoute = find.descendant(
        of: find.byWidget(failedCard),
        matching: find.text('使用已确认结构重试'),
      );
      expect(retryRoute, findsOneWidget);
      await tester.ensureVisible(retryRoute);
      await tester.pumpAndSettle();
      await tester.tap(retryRoute);
      await tester.pumpAndSettle();
      expect(calls, 5);
      expect(find.text('本次未生成通过核验的路线'), findsOneWidget);
      expect(find.textContaining('再把产物的结构发一遍'), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '保留这条草稿',
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), typedRetry);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(calls, 6);
      expect(find.text('使用已确认结构重试'), findsNothing);
      final saved = ChatSession.parse(history.sessions.single.toJson())!;
      expect(saved.messages[1].answers, hasLength(2));
      expect(saved.messages[2].worksheetSourceIndex, 0);
      final correction = saved.messages[2].worksheetCorrection;
      expect(correction, isA<WorksheetCorrection>());
      expect(correction?.label, label);
      expect(correction?.start, 'C=C');
      expect(correction?.target, 'CCO');
      expect(saved.worksheetDrafts, isEmpty);
      expect(saved.messages[1].answers.first.text, '原来的说明保留。');
      expect(saved.messages[saved.messages.length - 2].text, typedRetry);
      expect(saved.messages[saved.messages.length - 2].worksheetSourceIndex, 0);
      expect(
        saved.messages[saved.messages.length - 2].worksheetCorrection?.target,
        'CCO',
      );
      expect(
        saved.messages.last.answers.single.route?.steps.single.product.smiles,
        'CCO',
      );
    },
  );

  testWidgets('Asks which worksheet to retry when two saved targets match', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'test-key'});
    const label = '六、2（目标 2）';
    const correction = WorksheetCorrection(label, start: 'C=C', target: 'CCO');
    final session = ChatSession('ambiguous-retry', false, DateTime.now(), [
      for (final (name, id) in [
        ('甲卷.png', 'file-a'),
        ('乙卷.png', 'file-b'),
      ]) ...[
        ChatMessage(
          ChatRole.user,
          name,
          attachments: [
            ChatAttachment(
              name: name,
              fileId: id,
              isImage: true,
              expiresAt: DateTime.utc(2099),
            ),
          ],
        ),
        const ChatMessage(
          ChatRole.assistant,
          '',
          answers: [
            QuestionAnswer(label, '', synthesis: true, routeNote: '路线待核对。'),
          ],
        ),
      ],
    ]);
    session.worksheetDrafts[(0, label)] = correction;
    session.worksheetDrafts[(2, label)] = correction;
    final history = _MemoryHistory()..sessions = [session];
    final requests = <String>[];
    await tester.pumpWidget(
      HexaApp(
        history: history,
        deepSeek: DeepSeekClient(
          createClient: () => MockClient((request) async {
            requests.add(request.body);
            return http.Response('', 500);
          }),
          identifyMolecules: (smiles) async => smiles,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('历史对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('甲卷.png').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '重算六、2（目标2）');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    final choice = find.text('第 2 条提问 · 乙卷.png');
    expect(find.text('要重算哪个目标？'), findsOneWidget);
    expect(requests, isEmpty);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    expect(requests, hasLength(1));
    expect(requests.single, contains('file-b'));
    expect(requests.single, isNot(contains('file-a')));
    expect(session.worksheetDrafts, hasLength(2));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '重算六、2（目标2）',
    );
  });

  testWidgets('同名题图先选择，回答保存所选原题来源', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'test-key'});
    final session = ChatSession('named-file', false, DateTime.now(), [
      for (final (question, file) in [
        ('最初题图', 'older'),
        ('另一份题图', 'newer'),
      ]) ...[
        ChatMessage(
          ChatRole.user,
          question,
          attachments: [
            ChatAttachment(
              name: '试卷.png',
              fileId: 'file-api-$file',
              isImage: true,
              expiresAt: DateTime.utc(2099),
            ),
          ],
        ),
        const ChatMessage(ChatRole.assistant, '旧回答'),
      ],
    ]);
    final history = _MemoryHistory()..sessions = [session];
    final requests = <String>[];
    await tester.pumpWidget(
      HexaApp(
        history: history,
        deepSeek: DeepSeekClient(
          createClient: () => MockClient((request) async {
            requests.add(request.body);
            return requests.length == 1
                ? _reply(
                    '',
                    questions: [
                      {'label': '1', 'synthesis': false},
                    ],
                  )
                : _reply(
                    '',
                    answers: [
                      {'label': '1', 'markdown': '所选试卷答案'},
                    ],
                  );
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('历史对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最初题图'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '请讲解试卷.png 里的第1题。');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('选择本次要使用的原题附件'), findsOneWidget);
    expect(requests, isEmpty);
    await tester.tap(find.text('第 1 次提问 · 附件 1'));
    await tester.pumpAndSettle();
    expect(requests, hasLength(2));
    expect(requests.every((body) => body.contains('file-api-older')), isTrue);
    expect(requests.any((body) => body.contains('file-api-newer')), isFalse);
    final restored = ChatSession.parse(session.toJson())!;
    expect(restored.messages[4].worksheetSourceIndex, 0);
    expect(restored.messages[5].answers.single.text, '所选试卷答案');
  });

  testWidgets(
    'Shows worksheet candidates and confirms each named material separately',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      tester.view.physicalSize = const Size(840, 940);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const title = '多原料题图';
      const label = '七、3';
      const targetSmiles = 'CC(=O)C(CC)Cc1ccccc1';
      final chat = ChatSession('many-starts', false, DateTime.now(), [
        ChatMessage(
          ChatRole.user,
          title,
          attachments: [
            ChatAttachment(
              name: '题图.png',
              fileId: 'file-api-multi-worksheet',
              isImage: true,
              expiresAt: DateTime.utc(2099),
            ),
          ],
        ),
        const ChatMessage(
          ChatRole.assistant,
          '',
          answers: [
            QuestionAnswer(
              label,
              '',
              synthesis: true,
              routeNote: '原料存在疑问。',
              reviewCandidates: WorksheetCandidates(
                materials: [
                  MoleculeStructure('乙酰乙酸乙酯', 'CC(=O)CC(=O)OCC'),
                  MoleculeStructure('苯', 'c1ccccc1'),
                ],
                target: MoleculeStructure('目标酮', targetSmiles),
              ),
            ),
          ],
        ),
      ]);
      final restored = ChatSession.parse(
        jsonDecode(jsonEncode(chat.toJson())),
      )!;
      final history = _MemoryHistory()..sessions = [restored];
      await tester.pumpWidget(
        HexaApp(
          history: history,
          drawMolecules: (smiles, {required annotate}) async => [
            for (final _ in smiles)
              const MoleculeDrawing('<svg viewBox="0 0 10 10"></svg>'),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(find.text('当前识别候选 · 待人工确认'), findsOneWidget);
      expect(find.text('原料 1 · 乙酰乙酸乙酯'), findsOneWidget);
      expect(find.text('原料 2 · 苯'), findsOneWidget);
      expect(find.text('目标产物 · 目标酮'), findsOneWidget);
      await tester.tap(find.text('查看候选结构'));
      await tester.pumpAndSettle();
      final separatorGap =
          tester.getTopLeft(find.text('查看候选结构')).dy -
          tester.getBottomLeft(find.text('目标产物 · 目标酮')).dy;
      expect(separatorGap, greaterThanOrEqualTo(24));
      expect(find.byType(SvgPicture), findsNWidgets(3));
      final disclosure = find.text('查看候选结构');
      await Scrollable.ensureVisible(
        tester.element(disclosure),
        alignment: 0.35,
      );
      await tester.pumpAndSettle();
      await tester.tap(disclosure.hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(SvgPicture), findsNothing);

      Future<void> tapLabel(String label) async {
        final action = find.text(label);
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
      }

      Future<void> confirm(String name) async {
        await tapLabel('修正$name');
        expect(find.text('结构重绘'), findsOneWidget);
        await tapLabel('确认$name');
      }

      await tapLabel('修正结构');
      expect(find.text('已确认 0/3 个结构'), findsOneWidget);
      await confirm('原料 1');
      expect(find.text('已确认 1/3 个结构'), findsOneWidget);
      await tapLabel('保存修正');
      expect(find.text('发送修正并重算'), findsNothing);
      expect(find.text('结构核对完成'), findsNothing);
      await tapLabel('修正结构');
      await confirm('原料 2');
      await confirm('目标产物');
      expect(find.text('已确认 3/3 个结构'), findsOneWidget);
      await tapLabel('保存修正');
      expect(find.text('发送修正并重算'), findsOneWidget);
      expect(find.text('结构核对完成'), findsOneWidget);
      final correction = restored.worksheetDrafts[(0, label)]!;
      expect(correction.startingMaterials.map((item) => item.description), [
        '乙酰乙酸乙酯',
        '苯',
      ]);
      expect(correction.target, targetSmiles);
    },
  );

  testWidgets(
    'Long review notes expand and old suggested materials can be removed',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      tester.view.physicalSize = const Size(393, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const title = '保存的旧题图';
      const label = '六、3';
      final note = List.filled(5, '本题合成路线及结构仍需结合题图逐项核对，补齐必要条件后再重算。').join();
      final chat = ChatSession('old-choice', false, DateTime.now(), [
        ChatMessage(
          ChatRole.user,
          title,
          attachments: [
            ChatAttachment(
              name: '题图.jpg',
              fileId: 'file-api-old-choice',
              isImage: true,
              expiresAt: DateTime.utc(2099),
            ),
          ],
        ),
        ChatMessage(
          ChatRole.assistant,
          '',
          answers: [
            QuestionAnswer(
              label,
              '',
              synthesis: true,
              routeNote: note,
              reviewCandidates: const WorksheetCandidates(
                materials: [
                  MoleculeStructure('环己烯', 'C1=CCCCC1'),
                  MoleculeStructure('3-丁烯-2-酮', 'CC(=O)C=C'),
                ],
              ),
            ),
          ],
        ),
      ]);
      final history = _MemoryHistory()..sessions = [chat];
      await tester.pumpWidget(HexaApp(history: history));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();

      Future<void> tapVisible(Finder finder) async {
        await Scrollable.ensureVisible(tester.element(finder), alignment: 0.4);
        await tester.pumpAndSettle();
        await tester.tap(finder.hitTestable());
        await tester.pumpAndSettle();
      }

      expect(tester.widget<Text>(find.text(note)).maxLines, 4);
      await tapVisible(find.text('展开完整说明'));
      expect(tester.widget<Text>(find.text(note)).maxLines, isNull);
      final collapse = find.text('收起说明');
      final disclosure = find.ancestor(
        of: find.text(note),
        matching: find.byType(MotionDisclosureTransition),
      );
      final expandedHeight = tester.getSize(disclosure).height;
      final headerTop = tester.getTopLeft(collapse).dy;
      await tester.tap(collapse.hitTestable());
      await tester.pump();
      expect(tester.widget<Text>(find.text(note)).maxLines, isNull);
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.widget<Text>(find.text(note)).maxLines, isNull);
      expect(tester.getSize(disclosure).height, lessThan(expandedHeight));
      expect(tester.getTopLeft(find.text('展开完整说明')).dy, closeTo(headerTop, 1));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.text(note)).maxLines, 4);
      await tapVisible(find.text('修正结构'));
      expect(find.text('已确认 0/3 个结构'), findsOneWidget);
      await tapVisible(find.byTooltip('移除原料 2'));
      expect(find.text('已确认 0/2 个结构'), findsOneWidget);
      await tapVisible(find.text('保存修正'));
      expect(find.text('原料 2 · 3-丁烯-2-酮'), findsNothing);
      final saved = ChatSession.parse(jsonDecode(jsonEncode(chat.toJson())))!;
      expect(saved.worksheetDrafts[(0, label)]?.excludedMaterialCandidates, [
        WorksheetCandidates.materialKey(
          const MoleculeStructure('3-丁烯-2-酮', 'CC(=O)C=C'),
        ),
      ]);
      await tapVisible(find.text('修正结构'));
      expect(find.text('已确认 0/2 个结构'), findsOneWidget);
      expect(find.text('修正起始物'), findsOneWidget);
    },
  );

  for (final reduced in [false, true]) {
    testWidgets('候选结构展开保持阅读位置和绘图结果（减弱动态 $reduced）', (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      tester.view.physicalSize = const Size(393, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduced);
      addTearDown(
        tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      const title = '查看题图中的候选结构';
      final history = _MemoryHistory()
        ..sessions = [
          ChatSession('candidate-motion', false, DateTime.now(), const [
            ChatMessage(ChatRole.user, title),
            ChatMessage(
              ChatRole.assistant,
              '',
              answers: [
                QuestionAnswer(
                  '第 2 题',
                  '',
                  synthesis: true,
                  routeNote: '需要核对原料。',
                  reviewCandidates: WorksheetCandidates(
                    materials: [MoleculeStructure('环己烯', 'C1=CCCCC1')],
                    target: MoleculeStructure('环己醇', 'OC1CCCCC1'),
                  ),
                ),
              ],
            ),
          ]),
        ];
      final drawing = Completer<void>();
      var drawCount = 0;
      await tester.pumpWidget(
        HexaApp(
          history: history,
          drawMolecules: (smiles, {required annotate}) async {
            drawCount++;
            await drawing.future;
            return [
              for (final _ in smiles)
                const MoleculeDrawing('<svg viewBox="0 0 10 10"></svg>'),
            ];
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, title));
      await tester.pumpAndSettle();

      final header = find.text('查看候选结构');
      final panel = find.ancestor(
        of: header,
        matching: find.byType(MotionDisclosure),
      );
      await Scrollable.ensureVisible(tester.element(header), alignment: 0.20);
      await tester.pumpAndSettle();
      final initialHeight = tester.getSize(panel).height;
      expect(drawCount, 0);
      await tester.tap(header.hitTestable());
      await tester.pump();
      expect(
        tester.getSize(panel).height,
        reduced ? greaterThan(initialHeight) : initialHeight,
      );
      await tester.pump(const Duration(milliseconds: 500));
      final headerBeforeDrawing = tester.getTopLeft(header).dy;
      expect(header.hitTestable(), findsOneWidget);
      drawing.complete();
      await tester.pump();
      var previousHeaderTop = headerBeforeDrawing;
      for (var frame = 0; frame < 16; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(header.hitTestable(), findsOneWidget);
        final headerTop = tester.getTopLeft(header).dy;
        expect(headerTop, lessThanOrEqualTo(previousHeaderTop + 1));
        if (!reduced) expect(previousHeaderTop - headerTop, lessThan(65));
        previousHeaderTop = headerTop;
      }
      expect(find.byType(SvgPicture), findsNWidgets(2));
      expect(find.text('环己烯').hitTestable(), findsOneWidget);

      await tester.tap(header.hitTestable());
      await tester.pump();
      if (!reduced) {
        await tester.pump(const Duration(milliseconds: 80));
        tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        await tester.pump();
      }
      expect(tester.getSize(panel).height, closeTo(initialHeight, 1));
      expect(header.hitTestable(), findsOneWidget);
      expect(find.byType(SvgPicture), findsNothing);
      await tester.tap(header.hitTestable());
      await tester.pump();
      expect(find.byType(SvgPicture), findsNWidgets(2));
      expect(drawCount, 1);
    });
  }

  testWidgets('长篇解题说明保持标题和开头可见', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'test-key'});
    tester.view.physicalSize = const Size(393, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const title = '长篇解题样本';
    final paragraphs = [
      for (var i = 1; i <= 35; i++) '第 $i 步：先核对结构，再对照题设给出的条件。',
    ];
    final history = _MemoryHistory()
      ..sessions = [
        ChatSession('explanation-motion', false, DateTime.now(), [
          const ChatMessage(ChatRole.user, title),
          ChatMessage(
            ChatRole.assistant,
            paragraphs.join('\n\n'),
            molecules: const [MoleculeStructure('乙醇', 'CCO')],
          ),
        ]),
      ];
    await tester.pumpWidget(
      HexaApp(
        history: history,
        drawMolecules: (smiles, {required annotate}) async =>
            List.filled(smiles.length, null),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('历史对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, title));
    await tester.pumpAndSettle();

    final header = find.text('解题说明');
    await tester.ensureVisible(header);
    await tester.tap(header.hitTestable());
    await tester.pump();
    for (var frame = 0; frame < 25; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(header.hitTestable(), findsOneWidget);
    }
    await tester.pumpAndSettle();
    expect(find.text(paragraphs.first).hitTestable(), findsOneWidget);
    expect(find.text(paragraphs.last).hitTestable(), findsNothing);

    await tester.tap(header.hitTestable());
    await tester.pump();
    for (var frame = 0; frame < 25; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(header.hitTestable(), findsOneWidget);
    }
    await tester.pumpAndSettle();
    expect(find.text(paragraphs.first), findsNothing);
  });

  testWidgets('Expired worksheet upload can resume only the selected target', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'test-key'});
    const title = '按题图完成两项转化';
    const first = '第 2 题（目标 1）';
    const second = '第 2 题（目标 2）';
    final bytes = (await tester.runAsync(
      () => File('tools/chemistry/fixtures/worksheet-clear.png').readAsBytes(),
    ))!;
    final original = XFile.fromData(bytes, path: 'worksheet-clear.png');
    final digest = await (await DraftAttachment.read(original)).fingerprint();
    final session = ChatSession('renewal', false, DateTime(2026), [
      ChatMessage(
        ChatRole.user,
        title,
        attachments: [
          ChatAttachment(
            name: '题图.png',
            fileId: 'file-api-original',
            isImage: true,
            expiresAt: DateTime.utc(2000),
            sha256Digest: digest,
          ),
          ChatAttachment(
            name: '条件.txt',
            fileId: 'file-api-live-conditions',
            isImage: false,
            expiresAt: DateTime.utc(2099),
          ),
        ],
      ),
      const ChatMessage(
        ChatRole.assistant,
        '',
        answers: [
          QuestionAnswer(first, '', synthesis: true, routeNote: '目标待核对'),
          QuestionAnswer(second, '', synthesis: true, routeNote: '目标待核对'),
        ],
      ),
    ]);
    session.worksheetDrafts[(0, first)] = const WorksheetCorrection(
      first,
      target: 'CC=O',
    );
    session.worksheetDrafts[(0, second)] = const WorksheetCorrection(
      second,
      start: 'C=C',
      target: 'CCO',
    );
    final history = _MemoryHistory()..sessions = [session];
    final delayed = Completer<http.Response>();
    var uploads = 0;
    var picks = 0;
    final repairs = <String>[];
    await tester.pumpWidget(
      HexaApp(
        history: history,
        pickRenewalAttachments: (source, _) async {
          expect(source, AttachmentSource.photos);
          return [
            picks++ == 0
                ? XFile.fromData(
                    Uint8List.fromList([1, 2, 3]),
                    path: 'wrong.png',
                  )
                : original,
          ];
        },
        deepSeek: DeepSeekClient(
          identifyMolecules: (smiles) async => smiles,
          createClient: () => MockClient((request) async {
            if (request.url.path == '/files') {
              return switch (++uploads) {
                1 => await delayed.future,
                2 => http.Response('{}', 400),
                _ => http.Response('{"id":"file-api-renewed"}', 201),
              };
            }
            repairs.add(request.body);
            return _reply(
              '',
              answers: [
                {
                  'label': second,
                  'synthesis': true,
                  'markdown': '核对后重算',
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
              ],
            );
          }),
        ),
        drawMolecules: (smiles, {required annotate}) async => List.filled(
          smiles.length,
          const MoleculeDrawing('<svg viewBox="0 0 10 10"></svg>'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> tap(Finder control) async {
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('历史对话'));
    await tap(find.text(title));
    await tester.enterText(find.byType(TextField), '保留聊天草稿');
    await tap(find.text('修正结构').last);
    final recalculate = find.widgetWithText(OutlinedButton, '仅重算本题');
    expect(tester.widget<OutlinedButton>(recalculate).onPressed, isNull);
    await tap(find.text('重新上传原题'));
    await tap(find.text('选择附件 1'));
    expect(find.textContaining('与原附件不一致'), findsOneWidget);
    expect(uploads, 0);
    await tap(find.text('选择附件 1'));
    expect(find.textContaining('与原文件一致'), findsOneWidget);
    final submit = find.text('上传原题附件');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(uploads, 1);
    await tap(find.text('停止上传'));
    expect(find.textContaining('已停止上传'), findsOneWidget);
    expect(session.worksheetAttachmentRenewals, isEmpty);
    expect(session.worksheetDrafts, hasLength(2));
    delayed.complete(http.Response('{"id":"file-api-cancelled"}', 201));
    await tester.pumpAndSettle();
    await tap(submit);
    expect(find.textContaining('无法读取'), findsOneWidget);
    expect(session.worksheetAttachmentRenewals, isEmpty);
    expect(repairs, isEmpty);
    history.failNextSave = true;
    await tap(submit);
    expect(find.textContaining('无法保存原题的新附件引用'), findsOneWidget);
    expect(session.worksheetAttachmentRenewals, isEmpty);
    expect(session.worksheetDrafts, hasLength(2));
    await tap(submit);
    expect(tester.widget<OutlinedButton>(recalculate).onPressed, isNotNull);
    expect(session.worksheetDrafts, hasLength(2));
    expect(repairs, isEmpty);
    await tap(recalculate);
    expect(uploads, 3);
    expect(repairs, hasLength(1));
    expect(repairs.single, contains('file-api-renewed'));
    expect(repairs.single, contains('file-api-live-conditions'));
    expect(repairs.single, isNot(contains('file-api-original')));
    expect(repairs.single, contains(second));
    expect(repairs.single, isNot(contains(first)));
    final saved = ChatSession.parse(history.sessions.single.toJson())!;
    expect(saved.messages.first.attachments.first.fileId, 'file-api-original');
    expect(saved.worksheetAttachments(0).first.fileId, 'file-api-renewed');
    expect(saved.worksheetAttachments(0).first.sha256Digest, digest);
    expect(saved.worksheetDrafts.keys, [(0, first)]);
    expect(saved.messages[2].worksheetCorrection?.target, 'CCO');
    expect(find.text('保留聊天草稿'), findsOneWidget);
  });

  testWidgets(
    'Legacy worksheet requires preview and confirmation before upload',
    (tester) async {
      final bytes = (await tester.runAsync(
        () =>
            File('tools/chemistry/fixtures/worksheet-clear.png').readAsBytes(),
      ))!;
      var uploads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: WorksheetAttachmentPage(
            label: '第 2 题（目标 1）',
            question: '按原题准备目标产物',
            attachments: {
              0: ChatAttachment(
                name: '原题.png',
                fileId: 'file-api-legacy',
                isImage: true,
                expiresAt: DateTime.utc(2000),
              ),
            },
            pickAttachments: (_, _) async => [
              XFile.fromData(bytes, path: 'legacy.png'),
            ],
            upload: (_, _) async {
              uploads++;
              throw const ChatFailure('测试暂时无法上传。');
            },
            save: (_) async => fail('failed uploads must not update records'),
          ),
        ),
      );
      final submit = find.widgetWithText(FilledButton, '上传原题附件');
      await tester.tap(find.text('选择附件 1'));
      await tester.pump();
      await _pumpUntilVisible(tester, find.byType(RawImage));
      expect(find.textContaining('第 2 题（目标 1）'), findsOneWidget);
      await tester.tap(find.text('确认这张题图'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      expect(uploads, 0);
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(uploads, 1);
      expect(find.text('测试暂时无法上传。'), findsOneWidget);
    },
  );

  testWidgets(
    'SMILES entry checks the edit before sending it in a new question',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      String? sent;
      await tester.pumpWidget(
        HexaApp(
          history: _MemoryHistory(),
          deepSeek: DeepSeekClient(
            createClient: () => MockClient((request) async {
              sent = request.body;
              return http.Response(
                jsonEncode({
                  'choices': [
                    {
                      'message': {'content': '这是乙醇。'},
                      'finish_reason': 'stop',
                    },
                  ],
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }),
          ),
          drawMolecules: (smiles, {required annotate}) async => [
            for (final value in smiles)
              if (value == 'CCO')
                const MoleculeDrawing('<svg viewBox="0 0 100 100"></svg>')
              else
                null,
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('添加附件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('输入 SMILES'));
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(FilledButton, '确认结构并带入对话');
      await tester.enterText(find.byType(TextField), 'C1CC');
      await tester.pump();
      await tester.tap(find.text('预览结构'));
      await tester.pumpAndSettle();
      expect(find.textContaining('无法解析这个 SMILES'), findsOneWidget);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.enterText(find.byType(TextField), 'CCO');
      await tester.pump();
      await tester.tap(find.text('预览结构'));
      await tester.pumpAndSettle();
      expect(find.text('SMILES 预览结构'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        contains('SMILES：CCO'),
      );
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(sent, contains('SMILES：CCO'));
      expect(sent, isNot(contains('C1CC')));
    },
  );

  testWidgets(
    'Cancelling a stream restores the draft and discards the preview',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      final wire = StreamController<List<int>>();
      final history = _MemoryHistory();
      await tester.pumpWidget(
        HexaApp(
          history: history,
          deepSeek: DeepSeekClient(
            createClient: () => MockClient.streaming(
              (_, _) async => http.StreamedResponse(
                wire.stream,
                200,
                headers: {'content-type': 'text/event-stream'},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      const question = '苯酚为什么有酸性？';
      await tester.enterText(find.byType(TextField), question);
      await tester.pump();
      await tester.tap(find.byTooltip('发送'));
      await tester.pump();
      wire.add(_streamChunk('{"markdown":"先比较共轭碱'));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(find.byType(MarkdownBody), findsOneWidget);
      await tester.tap(find.byTooltip('停止请求'));
      await tester.pumpAndSettle();
      expect(find.byType(MarkdownBody), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        question,
      );
      expect(history.sessions, isEmpty);
      await wire.close();
    },
  );

  testWidgets('Offline demo history stays out of real DeepSeek requests', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var clipboardReads = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method != 'Clipboard.getData') return null;
      clipboardReads++;
      return {'text': ' test-key '};
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final requests = <http.Request>[];
    final deepSeek = DeepSeekClient(
      createClient: () => MockClient((request) async {
        requests.add(request);
        return _reply('模拟的接口回答');
      }),
    );
    await tester.pumpWidget(
      HexaApp(deepSeek: deepSeek, history: _MemoryHistory()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('为什么三级卤代烃更容易发生 SN1 反应？'));
    await tester.pumpAndSettle();
    expect(find.textContaining('慢步骤'), findsOneWidget);
    expect(requests, isEmpty);

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('去粘贴 Key'));
    await tester.pumpAndSettle();
    expect(clipboardReads, 0);
    await tester.tap(find.byTooltip('粘贴 Key'));
    await tester.pump();
    expect(clipboardReads, 1);
    await tester.tap(find.text('同意并保存'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '怎样判断亲核性？');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.text('模拟的接口回答'), findsOneWidget);
    expect(requests, hasLength(1));
    final request = requests.single;
    expect(request.url.host, 'api.deepseek.com');
    expect(request.headers['authorization'], 'Bearer test-key');
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    expect(body['model'], 'deepseek-flash');
    expect(body['response_format'], {'type': 'json_object'});
    expect(body['messages'], [
      containsPair('role', 'system'),
      {'role': 'user', 'content': '怎样判断亲核性？'},
    ]);

    await tester.enterText(find.byType(TextField), '举个例子。');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(requests, hasLength(2));
    final followUp = jsonDecode(requests.last.body) as Map<String, dynamic>;
    expect(followUp['messages'], [
      containsPair('role', 'system'),
      {'role': 'user', 'content': '怎样判断亲核性？'},
      {
        'role': 'assistant',
        'content': jsonEncode({'markdown': '模拟的接口回答', 'route': null}),
      },
      {'role': 'user', 'content': '举个例子。'},
    ]);
  });

  testWidgets('A failed request restores the draft and retries once', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'test-key'});
    final requests = <http.Request>[];
    final deepSeek = DeepSeekClient(
      createClient: () => MockClient((request) async {
        requests.add(request);
        return requests.length == 1 ? http.Response('{}', 429) : _reply('收到');
      }),
    );
    await tester.pumpWidget(
      HexaApp(deepSeek: deepSeek, history: _MemoryHistory()),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '什么是对映异构体？');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.textContaining('请求过于频繁'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '什么是对映异构体？',
    );
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.text('收到'), findsOneWidget);
    expect(requests, hasLength(2));
    expect(requests.last.body, requests.first.body);
  });

  const sideReactions =
      '环己酮比乙酸乙酯更容易形成烯醇负离子，因此乙酸乙酯作为烯醇负离子供体的自 Claisen 缩合相对不利。'
      '环己酮的自羟醛加成可逆，羟醛加成产物可以返回环己酮。';
  const drivingForce =
      '交叉缩合得到的 β-二酮在两个羰基之间有酸性氢。乙醇钠脱去这个氢，形成共振稳定的烯醇盐，'
      '消耗中性的交叉缩合产物，使平衡向交叉缩合产物方向移动。';
  const alternativeExplanation =
      '交叉反应生成了1,3-二羰基化合物。随后乙氧基夺去它最酸的氢，使它以盐的形式留下。'
      '被移走的中性分子由正向反应不断补充，因此交叉缩合更有利。';
  const incompleteExplanationNotice = '解释不完整。尚需说明交叉缩合产物去质子化如何推动平衡。';
  for (final (name, explanation, incomplete) in [
    ('缺少产物去质子化说明', sideReactions, true),
    (
      '只说明底物去质子化',
      '$sideReactions'
          '乙醇钠使环己酮去质子化，随后形成交叉缩合产物。',
      true,
    ),
    ('完整解释', '$sideReactions$drivingForce', false),
    ('完整解释的等义表述', '$sideReactions$alternativeExplanation', false),
    (
      '先表述乙氧基的作用',
      '$sideReactions'
          '乙氧基夺去交叉缩合产物中间的氢，把中性产物移出平衡，因此正向反应继续。',
      false,
    ),
    ('同题号的其他问答', '丙酮形成烯醇负离子后与苯甲醛发生加成。', false),
  ]) {
    testWidgets('R02 六、2 $name', (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      const label = '六、2';
      final stages = <String>[];
      final history = _MemoryHistory();
      final deepSeek = DeepSeekClient(
        createClient: () => MockClient((request) async {
          if (request.url.path == '/files') {
            stages.add('upload');
            return http.Response('{"id":"file-api-six-two-mock"}', 201);
          }
          expect(request.url.path, '/chat/completions');
          expect(request.body, contains('file-api-six-two-mock'));
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final system = (body['messages'] as List).first['content'] as String;
          if (system.contains('本轮只记录原题题号')) {
            stages.add('inventory');
            return _reply(
              '',
              questions: [
                {'label': label, 'kind': 'discussion', 'synthesis': false},
              ],
            );
          }
          expect(stages, ['upload', 'inventory']);
          stages.add('answer');
          return _reply(
            '',
            answers: [
              {'label': label, 'question_id': '1', 'markdown': explanation},
            ],
          );
        }),
      );
      await tester.pumpWidget(
        HexaApp(
          history: history,
          deepSeek: deepSeek,
          pickAttachments: (source, _) async {
            expect(source, AttachmentSource.photos);
            return [
              XFile.fromData(
                base64Decode(
                  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aGfcAAAAASUVORK5CYII=',
                ),
                path: 'synthetic.png',
              ),
            ];
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('添加附件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选择图片'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '请按题图原题号解释各小问。');
      await tester.tap(find.byTooltip('发送'));
      await _pumpUntilVisible(
        tester,
        find.byWidgetPredicate(
          (widget) => widget is MarkdownBody && widget.data == explanation,
        ),
      );

      expect(stages, ['upload', 'inventory', 'answer']);
      expect(find.text(label), findsOneWidget);
      expect(
        find.text(incompleteExplanationNotice),
        incomplete ? findsOneWidget : findsNothing,
      );
      final answer = history.sessions.single.messages.last.answers.single;
      expect(answer.text, explanation);
      expect(answer.routeNote, incomplete ? incompleteExplanationNotice : '');
      expect(answer.needsRouteReview, isFalse);
      expect(
        QuestionAnswer.parse(answer.toJson())?.routeNote,
        answer.routeNote,
      );
    });
  }

  testWidgets(
    'Image and document uploads feed chat and are reused after failure',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      final uploads = <http.Request>[];
      final turns = <Map<String, dynamic>>[];
      final history = _MemoryHistory();
      final deepSeek = DeepSeekClient(
        createClient: () => MockClient((request) async {
          if (request.url.path == '/files') {
            uploads.add(request);
            return http.Response(
              jsonEncode({'id': 'file-api-test-${uploads.length}'}),
              201,
            );
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['max_tokens'] == 6000) {
            return _reply(
              '',
              questions: [
                for (var number = 1; number <= 3; number++)
                  {
                    'label': '第$number题',
                    'synthesis': false,
                    'observation': '原题',
                  },
              ],
            );
          }
          turns.add(body);
          return turns.length == 1
              ? http.Response('{}', 429)
              : _reply(
                  '',
                  answers: [
                    {'label': '第1题', 'markdown': '第一题解析'},
                    {'label': '第2题', 'markdown': '第二题解析'},
                    {'label': '第3题', 'markdown': '第三题解析'},
                  ],
                );
        }),
      );
      await tester.pumpWidget(
        HexaApp(
          history: history,
          deepSeek: deepSeek,
          pickAttachments: (source, limit) async {
            if (source == AttachmentSource.photos) {
              expect(limit, 4);
              return [
                XFile.fromData(
                  utf8.encode('sample image'),
                  path: 'example.png',
                ),
              ];
            }
            expect(limit, 3);
            return [
              XFile.fromData(
                utf8.encode('sample document'),
                path: 'worksheet.pdf',
              ),
              XFile.fromData(utf8.encode('sample file'), path: 'remove.txt'),
            ];
          },
        ),
      );
      await tester.pumpAndSettle();
      for (final action in ['选择图片', '选择文件']) {
        await tester.tap(find.byTooltip('添加附件'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
      }
      expect(find.text('example.png'), findsOneWidget);
      expect(find.text('worksheet.pdf'), findsOneWidget);
      await tester.tap(find.byTooltip('移除 remove.txt'));
      await tester.pumpAndSettle();
      expect(find.text('remove.txt'), findsNothing);
      expect(uploads, isEmpty);

      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(find.textContaining('请求过于频繁'), findsOneWidget);
      expect(find.text('worksheet.pdf'), findsOneWidget);
      expect(find.text('example.png'), findsOneWidget);
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(uploads, hasLength(2));
      expect(
        uploads.every(
          (request) => request.headers['authorization'] == 'Bearer test-key',
        ),
        isTrue,
      );
      expect(uploads.first.body, contains('user_data'));
      final document = uploads.last.body;
      expect(document, contains('rich_layout_recognition'));
      expect(document, contains('2592000'));
      expect(
        document.indexOf('name="purpose"'),
        lessThan(document.indexOf('name="file"')),
      );
      expect(turns, hasLength(2));
      expect((turns.last['messages'] as List)[1], {
        'role': 'user',
        'content': [
          {'type': 'file', 'file_id': 'file-api-test-1'},
          {'type': 'file', 'file_id': 'file-api-test-2'},
          {'type': 'text', 'text': '请按顺序解答附件中的每一道题和小问。'},
        ],
      });
      expect(turns.first, turns.last);
      final markdown = tester.widgetList<MarkdownBody>(
        find.byType(MarkdownBody),
      );
      expect(markdown.map((body) => body.data), ['第一题解析', '第二题解析', '第三题解析']);
      expect(
        markdown.every(
          (body) => body.styleSheet?.code?.fontFamily == hexaFontFamily,
        ),
        isTrue,
      );
      expect(
        Theme.of(tester.element(find.text('Hexa')))
            .textTheme
            .bodyLarge
            ?.fontFamily,
        hexaFontFamily,
      );
      expect(
        history.sessions.single.messages.first.attachments.map(
          (file) => file.name,
        ),
        ['example.png', 'worksheet.pdf'],
      );
      expect(find.byTooltip('移除 example.png'), findsNothing);
      final saved = ChatSession.parse(history.sessions.single.toJson());
      expect(saved?.messages.last.answers.map((answer) => answer.label), [
        '第1题',
        '第2题',
        '第3题',
      ]);

      await tester.enterText(find.byType(TextField), '再核对附件');
      await tester.pump();
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(uploads, hasLength(2));
      expect(
        (turns.last['messages'] as List)[1],
        (turns.first['messages'] as List)[1],
      );
    },
  );

  for (final annotateRoute in [false, true]) {
    testWidgets(
      'Routes retain structures and opt in to labels ($annotateRoute)',
      (tester) async {
        FlutterSecureStorage.setMockInitialValues({
          'deepseek_api_key': 'test-key',
        });
        const svg =
            '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">'
            '<path d="M0 0L10 10" stroke="black"/></svg>';
        final deepSeek = DeepSeekClient(
          identifyMolecules: (values) async => values,
          createClient: () => MockClient(
            (_) async => _reply(
              '**结论**：可以通过水合制备。',
              route: {
                'start': {'name': '乙烯', 'smiles': 'C=C'},
                'steps': [
                  {
                    'reaction': '水合',
                    'conditions': 'H₂O，酸催化',
                    'product': {'name': '乙醇', 'smiles': 'CCO'},
                  },
                ],
              },
            ),
          ),
        );
        await tester.pumpWidget(
          HexaApp(
            deepSeek: deepSeek,
            history: _MemoryHistory(),
            drawMolecules: (smiles, {required annotate}) async {
              expect(smiles, ['C=C', 'CCO']);
              expect(annotate, annotateRoute);
              return [
                const MoleculeDrawing(svg),
                annotate
                    ? const MoleculeDrawing(svg, [
                        FunctionalGroup('醇羟基', 0xffa82b58),
                      ])
                    : const MoleculeDrawing(svg),
              ];
            },
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField),
          annotateRoute ? '从乙烯合成乙醇，并标出图中的官能团' : '从乙烯合成乙醇',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('发送'));
        await tester.pumpAndSettle();
        expect(find.text('结论：可以通过水合制备。', findRichText: true), findsNothing);
        await tester.tap(find.text('解题说明'));
        await tester.pumpAndSettle();
        expect(find.text('结论：可以通过水合制备。', findRichText: true), findsOneWidget);
        expect(find.text('合成路线 · 1 步'), findsOneWidget);
        expect(find.byType(SvgPicture), findsNWidgets(2));
        expect(find.byType(Hero), findsNothing);
        await tester.tap(find.text('展开'));
        await tester.pumpAndSettle();
        expect(find.byType(Hero), findsNothing);
        expect(find.text('H₂O，酸催化'), findsOneWidget);
        expect(find.text('乙醇'), findsOneWidget);
        expect(find.text('醇羟基'), annotateRoute ? findsOneWidget : findsNothing);
      },
    );
  }

  for (final structured in [true, false]) {
    testWidgets(
      'Aspirin displays a structure and two groups (structured=$structured)',
      (tester) async {
        FlutterSecureStorage.setMockInitialValues({
          'deepseek_api_key': 'test-key',
        });
        const smiles = 'CC(=O)Oc1ccccc1C(=O)O';
        const svg =
            '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40">'
            '<path d="M0 0L40 40" stroke="black"/></svg>';
        const explanation = '阿司匹林的苯环上有两个相邻取代基。';
        final deepSeek = DeepSeekClient(
          createClient: () => MockClient(
            (_) async => structured
                ? _reply(
                    explanation,
                    molecules: [
                      {'name': '阿司匹林', 'smiles': smiles},
                    ],
                  )
                : _reply('$explanation\n\n**结构式（SMILES）**： `$smiles`'),
          ),
        );
        await tester.pumpWidget(
          HexaApp(
            deepSeek: deepSeek,
            history: _MemoryHistory(),
            drawMolecules: (inputs, {required annotate}) async {
              expect(inputs, [smiles]);
              expect(annotate, isTrue);
              return const [
                MoleculeDrawing(svg, [
                  FunctionalGroup('羧基', 0xff8b359e),
                  FunctionalGroup('酯基', 0xff036e6a),
                ]),
              ];
            },
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('画出阿司匹林并标出官能团'));
        await tester.pumpAndSettle();
        expect(find.byType(SvgPicture), findsOneWidget);
        expect(find.text('羧基'), findsOneWidget);
        expect(find.text('酯基'), findsOneWidget);
        expect(find.textContaining(explanation), findsNothing);
        await tester.tap(find.text('解题说明'));
        await tester.pumpAndSettle();
        expect(find.textContaining(explanation), findsOneWidget);
      },
    );
  }

  testWidgets('Only the current user request enables group labels', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'test-key'});
    const svg =
        '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40">'
        '<path d="M0 0L40 40" stroke="black"/></svg>';
    final drawings = <(String?, bool)>[];
    final replySmiles = ['CC(=O)O', 'CCO', 'CC(=O)OC', 'Oc1ccccc1'];
    var requests = 0;
    final deepSeek = DeepSeekClient(
      createClient: () => MockClient(
        (_) async => _reply(
          '这张图标出了官能团。',
          molecules: [
            {'name': '分子', 'smiles': replySmiles[requests++]},
          ],
        ),
      ),
    );
    await tester.pumpWidget(
      HexaApp(
        deepSeek: deepSeek,
        history: _MemoryHistory(),
        drawMolecules: (smiles, {required annotate}) async {
          drawings.add((smiles.single, annotate));
          return const [MoleculeDrawing(svg)];
        },
      ),
    );
    await tester.pumpAndSettle();

    for (final (i, question) in [
      '画出乙酸并标出官能团',
      '画出乙醇',
      '画出乙酸甲酯，并说明有哪些官能团',
      '画出苯酚，但不要标注官能团',
    ].indexed) {
      await tester.enterText(find.byType(TextField), question);
      await tester.pump();
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(
        drawings
            .where((draw) => draw.$1 == replySmiles[i])
            .map((draw) => draw.$2)
            .toSet(),
        {i == 0},
      );
      expect(find.byType(SvgPicture), findsAtLeastNWidgets(1));
    }
  });

  testWidgets('A route renders a mixture and omits duplicate molecule cards', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'test-key'});
    const svg =
        '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40">'
        '<path d="M0 0L40 40" stroke="black"/></svg>';
    final deepSeek = DeepSeekClient(
      createClient: () => MockClient(
        (_) async => _reply(
          '混合物含有两种位置异构体。',
          route: {
            'start': {'name': '甲苯', 'smiles': 'Cc1ccccc1'},
            'steps': [
              {
                'reaction': '转化',
                'product': {'name': '邻/对硝基甲苯混合物', 'smiles': null},
              },
            ],
          },
          molecules: [
            {'name': '重复的甲苯卡片', 'smiles': 'Cc1ccccc1'},
          ],
        ),
      ),
    );
    await tester.pumpWidget(
      HexaApp(
        deepSeek: deepSeek,
        history: _MemoryHistory(),
        drawMolecules: (smiles, {required annotate}) async {
          expect(smiles, [
            'Cc1ccccc1',
            'CC1=CC=CC=C1[N+](=O)[O-]',
            'CC1=CC=C(C=C1)[N+](=O)[O-]',
          ]);
          return [for (final _ in smiles) const MoleculeDrawing(svg)];
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '画出这段路线');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.text('重复的甲苯卡片'), findsNothing);
    expect(find.text('解题说明'), findsOneWidget);
    expect(find.text('混合物含有两种位置异构体。'), findsNothing);
    await tester.ensureVisible(find.text('展开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    expect(find.text('邻/对硝基甲苯混合物'), findsOneWidget);
    expect(find.byType(SvgPicture), findsNWidgets(3));
  });

  testWidgets(
    'Saved route details locate one failed structure and retain adjacent drawings',
    (tester) async {
      const invalid = 'C1CCC2=C(C1)N3CCCC3';
      const svg = '<svg viewBox="0 0 40 40"></svg>';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SynthesisRouteView(
              route: const SynthesisRoute(MoleculeStructure('起点', 'CCO'), [
                SynthesisStep('步骤一', '', MoleculeStructure('中间体', invalid)),
                SynthesisStep('步骤二', '', MoleculeStructure('终点', 'CC=O')),
              ]),
              drawMolecules: (values, {required annotate}) async => [
                for (final value in values)
                  if (value == invalid)
                    MoleculeDrawing.parse({'issue': 'syntax'})
                  else
                    const MoleculeDrawing(svg),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('展开'));
      await tester.pumpAndSettle();
      expect(find.text('SMILES 格式有误'), findsOneWidget);
      expect(find.text(invalid), findsOneWidget);
      expect(find.byType(SvgPicture), findsNWidgets(2));
    },
  );

  testWidgets('New chat archives the previous session and history reopens it', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final history = _MemoryHistory();
    const question = '为什么三级卤代烃更容易发生 SN1 反应？';
    await tester.pumpWidget(HexaApp(history: history));
    await tester.pumpAndSettle();
    await tester.tap(find.text(question));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('新对话'));
    await tester.pumpAndSettle();
    expect(find.textContaining('慢步骤'), findsNothing);
    await tester.tap(find.byTooltip('历史对话'));
    await tester.pumpAndSettle();
    final search = find.widgetWithText(TextField, '搜索提问或文件名');
    await tester.enterText(search, '酯化');
    await tester.pumpAndSettle();
    expect(find.text('未找到匹配的对话'), findsOneWidget);
    await tester.enterText(search, 'sn1');
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(ListTile), matching: find.text(question)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('慢步骤'), findsOneWidget);
    expect(history.sessions, hasLength(1));
  });

  testWidgets('历史搜索在键盘打开时可以按附件及后续提问查找', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = const FakeViewPadding(bottom: 24);
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetPadding);
    final history = _MemoryHistory()
      ..sessions = [
        ChatSession('worksheet', true, DateTime(2026), [
          ChatMessage(
            ChatRole.user,
            '完成图中的问题',
            attachments: [
              ChatAttachment(
                name: '反应题.JPG',
                fileId: 'file-api-worksheet',
                isImage: true,
                expiresAt: DateTime.utc(2099),
              ),
            ],
          ),
          const ChatMessage(ChatRole.assistant, '初次回复'),
          const ChatMessage(ChatRole.user, '请解释立体选择性'),
          const ChatMessage(ChatRole.assistant, '后续回复'),
        ]),
        ChatSession('another', true, DateTime(2026), const [
          ChatMessage(ChatRole.user, '另一条提问'),
          ChatMessage(ChatRole.assistant, '另一条回复'),
        ]),
      ];
    await tester.pumpWidget(HexaApp(history: history));
    await tester.pumpAndSettle();
    final welcome = find.text('一起推导反应机理', skipOffstage: false);
    final composer = find.widgetWithText(
      TextField,
      '输入有机化学问题',
      skipOffstage: false,
    );
    final welcomePosition = tester.getTopLeft(welcome);
    final composerPosition = tester.getRect(composer);
    await tester.tap(find.byTooltip('历史对话'));
    await tester.pumpAndSettle();
    final search = find.widgetWithText(TextField, '搜索提问或文件名');
    final title = find.text('历史对话');
    final titlePosition = tester.getTopLeft(title);
    final searchPosition = tester.getTopLeft(search);
    final historyList = find.byType(ListView);
    final listHeight = tester.getSize(historyList).height;
    await tester.tap(search);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    final editor = find.descendant(
      of: search,
      matching: find.byType(EditableText),
    );
    final editingState = tester.state<EditableTextState>(editor);
    for (final inset in [20.0, 55.0, 140.0, 240.0, 310.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      tester.view.padding = FakeViewPadding(
        bottom: (24 - inset).clamp(0.0, 24.0),
      );
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getTopLeft(welcome), welcomePosition);
      expect(tester.getRect(composer), composerPosition);
      expect(tester.getTopLeft(title), titlePosition);
      expect(tester.getTopLeft(search), searchPosition);
      expect(
        tester.getSize(historyList).height,
        closeTo(listHeight + 24 - inset - tester.view.padding.bottom, 1),
      );
    }
    expect(tester.state<EditableTextState>(editor), same(editingState));
    expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    final worksheet = find.widgetWithText(ListTile, '完成图中的问题');
    final another = find.widgetWithText(ListTile, '另一条提问');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '  反应题.jpg  ',
        selection: TextSelection.collapsed(offset: 11),
      ),
    );
    await tester.pumpAndSettle();
    expect(worksheet.hitTestable(), findsOneWidget);
    expect(another, findsNothing);
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(another);
    await tester.pumpAndSettle();
    expect(another.hitTestable(), findsOneWidget);
    await tester.enterText(search, '立体选择性');
    await tester.pumpAndSettle();
    expect(worksheet.hitTestable(), findsOneWidget);
    expect(another, findsNothing);
    final resultPosition = tester.getTopLeft(worksheet);
    for (final inset in [256.0, 181.0, 98.0, 22.0, 0.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      tester.view.padding = FakeViewPadding(
        bottom: (24 - inset).clamp(0.0, 24.0),
      );
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getTopLeft(welcome), welcomePosition);
      expect(tester.getRect(composer), composerPosition);
      expect(tester.getTopLeft(title), titlePosition);
      expect(tester.getTopLeft(search), searchPosition);
      expect(tester.getTopLeft(worksheet), resultPosition);
      expect(tester.widget<EditableText>(editor).controller.text, '立体选择性');
      expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
    }
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.tap(search);
    tester.view.viewInsets = const FakeViewPadding(bottom: 310);
    tester.view.padding = const FakeViewPadding();
    await tester.pumpAndSettle();
    await tester.tap(worksheet);
    await tester.pumpAndSettle();
    expect(find.text('后续回复'), findsOneWidget);
    expect(tester.getRect(composer), composerPosition);
    await tester.showKeyboard(composer);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(composer).dy, lessThan(720 - 310));
    expect(tester.takeException(), isNull);
  });

  testWidgets('历史面板在小屏大字体下显示标题、搜索框和结果', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final history = _MemoryHistory()
      ..sessions = [
        ChatSession('sample', true, DateTime(2026), const [
          ChatMessage(ChatRole.user, '乙醇'),
          ChatMessage(ChatRole.assistant, '示例回答'),
        ]),
      ];
    await tester.pumpWidget(HexaApp(history: history));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('历史对话'));
    await tester.pumpAndSettle();
    final search = find.widgetWithText(TextField, '搜索提问或文件名');
    await tester.tap(search);
    tester.view.viewInsets = const FakeViewPadding(bottom: 276);
    await tester.pumpAndSettle();
    expect(find.text('历史对话').hitTestable(), findsOneWidget);
    expect(search.hitTestable(), findsOneWidget);
    final result = find.text('乙醇').hitTestable();
    expect(result, findsOneWidget);
    await tester.tap(result);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.text('示例回答'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('小屏题目导航收成一个入口并定位到选定的目标', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    const title = '整页题目导航';
    const targets = ['六、2（目标 1）', '六、2（目标 2）'];
    final history = _MemoryHistory()
      ..sessions = [
        ChatSession('navigation', true, DateTime(2026), [
          const ChatMessage(ChatRole.user, title),
          ChatMessage(
            ChatRole.assistant,
            '',
            answers: [
              for (final label in ['六、1', ...targets, '六、3'])
                QuestionAnswer(label, '解答步骤。' * 28),
            ],
          ),
        ]),
      ];
    await tester.pumpWidget(HexaApp(history: history));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('历史对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, title));
    await tester.pumpAndSettle();
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    final navigation = find.text('题目导航');
    for (final target in targets) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(navigation.hitTestable(), findsOneWidget);
      expect(find.text(target).hitTestable(), findsNothing);
      await tester.tap(navigation);
      await tester.pumpAndSettle();
      final option = find.descendant(
        of: find.byType(PopupMenuItem<String>),
        matching: find.text(target),
      );
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(find.byType(PopupMenuItem<String>), findsNothing);
      final heading = find.text(target).hitTestable();
      expect(heading, findsOneWidget);
      final viewportTop = tester.getTopLeft(find.byType(CustomScrollView)).dy;
      expect(tester.getTopLeft(heading).dy - viewportTop, closeTo(14, 2));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'A saved route with an uncertainty note shows only the review state',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      const title = '题图路线核对';
      final session = ChatSession.parse({
        'id': 'demo-legacy-review',
        'demo': true,
        'updatedAt': DateTime.now().toIso8601String(),
        'messages': [
          {'role': 'user', 'content': title},
          {
            'role': 'assistant',
            'content': jsonEncode({
              'markdown': '',
              'answers': [
                {
                  'label': '第4题',
                  'synthesis': true,
                  'markdown': '候选路线正文',
                  'route_note': '末端醛基需要核对。',
                  'route': {
                    'start': {'name': '示例起始物', 'smiles': 'C=C'},
                    'steps': [
                      {
                        'reaction': '示意转化',
                        'product': {'name': '示例产物', 'smiles': 'CCO'},
                      },
                    ],
                  },
                },
              ],
            }),
          },
        ],
      })!;
      final history = _MemoryHistory()..sessions = [session];
      await tester.pumpWidget(HexaApp(history: history));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: find.byType(ListTile), matching: find.text(title)),
      );
      await tester.pumpAndSettle();
      expect(find.text('路线待核对'), findsOneWidget);
      expect(find.text('末端醛基需要核对。'), findsOneWidget);
      expect(find.textContaining('合成路线 ·'), findsNothing);
      expect(find.text('候选路线正文'), findsNothing);
      expect(find.byType(SvgPicture), findsNothing);
    },
  );

  testWidgets(
    'A close-up from history can send only the selected region and route target',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      const original = '完成图片中的第二题';
      const firstTarget = '七、2（目标 1）';
      const secondTarget = '七、2（目标 2）';
      final worksheet = ChatAttachment(
        name: 'worksheet.png',
        fileId: 'file-api-worksheet',
        isImage: true,
        expiresAt: DateTime.now().add(const Duration(days: 1)),
      );
      final history = _MemoryHistory()
        ..sessions = [
          ChatSession('review', false, DateTime.now(), [
            ChatMessage(ChatRole.user, original, attachments: [worksheet]),
            const ChatMessage(
              ChatRole.assistant,
              '',
              answers: [
                QuestionAnswer(
                  firstTarget,
                  '',
                  synthesis: true,
                  routeNote: '起始物待核对。',
                ),
                QuestionAnswer(
                  secondTarget,
                  '',
                  synthesis: true,
                  routeNote: '目标结构待核对。',
                ),
              ],
            ),
          ]),
        ];
      final requests = <Map<String, dynamic>>[];
      final uploads = <http.Request>[];
      final photo = (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawColor(Colors.white, ui.BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(320, 240);
        try {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          return XFile.fromData(
            png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
            path: 'closeup.png',
          );
        } finally {
          image.dispose();
          picture.dispose();
        }
      }))!;
      final deepSeek = DeepSeekClient(
        identifyMolecules: (smiles) async => smiles,
        createClient: () => MockClient((request) async {
          if (request.url.path == '/files') {
            uploads.add(request);
            return http.Response('{"id":"file-api-closeup"}', 201);
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          requests.add(body);
          if (body['max_tokens'] == 6000) {
            return _reply(
              '',
              questions: [
                {
                  'label': '七、2',
                  'synthesis': true,
                  'start_smiles': 'CCO',
                  'target_count': 2,
                  'targets': [
                    {'smiles': 'CC=O'},
                    {'smiles': 'CC(=O)O'},
                  ],
                },
              ],
            );
          }
          return _reply(
            '',
            answers: [
              {
                'label': firstTarget,
                'question_id': '1',
                'markdown': '其他目标不应出现。',
              },
              {
                'label': '七、2(目标2)',
                'question_id': '1',
                'synthesis': true,
                'source_start': 'CCO',
                'source_target': 'CC(=O)O',
                'route': {
                  'start': {'name': '乙醇', 'smiles': 'CCO'},
                  'steps': [
                    {
                      'reaction': '氧化',
                      'product': {'name': '乙酸', 'smiles': 'CC(=O)O'},
                    },
                  ],
                },
              },
            ],
          );
        }),
      );
      await tester.pumpWidget(
        HexaApp(
          deepSeek: deepSeek,
          history: history,
          drawMolecules: (smiles, {required annotate}) async => [
            for (final _ in smiles) null,
          ],
          pickAttachments: (source, limit) async {
            expect(source, AttachmentSource.photos);
            expect(limit, 1);
            return [photo];
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(original));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '留在输入框的草稿');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      final actions = find.widgetWithText(TextButton, '补传近照');
      expect(actions, findsNWidgets(2));
      final image = find.byType(RawImage);
      for (final crop in [false, true]) {
        await tester.tap(actions.last);
        await _pumpUntilVisible(tester, image);
        expect(find.text('框选补传区域'), findsOneWidget);
        expect(find.textContaining('「$secondTarget」中需要核对'), findsOneWidget);
        expect(uploads, isEmpty);
        if (crop) {
          final area = tester.getRect(image);
          await tester.dragFrom(
            area.topLeft + Offset(area.width * 0.25, area.height * 0.25),
            Offset(area.width * 0.25, area.height * 0.20),
          );
          await tester.pump();
          for (var turn = 0; turn < 4; turn++) {
            await tester.tap(find.byTooltip('顺时针旋转'));
            await tester.pump();
          }
          await tester.tap(find.text('使用选区'));
        } else {
          await tester.tap(find.text('使用整图'));
        }
        final fileName = crop ? 'closeup-选区.png' : 'closeup.png';
        final preview = find.textContaining('将「$fileName」随原题');
        await _pumpUntilVisible(tester, preview);
        expect(find.textContaining('只核对「$secondTarget」'), findsOneWidget);
        expect(uploads, isEmpty);
        await tester.tap(find.text(crop ? '上传并核对' : '取消'));
        await tester.pumpAndSettle();
      }

      expect(uploads, hasLength(1));
      final bytes = uploads.single.bodyBytes;
      final pngOffset = latin1.decode(bytes).indexOf('\x89PNG');
      expect(pngOffset, greaterThanOrEqualTo(0));
      final header = ByteData.sublistView(bytes, pngOffset);
      expect(header.getUint32(16), inInclusiveRange(270, 290));
      expect(header.getUint32(20), inInclusiveRange(175, 195));
      expect(requests, hasLength(2));
      for (final request in requests) {
        final parts =
            ((request['messages'] as List)[1] as Map)['content'] as List;
        expect(parts.first, {'type': 'file', 'file_id': worksheet.fileId});
        expect(parts[1], {'type': 'file', 'file_id': 'file-api-closeup'});
        expect((parts[2] as Map)['text'], contains(secondTarget));
        expect((parts[2] as Map)['text'], contains(original));
        expect((parts[2] as Map)['text'], contains('目标产物的补传近照'));
      }
      expect(find.text('留在输入框的草稿'), findsOneWidget);
      final saved = ChatSession.parse(history.sessions.single.toJson())!;
      expect(saved.messages, hasLength(4));
      expect(saved.messages[1].answers, hasLength(2));
      expect(saved.messages[2].worksheetSourceIndex, 0);
      expect(saved.messages[2].attachments.single.name, 'closeup-选区.png');
      expect(saved.messages.last.answers.single.label, secondTarget);
      expect(
        saved.messages.last.answers.single.route?.steps.single.product.name,
        '乙酸',
      );
      expect(find.text('其他目标不应出现。'), findsNothing);
    },
  );

  testWidgets(
    'Route waits for DeepSeek and shows the full explanation on tap',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      final wire = StreamController<List<int>>();
      final history = _MemoryHistory();
      const explanation = '先观察反应物，再核对产物的结构与官能团变化。';
      final deepSeek = DeepSeekClient(
        identifyMolecules: (values) async => values,
        createClient: () => MockClient.streaming((_, body) async {
          final request =
              jsonDecode(await utf8.decoder.bind(body).join()) as Map;
          expect(request['stream'], isTrue);
          return http.StreamedResponse(
            wire.stream,
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
      );
      await tester.pumpWidget(
        HexaApp(
          history: history,
          deepSeek: deepSeek,
          drawMolecules: (smiles, {required annotate}) async =>
              List.filled(smiles.length, null),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('设计一条由苯合成苯酚的路线'));
      await tester.pump();
      final progress = find.byWidgetPredicate(
        (widget) =>
            widget is LinearProgressIndicator &&
            widget.semanticsLabel == '正在生成回答',
      );
      final markdown = find.byType(MarkdownBody);
      final explanationButton = find.text('解题说明');
      final route = find.text('合成路线 · 1 步');
      wire.add(_streamChunk('{"markdown":${jsonEncode(explanation)},'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(progress, findsOneWidget);
      expect(route, findsNothing);
      expect(explanationButton, findsNothing);
      expect(markdown, findsNothing);
      expect(history.sessions, isEmpty);

      wire.add(
        _streamChunk(
          '"route":{"start":{"name":"苯","smiles":"c1ccccc1"},"steps":'
          '[{"reaction":"羟基化","product":{"name":"苯酚","smiles":"Oc1ccccc1"}}]}}',
          reason: 'stop',
        ),
      );
      unawaited(wire.close());
      await tester.pumpAndSettle();
      expect(progress, findsNothing);
      expect(
        history.sessions,
        hasLength(1),
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((text) => text.data)
            .join(', '),
      );
      expect(history.sessions.single.messages.last.route?.steps, hasLength(1));
      expect(route, findsOneWidget);
      expect(explanationButton, findsOneWidget);
      expect(
        tester.getTopLeft(route).dy,
        lessThan(tester.getTopLeft(explanationButton).dy),
      );
      expect(markdown, findsNothing);
      expect(history.sessions.single.messages.last.text, explanation);

      await tester.tap(explanationButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.widget<MarkdownBody>(markdown).data, explanation);
      expect(tester.widget<MarkdownBody>(markdown).selectable, isTrue);
      await tester.pumpAndSettle();
      expect(tester.widget<MarkdownBody>(markdown).data, explanation);

      await tester.tap(explanationButton);
      await tester.pumpAndSettle();
      expect(markdown, findsNothing);
      await tester.tap(explanationButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.widget<MarkdownBody>(markdown).data, explanation);
    },
  );

  testWidgets('History confirms deletion, clears an active chat and reloads', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'test-key'});
    final now = DateTime.now();
    final history = _MemoryHistory()
      ..sessions = [
        ChatSession('current', false, now, const [
          ChatMessage(ChatRole.user, '待删除对话'),
          ChatMessage(ChatRole.assistant, '待删除回答'),
        ]),
        ChatSession(
          'older',
          false,
          now.subtract(const Duration(days: 1)),
          const [
            ChatMessage(ChatRole.user, '保留对话'),
            ChatMessage(ChatRole.assistant, '保留回答'),
          ],
        ),
      ];
    await tester.pumpWidget(HexaApp(history: history));
    await tester.pumpAndSettle();
    expect(find.text('一起推导反应机理'), findsOneWidget);
    expect(find.text('待删除回答'), findsNothing);
    await tester.tap(find.byTooltip('历史对话'));
    await tester.pumpAndSettle();
    final currentRow = find.widgetWithText(ListTile, '待删除对话');
    await tester.tap(currentRow);
    await tester.pumpAndSettle();
    expect(find.text('待删除回答'), findsOneWidget);
    await tester.tap(find.byTooltip('历史对话'));
    await tester.pumpAndSettle();
    final delete = find.descendant(
      of: currentRow,
      matching: find.byTooltip('对话操作'),
    );
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(history.sessions.map((session) => session.id), ['current', 'older']);

    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(currentRow, findsNothing);
    expect(find.widgetWithText(ListTile, '保留对话'), findsOneWidget);
    expect(history.sessions.map((session) => session.id), ['older']);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('待删除回答'), findsNothing);
    expect(find.text('一起推导反应机理'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(HexaApp(history: history));
    await tester.pumpAndSettle();
    expect(find.text('一起推导反应机理'), findsOneWidget);
    expect(find.text('保留回答'), findsNothing);
    expect(find.text('待删除回答'), findsNothing);
    await tester.tap(find.byTooltip('历史对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '保留对话'));
    await tester.pumpAndSettle();
    expect(find.text('保留回答'), findsOneWidget);
  });

  for (final (wide, attachments) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    testWidgets('减弱动态立即完成浮层与遮罩（宽屏 $wide，附件 $attachments）', (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      tester.view.physicalSize = Size(wide ? 900 : 393, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(
        tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(HexaApp(history: _MemoryHistory()));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(attachments ? '添加附件' : '历史对话'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      final content = find.text(attachments ? '输入 SMILES' : '暂无历史对话');
      final route = ModalRoute.of(tester.element(content))!;
      final animation = route.animation!;
      expect(animation.value, inExclusiveRange(0, 1));
      tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pump();
      expect(animation.value, 1);
      expect(content.hitTestable(), findsOneWidget);
      if (!wide && !attachments) {
        final rect = tester.getRect(find.byType(BottomSheet));
        await tester.flingFrom(
          Offset(rect.center.dx, rect.top + 16),
          const Offset(0, 100),
          1500,
        );
      } else {
        route.navigator!.pop();
      }
      await tester.pump();
      expect(content, findsNothing);
      expect(find.byType(AnimatedModalBarrier), findsNothing);
      await tester.pumpAndSettle();

      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue();
      await tester.pump();
      await tester.tap(find.byTooltip(attachments ? '添加附件' : '历史对话'));
      await tester.pumpAndSettle();
      final closingRoute = ModalRoute.of(tester.element(content))!;
      final closingAnimation = closingRoute.animation!;
      closingRoute.navigator!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      expect(closingAnimation.value, inExclusiveRange(0, 1));
      tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pump();
      expect(content, findsNothing);
      expect(find.byType(AnimatedModalBarrier), findsNothing);
      await tester.pumpAndSettle();
    });
  }

  for (final filtered in [false, true]) {
    testWidgets('最后一条历史先退出再显示空状态（搜索 $filtered）', (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      tester.view.physicalSize = const Size(393, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(
        tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      const title = '唯一一条历史';
      final history = _MemoryHistory()
        ..sessions = [
          ChatSession('only-history', false, DateTime(2026), const [
            ChatMessage(ChatRole.user, title),
            ChatMessage(ChatRole.assistant, '已回答'),
          ]),
        ];
      await tester.pumpWidget(HexaApp(history: history));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      final search = find.widgetWithText(TextField, '搜索提问或文件名');
      if (filtered) {
        await tester.enterText(search, '唯一');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
      }
      final searchTop = tester.getTopLeft(search).dy;
      await tester.tap(find.byTooltip('对话操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 48));
      final row = find.byKey(const ValueKey('only-history'));
      expect(
        tester.widget<SizeTransition>(row).sizeFactor.value,
        inExclusiveRange(0, 1),
      );
      expect(tester.getTopLeft(search).dy, searchTop);
      expect(find.text('暂无历史对话'), findsNothing);
      expect(find.text('未找到匹配的对话'), findsNothing);

      if (filtered) {
        tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        await tester.pump();
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(row, findsNothing);
      expect(search, findsNothing);
      expect(find.text('暂无历史对话'), findsOneWidget);
      expect(find.text('未找到匹配的对话'), findsNothing);
    });
  }

  testWidgets('A draft image gets a bounded thumbnail and keeps its original', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'test-key'});
    final bytes = (await tester.runAsync(
      () => File('tools/chemistry/fixtures/worksheet-clear.png').readAsBytes(),
    ))!;
    final photo = XFile.fromData(bytes, path: '本周题图.png');
    await tester.pumpWidget(
      HexaApp(
        history: _MemoryHistory(),
        pickAttachments: (_, _) async => [photo],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加附件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择图片'));
    await tester.pumpAndSettle();
    final chip = find.widgetWithText(InputChip, '本周题图.png');
    final thumbnail = find.descendant(of: chip, matching: find.byType(Image));
    await _pumpUntilVisible(tester, thumbnail);
    final png = tester.widget<Image>(thumbnail).image as MemoryImage;
    final header = ByteData.sublistView(png.bytes);
    expect(header.getUint32(16), inInclusiveRange(1, 128));
    expect(header.getUint32(20), inInclusiveRange(1, 128));
    expect(await photo.readAsBytes(), orderedEquals(bytes));
    await tester.tap(find.byTooltip('移除 本周题图.png'));
    await tester.pumpAndSettle();
    expect(chip, findsNothing);
  });

  testWidgets('A draft-only chat can be reopened with text and file intact', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'test-key'});
    final history = _MemoryHistory();
    await tester.pumpWidget(
      HexaApp(
        history: history,
        pickAttachments: (_, _) async => [
          XFile.fromData(utf8.encode('draft file'), path: 'draft.txt'),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '待发送问题');
    await tester.tap(find.byTooltip('添加附件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择文件'));
    await tester.pumpAndSettle();
    expect(find.text('draft.txt'), findsOneWidget);
    await tester.tap(find.byTooltip('新对话'));
    await tester.pumpAndSettle();
    expect(find.text('draft.txt'), findsNothing);
    await tester.enterText(find.byType(TextField), '另一份草稿');
    await tester.tap(find.byTooltip('历史对话'));
    await tester.pumpAndSettle();
    final search = find.widgetWithText(TextField, '搜索提问或文件名');
    await tester.enterText(search, 'DRAFT.TXT');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, '另一份草稿'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, '待发送问题'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '待发送问题',
    );
    expect(find.text('draft.txt'), findsOneWidget);
    expect(history.sessions, isEmpty);
  });

  testWidgets('旧识别结果可本地核对，选区和识别记录不会进入新请求', (tester) async {
    FlutterSecureStorage.setMockInitialValues({'deepseek_api_key': 'test-key'});
    final legacyAttachment = ChatAttachment(
      name: '旧分子选区.png',
      fileId: 'file-api-legacy-crop',
      isImage: true,
      expiresAt: DateTime.utc(2099),
    );
    final session = ChatSession.parse({
      'id': 'candidate',
      'demo': false,
      'updatedAt': '2026-11-30T12:00:00',
      'messages': [
        {
          'role': 'user',
          'content': '识别选区中的分子结构',
          'structure_reading': true,
          'attachments': [legacyAttachment.toJson()],
        },
        {
          'role': 'assistant',
          'content': jsonEncode({
            'markdown': '请核对旧识别候选。',
            'molecules': [
              {'name': '识别候选', 'smiles': 'CCO'},
            ],
          }),
        },
      ],
    })!;
    final history = _MemoryHistory()..sessions = [session];
    final requests = <Object?>[];
    await tester.pumpWidget(
      HexaApp(
        history: history,
        deepSeek: DeepSeekClient(
          createClient: () => MockClient((request) async {
            expect(request.url.path, '/chat/completions');
            requests.add(jsonDecode(request.body)['messages']);
            return http.Response(
              jsonEncode({
                'choices': [
                  {
                    'message': {'content': '已收到你确认的结构。'},
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        ),
        drawMolecules: (smiles, {required annotate}) async => [
          for (final _ in smiles)
            const MoleculeDrawing('<svg viewBox="0 0 10 10"></svg>'),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('历史对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '识别选区中的分子结构'));
    await tester.pumpAndSettle();
    expect(find.text('确认结构并带入对话'), findsNothing);
    expect(find.text('重试选区'), findsNothing);
    await tester.tap(find.text('核对结构'));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法查看原选区'), findsOneWidget);
    expect(find.text('结构重绘'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      isEmpty,
    );
    await tester.tap(find.text('核对结构'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认结构并带入对话'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      contains('已确认的结构 SMILES：CCO'),
    );
    expect(requests, isEmpty);
    final input = find.byType(TextField);
    final adopted = tester.widget<TextField>(input).controller!.text;
    await tester.enterText(input, '${adopted.trimRight()}\n请解释原图中的这个结构。');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(requests, hasLength(1));
    final requestMessages = requests.single as List;
    expect(requestMessages, hasLength(2));
    expect(requestMessages.last['content'], contains('已确认的结构 SMILES：CCO'));
    expect(
      jsonEncode(requestMessages),
      isNot(contains(legacyAttachment.fileId)),
    );
    expect(jsonEncode(requestMessages), isNot(contains('请核对旧识别候选')));
    expect(find.text('已收到你确认的结构。'), findsOneWidget);
    final reopened = ChatSession.parse(history.sessions.single.toJson())!;
    expect(
      reopened.messages.take(2).every((item) => item.legacyStructureReading),
      isTrue,
    );
    expect(
      reopened.messages.first.attachments.single.fileId,
      legacyAttachment.fileId,
    );
  });

  testWidgets(
    'The display font starts in Chill and persists independently of the API key',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_setup_tutorial_seen': 'true',
      });
      final history = _MemoryHistory();
      TextStyle? body() =>
          Theme.of(tester.element(find.text('Hexa'))).textTheme.bodyLarge;
      await tester.pumpWidget(HexaApp(history: history));
      await tester.pumpAndSettle();
      expect(body()?.fontFamily, hexaFontFamily);
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('系统无衬线'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(body()?.fontFamily, isNot(hexaFontFamily));
      expect(body()?.fontFamilyFallback, hexaFontFallback);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await tester.pumpWidget(HexaApp(history: history));
      await tester.pumpAndSettle();
      expect(body()?.fontFamily, isNot(hexaFontFamily));
      expect(find.text('离线演示'), findsOneWidget);
    },
  );

  testWidgets('首次配置弹出教程，重开 App 后仍可从设置手动查看', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    const launchChannel = MethodChannel('plugins.flutter.io/url_launcher');
    const keyPage = 'https://platform.deepseek.com/api_keys';
    final messenger = tester.binding.defaultBinaryMessenger;
    final launches = <String>[];
    String? copiedUrl;
    messenger.setMockMethodCallHandler(launchChannel, (call) async {
      expect(call.method, 'launch');
      expect(call.arguments['useWebView'], false);
      expect(call.arguments['useSafariVC'], false);
      launches.add(call.arguments['url'] as String);
      return launches.length == 1;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedUrl = call.arguments['text'] as String;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(launchChannel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    final history = _MemoryHistory();
    await tester.pumpWidget(HexaApp(history: history));
    await tester.pumpAndSettle();

    final tutorial = find.text('DeepSeek 配置教程');
    final configure = find.text('配置 DeepSeek');
    expect(tutorial, findsNothing);
    await tester.ensureVisible(configure);
    await tester.tap(configure);
    await tester.pumpAndSettle();
    expect(tutorial, findsOneWidget);
    expect(find.text('1. 登录开放平台'), findsOneWidget);
    expect(find.text('2. 创建并复制密钥'), findsOneWidget);
    expect(find.text('3. 回到 Hexa 保存'), findsOneWidget);

    final openPlatform = find.text('打开 DeepSeek 开放平台');
    await tester.ensureVisible(openPlatform);
    await tester.tap(openPlatform);
    await tester.pumpAndSettle();
    expect(launches, [keyPage]);
    expect(tutorial, findsOneWidget);
    await tester.tap(openPlatform);
    await tester.pumpAndSettle();
    final copyLink = find.text('复制网址');
    await tester.ensureVisible(copyLink);
    await tester.tap(copyLink);
    await tester.pumpAndSettle();
    expect(copiedUrl, keyPage);
    expect(find.text('已复制网址。'), findsOneWidget);
    await tester.tap(find.text('去粘贴 Key'));
    await tester.pumpAndSettle();
    expect(tutorial, findsNothing);
    expect(find.byTooltip('粘贴 Key').hitTestable(), findsOneWidget);
    expect(
      await const FlutterSecureStorage().containsKey(key: 'deepseek_api_key'),
      false,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await tester.pumpWidget(HexaApp(history: history));
    await tester.pumpAndSettle();
    await tester.ensureVisible(configure);
    await tester.tap(configure);
    await tester.pumpAndSettle();
    expect(tutorial, findsNothing);
    final help = find.text('查看配置教程');
    await tester.ensureVisible(help);
    await tester.pumpAndSettle();
    await tester.tap(help);
    await tester.pumpAndSettle();
    expect(tutorial, findsOneWidget);
  });

  testWidgets(
    'The common welcome keeps setup actions and hides online recognition',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const offlineChannel = MethodChannel('hexa/offline_structure');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(offlineChannel, (_) async => false);
      addTearDown(
        () => messenger.setMockMethodCallHandler(offlineChannel, null),
      );
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(HexaApp(history: _MemoryHistory()));
      await tester.pumpAndSettle();
      expect(find.text('配置 DeepSeek'), findsOneWidget);
      final welcome = find.text('一起推导反应机理');
      final examples = find.byIcon(Icons.arrow_outward);
      expect(examples, findsNWidgets(3));
      final setupOffset =
          tester.getTopLeft(examples.first) - tester.getTopLeft(welcome);

      await tester.tap(find.text('配置 DeepSeek'));
      await tester.pumpAndSettle();
      expect(find.text('DeepSeek 配置教程'), findsOneWidget);
      await tester.tap(find.text('去粘贴 Key'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'fixture-key');
      await tester.pump();
      await tester.tap(find.text('同意并保存'));
      await tester.pumpAndSettle();
      expect(find.text('从结构、机理或立体化学问题开始。'), findsOneWidget);
      expect(examples, findsNWidgets(3));
      expect(
        tester.getTopLeft(examples.first) - tester.getTopLeft(welcome),
        setupOffset,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              (widget is Text && widget.data == 'DeepSeek · deepseek-flash') ||
              (widget is Tooltip &&
                  widget.message == 'DeepSeek · deepseek-flash'),
        ),
        findsOneWidget,
      );
      expect(find.text('回答由 AI 生成，可能有错误。'), findsOneWidget);
      expect(find.text('试用例题'), findsNothing);
      expect(find.text('上传题目'), findsNothing);
      expect(find.text('识别分子'), findsNothing);

      await tester.tap(find.byTooltip('添加附件'));
      await tester.pumpAndSettle();
      expect(find.text('选择图片'), findsOneWidget);
      expect(find.text('选择文件'), findsOneWidget);
      expect(find.text('在线识别分子（DeepSeek）'), findsNothing);
      expect(find.text('此设备没有启用离线识别，可手动输入 SMILES。'), findsOneWidget);
      expect(find.text('输入 SMILES'), findsOneWidget);
    },
  );

  testWidgets(
    'Short phone layout supports large system text and the keyboard',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(HexaApp(history: _MemoryHistory()));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '保留问题');
      tester.view.viewInsets = const FakeViewPadding(bottom: 230);
      await tester.pumpAndSettle();
      expect(find.byTooltip('发送').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final fling in [false, true]) {
    testWidgets('查看新回复接管滚动并支持减弱动态（列表有惯性 $fling）', (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'deepseek_api_key': 'test-key',
      });
      final wire = StreamController<List<int>>();
      final history = _MemoryHistory()
        ..sessions = [
          ChatSession('long-dialogue', false, DateTime(2026), [
            for (var index = 1; index <= 20; index++) ...[
              ChatMessage(ChatRole.user, '第 $index 轮旧问题'),
              ChatMessage(
                ChatRole.assistant,
                '第 $index 轮旧回答。'.padRight(70, '解'),
              ),
            ],
          ]),
        ];
      await tester.pumpWidget(
        HexaApp(
          history: history,
          deepSeek: DeepSeekClient(
            createClient: () => MockClient.streaming(
              (_, _) async => http.StreamedResponse(
                wire.stream,
                200,
                headers: {'content-type': 'text/event-stream'},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '第 1 轮旧问题'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '请解释这个结论');
      await tester.pump();
      await tester.tap(find.byTooltip('发送'));
      await tester.pump(const Duration(milliseconds: 350));
      final list = tester.widget<CustomScrollView>(
        find.byType(CustomScrollView),
      );
      list.controller!.jumpTo(600);
      await tester.pump();
      final visible = find
          .byWidgetPredicate(
            (widget) =>
                widget is SelectableText &&
                widget.data?.endsWith('轮旧问题') == true,
          )
          .hitTestable();
      final earlier = tester
          .widgetList<SelectableText>(visible)
          .map((item) => item.data!)
          .toSet();
      expect(earlier, isNotEmpty);
      wire.add(_streamChunk('{"markdown":"这是刚生成的新回答。"}', reason: 'stop'));
      unawaited(wire.close());
      await tester.pumpAndSettle();
      expect(list.controller!.offset, greaterThan(120));
      final stillVisible = tester
          .widgetList<SelectableText>(visible)
          .map((item) => item.data!)
          .toSet();
      expect(stillVisible.intersection(earlier), isNotEmpty);
      if (fling) {
        await tester.fling(
          find.byType(CustomScrollView),
          const Offset(0, 160),
          1500,
        );
        await tester.pump();
        expect(list.controller!.position.isScrollingNotifier.value, isTrue);
      }
      await tester.tap(find.text('查看新回复').hitTestable());
      await tester.pump();
      if (!fling) {
        await tester.pump(const Duration(milliseconds: 48));
        expect(list.controller!.offset, inExclusiveRange(120, 600));
        addTearDown(
          tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        await tester.pump();
        expect(list.controller!.offset, closeTo(0, 1));
      }
      await tester.pumpAndSettle();
      expect(list.controller!.offset, closeTo(0, 1));
      expect(find.text('这是刚生成的新回答。'), findsOneWidget);
    });
  }

  testWidgets('A long chemical equation is displayed and copied verbatim', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    const equation = 'CH₃CH₂OH + O₂ → CH₃COOH + H₂O';
    final history = _MemoryHistory()
      ..sessions = [
        ChatSession('equation', true, DateTime(2026), const [
          ChatMessage(ChatRole.user, '写出反应式'),
          ChatMessage(ChatRole.assistant, '```chem\n$equation\n```'),
        ]),
      ];
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(HexaApp(history: history));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('历史对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '写出反应式'));
    await tester.pumpAndSettle();
    expect(find.text(equation), findsOneWidget);
    await tester.tap(find.text('复制反应式'));
    await tester.pumpAndSettle();
    expect(copied, equation);
  });
}

List<int> _streamChunk(String content, {String? reason}) => utf8.encode(
  'data: ${jsonEncode({
    'choices': [
      {
        'delta': {'content': content},
        'finish_reason': reason,
      },
    ],
  })}\n\n',
);

Future<void> _pumpUntilVisible(WidgetTester tester, Finder finder) async {
  await tester.runAsync(() async {
    final elapsed = Stopwatch()..start();
    while (finder.evaluate().isEmpty &&
        elapsed.elapsed < const Duration(seconds: 3)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump(const Duration(milliseconds: 20));
    }
  });
  expect(finder, findsOneWidget);
  await tester.pumpAndSettle();
}

class _MemoryHistory implements ChatHistory {
  List<ChatSession> sessions = [];
  bool failNextSave = false;

  @override
  Future<List<ChatSession>> load() async => sessions;

  @override
  Future<void> save(List<ChatSession> sessions) async {
    if (failNextSave) {
      failNextSave = false;
      throw const FileSystemException('test write failure');
    }
    this.sessions = [...sessions];
  }
}

http.Response _reply(
  String content, {
  Map<String, Object?>? route,
  List<Map<String, Object?>>? molecules,
  List<Map<String, Object?>>? answers,
  List<Map<String, Object?>>? questions,
}) => http.Response(
  jsonEncode({
    'choices': [
      {
        'message': {
          'content': jsonEncode({
            'markdown': content,
            'route': route,
            'molecules': ?molecules,
            if (answers != null) 'question_count': answers.length,
            'answers': ?answers,
            'questions': ?questions,
          }),
        },
        'finish_reason': 'stop',
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);
