import 'package:flutter_test/flutter_test.dart';
import 'package:hexa/chat_markdown.dart';
import 'package:markdown/markdown.dart' as md;

void main() {
  String render(String markdown) =>
      md.markdownToHtml(markdown, inlineSyntaxes: [ChineseStrongSyntax()]);

  test('renders bold text before Chinese prose after closing punctuation', () {
    final html = render('含**羧基**和**酯基（乙酸酯）**两个官能团。');

    expect(
      html,
      contains('含<strong>羧基</strong>和<strong>酯基（乙酸酯）</strong>两个官能团。'),
    );
  });

  test('keeps inline and fenced code literal', () {
    const literal = '**选择性说明： **NaClO₂';
    expect(render('`$literal`'), contains('<code>$literal</code>'));
    expect(render('```\n$literal\n```'), contains('<pre><code>$literal\n'));
  });

  test(
    'closes bold labels before a formula with or without trailing spaces',
    () {
      expect(
        render('**选择性说明： **NaClO₂。\n\n**条件：**LiAlH₄。\n\n**用量:　 **2 当量。'),
        '<p><strong>选择性说明： </strong>NaClO₂。</p>\n'
        '<p><strong>条件：</strong>LiAlH₄。</p>\n'
        '<p><strong>用量:　 </strong>2 当量。</p>\n',
      );
      expect(render(r'\*\*条件： **NaClO₂'), contains('**条件： **NaClO₂'));
    },
  );

  test('handles inline code inside bold and preserves adjacent bold', () {
    final html = render('含**羧基**和**酯基（`-COO-`）**两类，另见**补充**。');

    expect(html, contains('和<strong>酯基（<code>-COO-</code>）</strong>两类'));
    expect(html, contains('另见<strong>补充</strong>。'));
  });

  test('renders the bold label after a numbered explanation', () {
    final html = render(
      '**关键步骤：**\n\n1. 第一步。\n2. 第二步。\n\n'
      '**选择性说明： **NaClO₂。另见 **补充**。',
    );
    expect(html, contains('<li>第二步。</li>'));
    expect(
      html,
      contains('<p><strong>选择性说明： </strong>NaClO₂。另见 <strong>补充</strong>。</p>'),
    );
  });
}
