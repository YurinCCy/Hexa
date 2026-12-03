class MoleculeStructure {
  const MoleculeStructure(this.name, this.smiles, {this.components = const []});

  final String name;
  final String? smiles;
  final List<MoleculeStructure> components;

  List<MoleculeStructure> get species =>
      components.isEmpty ? [this] : components;

  static MoleculeStructure? parse(Object? value, {bool allowMixture = true}) {
    if (value is! Map) return null;
    final name = value['name'];
    if (name is! String || name.trim().isEmpty) return null;
    final rawSmiles = value['smiles'];
    final smiles = rawSmiles is String ? rawSmiles.trim() : null;
    final rawComponents = value['components'];
    final components = <MoleculeStructure>[];
    if (allowMixture && rawComponents is List) {
      for (final item in rawComponents.take(6)) {
        if (parse(item, allowMixture: false) case final component?) {
          components.add(component);
        }
      }
    }
    final label = name.trim();
    final reference = switch (label) {
      '邻硝基甲苯' => _nitrotoluenePair[0].smiles,
      '对硝基甲苯' => _nitrotoluenePair[1].smiles,
      _ => null,
    };
    return MoleculeStructure(
      label,
      smiles == null || smiles.isEmpty ? reference : smiles,
      components: components.isNotEmpty
          ? List.unmodifiable(components)
          : allowMixture && (smiles == null || smiles.isEmpty)
          ? _namedMixture(label)
          : const [],
    );
  }

  // PubChem 6944 and 7473.
  static const _nitrotoluenePair = [
    MoleculeStructure('邻硝基甲苯', 'CC1=CC=CC=C1[N+](=O)[O-]'),
    MoleculeStructure('对硝基甲苯', 'CC1=CC=C(C=C1)[N+](=O)[O-]'),
  ];

  static List<MoleculeStructure> _namedMixture(String name) {
    final normalized = name.replaceAll(RegExp(r'[\s/／、和及与，,－（）()\-]'), '');
    if (normalized == '邻对硝基甲苯混合物' ||
        normalized == '对邻硝基甲苯混合物' ||
        normalized == '邻硝基甲苯对硝基甲苯混合物' ||
        normalized == '对硝基甲苯邻硝基甲苯混合物') {
      return _nitrotoluenePair;
    }
    return const [];
  }

  Map<String, Object?> toJson() => {
    'name': name,
    'smiles': smiles,
    if (components.isNotEmpty)
      'components': [for (final component in components) component.toJson()],
  };
}

class SynthesisStep {
  const SynthesisStep(this.reaction, this.conditions, this.product);

  final String reaction;
  final String conditions;
  final MoleculeStructure product;

  static final _silverOxidation = RegExp(
    r'\bTollens\b|托伦(?:斯|氏)?|银氨|银镜',
    caseSensitive: false,
  );
  static final _acidWorkup = RegExp(
    r'酸化|加酸|酸处理|酸性(?:后处理|水洗|淬灭)|H\s*[3₃]O\s*[+⁺]',
    caseSensitive: false,
  );
  static final _freeAcid = RegExp(
    r'C\(=O\)O(?=$|[.)])|C\(O\)=O(?=$|[.)])|(?:^|\.)OC\(=O\)(?=[Cc])|(?:^|\.)O=C\(O\)(?=[Cc])',
  );
  static final _ammoniumSaltName = RegExp(
    r'酸铵(?:盐)?$|^ammonium\s+[a-z-]+ate\b',
    caseSensitive: false,
  );
  static final _carboxylate = RegExp(
    r'C\(=O\)\[O-\]|C\(\[O-\]\)=O|O=C\(\[O-\]\)|^\[O-\]C\(=O\)',
  );
  static final _chargedAtom = RegExp(r'\[[^\]]*[+-][^\]]*\]');

