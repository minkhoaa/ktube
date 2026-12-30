import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

@immutable
class KtuberPalette extends ThemeExtension<KtuberPalette> {
  const KtuberPalette({
    required this.canvas,
    required this.surface,
    required this.surfaceTop,
    required this.surfaceBottom,
    required this.sheet,
    required this.surfaceTonal,
    required this.surfacePressed,
    required this.inkPrimary,
    required this.inkOnPrimary,
    required this.inkSecondary,
    required this.inkDisabled,
    required this.hairline,
    required this.borderSubtle,
    required this.dragHandle,
    required this.actionBg,
    required this.actionGradientStart,
    required this.actionGradientEnd,
    required this.actionFg,
    required this.actionTonalBg,
    required this.actionTonalFg,
    required this.selectBg,
    required this.selectFg,
    required this.navActiveIcon,
    required this.glassFill,
    required this.glassSpecular,
    required this.ambientShadow,
    required this.accent,
    required this.live,
    required this.link,
    required this.warning,
    required this.danger,
    required this.shimmerBase,
    required this.shimmerHighlight,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceTop;
  final Color surfaceBottom;
  final Color sheet;
  final Color surfaceTonal;
  final Color surfacePressed;
  final Color inkPrimary;
  final Color inkOnPrimary;
  final Color inkSecondary;
  final Color inkDisabled;
  final Color hairline;
  final Color borderSubtle;
  final Color dragHandle;

  final Color actionBg;
  final Color actionGradientStart;
  final Color actionGradientEnd;
  final Color actionFg;

  final Color actionTonalBg;
  final Color actionTonalFg;

  final Color selectBg;
  final Color selectFg;

  final Color navActiveIcon;

  final Color glassFill;
  final Color glassSpecular;

  final Color ambientShadow;

  final Color accent;
  final Color live;
  final Color link;
  final Color warning;
  final Color danger;
  final Color shimmerBase;
  final Color shimmerHighlight;

  static const light = KtuberPalette(
    canvas: Color(0xfff4f4f6),
    surface: Color(0xffffffff),
    surfaceTop: Color(0xffffffff),
    surfaceBottom: Color(0xfffcfcfe),
    sheet: Color(0xf0f5f5f7),
    surfaceTonal: Color(0xffebebef),
    surfacePressed: Color(0xffdfdfe6),
    inkPrimary: Color(0xff141417),
    inkOnPrimary: Color(0xffffffff),
    inkSecondary: Color(0xff62626c),
    inkDisabled: Color(0xff9a9aa4),
    hairline: Color(0x12141417),
    borderSubtle: Color(0x0f141417),
    dragHandle: Color(0xffcfcfd6),
    actionBg: Color(0xff151519),
    actionGradientStart: Color(0xff25252c),
    actionGradientEnd: Color(0xff121216),
    actionFg: Color(0xffffffff),
    actionTonalBg: Color(0xffe6e6ec),
    actionTonalFg: Color(0xff141417),
    selectBg: Color(0xff151519),
    selectFg: Color(0xffffffff),
    navActiveIcon: Color(0xff141417),
    glassFill: Color(0xccfafafc),
    glassSpecular: Color(0xe6ffffff),
    ambientShadow: Color(0x0d000000),
    accent: Color(0xffd9383a),
    live: Color(0xffd9383a),
    link: Color(0xff2b62c6),
    warning: Color(0xff945200),
    danger: Color(0xffc93232),
    shimmerBase: Color(0xffe8e8ed),
    shimmerHighlight: Color(0xfff6f6f9),
  );

  static const dark = KtuberPalette(
    canvas: Color(0xff121215),
    surface: Color(0xff1a1a1f),
    surfaceTop: Color(0xff1e1e24),
    surfaceBottom: Color(0xff16161b),
    sheet: Color(0xeb18181e),
    surfaceTonal: Color(0xff24242a),
    surfacePressed: Color(0xff303038),
    inkPrimary: Color(0xfff2f2f5),
    inkOnPrimary: Color(0xff11130c),
    inkSecondary: Color(0xff9696a2),
    inkDisabled: Color(0xff5e5e69),
    hairline: Color(0x12f2f2f5),
    borderSubtle: Color(0x0ff2f2f5),
    dragHandle: Color(0xff42424d),
    actionBg: Color(0xffc9dc4a),
    actionGradientStart: Color(0xffd8e864),
    actionGradientEnd: Color(0xffbed23b),
    actionFg: Color(0xff11130c),
    actionTonalBg: Color(0xff242819),
    actionTonalFg: Color(0xffd9ea6c),
    selectBg: Color(0xffc9dc4a),
    selectFg: Color(0xff11130c),
    navActiveIcon: Color(0xffd2e354),
    glassFill: Color(0xb818181e),
    glassSpecular: Color(0x28ffffff),
    ambientShadow: Color(0x38000000),
    accent: Color(0xffe54b4b),
    live: Color(0xffe54b4b),
    link: Color(0xff7ba8e8),
    warning: Color(0xffe5a94e),
    danger: Color(0xffeb6a68),
    shimmerBase: Color(0xff1f1f25),
    shimmerHighlight: Color(0xff2b2b33),
  );

  static final oled = dark.copyWith(
    canvas: const Color(0xff000000),
    surface: const Color(0xff0d0d10),
    surfaceBottom: const Color(0xff0d0d10),
    surfaceTop: const Color(0xff141418),
    surfaceTonal: const Color(0xff141418),
    sheet: const Color(0xff141418),
    hairline: const Color(0xff2a2a30),
    borderSubtle: const Color(0xff26262c),
    glassFill: const Color(0xe6141418),
  );

  static KtuberPalette of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<KtuberPalette>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  Color chipBackground(Brightness brightness) =>
      brightness == Brightness.light ? surface : surfaceTonal;

  Color selectedBorder(Brightness brightness) => Colors.transparent;

  LinearGradient get primaryActionGradient => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [actionGradientStart, actionGradientEnd],
  );

  LinearGradient get surfaceGradient => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [surfaceTop, surfaceBottom],
  );

