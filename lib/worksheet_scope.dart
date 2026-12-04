// A bare ordinal is valid only when it identifies one printed question.
// Several targets of that question share its ordinal.
final class WorksheetScope {
  WorksheetScope._(this._included, this._excluded);

  static const _number = r'[0-9０-９一二三四五六七八九十百零〇两]+';
  static const _suffix = r'(?:(?:个\s*)?问题|道题|小题|小问|题|问)';
  static const _separator = r'(?:以及|[、，,和及与到至–—-])';
  static const _lead =
      r'(?:^|[。！？；，.!?;,\n])\s*(?:请\s*)?(?:帮我\s*)?(?:(?:只|仅)\s*(?:需\s*)?)?(?:(?:继续|再)\s*)?';
  static const _verb = r'(?:完成|解答|作答|回答|答|做|讲解|解析|分析|检查|复核|解释|求解|看|处理|重算|重新计算)';
  static const _negation = r'(?:不要|不用|无需|不必|不需要|不|别|跳过|略过)';
  static final _request = RegExp(
    '$_lead(?<negative>$_negation)?\\s*(?:$_verb\\s*(?:一下\\s*)?|(?=第\\s*))?'
    '(?:(?:原题|原图|题图|附件|图片|附图)(?:中|里)?(?:的)?\\s*)?'
    '(?:(?:第\\s*)?(?<section>$_number)\\s*大题\\s*(?:的\\s*)?)?'
    '(?<selection>(?:第\\s*)?$_number'
    '(?:\\s*$_suffix?\\s*$_separator\\s*(?:第\\s*)?$_number)*)'
    '\\s*$_suffix(?<skipped>\\s*(?:先\\s*)?$_negation\\s*(?:$_verb)?(?=\\s*(?:[。！？；，.!?;,\\n]|\$)))?',
  );
  static final _digits = RegExp(_number);
  static final _range = RegExp(r'[到至–—-]');
  static final _printed = RegExp(
    '^(?:第\\s*)?($_number)'
    '(?:(?:\\s*大题|\\s*[、.．/—-])\\s*(?:第\\s*)?($_number))?'
    '\\s*$_suffix?\\s*'
    r'(?:[（(]|[、.．)）]\s*$|$)',
  );

  final Map<int?, Set<int>> _included;
  final Map<int?, Set<int>> _excluded;

  static WorksheetScope? parse(String text) {
    final included = <int?, Set<int>>{};
    final excluded = <int?, Set<int>>{};
    for (final match in _request.allMatches(text.trim())) {
      final section = match.namedGroup('section');
      final numbers = _readOrdinals(match.namedGroup('selection')!);
      if (numbers == null) return WorksheetScope._({null: {}}, {});
      final negative =
          match.namedGroup('negative') != null ||
          match.namedGroup('skipped') != null;
      final destination = negative ? excluded : included;
      (destination[section == null ? null : readOrdinal(section)] ??= {})
          .addAll(numbers);
    }
    if (included.isEmpty && excluded.isEmpty) return null;
    return WorksheetScope._(included, excluded);
  }

  static Set<int>? _readOrdinals(String selection) {
    final numbers = <int>{};
    int? previous;
    var end = 0;
    for (final term in _digits.allMatches(selection)) {
      final number = readOrdinal(term[0]!);
      final between = selection.substring(end, term.start);
      if (previous != null && _range.hasMatch(between)) {
        if (number < previous || number - previous > 32) {
          return null;
        }
        for (var n = previous + 1; n <= number; n++) {
          numbers.add(n);
        }
      } else {
        numbers.add(number);
      }
      previous = number;
      end = term.end;
    }
    return numbers;
  }

  String get prompt => [
    for (final MapEntry(key: section, value: numbers) in _included.entries)
      '只处理用户指定的${section == null ? '' : '第$section 大题的'}小题 ${numbers.join('、')}。',
    for (final MapEntry(key: section, value: numbers) in _excluded.entries)
      '跳过${section == null ? '' : '第$section 大题的'}小题 ${numbers.join('、')}。',
    '保留原题号、大题编号和各目标的原始顺序。若同一小题号出现在多道大题中，列出所有匹配项。无法定位时不要猜测。',
  ].join();

