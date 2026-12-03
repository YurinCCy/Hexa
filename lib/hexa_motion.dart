import 'dart:async';

import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

abstract final class HexaMotion {
  static const micro = Duration(milliseconds: 120);
  static const enter = Duration(milliseconds: 230);
  static const stagger = Duration(milliseconds: 22);
  static const reflow = Duration(milliseconds: 150);
  static const scroll = Duration(milliseconds: 240);
  static const removal = Duration(milliseconds: 180);
  static const menu = Duration(milliseconds: 180);
  static const dialog = Duration(milliseconds: 220);
  static const dialogReturn = Duration(milliseconds: 170);
  static const sheet = Duration(milliseconds: 300);
  static const sheetReturn = Duration(milliseconds: 230);
  static const androidPage = Duration(milliseconds: 330);
  static const androidPageReturn = Duration(milliseconds: 270);
  static const arrive = Cubic(0.22, 0.76, 0.24, 1);
  static const depart = Cubic(0.4, 0, 0.72, 0.32);
  static const reverseDepart = FlippedCurve(depart);
  static const fold = Curves.easeInOutCubic;
  static const pressScale = 0.97;
  static const entranceDistance = 8.0;
  static const dialogScale = 0.98;
  static const dialogOffset = Offset(0, 0.012);
  static const sidePanelOffset = Offset(-0.06, 0);

  static final pressSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 670,
    ratio: 1,
  );
  static final disclosureSpring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 440,
    ratio: 1,
  );

  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

  static Duration duration(BuildContext context, Duration normal) =>
      reduced(context) ? Duration.zero : normal;

  static AnimationStyle menuStyle(BuildContext context) => reduced(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          duration: menu,
          curve: arrive,
          reverseCurve: reverseDepart,
        );

  static bool canOpenRoute(BuildContext context) =>
      ModalRoute.of(context)?.isCurrent != false;

  static Future<void> reveal(
    BuildContext target, {
    double alignment = 0,
    Duration timing = scroll,
  }) => Scrollable.ensureVisible(
    target,
    alignment: alignment,
    duration: duration(target, timing),
    curve: arrive,
  );

  static void showNotice(BuildContext context, SnackBar notice) {
    ScaffoldMessenger.of(context).showSnackBar(
      notice,
      snackBarAnimationStyle: reduced(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: dialog,
              reverseDuration: dialogReturn,
            ),
    );
  }

  static Color focusFill(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fill = colors.surfaceContainerLowest;
    final focused = Color.alphaBlend(
      colors.primary.withValues(alpha: 0.035),
      fill,
    );
    return WidgetStateColor.resolveWith(
      (states) => states.contains(WidgetState.focused) ? focused : fill,
    );
  }
}

/// Re-targets a spring from its current position and velocity.
class MotionSpring extends StatefulWidget {
  const MotionSpring({
    super.key,
    required this.target,
    required this.spring,
    required this.builder,
    this.child,
  });

  final double target;
  final SpringDescription spring;
  final ValueWidgetBuilder<double> builder;
  final Widget? child;

  @override
  State<MotionSpring> createState() => _MotionSpringState();
}

class _MotionSpringState extends State<MotionSpring>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController.unbounded(
    vsync: this,
    value: widget.target,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (HexaMotion.reduced(context)) _controller.value = widget.target;
  }

  @override
  void didUpdateWidget(MotionSpring oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.target == widget.target) return;
    final position = _controller.value;
    if (HexaMotion.reduced(context) || position == widget.target) {
      _controller.value = widget.target;
      return;
    }
    _controller.animateWith(
      SpringSimulation(
        widget.spring,
        position,
        widget.target,
        _controller.velocity,
        tolerance: const Tolerance(distance: 0.001, velocity: 0.015),
        snapToEnd: true,
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    child: widget.child,
    builder: (context, child) =>
        widget.builder(context, _controller.value, child),
  );
}

/// Uses the underlying Material control's own gesture, focus and hover state.
class MotionPress extends StatefulWidget {
  const MotionPress({super.key, required this.builder});

  final Widget Function(WidgetStatesController) builder;

  @override
  State<MotionPress> createState() => _MotionPressState();
}

class _MotionPressState extends State<MotionPress> {
  late final _states = WidgetStatesController()..addListener(_stateChanged);
  bool _pressed = false;
  bool _updateQueued = false;

  void _stateChanged() {
    final states = _states.value;
    final pressed =
        states.contains(WidgetState.pressed) &&
        !states.contains(WidgetState.disabled);
    if (_pressed == pressed) return;
    // Disabling a button also clears its pressed state during its own build.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_updateQueued) return;
      _updateQueued = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _updateQueued = false;
        if (mounted) _stateChanged();
      });
    } else {
      setState(() => _pressed = pressed);
    }
  }

  @override
  void dispose() {
    _states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MotionSpring(
    spring: HexaMotion.pressSpring,
    target: _pressed && !HexaMotion.reduced(context)
        ? HexaMotion.pressScale
        : 1,
    child: widget.builder(_states),
    builder: (context, scale, child) =>
        Transform.scale(scale: scale, transformHitTests: false, child: child),
  );
}

