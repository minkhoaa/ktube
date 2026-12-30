import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

class StoryboardLevel {
  final int levelIndex;
  final String baseUrl;
  final int frameWidth;
  final int frameHeight;
  final int totalFrames;
  final int cols;
  final int rows;
  final int intervalMs;
  final String nameTemplate;
  final String sigh;

  const StoryboardLevel({
    required this.levelIndex,
    required this.baseUrl,
    required this.frameWidth,
    required this.frameHeight,
    required this.totalFrames,
    required this.cols,
    required this.rows,
    required this.intervalMs,
    required this.nameTemplate,
    required this.sigh,
  });

  int get framesPerSheet => cols * rows;

  StoryboardFrame? frameAt(Duration position, {Duration? totalDuration}) {
    if (frameWidth <= 0 ||
        frameHeight <= 0 ||
        cols <= 0 ||
        rows <= 0 ||
        totalFrames <= 0) {
      return null;
    }
    final posMs = position.inMilliseconds.clamp(0, 1 << 50);
    int frameIndex;
    if (intervalMs > 0) {
      frameIndex = posMs ~/ intervalMs;
    } else if (totalDuration != null && totalDuration.inMilliseconds > 0) {
      final frac = (posMs / totalDuration.inMilliseconds).clamp(0.0, 1.0);
      frameIndex = (frac * (totalFrames - 1)).round();
    } else {
      frameIndex = 0;
    }
    frameIndex = frameIndex.clamp(0, totalFrames - 1);

    final perSheet = framesPerSheet;
    final sheetIndex = frameIndex ~/ perSheet;
    final indexInSheet = frameIndex % perSheet;
    final row = indexInSheet ~/ cols;
    final col = indexInSheet % cols;

    final sheetName = nameTemplate.replaceAll(r'$M', '$sheetIndex');
    var url = baseUrl
        .replaceAll(r'$L', '$levelIndex')
        .replaceAll(r'$N', sheetName);
    final parsed = Uri.tryParse(url);
    if (parsed == null ||
        (parsed.scheme != 'https' && parsed.scheme != 'http') ||
        parsed.host.isEmpty) {
      return null;
    }
    if (sigh.isNotEmpty && !parsed.queryParameters.containsKey('sigh')) {
      url = parsed
          .replace(queryParameters: {...parsed.queryParameters, 'sigh': sigh})
          .toString();
    }
    return StoryboardFrame(
      sheetUrl: url,
      col: col,
      row: row,
      cols: cols,
      rows: rows,
      frameWidth: frameWidth,
      frameHeight: frameHeight,
    );
  }
}

class StoryboardFrame {
  final String sheetUrl;
  final int col;
  final int row;
  final int cols;
  final int rows;
  final int frameWidth;
  final int frameHeight;

  const StoryboardFrame({
    required this.sheetUrl,
    required this.col,
    required this.row,
    required this.cols,
    required this.rows,
    required this.frameWidth,
    required this.frameHeight,
  });

  double get aspectRatio => frameHeight > 0 ? frameWidth / frameHeight : 16 / 9;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StoryboardFrame &&
          sheetUrl == other.sheetUrl &&
          col == other.col &&
          row == other.row &&
          frameWidth == other.frameWidth &&
          frameHeight == other.frameHeight;

  @override
  int get hashCode => Object.hash(sheetUrl, col, row, frameWidth, frameHeight);
}

class StoryboardSpec {
  final String rawSpec;
  final List<StoryboardLevel> levels;

  const StoryboardSpec({required this.rawSpec, required this.levels});

  static StoryboardSpec? tryParse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parts = raw.trim().split('|');
    if (parts.length < 2) return null;
    final baseUrl = parts.first.trim();
    if (!baseUrl.startsWith('http://') && !baseUrl.startsWith('https://')) {
      return null;
    }

