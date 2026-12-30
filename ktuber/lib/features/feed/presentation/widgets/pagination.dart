import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/yt_theme.dart';

class PageScroll extends StatelessWidget {
  const PageScroll({super.key, required this.onMore, required this.child});
  final VoidCallback? onMore;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: (n) {
          final m = n.metrics;
          if (onMore == null ||
              n.depth != 0 ||
              m.axis != Axis.vertical ||
              m.maxScrollExtent <= 0) {
            return false;
          }
          final threshold = math.min(1200.0, m.maxScrollExtent * 0.25);
          final nearBottom = m.extentAfter <= threshold;
          final shouldLoadMore = switch (n) {
            ScrollUpdateNotification() =>
              (n.scrollDelta ?? 0) > 0 || m.extentAfter <= 600.0,
            OverscrollNotification() => n.overscroll > 0,
            ScrollEndNotification() => true,
            _ => false,
          };
          if (nearBottom && shouldLoadMore) onMore?.call();
          return false;
        },
        child: child,
      );
}

class PageFooter extends StatelessWidget {
  const PageFooter({
    super.key,
    required this.loading,
    required this.onMore,
    this.error,
  });
  final bool loading;
  final VoidCallback onMore;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: loading
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: p.actionBg,
                ),
              ),
            )
          : TextButton.icon(
              onPressed: onMore,
              icon: Icon(
                error == null ? KtuberIcons.chevronDown : KtuberIcons.refresh,
                size: 18,
              ),
              label: Text(error == null ? 'Tải thêm' : 'Thử lại'),
            ),
    );
  }
}