/// A short entrance for newly visible content. It keeps the child interactive.
class MotionEntrance extends StatefulWidget {
  const MotionEntrance({
    super.key,
    required this.child,
    this.enabled = true,
    this.delay = Duration.zero,
    this.distance = HexaMotion.entranceDistance,
  });

  final Widget child;
  final bool enabled;
  final Duration delay;
  final double distance;

  @override
  State<MotionEntrance> createState() => _MotionEntranceState();
}

class _MotionEntranceState extends State<MotionEntrance>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double> _progress = kAlwaysCompleteAnimation;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = HexaMotion.reduced(context);
    if (_initialized) {
      if (reduced && _controller?.isAnimating == true) _controller!.value = 1;
      return;
    }
    _initialized = true;
    if (!widget.enabled || reduced) return;
    final duration = HexaMotion.enter + widget.delay;
    _controller = AnimationController(vsync: this, duration: duration);
    _progress = _controller!.drive(
      CurveTween(
        curve: Interval(
          widget.delay.inMicroseconds / duration.inMicroseconds,
          1,
          curve: HexaMotion.arrive,
        ),
      ),
    );
    _controller!.forward();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _progress,
    child: widget.child,
    builder: (context, child) => Transform.translate(
      offset: Offset(0, widget.distance * (1 - _progress.value)),
      child: child,
    ),
  );
}

class MotionSize extends StatefulWidget {
  const MotionSize({super.key, required this.child});

  final Widget child;

  @override
  State<MotionSize> createState() => _MotionSizeState();
}

class _MotionSizeState extends State<MotionSize> {
  final _contentKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final content = KeyedSubtree(key: _contentKey, child: widget.child);
    if (HexaMotion.reduced(context)) return content;
    return AnimatedSize(
      duration: HexaMotion.reflow,
      alignment: Alignment.topCenter,
      curve: HexaMotion.fold,
      child: content,
    );
  }
}

class MotionIcon extends StatefulWidget {
  const MotionIcon(this.icon, {super.key});

  final IconData icon;

  @override
  State<MotionIcon> createState() => _MotionIconState();
}

class _MotionIconState extends State<MotionIcon> {
  bool _changed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (HexaMotion.reduced(context)) _changed = false;
  }

  @override
  void didUpdateWidget(MotionIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.icon != widget.icon) _changed = !HexaMotion.reduced(context);
  }

  @override
  Widget build(BuildContext context) {
    if (!_changed) return Icon(widget.icon);
    return TweenAnimationBuilder<double>(
      key: ValueKey(widget.icon),
      tween: Tween(begin: 0.85, end: 1),
      duration: HexaMotion.micro,
      curve: HexaMotion.arrive,
      child: Icon(widget.icon),
      builder: (context, scale, child) =>
          Transform.scale(scale: scale, child: child),
    );
  }
}

class MotionProgress extends StatelessWidget {
  const MotionProgress(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => HexaMotion.reduced(context)
      ? Semantics(
          label: label,
          liveRegion: true,
          child: SizedBox(
            height: 4,
            width: double.infinity,
            child: ColoredBox(
              color: Theme.of(context).colorScheme.primaryContainer,
            ),
          ),
        )
      : RepaintBoundary(
          child: Semantics(
            liveRegion: true,
            child: LinearProgressIndicator(semanticsLabel: label),
          ),
        );
}

class MotionStatus extends StatelessWidget {
  const MotionStatus(
    this.label, {
    super.key,
    this.waiting = false,
    this.failed = false,
  });

  final String label;
  final bool waiting;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = Text(
      label,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: failed
            ? theme.colorScheme.error
            : theme.colorScheme.onSurfaceVariant,
      ),
    );
    if (!waiting) return Semantics(liveRegion: true, child: text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(child: text),
        const SizedBox(height: 8),
        MotionProgress(label),
      ],
    );
  }
}

class MotionPageRoute<T> extends MaterialPageRoute<T> {
  MotionPageRoute({required super.builder, required this.reduced});

  final bool reduced;

  bool get _reduceMotion =>
      reduced || (navigator != null && HexaMotion.reduced(navigator!.context));

  bool get _isAndroid =>
      navigator != null &&
      Theme.of(navigator!.context).platform == TargetPlatform.android;

  @override
  Duration get transitionDuration => _reduceMotion
      ? Duration.zero
      : _isAndroid
      ? HexaMotion.androidPage
      : super.transitionDuration;

  @override
  Duration get reverseTransitionDuration => _reduceMotion
      ? Duration.zero
      : _isAndroid
      ? HexaMotion.androidPageReturn
      : super.reverseTransitionDuration;

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) =>
      !_reduceMotion && super.canTransitionFrom(previousRoute);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final instant = reduced || HexaMotion.reduced(context);
    // Keep the platform transition widget, including iOS's edge gesture
    // detector, while holding its visual progress at the resting position.
    return super.buildTransitions(
      context,
      instant ? kAlwaysCompleteAnimation : animation,
      instant ? kAlwaysDismissedAnimation : secondaryAnimation,
      child,
    );
  }
}

