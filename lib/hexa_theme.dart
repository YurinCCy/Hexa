import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'hexa_motion.dart';
import 'hexa_typography.dart';

ThemeData hexaTheme(
  Brightness brightness,
  HexaFont font, {
  bool reducedMotion = false,
}) {
  final dark = brightness == Brightness.dark;
  final controlMotion = reducedMotion ? Duration.zero : HexaMotion.micro;
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xff3157b7),
    brightness: brightness,
    primary: dark ? const Color(0xffadc6ff) : const Color(0xff3157b7),
    onPrimary: dark ? const Color(0xff142449) : Colors.white,
    surface: dark ? const Color(0xff111823) : const Color(0xfff5f7fa),
    onSurface: dark ? const Color(0xffe8eef7) : const Color(0xff1b2431),
    surfaceContainerLowest: dark ? const Color(0xff171f2d) : Colors.white,
    surfaceContainerLow: dark
        ? const Color(0xff1b2534)
        : const Color(0xffedf1f8),
    surfaceContainer: dark ? const Color(0xff202b3d) : const Color(0xffe9eef6),
    outlineVariant: dark ? const Color(0xff3c485c) : const Color(0xffcdd7e6),
    tertiary: dark ? const Color(0xff96dbcb) : const Color(0xff146b63),
  );
  final theme = ThemeData(
    colorScheme: colors,
    splashFactory: reducedMotion ? NoSplash.splashFactory : null,
    fontFamily: font.family,
    fontFamilyFallback: hexaFontFallback,
    appBarTheme: AppBarThemeData(
      backgroundColor: colors.surface,
      scrolledUnderElevation: 0,
      systemOverlayStyle:
          (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
              .copyWith(
                systemNavigationBarColor: colors.surface,
                systemNavigationBarIconBrightness: dark
                    ? Brightness.light
                    : Brightness.dark,
              ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colors.surfaceContainerLowest,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: colors.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: colors.primary, width: 2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        animationDuration: controlMotion,
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        animationDuration: controlMotion,
        minimumSize: const Size(48, 48),
        side: BorderSide(color: colors.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(animationDuration: controlMotion),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(animationDuration: controlMotion),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surfaceContainerLow,
      indicatorColor: colors.primaryContainer,
      elevation: 0,
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: colors.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shadowColor: colors.shadow.withValues(alpha: 0.18),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.outlineVariant),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surfaceContainerLowest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surfaceContainerLowest,
      modalBackgroundColor: colors.surfaceContainerLowest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
    ),
    dividerTheme: DividerThemeData(color: colors.outlineVariant),
  );
  final text = theme.textTheme;
  return theme.copyWith(
    textTheme: text.copyWith(
      headlineMedium: text.headlineMedium?.copyWith(
        fontSize: 28,
        fontWeight: FontWeight.w600,
        height: 1.24,
      ),
      titleLarge: text.titleLarge?.copyWith(fontSize: 22, height: 1.3),
      titleMedium: text.titleMedium?.copyWith(fontSize: 18, height: 1.35),
      bodyLarge: text.bodyLarge?.copyWith(fontSize: 16, height: 1.55),
      bodyMedium: text.bodyMedium?.copyWith(fontSize: 14, height: 1.45),
      labelSmall: text.labelSmall?.copyWith(fontSize: 12, height: 1.35),
    ),
  );
}
