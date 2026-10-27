import 'package:flutter/material.dart';
import '../../../../core/innertube/models/caption_track.dart';

class CaptionOverlay extends StatelessWidget {
  final Duration position;
  final List<CaptionLine> lines;
  const CaptionOverlay({
    super.key,
    required this.position,
    required this.lines,
  });

  CaptionLine? activeLine(Duration position) {
    for (final line in lines) {
      if (position >= line.start && position < line.start + line.duration)
        return line;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final line = activeLine(position);
    if (line == null) return const SizedBox.shrink();
    return Positioned(
      left: 16,
      right: 16,
      bottom: 54,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.75),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              line.text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
