import 'package:flutter/material.dart';

// Shared visual palette.
const Color appSage = Color(0xFF9FD8B8);
const Color appMutedOlive = Color(0xFF647268);
const Color appLeaf = Color(0xFF2D6A4F);
const Color appSand = Color(0xFF2F8F68);
const Color appBark = Color(0xFF14231C);
const Color appPaper = Color(0xFFF6F4EE);
const Color appWhite = Color(0xFFFFFFFF);
const Color appBorder = Color(0xFFDFE6DF);
const Color appDanger = Color(0xFFB42318);

const String appFontSans = 'Inter';
const String appFontSerif = 'Poppins';

Color themedColor(BuildContext context, Color color) {
  return Theme.of(context).brightness == Brightness.dark
      ? _darkColor(color)
      : color;
}

Color _darkColor(Color color) {
  if (color == appPaper || color == appWhite) return const Color(0xFF14231C);
  if (color == appBark) return const Color(0xFFF0F5F1);
  if (color == appMutedOlive) return const Color(0xFFB1C4B7);
  if (color == appLeaf) return const Color(0xFF9FD8B8);
  if (color == appSand) return const Color(0xFF7ED4AA);
  if (color == appSage || color == appBorder) return const Color(0xFF365246);
  if (color == appDanger) return const Color(0xFFFFB4AB);
  return color;
}

ThemeData buildAppTheme({Brightness brightness = Brightness.light}) {
  final dark = brightness == Brightness.dark;
  final appPaper = dark
      ? _darkColor(const Color(0xFFF6F4EE))
      : const Color(0xFFF6F4EE);
  final appBark = dark
      ? _darkColor(const Color(0xFF14231C))
      : const Color(0xFF14231C);
  final appLeaf = dark
      ? _darkColor(const Color(0xFF2D6A4F))
      : const Color(0xFF2D6A4F);
  final appMutedOlive = dark
      ? _darkColor(const Color(0xFF647268))
      : const Color(0xFF647268);
  final appSage = dark
      ? _darkColor(const Color(0xFF9FD8B8))
      : const Color(0xFF9FD8B8);
  final appSand = dark
      ? _darkColor(const Color(0xFF2F8F68))
      : const Color(0xFF2F8F68);
  final appBorder = dark
      ? _darkColor(const Color(0xFFDFE6DF))
      : const Color(0xFFDFE6DF);
  final appDanger = dark
      ? _darkColor(const Color(0xFFB42318))
      : const Color(0xFFB42318);
  final base = ThemeData(brightness: brightness, useMaterial3: true);
  final textTheme = base.textTheme
      .apply(fontFamily: appFontSans, bodyColor: appBark, displayColor: appBark)
      .copyWith(
        displaySmall: base.textTheme.displaySmall?.copyWith(
          fontFamily: appFontSerif,
          color: appBark,
          fontWeight: FontWeight.w800,
          letterSpacing: 0,
        ),
        headlineSmall: base.textTheme.headlineSmall?.copyWith(
          fontFamily: appFontSerif,
          color: appBark,
          fontWeight: FontWeight.w800,
          letterSpacing: 0,
        ),
        titleLarge: base.textTheme.titleLarge?.copyWith(
          fontFamily: appFontSerif,
          color: appBark,
          fontWeight: FontWeight.w800,
          letterSpacing: 0,
        ),
        titleMedium: base.textTheme.titleMedium?.copyWith(
          fontFamily: appFontSerif,
          color: appBark,
          fontWeight: FontWeight.w700,
          letterSpacing: 0,
        ),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(
          fontFamily: appFontSans,
          color: appBark,
          letterSpacing: 0,
        ),
      );

  return base.copyWith(
    scaffoldBackgroundColor: appPaper,
    primaryColor: appLeaf,
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: appLeaf,
      onPrimary: appPaper,
      primaryContainer: appSage,
      onPrimaryContainer: appBark,
      primaryFixed: appLeaf,
      primaryFixedDim: appMutedOlive,
      onPrimaryFixed: appPaper,
      onPrimaryFixedVariant: appBark,
      secondary: appMutedOlive,
      onSecondary: appPaper,
      secondaryContainer: appSage,
      onSecondaryContainer: appBark,
      secondaryFixed: appMutedOlive,
      secondaryFixedDim: appSage,
      onSecondaryFixed: appPaper,
      onSecondaryFixedVariant: appBark,
      tertiary: appSand,
      onTertiary: appBark,
      tertiaryContainer: appSage,
      onTertiaryContainer: appBark,
      tertiaryFixed: appSand,
      tertiaryFixedDim: appSage,
      onTertiaryFixed: appBark,
      onTertiaryFixedVariant: appBark,
      error: appDanger,
      onError: appPaper,
      errorContainer: appSage,
      onErrorContainer: appBark,
      surface: appPaper,
      onSurface: appBark,
      surfaceDim: appSage,
      surfaceBright: appPaper,
      surfaceContainerLowest: appPaper,
      surfaceContainerLow: appPaper,
      surfaceContainer: appSage,
      surfaceContainerHigh: appSage,
      surfaceContainerHighest: appSage,
      onSurfaceVariant: appBark,
      outline: appMutedOlive,
      outlineVariant: appSage,
      shadow: appBark,
      scrim: appBark,
      inverseSurface: appBark,
      onInverseSurface: appPaper,
      inversePrimary: appSage,
      surfaceTint: appLeaf,
    ),
    textTheme: textTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: appPaper,
      foregroundColor: appBark,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: appBark,
        fontFamily: appFontSerif,
        fontSize: 18,
        fontWeight: FontWeight.w800,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: appBark,
      contentTextStyle: TextStyle(
        color: appPaper,
        fontFamily: appFontSans,
        fontWeight: FontWeight.w700,
      ),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
    iconTheme: IconThemeData(color: appLeaf),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: appLeaf,
        foregroundColor: appPaper,
        textStyle: TextStyle(
          fontFamily: appFontSerif,
          fontSize: 16,
          fontWeight: FontWeight.w800,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: appLeaf,
        textStyle: TextStyle(
          fontFamily: appFontSerif,
          fontWeight: FontWeight.w800,
        ),
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return appLeaf;
        return appPaper;
      }),
      checkColor: WidgetStatePropertyAll(appPaper),
      side: BorderSide(color: appBorder),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: appPaper,
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      labelStyle: TextStyle(
        color: appMutedOlive,
        fontFamily: appFontSans,
        fontWeight: FontWeight.w700,
      ),
      hintStyle: TextStyle(
        color: appBark.withValues(alpha: 0.56),
        fontFamily: appFontSans,
      ),
      prefixIconColor: appLeaf,
      suffixIconColor: appMutedOlive,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: appBorder.withValues(alpha: 0.85)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: appLeaf, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: appDanger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: appDanger, width: 1.4),
      ),
    ),
  );
}
