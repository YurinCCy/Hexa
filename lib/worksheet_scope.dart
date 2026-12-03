// A bare ordinal is valid only when it identifies one printed question.
// Several targets of that question share its ordinal.
final class WorksheetScope {
  WorksheetScope._(this._numbers, [this._section]);

  static const _number = r'[0-9０-９一二三四五六七八九十百零〇两]+';
  static const _suffix = r'(?:道题|小题|小问|题|问)';
  static const _separator = r'(?:以及|[、，,和及与到至–—-])';
  static const _lead =
      r'(?:^|[。！？；，\n])\s*(?:请\s*)?(?:帮我\s*)?(?:只\s*|仅\s*)?'
      r'(?:(?:完成|解答|作答|做|回答|讲解|解析|分析|检查|复核|解释|求解|看)\s*(?:一下\s*)?'
      r'|(?=第\s*))';
  static final _sectionRequest = RegExp(
    '$_lead(?:第\\s*)?($_number)\\s*大题'
    '\\s*(?:的\\s*)?(?:第\\s*)?($_number)\\s*$_suffix',
  );
  static final _request = RegExp(
    '$_lead((?:第\\s*)?$_number'
    '(?:\\s*$_suffix?\\s*$_separator\\s*(?:第\\s*)?$_number)*)'
    '\\s*$_suffix',
  );
  static final _digits = RegExp(_number);
  static final _range = RegExp(r'[到至–—-]');
  static final _printed = RegExp(
    '^(?:第\\s*)?($_number)'
    '(?:(?:\\s*大题|\\s*[、.．/—-])\\s*(?:第\\s*)?($_number))?'
    '\\s*$_suffix?\\s*'
    r'(?:[（(]|[、.．)）]\s*$|$)',
  );

  final Set<int> _numbers;
  final int? _section;

  static WorksheetScope? parse(String text) {
    if (_sectionRequest.firstMatch(text.trim()) case final match?) {
      return WorksheetScope._({_ordinal(match[2]!)}, _ordinal(match[1]!));
    }
    final match = _request.firstMatch(text.trim());
    if (match == null) return null;
    final selection = match[1]!;
    final numbers = <int>{};
    int? previous;
    var end = 0;
    for (final term in _digits.allMatches(selection)) {
      final number = _ordinal(term[0]!);
      final between = selection.substring(end, term.start);
      if (previous != null && _range.hasMatch(between)) {
        if (number < previous || number - previous > 32) {
          return WorksheetScope._({});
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
    return WorksheetScope._(numbers);
  }

  String get prompt =>
      '只处理用户指定的${_section == null ? '' : '第$_section 大题的'}小题 ${_numbers.join('、')}。'
      '保留原题号、大题编号和各目标的原始顺序。若同一小题号出现在多道大题中，列出所有匹配项。无法定位时不要猜测。';

  List<T> select<T>(List<T> questions, String Function(T) label) {
    final byNumber = <int, Map<int?, List<T>>>{};
    for (final question in questions) {
      final match = _printed.firstMatch(label(question).trim());
      if (match == null) continue;
      final first = _ordinal(match[1]!);
      final second = match[2];
      final number = second == null ? first : _ordinal(second);
      final bySection = byNumber[number] ??= {};
      (bySection[second == null ? null : first] ??= []).add(question);
    }
    final selected = <T>{};
    for (final number in _numbers) {
      final matches = byNumber[number];
      final matchingQuestions = _section != null
          ? (matches?[_section])
          : matches?.values.singleOrNull;
      if (matchingQuestions == null) return [];
      selected.addAll(matchingQuestions);
    }
    return questions.where(selected.contains).toList();
  }

  static int _ordinal(String value) {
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
