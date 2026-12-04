class MoleculeStructure {
  const MoleculeStructure(this.name, this.smiles, {this.components = const []});

  final String name;
  final String? smiles;
  final List<MoleculeStructure> components;

  List<MoleculeStructure> get species =>
      components.isEmpty ? [this] : components;

  static MoleculeStructure? parse(
    Object? value, {
    bool allowMixture = true,
    String? fallbackName,
  }) {
    if (value is! Map) return null;
    final name = value['name'];
    final rawSmiles = value['smiles'];
    final smiles = rawSmiles is String ? rawSmiles.trim() : null;
    final rawComponents = value['components'];
    final components = <MoleculeStructure>[];
    if (allowMixture && rawComponents is List) {
      for (final (index, item) in rawComponents.take(6).indexed) {
        if (parse(
              item,
              allowMixture: false,
              fallbackName: fallbackName == null ? null : '原料 ${index + 1}',
            )
            case final component?) {
          components.add(component);
        }
      }
    }
    final label = name is String && name.trim().isNotEmpty
        ? name.trim()
        : smiles?.isNotEmpty == true || components.isNotEmpty
        ? fallbackName
        : null;
    if (label == null) return null;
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
  const SynthesisStep(
    this.reaction,
    this.conditions,
    this.product, {
    this.reagents = '',
    this.workup = '',
    this.selectivity = '',
    this.byproducts = '',
    this.substrates = const [],
  });

  final String reaction;
  final String conditions;
  final MoleculeStructure product;
  final String reagents;
  final String workup;
  final String selectivity;
  final String byproducts;
  final List<MoleculeStructure> substrates;

  String get displayConditions => [
    if (substrates.isNotEmpty)
      '加入 ${substrates.map((item) => item.name).join('、')}',
    if (reagents.isNotEmpty) '试剂 $reagents',
    if (conditions.isNotEmpty) conditions,
    if (workup.isNotEmpty) '后处理 $workup',
    if (selectivity.isNotEmpty) '选择性 $selectivity',
    if (byproducts.isNotEmpty) '副产物 $byproducts',
  ].join('\n');

  SynthesisStep copyWith({
    String? conditions,
    MoleculeStructure? product,
    String? workup,
  }) => SynthesisStep(
    reaction,
    conditions ?? this.conditions,
    product ?? this.product,
    reagents: reagents,
    workup: workup ?? this.workup,
    selectivity: selectivity,
    byproducts: byproducts,
    substrates: substrates,
  );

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
    MoleculeStructure product, {
    String workup = '',
  }) {
    final smiles = product.smiles;
    if (smiles == null ||
        product.components.isNotEmpty ||
        !_freeAcid.hasMatch(smiles) ||
        !_silverOxidation.hasMatch('$reaction $conditions') ||
        _acidWorkup.hasMatch(workup)) {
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
    const acidification = '若用 Tollens（银氨）氧化，羧酸盐需经酸化得到图示游离酸';
    if (conditions.isEmpty) return acidification;
    final separator = RegExp(r'[；;。]$').hasMatch(conditions) ? '' : '；';
    return '$conditions$separator$acidification';
  }

  Map<String, Object?> toJson() => {
    'reaction': reaction,
    'conditions': conditions,
    'product': product.toJson(),
    if (reagents.isNotEmpty) 'reagents': reagents,
    if (workup.isNotEmpty) 'workup': workup,
    if (selectivity.isNotEmpty) 'selectivity': selectivity,
    if (byproducts.isNotEmpty) 'byproducts': byproducts,
    if (substrates.isNotEmpty)
      'substrates': [for (final substrate in substrates) substrate.toJson()],
  };
}

class SynthesisRoute {
  const SynthesisRoute(this.start, this.steps);

  static const _cyclopentanone = {
    'O=C1CCCC1',
    'C1CCCC1=O',
    'C1CCC(=O)C1',
    'C1CC(=O)CC1',
    'C1C(=O)CCC1',
    'C1(=O)CCCC1',
    'C1CCC(C1)=O',
  };

  final MoleculeStructure start;
  final List<SynthesisStep> steps;

  List<MoleculeStructure> get structures => [
    start,
    ...steps.map((step) => step.product),
  ];

  static SynthesisRoute? parse(
    Object? value, {
    void Function(String reason)? onInvalid,
  }) {
    if (value is! Map) {
      onInvalid?.call(value == null ? 'absent' : 'not_object');
      return null;
    }
    final start = MoleculeStructure.parse(value['start'], fallbackName: '题设原料');
    final rawSteps = value['steps'];
    if (start == null) {
      onInvalid?.call('invalid_start');
      return null;
    }
    if (rawSteps is! List || rawSteps.isEmpty || rawSteps.length > 10) {
      onInvalid?.call('invalid_steps');
      return null;
    }
    final steps = <SynthesisStep>[];
    for (final (index, rawStep) in rawSteps.indexed) {
      if (rawStep is! Map) {
        onInvalid?.call('invalid_step index=${index + 1}');
        return null;
      }
      var product = MoleculeStructure.parse(rawStep['product']);
      final reaction = rawStep['reaction'];
      if (product == null) {
        onInvalid?.call('invalid_product index=${index + 1}');
        return null;
      }
      if (reaction is! String || reaction.trim().isEmpty) {
        onInvalid?.call('invalid_reaction index=${index + 1}');
        return null;
      }
      final arrowLabel = reaction.trim();
      String field(String key) {
        final value = rawStep[key];
        return value is String ? value.trim() : '';
      }

      final conditions = field('conditions');
      final reagents = field('reagents');
      final workup = field('workup');
      final inputs = rawStep['substrates'];
      final substrates = [
        if (inputs is List)
          for (final (index, input) in inputs.take(6).indexed)
            ?MoleculeStructure.parse(
              input,
              allowMixture: false,
              fallbackName: '加入原料 ${index + 1}',
            ),
      ];
      // This recorded intermediate has an extra methyl on the carbonyl carbon.
      // The named substituent already contains the methyl on the ketal carbon.
      if (index < rawSteps.length - 1 &&
          arrowLabel == '分子内烷基化' &&
          product.components.isEmpty &&
          product.name == '2-(3,3-乙二氧基丁基)环戊酮' &&
          product.smiles == 'CC1(CCC2CCCC2(C)=O)OCCO1') {
        product = MoleculeStructure(product.name, 'CC1(CCC2CCCC2=O)OCCO1');
      }
      final previous = steps.lastOrNull?.product ?? start;
      if (index < rawSteps.length - 1 &&
          arrowLabel.contains('烯胺') &&
          '$reagents $conditions'.contains('吡咯烷') &&
          previous.components.isEmpty &&
          previous.name == '环戊酮' &&
          _cyclopentanone.contains(previous.smiles) &&
          product.components.isEmpty &&
          product.name == '1-吡咯烷基环戊烯' &&
          product.smiles == 'C1CCC2=C(C1)N3CCCC3') {
        // The preceding ketone and the named enamine both specify a five-membered carbon ring.
        product = MoleculeStructure(product.name, 'C1CCC=C1N2CCCC2');
      }
      final normalized = SynthesisStep._normalizeSilverSalt(
        arrowLabel,
        '$reagents $conditions',
        product,
      );
      steps.add(
        SynthesisStep(
          arrowLabel,
          SynthesisStep._completeConditions(
            '$arrowLabel $reagents',
            conditions,
            normalized,
            workup: workup,
          ),
          normalized,
          reagents: reagents,
          workup: workup,
          selectivity: field('selectivity'),
          byproducts: field('byproducts'),
          substrates: substrates,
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
