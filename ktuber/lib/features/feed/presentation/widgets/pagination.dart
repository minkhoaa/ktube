import 'package:flutter/material.dart';

class PageScroll extends StatelessWidget {
  const PageScroll({super.key, required this.onMore, required this.child});
  final VoidCallback? onMore;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) {
          final m = n.metrics;
          if (n.depth == 0 &&
              m.axis == Axis.vertical &&
              (n.scrollDelta ?? 0) > 0 &&
              m.pixels >= .8 * m.maxScrollExtent) {
            onMore?.call();
          }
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
  Widget build(BuildContext context) => Center(
    child: loading
        ? const Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(),
          )
        : TextButton.icon(
            onPressed: onMore,
            icon: Icon(error == null ? Icons.expand_more : Icons.refresh),
            label: Text(error == null ? 'Tải thêm' : 'Thử lại'),
          ),
  );
}
