import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import 'chat_markdown.dart';
import 'hexa_motion.dart';
import 'hexa_typography.dart';
import 'motion_disclosure.dart';

final _answerInlineSyntaxes = [ChineseStrongSyntax()];

class AnswerText extends StatelessWidget {
  const AnswerText({
    super.key,
    required this.text,
    required this.folded,
    this.streaming = false,
  });

  final String text;
  final bool folded;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = MarkdownBody(
      data: text,
      selectable: !streaming,
      inlineSyntaxes: _answerInlineSyntaxes,
      builders: {'pre': _ReactionBlockBuilder()},
      imageBuilder: (_, _, alt) => Text(alt ?? ''),
      styleSheet: MarkdownStyleSheet(
        p: theme.textTheme.bodyLarge,
        h1: theme.textTheme.titleLarge,
        h2: theme.textTheme.titleMedium,
        h3: theme.textTheme.titleSmall,
        code: TextStyle(
          fontFamily: theme.textTheme.bodyLarge?.fontFamily,
          fontFamilyFallback: hexaFontFallback,
        ),
        blockSpacing: 12,
        textScaler: MediaQuery.textScalerOf(context),
      ),
    );
    return folded
        ? MotionDisclosure(title: '解题说明', body: body)
        : streaming
        ? body
        : MotionSize(child: body);
  }
}

class _ReactionBlockBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final child = element.children?.firstOrNull;
    if (child is! md.Element || child.attributes['class'] != 'language-chem') {
      return null;
    }
    final equation = child.textContent.trimRight();
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: equation));
                if (context.mounted) {
                  HexaMotion.showNotice(
                    context,
                    const SnackBar(content: Text('已复制反应式')),
                  );
                }
              },
              icon: const Icon(Icons.content_copy_outlined),
              label: const Text('复制反应式'),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: SelectableText(
              equation,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontFamily: hexaSmilesFont,
                fontFamilyFallback: hexaFontFallback,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
