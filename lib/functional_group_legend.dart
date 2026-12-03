import 'package:material_ui/material_ui.dart';

import 'molecule_renderer.dart';

class FunctionalGroupLegend extends StatelessWidget {
  const FunctionalGroupLegend(this.groups, {super.key});

  final List<FunctionalGroup> groups;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        for (final group in groups)
          Chip(
            visualDensity: VisualDensity.compact,
            avatar: CircleAvatar(backgroundColor: Color(group.color)),
            label: Text(group.name),
            backgroundColor: Color(group.color).withValues(alpha: 0.08),
            side: BorderSide(color: Color(group.color).withValues(alpha: 0.35)),
          ),
      ],
    );
  }
}
