import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/player/pip_controller.dart';
import '../../../core/theme/yt_theme.dart';
import '../providers/player_provider.dart';
import 'miniplayer_view.dart';
import 'video_player_view.dart';
import 'watch_navigation.dart';

export '../providers/player_provider.dart'
    show activeTabIndexProvider, isShortsActiveProvider;

class PersistentShell extends ConsumerStatefulWidget {
  final List<Widget> tabs;

  const PersistentShell({super.key, required this.tabs});

  @override
  ConsumerState<PersistentShell> createState() => _PersistentShellState();
}

class _PersistentShellState extends ConsumerState<PersistentShell> {
  final Set<int> _mountedTabs = <int>{};

  @override
  void initState() {
    super.initState();
    if (widget.tabs.isNotEmpty) {
      final initialIndex = ref
          .read(activeTabIndexProvider)
          .clamp(0, widget.tabs.length - 1);
      _mountedTabs.add(initialIndex);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(isInPipModeProvider, (previous, next) {
      if (next &&
          previous != true &&
          ref.read(playerProvider).currentVideo != null) {
        final navigator = Navigator.maybeOf(context);
        if (navigator != null && navigator.canPop()) {
          final shellRoute = ModalRoute.of(context);
          navigator.popUntil((route) => route == shellRoute || route.isFirst);
        }
      }
    });

    final isExpanded = ref.watch(playerExpandedProvider);
    final ownsSurface = ref.watch(pushedWatchProvider.select((s) => s == null));
    final isInPipMode = ref.watch(isInPipModeProvider);
    final hasVideo = ref.watch(
      playerProvider.select((s) => s.currentVideo != null),
    );
    final isPipVideoActive = isInPipMode && hasVideo;
    final showFullPlayer = isExpanded || isPipVideoActive;
    final showMiniplayer = hasVideo && ownsSurface && !showFullPlayer;
    final rawIndex = ref.watch(activeTabIndexProvider);
    final currentIndex = widget.tabs.isEmpty
        ? 0
        : rawIndex.clamp(0, widget.tabs.length - 1);

    if (widget.tabs.isNotEmpty) {
      _mountedTabs.add(currentIndex);
    }

    return PopScope(
      canPop: !showFullPlayer,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && isExpanded && !isPipVideoActive) {
          ref.read(playerExpandedProvider.notifier).state = false;
        }
      },
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            for (int i = 0; i < widget.tabs.length; i++)
              if (_mountedTabs.contains(i))
                Offstage(
                  key: ValueKey('shell_tab_$i'),
                  offstage: currentIndex != i || isPipVideoActive,
                  child: TickerMode(
                    enabled: currentIndex == i && !showFullPlayer,
                    // Offstage hides pixels, not focus; the expanded player
                    // also obscures the mounted tab's accessibility tree.
                    child: ExcludeFocus(
                      excluding: currentIndex != i || showFullPlayer,
                      child: ExcludeSemantics(
                        excluding: showFullPlayer,
                        child: Padding(
                          padding: EdgeInsets.only(
                            bottom: i == 0 && showMiniplayer
                                ? MiniplayerView.heightOf(context)
                                : 0,
                          ),
                          child: widget.tabs[i],
                        ),
                      ),
                    ),
                  ),
                ),
            // A pushed Watch owns the sole surface until its route returns.
            // Otherwise MiniplayerView mounts Texture ONLY when
            // collapsed (!showFullPlayer), while VideoPlayerView mounts Texture
            // ONLY when expanded or in PiP (isVisible == true). At most ONE
            // Texture(textureId) for the main slot is ever mounted in the tree.
            if (showMiniplayer)
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: MiniplayerView(),
              ),
            if (hasVideo && ownsSurface)
              Positioned.fill(
                child: Offstage(
                  offstage: !showFullPlayer,
                  child: TickerMode(
                    enabled: showFullPlayer,
                    child: ExcludeFocus(
                      excluding: !showFullPlayer,
                      child: VideoPlayerView(
                        isVisible: showFullPlayer,
                        onCollapse: () {
                          ref.read(playerExpandedProvider.notifier).state =
                              false;
                        },
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        bottomNavigationBar: showFullPlayer
            ? null
            : DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: const BoxDecoration(
                  border: Border(
                    top: BorderSide(color: Color(0x1affffff), width: 0.5),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  bottom: false,
                  child: BottomNavigationBar(
                    elevation: 0,
                    selectedFontSize: 10.5,
                    unselectedFontSize: 10.5,
                    selectedLabelStyle: YtTheme.navLabel,
                    unselectedLabelStyle: YtTheme.navLabel,
                    currentIndex: currentIndex,
                    onTap: (index) {
                      if (index == currentIndex) return;
                      setState(() {
                        _mountedTabs.add(index);
                      });
                      ref.read(activeTabIndexProvider.notifier).state = index;
                    },
                    backgroundColor: YtTheme.background,
                    selectedItemColor: YtTheme.primaryText,
                    unselectedItemColor: YtTheme.secondaryText,
                    type: BottomNavigationBarType.fixed,
                    items: const [
                      BottomNavigationBarItem(
                        icon: Icon(Icons.home_outlined),
                        activeIcon: Icon(Icons.home),
                        label: 'Trang chủ',
                      ),
                      BottomNavigationBarItem(
                        icon: Icon(Icons.bolt_outlined),
                        activeIcon: Icon(Icons.bolt),
                        label: 'Shorts',
                      ),
                      BottomNavigationBarItem(
                        icon: Icon(Icons.video_library_outlined),
                        activeIcon: Icon(Icons.video_library),
                        label: 'Thư viện',
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
