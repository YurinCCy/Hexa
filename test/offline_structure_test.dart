import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/hexa_theme.dart';
import 'package:hexa/hexa_typography.dart';
import 'package:hexa/molecule_renderer.dart';
import 'package:hexa/hexa_motion.dart';
import 'package:hexa/offline_structure.dart';
import 'package:hexa/offline_structure_page.dart';
import 'package:hexa/structure_crop.dart';
import 'package:hexa/structure_editor.dart';
import 'package:hexa/worksheet_correction.dart';
import 'package:hexa/worksheet_repair_page.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('hexa/offline_structure');
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8'
    '/x8AAwMCAO+aHw0AAAAASUVORK5CYII=';
const _svg =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20">'
    '<line x1="1" x2="18" y1="4" y2="15" stroke="black"/></svg>';

void main() {
  for (final (width, scale, title, smiles) in [
    (393.0, 1.0, '修正起始物', 'C1=CCCCC1'),
    (320.0, 1.7, '修正目标产物', 'O=CCC1CCCC1=O'),
  ]) {
    testWidgets(
      'SMILES label clears structure actions at ${width}px ($title)',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        await tester.pumpWidget(
          MaterialApp(
            theme: hexaTheme(Brightness.light, HexaFont.chill),
            home: StructureEditor(
              title: title,
              initial: smiles,
              source: XFile.fromData(base64Decode(_png), name: '题图.png'),
              previewInitial: true,
              draw: (_, {required annotate}) async => [
                const MoleculeDrawing(_svg),
              ],
              recognizeReference: (_) async => null,
              onEnterName: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final scan = find.ancestor(
          of: find.text('框选并离线识别'),
          matching: find.bySubtype<FilledButton>(),
        );
        final name = find.widgetWithText(OutlinedButton, '输入物质名称');
        final labelTop = tester.getTopLeft(find.text('SMILES')).dy;
        expect(
          labelTop - tester.getBottomLeft(scan).dy,
          greaterThanOrEqualTo(5),
        );
        expect(
          labelTop - tester.getBottomLeft(name).dy,
          greaterThanOrEqualTo(5),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  late List<MethodCall> calls;
  late List<String> checked;
  late List<String?> confirmed;

  setUp(() {
    calls = [];
    checked = [];
    confirmed = [];
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  Future<void> open(
    WidgetTester tester,
    FutureOr<String> Function() recognize,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);
          if (call.method == 'recognize') return await recognize();
          return null;
        });
    final file = XFile.fromData(base64Decode(_png), name: 'test.png');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                confirmed.add(
                  await Navigator.of(context).push(
                    MaterialPageRoute<String>(
                      builder: (_) => OfflineStructurePage(
                        original: file,
                        selection: file,
                        recognizer: const OfflineStructure(),
                        draw: (smiles, {required annotate}) async {
                          checked.addAll(smiles.whereType<String>());
                          return [
                            for (final _ in smiles) const MoleculeDrawing(_svg),
                          ];
                        },
                        confirmLabel: '确认结构',
                      ),
                    ),
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('离线候选先重绘，修改后须重新校验并明确确认', (tester) async {
    await open(tester, () => '[13CH3]CO');
    await tester.pumpAndSettle();
    expect(calls.single.method, 'recognize');
    expect(
      (calls.single.arguments as Map).keys,
      unorderedEquals(['id', 'image']),
    );
    expect(calls.single.arguments['image'], isA<Uint8List>());
    expect(checked, ['[13CH3]CO']);
    expect(confirmed, isEmpty);
    final preview = find.text('预览结构');
    await tester.ensureVisible(preview);
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(find.text('SMILES 预览结构'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(checked, ['[13CH3]CO']);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'CO');
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, '确认结构');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.ensureVisible(preview);
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(find.text('SMILES 预览结构'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(checked, ['[13CH3]CO', 'CO']);
    expect(confirmed, ['CO']);
  });

  testWidgets('不支持的候选保持为空并提供重新框选和手动输入', (tester) async {
    await open(tester, () => throw PlatformException(code: 'unsupported'));
    await tester.pumpAndSettle();
    expect(find.textContaining('扩展标注'), findsOneWidget);
    expect(find.text('重新框选'), findsOneWidget);
    await tester.tap(find.text('手动输入 SMILES'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      isEmpty,
    );
    expect(checked, isEmpty);
    expect(confirmed, isEmpty);
  });

  testWidgets('原生通道关闭后结束识别并显示取消状态', (tester) async {
    await open(tester, () => throw PlatformException(code: 'cancelled'));
    await tester.pumpAndSettle();
    expect(find.text('识别已取消。可以重新识别。'), findsOneWidget);
    expect(find.bySemanticsLabel('正在本机识别选区'), findsNothing);
    expect(find.text('重新框选'), findsOneWidget);
    expect(confirmed, isEmpty);
  });

  testWidgets('返回取消本机任务，迟到的候选不会打开核对或进入草稿', (tester) async {
    final deferred = Completer<String>();
    await open(tester, () => deferred.future);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(calls.map((call) => call.method), ['recognize', 'cancel']);
    expect(calls.first.arguments['id'], calls.last.arguments['id']);
    deferred.complete('CCO');
    await tester.pumpAndSettle();
    expect(find.text('核对离线结构'), findsNothing);
    expect(checked, isEmpty);
    expect(confirmed, [null]);
  });

  testWidgets('减弱动态时可停止识别，并在同一页继续手动核对', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final semantics = tester.ensureSemantics();
    final deferred = Completer<String>();
    await open(tester, () => deferred.future);
    expect(find.byType(MotionProgress), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.bySemanticsLabel('正在本机识别选区'), findsOneWidget);
    await tester.tap(find.text('取消识别'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已停止识别'), findsOneWidget);
    expect(find.text('重新框选'), findsOneWidget);
    expect(find.text('手动输入 SMILES'), findsOneWidget);
    expect(calls.map((call) => call.method), ['recognize', 'cancel']);
    deferred.complete('CCO');
    await tester.pumpAndSettle();
    expect(find.text('核对离线结构'), findsNothing);
    expect(confirmed, isEmpty);
    semantics.dispose();
  });

  testWidgets('沿用参考图离线核对指定目标，明确确认后只回填该端点', (tester) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bytes = File('tools/chemistry/fixtures/labeled-ethanol.png')
        .readAsBytesSync();
    final picture = XFile.fromData(bytes, name: 'reference.png');
    WorksheetCorrection? correction;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);
          return '[13CH3]CO';
        });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                correction = await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => WorksheetRepairPage(
                      initial: const WorksheetCorrection(
                        '第 2 题（目标 2）',
                        start: 'C=C',
                      ),
                      draw: (smiles, {required annotate}) async => [
                        for (final _ in smiles) const MoleculeDrawing(_svg),
                      ],
                      pickAttachments: (_, _) async =>
                          throw StateError('Unexpected chat picker'),
                      pickLocalPhoto: () async =>
                          throw StateError('Unexpected local picker'),
                      image: picture,
                      offlineRecognizer: const OfflineStructure(),
                    ),
                  ),
                );
              },
              child: const Text('打开修正'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开修正'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('修正目标产物'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 题（目标 2） · 目标产物'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('手动输入 SMILES'), findsOneWidget);

    final crop = find.byType(StructureCropPage);
    final preview = find.descendant(of: crop, matching: find.byType(RawImage));
    Future<void> pumpUntilVisible(Finder finder) async {
      await tester.pump(const Duration(milliseconds: 400));
      for (
        var remaining = 40;
        remaining > 0 && finder.evaluate().isEmpty;
        remaining--
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
      expect(finder, findsOneWidget);
    }

    await tester.runAsync(() async {
      await tester.tap(find.text('框选并离线识别'));
      await pumpUntilVisible(preview);
      expect(find.text('使用整图'), findsNothing);
      expect(
        find.descendant(
          of: crop,
          matching: find.textContaining('第 2 题（目标 2） · 目标产物'),
        ),
        findsOneWidget,
      );
      final area = tester.getRect(preview).deflate(20);
      await tester.dragFrom(area.topLeft, area.bottomRight - area.topLeft);
      await tester.pump();
      await tester.tap(find.text('使用选区'));
      await pumpUntilVisible(find.text('核对离线结构'));
      final button = find.widgetWithText(FilledButton, '确认目标产物');
      await pumpUntilVisible(
        find.ancestor(
          of: find.text('确认目标产物'),
          matching: find.byWidgetPredicate(
            (widget) => widget is FilledButton && widget.onPressed != null,
          ),
        ),
      );
      expect(calls.map((call) => call.method), ['recognize']);
      expect(
        find.descendant(
          of: find.byType(OfflineStructurePage),
          matching: find.textContaining('第 2 题（目标 2） · 目标产物'),
        ),
        findsOneWidget,
      );
      expect(find.text('换近照'), findsOneWidget);
      expect(find.text('修改 SMILES'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(correction, isNull);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await pumpUntilVisible(find.text('修正题目结构'));
    });
    await tester.pumpAndSettle();
    expect(find.text('修正题目结构'), findsOneWidget);
    expect(find.text('C=C'), findsOneWidget);
    expect(find.text('[13CH3]CO'), findsOneWidget);
    expect(correction, isNull);
    await tester.tap(find.text('仅重算本题'));
    await tester.pumpAndSettle();
    expect(correction?.label, '第 2 题（目标 2）');
    expect(correction?.start, 'C=C');
    expect(correction?.target, '[13CH3]CO');
  });
}
