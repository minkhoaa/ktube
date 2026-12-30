import 'dart:ui';

import 'package:flutter/material.dart';
import 'ktuber_icons.dart';
import 'yt_theme.dart';

class KtuberSpecularRimPainter extends CustomPainter {
  const KtuberSpecularRimPainter({
    required this.borderRadius,
    required this.highlightColor,
    this.strokeWidth = 0.8,
  });

  final BorderRadius borderRadius;
  final Color highlightColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || highlightColor.a == 0) return;
    final rect = Offset.zero & size;
    final rrect = borderRadius.toRRect(rect).deflate(strokeWidth / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.14, 0.32],
        colors: [
          highlightColor,
          highlightColor.withValues(alpha: highlightColor.a * 0.25),
          Colors.transparent,
        ],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant KtuberSpecularRimPainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.highlightColor != highlightColor ||
      oldDelegate.strokeWidth != strokeWidth;
}

class KtuberLiquidGlass extends StatelessWidget {
  const KtuberLiquidGlass({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.blurSigma = 20,
    this.tintColor,
    this.specularColor,
    this.padding = EdgeInsets.zero,
    this.shadows,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double blurSigma;
  final Color? tintColor;
  final Color? specularColor;
  final EdgeInsetsGeometry padding;
  final List<BoxShadow>? shadows;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final baseTint = tintColor ?? p.glassFill;
    final specular = specularColor ?? p.glassSpecular;
    final effectiveSigma = MediaQuery.disableAnimationsOf(context)
        ? 0.0
        : blurSigma;
    final topAlpha = effectiveSigma == 0
        ? 0.94
        : (baseTint.a * 1.08).clamp(0.0, 1.0);
    final bottomAlpha = effectiveSigma == 0
        ? 0.90
        : (baseTint.a * 0.90).clamp(0.0, 1.0);

    final inner = CustomPaint(
      foregroundPainter: KtuberSpecularRimPainter(
        borderRadius: borderRadius,
        highlightColor: specular,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              baseTint.withValues(alpha: topAlpha),
              baseTint.withValues(alpha: bottomAlpha),
            ],
          ),
        ),
        child: Padding(padding: padding, child: child),
      ),
    );

    final clipped = ClipRRect(
      borderRadius: borderRadius,
      child: effectiveSigma > 0
          ? BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: effectiveSigma,
                sigmaY: effectiveSigma,
              ),
              child: inner,
            )
          : inner,
    );

    if (shadows == null || shadows!.isEmpty) return clipped;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: shadows,
      ),
      child: clipped,
    );
  }
}

class _FlutedGlassPainter extends CustomPainter {
  const _FlutedGlassPainter({
    required this.brightness,
    required this.accentColor,
  });

  final Brightness brightness;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final isDark = brightness == Brightness.dark;

    if (isDark) {
      final limeGlow = Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.82, -0.55),
          radius: 0.92,
          colors: [
            accentColor.withValues(alpha: 0.24),
            accentColor.withValues(alpha: 0.08),
            Colors.transparent,
          ],
        ).createShader(rect);
      canvas.drawRect(rect, limeGlow);
    }

    const fluteWidth = 10.0;
    final fluteRegionWidth = size.width * 0.56;
    for (double x = 0; x < fluteRegionWidth; x += fluteWidth) {
      final fade = (1.0 - (x / fluteRegionWidth)).clamp(0.0, 1.0);
      final smoothFade = fade * fade;
      final fluteRect = Rect.fromLTWH(x, 0, fluteWidth, size.height);
      final flutePaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          stops: const [0.0, 0.25, 0.6, 1.0],
          colors: isDark
              ? [
                  Colors.white.withValues(alpha: 0.07 * smoothFade),
                  Colors.white.withValues(alpha: 0.02 * smoothFade),
                  Colors.black.withValues(alpha: 0.14 * smoothFade),
                  Colors.transparent,
                ]
              : [
                  Colors.black.withValues(alpha: 0.025 * smoothFade),
                  Colors.transparent,
                  Colors.white.withValues(alpha: 0.45 * smoothFade),
                  Colors.transparent,
                ],
        ).createShader(fluteRect);
      canvas.drawRect(fluteRect, flutePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _FlutedGlassPainter oldDelegate) =>
      oldDelegate.brightness != brightness ||
      oldDelegate.accentColor != accentColor;
}