  List<T> select<T>(List<T> questions, String Function(T) label) {
    final byNumber = <int, Map<int?, List<T>>>{};
    for (final question in questions) {
      final match = _printed.firstMatch(label(question).trim());
      if (match == null) continue;
      final first = readOrdinal(match[1]!);
      final second = match[2];
      final number = second == null ? first : readOrdinal(second);
      final bySection = byNumber[number] ??= {};
      (bySection[second == null ? null : first] ??= []).add(question);
    }
    Set<T>? locate(Map<int?, Set<int>> requests, {bool allowMissing = false}) {
      final selected = <T>{};
      for (final MapEntry(key: section, value: numbers) in requests.entries) {
        for (final number in numbers) {
          final matches = byNumber[number];
          if (allowMissing &&
              (matches == null ||
                  (section != null && !matches.containsKey(section)))) {
            continue;
          }
          final matching = section == null
              ? matches?.values.singleOrNull
              : matches?[section];
          if (matching == null) return null;
          selected.addAll(matching);
        }
      }
      return selected;
    }

    final included = locate(_included);
    final excluded = locate(_excluded, allowMissing: true);
    if (included == null || excluded == null) return [];
    return questions
        .where(
          (question) =>
              (_included.isEmpty || included.contains(question)) &&
              !excluded.contains(question),
        )
        .toList();
  }

  static int readOrdinal(String value) {
    final normalized = String.fromCharCodes(
      value.codeUnits.map(
        (unit) => unit >= 0xff10 && unit <= 0xff19 ? unit - 0xfee0 : unit,
      ),
    );
    if (int.tryParse(normalized) case final count?) return count;
    const digits = {
      '零': 0,
      '〇': 0,
      '一': 1,
      '二': 2,
      '两': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
    };
    const units = {'十': 10, '百': 100};
    var total = 0;
    var digit = 0;
    for (final char in normalized.split('')) {
      if (units[char] case final scale?) {
        total += (digit == 0 ? 1 : digit) * scale;
        digit = 0;
      } else {
        digit = digits[char] ?? 0;
      }
    }
    return total + digit;
  }
}

/// A request to regenerate a route whose endpoints the user already confirmed.
final class WorksheetRetryRequest {
  const WorksheetRetryRequest._(this.section, this.question, this.target);

  static const _number = WorksheetScope._number;
  static final _command = RegExp(
    r'(?:^|[。！？；.!?;\n])\s*(?:请\s*)?(?:帮我\s*)?(?:再\s*)?(?:重算|重新计算)\s*(?:本题|这道题|这题|第\s*)?\s*'
    '(?:(?<first>$_number)\\s*(?:[、.．/—-]\\s*(?<second>$_number))?\\s*(?:小题|题)?)?'
    '(?:\\s*[（(]?\\s*目标\\s*(?<target>$_number)\\s*[）)]?)?'
    r'\s*[。！？.!?]?\s*$',
  );
  static final _targetInLabel = RegExp('目标\\s*($_number)');

  final int? section;
  final int? question;
  final int? target;
  bool get hasSelector => question != null || target != null;

  static WorksheetRetryRequest? parse(String text) {
    final match = _command.firstMatch(text);
    if (match == null) return null;
    int? number(String name) {
      final raw = match.namedGroup(name);
      return raw == null ? null : WorksheetScope.readOrdinal(raw);
    }

    final second = number('second');
    return WorksheetRetryRequest._(
      second == null ? null : number('first'),
      second ?? number('first'),
      number('target'),
    );
  }

  bool matches(String label) {
    if (target != null) {
      final rawTarget = _targetInLabel.firstMatch(label)?[1];
      if (rawTarget == null ||
          WorksheetScope.readOrdinal(rawTarget) != target) {
        return false;
      }
    }
    if (question == null) return true;
    final printed = WorksheetScope._printed.firstMatch(label.trim());
    if (printed == null) return false;
    final first = WorksheetScope.readOrdinal(printed[1]!);
    final second = printed[2];
    return question ==
            (second == null ? first : WorksheetScope.readOrdinal(second)) &&
        (section == null || (second != null && first == section));
  }
}