  @override
  KtuberPalette copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceTop,
    Color? surfaceBottom,
    Color? sheet,
    Color? surfaceTonal,
    Color? surfacePressed,
    Color? inkPrimary,
    Color? inkOnPrimary,
    Color? inkSecondary,
    Color? inkDisabled,
    Color? hairline,
    Color? borderSubtle,
    Color? dragHandle,
    Color? actionBg,
    Color? actionGradientStart,
    Color? actionGradientEnd,
    Color? actionFg,
    Color? actionTonalBg,
    Color? actionTonalFg,
    Color? selectBg,
    Color? selectFg,
    Color? navActiveIcon,
    Color? glassFill,
    Color? glassSpecular,
    Color? ambientShadow,
    Color? accent,
    Color? live,
    Color? link,
    Color? warning,
    Color? danger,
    Color? shimmerBase,
    Color? shimmerHighlight,
  }) => KtuberPalette(
    canvas: canvas ?? this.canvas,
    surface: surface ?? this.surface,
    surfaceTop: surfaceTop ?? this.surfaceTop,
    surfaceBottom: surfaceBottom ?? this.surfaceBottom,
    sheet: sheet ?? this.sheet,
    surfaceTonal: surfaceTonal ?? this.surfaceTonal,
    surfacePressed: surfacePressed ?? this.surfacePressed,
    inkPrimary: inkPrimary ?? this.inkPrimary,
    inkOnPrimary: inkOnPrimary ?? this.inkOnPrimary,
    inkSecondary: inkSecondary ?? this.inkSecondary,
    inkDisabled: inkDisabled ?? this.inkDisabled,
    hairline: hairline ?? this.hairline,
    borderSubtle: borderSubtle ?? this.borderSubtle,
    dragHandle: dragHandle ?? this.dragHandle,
    actionBg: actionBg ?? this.actionBg,
    actionGradientStart: actionGradientStart ?? this.actionGradientStart,
    actionGradientEnd: actionGradientEnd ?? this.actionGradientEnd,
    actionFg: actionFg ?? this.actionFg,
    actionTonalBg: actionTonalBg ?? this.actionTonalBg,
    actionTonalFg: actionTonalFg ?? this.actionTonalFg,
    selectBg: selectBg ?? this.selectBg,
    selectFg: selectFg ?? this.selectFg,
    navActiveIcon: navActiveIcon ?? this.navActiveIcon,
    glassFill: glassFill ?? this.glassFill,
    glassSpecular: glassSpecular ?? this.glassSpecular,
    ambientShadow: ambientShadow ?? this.ambientShadow,
    accent: accent ?? this.accent,
    live: live ?? this.live,
    link: link ?? this.link,
    warning: warning ?? this.warning,
    danger: danger ?? this.danger,
    shimmerBase: shimmerBase ?? this.shimmerBase,
    shimmerHighlight: shimmerHighlight ?? this.shimmerHighlight,
  );

  @override
  KtuberPalette lerp(ThemeExtension<KtuberPalette>? other, double t) {
    if (other is! KtuberPalette) return this;
    return KtuberPalette(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceTop: Color.lerp(surfaceTop, other.surfaceTop, t)!,
      surfaceBottom: Color.lerp(surfaceBottom, other.surfaceBottom, t)!,
      sheet: Color.lerp(sheet, other.sheet, t)!,
      surfaceTonal: Color.lerp(surfaceTonal, other.surfaceTonal, t)!,
      surfacePressed: Color.lerp(surfacePressed, other.surfacePressed, t)!,
      inkPrimary: Color.lerp(inkPrimary, other.inkPrimary, t)!,
      inkOnPrimary: Color.lerp(inkOnPrimary, other.inkOnPrimary, t)!,
      inkSecondary: Color.lerp(inkSecondary, other.inkSecondary, t)!,
      inkDisabled: Color.lerp(inkDisabled, other.inkDisabled, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      dragHandle: Color.lerp(dragHandle, other.dragHandle, t)!,
      actionBg: Color.lerp(actionBg, other.actionBg, t)!,
      actionGradientStart: Color.lerp(
        actionGradientStart,
        other.actionGradientStart,
        t,
      )!,
      actionGradientEnd: Color.lerp(
        actionGradientEnd,
        other.actionGradientEnd,
        t,
      )!,
      actionFg: Color.lerp(actionFg, other.actionFg, t)!,
      actionTonalBg: Color.lerp(actionTonalBg, other.actionTonalBg, t)!,
      actionTonalFg: Color.lerp(actionTonalFg, other.actionTonalFg, t)!,
      selectBg: Color.lerp(selectBg, other.selectBg, t)!,
      selectFg: Color.lerp(selectFg, other.selectFg, t)!,
      navActiveIcon: Color.lerp(navActiveIcon, other.navActiveIcon, t)!,
      glassFill: Color.lerp(glassFill, other.glassFill, t)!,
      glassSpecular: Color.lerp(glassSpecular, other.glassSpecular, t)!,
      ambientShadow: Color.lerp(ambientShadow, other.ambientShadow, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      live: Color.lerp(live, other.live, t)!,
      link: Color.lerp(link, other.link, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      shimmerBase: Color.lerp(shimmerBase, other.shimmerBase, t)!,
      shimmerHighlight: Color.lerp(
        shimmerHighlight,
        other.shimmerHighlight,
        t,
      )!,
    );
  }
}

extension KtuberThemeContext on BuildContext {
  KtuberPalette get palette => KtuberPalette.of(this);
}

abstract final class YtTheme {
  static const background = Color(0xff121215);
  static const elevated = Color(0xff1a1a1f);
  static const sheet = Color(0xeb18181e);
  static const pill = Color(0xff24242a);
  static const pressed = Color(0xff303038);
  static const primaryText = Color(0xfff2f2f5);
  static const secondaryText = Color(0xff9696a2);
  static const disabled = Color(0xff5e5e69);
  static const divider = Color(0x12f2f2f5);
  static const accent = Color(0xffe54b4b);
  static const lightAccent = Color(0xffd9383a);
  static const live = Color(0xffe54b4b);
  static const link = Color(0xff7ba8e8);

  static const sheetRadius = BorderRadius.vertical(top: Radius.circular(28));
  static const cardRadius = BorderRadius.all(Radius.circular(20));
  static const thumbRadius = BorderRadius.all(Radius.circular(14));
  static const smallThumbRadius = BorderRadius.all(Radius.circular(10));
  static const dialogRadius = BorderRadius.all(Radius.circular(24));

  static const posterFade = Duration(milliseconds: 100);
  static const dragReturn = Duration(milliseconds: 140);

  static const miniTitle = TextStyle(
    fontSize: 13.5,
    height: 1.28,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
  );
  static const miniAuthor = TextStyle(fontSize: 12, height: 1.28);
  static const navLabel = TextStyle(
    fontSize: 10.5,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
  );
  static const pageTitle = TextStyle(
    fontSize: 20,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.35,
  );
  static const sectionTitle = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.25,
  );

  static const systemBars = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarDividerColor: Colors.transparent,
  );

  static const lightBars = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.dark,
    systemNavigationBarDividerColor: Colors.transparent,
  );

  static SwitchThemeData _switchTheme(KtuberPalette p) => SwitchThemeData(
    thumbColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return p.inkDisabled;
      if (states.contains(WidgetState.selected)) return p.actionFg;
      return p.inkSecondary;
    }),
    trackColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.selected)) return p.actionBg;
      return p.surfaceTonal;
    }),
    trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    trackOutlineWidth: const WidgetStatePropertyAll(0),
  );

  static SliderThemeData _sliderTheme(KtuberPalette p) => SliderThemeData(
    activeTrackColor: p.actionBg,
    inactiveTrackColor: p.surfaceTonal,
    thumbColor: p.actionBg,
    overlayColor: p.actionBg.withValues(alpha: 0.16),
    trackHeight: 4,
  );

  static ProgressIndicatorThemeData _progressTheme(KtuberPalette p) =>
      ProgressIndicatorThemeData(
        color: p.actionBg,
        linearTrackColor: p.surfaceTonal,
        circularTrackColor: p.surfaceTonal,
        refreshBackgroundColor: p.surface,
      );

  static CheckboxThemeData _checkboxTheme(KtuberPalette p) => CheckboxThemeData(
    fillColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return p.surfaceTonal;
      if (states.contains(WidgetState.selected)) return p.actionBg;
      return Colors.transparent;
    }),
    checkColor: WidgetStatePropertyAll(p.actionFg),
    side: BorderSide(color: p.inkSecondary, width: 1.5),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
  );

  static RadioThemeData _radioTheme(KtuberPalette p) => RadioThemeData(
    fillColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return p.inkDisabled;
      if (states.contains(WidgetState.selected)) return p.actionBg;
      return p.inkSecondary;
    }),
  );

  static TextSelectionThemeData _selectionTheme(KtuberPalette p) =>
      TextSelectionThemeData(
        cursorColor: p.actionBg,
        selectionHandleColor: p.actionBg,
        selectionColor: p.actionBg.withValues(alpha: 0.26),
      );

  static OutlinedButtonThemeData _outlinedButtonTheme(KtuberPalette p) =>
      OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.inkPrimary,
          side: BorderSide(color: p.hairline),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      );

  static final light = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    scaffoldBackgroundColor: KtuberPalette.light.canvas,
    colorScheme: ColorScheme.light(
      primary: KtuberPalette.light.actionBg,
      onPrimary: KtuberPalette.light.actionFg,
      secondary: KtuberPalette.light.actionTonalFg,
      onSecondary: KtuberPalette.light.actionFg,
      secondaryContainer: KtuberPalette.light.actionTonalBg,
      onSecondaryContainer: KtuberPalette.light.actionTonalFg,
      tertiary: KtuberPalette.light.actionBg,
      onTertiary: KtuberPalette.light.actionFg,
      error: KtuberPalette.light.danger,
      onError: Colors.white,
      surface: KtuberPalette.light.surface,
      surfaceContainerLow: KtuberPalette.light.surfaceBottom,
      surfaceContainer: KtuberPalette.light.surfaceTonal,
      surfaceContainerHigh: KtuberPalette.light.surfacePressed,
      surfaceContainerHighest: KtuberPalette.light.surfacePressed,
      onSurface: KtuberPalette.light.inkPrimary,
      onSurfaceVariant: KtuberPalette.light.inkSecondary,
      outline: KtuberPalette.light.borderSubtle,
      outlineVariant: KtuberPalette.light.hairline,
    ),
    extensions: const [KtuberPalette.light],
    dividerColor: KtuberPalette.light.hairline,
    disabledColor: KtuberPalette.light.inkDisabled,
    splashFactory: InkRipple.splashFactory,
    splashColor: KtuberPalette.light.inkPrimary.withValues(alpha: 0.08),
    highlightColor: KtuberPalette.light.inkPrimary.withValues(alpha: 0.04),
    appBarTheme: AppBarThemeData(
      backgroundColor: KtuberPalette.light.canvas,
      foregroundColor: KtuberPalette.light.inkPrimary,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: lightBars,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        color: KtuberPalette.light.inkPrimary,
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.35,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: KtuberPalette.light.surface,
      selectedColor: KtuberPalette.light.selectBg,
      checkmarkColor: KtuberPalette.light.selectFg,
      side: BorderSide.none,
      shape: const StadiumBorder(),
      labelStyle: TextStyle(
        color: KtuberPalette.light.inkPrimary,
        fontWeight: FontWeight.w500,
        fontSize: 13.5,
      ),
      secondaryLabelStyle: TextStyle(
        color: KtuberPalette.light.selectFg,
        fontWeight: FontWeight.w600,
        fontSize: 13.5,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: KtuberPalette.light.sheet,
      modalBackgroundColor: KtuberPalette.light.sheet,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: KtuberPalette.light.dragHandle,
      dragHandleSize: const Size(36, 4),
      shape: const RoundedRectangleBorder(borderRadius: sheetRadius),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: KtuberPalette.light.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: dialogRadius),
      titleTextStyle: TextStyle(
        color: KtuberPalette.light.inkPrimary,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.25,
      ),
      contentTextStyle: TextStyle(
        color: KtuberPalette.light.inkSecondary,
        fontSize: 14,
        height: 1.4,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: KtuberPalette.light.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: KtuberPalette.light.actionBg,
      contentTextStyle: TextStyle(
        color: KtuberPalette.light.actionFg,
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
      ),
      actionTextColor: KtuberPalette.dark.actionBg,
    ),
    switchTheme: _switchTheme(KtuberPalette.light),
    sliderTheme: _sliderTheme(KtuberPalette.light),
    progressIndicatorTheme: _progressTheme(KtuberPalette.light),
    checkboxTheme: _checkboxTheme(KtuberPalette.light),
    radioTheme: _radioTheme(KtuberPalette.light),
    textSelectionTheme: _selectionTheme(KtuberPalette.light),
    outlinedButtonTheme: _outlinedButtonTheme(KtuberPalette.light),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: KtuberPalette.light.actionBg,
        foregroundColor: KtuberPalette.light.actionFg,
        disabledBackgroundColor: KtuberPalette.light.surfaceTonal,
        disabledForegroundColor: KtuberPalette.light.inkDisabled,
        elevation: 0,
        shadowColor: Colors.transparent,
        side: BorderSide.none,
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: KtuberPalette.light.actionBg,
        foregroundColor: KtuberPalette.light.actionFg,
        elevation: 0,
        shadowColor: Colors.transparent,
        side: BorderSide.none,
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: KtuberPalette.light.inkPrimary,
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      indicatorColor: KtuberPalette.light.inkPrimary,
      labelColor: KtuberPalette.light.inkPrimary,
      unselectedLabelColor: KtuberPalette.light.inkSecondary,
      dividerColor: KtuberPalette.light.hairline,
      labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      unselectedLabelStyle: const TextStyle(
        fontWeight: FontWeight.w500,
        fontSize: 14,
      ),
    ),
  );

  static final dark = _buildDark(KtuberPalette.dark);
  static final _oled = _buildDark(KtuberPalette.oled);

  static ThemeData darkTheme({bool oledTrueBlack = false}) =>
      oledTrueBlack ? _oled : dark;

  static ThemeData _buildDark(KtuberPalette p) => ThemeData(
    canvasColor: identical(p, KtuberPalette.oled) ? p.canvas : null,
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: p.canvas,
    colorScheme: ColorScheme.dark(
      primary: p.actionBg,
      onPrimary: p.actionFg,
      secondary: p.navActiveIcon,
      onSecondary: p.actionFg,
      secondaryContainer: p.actionTonalBg,
      onSecondaryContainer: p.actionTonalFg,
      tertiary: p.actionBg,
      onTertiary: p.actionFg,
      error: p.danger,
      onError: const Color(0xff1a0a0a),
      surface: p.surface,
      surfaceContainerLow: p.surfaceBottom,
      surfaceContainer: p.surfaceTonal,
      surfaceContainerHigh: p.surfacePressed,
      surfaceContainerHighest: p.surfacePressed,
      onSurface: p.inkPrimary,
      onSurfaceVariant: p.inkSecondary,
      outline: p.borderSubtle,
      outlineVariant: p.hairline,
    ),
    extensions: [p],
    dividerColor: p.hairline,
    disabledColor: p.inkDisabled,
    splashFactory: InkRipple.splashFactory,
    splashColor: p.inkPrimary.withValues(alpha: 0.08),
    highlightColor: p.inkPrimary.withValues(alpha: 0.04),
    appBarTheme: AppBarThemeData(
      backgroundColor: p.canvas,
      foregroundColor: p.inkPrimary,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: systemBars,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        color: p.inkPrimary,
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.35,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: p.surfaceTonal,
      selectedColor: p.selectBg,
      checkmarkColor: p.selectFg,
      side: BorderSide.none,
      shape: const StadiumBorder(),
      labelStyle: TextStyle(
        color: p.inkPrimary,
        fontWeight: FontWeight.w500,
        fontSize: 13.5,
      ),
      secondaryLabelStyle: TextStyle(
        color: p.selectFg,
        fontWeight: FontWeight.w600,
        fontSize: 13.5,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.sheet,
      modalBackgroundColor: p.sheet,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: p.dragHandle,
      dragHandleSize: const Size(36, 4),
      shape: const RoundedRectangleBorder(borderRadius: sheetRadius),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: dialogRadius),
      titleTextStyle: TextStyle(
        color: p.inkPrimary,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.25,
      ),
      contentTextStyle: TextStyle(
        color: p.inkSecondary,
        fontSize: 14,
        height: 1.4,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.surfaceTonal,
      contentTextStyle: TextStyle(
        color: p.inkPrimary,
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
      ),
      actionTextColor: p.actionBg,
    ),
    switchTheme: _switchTheme(p),
    sliderTheme: _sliderTheme(p),
    progressIndicatorTheme: _progressTheme(p),
    checkboxTheme: _checkboxTheme(p),
    radioTheme: _radioTheme(p),
    textSelectionTheme: _selectionTheme(p),
    outlinedButtonTheme: _outlinedButtonTheme(p),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.actionBg,
        foregroundColor: p.actionFg,
        disabledBackgroundColor: p.surfaceTonal,
        disabledForegroundColor: p.inkDisabled,
        elevation: 0,
        shadowColor: Colors.transparent,
        side: BorderSide.none,
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: p.actionBg,
        foregroundColor: p.actionFg,
        elevation: 0,
        shadowColor: Colors.transparent,
        side: BorderSide.none,
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.inkPrimary,
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      indicatorColor: p.navActiveIcon,
      labelColor: p.inkPrimary,
      unselectedLabelColor: p.inkSecondary,
      dividerColor: p.hairline,
      labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      unselectedLabelStyle: const TextStyle(
        fontWeight: FontWeight.w500,
        fontSize: 14,
      ),
    ),
  );
}
