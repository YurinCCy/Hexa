import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'hexa_motion.dart';

Future<bool?> showDeepSeekSetupTutorial(BuildContext context) =>
    showMotionDialog<bool>(
      context: context,
      builder: (_) => const _DeepSeekSetupTutorial(),
    );

class _DeepSeekSetupTutorial extends StatefulWidget {
  const _DeepSeekSetupTutorial();

  @override
  State<_DeepSeekSetupTutorial> createState() => _DeepSeekSetupTutorialState();
}

class _DeepSeekSetupTutorialState extends State<_DeepSeekSetupTutorial> {
  static final _portal = Uri.https('platform.deepseek.com', '/api_keys');
  bool _opening = false;
  bool _openFailed = false;
  String? _copyStatus;

  Future<void> _openPlatform() async {
    setState(() {
      _opening = true;
      _openFailed = false;
      _copyStatus = null;
    });
    var opened = false;
    try {
      opened = await launchUrl(_portal, mode: LaunchMode.externalApplication);
    } on Exception {
      // Keep the address available when the system cannot open a browser.
    }
    if (!mounted) return;
    setState(() {
      _opening = false;
      _openFailed = !opened;
    });
  }

  Future<void> _copyLink() async {
    var copied = false;
    try {
      await Clipboard.setData(ClipboardData(text: _portal.toString()));
      copied = true;
    } on PlatformException {
      // The visible address remains selectable.
    }
    if (!mounted) return;
    setState(() {
      _copyStatus = copied ? '已复制网址。' : '无法复制，请长按网址手动复制。';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: const Text('DeepSeek 配置教程'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('API Key 是 DeepSeek 发给你的访问密钥。Hexa 用它连接 DeepSeek。'),
          const SizedBox(height: 16),
          Text('1. 登录开放平台', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          const Text('打开下方页面，按网页提示登录或注册。'),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _opening ? null : _openPlatform,
            icon: const Icon(Icons.open_in_new),
            label: const Text('打开 DeepSeek 开放平台'),
          ),
          if (_openFailed) ...[
            const SizedBox(height: 4),
            Semantics(
              liveRegion: true,
              child: const Text('无法打开浏览器。请复制网址后在浏览器中打开。'),
            ),
            SelectableText(_portal.toString()),
            TextButton(onPressed: _copyLink, child: const Text('复制网址')),
            if (_copyStatus case final status?)
              Semantics(liveRegion: true, child: Text(status)),
          ],
          const SizedBox(height: 16),
          Text('2. 创建并复制密钥', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          const Text('在「API Keys」页面点「创建 API Key」，名称可填 Hexa。创建后立即复制完整密钥，并妥善保管。'),
          const SizedBox(height: 16),
          Text('3. 回到 Hexa 保存', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          const Text('点「去粘贴 Key」返回设置，再点输入框旁的「粘贴 Key」，最后点「同意并保存」。'),
          const SizedBox(height: 12),
          Text(
            'DeepSeek API 按用量计费。若遇到余额不足，可在开放平台查看账户余额。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('去粘贴 Key'),
        ),
      ],
    );
  }
}
