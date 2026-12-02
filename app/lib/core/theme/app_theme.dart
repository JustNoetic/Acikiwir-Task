import 'package:flutter/material.dart';

/// "Buku catatan" look: warm paper background, ink text, one deep-teal
/// accent. Colour is otherwise reserved for deadline urgency.
class AppTheme {
  const AppTheme._();

  static const String fontFamily = 'Poppins';

  static ThemeData light() => _build(_lightScheme, UrgencyColors.light);
  static ThemeData dark() => _build(_darkScheme, UrgencyColors.dark);

  static const _lightScheme = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF0F6E56),
    onPrimary: Colors.white,
    primaryContainer: Color(0xFFE1F5EE),
    onPrimaryContainer: Color(0xFF04342C),
    secondary: Color(0xFF5F5E5A),
    onSecondary: Colors.white,
    secondaryContainer: Color(0xFFEDEBE4),
    onSecondaryContainer: Color(0xFF2C2C2A),
    tertiary: Color(0xFF854F0B),
    onTertiary: Colors.white,
    tertiaryContainer: Color(0xFFFAEEDA),
    onTertiaryContainer: Color(0xFF633806),
    error: Color(0xFFA32D2D),
    onError: Colors.white,
    errorContainer: Color(0xFFFCEBEB),
    onErrorContainer: Color(0xFF791F1F),
    surface: Color(0xFFFAF8F3),
    onSurface: Color(0xFF2C2C2A),
    onSurfaceVariant: Color(0xFF6E6D67),
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: Color(0xFFFFFFFF),
    surfaceContainer: Color(0xFFF4F2EC),
    surfaceContainerHigh: Color(0xFFEFEDE6),
    surfaceContainerHighest: Color(0xFFEAE7DF),
    outline: Color(0xFFB4B2A9),
    outlineVariant: Color(0xFFE2DFD6),
    inverseSurface: Color(0xFF2C2C2A),
    onInverseSurface: Color(0xFFF4F2EC),
    inversePrimary: Color(0xFF5DCAA5),
    shadow: Colors.black,
    scrim: Colors.black,
    surfaceTint: Colors.transparent,
  );

  static const _darkScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFF5DCAA5),
    onPrimary: Color(0xFF04342C),
    primaryContainer: Color(0xFF0F4A3B),
    onPrimaryContainer: Color(0xFFC8F0E1),
    secondary: Color(0xFFB4B2A9),
    onSecondary: Color(0xFF2C2C2A),
    secondaryContainer: Color(0xFF34332F),
    onSecondaryContainer: Color(0xFFECEAE3),
    tertiary: Color(0xFFF2C27A),
    onTertiary: Color(0xFF412402),
    tertiaryContainer: Color(0xFF4A3212),
    onTertiaryContainer: Color(0xFFFAEEDA),
    error: Color(0xFFF09595),
    onError: Color(0xFF501313),
    errorContainer: Color(0xFF4F1D1D),
    onErrorContainer: Color(0xFFFCEBEB),
    surface: Color(0xFF1B1A18),
    onSurface: Color(0xFFECEAE3),
    onSurfaceVariant: Color(0xFFA3A199),
    surfaceContainerLowest: Color(0xFF151413),
    surfaceContainerLow: Color(0xFF252421),
    surfaceContainer: Color(0xFF2A2926),
    surfaceContainerHigh: Color(0xFF302F2B),
    surfaceContainerHighest: Color(0xFF383733),
    outline: Color(0xFF6E6D67),
    outlineVariant: Color(0xFF3A3935),
    inverseSurface: Color(0xFFECEAE3),
    onInverseSurface: Color(0xFF2C2C2A),
    inversePrimary: Color(0xFF0F6E56),
    shadow: Colors.black,
    scrim: Colors.black,
    surfaceTint: Colors.transparent,
  );

  static ThemeData _build(ColorScheme scheme, UrgencyColors urgency) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: scheme.surface,
      splashFactory: InkSparkle.splashFactory,
    );
    final text = base.textTheme.apply(
      fontFamily: fontFamily,
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );
    // Tuned for Poppins' wider proportions and tall x-height while keeping
    // small meta text comfortably readable on mobile and desktop.
    TextStyle? size(
      TextStyle? s,
      double px, {
      FontWeight? weight,
      double spacing = 0,
      double? height,
    }) =>
        s?.copyWith(
          fontFamily: fontFamily,
          fontSize: px,
          fontWeight: weight,
          letterSpacing: spacing,
          height: height,
        );
    final textTheme = text.copyWith(
      displaySmall: size(text.displaySmall, 34, weight: FontWeight.w600, spacing: -0.5, height: 1.18),
      headlineMedium: size(text.headlineMedium, 28, weight: FontWeight.w600, spacing: -0.4, height: 1.2),
      headlineSmall: size(text.headlineSmall, 23, weight: FontWeight.w600, spacing: -0.25, height: 1.25),
      titleLarge: size(text.titleLarge, 20, weight: FontWeight.w600, spacing: -0.15, height: 1.3),
      titleMedium: size(text.titleMedium, 16, weight: FontWeight.w600, spacing: 0, height: 1.35),
      titleSmall: size(text.titleSmall, 14.5, weight: FontWeight.w600, spacing: 0, height: 1.35),
      bodyLarge: size(text.bodyLarge, 15.5, height: 1.45),
      bodyMedium: size(text.bodyMedium, 14, height: 1.45),
      bodySmall: size(text.bodySmall, 12.5, height: 1.4),
      labelLarge: size(text.labelLarge, 14, weight: FontWeight.w600, spacing: 0.1),
      labelMedium: size(text.labelMedium, 12.5, weight: FontWeight.w500, spacing: 0.15),
      labelSmall: size(text.labelSmall, 11.5, weight: FontWeight.w500, spacing: 0.2),
    );

    final cardColor = scheme.surfaceContainerLow;
    final radius = BorderRadius.circular(18);
    const tabular = [FontFeature.tabularFigures()];
    final softShadow = scheme.shadow.withValues(
      alpha: scheme.brightness == Brightness.light ? 0.06 : 0.24,
    );

    return base.copyWith(
      textTheme: textTheme.copyWith(
        displaySmall: textTheme.displaySmall?.copyWith(fontFeatures: tabular),
        headlineMedium: textTheme.headlineMedium?.copyWith(fontFeatures: tabular),
        labelLarge: textTheme.labelLarge?.copyWith(fontFeatures: tabular),
        labelMedium: textTheme.labelMedium?.copyWith(fontFeatures: tabular),
      ),
      extensions: [urgency],
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 1,
        shadowColor: softShadow,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge,
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        elevation: 1,
        shadowColor: softShadow,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: cardColor,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primaryContainer,
        height: 70,
        elevation: 2,
        shadowColor: softShadow,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => textTheme.labelMedium?.copyWith(
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w500,
            color: states.contains(WidgetState.selected)
                ? scheme.onSurface
                : scheme.onSurfaceVariant,
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? scheme.onPrimaryContainer
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: cardColor,
        indicatorColor: scheme.primaryContainer,
        selectedIconTheme: IconThemeData(color: scheme.onPrimaryContainer),
        unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
        selectedLabelTextStyle: textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
        unselectedLabelTextStyle: textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w500,
          color: scheme.onSurfaceVariant,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 2,
        highlightElevation: 4,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        extendedTextStyle: textTheme.labelLarge,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: textTheme.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 48),
          side: BorderSide(color: scheme.outline),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: textTheme.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: textTheme.labelLarge,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: scheme.surfaceContainer,
          selectedBackgroundColor: scheme.primaryContainer,
          selectedForegroundColor: scheme.onPrimaryContainer,
          foregroundColor: scheme.onSurfaceVariant,
          side: BorderSide(color: scheme.outlineVariant),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
          visualDensity: VisualDensity.compact,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: cardColor,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: cardColor,
        selectedColor: scheme.primaryContainer,
        side: BorderSide(color: scheme.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        labelStyle: textTheme.labelLarge?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w500,
        ),
        secondaryLabelStyle: textTheme.labelLarge?.copyWith(
          color: scheme.onPrimaryContainer,
        ),
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shadowColor: softShadow,
        textStyle: textTheme.bodyMedium,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shadowColor: softShadow,
        showDragHandle: true,
        dragHandleColor: scheme.outline,
        constraints: const BoxConstraints(maxWidth: 560),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shadowColor: softShadow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titleTextStyle: textTheme.titleLarge,
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: scheme.onInverseSurface,
        ),
        actionTextColor: scheme.inversePrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      ),
      switchTheme: SwitchThemeData(
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.transparent
              : scheme.outline,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
        circularTrackColor: scheme.surfaceContainerHighest,
      ),
    );
  }
}

