import 'package:flutter/material.dart';

/// One paint-only shimmer for the viewport; no timers per card, image requests,
/// frame-by-frame widget rebuilds or per-frame offscreen shader masks.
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
    return Semantics(
      container: true,
      label: 'Đang tải video',
      child: RepaintBoundary(
        child: CustomPaint(size: Size.infinite, painter: _FeedPainter(_phase)),
      ),
    );
  }
}

class _FeedPainter extends CustomPainter {
  _FeedPainter(this.phase) : super(repaint: phase);

  final Animation<double> phase;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width;
    final height = w * 9 / 16;
    final x = (2 * phase.value - 1) * w;
    final brush = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF1C1C1C), Color(0xFF2A2A2A), Color(0xFF1C1C1C)],
      ).createShader(Rect.fromLTWH(x, 0, w, size.height));
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (double y = 0; y < size.height; y += height + 88) {
      canvas.drawRect(Rect.fromLTWH(0, y, w, height), brush);
      final line = y + height + 12;
      canvas.drawCircle(Offset(30, line + 18), 18, brush);
      if (w <= 120) continue;
      for (final (i, factor) in const [1.0, .72, .45].indexed) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(60, line + 20 * i, (w - 120) * factor, 12),
            const Radius.circular(4),
          ),
          brush,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FeedPainter oldDelegate) => oldDelegate.phase != phase;
}
