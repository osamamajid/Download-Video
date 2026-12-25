import 'package:flutter/material.dart';

/// A colour the user can pick for the whole app in the settings.
class AppPalette {
  const AppPalette(this.id, this.name, this.seed);
  final String id;
  final String name;
  final Color seed;
}

/// The app's colours and type. One seed colour the user picks, Material 3
/// roles everywhere else (kept true to the seed), and two Arabic typefaces:
/// IBM Plex Sans Arabic for headings, Noto Sans Arabic for reading.
class AppTheme {
  AppTheme._();

  static const palettes = [
    AppPalette('blue', 'أزرق', Color(0xFF2563EB)),
    AppPalette('violet', 'بنفسجي', Color(0xFF7C3AED)),
    AppPalette('green', 'أخضر', Color(0xFF059669)),
    AppPalette('pink', 'وردي', Color(0xFFDB2777)),
    AppPalette('orange', 'برتقالي', Color(0xFFE8481F)),
  ];
  static const defaultPalette = 'blue';
  static const bodyFont = 'NotoSansArabic';
  static const headingFont = 'IBMPlexSansArabic';

  static Color seedFor(String id) => palettes.firstWhere((p) => p.id == id, orElse: () => palettes.first).seed;

  static ThemeData light([String palette = defaultPalette]) => _build(Brightness.light, seedFor(palette));
  static ThemeData dark([String palette = defaultPalette]) => _build(Brightness.dark, seedFor(palette));

  static ThemeData _build(Brightness brightness, Color seed) {
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    );
    final base = ThemeData(useMaterial3: true, colorScheme: scheme, fontFamily: bodyFont);
    TextStyle? heading(TextStyle? s, FontWeight w) => s?.copyWith(fontFamily: headingFont, fontWeight: w);
    final text = base.textTheme;
    final textTheme = text.copyWith(
      displaySmall: heading(text.displaySmall, FontWeight.w700),
      headlineLarge: heading(text.headlineLarge, FontWeight.w700),
      headlineMedium: heading(text.headlineMedium, FontWeight.w700),
      headlineSmall: heading(text.headlineSmall, FontWeight.w700),
      titleLarge: heading(text.titleLarge, FontWeight.w600),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      titleSmall: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      labelLarge: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    );

    return base.copyWith(
      textTheme: textTheme,
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge?.copyWith(color: scheme.onSurface),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surfaceContainer,
        indicatorColor: scheme.primaryContainer,
        labelTextStyle: WidgetStatePropertyAll(textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600)),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerLow,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        showDragHandle: true,
        surfaceTintColor: Colors.transparent,
      ),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
      listTileTheme: const ListTileThemeData(contentPadding: EdgeInsets.symmetric(horizontal: 16)),
      chipTheme: base.chipTheme.copyWith(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
    );
  }
}

/// Fixed colours for the tool tiles and folders, picked to read on both
/// light and dark surfaces.
class ToolColors {
  ToolColors._();
  static const trim = Color(0xFFC0462A);
  static const ringtone = Color(0xFF2F6FB5);
  static const compress = Color(0xFF2E7D5B);
  static const folder = Color(0xFFB7791F);
  static const links = Color(0xFF7B4FB8);
  static const voice = Color(0xFF8A4F7D);
  static const background = Color(0xFF00838F);
  static const sticker = Color(0xFF558B2F);
  static const upload = Color(0xFF5C6BC0);
  static const danger = Color(0xFFBA1A1A);

  static const folders = [
    Color(0xFFE8B65A),
    Color(0xFF9B7FD0),
    Color(0xFF7FB7A2),
    Color(0xFFE48A74),
    Color(0xFF8FA3C7),
    Color(0xFFD69BC0),
  ];

  static Color forFolder(String name) => folders[name.runes.fold<int>(0, (a, b) => a + b) % folders.length];
}
