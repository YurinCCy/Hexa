import 'compound_names.dart';
import 'synthesis_route.dart';

typedef WorksheetMaterial = ({String? smiles, String? description});

class WorksheetCandidates {
  const WorksheetCandidates({
    this.materials = const [],
    this.target,
    this.materialConstraint,
  });

  final List<MoleculeStructure> materials;
  final MoleculeStructure? target;
  final String? materialConstraint;

  Map<String, Object?> toJson() => {
    'materials': [for (final material in materials) material.toJson()],
    'target': target?.toJson(),
    'material_constraint': ?materialConstraint,
  };

  static String materialKey(MoleculeStructure material) =>
      '${material.name}\n${material.smiles ?? ''}';

  WorksheetCandidates withoutMaterials(List<String> excluded) =>
      excluded.isEmpty
      ? this
      : WorksheetCandidates(
          materials: materials
              .where((item) => !excluded.contains(materialKey(item)))
              .toList(),
          target: target,
          materialConstraint: materialConstraint,
        );

  static final _carbonLimit = RegExp(
    r'(?:不超过|不多于|至多|最多|少于|低于|小于(?:等于)?|≤|<=)\s*(?:[零一二两三四五六七八九十\d０-９]+)\s*(?:个\s*)?碳'
    r'|(?:[零一二两三四五六七八九十\d０-９]+)\s*(?:个\s*)?碳\s*(?:以内|以下|及以下)'
    r'|[cC]\s*[≤<]\s*[=]?\s*[0-9]+',
  );
  static bool hasCarbonLimit(String? text) =>
      text != null && _carbonLimit.hasMatch(text);

  static String _compactName(String value) =>
      value.replaceAll(RegExp(r'[\s()（）,，\-－–]'), '');

  static bool nameInClause(String name, String clause) {
    final normalized = _compactName(name);
    return normalized.isNotEmpty && _compactName(clause).contains(normalized);
  }

  static List<String> _explicitNameParts(String clause) {
    final source = clause
        .replaceFirst(RegExp(r'^\s*(?:请\s*)?(?:以|用|原料为|原料[：:])\s*'), '')
        .split(RegExp(r'合成|制备|生成|为(?:主要|起始)?原料'))[0];
    return [
      for (final piece in source.split(RegExp(r'[与和及、，,＋+]')))
        if (piece.trim().isNotEmpty &&
            !hasCarbonLimit(piece) &&
            !RegExp(r'任选|任意|可选|例如|等原料').hasMatch(piece))
          piece.trim(),
    ];
  }

  static List<MoleculeStructure> _knownNames(List<String> parts) => [
    for (final part in parts)
      if (knownCompounds[normalizeCompoundName(part)] case final smiles?)
        MoleculeStructure(part, smiles),
  ];

  static List<MoleculeStructure> readKnownMaterialClause(String clause) {
    final parts = _explicitNameParts(clause);
    final known = _knownNames(parts);
    return known.length == parts.length ? known : const [];
  }

  // The clause quotes the reactant portion of the question. A formula or name
  // invented to satisfy its carbon limit must not become a confirmation slot.
  static List<MoleculeStructure> readSpecifiedMaterials(
    Object? value, {
    String? clause,
  }) {
    final entries = value is List ? value : const [];
    final materials = <MoleculeStructure>[];
    var drawings = clause == null ? 0 : '【结构图】'.allMatches(clause).length;
    for (final (index, item)
        in entries.take(WorksheetCorrection.maxMaterials + 1).indexed) {
      final raw = item is Map ? item : const {};
      final kind = raw['source_kind'];
      final name = WorksheetCorrection.readDescription(raw['name']);
      if (kind == 'choice' || hasCarbonLimit(name)) continue;
      if (clause != null) {
        if (kind == 'drawn' && drawings > 0) {
          drawings--;
        } else if (name == null || !nameInClause(name, clause)) {
          continue;
        }
      }
      materials.add(
        readCandidate(item, '原料 ${index + 1}') ??
            MoleculeStructure('原料 ${index + 1}', null),
      );
    }
    if (clause == null) return materials;
    final parts = _explicitNameParts(clause);
    final named = _knownNames(parts);
    // A complete, unambiguous name list is a text transcription. Reuse the
    // local structure lookup instead of a second model-generated structure.
    if (named.isNotEmpty && named.length == parts.length) return named;
    final namedByKey = {
      for (final item in named) normalizeCompoundName(item.name): item,
    };
    return [
      for (final item in materials)
        namedByKey[normalizeCompoundName(item.name)] ?? item,
      for (final item in named)
        if (!materials.any(
          (entry) =>
              normalizeCompoundName(entry.name) ==
              normalizeCompoundName(item.name),
        ))
          item,
    ].take(WorksheetCorrection.maxMaterials + 1).toList();
  }

  static MoleculeStructure? readCandidate(Object? value, String fallback) {
    if (value is! Map) return null;
    final name = WorksheetCorrection.readDescription(value['name']);
    final smiles = WorksheetCorrection.readSmiles(value['smiles']);
    return MoleculeStructure(name ?? fallback, smiles);
  }

