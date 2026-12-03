import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import 'functional_group_legend.dart';
import 'hexa_motion.dart';
import 'hexa_typography.dart';
import 'molecule_canvas.dart';
import 'molecule_renderer.dart';
import 'synthesis_route.dart';

class MoleculeStructureView extends StatefulWidget {
  const MoleculeStructureView({
    super.key,
    required this.molecules,
    required this.drawMolecules,
    this.annotate = false,
  });

  final List<MoleculeStructure> molecules;
  final DrawMolecules drawMolecules;
  final bool annotate;

  @override
  State<MoleculeStructureView> createState() => _MoleculeStructureViewState();
}

class _MoleculeStructureViewState extends State<MoleculeStructureView> {
  late List<String?> _smiles;
  late Future<List<MoleculeDrawing?>> _drawings;

  List<String?> get _input => [
    for (final compound in widget.molecules) compound.smiles,
  ];

  @override
  void initState() {
    super.initState();
    _smiles = _input;
    _load();
  }

  @override
  void didUpdateWidget(MoleculeStructureView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final smiles = _input;
    if (!listEquals(_smiles, smiles) || oldWidget.annotate != widget.annotate) {
      _smiles = smiles;
      _load();
    }
  }

  void _load() {
    _drawings = widget.drawMolecules(_smiles, annotate: widget.annotate);
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: MotionSize(
        child: FutureBuilder<List<MoleculeDrawing?>>(
          future: _drawings,
          builder: (context, result) {
            final ready = result.connectionState == ConnectionState.done;
            if (ready && result.hasError) {
              return MotionPress(
                builder: (states) => TextButton.icon(
                  statesController: states,
                  onPressed: () => setState(_load),
                  icon: const Icon(Icons.refresh),
                  label: const Text('结构图加载失败，重试'),
                ),
              );
            }
            final drawings = ready ? result.data : null;
            if (drawings == null) {
              return const MotionProgress('正在绘制结构式');
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < widget.molecules.length; i++)
                  _StructureCard(widget.molecules[i], drawings[i]),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _StructureCard extends StatelessWidget {
  const _StructureCard(this.molecule, this.drawing);

  final MoleculeStructure molecule;
  final MoleculeDrawing? drawing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = drawing;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(molecule.name, style: theme.textTheme.titleMedium),
          if (data == null) ...[
            const SizedBox(height: 12),
            const Text('这个 SMILES 无法绘制结构式。'),
            if (molecule.smiles case final smiles?)
              SelectableText(
                smiles,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: hexaSmilesFont,
                ),
              ),
          ] else ...[
            const SizedBox(height: 8),
            MoleculeCanvas(
              svg: data.svg,
              height: 156,
              label: molecule.name == '分子结构' ? '分子结构式' : '${molecule.name}结构式',
            ),
            for (final note in data.stereoNotes)
              Text(note, style: theme.textTheme.labelSmall),
            if (data.groups.isNotEmpty) FunctionalGroupLegend(data.groups),
          ],
        ],
      ),
    );
  }
}
