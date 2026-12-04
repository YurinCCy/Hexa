import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'hexa_motion.dart';

class WorksheetScrollController extends ScrollController {
  @override
  ScrollPositionWithSingleContext createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => WorksheetScrollPosition(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
  );
}

class WorksheetScrollPosition extends ScrollPositionWithSingleContext {
  WorksheetScrollPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
    super.initialPixels,
    super.keepScrollOffset,
  });

  Object? _disclosureOwner;
  double? Function()? _disclosureOffset;
  double? _disclosureDeltaBeforeLayout;
  double? Function()? _answerOffset;
  double? Function()? _olderExtent;
  bool _recenter = false;

  (int, String)? get answerScrollTarget => switch (activity) {
    _WorksheetAnswerScroll(:final target) => target,
    _ => null,
  };

  bool get isScrollingToLatest => activity is _LatestReplyScroll;

  void scrollToLatest() {
    if (!isScrollingToLatest) beginActivity(_LatestReplyScroll(this));
  }

  @override
  void absorb(ScrollPosition other) {
    super.absorb(other);
    if (other is WorksheetScrollPosition) {
      _disclosureOwner = other._disclosureOwner;
      _disclosureOffset = other._disclosureOffset;
      _disclosureDeltaBeforeLayout = other._disclosureDeltaBeforeLayout;
      _answerOffset = other._answerOffset;
      _olderExtent = other._olderExtent;
      _recenter = other._recenter;
    }
  }

  void scrollToAnswer(
    (int, String) target,
    double? Function() offset,
    double? Function() measureOffset,
  ) {
    if (answerScrollTarget == target) return;
    final scroll = _WorksheetAnswerScroll(this, target, offset, measureOffset);
    beginActivity(scroll);
    scroll.start();
  }

  void jumpToAnswer(double offset, double? Function() followLayout) {
    jumpTo(offset.clamp(minScrollExtent, maxScrollExtent));
    _answerOffset = followLayout;
  }

  void recenterOnLayout({
    double? Function()? answerOffset,
    double? Function()? olderExtent,
  }) {
    goIdle();
    _clearDisclosure();
    _answerOffset = answerOffset;
    _olderExtent = olderExtent;
    _recenter = true;
  }

  void beginDisclosure(Object owner) {
    if (isScrollingNotifier.value) goIdle();
    _answerOffset = null;
    _recenter = false;
    _disclosureOffset = null;
    _disclosureOwner = owner;
    _disclosureDeltaBeforeLayout = null;
  }

  void prepareDisclosureLayout(Object owner, double delta) {
    if (!identical(_disclosureOwner, owner)) return;
    _disclosureDeltaBeforeLayout = delta;
  }

  void cancelDisclosure(Object owner) {
    if (!identical(_disclosureOwner, owner)) return;
    _clearDisclosure();
  }

  void _clearDisclosure() {
    _disclosureOwner = null;
    _disclosureOffset = null;
    _disclosureDeltaBeforeLayout = null;
  }

  void alignDisclosure(Object owner, double? Function() offset) {
    if (!identical(_disclosureOwner, owner)) return;
    _disclosureOffset = offset;
  }

  @override
  void beginActivity(ScrollActivity? newActivity) {
    // Idle positions renew their idle activity as viewport dimensions change.
    if (newActivity != null && newActivity is! IdleScrollActivity) {
      _clearDisclosure();
      _answerOffset = null;
      _recenter = false;
    }
    super.beginActivity(newActivity);
  }

  @override
  void jumpTo(double value) {
    _clearDisclosure();
    _answerOffset = null;
    _recenter = false;
    super.jumpTo(value);
  }

  @override
  void pointerScroll(double delta) {
    if (delta != 0) {
      _clearDisclosure();
      _answerOffset = null;
      _recenter = false;
    }
    super.pointerScroll(delta);
  }

  @override
  bool applyViewportDimension(double viewportDimension) {
    if (hasViewportDimension && this.viewportDimension != viewportDimension) {
      _clearDisclosure();
    }
    final accepted = super.applyViewportDimension(viewportDimension);
    if (_recenter) {
      _recenter = false;
      correctPixels(_answerOffset == null ? 0 : -viewportDimension);
      return false;
    }
    final delta = _disclosureDeltaBeforeLayout;
    _disclosureDeltaBeforeLayout = null;
    if (delta == null) return accepted;

    final target = (pixels + delta)
        .clamp(minScrollExtent, maxScrollExtent)
        .toDouble();
    if (target == pixels) return accepted;
    // An instant collapse can move the entire row out of the sliver's cache.
    // Start layout at the compact row's offset so its anchor can be measured.
    correctPixels(target);
    return false;
  }

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final olderExtent = _olderExtent?.call();
    if (olderExtent != null) {
      // A centered reverse viewport normally allows offset zero even when
      // its older segment is shorter than the viewport. Keep the oldest edge
      // at the same position it has in a single, unsplit list.
      maxScrollExtent = math.max(
        minScrollExtent,
        olderExtent - viewportDimension,
      );
    }
    final scroll = activity;
    final offset = scroll is _WorksheetAnswerScroll
        ? scroll.offsetForLayout(minScrollExtent, maxScrollExtent)
        : _disclosureOffset?.call() ?? _answerOffset?.call();
    if (offset != null) {
      final target = offset.clamp(minScrollExtent, maxScrollExtent).toDouble();
      if ((target - pixels).abs() > 0.5) {
        // Resolve the heading or a changed disclosure height before paint.
        correctPixels(target);
        return false;
      }
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

/// Keeps a disclosure header in view as its message changes height.
class WorksheetDisclosureAnchor {
  final headerKey = GlobalKey();
  final _extentKey = GlobalKey();
  ScrollableState? _scrollable;
  RenderSliverMultiBoxAdaptor? _sliver;
  RenderObject? _row;
  double _initialRowOffset = 0;
  double _initialOffset = 0;
  double _initialHeight = 0;
  double _openingStart = 0;
  double _openingDistance = 0;
  bool _messageGrowsUp = true;
  double _progress = 0;

  WorksheetScrollPosition? get _position {
    final scrollable = _scrollable;
    if (scrollable == null || !scrollable.mounted) return null;
    final position = scrollable.position;
    return position is WorksheetScrollPosition ? position : null;
  }

  void begin(BuildContext context, {required bool opening}) {
    cancel();
    final scrollable = Scrollable.maybeOf(context);
    final position = scrollable?.position;
    final header = headerKey.currentContext?.findRenderObject();
    final extent = _extentKey.currentContext?.findRenderObject();
    final viewport = header == null
        ? null
        : RenderAbstractViewport.maybeOf(header);
    if (position is! WorksheetScrollPosition ||
        extent is! RenderBox ||
        !extent.hasSize ||
        header is! RenderBox ||
        !header.hasSize ||
        viewport == null) {
      return;
    }

    final (row, sliver) = worksheetMessageLayout(extent);
    final rowOffset = sliver?.childScrollOffset(row);
    if (sliver != null && rowOffset != null) {
      _row = row;
      _sliver = sliver;
      _initialRowOffset = rowOffset;
    }
    _messageGrowsUp =
        sliver?.constraints.growthDirection != GrowthDirection.reverse;
    _openingStart = _progress;
    _initialOffset = position.pixels;
    _initialHeight = extent.size.height;
    final headerInset =
        _initialOffset - viewport.getOffsetToReveal(header, 1).offset;
    final preview = math.min(
      10 * MediaQuery.textScalerOf(context).scale(16),
      position.viewportDimension * 0.55,
    );
    final readingStart = math.max(
      28.0,
      position.viewportDimension - header.size.height - preview,
    );
    _openingDistance = opening ? math.max(0.0, headerInset - readingStart) : 0;
    _scrollable = scrollable;
    position.beginDisclosure(this);
  }

  void update(double progress, {double heightOutsideHeader = 0}) {
    if (progress == 0 && _progress > 0 && _messageGrowsUp) {
      final header = headerKey.currentContext?.findRenderObject();
      final extent = _extentKey.currentContext?.findRenderObject();
      final position = _position;
      if (position != null &&
          header is RenderBox &&
          extent is RenderBox &&
          header.hasSize &&
          extent.hasSize) {
        position.prepareDisclosureLayout(
          this,
          header.size.height + heightOutsideHeader - extent.size.height,
        );
      }
    }
    _progress = progress;
  }

  void cancel() {
    _position?.cancelDisclosure(this);
    _scrollable = null;
    _row = null;
    _sliver = null;
  }

  void _align() {
    final position = _position;
    final extent = _extentKey.currentContext?.findRenderObject();
    if (position == null || extent is! RenderBox) return;

    final openingProgress = _openingStart == 1
        ? 1.0
        : ((_progress - _openingStart) / (1 - _openingStart)).clamp(0.0, 1.0);
    final target =
        _initialOffset +
        (_messageGrowsUp ? extent.size.height - _initialHeight : 0) -
        _openingDistance * openingProgress;
    final row = _row;
    final sliver = _sliver;
    position.alignDisclosure(this, () {
      if (row == null || sliver == null) return target;
      if (!identical(row.parent, sliver)) return null;
      final rowOffset = sliver.childScrollOffset(row);
      if (rowOffset == null) return null;
      // Include layout changes from other messages until the user scrolls.
      return target +
          (rowOffset - _initialRowOffset) * (_messageGrowsUp ? 1 : -1);
    });
  }

  Widget track(Widget child) => Listener(
    onPointerDown: (_) => cancel(),
    child: NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _align();
        return false;
      },
      child: SizeChangedLayoutNotifier(key: _extentKey, child: child),
    ),
  );
}