/// Deadline urgency levels, shared by personal and group tasks.
enum Urgency { overdue, today, soon, later, none, done }

class UrgencyStyle {
  const UrgencyStyle({
    required this.stripe,
    required this.background,
    required this.foreground,
  });

  /// Left-edge stripe on a task card.
  final Color stripe;

  /// Pill background.
  final Color background;

  /// Pill text / countdown text.
  final Color foreground;
}

class UrgencyColors extends ThemeExtension<UrgencyColors> {
  const UrgencyColors(this.styles);

  final Map<Urgency, UrgencyStyle> styles;

  UrgencyStyle of(Urgency u) => styles[u]!;

  static UrgencyColors on(BuildContext context) =>
      Theme.of(context).extension<UrgencyColors>()!;

  static const light = UrgencyColors({
    Urgency.overdue: UrgencyStyle(
      stripe: Color(0xFFE24B4A),
      background: Color(0xFFFCEBEB),
      foreground: Color(0xFF9E2A2A),
    ),
    Urgency.today: UrgencyStyle(
      stripe: Color(0xFFE8833A),
      background: Color(0xFFFBE9DC),
      foreground: Color(0xFF8A3F0E),
    ),
    Urgency.soon: UrgencyStyle(
      stripe: Color(0xFFEF9F27),
      background: Color(0xFFFAEEDA),
      foreground: Color(0xFF7A4A0A),
    ),
    Urgency.later: UrgencyStyle(
      stripe: Color(0xFF9FD8C3),
      background: Color(0xFFE1F5EE),
      foreground: Color(0xFF0F6E56),
    ),
    Urgency.none: UrgencyStyle(
      stripe: Color(0xFFD3D1C7),
      background: Color(0xFFF1EFE8),
      foreground: Color(0xFF6E6D67),
    ),
    Urgency.done: UrgencyStyle(
      stripe: Color(0xFFE2DFD6),
      background: Color(0xFFF1EFE8),
      foreground: Color(0xFF888780),
    ),
  });

