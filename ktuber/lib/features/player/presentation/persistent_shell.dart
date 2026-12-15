import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/player/pip_controller.dart';
import '../../../core/theme/yt_theme.dart';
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
  void dispose() {
    _expansion.dispose();
    super.dispose();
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
        enabled: interactive,
        child: ExcludeFocus(
          excluding: !interactive,
          child: ExcludeSemantics(
            excluding: !interactive,
            child: NavigatorPopHandler<Object?>(
              enabled: interactive,
              // Disabled handlers also receive pop callbacks from other scopes.
              onPopWithResult: interactive
                  ? (_) => key.currentState?.maybePop()
                  : null,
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

    ref.listen(playerExpandedProvider, (_, expanded) {
      if (expanded) {
        _expansion.animateTo(1, curve: Curves.easeOutCubic);
      } else {
        _expansion.animateBack(0, curve: Curves.easeOutCubic);
      }
    });
    final expanded = ref.watch(playerExpandedProvider);
    final hasVideo = ref.watch(
      playerProvider.select((s) => s.currentVideo != null),
    );
    final pip = ref.watch(isInPipModeProvider) && hasVideo;
    final covered = expanded || pip;
    // Watch keeps the sole texture until the last frame of the reverse animation.
    final watchVisible = covered || !_expansion.isDismissed;
    final hidden = pip || _expansion.isCompleted;
    final currentIndex = ref.watch(activeTabIndexProvider);
    _mountedTabs.add(currentIndex);

    final media = MediaQuery.of(context);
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
      canPop: !covered,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && expanded && !pip) _collapse();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: hidden,
              child: IgnorePointer(ignoring: covered, child: browser),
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
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).animate(progress),
        child: FadeTransition(
          opacity: CurveTween(curve: const Interval(0, .22)).animate(progress),
          child: VideoPlayerView(
            isVisible: visible,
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
        onTap: (index) {
          if (index == currentIndex) return;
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
  );
}
