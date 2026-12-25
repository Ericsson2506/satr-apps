import 'package:material_ui/material_ui.dart';

/// The gradient of the main button in the settings of the site.
const brandGradient = LinearGradient(colors: [Color(0xff0b7285), Color(0xff7048e8)]);
const liveColor = Color(0xff10b981);

/// The colors of the settings of the site.
ThemeData appTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xff6741d9), brightness: brightness).copyWith(
    primary: dark ? const Color(0xffb197fc) : const Color(0xff6741d9),
    surface: dark ? const Color(0xff242424) : const Color(0xffffffff),
    surfaceContainer: dark ? const Color(0xff2e2e2e) : const Color(0xfff8f9fa),
    outlineVariant: dark ? const Color(0xff424242) : const Color(0xffced4da),
    onSurface: dark ? const Color(0xffe0e0e0) : const Color(0xff000000),
    onSurfaceVariant: dark ? const Color(0xffa0a0a0) : const Color(0xff5c636a),
    surfaceTint: Colors.transparent,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      shape: Border(bottom: BorderSide(color: scheme.outlineVariant)),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
