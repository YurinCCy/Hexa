import 'molecule_renderer.dart' show StructureFacts;

/// Compares positive evidence only. Repeated labels matter and their order
/// cannot establish which atom or bond carries a configuration.
class VisibleStereo {
  const VisibleStereo(this.labels, this.unclear);

  factory VisibleStereo.read(Map? observation) {
    final raw = observation?['stereo_labels'];
    const descriptors = {'R', 'S', 'E', 'Z'};
    return VisibleStereo(
      raw is List &&
              raw.length <= 32 &&
              raw.every((label) => descriptors.contains(label))
          ? raw.cast<String>()
          : const [],
      observation?['stereo_unclear'] == true,
    );
  }

  final List<String> labels;
  final bool unclear;

  String? conflict(StructureFacts facts) {
    final remaining = [...facts.stereo];
    if (labels.any((label) => !remaining.remove(label))) {
      return '图上读到的立体标记（${labels.join('、')}）与候选结构不符';
    }
    if (unclear) return '图中的楔键或双键构型有看不清的位置';
    return null;
  }

  bool coversMultipleCenters(StructureFacts facts) =>
      facts.stereoCenters < 2 ||
      labels.where((label) => label == 'R' || label == 'S').length ==
          facts.stereoCenters;
}