  static MoleculeStructure _normalizeSilverSalt(
    String reaction,
    String conditions,
    MoleculeStructure product,
  ) {
    final smiles = product.smiles;
    if (smiles == null ||
        product.components.isNotEmpty ||
        !_ammoniumSaltName.hasMatch(product.name) ||
        !_silverOxidation.hasMatch('$reaction $conditions')) {
      return product;
    }
    final fragments = smiles.split('.');
    final ammonia = fragments.indexOf('N');
    final anion = switch (fragments.length) {
      1 => fragments.single,
      2 when ammonia >= 0 => fragments[1 - ammonia],
      _ => null,
    };
    if (anion == null) return product;
    if (!_carboxylate.hasMatch(anion) ||
        _chargedAtom.allMatches(anion).length != 1) {
      return product;
    }
    if (ammonia < 0) {
      fragments.add('[NH4+]');
    } else {
      fragments[ammonia] = '[NH4+]';
    }
    return MoleculeStructure(product.name, fragments.join('.'));
  }

  static String _completeConditions(
    String reaction,
    String conditions,
    MoleculeStructure product,
  ) {
    final smiles = product.smiles;
    if (smiles == null ||
        product.components.isNotEmpty ||
        !_freeAcid.hasMatch(smiles) ||
        !_silverOxidation.hasMatch('$reaction $conditions')) {
      return conditions;
    }
    // An acidic alternative is not a workup for the silver oxidation branch.
    final alternatives = conditions.split(
      RegExp(r'或者|或用|\bor\b|(?<![如若])或', caseSensitive: false),
    );
    final silverBranches = alternatives.where(_silverOxidation.hasMatch);
    if (silverBranches.any(_acidWorkup.hasMatch) ||
        (silverBranches.isEmpty && _acidWorkup.hasMatch(conditions)) ||
        RegExp(r'(?:统一|均|共同|无论选用)[^。；;]{0,18}酸化').hasMatch(conditions)) {
      return conditions;
    }
    const workup = '若用 Tollens（银氨）氧化，羧酸盐需经酸化得到图示游离酸';
    if (conditions.isEmpty) return workup;
    final separator = RegExp(r'[；;。]$').hasMatch(conditions) ? '' : '；';
    return '$conditions$separator$workup';
  }

  Map<String, Object?> toJson() => {
    'reaction': reaction,
    'conditions': conditions,
    'product': product.toJson(),
  };
}

class SynthesisRoute {
  const SynthesisRoute(this.start, this.steps);

  final MoleculeStructure start;
  final List<SynthesisStep> steps;

  List<MoleculeStructure> get structures => [
    start,
    ...steps.map((step) => step.product),
  ];

  static SynthesisRoute? parse(Object? value) {
    if (value is! Map) return null;
    final start = MoleculeStructure.parse(value['start']);
    final rawSteps = value['steps'];
    if (start == null ||
        rawSteps is! List ||
        rawSteps.isEmpty ||
        rawSteps.length > 10) {
      return null;
    }
    final steps = <SynthesisStep>[];
    for (final (index, rawStep) in rawSteps.indexed) {
      if (rawStep is! Map) return null;
      var product = MoleculeStructure.parse(rawStep['product']);
      final reaction = rawStep['reaction'];
      final conditions = rawStep['conditions'];
      if (product == null || reaction is! String || reaction.trim().isEmpty) {
        return null;
      }
      final arrowLabel = reaction.trim();
      final reagents = conditions is String ? conditions.trim() : '';
      // This recorded intermediate has an extra methyl on the carbonyl carbon.
      // The named substituent already contains the methyl on the ketal carbon.
      if (index < rawSteps.length - 1 &&
          arrowLabel == '分子内烷基化' &&
          product.components.isEmpty &&
          product.name == '2-(3,3-乙二氧基丁基)环戊酮' &&
          product.smiles == 'CC1(CCC2CCCC2(C)=O)OCCO1') {
        product = MoleculeStructure(product.name, 'CC1(CCC2CCCC2=O)OCCO1');
      }
      final normalized = SynthesisStep._normalizeSilverSalt(
        arrowLabel,
        reagents,
        product,
      );
      steps.add(
        SynthesisStep(
          arrowLabel,
          SynthesisStep._completeConditions(arrowLabel, reagents, normalized),
          normalized,
        ),
      );
    }
    return SynthesisRoute(start, List.unmodifiable(steps));
  }

  Map<String, Object?> toJson() => {
    'start': start.toJson(),
    'steps': steps.map((step) => step.toJson()).toList(),
  };
}
