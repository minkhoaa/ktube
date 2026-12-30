import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/deep_link_handler.dart';
import '../../../core/navigation/offline_provider.dart';
import '../../auth/providers/incognito_mode_provider.dart';
import '../../library/presentation/downloads_screen.dart';
import '../../../core/navigation/tab_reselect.dart';
import '../../../core/player/pip_controller.dart';
import '../../../core/theme/ktuber_icons.dart';
import '../../../core/theme/yt_theme.dart';
import '../../auth/providers/personalization_sync_provider.dart';
import '../../channel/presentation/channel_screen.dart';
import '../../playlist/presentation/playlist_screen.dart';
import '../../settings/presentation/widgets/app_update_dialog.dart';
import '../../settings/providers/app_update_provider.dart';
import '../../settings/providers/remote_config_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../shorts/providers/shorts_provider.dart';
import '../providers/break_reminder_provider.dart';
import '../providers/player_provider.dart';
import 'miniplayer_view.dart';
import 'video_player_view.dart';

export '../providers/player_provider.dart'
    show activeTabIndexProvider, isShortsActiveProvider;

enum _ShellTab {
  home(0),
  shorts(1),
  subscriptions(2),
  library(3);

  const _ShellTab(this.id);
  final int id;
}

class PersistentShell extends ConsumerStatefulWidget {
  static const double navigationRailBreakpoint = 840;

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
  bool _textureWarmed = false;
  int? _warmingTexture;
  bool _breakDialogOpen = false;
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
      if (!mounted) return;
      system.getInitialDeepLink();
      unawaited(_checkAppUpdateIfConfigured());
    });
  }

  Future<void> _checkAppUpdateIfConfigured() async {
    try {
      await ref.read(settingsProvider.notifier).ready;
      if (!mounted) return;
      final settings = ref.read(settingsProvider);
      final manifestUrl = settings.updateManifestUrl.trim();
      var currentVersionCode = 1;
      try {
        final versionInfo = await ref
            .read(appUpdateServiceProvider)
            .getCurrentVersionInfo();
        currentVersionCode = versionInfo.versionCode;
      } catch (_) {}
      if (!mounted) return;

      final remoteConfig = ref.read(remoteConfigControllerProvider);
      await remoteConfig.hydrateAndRefresh(
        manifestUrl: manifestUrl,
        currentVersionCode: currentVersionCode,
      );
      if (!mounted) return;
      await remoteConfig.markBootStable();
      if (!mounted) return;

      if (!settings.autoCheckUpdates || manifestUrl.isEmpty) {
        return;
      }
      final updateNotifier = ref.read(appUpdateProvider.notifier);
      final hasUpdate = await updateNotifier.checkForUpdate(silent: true);
      if (!mounted) return;
      final manifestRemoteConfigUrl = updateNotifier.latestRemoteConfigUrl;
      if (manifestRemoteConfigUrl != null &&
          manifestRemoteConfigUrl.isNotEmpty) {
        unawaited(
          remoteConfig.hydrateAndRefresh(
            manifestUrl: manifestUrl,
            currentVersionCode: currentVersionCode,
            explicitRemoteConfigUrl: manifestRemoteConfigUrl,
          ),
        );
      }
      if (hasUpdate && mounted) {
        await showAppUpdateDialog(context);
      }
    } catch (_) {}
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
    if (link.type == YouTubeLinkType.shorts &&
        ref.read(settingsProvider).hideShorts) {
      ref.read(playerProvider.notifier).playLinkedVideo(link.id, link.start);
      ref.read(playerExpandedProvider.notifier).state = true;
      return;
    }
    if (link.type == YouTubeLinkType.shorts) {
      _navigators[_ShellTab.shorts.id].currentState?.popUntil(
        (route) => route.isFirst,
      );
      ref.read(playbackOwnerProvider.notifier).state = PlaybackOwner.shorts;
      ref
          .read(shortsProvider.notifier)
          .openLinkedShort(link.id, video: link.shortVideo);
      ref.read(activeTabIndexProvider.notifier).state = _ShellTab.shorts.id;
      _collapsePlayer();
      return;
    }
    if (ref.read(activeTabIndexProvider) == _ShellTab.shorts.id &&
        (link.type != YouTubeLinkType.video || link.playlistId != null)) {
      ref.read(activeTabIndexProvider.notifier).state = _ShellTab.home.id;
    }
    if (link.type == YouTubeLinkType.video) {
      if (link.playlistId != null) {
        _pushInActiveTab(
          PlaylistScreen(
            playlistId: link.playlistId,
            initialIndex: link.playlistIndex,
            linkedVideoId: link.id,
          ),
        );
      }
      ref
          .read(playerProvider.notifier)
          .playLinkedVideo(
            link.id,
            link.start,
            liveHint: link.liveHint,
            playlistId: link.playlistId,
            playlistIndex: link.playlistIndex,
          );
      ref.read(playerExpandedProvider.notifier).state = true;
    } else {
      _collapsePlayer();
      _pushInActiveTab(
        link.type == YouTubeLinkType.channel
            ? ChannelScreen(channelId: link.id)
            : PlaylistScreen(
                playlistId: link.id,
                initialIndex: link.playlistIndex,
              ),
      );
    }
  }

  void _selectTab(int index) {
    if (index != ref.read(activeTabIndexProvider)) {
      if (index == _ShellTab.shorts.id) {
        ref.read(playbackOwnerProvider.notifier).state = PlaybackOwner.shorts;
      }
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

  void _handleBackNavigation() {
    final current = ref.read(activeTabIndexProvider);
    final nav = _navigators[current].currentState;
    if (ref.read(playerFullscreenProvider)) {
      ref.read(playerFullscreenProvider.notifier).state = false;
    } else if (ref.read(isInPipModeProvider) &&
        ref.read(playerProvider).currentVideo != null) {
      return;
    } else if (ref.read(playerExpandedProvider)) {
      _collapsePlayer();
      _expansion.value = 0;
    } else if (nav != null && nav.canPop()) {
      nav.maybePop();
    } else if (_history.length > 1 || current != _ShellTab.home.id) {
      _history.removeLast();
      ref.read(activeTabIndexProvider.notifier).state =
          _history.lastOrNull ?? _ShellTab.home.id;
    }
  }

  void _updateWatchPlayerDrag(double? distance) {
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

  void _collapsePlayer() =>
      ref.read(playerExpandedProvider.notifier).state = false;

  void _pushInActiveTab(Widget page) {
    final index = ref.read(activeTabIndexProvider);
    _navigators[index].currentState!.push(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }

  Widget _buildTabNavigator(
    int index, {
    required bool active,
    required bool covered,
  }) {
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

  Future<void> _showBreakReminderDialog(int minutes) async {
    if (_breakDialogOpen || !mounted) return;
    _breakDialogOpen = true;
    try {
      final resume = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) => AlertDialog(
          title: const Text('Đã đến giờ nghỉ giải lao'),
          content: Text(
            'Bạn đã xem video liên tục $minutes phút. Hãy nghỉ mắt một chút nhé.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Nghỉ ngơi'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Xem tiếp'),
            ),
          ],
        ),
      );
      if (mounted) {
        ref
            .read(breakReminderProvider.notifier)
            .dismiss(resumePlayback: resume == true);
      }
    } finally {
      _breakDialogOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(breakReminderProvider, (_, next) {
      if (next.isDue && !_breakDialogOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_showBreakReminderDialog(next.dueMinutes));
        });
      }
    });
    ref.listen(playerFeedbackProvider, (_, feedback) {
      if (feedback == null) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(feedback.message),
            duration: const Duration(seconds: 2),
          ),
        );
    });
    final hideShorts = ref.watch(settingsProvider.select((s) => s.hideShorts));
    final visibleTabs = _ShellTab.values
        .where((tab) => !hideShorts || tab != _ShellTab.shorts)
        .toList();
    if (hideShorts) _history.remove(_ShellTab.shorts.id);
    ref.listen(activeTabIndexProvider, (_, index) {
      if (index == _ShellTab.shorts.id &&
          ref.read(settingsProvider).hideShorts) {
        return;
      }
      _history
        ..remove(index)
        ..add(index);
    });
    ref.listen(isInPipModeProvider, (_, pip) {
      if (!pip) {
        _removePipOverlay();
      } else if (ref.read(playerProvider).currentVideo != null &&
          ModalRoute.of(context)?.isCurrent == false) {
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
        _collapsePlayer();
      }
    });

    ref.listen(playerExpandedProvider, (_, expanded) {
      final player = ref.read(playerProvider);
      if (expanded && player.isLoading && !player.isFirstFrameRendered) {
        _expansion.value = 1;
      } else if (expanded) {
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
    final watchVisible = covered || !_expansion.isDismissed;
    final hidden = pip || _expansion.isCompleted;
    final selectedId = ref.watch(activeTabIndexProvider);
    final currentIndex = visibleTabs.any((tab) => tab.id == selectedId)
        ? selectedId
        : (_history.lastOrNull ?? _ShellTab.home.id);
    if (currentIndex != selectedId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            ref.read(settingsProvider).hideShorts &&
            ref.read(activeTabIndexProvider) == selectedId) {
          ref.read(activeTabIndexProvider.notifier).state = currentIndex;
        }
      });
    }
    ref.watch(connectivityControllerProvider.notifier);
    final offline = ref.watch(offlineProvider);
    final incognito = ref.watch(incognitoModeProvider);
    final showBanners = !fullscreen && !pip && (offline || incognito);
    ref.watch(personalizationSyncProvider);
    _mountedTabs.add(currentIndex);

    final canWarm =
        !_textureWarmed &&
        !hasVideo &&
        !covered &&
        currentIndex != _ShellTab.shorts.id;
    if (canWarm) {
      ref.listen(watchStandbyTextureProvider, (_, hint) {
        final id = hint?.textureId;
        if (id == null ||
            !mounted ||
            ref.read(playerProvider).currentVideo != null) {
          return;
        }
        setState(() => _warmingTexture = id);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _warmingTexture != id) return;
          setState(() {
            _textureWarmed = true;
            _warmingTexture = null;
          });
        });
      });
    }

    if (!pip) _browserMedia = MediaQuery.of(context);
    final windowMedia = _browserMedia ?? MediaQuery.of(context);
    final media = windowMedia.removePadding(removeTop: showBanners);
    final useRail =
        !pip && media.size.width >= PersistentShell.navigationRailBreakpoint;
    final miniHeight = hasVideo ? MiniplayerView.heightOf(context) : 0.0;
    final dockHeight =
        (useRail ? 0.0 : kBottomNavigationBarHeight) +
        (!useRail || hasVideo ? media.viewPadding.bottom : 0.0) +
        miniHeight;
    final liftDock =
        media.size.height - media.viewInsets.bottom >=
        windowMedia.padding.top +
            (showBanners
                ? (offline && incognito ? 2 : 1) * kMinInteractiveDimension
                : 0) +
            kToolbarHeight +
            dockHeight;

    final routes = media.removePadding(removeBottom: !useRail || hasVideo);
    final routeMedia = liftDock
        ? routes.removeViewInsets(removeBottom: true)
        : routes.copyWith(
            viewInsets: routes.viewInsets.copyWith(
              bottom: math.max(0.0, media.viewInsets.bottom - dockHeight),
            ),
          );

    final dock = SlideTransition(
      position: Tween(
        begin: Offset.zero,
        end: const Offset(0, 1),
      ).animate(_expansion),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSize(
            duration: YtTheme.dragReturn,
            alignment: Alignment.topCenter,
            child: hasVideo
                ? (hidden
                      ? SizedBox(height: miniHeight)
                      : MiniplayerView(showSurface: !watchVisible))
                : const SizedBox(width: double.infinity),
          ),
          if (!useRail) _buildBottomNavigationBar(currentIndex, visibleTabs),
          if (useRail && hasVideo) SizedBox(height: media.viewPadding.bottom),
        ],
      ),
    );
    final contentColumn = Column(
      children: [
        Expanded(
          child: MediaQuery(
            data: routeMedia,
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (final i in _mountedTabs)
                  _buildTabNavigator(
                    i,
                    active: i == currentIndex,
                    covered: covered,
                  ),
              ],
            ),
          ),
        ),
        ExcludeFocus(excluding: covered, child: dock),
        if (liftDock) SizedBox(height: media.viewInsets.bottom),
      ],
    );
    final browser = useRail
        ? Row(
            children: [
              ExcludeFocus(
                excluding: covered,
                child: _buildNavigationRail(currentIndex, visibleTabs),
              ),
              VerticalDivider(
                width: 1,
                thickness: 0.5,
                color: context.palette.hairline,
              ),
              Expanded(child: contentColumn),
            ],
          )
        : contentColumn;

    final bottomClearance = math.max(dockHeight, media.viewPadding.bottom);
    final snackBarClearance = pip
        ? 0.0
        : covered
        ? media.viewInsets.bottom
        : liftDock
        ? bottomClearance + media.viewInsets.bottom
        : math.max(bottomClearance, media.viewInsets.bottom);
    final theme = Theme.of(context);
    final scaffold = Scaffold(
      resizeToAvoidBottomInset: false,
      extendBody: true,
      bottomNavigationBar: SizedBox(height: snackBarClearance),
      body: Column(
        children: [
          if (showBanners)
            SafeArea(
              bottom: false,
              child: Column(
                children: [
                  if (offline)
                    _buildStatusBanner('Đang ngoại tuyến', 'Mở Tải xuống', () {
                      _collapsePlayer();
                      final navigator = _navigators[currentIndex].currentState;
                      if (navigator == null) return;
                      var alreadyOpen = false;
                      navigator.popUntil((route) {
                        alreadyOpen =
                            route.settings.name == DownloadsScreen.routeName;
                        return true;
                      });
                      if (!alreadyOpen) {
                        navigator.push(
                          MaterialPageRoute<void>(
                            settings: const RouteSettings(
                              name: DownloadsScreen.routeName,
                            ),
                            builder: (_) => const DownloadsScreen(),
                          ),
                        );
                      }
                    }),
                  if (incognito)
                    _buildStatusBanner(
                      'Đang bật Chế độ ẩn danh',
                      'Tắt',
                      () => ref.read(incognitoModeProvider.notifier).state =
                          false,
                    ),
                ],
              ),
            ),
          Expanded(
            child: MediaQuery(
              data: MediaQuery.of(
                context,
              ).removePadding(removeTop: showBanners),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (canWarm && _warmingTexture != null)
                    Positioned(
                      top: 0,
                      left: 0,
                      width: 1,
                      height: 1,
                      child: IgnorePointer(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Texture(textureId: _warmingTexture!),
                            const ColoredBox(color: Colors.black),
                          ],
                        ),
                      ),
                    ),
                  Offstage(
                    key: const ValueKey('persistent_browser'),
                    offstage: hidden,
                    child: OverflowBox(
                      minWidth: pip ? media.size.width : null,
                      maxWidth: pip ? media.size.width : null,
                      minHeight: pip ? media.size.height : null,
                      maxHeight: pip ? media.size.height : null,
                      child: MediaQuery(
                        data: media.removePadding(removeTop: showBanners),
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
                            child: _buildWatchPlayerOverlay(
                              visible: watchVisible,
                              pip: pip,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return PopScope(
      canPop:
          !fullscreen &&
          !covered &&
          _history.length <= 1 &&
          currentIndex == _ShellTab.home.id,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBackNavigation();
      },
      child: Theme(
        data: theme.copyWith(
          snackBarTheme: theme.snackBarTheme.copyWith(
            behavior: SnackBarBehavior.floating,
          ),
        ),
        child: scaffold,
      ),
    );
  }

  Widget _buildWatchPlayerOverlay({required bool visible, required bool pip}) {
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
            onCollapse: _collapsePlayer,
            onBrowse: _pushInActiveTab,
            onDrag: _updateWatchPlayerDrag,
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBanner(
    String label,
    String action,
    VoidCallback onPressed,
  ) => Material(
        color: const Color(0xff242424),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(label, style: const TextStyle(color: Colors.white)),
              ),
              Flexible(
                child: TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: onPressed,
                  child: Text(action, textAlign: TextAlign.center),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _buildNavigationRail(int currentIndex, List<_ShellTab> tabs) {
    final p = context.palette;
    final selectedPosition = tabs.indexWhere((tab) => tab.id == currentIndex);
    return SafeArea(
      right: false,
      child: NavigationRail(
        key: const ValueKey('adaptive_navigation_rail'),
        scrollable: true,
        backgroundColor: p.surface,
        indicatorColor: p.actionTonalBg,
        selectedIconTheme: IconThemeData(color: p.navActiveIcon, size: 20),
        unselectedIconTheme: IconThemeData(color: p.inkSecondary, size: 20),
        selectedLabelTextStyle: YtTheme.navLabel.copyWith(color: p.inkPrimary),
        unselectedLabelTextStyle: YtTheme.navLabel.copyWith(
          color: p.inkSecondary,
        ),
        labelType: NavigationRailLabelType.all,
        selectedIndex: selectedPosition < 0 ? 0 : selectedPosition,
        onDestinationSelected: (position) => _selectTab(tabs[position].id),
        destinations: [
          const NavigationRailDestination(
            icon: Icon(KtuberIcons.home),
            selectedIcon: Icon(KtuberIcons.homeActive),
            label: Text('Trang chủ'),
          ),
          if (tabs.contains(_ShellTab.shorts))
            const NavigationRailDestination(
              icon: Icon(KtuberIcons.shorts),
              selectedIcon: Icon(KtuberIcons.shortsActive),
              label: Text('Shorts'),
            ),
          const NavigationRailDestination(
            icon: Icon(KtuberIcons.subscriptions),
            selectedIcon: Icon(KtuberIcons.subscriptionsActive),
            label: Text('Kênh đăng ký'),
          ),
          const NavigationRailDestination(
            icon: Icon(KtuberIcons.library),
            selectedIcon: Icon(KtuberIcons.libraryActive),
            label: Text('Thư viện'),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomNavigationBar(int currentIndex, List<_ShellTab> tabs) {
    final p = context.palette;
    final pillRadius = BorderRadius.circular(13);
    Widget navIcon(IconData icon, {bool active = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: SizedBox(
        width: 52,
        height: 26,
        child: active
            ? DecoratedBox(
                decoration: BoxDecoration(
                  color: p.actionTonalBg,
                  borderRadius: pillRadius,
                ),
                child: Center(
                  child: Icon(icon, size: 19, color: p.navActiveIcon),
                ),
              )
            : Center(child: Icon(icon, size: 20)),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.hairline, width: 0.5)),
      ),
      child: BottomNavigationBar(
        elevation: 0,
        selectedFontSize: 10.5,
        unselectedFontSize: 10.5,
        selectedLabelStyle: YtTheme.navLabel,
        unselectedLabelStyle: YtTheme.navLabel,
        currentIndex: tabs.indexWhere((tab) => tab.id == currentIndex),
        onTap: (position) => _selectTab(tabs[position].id),
        backgroundColor: Colors.transparent,
        selectedItemColor: p.inkPrimary,
        unselectedItemColor: p.inkSecondary,
        type: BottomNavigationBarType.fixed,
        items: [
          BottomNavigationBarItem(
            icon: navIcon(KtuberIcons.home),
            activeIcon: navIcon(KtuberIcons.homeActive, active: true),
            label: 'Trang chủ',
          ),
          if (tabs.contains(_ShellTab.shorts))
            BottomNavigationBarItem(
              icon: navIcon(KtuberIcons.shorts),
              activeIcon: navIcon(KtuberIcons.shortsActive, active: true),
              label: 'Shorts',
            ),
          BottomNavigationBarItem(
            icon: navIcon(KtuberIcons.subscriptions),
            activeIcon: navIcon(KtuberIcons.subscriptionsActive, active: true),
            label: 'Kênh đăng ký',
          ),
          BottomNavigationBarItem(
            icon: navIcon(KtuberIcons.library),
            activeIcon: navIcon(KtuberIcons.libraryActive, active: true),
            label: 'Thư viện',
          ),
        ],
      ),
    );
  }
}
