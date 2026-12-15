import 'package:flutter/material.dart';

/// A tab tap and a horizontal swipe must fetch the same page.
class DiscoveryTabs extends StatefulWidget {
  final ValueChanged<int> onSelected;
  final List<Widget> children;
  const DiscoveryTabs({
    super.key,
    required this.onSelected,
    required this.children,
  });

  @override
  State<DiscoveryTabs> createState() => _DiscoveryTabsState();
}

class _DiscoveryTabsState extends State<DiscoveryTabs> {
  TabController? _controller;
  int _selected = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller?.removeListener(_change);
    _controller = DefaultTabController.of(context)..addListener(_change);
  }

  void _change() {
    final index = _controller!.index;
    if (index == _selected) return;
    _selected = index;
    widget.onSelected(index);
  }

  @override
  void dispose() {
    _controller?.removeListener(_change);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TabBarView(children: widget.children);
}
