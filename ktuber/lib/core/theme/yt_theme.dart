import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

abstract final class YtTheme {
  static const background = Color(0xff0f0f0f);
  static const elevated = Color(0xff212121);
  static const pill = Color(0xff272727);
  static const pressed = Color(0xff3a3a3a);
  static const primaryText = Color(0xfff1f1f1);
  static const secondaryText = Color(0xffaaaaaa);
  static const disabled = Color(0xff717171);
  static const divider = Color(0x14ffffff);
  static const accent = Color(0xffff0033);
  static const live = Color(0xffcc0000);
  static const link = Color(0xff3ea6ff);
  static const sheetRadius = BorderRadius.vertical(top: Radius.circular(16));
  static const posterFade = Duration(milliseconds: 100);
  static const dragReturn = Duration(milliseconds: 140);
  static const miniTitle = TextStyle(
    color: primaryText,
    fontSize: 13.5,
    height: 1.2,
    fontWeight: FontWeight.w500,
  );
  static const miniAuthor = TextStyle(
    color: secondaryText,
    fontSize: 12,
    height: 1.2,
  );
  static const navLabel = TextStyle(
    fontSize: 10.5,
    fontWeight: FontWeight.w500,
  );
  static const systemBars = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarDividerColor: Colors.transparent,
  );

  static final dark = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: background,
    colorScheme: const ColorScheme.dark(
      primary: accent,
      secondary: link,
      surface: elevated,
      onSurface: primaryText,
      onSurfaceVariant: secondaryText,
    ),
    dividerColor: divider,
    disabledColor: disabled,
    splashFactory: InkRipple.splashFactory,
    splashColor: const Color(0x1fffffff),
    highlightColor: const Color(0x0fffffff),
    appBarTheme: const AppBarThemeData(
      backgroundColor: background,
      foregroundColor: primaryText,
      systemOverlayStyle: systemBars,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: elevated,
      modalBackgroundColor: elevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: sheetRadius),
    ),
  );
}
