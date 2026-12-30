import 'package:flutter/material.dart';
import '../../../../core/theme/yt_theme.dart';

class FeedSkeleton extends StatefulWidget {
  const FeedSkeleton({super.key});

  @override
  State<FeedSkeleton> createState() => _FeedSkeletonState();
}

class _FeedSkeletonState extends State<FeedSkeleton>
    with SingleTickerProviderStateMixin {
  late final _phase = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1450),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _phase.stop();
      _phase.value = 0;
    } else if (!_phase.isAnimating) {
      _phase.repeat();
    }
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      container: true,
      label: 'Đang tải video',
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _FeedPainter(
            _phase,
            baseColor: p.shimmerBase,
            highlightColor: p.shimmerHighlight,
          ),
        ),
      ),
    );
  }
}

class _FeedPainter extends CustomPainter {
  _FeedPainter(
    this.phase, {
    required this.baseColor,
    required this.highlightColor,
  }) : super(repaint: phase);

  final Animation<double> phase;
  final Color baseColor;
  final Color highlightColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width;
    final thumbWidth = (w - 24).clamp(0.0, double.infinity);
    final height = thumbWidth * 9 / 16;
    final x = (2 * phase.value - 1) * w;
    final brush = Paint()
      ..shader = LinearGradient(
        colors: [baseColor, highlightColor, baseColor],
      ).createShader(Rect.fromLTWH(x, 0, w, size.height));
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (double y = 6; y < size.height; y += height + 88) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(12, y, thumbWidth, height),
          const Radius.circular(14),
        ),
        brush,
      );
      final line = y + height + 10;
      canvas.drawCircle(Offset(32, line + 18), 18, brush);
      if (w <= 120) continue;
      for (final (i, factor) in const [1.0, .72, .45].indexed) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(62, line + 20 * i, (w - 120) * factor, 12),
            const Radius.circular(4),
          ),
          brush,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FeedPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.baseColor != baseColor ||
      oldDelegate.highlightColor != highlightColor;
}