class KtuberHeroCard extends StatelessWidget {
  const KtuberHeroCard({
    super.key,
    required this.child,
    this.margin = const EdgeInsets.fromLTRB(16, 4, 16, 10),
    this.padding = const EdgeInsets.all(16),
    this.radius = YtTheme.cardRadius,
    this.flutedAmbient = true,
  });

  final Widget child;
  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry padding;
  final BorderRadius radius;
  final bool flutedAmbient;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    return Padding(
      padding: margin,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: p.ambientShadow,
              blurRadius: isLight ? 18 : 22,
              offset: Offset(0, isLight ? 5 : 8),
            ),
          ],
        ),
        child: Material(
          color: p.surface,
          shape: RoundedRectangleBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: flutedAmbient
                  ? _FlutedGlassPainter(
                      brightness: brightness,
                      accentColor: p.actionBg,
                    )
                  : null,
              foregroundPainter: KtuberSpecularRimPainter(
                borderRadius: radius,
                highlightColor: isLight ? p.borderSubtle : p.glassSpecular,
                strokeWidth: 0.85,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      p.surfaceTop.withValues(
                        alpha: flutedAmbient && !isLight ? 0.25 : 1.0,
                      ),
                      p.surfaceBottom.withValues(
                        alpha: flutedAmbient && !isLight ? 0.55 : 1.0,
                      ),
                    ],
                  ),
                ),
                child: Padding(padding: padding, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class KtuberBottomSheetFrame extends StatelessWidget {
  const KtuberBottomSheetFrame({
    super.key,
    required this.child,
    this.title,
    this.subtitle,
    this.centerTitle = false,
    this.showClose = false,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final String? title;
  final String? subtitle;
  final bool centerTitle;
  final bool showClose;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final isLight = Theme.of(context).brightness == Brightness.light;
    final material = Material(
      color: disableAnim ? p.surface : p.sheet,
      shape: const RoundedRectangleBorder(borderRadius: YtTheme.sheetRadius),
      clipBehavior: Clip.antiAlias,
      child: CustomPaint(
        foregroundPainter: KtuberSpecularRimPainter(
          borderRadius: YtTheme.sheetRadius,
          highlightColor: isLight ? p.borderSubtle : p.glassSpecular,
          strokeWidth: 0.9,
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: padding,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(top: 10, bottom: 6),
                    decoration: BoxDecoration(
                      color: p.dragHandle,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                if (title != null)
                  Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(
                      centerTitle && showClose ? 8 : 20,
                      4,
                      showClose ? 8 : 20,
                      subtitle == null ? 10 : 4,
                    ),
                    child: Row(
                      children: [
                        if (centerTitle && showClose) const SizedBox(width: 48),
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              title!,
                              textAlign: centerTitle
                                  ? TextAlign.center
                                  : TextAlign.start,
                              style: TextStyle(
                                color: p.inkPrimary,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.25,
                              ),
                            ),
                          ),
                        ),
                        if (showClose)
                          IconButton(
                            tooltip: 'Đóng',
                            onPressed: () => Navigator.maybePop(context),
                            icon: Icon(
                              KtuberIcons.close,
                              size: 20,
                              color: p.inkPrimary,
                            ),
                          ),
                      ],
                    ),
                  ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                    child: Text(
                      subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: centerTitle
                          ? TextAlign.center
                          : TextAlign.start,
                      style: TextStyle(color: p.inkSecondary, fontSize: 13),
                    ),
                  ),
                Flexible(child: child),
              ],
            ),
          ),
        ),
      ),
    );

    if (disableAnim) return material;
    return ClipRRect(
      borderRadius: YtTheme.sheetRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: material,
      ),
    );
  }
}

