import 'package:flutter/material.dart';
import '../../../../core/innertube/models/caption_track.dart';

class CaptionOverlay extends StatelessWidget {
  final bool controlsVisible;
  final Duration position;
  final List<CaptionLine> lines;
  const CaptionOverlay({
    super.key,
    this.controlsVisible = true,
    required this.position,
    required this.lines,
  });

  CaptionLine? activeLine(Duration position) {
    for (final line in lines) {
      if (position >= line.start && position < line.start + line.duration) {
        return line;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final line = activeLine(position);
    if (line == null) return const SizedBox.shrink();
    final insets = MediaQuery.paddingOf(context);
    // Keep the full cue within the space between transport and the
    // timer/seek row. Restore the normal caption size as controls fade.
    final timer = MediaQuery.textScalerOf(context).scale(12) * 1.15;
    return IgnorePointer(
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: EdgeInsets.fromLTRB(
          16 + insets.left,
          0,
          16 + insets.right,
          (controlsVisible ? 40 + timer : 12) + insets.bottom,
        ),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: LayoutBuilder(
            builder: (context, bounds) => FittedBox(
              fit: BoxFit.scaleDown,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: bounds.maxWidth),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    line.text,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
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
