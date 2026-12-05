import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'hexa_motion.dart';

// Slot numbers belong to the bundled OpenChemLib 9.26.0 editor.
enum SketchTool {
  select(2, '选择', icon: Icons.gesture_outlined, hint: '点按原子或键，从空白处拖动可圈选。'),
  delete(4, '删除', icon: Icons.backspace_outlined, hint: '点按要删除的原子或键。'),
  bond(5, '连键', hint: '拖动连接两个原子，或拖向空白处添加原子。'),
  solid(6, '实楔', hint: '点按已有键，或从手性中心拖向取代基。'),
  dashed(23, '虚楔', hint: '点按已有键，或从手性中心拖向取代基。'),
  undo(17, '撤销', icon: Icons.undo_outlined),
  chain(22, '碳链', hint: '拖动可绘制连续的碳链。'),
  threeRing(7, '三元环', ringSize: 3),
  fourRing(24, '四元环', ringSize: 4),
  fiveRing(8, '五元环', ringSize: 5),
  sixRing(25, '六元环', ringSize: 6),
  sevenRing(9, '七元环', ringSize: 7),
  aromaticRing(26, '芳香环', ringSize: 6),
  carbon(11, '碳', symbol: 'C'),
  nitrogen(12, '氮', symbol: 'N'),
  oxygen(13, '氧', symbol: 'O'),
  sulfur(30, '硫', symbol: 'S'),
  phosphorus(29, '磷', symbol: 'P'),
  hydrogen(16, '氢', symbol: 'H'),
  fluorine(14, '氟', symbol: 'F'),
  chlorine(31, '氯', symbol: 'Cl'),
  bromine(15, '溴', symbol: 'Br'),
  iodine(32, '碘', symbol: 'I'),
  silicon(28, '硅', symbol: 'Si'),
  customAtom(33, '其他原子', icon: Icons.more_horiz),
  positive(10, '增加正电荷', icon: Icons.add),
  negative(27, '增加负电荷', icon: Icons.remove),
  unknownStereo(3, '标记未知构型', icon: Icons.question_mark_rounded),
  stereoGroup(20, '立体构型分组', icon: Icons.group_work_outlined),
  zoom(18, '缩放与旋转', icon: Icons.zoom_in_outlined, hint: '在画布上拖动可缩放或旋转结构。'),
  clean(1, '整理布局', icon: Icons.auto_fix_high_outlined),
  clear(0, '清空画布', icon: Icons.delete_outline);

  const SketchTool(
    this.slot,
    this.label, {
    this.icon,
    this.symbol,
    this.ringSize,
    this.hint,
  });

  final int slot;
  final String label;
  final IconData? icon;
  final String? symbol;
  final int? ringSize;
  final String? hint;

  bool get isAction =>
      this == SketchTool.undo ||
      this == SketchTool.clean ||
      this == SketchTool.clear;
}

enum _ToolGroup {
  skeleton('骨架', [
    SketchTool.chain,
    SketchTool.threeRing,
    SketchTool.fourRing,
    SketchTool.fiveRing,
    SketchTool.sixRing,
    SketchTool.sevenRing,
    SketchTool.aromaticRing,
  ], glyph: SketchTool.sixRing),
  atoms('元素', [
    SketchTool.carbon,
    SketchTool.nitrogen,
    SketchTool.oxygen,
    SketchTool.sulfur,
    SketchTool.phosphorus,
    SketchTool.hydrogen,
    SketchTool.fluorine,
    SketchTool.chlorine,
    SketchTool.bromine,
    SketchTool.iodine,
    SketchTool.silicon,
    SketchTool.customAtom,
  ], glyph: SketchTool.carbon),
  charge('电荷', [
    SketchTool.positive,
    SketchTool.negative,
  ], icon: Icons.exposure_outlined),
  stereo('构型', [
    SketchTool.unknownStereo,
    SketchTool.stereoGroup,
  ], glyph: SketchTool.solid),
  more('更多', [
    SketchTool.zoom,
    SketchTool.clean,
    SketchTool.clear,
  ], icon: Icons.more_horiz);

  const _ToolGroup(this.label, this.tools, {this.icon, this.glyph});

  final String label;
  final List<SketchTool> tools;
  final IconData? icon;
  final SketchTool? glyph;
}

class SketchShortcuts extends StatelessWidget {
  const SketchShortcuts({
    super.key,
    required this.active,
    required this.onSelect,
  });

  static const _shortcuts = <SketchTool>[
    SketchTool.select,
    SketchTool.delete,
    SketchTool.bond,
    SketchTool.solid,
    SketchTool.dashed,
    SketchTool.undo,
  ];

  final SketchTool active;
  final ValueChanged<SketchTool>? onSelect;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final tools = [
        for (final tool in _shortcuts)
          Tooltip(
            message: tool.label,
            excludeFromSemantics: true,
            child: Semantics(
              selected: tool.isAction ? null : active == tool,
              child: TextButton(
                onPressed: onSelect == null ? null : () => onSelect!(tool),
                style: _toolStyle(context, selected: active == tool),
                child: _ToolFace(glyph: _ToolGlyph(tool), label: tool.label),
              ),
            ),
          ),
      ];
      final textWidth = 2 * MediaQuery.textScalerOf(context).scale(12) + 12;
      final minWidth = 6 * textWidth.clamp(48, double.infinity) + 4;
      final shortScreen = MediaQuery.sizeOf(context).height < 460;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: constraints.maxWidth >= minWidth
            ? Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: tools,
              )
            : shortScreen
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: tools),
              )
            : Wrap(
                alignment: WrapAlignment.spaceEvenly,
                runSpacing: 4,
                children: tools,
              ),
      );
    },
  );
}

