import 'package:flutter/material.dart';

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
    _controller?.removeListener(_handleTabSelectionChange);
    _controller = DefaultTabController.of(context)
      ..addListener(_handleTabSelectionChange);
  }

  void _handleTabSelectionChange() {
    final index = _controller!.index;
    if (index == _selected) return;
    _selected = index;
    widget.onSelected(index);
  }

  @override
  void dispose() {
    _controller?.removeListener(_handleTabSelectionChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TabBarView(children: widget.children);
}