    final levels = <StoryboardLevel>[];
    for (var i = 1; i < parts.length; i++) {
      final fields = parts[i].split('#');
      if (fields.length < 8) continue;
      final width = int.tryParse(fields[0]);
      final height = int.tryParse(fields[1]);
      final count = int.tryParse(fields[2]);
      final cols = int.tryParse(fields[3]);
      final rows = int.tryParse(fields[4]);
      final intervalMs = int.tryParse(fields[5]);
      final nameTemplate = fields[6].trim();
      final sigh = fields[7].trim();
      if (width == null ||
          height == null ||
          count == null ||
          cols == null ||
          rows == null ||
          intervalMs == null ||
          width <= 0 ||
          height <= 0 ||
          count <= 0 ||
          cols <= 0 ||
          rows <= 0 ||
          nameTemplate.isEmpty) {
        continue;
      }
      levels.add(
        StoryboardLevel(
          levelIndex: i - 1,
          baseUrl: baseUrl,
          frameWidth: width,
          frameHeight: height,
          totalFrames: count,
          cols: cols,
          rows: rows,
          intervalMs: intervalMs,
          nameTemplate: nameTemplate,
          sigh: sigh,
        ),
      );
    }
    if (levels.isEmpty) return null;
    return StoryboardSpec(rawSpec: raw, levels: List.unmodifiable(levels));
  }

  StoryboardLevel get preferredLevel {
    StoryboardLevel? ideal;
    for (final level in levels) {
      if (level.frameWidth >= 120 && level.frameWidth <= 320) {
        if (ideal == null || level.frameWidth > ideal.frameWidth) {
          ideal = level;
        }
      }
    }
    if (ideal != null) return ideal;
    return levels.reduce((a, b) => a.frameWidth >= b.frameWidth ? a : b);
  }

  StoryboardFrame? frameAt(Duration position, {Duration? totalDuration}) =>
      preferredLevel.frameAt(position, totalDuration: totalDuration);
}

class StoryboardPreviewTile extends StatefulWidget {
  final StoryboardFrame frame;
  final double width;
  final ImageProvider<Object>? imageProviderOverride;

  const StoryboardPreviewTile({
    super.key,
    required this.frame,
    this.width = 160,
    this.imageProviderOverride,
  });

  @override
  State<StoryboardPreviewTile> createState() => _StoryboardPreviewTileState();
}

class _StoryboardPreviewTileState extends State<StoryboardPreviewTile> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageInfo? _info;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveSpriteSheetImage();
  }

  @override
  void didUpdateWidget(covariant StoryboardPreviewTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.frame.sheetUrl != widget.frame.sheetUrl ||
        oldWidget.imageProviderOverride != widget.imageProviderOverride) {
      _resolveSpriteSheetImage();
    }
  }

  void _resolveSpriteSheetImage() {
    final url = widget.frame.sheetUrl;
    _detachImageStream();
    final provider =
        widget.imageProviderOverride ?? CachedNetworkImageProvider(url);
    final stream = provider.resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!mounted || _listener != listener) {
          info.dispose();
          return;
        }
        setState(() => _replaceImage(info));
      },
      onError: (_, _) {
        if (!mounted || _listener != listener) return;
        setState(() => _replaceImage(null));
      },
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  void _replaceImage(ImageInfo? next) {
    _info?.dispose();
    _info = next;
  }

  void _detachImageStream() {
    _replaceImage(null);
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    _stream = null;
    _listener = null;
  }

  @override
  void dispose() {
    _detachImageStream();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _info?.image;
    if (image == null) return const SizedBox.shrink();
    final ratio = widget.frame.aspectRatio.clamp(0.5, 2.5);
    final height = (widget.width / ratio).clamp(56.0, 120.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        key: const ValueKey('storyboard_preview_tile'),
        width: widget.width,
        height: height,
        child: CustomPaint(
          painter: _SpriteFramePainter(image: image, frame: widget.frame),
        ),
      ),
    );
  }
}

class _SpriteFramePainter extends CustomPainter {
  final ui.Image image;
  final StoryboardFrame frame;

  const _SpriteFramePainter({required this.image, required this.frame});

  @override
  void paint(Canvas canvas, Size size) {
    final imgW = image.width.toDouble();
    final imgH = image.height.toDouble();
    if (imgW <= 0 || imgH <= 0) return;
    final srcW = math.min(frame.frameWidth.toDouble(), imgW);
    final srcH = math.min(frame.frameHeight.toDouble(), imgH);
    final maxLeft = math.max(0.0, imgW - srcW);
    final maxTop = math.max(0.0, imgH - srcH);
    final left = (frame.col * frame.frameWidth.toDouble()).clamp(0.0, maxLeft);
    final top = (frame.row * frame.frameHeight.toDouble()).clamp(0.0, maxTop);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(left, top, srcW, srcH),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(covariant _SpriteFramePainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.frame != frame;
}
