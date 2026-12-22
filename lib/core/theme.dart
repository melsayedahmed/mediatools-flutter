import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The website's colours (apps/web/src/app/globals.css).
@immutable
class Tones extends ThemeExtension<Tones> {
  const Tones({
    required this.bg,
    required this.fg,
    required this.surface,
    required this.surface2,
    required this.muted,
    required this.mutedFg,
    required this.border,
    required this.borderStrong,
    required this.primary,
    required this.primaryFg,
    required this.primarySoft,
    required this.primarySoftFg,
    required this.success,
    required this.successSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.dangerSoft,
  });

  final Color bg, fg, surface, surface2, muted, mutedFg, border, borderStrong, primary, primaryFg, primarySoft, primarySoftFg, success, successSoft, warning, warningSoft, danger, dangerSoft;

  static const light = Tones(
    bg: Color(0xFFFBFCFD),
    fg: Color(0xFF12161F),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFF6F7FA),
    muted: Color(0xFFF0F2F6),
    mutedFg: Color(0xFF5F636F),
    border: Color(0xFFE2E4EA),
    borderStrong: Color(0xFFCED1D9),
    primary: Color(0xFF5358EE),
    primaryFg: Color(0xFFFCFCFC),
    primarySoft: Color(0xFFE7EDFF),
    primarySoftFg: Color(0xFF3D3CC1),
    success: Color(0xFF009956),
    successSoft: Color(0xFFDAF7E3),
    warning: Color(0xFFDF911A),
    warningSoft: Color(0xFFFFEFCD),
    danger: Color(0xFFDB2B33),
    dangerSoft: Color(0xFFFFEBE8),
  );

  static const dark = Tones(
    bg: Color(0xFF0B0C11),
    fg: Color(0xFFF0F2F5),
    surface: Color(0xFF13141B),
    surface2: Color(0xFF0F1016),
    muted: Color(0xFF1D1F27),
    mutedFg: Color(0xFF999EAB),
    border: Color(0xFF262831),
    borderStrong: Color(0xFF373A45),
    primary: Color(0xFF7A80FF),
    primaryFg: Color(0xFF090A14),
    primarySoft: Color(0xFF21244B),
    primarySoftFg: Color(0xFFB5BEFF),
    success: Color(0xFF43C07A),
    successSoft: Color(0xFF0F2E1B),
    warning: Color(0xFFF2AF48),
    warningSoft: Color(0xFF3C2A0E),
    danger: Color(0xFFFA6863),
    dangerSoft: Color(0xFF421C19),
  );

  @override
  Tones copyWith() => this;

  @override
  Tones lerp(Tones? other, double t) => t < 0.5 || other == null ? this : other;
}

extension ToneOf on BuildContext {
  Tones get tones => Theme.of(this).extension<Tones>()!;
}

/// Font sizes; weights are 400 and 600, the two that ship. Arabic letters join, so
/// Material's extra letter spacing would tear words apart.
abstract final class Txt {
  static const title = TextStyle(letterSpacing: 0, fontSize: 22, height: 1.35, fontWeight: FontWeight.w600);
  static const heading = TextStyle(letterSpacing: 0, fontSize: 17, height: 1.4, fontWeight: FontWeight.w600);
  static const label = TextStyle(letterSpacing: 0, fontSize: 14, height: 1.4, fontWeight: FontWeight.w600);
  static const body = TextStyle(letterSpacing: 0, fontSize: 15, height: 1.55);
  static const small = TextStyle(letterSpacing: 0, fontSize: 13, height: 1.5);
}

