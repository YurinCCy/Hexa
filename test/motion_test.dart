import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/hexa_motion.dart';
import 'package:hexa/motion_disclosure.dart';
import 'package:hexa/motion_zoom.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('A cancelled press settles without activating the button', (
    tester,
  ) async {
    final enabled = ValueNotifier(true);
    addTearDown(enabled.dispose);
    var activations = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: enabled,
            builder: (context, enabled, _) => MotionPress(
              builder: (states) => FilledButton(
                statesController: states,
                onPressed: enabled ? () => activations++ : null,
                child: const Text('操作'),
              ),
            ),
          ),
        ),
      ),
    );
    double scale() => tester
        .widget<Transform>(
          find.descendant(
            of: find.byType(MotionPress),
            matching: find.byWidgetPredicate(
              (widget) => widget is Transform && !widget.transformHitTests,
            ),
          ),
        )
        .transform
        .storage[0];

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('操作')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    expect(scale(), lessThan(1));
    enabled.value = false;
    await tester.pump();
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(scale(), 1);
    expect(activations, 0);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    enabled.value = true;
    await tester.pump();
    final reducedPress = await tester.startGesture(
      tester.getCenter(find.text('操作')),
    );
    await tester.pump(const Duration(milliseconds: 70));
    expect(scale(), 1);
    await reducedPress.cancel();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Changing Reduce Motion preserves state through size changes', (
    tester,
  ) async {
    final height = ValueNotifier(72.0);
    addTearDown(height.dispose);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: MotionSize(
              child: ValueListenableBuilder(
                valueListenable: height,
                builder: (context, value, _) =>
                    SizedBox(height: value, child: const TextField()),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '保留输入');
    final field = tester.state<EditableTextState>(find.byType(EditableText));
    height.value = 140;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.getSize(find.byType(MotionSize)).height, lessThan(140));
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    await tester.pump();
    expect(tester.getSize(find.byType(MotionSize)).height, 140);
    height.value = 100;
    await tester.pump();
    expect(tester.getSize(find.byType(MotionSize)).height, 100);
    expect(
      tester.state<EditableTextState>(find.byType(EditableText)),
      same(field),
    );
    expect(field.widget.controller.text, '保留输入');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Repeated dialog requests open a single dismissible route', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                for (var request = 0; request < 2; request++) {
                  showMotionDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('确认操作'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('关闭'),
                        ),
                      ],
                    ),
                  );
                }
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('确认操作'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('确认操作'), findsNothing);
    expect(find.text('打开').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Entrance button responds at its painted edge', (tester) async {
    var pressed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: MotionEntrance(
              delay: const Duration(milliseconds: 44),
              distance: 5,
              child: FilledButton(
                onPressed: () => pressed++,
                child: const Text('试用例题'),
              ),
            ),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byType(FilledButton));
    await tester.tapAt(Offset(rect.center.dx, rect.bottom - 1));
    expect(pressed, 1);
    await tester.pumpAndSettle();
  });

  testWidgets('An icon animation ends when Reduce Motion is enabled', (
    tester,
  ) async {
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    final icon = ValueNotifier(Icons.send);
    addTearDown(icon.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<IconData>(
            valueListenable: icon,
            builder: (_, value, _) => MotionIcon(value),
          ),
        ),
      ),
    );
    final animation = find.descendant(
      of: find.byType(MotionIcon),
      matching: find.byType(Transform),
    );
    icon.value = Icons.stop;
    await tester.pump();
    expect(
      tester.widget<Transform>(animation).transform.storage[0],
      lessThan(1),
    );
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    await tester.pump();
    expect(animation, findsNothing);
    tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await tester.pump();
    expect(animation, findsNothing);
    icon.value = Icons.send;
    await tester.pump();
    expect(animation, findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets(
    'Zoom keeps the current transform and stops inertia in Reduce Motion',
    (tester) async {
      addTearDown(
        tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final transform = TransformationController(
        Matrix4.diagonal3Values(3, 3, 1)..setTranslationRaw(-300, -300, 0),
      );
      addTearDown(transform.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox.square(
                dimension: 300,
                child: MotionZoom(
                  maxScale: 5,
                  transformationController: transform,
                  child: const ColoredBox(color: Colors.blue),
                ),
              ),
            ),
          ),
        ),
      );
      final viewer = find.byType(InteractiveViewer);
      double x() => transform.value.getTranslation().x;
      await tester.fling(viewer, const Offset(65, 0), 1500);
      await tester.pump();
      final start = x();
      await tester.pump(const Duration(milliseconds: 16));
      expect(x(), greaterThan(start));
      final before = x();
      tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 48));
      expect(x(), before);
      expect(transform.value.getMaxScaleOnAxis(), 3);

      await tester.fling(viewer, const Offset(-65, 0), 1500);
      await tester.pump();
      final dragged = x();
      expect(dragged, lessThan(before));
      await tester.pump(const Duration(milliseconds: 48));
      expect(x(), dragged);
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(x(), dragged);
    },
  );

  testWidgets('Disclosure reverses from its current height', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: MotionDisclosure(
              title: '说明',
              body: SizedBox(height: 120, child: Text('正文')),
            ),
          ),
        ),
      ),
    );
    final panel = find.byType(MotionDisclosure);
    final toggle = find.text('说明');
    final closedHeight = tester.getSize(panel).height;
    await tester.tap(toggle);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final expandingHeight = tester.getSize(panel).height;
    expect(expandingHeight, greaterThan(closedHeight));
    expect(expandingHeight, lessThan(closedHeight + 132));

    await tester.tap(toggle);
    await tester.pump();
    expect(tester.getSize(panel).height, closeTo(expandingHeight, 1));
    await tester.pump(const Duration(milliseconds: 90));
    final collapsingHeight = tester.getSize(panel).height;
    expect(collapsingHeight, lessThan(expandingHeight));
    expect(collapsingHeight, greaterThan(closedHeight));

    await tester.tap(toggle);
    await tester.pump();
    expect(tester.getSize(panel).height, closeTo(collapsingHeight, 1));
    await tester.pumpAndSettle();
    expect(tester.getSize(panel).height, closeTo(closedHeight + 132, 0.1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Reduce Motion snaps disclosure and keeps progress accessible', (
    tester,
  ) async {
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              MotionProgress('正在生成回答'),
              MotionDisclosure(
                title: '说明',
                body: SizedBox(height: 120, child: Text('正文')),
              ),
            ],
          ),
        ),
      ),
    );
    final panel = find.byType(MotionDisclosure);
    final initialHeight = tester.getSize(panel).height;
    expect(find.bySemanticsLabel('正在生成回答'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.tap(find.text('说明'));
    await tester.pump();
    expect(tester.getSize(panel).height, initialHeight + 132);
    expect(find.text('正文'), findsOneWidget);
    await tester.tap(find.text('说明'));
    await tester.pump();
    expect(tester.getSize(panel).height, initialHeight);
    expect(find.text('正文'), findsNothing);
    semantics.dispose();
  });

  testWidgets('Disclosure keeps rounded ink while held closed or open', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              MotionDisclosure(
                title: '查看候选结构',
                inline: true,
                body: Text('候选结构'),
              ),
              MotionDisclosure(title: '解题说明', body: Text('正文内容')),
            ],
          ),
        ),
      ),
    );
    for (final (label, body) in [('查看候选结构', '候选结构'), ('解题说明', '正文内容')]) {
      final title = find.text(label);
      final hit = find
          .ancestor(of: title, matching: find.byType(InkWell))
          .first;
      for (final expanded in [false, true]) {
        final finger = await tester.startGesture(tester.getCenter(title));
        await tester.pump(const Duration(milliseconds: 100));
        final ink = tester.widget<InkWell>(hit);
        expect(ink.borderRadius!.topLeft.x, greaterThan(0));
        expect(ink.borderRadius!.bottomLeft.x, greaterThan(0));
        expect(
          find.text(body).hitTestable(),
          expanded ? findsOneWidget : findsNothing,
        );
        await finger.up();
        await tester.pumpAndSettle();
      }
    }
  });

  testWidgets('Disclosure gates child actions until the spring opens fully', (
    tester,
  ) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              MotionDisclosure(
                title: '说明',
                body: Column(
                  children: [
                    TextButton(
                      onPressed: () {},
                      focusNode: focus,
                      child: const Text('正文操作'),
                    ),
                    const SizedBox(height: 160),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final toggle = find.text('说明');
    final action = find.text('正文操作');
    final actionSemantics = find.semantics.byLabel('正文操作');

    await tester.tap(toggle);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(action, findsOneWidget);
    expect(action.hitTestable(), findsNothing);
    expect(actionSemantics, findsNothing);
    expect(focus.canRequestFocus, isFalse);

    await tester.pumpAndSettle();
    expect(action.hitTestable(), findsOneWidget);
    expect(actionSemantics, findsOneWidget);
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);

    await tester.tap(toggle);
    await tester.pump();
    expect(action, findsOneWidget);
    expect(action.hitTestable(), findsNothing);
    expect(actionSemantics, findsNothing);
    expect(focus.canRequestFocus, isFalse);
    expect(focus.hasPrimaryFocus, isFalse);
    await tester.pumpAndSettle();
    semantics.dispose();
  });

  testWidgets('A reduced route keeps the iOS edge swipe', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MotionPageRoute<void>(
                  reduced: true,
                  builder: (_) => const Scaffold(body: Text('详情')),
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('详情'), findsOneWidget);
    await tester.dragFrom(const Offset(2, 300), const Offset(610, 0));
    await tester.pumpAndSettle();
    expect(find.text('详情'), findsNothing);
    expect(find.text('打开'), findsOneWidget);
  });
}