Future<T?> showMotionSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useSafeArea = false,
}) {
  if (!HexaMotion.canOpenRoute(context)) return Future<T?>.value();
  final navigator = Navigator.of(context);
  final localizations = MaterialLocalizations.of(context);
  final controller = _ModalMotionController(
    vsync: navigator,
    reduced: HexaMotion.reduced(context),
    enter: HexaMotion.sheet,
    exit: HexaMotion.sheetReturn,
  );
  final route = ModalBottomSheetRoute<T>(
    builder: builder,
    capturedThemes: InheritedTheme.capture(
      from: context,
      to: navigator.context,
    ),
    barrierLabel: localizations.scrimLabel,
    barrierOnTapHint: localizations.scrimOnTapHint(
      localizations.bottomSheetLabel,
    ),
    modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor,
    isScrollControlled: true,
    useSafeArea: useSafeArea,
    showDragHandle: true,
    transitionAnimationController: controller,
    sheetAnimationStyle: const AnimationStyle(
      curve: HexaMotion.arrive,
      reverseCurve: HexaMotion.reverseDepart,
    ),
  );
  final result = navigator.push(route);
  unawaited(route.completed.then<void>((_) => controller.dispose()));
  return result;
}

Future<T?> showMotionDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool sidePanel = false,
}) {
  if (!HexaMotion.canOpenRoute(context)) return Future<T?>.value();
  final navigator = Navigator.of(context, rootNavigator: true);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  return navigator.push(
    _MotionDialogRoute<T>(
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      reduced: HexaMotion.reduced(context),
      sidePanel: sidePanel,
      pageBuilder: (context, _, _) =>
          SafeArea(child: themes.wrap(Builder(builder: builder))),
    ),
  );
}

class _MotionDialogRoute<T> extends RawDialogRoute<T> {
  _MotionDialogRoute({
    required super.barrierLabel,
    required super.pageBuilder,
    required this.sidePanel,
    required this.reduced,
  }) : super(
         transitionDuration: HexaMotion.dialog,
         barrierColor: Colors.black54,
         barrierDismissible: true,
         traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
       );

  final bool sidePanel;
  final bool reduced;
  CurvedAnimation? _progress;

  @override
  Duration get reverseTransitionDuration => HexaMotion.dialogReturn;

  @override
  AnimationController createAnimationController() => _ModalMotionController(
    vsync: navigator!,
    reduced: reduced,
    enter: transitionDuration,
    exit: reverseTransitionDuration,
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final progress = _progress ??= CurvedAnimation(
      parent: animation,
      curve: HexaMotion.arrive,
      reverseCurve: HexaMotion.reverseDepart,
    );
    return FadeTransition(
      opacity: progress,
      child: SlideTransition(
        position: progress.drive(
          Tween(
            begin: sidePanel
                ? HexaMotion.sidePanelOffset
                : HexaMotion.dialogOffset,
            end: Offset.zero,
          ),
        ),
        child: sidePanel
            ? child
            : ScaleTransition(
                scale: progress.drive(
                  Tween(begin: HexaMotion.dialogScale, end: 1),
                ),
                child: child,
              ),
      ),
    );
  }

  @override
  void dispose() {
    _progress?.dispose();
    super.dispose();
  }
}

/// Drives both the modal content and its barrier from the same preference.
class _ModalMotionController extends AnimationController
    with WidgetsBindingObserver {
  _ModalMotionController({
    required super.vsync,
    required bool reduced,
    required Duration enter,
    required Duration exit,
  }) : _reduced = reduced,
       _enter = enter,
       _exit = exit,
       super(
         duration: reduced ? Duration.zero : enter,
         reverseDuration: reduced ? Duration.zero : exit,
       ) {
    WidgetsBinding.instance.addObserver(this);
  }

  bool _reduced;
  final Duration _enter;
  final Duration _exit;

  @override
  void didChangeAccessibilityFeatures() {
    final reduced = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .disableAnimations;
    if (_reduced == reduced) return;
    _reduced = reduced;
    duration = reduced ? Duration.zero : _enter;
    reverseDuration = reduced ? Duration.zero : _exit;
    if (reduced && isAnimating) {
      final closing = status == AnimationStatus.reverse;
      stop(canceled: false);
      value = closing ? lowerBound : upperBound;
    }
  }

  @override
  TickerFuture fling({
    double velocity = 1,
    SpringDescription? springDescription,
    AnimationBehavior? animationBehavior,
  }) => _reduced
      ? (velocity < 0 ? reverse() : forward())
      : super.fling(
          velocity: velocity,
          springDescription: springDescription,
          animationBehavior: animationBehavior,
        );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