ThemeData themeOf(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final c = dark ? Tones.dark : Tones.light;
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  const buttonText = TextStyle(letterSpacing: 0, fontFamily: 'MT Sans', fontSize: 15, fontWeight: FontWeight.w600, height: 1.3);
  const buttonPadding = EdgeInsets.symmetric(horizontal: 18, vertical: 10);
  OutlineInputBorder line(Color color, [double width = 1]) => OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: color, width: width));
  return ThemeData(
    brightness: brightness,
    fontFamily: 'MT Sans',
    splashFactory: InkRipple.splashFactory,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.bg,
    dividerColor: c.border,
    extensions: [c],
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: c.primary,
      onPrimary: c.primaryFg,
      primaryContainer: c.primarySoft,
      onPrimaryContainer: c.primarySoftFg,
      secondary: c.primary,
      onSecondary: c.primaryFg,
      secondaryContainer: c.primarySoft,
      onSecondaryContainer: c.primarySoftFg,
      error: c.danger,
      onError: c.primaryFg,
      surface: c.surface,
      onSurface: c.fg,
      onSurfaceVariant: c.mutedFg,
      outline: c.borderStrong,
      outlineVariant: c.border,
      surfaceContainerHighest: c.muted,
    ),
    textTheme: const TextTheme(bodyLarge: Txt.body, bodyMedium: Txt.body, bodySmall: Txt.small, titleLarge: Txt.heading, titleMedium: Txt.heading, titleSmall: Txt.label, labelLarge: Txt.label).apply(fontFamily: 'MT Sans', bodyColor: c.fg, displayColor: c.fg),
    appBarTheme: AppBarTheme(
      backgroundColor: c.bg,
      foregroundColor: c.fg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: Txt.heading.copyWith(fontFamily: 'MT Sans', color: c.fg),
      systemOverlayStyle: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: Colors.transparent, systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark, systemNavigationBarContrastEnforced: false),
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(0, 50), padding: buttonPadding, shape: shape, textStyle: buttonText, iconSize: 20, disabledBackgroundColor: c.muted, disabledForegroundColor: c.mutedFg)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50), padding: buttonPadding, shape: shape, textStyle: buttonText, iconSize: 20, foregroundColor: c.fg, backgroundColor: c.surface, side: BorderSide(color: c.borderStrong))),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(minimumSize: const Size(0, 48), padding: const EdgeInsets.symmetric(horizontal: 14), shape: shape, textStyle: buttonText, iconSize: 20, foregroundColor: dark ? c.primarySoftFg : c.primary)),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: c.fg, iconSize: 22)),
    sliderTheme: SliderThemeData(trackHeight: 4, activeTrackColor: c.primary, inactiveTrackColor: c.borderStrong, thumbColor: c.primary, overlayColor: c.primary.withValues(alpha: 0.12)),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.primaryFg : c.mutedFg),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.primary : c.muted),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.primary : c.borderStrong),
    ),
    checkboxTheme: CheckboxThemeData(side: BorderSide(color: c.borderStrong, width: 1.5), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5))),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: c.surface,
      hintStyle: Txt.body.copyWith(color: c.mutedFg),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      enabledBorder: line(c.borderStrong),
      focusedBorder: line(c.primary, 1.6),
      errorBorder: line(c.danger),
      focusedErrorBorder: line(c.danger, 1.6),
      errorMaxLines: 4,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 66,
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: c.primarySoft,
      elevation: 0,
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(letterSpacing: 0, fontFamily: 'MT Sans', fontSize: 12, height: 1.4, fontWeight: s.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w400, color: s.contains(WidgetState.selected) ? c.fg : c.mutedFg)),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(size: 22, color: s.contains(WidgetState.selected) ? c.primarySoftFg : c.mutedFg)),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: c.surface, surfaceTintColor: Colors.transparent, showDragHandle: true, dragHandleColor: c.borderStrong, shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24)))),
    dialogTheme: DialogThemeData(backgroundColor: c.surface, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)), titleTextStyle: Txt.heading.copyWith(fontFamily: 'MT Sans', color: c.fg), contentTextStyle: Txt.body.copyWith(fontFamily: 'MT Sans', color: c.mutedFg)),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: c.fg, contentTextStyle: Txt.small.copyWith(fontFamily: 'MT Sans', color: c.bg), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
    popupMenuTheme: PopupMenuThemeData(color: c.surface, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.border))),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.primary, linearTrackColor: c.muted, linearMinHeight: 6, borderRadius: BorderRadius.circular(3)),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {TargetPlatform.android: FadeForwardsPageTransitionsBuilder()}),
  );
}
