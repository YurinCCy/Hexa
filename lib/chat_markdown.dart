import 'package:markdown/markdown.dart' as md;

/// Allows bold labels to close before adjacent text, including chemical names.
class ChineseStrongSyntax extends md.DelimiterSyntax {
  ChineseStrongSyntax()
    : super(
        r'(?:(?<=[)\]）】》」』〕〗〉”’。！？；：:，、])|(?<=[：:][ \t\u00a0\u3000]+))'
        r'\*\*(?!\*)(?=[A-Za-z0-9\u3400-\u9fff\uf900-\ufaff])',
        startCharacter: 0x2a,
        requiresDelimiterRun: true,
        allowIntraWord: true,
        tags: [md.DelimiterTag('strong', 2)],
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final node = md.Text(match[0]!);
    final run = md.DelimiterRun.tryParse(
      parser,
      match.start,
      match.end,
      syntax: this,
      tags: tags!,
      node: node,
      allowIntraWord: true,
    )!;
    // Keep the parser's delimiter pairing so nested and escaped syntax still
    // follows the usual Markdown rules.
    parser.pushDelimiter(_ChineseStrongRun(run));
    parser.addNode(node);
    return true;
  }
}

class _ChineseStrongRun implements md.DelimiterRun {
  _ChineseStrongRun(this._run);

  final md.DelimiterRun _run;

  @override
  bool get canClose => true;
  @override
  bool get canOpen => _run.canOpen;
  @override
  bool get allowIntraWord => _run.allowIntraWord;
  @override
  int get char => _run.char;
  @override
  int get length => _run.length;
  @override
  List<md.DelimiterTag> get tags => _run.tags;
  @override
  md.DelimiterSyntax get syntax => _run.syntax;
  @override
  md.Text get node => _run.node;
  @override
  set node(md.Text value) => _run.node = value;
  @override
  bool get isActive => _run.isActive;
  @override
  set isActive(bool value) => _run.isActive = value;
}