(RenderObject, RenderSliverMultiBoxAdaptor?) worksheetMessageLayout(
  RenderObject child,
) {
  var row = child;
  var parent = row.parent;
  while (parent != null) {
    if (parent is RenderSliverMultiBoxAdaptor) return (row, parent);
    row = parent;
    parent = row.parent;
  }
  return (child, null);
}

class _LatestReplyScroll extends DrivenScrollActivity {
  _LatestReplyScroll(WorksheetScrollPosition super.delegate)
    : super(
        from: delegate.pixels,
        to: 0,
        duration: HexaMotion.scroll,
        curve: HexaMotion.arrive,
        vsync: delegate.context.vsync,
      );
}

/// Drives the lazy list in one activity. Once the heading has been laid out,
/// the remaining distance controls braking without restarting the animation.
class _WorksheetAnswerScroll extends ScrollActivity {
  _WorksheetAnswerScroll(
    WorksheetScrollPosition position,
    this.target,
    this.answerOffset,
    this.measureOffset,
  ) : super(position) {
    _ticker = position.context.vsync.createTicker(_tick);
  }

  final (int, String) target;
  final double? Function() answerOffset;
  final double? Function() measureOffset;
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  double _velocity = 0;
  double? _plannedGap;

  void start() => _ticker.start();

