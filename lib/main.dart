import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_attachment.dart';
import 'chat_history.dart';
import 'chat_page.dart';
import 'deepseek.dart';
import 'hexa_motion.dart';
import 'hexa_theme.dart';
import 'hexa_typography.dart';
import 'molecule_renderer.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(HexaApp());
}

class HexaApp extends StatefulWidget {
  factory HexaApp({
    Key? key,
    DeepSeekClient? deepSeek,
    FlutterSecureStorage? storage,
    DrawMolecules? drawMolecules,
    ChatHistory? history,
    PickChatAttachments pickAttachments = pickChatAttachments,
    PickChatAttachments pickRenewalAttachments = pickWorksheetAttachments,
  }) {
    final molecules = MoleculeRenderer();
    return HexaApp._(
      key: key,
      deepSeek:
          deepSeek ??
          DeepSeekClient(
            identifyMolecules: molecules.identify,
            inspectStructure: molecules.inspect,
            checkRouteStructures: molecules.checkRouteStructures,
            checkRouteMolecules: molecules.checkRouteMolecules,
            alignAbsoluteStereo: molecules.alignAbsoluteStereo,
            onDiagnostic: kDebugMode
                ? (event) => debugPrint('Hexa/DeepSeek $event')
                : null,
          ),
      drawMolecules: drawMolecules ?? molecules.draw,
      drawRouteMolecules: drawMolecules ?? molecules.drawRoute,
      history: history ?? FileChatHistory(),
      storage:
          storage ??
          const FlutterSecureStorage(
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.unlocked_this_device,
            ),
          ),
      pickAttachments: pickAttachments,
      pickRenewalAttachments: pickRenewalAttachments,
    );
  }

  const HexaApp._({
    super.key,
    required this.deepSeek,
    required this.drawMolecules,
    required this.drawRouteMolecules,
    required this.history,
    required this.storage,
    required this.pickAttachments,
    required this.pickRenewalAttachments,
  });

  final DeepSeekClient deepSeek;
  final FlutterSecureStorage storage;
  final DrawMolecules drawMolecules;
  final DrawMolecules drawRouteMolecules;
  final ChatHistory history;
  final PickChatAttachments pickAttachments;
  final PickChatAttachments pickRenewalAttachments;

  @override
  State<HexaApp> createState() => _HexaAppState();
}

class _HexaAppState extends State<HexaApp> {
  static const _fontKey = 'display_font';
  final _font = ValueNotifier(HexaFont.chill);
  late final Future<void> _fontLoaded;

  @override
  void initState() {
    super.initState();
    _fontLoaded = _loadFont();
  }

  Future<void> _loadFont() async {
    try {
      final value = await widget.storage.read(key: _fontKey);
      if (mounted && value == HexaFont.system.preference) {
        _font.value = HexaFont.system;
      }
    } catch (_) {
      // Keep the default if local preferences are temporarily unavailable.
    }
  }

  Future<bool> _saveFont(HexaFont font) async {
    await _fontLoaded;
    if (!mounted || font == _font.value) return true;
    final previous = _font.value;
    _font.value = font;
    try {
      await widget.storage.write(key: _fontKey, value: font.preference);
      return true;
    } catch (_) {
      if (mounted) _font.value = previous;
      return false;
    }
  }

  @override
  void dispose() {
    _font.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<HexaFont>(
    valueListenable: _font,
    builder: (context, font, child) {
      final reducedMotion = HexaMotion.reduced(context);
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Hexa',
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // flutter_markdown_plus still reads the in-framework Material theme.
        // ignore: deprecated_member_use
        builder: (_, child) => MaterialUiCompatibilityBridge(child: child!),
        theme: hexaTheme(Brightness.light, font, reducedMotion: reducedMotion),
        darkTheme: hexaTheme(
          Brightness.dark,
          font,
          reducedMotion: reducedMotion,
        ),
        themeAnimationDuration: Duration.zero,
        home: child,
      );
    },
    child: ChatPage(
      deepSeek: widget.deepSeek,
      storage: widget.storage,
      drawMolecules: widget.drawMolecules,
      drawRouteMolecules: widget.drawRouteMolecules,
      history: widget.history,
      pickAttachments: widget.pickAttachments,
      pickRenewalAttachments: widget.pickRenewalAttachments,
      font: _font,
      onFontChanged: _saveFont,
    ),
  );
}
