import 'package:flutter/material.dart';
import '../../../../core/innertube/models/caption_track.dart';

class CaptionOverlay extends StatelessWidget {
  final bool controlsVisible;
  final double captionFontScale;
  final double captionBgOpacity;
  final Duration position;
  final List<CaptionLine> lines;
  final List<CaptionLine> secondaryLines;
  const CaptionOverlay({
    super.key,
    this.controlsVisible = true,
    this.captionFontScale = 1,
    this.captionBgOpacity = .75,
    required this.position,
    required this.lines,
    this.secondaryLines = const [],
  });

  CaptionLine? activeLine(Duration position) =>
      findActiveCaption(lines, position);

  @override
  Widget build(BuildContext context) {
    final line = activeLine(position);
    final secondary = findActiveCaption(secondaryLines, position);
    if (line == null && secondary == null) return const SizedBox.shrink();
    final insets = MediaQuery.paddingOf(context);
    final timer = MediaQuery.textScalerOf(context).scale(12) * 1.15;
    return IgnorePointer(
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: EdgeInsets.fromLTRB(
          16 + insets.left,
          0,
          16 + insets.right,
          (controlsVisible ? 56 + timer : 12) + insets.bottom,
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
                    color: Colors.black.withValues(alpha: captionBgOpacity),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (line != null)
                        Text(
                          line.text,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15 * captionFontScale,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      if (secondary != null)
                        Text(
                          secondary.text,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: .85),
                            fontSize: 13 * captionFontScale,
                            height: 1.2,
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
    );
  }
}