  @override
  bool get shouldIgnorePointer => true;

  @override
  bool get isScrolling => true;

  @override
  double get velocity => _velocity;

  double? offsetForLayout(double minExtent, double maxExtent) {
    final gap = _plannedGap;
    if (gap == null) return null;
    final destination = answerOffset();
    if (destination == null) return null;
    // A route drawing can resize this row or a newer one. Move the scroll
    // coordinate with the heading before paint so its screen motion continues.
    return destination.clamp(minExtent, maxExtent) - gap;
  }

  void _tick(Duration elapsed) {
    final position = delegate as WorksheetScrollPosition;
    final seconds = math.min(
      (elapsed - _lastTick).inMicroseconds / Duration.microsecondsPerSecond,
      0.05,
    );
    _lastTick = elapsed;
    if (seconds <= 0) return;

    final pixels = position.pixels;
    final destination = measureOffset();
    final limit = destination == null
        ? position.minScrollExtent
        : destination
              .clamp(position.minScrollExtent, position.maxScrollExtent)
              .toDouble();
    final distance = limit - pixels;
    if (distance.abs() <= 0.5) {
      _plannedGap = destination == null ? null : 0;
      position.setPixels(limit);
      position.goIdle();
      if (destination != null) position._answerOffset = answerOffset;
      return;
    }

    final cruise = (position.viewportDimension * 5).clamp(650.0, 4200.0);
    final drive = cruise * 1000 / HexaMotion.micro.inMilliseconds;
    final brake = cruise * 1000 / HexaMotion.scroll.inMilliseconds;
    final speed = math.min(cruise, math.sqrt(2 * brake * distance.abs()));
    final desired = speed * distance.sign;
    final rate = desired.abs() < _velocity.abs() ? brake : drive;
    final nextVelocity =
        _velocity +
        (desired - _velocity).clamp(-rate * seconds, rate * seconds);
    final step = (_velocity + nextVelocity) * seconds / 2;
    _velocity = nextVelocity;
    final next = (pixels + math.min(distance.abs(), step.abs()) * step.sign)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    _plannedGap = destination == null ? null : limit - next;
    position.setPixels(next);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}
