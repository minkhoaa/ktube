import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/deep_link_handler.dart';
import '../../../core/navigation/tab_reselect.dart';
import '../../../core/player/pip_controller.dart';
import '../../../core/theme/yt_theme.dart';
import '../../channel/presentation/channel_screen.dart';
import '../../playlist/presentation/playlist_screen.dart';
import '../../shorts/providers/shorts_provider.dart';
import '../providers/player_provider.dart';
import 'miniplayer_view.dart';
import 'video_player_view.dart';

export '../providers/player_provider.dart'
    show activeTabIndexProvider, isShortsActiveProvider;

class PersistentShell extends ConsumerStatefulWidget {
  final List<Widget> tabs;

  const PersistentShell({super.key, required this.tabs});

  @override
  ConsumerState<PersistentShell> createState() => _PersistentShellState();
}

class _PersistentShellState extends ConsumerState<PersistentShell>
    with SingleTickerProviderStateMixin {
  final Set<int> _mountedTabs = {};
  final _history = <int>[];
  OverlayEntry? _pipOverlay;
  late final StreamSubscription<YouTubeLink> _links;
  MediaQueryData? _browserMedia;
  late final _navigators = List.generate(
    widget.tabs.length,
    (_) => GlobalKey<NavigatorState>(),
  );
  late final _expansion = AnimationController(
    vsync: this,
    value: ref.read(playerExpandedProvider) ? 1 : 0,
    duration: const Duration(milliseconds: 240),
  )..addStatusListener((_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _history.add(ref.read(activeTabIndexProvider));
    final system = ref.read(pipControllerProvider);
    _links = system.deepLinks.links.listen(_openLink);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) system.getInitialDeepLink();
    });
  }

  @override
  void dispose() {
    _links.cancel();
    _removePipOverlay();
    _expansion.dispose();
    super.dispose();
  }

  void _removePipOverlay() {
    _pipOverlay?.remove();
    _pipOverlay?.dispose();
    _pipOverlay = null;
  }

  void _openLink(YouTubeLink link) {
    ref.read(playerFullscreenProvider.notifier).state = false;
    if (link.type == YouTubeLinkType.shorts) {
      _navigators[1].currentState?.popUntil((route) => route.isFirst);
      ref
          .read(shortsProvider.notifier)
          .openLinkedShort(link.id, video: link.shortVideo);
      ref.read(activeTabIndexProvider.notifier).state = 1;
      _collapse();
      return;
    }
    // A browse link must not start Shorts audio underneath the pushed page.
    if (ref.read(activeTabIndexProvider) == 1 &&
        (link.type != YouTubeLinkType.video || link.playlistId != null)) {
      ref.read(activeTabIndexProvider.notifier).state = 0;
    }
    if (link.type == YouTubeLinkType.video) {
      if (link.playlistId != null) {
        _pushInActiveTab(PlaylistScreen(playlistId: link.playlistId));
      }
      ref.read(playerProvider.notifier).playLinkedVideo(link.id, link.start);
      ref.read(playerExpandedProvider.notifier).state = true;
    } else {
      _collapse();
      _pushInActiveTab(
        link.type == YouTubeLinkType.channel
            ? ChannelScreen(channelId: link.id)
            : PlaylistScreen(playlistId: link.id),
      );
    }
  }

  void _selectTab(int index) {
    if (index != ref.read(activeTabIndexProvider)) {
      ref.read(activeTabIndexProvider.notifier).state = index;
      return;
    }
    final nav = _navigators[index].currentState!;
    if (nav.canPop()) {
      nav.popUntil((route) => route.isFirst);
    } else {
      ref.read(tabReselectCounterProvider(index).notifier).state++;
    }
  }

  void _back() {
    final current = ref.read(activeTabIndexProvider);
    final nav = _navigators[current].currentState;
    if (ref.read(playerFullscreenProvider)) {
      ref.read(playerFullscreenProvider.notifier).state = false;
    } else if (ref.read(isInPipModeProvider) &&
        ref.read(playerProvider).currentVideo != null) {
      return;
    } else if (ref.read(playerExpandedProvider)) {
      _collapse();
    } else if (nav != null && nav.canPop()) {
      // Let Search cancel an in-progress draft before leaving its route.
      nav.maybePop();
    } else if (_history.length > 1 || current != 0) {
      _history.removeLast();
      ref.read(activeTabIndexProvider.notifier).state =
          _history.lastOrNull ?? 0;
    }
  }

  void _dragWatch(double? distance) {
    // Back can dismiss the player before the gesture ends.
    if (!ref.read(playerExpandedProvider)) return;
    if (distance != null) {
      _expansion.value = 1 - distance / MediaQuery.sizeOf(context).height;
    } else if (!_expansion.isCompleted) {
      _expansion.animateTo(
        1,
        duration: YtTheme.dragReturn,
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _collapse() => ref.read(playerExpandedProvider.notifier).state = false;

  void _pushInActiveTab(Widget page) {
    final index = ref.read(activeTabIndexProvider);
    _navigators[index].currentState!.push(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }

  Widget _tab(int index, {required bool active, required bool covered}) {
    final key = _navigators[index];
    final interactive = active && !covered;
    return Offstage(
      key: ValueKey('shell_tab_$index'),
      offstage: !active,
      child: TickerMode(
        enabled: interactive && ModalRoute.isCurrentOf(context) != false,
        child: ExcludeFocus(
          excluding: !interactive,
          child: ExcludeSemantics(
            excluding: !interactive,
            // This contributes the nested route's canPop to the root route.
            // Only the shell's PopScope dispatches Back, never both scopes.
            child: NavigatorPopHandler<Object?>(
              enabled: interactive,
              child: Navigator(
                key: key,
                onGenerateRoute: (settings) => MaterialPageRoute<void>(
                  settings: settings,
                  builder: (_) => widget.tabs[index],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(activeTabIndexProvider, (_, index) {
      _history
        ..remove(index)
        ..add(index);
    });
    ref.listen(isInPipModeProvider, (_, pip) {
      if (!pip) {
        _removePipOverlay();
      } else if (ref.read(playerProvider).currentVideo != null &&
          ModalRoute.of(context)?.isCurrent == false) {
        // Move the same surface above root sheets without dismissing them.
        final entry = OverlayEntry(
          opaque: true,
          builder: (_) => VideoPlayerView.pipSurface,
        );
        _pipOverlay = entry;
        Overlay.of(context, rootOverlay: true).insert(entry);
      }
    });
    final videoPresent = playerProvider.select((s) => s.currentVideo != null);
    ref.listen(videoPresent, (_, hasVideo) {
      if (!hasVideo) {
        _removePipOverlay();
        ref.read(playerFullscreenProvider.notifier).state = false;
        _collapse();
      }
    });

    ref.listen(playerExpandedProvider, (_, expanded) {
      if (expanded) {
        _expansion.animateTo(1, curve: Curves.easeOutCubic);
      } else {
        _expansion.animateBack(0, curve: Curves.easeOutCubic);
      }
    });
    final fullscreen = ref.watch(playerFullscreenProvider);
    final expanded = ref.watch(playerExpandedProvider);
    final hasVideo = ref.watch(videoPresent);
    final pip = ref.watch(isInPipModeProvider) && hasVideo;
    final covered = expanded || pip;
    // Watch keeps the sole texture until the last frame of the reverse animation.
    final watchVisible = covered || !_expansion.isDismissed;
    final hidden = pip || _expansion.isCompleted;
    final currentIndex = ref.watch(activeTabIndexProvider);
    _mountedTabs.add(currentIndex);

    // Android resizes the window in PiP. Keep the offstage routes' viewport
    // stable so their scroll positions are not clamped to the tiny window.
    if (!pip) _browserMedia = MediaQuery.of(context);
    final media = _browserMedia ?? MediaQuery.of(context);
    final miniHeight = hasVideo ? MiniplayerView.heightOf(context) : 0.0;
    // Lift the dock with the keyboard unless it would crowd out the search bar.
    final liftDock =
        media.size.height - media.viewInsets.bottom >=
        media.padding.top +
            kToolbarHeight +
            kBottomNavigationBarHeight +
            miniHeight;

    // The dock participates in layout, so all routes keep their bottom edge
    // above it and their viewport stays the same size while Watch animates.
    final dock = SlideTransition(
      position: Tween(
        begin: Offset.zero,
        end: const Offset(0, 1),
      ).animate(_expansion),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasVideo)
            if (hidden)
              SizedBox(height: miniHeight)
            else
              MiniplayerView(showSurface: !watchVisible),
          _bottomBar(currentIndex),
        ],
      ),
    );
    final browser = Column(
      children: [
        Expanded(
          child: MediaQuery(
            data: media
                .removePadding(removeBottom: true)
                .removeViewInsets(removeBottom: liftDock),
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (final i in _mountedTabs)
                  _tab(i, active: i == currentIndex, covered: covered),
              ],
            ),
          ),
        ),
        ExcludeFocus(excluding: covered, child: dock),
        if (liftDock) SizedBox(height: media.viewInsets.bottom),
      ],
    );

    return PopScope(
      canPop:
          !fullscreen && !covered && _history.length <= 1 && currentIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: hidden,
              child: OverflowBox(
                minWidth: pip ? media.size.width : null,
                maxWidth: pip ? media.size.width : null,
                minHeight: pip ? media.size.height : null,
                maxHeight: pip ? media.size.height : null,
                child: MediaQuery(
                  data: media,
                  child: IgnorePointer(ignoring: covered, child: browser),
                ),
              ),
            ),
            if (hasVideo)
              Offstage(
                offstage: !watchVisible,
                child: TickerMode(
                  enabled: watchVisible,
                  child: ExcludeFocus(
                    excluding: !covered,
                    child: IgnorePointer(
                      ignoring: !covered,
                      child: _watch(visible: watchVisible, pip: pip),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _watch({required bool visible, required bool pip}) {
    final Animation<double> progress = pip
        ? const AlwaysStoppedAnimation(1)
        : _expansion;
    return Padding(
      padding: EdgeInsets.only(
        bottom: pip ? 0 : MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).animate(progress),
        child: FadeTransition(
          opacity: CurveTween(curve: const Interval(0, .22)).animate(progress),
          child: VideoPlayerView(
            isVisible: visible && _pipOverlay == null,
            onCollapse: _collapse,
            onBrowse: _pushInActiveTab,
            onDrag: _dragWatch,
          ),
        ),
      ),
    );
  }

  Widget _bottomBar(int currentIndex) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: Color(0x1affffff), width: 0.5)),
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
        onTap: _selectTab,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        selectedItemColor: Theme.of(context).colorScheme.onSurface,
        unselectedItemColor: Theme.of(context).colorScheme.onSurfaceVariant,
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
            icon: Icon(Icons.subscriptions_outlined),
            activeIcon: Icon(Icons.subscriptions),
            label: 'Kênh đăng ký',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.video_library_outlined),
            activeIcon: Icon(Icons.video_library),
            label: 'Thư viện',
          ),
        ],
      ),
    ),
  );
}