class SketchToolRail extends StatelessWidget {
  const SketchToolRail({
    super.key,
    required this.active,
    required this.onSelect,
  });

  final SketchTool active;
  final ValueChanged<SketchTool>? onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(12);
    final width = (2 * scale + 18).clamp(56.0, 90.0);
    return SizedBox(
      width: width,
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        children: [
          for (final group in _ToolGroup.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: PopupMenuButton<SketchTool>(
                tooltip: group.tools.contains(active)
                    ? '${group.label} · 当前${active.label}'
                    : group.label,
                enabled: onSelect != null,
                popUpAnimationStyle: HexaMotion.menuStyle(context),
                onSelected: onSelect,
                position: PopupMenuPosition.under,
                offset: Offset(width - 8, -48),
                initialValue: group.tools.contains(active) ? active : null,
                itemBuilder: (_) => [
                  for (final tool in group.tools)
                    PopupMenuItem(
                      value: tool,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _ToolGlyph(tool),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Text(
                              tool.symbol == null
                                  ? tool.label
                                  : '${tool.label}  ${tool.symbol}',
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                child: Builder(
                  builder: (context) {
                    final selected = group.tools.contains(active);
                    final glyph = selected ? active : group.glyph;
                    final color = onSelect == null
                        ? colors.onSurface.withValues(alpha: 0.38)
                        : selected
                        ? colors.onPrimaryContainer
                        : colors.onSurfaceVariant;
                    return Ink(
                      decoration: BoxDecoration(
                        color: selected && onSelect != null
                            ? colors.primaryContainer
                            : null,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 52),
                        child: Center(
                          child: DefaultTextStyle.merge(
                            style: TextStyle(color: color),
                            child: IconTheme.merge(
                              data: IconThemeData(color: color),
                              child: _ToolFace(
                                glyph: glyph == null
                                    ? Icon(group.icon, size: 20)
                                    : _ToolGlyph(glyph),
                                label: group.label,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

ButtonStyle _toolStyle(BuildContext context, {required bool selected}) {
  final colors = Theme.of(context).colorScheme;
  return TextButton.styleFrom(
    minimumSize: const Size(48, 52),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    foregroundColor: selected
        ? colors.onPrimaryContainer
        : colors.onSurfaceVariant,
    backgroundColor: selected ? colors.primaryContainer : null,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
}

class _ToolFace extends StatelessWidget {
  const _ToolFace({required this.glyph, required this.label});

  final Widget glyph;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      glyph,
      const SizedBox(height: 3),
      Text(label, style: const TextStyle(fontSize: 12, height: 1.25)),
    ],
  );
}

class _ToolGlyph extends StatelessWidget {
  const _ToolGlyph(this.tool);

  final SketchTool tool;

  @override
  Widget build(BuildContext context) {
    if (tool.icon case final icon?) return Icon(icon, size: 20);
    final color =
        IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface;
    if (tool.symbol case final symbol?) {
      return ExcludeSemantics(
        child: SizedBox.square(
          dimension: 20,
          child: Center(
            child: Text(
              symbol,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ),
      );
    }
    return CustomPaint(
      size: const Size.square(20),
      painter: _ChemicalGlyph(tool, color),
    );
  }
}

class _ChemicalGlyph extends CustomPainter {
  const _ChemicalGlyph(this.tool, this.color);

  final SketchTool tool;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color
      ..strokeWidth = 1.75
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (tool.ringSize case final sides?) {
      Offset point(int step, double radius) {
        final angle = 2 * math.pi * step / sides - math.pi / 2;
        return Offset(
          10 + radius * math.cos(angle),
          10 + radius * math.sin(angle),
        );
      }

      final ring = Path()
        ..addPolygon([for (var i = 0; i < sides; i++) point(i, 8)], true);
      canvas.drawPath(ring, line);
      if (tool == SketchTool.aromaticRing) {
        for (var i = 0; i < sides; i += 2) {
          canvas.drawLine(point(i, 4.6), point(i + 1, 4.6), line);
        }
      }
      return;
    }
    switch (tool) {
      case SketchTool.bond:
        canvas.drawLine(const Offset(3, 15), const Offset(17, 5), line);
      case SketchTool.solid:
        canvas.drawPath(
          Path()..addPolygon(const [
            Offset(2, 16),
            Offset(13, 3),
            Offset(18, 10),
          ], true),
          Paint()..color = color,
        );
      case SketchTool.dashed:
        for (var i = 0; i < 5; i++) {
          final step = i / 4;
          final center = Offset(3 + 13 * step, 15 - 10 * step);
          final width = 0.35 + 2.75 * step;
          final end = Offset(width * 0.61, width * 0.79);
          canvas.drawLine(center - end, center + end, line);
        }
      case SketchTool.chain:
        canvas.drawPath(
          Path()..addPolygon(const [
            Offset(2, 13),
            Offset(7, 8),
            Offset(12, 13),
            Offset(18, 7),
          ], false),
          line,
        );
      default:
        break;
    }
  }

  @override
  bool shouldRepaint(_ChemicalGlyph oldDelegate) =>
      oldDelegate.tool != tool || oldDelegate.color != color;
}
