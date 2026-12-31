part of 'deepseek.dart';

const _moleculeFieldNotice = '（部分分子结构待核对，暂不绘制。）';

// Only operate on newly decoded answers. History, user confirmations and the
// independent worksheet evidence have separate input contracts.
Future<void> _normalizeReplyMolecules(
  Iterable<Map> answers,
  IdentifyMolecules? identify,
) async {
  const aliases = ['isomeric_smiles', '异构 smiles'];
  const maxCandidates = 256;
  final candidates = <String>{};
  final pending =
      <({Map entry, List<String> values, void Function() reject})>[];
  final held = <Map>{};

  void collect(
    Object? entry,
    void Function() reject, {
    bool components = true,
  }) {
    if (entry is! Map) return;
    if (components && entry['components'] is List) {
      for (final child in (entry['components'] as List).take(6)) {
        collect(child, reject, components: false);
      }
    }
    // Leave the established standard-only path (including route schematics)
    // to its original validators. A present null is never a missing key.
    if (!aliases.any(entry.containsKey)) return;
    final values = <String>[];
    for (final key in const ['smiles', ...aliases]) {
      if (!entry.containsKey(key)) continue;
      final value = WorksheetCorrection.readSmiles(entry[key]);
      if (value == null ||
          (candidates.length >= maxCandidates && !candidates.contains(value))) {
        reject();
        return;
      }
      candidates.add(value);
      values.add(value);
    }
    pending.add((entry: entry, values: values, reject: reject));
  }

  for (final answer in answers) {
    final molecules = answer['molecules'];
    if (molecules is List) {
      for (final (index, molecule) in molecules.take(6).indexed) {
        collect(molecule, () {
          // Do not drop a slot or let a partial mixture stand in for the whole.
          molecules[index] = null;
          held.add(answer);
        });
      }
    }
    void holdRoute() {
      answer['route'] = null;
      answer.remove('molecules');
      answer['synthesis'] = true;
      answer['route_note'] ??= '路线结构字段待核对。';
      held.add(answer);
    }

    final route = answer['route'];
    if (route is Map) {
      collect(route['start'], holdRoute);
      final steps = route['steps'];
      if (steps is List && steps.length <= 10) {
        for (final step in steps.whereType<Map>()) {
          collect(step['product'], holdRoute);
          final inputs = step['substrates'];
          if (inputs is List) {
            for (final input in inputs.take(6)) {
              collect(input, holdRoute, components: false);
            }
          }
        }
      }
    }
    final materials = answer['source_starting_materials'];
    if (materials is List) {
      for (final material
          in materials
              .take(WorksheetCorrection.maxMaterials + 1)
              .whereType<Map>()) {
        collect(material, () {
          material['smiles'] = null;
          if (route is Map) holdRoute();
          held.add(answer);
        }, components: false);
      }
    }
  }

  if (pending.isNotEmpty) {
    final ids = <String, String?>{};
    try {
      final result = await identify?.call(candidates.toList());
      if (result != null && result.length == candidates.length) {
        ids.addAll(Map.fromIterables(candidates, result));
      }
    } on ChatCancelled {
      rethrow;
    } catch (_) {
      // The local bridge is unavailable. Keep the answer text without guessing.
    }
    for (final item in pending) {
      final values = item.values;
      final first = ids[values.first];
      if (first == null ||
          first.isEmpty ||
          values.any((value) => ids[value] != first)) {
        item.reject();
        continue;
      }
      item.entry['smiles'] = values.first;
    }
  }
  for (final answer in held) {
    final text = _nonemptyString(answer['markdown']);
    answer['markdown'] = [?text, _moleculeFieldNotice].join('\n\n');
  }
}
