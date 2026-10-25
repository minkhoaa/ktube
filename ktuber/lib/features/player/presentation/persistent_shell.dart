import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/player_provider.dart';
import 'miniplayer_view.dart';
import 'video_player_view.dart';

class PersistentShell extends ConsumerStatefulWidget {
  final List<Widget> tabs;

  const PersistentShell({
    super.key,
    required this.tabs,
  });

  @override
  ConsumerState<PersistentShell> createState() => _PersistentShellState();
}

class _PersistentShellState extends ConsumerState<PersistentShell> {
  int _currentIndex = 0;

  @override
  Widget build(BuildContext context) {
    final isExpanded = ref.watch(playerExpandedProvider);
    final playerState = ref.watch(playerProvider);
    final hasVideo = playerState.currentVideo != null;

    return Scaffold(
      body: Stack(
        children: [
          IndexedStack(
            index: _currentIndex,
            children: widget.tabs,
          ),
          if (hasVideo && !isExpanded)
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: MiniplayerView(),
            ),
          if (hasVideo && isExpanded)
            Positioned.fill(
              child: VideoPlayerView(
                onCollapse: () {
                  ref.read(playerExpandedProvider.notifier).state = false;
                },
              ),
            ),
        ],
      ),
      bottomNavigationBar: isExpanded
          ? null
          : BottomNavigationBar(
              currentIndex: _currentIndex,
              onTap: (index) => setState(() => _currentIndex = index),
              backgroundColor: const Color(0xFF0F0F0F),
              selectedItemColor: Colors.red,
              unselectedItemColor: Colors.white60,
              type: BottomNavigationBarType.fixed,
              items: const [
                BottomNavigationBarItem(
                  icon: Icon(Icons.home),
                  label: 'Trang chủ',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.bolt_rounded),
                  label: 'Shorts',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.search),
                  label: 'Tìm kiếm',
                ),
                BottomNavigationBarItem(
                  icon: Icon(Icons.video_library),
                  label: 'Thư viện',
                ),
              ],
            ),
    );
  }
}