class KtuberGroupedCard extends StatelessWidget {
  const KtuberGroupedCard({
    super.key,
    required this.children,
    this.margin = const EdgeInsets.symmetric(horizontal: 16),
    this.padding = EdgeInsets.zero,
    this.radius = YtTheme.cardRadius,
    this.showDividers = true,
    this.dividerIndent = 56,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry padding;
  final BorderRadius radius;
  final bool showDividers;
  final double dividerIndent;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isLight = Theme.of(context).brightness == Brightness.light;
    return Padding(
      padding: margin,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: p.ambientShadow,
              blurRadius: isLight ? 16 : 18,
              offset: Offset(0, isLight ? 4 : 6),
            ),
          ],
        ),
        child: Material(
          color: p.surface,
          shape: RoundedRectangleBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          child: CustomPaint(
            foregroundPainter: KtuberSpecularRimPainter(
              borderRadius: radius,
              highlightColor: isLight
                  ? p.borderSubtle
                  : p.glassSpecular.withValues(alpha: 0.14),
              strokeWidth: 0.75,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: p.surfaceGradient),
              child: Padding(
                padding: padding,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < children.length; i++) ...[
                      if (i > 0 && showDividers)
                        Divider(
                          height: 1,
                          thickness: 0.5,
                          indent: dividerIndent,
                          endIndent: 16,
                          color: p.hairline,
                        ),
                      children[i],
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class KtuberGroupLabel extends StatelessWidget {
  const KtuberGroupLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      child: Text(
        text,
        style: TextStyle(
          color: p.inkSecondary,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
        ),
      ),
    );
  }
}

class KtuberMediaBadge extends StatelessWidget {
  const KtuberMediaBadge({
    super.key,
    required this.label,
    this.icon,
    this.isLive = false,
    this.highlighted = false,
  });

  final String label;
  final IconData? icon;
  final bool isLive;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final radius = BorderRadius.circular(8);
    final bg = isLive
        ? p.live.withValues(alpha: 0.92)
        : highlighted
        ? p.actionBg
        : const Color(0xb5121216);
    final fg = highlighted && !isLive ? p.actionFg : Colors.white;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: radius,
        boxShadow: highlighted
            ? const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 6,
                  offset: Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isLive) ...[
            const Icon(KtuberIcons.dot, size: 6, color: Colors.white),
            const SizedBox(width: 4),
          ] else if (icon != null) ...[
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class KtuberChoicePill extends StatelessWidget {
  const KtuberChoicePill({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.enabled = true,
  });

  final String label;
  final bool selected;
  final VoidCallback? onSelected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isActive = enabled && onSelected != null;
    final pillRadius = BorderRadius.circular(999);
    final fg = !isActive
        ? (selected ? p.inkSecondary : p.inkDisabled)
        : (selected ? p.selectFg : p.inkPrimary);

    return Semantics(
      selected: selected,
      button: true,
      enabled: isActive,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: isActive ? onSelected : null,
          borderRadius: pillRadius,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Center(
              widthFactor: 1,
              child: AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                decoration: BoxDecoration(
                  borderRadius: pillRadius,
                  color: !isActive ? p.surfaceTonal : null,
                  gradient: !isActive
                      ? null
                      : selected
                      ? p.primaryActionGradient
                      : LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: isDark
                              ? [p.surfaceTonal, p.surface]
                              : [p.surfaceTop, p.surfaceBottom],
                        ),
                  boxShadow: !isActive
                      ? const []
                      : selected
                      ? [
                          BoxShadow(
                            color: isDark
                                ? p.selectBg.withValues(alpha: 0.22)
                                : p.ambientShadow,
                            blurRadius: 12,
                            offset: const Offset(0, 3),
                          ),
                        ]
                      : isDark
                      ? const []
                      : [
                          BoxShadow(
                            color: p.ambientShadow,
                            blurRadius: 10,
                            offset: const Offset(0, 2),
                          ),
                        ],
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 8,
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontWeight: selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                      fontSize: 13.5,
                      color: fg,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum KtuberPillStyle { primary, elevated, tonal }

class KtuberPillButton extends StatefulWidget {
  const KtuberPillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.variant = KtuberPillStyle.primary,
    this.expand = false,
    this.minHeight = 48,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
  });

  final String label;
  final VoidCallback? onPressed;
  final Widget? icon;
  final KtuberPillStyle variant;
  final bool expand;
  final double minHeight;
  final EdgeInsetsGeometry padding;

  @override
  State<KtuberPillButton> createState() => _KtuberPillButtonState();
}

class _KtuberPillButtonState extends State<KtuberPillButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final enabled = widget.onPressed != null;
    final radius = BorderRadius.circular(999);

    final Gradient? gradient = !enabled
        ? null
        : switch (widget.variant) {
            KtuberPillStyle.primary => p.primaryActionGradient,
            KtuberPillStyle.elevated => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? [p.surfaceTonal, p.surface]
                  : [p.surfaceTop, p.surfaceBottom],
            ),
            KtuberPillStyle.tonal => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? [p.surfaceTonal, p.surface]
                  : [p.surfaceTonal, p.surfacePressed],
            ),
          };

    final Color fg = !enabled
        ? p.inkDisabled
        : switch (widget.variant) {
            KtuberPillStyle.primary => p.actionFg,
            KtuberPillStyle.elevated => p.inkPrimary,
            KtuberPillStyle.tonal => p.inkPrimary,
          };

    final List<BoxShadow> shadows = !enabled
        ? const []
        : switch (widget.variant) {
            KtuberPillStyle.primary => [
              BoxShadow(
                color: isDark
                    ? p.actionBg.withValues(alpha: 0.24)
                    : p.ambientShadow,
                blurRadius: 16,
                offset: const Offset(0, 5),
              ),
            ],
            KtuberPillStyle.elevated => [
              BoxShadow(
                color: p.ambientShadow,
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
            KtuberPillStyle.tonal => const [],
          };

    final Color specular = !enabled
        ? Colors.transparent
        : switch (widget.variant) {
            KtuberPillStyle.primary =>
              isDark
                  ? p.actionGradientStart.withValues(alpha: 0.42)
                  : p.glassSpecular.withValues(alpha: 0.24),
            KtuberPillStyle.elevated =>
              isDark ? p.glassSpecular : p.borderSubtle,
            KtuberPillStyle.tonal =>
              isDark
                  ? p.glassSpecular.withValues(alpha: 0.55)
                  : Colors.transparent,
          };

    final core = AnimatedScale(
      scale: _pressed && enabled ? 0.97 : 1.0,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 110),
      curve: Curves.easeOutCubic,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          color: enabled ? null : p.surfaceTonal,
          gradient: gradient,
          boxShadow: shadows,
        ),
        child: CustomPaint(
          foregroundPainter: KtuberSpecularRimPainter(
            borderRadius: radius,
            highlightColor: specular,
            strokeWidth: 0.85,
          ),
          child: Material(
            color: Colors.transparent,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onPressed,
              onHighlightChanged: (v) {
                if (mounted && _pressed != v) setState(() => _pressed = v);
              },
              customBorder: const StadiumBorder(),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: widget.expand ? double.infinity : 48,
                  minHeight: widget.minHeight,
                ),
                child: Padding(
                  padding: widget.padding,
                  child: IconTheme.merge(
                    data: IconThemeData(color: fg, size: 18),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(
                        color: fg,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.1,
                      ),
                      child: Row(
                        mainAxisSize: widget.expand
                            ? MainAxisSize.max
                            : MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (widget.icon != null) ...[
                            widget.icon!,
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: Text(
                              widget.label,
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      enabled: enabled,
      child: widget.expand ? SizedBox(width: double.infinity, child: core) : core,
    );
  }
}