  static const dark = UrgencyColors({
    Urgency.overdue: UrgencyStyle(
      stripe: Color(0xFFE66B6A),
      background: Color(0xFF4A2020),
      foreground: Color(0xFFF7B4B3),
    ),
    Urgency.today: UrgencyStyle(
      stripe: Color(0xFFEE9A5C),
      background: Color(0xFF4A2D17),
      foreground: Color(0xFFF7C9A6),
    ),
    Urgency.soon: UrgencyStyle(
      stripe: Color(0xFFEFB04F),
      background: Color(0xFF45331A),
      foreground: Color(0xFFF5D29C),
    ),
    Urgency.later: UrgencyStyle(
      stripe: Color(0xFF3E8C72),
      background: Color(0xFF173A30),
      foreground: Color(0xFF9FD8C3),
    ),
    Urgency.none: UrgencyStyle(
      stripe: Color(0xFF4A4945),
      background: Color(0xFF302F2B),
      foreground: Color(0xFFA3A199),
    ),
    Urgency.done: UrgencyStyle(
      stripe: Color(0xFF3A3935),
      background: Color(0xFF2A2926),
      foreground: Color(0xFF7D7B74),
    ),
  });

  @override
  UrgencyColors copyWith({Map<Urgency, UrgencyStyle>? styles}) =>
      UrgencyColors(styles ?? this.styles);

  @override
  UrgencyColors lerp(UrgencyColors? other, double t) {
    if (other == null) return this;
    return UrgencyColors({
      for (final u in Urgency.values)
        u: UrgencyStyle(
          stripe: Color.lerp(of(u).stripe, other.of(u).stripe, t)!,
          background: Color.lerp(of(u).background, other.of(u).background, t)!,
          foreground: Color.lerp(of(u).foreground, other.of(u).foreground, t)!,
        ),
    });
  }
}
