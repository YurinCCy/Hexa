import 'dart:math' show pi;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import 'hexa_motion.dart';
import 'worksheet_scroll.dart';

/// Shares the spring, clipping and collapsed interaction behavior of disclosures.
class MotionDisclosureTransition extends StatelessWidget {
  const MotionDisclosureTransition({
    super.key,
    required this.expanded,
    required this.body,
    required this.builder,
    this.maintainState = true,
    this.preview,
    this.previewFraction = 0,
  });

  final bool expanded;
  final Widget? body;
  final ValueWidgetBuilder<double> builder;
  final bool maintainState;
  final Widget? preview;
  final double previewFraction;

  @override
  Widget build(BuildContext context) => MotionSpring(
    target: expanded ? 1 : 0,
    spring: HexaMotion.disclosureSpring,
    child: body,
    builder: (context, value, child) {
      final progress = value.clamp(0.0, 1.0);
      final closed = progress == 0;
      final interactive = expanded && progress == 1;
      return builder(
        context,
        progress,
        closed && preview != null
            ? preview
            : child == null || (closed && !expanded && !maintainState)
            ? null
            : ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: lerpDouble(previewFraction, 1, progress),
                  child: Offstage(
                    offstage: closed,
                    child: TickerMode(
                      enabled: expanded,
                      child: ExcludeFocus(
                        excluding: !interactive,
                        child: ExcludeSemantics(
                          excluding: !interactive,
                          child: IgnorePointer(
                            ignoring: !interactive,
                            child: child,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
      );
    },
  );
}

class MotionDisclosureChevron extends StatelessWidget {
  const MotionDisclosureChevron(this.progress, {super.key, this.size});

  final double progress;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Transform.rotate(
      angle: -pi * progress,
      child: Icon(
        Icons.expand_more,
        size: size,
        color: Color.lerp(colors.onSurfaceVariant, colors.primary, progress),
      ),
    );
  }
}

/// Keeps the body mounted after its first opening.
class MotionDisclosure extends StatefulWidget {
  const MotionDisclosure({
    super.key,
    required this.title,
    required this.body,
    this.inline = false,
  });

  final String title;
  final Widget body;
  final bool inline;

  @override
  State<MotionDisclosure> createState() => _MotionDisclosureState();
}

class _MotionDisclosureState extends State<MotionDisclosure> {
  final _anchor = WorksheetDisclosureAnchor();
  final _headerFocus = FocusNode();
  final _bodyFocus = FocusScopeNode();
  bool? _storedExpanded;
  bool _opened = false;

  bool get _expanded => _storedExpanded ?? false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_storedExpanded != null) return;
    _storedExpanded = widget.key is PageStorageKey
        ? PageStorage.maybeOf(context)?.readState(context) as bool? ?? false
        : false;
    _opened = _expanded;
  }

  void _toggle() {
    final opening = !_expanded;
    if (!opening && _bodyFocus.hasFocus) _headerFocus.requestFocus();
    _anchor.begin(context, opening: opening);
    setState(() {
      _storedExpanded = opening;
      _opened = true;
    });
    if (widget.key is PageStorageKey) {
      PageStorage.maybeOf(context)?.writeState(context, opening);
    }
  }

  @override
  void dispose() {
    _anchor.cancel();
    _headerFocus.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inline = widget.inline;
    final title = Text(widget.title, style: theme.textTheme.bodyLarge);
    return _anchor.track(
      MotionDisclosureTransition(
        expanded: _expanded,
        body: _opened
            ? Padding(
                padding: inline
                    ? const EdgeInsets.only(top: 4)
                    : const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: FocusScope(node: _bodyFocus, child: widget.body),
              )
            : null,
        builder: (context, progress, body) {
          _anchor.update(progress);
          final radius = BorderRadius.circular(lerpDouble(12, 16, progress)!);
          return Material(
            type: inline ? MaterialType.transparency : MaterialType.canvas,
            color: inline ? null : colors.surfaceContainerLow,
            borderRadius: inline ? null : radius,
            clipBehavior: inline ? Clip.none : Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  key: _anchor.headerKey,
                  container: true,
                  button: true,
                  expanded: _expanded,
                  child: InkWell(
                    focusNode: _headerFocus,
                    onTap: _toggle,
                    borderRadius: radius,
                    overlayColor: WidgetStateProperty.resolveWith((states) {
                      if (states.contains(WidgetState.pressed)) {
                        return colors.primary.withValues(alpha: 0.1);
                      }
                      if (states.contains(WidgetState.hovered) ||
                          states.contains(WidgetState.focused)) {
                        return colors.primary.withValues(alpha: 0.06);
                      }
                      return null;
                    }),
                    child: Padding(
                      padding: inline
                          ? EdgeInsets.zero
                          : const EdgeInsets.symmetric(horizontal: 12),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 56),
                        child: Row(
                          children: [
                            Expanded(child: title),
                            MotionDisclosureChevron(progress),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                ?body,
              ],
            ),
          );
        },
      ),
    );
  }
}
