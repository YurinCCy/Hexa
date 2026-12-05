import 'package:material_ui/material_ui.dart';

import 'functional_group_legend.dart';
import 'hexa_motion.dart';
import 'hexa_typography.dart';
import 'molecule_canvas.dart';
import 'molecule_renderer.dart';
import 'synthesis_route.dart';

class SynthesisRouteView extends StatefulWidget {
  const SynthesisRouteView({
    super.key,
    required this.route,
    required this.drawMolecules,
    this.annotate = false,
  });

  final SynthesisRoute route;
  final DrawMolecules drawMolecules;
  final bool annotate;

  @override
  State<SynthesisRouteView> createState() => _SynthesisRouteViewState();
}

class _SynthesisRouteViewState extends State<SynthesisRouteView> {
  late Future<List<List<MoleculeDrawing?>>> _drawings;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _loadDrawings();
  }

  @override
  void didUpdateWidget(SynthesisRouteView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.route != widget.route ||
        oldWidget.annotate != widget.annotate) {
      _loadDrawings();
    }
  }

  void _loadDrawings() {
    _drawings = _drawStages();
  }

  Future<List<List<MoleculeDrawing?>>> _drawStages() async {
    final stages = widget.route.structures
        .map((stage) => stage.species)
        .toList();
    final drawings = await widget.drawMolecules([
      for (final stage in stages)
        for (final species in stage) species.smiles,
    ], annotate: widget.annotate);
    final result = <List<MoleculeDrawing?>>[];
    var offset = 0;
    for (final stage in stages) {
      final end = offset + stage.length;
      result.add(drawings.sublist(offset, end));
      offset = end;
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final route = widget.route;
    return RepaintBoundary(
      child: Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: colors.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        child: MotionSize(
          child: FutureBuilder<List<List<MoleculeDrawing?>>>(
            future: _drawings,
            builder: (context, result) {
              final ready = result.connectionState == ConnectionState.done;
              final drawings = ready ? result.data : null;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '合成路线 · ${route.steps.length} 步',
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        MotionPress(
                          builder: (states) => TextButton(
                            statesController: states,
                            onPressed: drawings == null
                                ? null
                                : () =>
                                      _openFullRoute(context, route, drawings),
                            child: const Text('展开'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (ready && result.hasError)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      child: MotionPress(
                        builder: (states) => TextButton.icon(
                          statesController: states,
                          onPressed: () => setState(_loadDrawings),
                          icon: const Icon(Icons.refresh),
                          label: const Text('结构图加载失败，重试'),
                        ),
                      ),
                    )
                  else ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      child: Text(
                        '${route.start.name} → ${route.steps.lastOrNull?.product.name ?? route.start.name}',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          _MoleculePanel(route.start, drawings?.first),
                          for (var i = 0; i < route.steps.length; i++) ...[
                            SizedBox(
                              width: 108,
                              child: _ReactionArrow(route.steps[i]),
                            ),
                            _MoleculePanel(
                              route.steps[i].product,
                              drawings?[i + 1],
                            ),
                          ],
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          drawings == null ? '正在绘制结构图' : '左右滑动查看各步骤',
                          style: theme.textTheme.labelSmall,
                        ),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _openFullRoute(
    BuildContext context,
    SynthesisRoute route,
    List<List<MoleculeDrawing?>> drawings,
  ) async {
    if (_opening || !HexaMotion.canOpenRoute(context)) return;
    _opening = true;
    final reduced = HexaMotion.reduced(context);
    final steps = [for (final _ in route.steps) GlobalKey()];
    Widget page(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('合成路线')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${route.start.name} → ${route.steps.lastOrNull?.product.name ?? route.start.name} · ${route.steps.length} 步',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (steps.length > 1)
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final (index, key) in steps.indexed)
                          TextButton(
                            onPressed: () {
                              if (key.currentContext case final target?) {
                                HexaMotion.reveal(target);
                              }
                            },
                            child: Text('第 ${index + 1} 步'),
                          ),
                      ],
                    ),
                  const SizedBox(height: 12),
                  _MoleculePanel(route.start, drawings.first, expanded: true),
                  for (final (index, step) in route.steps.indexed) ...[
                    _ReactionArrow(
                      step,
                      key: steps[index],
                      stepNumber: index + 1,
                      vertical: true,
                    ),
                    _MoleculePanel(
                      step.product,
                      drawings[index + 1],
                      expanded: true,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    try {
      await Navigator.of(context)
          .push<void>(MotionPageRoute<void>(builder: page, reduced: reduced));
    } finally {
      _opening = false;
    }
  }
}

class _MoleculePanel extends StatelessWidget {
  const _MoleculePanel(this.molecule, this.drawings, {this.expanded = false});

  final MoleculeStructure molecule;
  final List<MoleculeDrawing?>? drawings;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final species = molecule.species;
    return Center(
      child: Container(
        width: expanded ? double.infinity : 126,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLowest,
          border: Border.all(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            if (molecule.components.isNotEmpty) ...[
              Text(
                molecule.name,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
            ],
            for (final (index, part) in species.indexed) ...[
              if (index > 0) const Divider(),
              _SpeciesDrawing(
                part,
                drawings?[index],
                expanded: expanded,
                loading: drawings == null,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SpeciesDrawing extends StatelessWidget {
  const _SpeciesDrawing(
    this.molecule,
    this.drawing, {
    required this.expanded,
    required this.loading,
  });

  final MoleculeStructure molecule;
  final MoleculeDrawing? drawing;
  final bool expanded;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final svg = drawing?.svg;
    final hasDrawing = svg != null && svg.isNotEmpty;
    return Column(
      children: [
        if (hasDrawing)
          MoleculeCanvas(
            svg: svg,
            height: expanded ? 146 : 76,
            label: '${molecule.name}结构式',
            zoomable: expanded,
          )
        else if (!loading)
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: expanded ? 32 : 76),
            child: Center(
              child: Text(
                drawing?.issue?.label ??
                    (molecule.smiles == null ? '成分结构待确认' : '无法解析结构'),
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall,
              ),
            ),
          )
        else
          const SizedBox(height: 76),
        Text(
          molecule.name,
          textAlign: TextAlign.center,
          maxLines: expanded ? null : 2,
          overflow: expanded ? null : TextOverflow.ellipsis,
          style: theme.textTheme.labelLarge,
        ),
        for (final note in drawing?.stereoNotes ?? const <String>[])
          Text(
            note,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall,
          ),
        if (drawing?.grignardSchematic == true)
          Text(
            expanded ? '格氏试剂连接示意 · 原 SMILES 的镁价态未通过校验' : '格氏试剂示意',
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall,
          ),
        if (drawing?.groups case final groups? when groups.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: FunctionalGroupLegend(groups),
          ),
        if (molecule.smiles case final smiles?
            when expanded &&
                (!hasDrawing || drawing?.grignardSchematic == true))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: SelectableText(
              smiles,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: hexaSmilesFont,
              ),
            ),
          ),
      ],
    );
  }
}

class _ReactionArrow extends StatelessWidget {
  const _ReactionArrow(
    this.step, {
    super.key,
    this.vertical = false,
    this.stepNumber,
  });

  final SynthesisStep step;
  final bool vertical;
  final int? stepNumber;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (vertical) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Text(
                      '$stepNumber',
                      style: TextStyle(
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                ),
                Icon(Icons.south, color: theme.colorScheme.primary),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      step.reaction,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (step.displayConditions.isNotEmpty)
                    SelectableText(
                      step.displayConditions,
                      style: theme.textTheme.bodyMedium,
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            step.reaction,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelLarge,
          ),
          Icon(Icons.east, color: theme.colorScheme.primary),
          if (step.displayConditions.isNotEmpty)
            Text(
              step.displayConditions,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall,
            ),
        ],
      ),
    );
  }
}