  static List<MoleculeStructure> readMaterials(Object? value) => value is List
      ? [
          for (final (index, item)
              in value.take(WorksheetCorrection.maxMaterials + 1).indexed)
            readCandidate(item, '原料 ${index + 1}') ??
                MoleculeStructure('原料 ${index + 1}', null),
        ]
      : const [];

  static WorksheetCandidates? parse(Object? value) {
    if (value is! Map) return null;
    final materials = readMaterials(value['materials']);
    final target = readCandidate(value['target'], '目标产物');
    final constraint = WorksheetCorrection.readDescription(
      value['material_constraint'],
    );
    return materials.isEmpty && target == null && constraint == null
        ? null
        : WorksheetCandidates(
            materials: materials,
            target: target,
            materialConstraint: constraint,
          );
  }
}

class WorksheetCorrection {
  const WorksheetCorrection(
    this.label, {
    String? start,
    this.target,
    String? startDescription,
    this.targetDescription,
    this.materials,
    this.excludedMaterialCandidates = const [],
  }) : _legacyStart = start,
       _legacyStartDescription = startDescription;

  static const maxMaterials = 6;
  final String label;
  final String? _legacyStart;
  final String? _legacyStartDescription;
  final List<WorksheetMaterial>? materials;
  final String? target;
  final String? targetDescription;
  final List<String> excludedMaterialCandidates;

  List<WorksheetMaterial> get startingMaterials =>
      materials ??
      [(smiles: _legacyStart, description: _legacyStartDescription)];
  String? get start => startingMaterials.firstOrNull?.smiles;
  String? get startDescription => startingMaterials.firstOrNull?.description;
  bool get materialsConfirmed =>
      startingMaterials.isNotEmpty &&
      startingMaterials.every((item) => item.smiles != null);
  bool get hasIncompleteMaterials =>
      startingMaterials.length > 1 && !materialsConfirmed;
  bool get hasConfirmedStructure =>
      startingMaterials.any((item) => item.smiles != null) || target != null;
  bool get hasUnresolvedDescription =>
      startingMaterials.any(
        (item) => item.smiles == null && item.description != null,
      ) ||
      (target == null && targetDescription != null);
  bool get hasDraftContent =>
      hasConfirmedStructure ||
      hasUnresolvedDescription ||
      excludedMaterialCandidates.isNotEmpty;

  Map<String, Object> toJson() => {
    'label': label,
    if (startingMaterials.length == 1) ...{
      'start_smiles': ?start,
      'start_description': ?startDescription,
    } else
      'starting_materials': [
        for (final item in startingMaterials)
          {'smiles': ?item.smiles, 'description': ?item.description},
      ],
    'target_smiles': ?target,
    'target_description': ?targetDescription,
    if (excludedMaterialCandidates.isNotEmpty)
      'excluded_material_candidates': excludedMaterialCandidates,
  };

  String get userMessage => [
    '重算本题 · $label',
    for (final (index, item) in startingMaterials.indexed)
      if (item.smiles case final smiles?)
        startingMaterials.length == 1
            ? '已确认起始物 SMILES：$smiles'
            : '已确认原料 ${index + 1} SMILES：$smiles',
    if (target != null) '已确认目标产物 SMILES：$target',
  ].join('\n');

  static String? readSmiles(Object? value) {
    if (value is! String) return null;
    final smiles = value.trim().replaceAll(RegExp(r'\s*\.\s*'), '.');
    return smiles.isEmpty ||
            smiles.length > 400 ||
            smiles.contains(RegExp(r'[\s*>]'))
        ? null
        : smiles;
  }

  static WorksheetCorrection? parse(
    Object? value, {
    bool allowNotesOnly = false,
  }) {
    if (value is! Map || value['label'] is! String) return null;
    final label = (value['label'] as String).trim();
    if (label.isEmpty) return null;
    final listed = value['starting_materials'];
    if (listed is List && (listed.isEmpty || listed.length > maxMaterials)) {
      return null;
    }
    final excluded = value['excluded_material_candidates'];
    final correction = WorksheetCorrection(
      label,
      start: readSmiles(value['start_smiles']),
      target: readSmiles(value['target_smiles']),
      startDescription: readDescription(value['start_description']),
      targetDescription: readDescription(value['target_description']),
      excludedMaterialCandidates: excluded is List
          ? excluded
                .whereType<String>()
                .where((value) => value.length <= 650)
                .take(maxMaterials + 1)
                .toList()
          : const [],
      materials: listed is List
          ? [
              for (final item in listed)
                (
                  smiles: readSmiles(item is Map ? item['smiles'] : null),
                  description: readDescription(
                    item is Map ? item['description'] : null,
                  ),
                ),
            ]
          : null,
    );
    return (allowNotesOnly
            ? correction.hasDraftContent
            : correction.hasConfirmedStructure)
        ? correction
        : null;
  }

  static String? readDescription(Object? value) {
    if (value is! String) return null;
    final text = value.trim();
    return text.isEmpty || text.length > 240 ? null : text;
  }
}
