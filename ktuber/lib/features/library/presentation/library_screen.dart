import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/tab_reselect.dart';
import '../../../core/innertube/endpoints/account_endpoint.dart';
import '../../../core/innertube/models/user_playlist.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/theme/dock_snackbar.dart';
import '../../../core/theme/ktuber_icons.dart';
import '../../../core/theme/ktuber_surfaces.dart';
import '../../../core/theme/yt_theme.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/providers/incognito_mode_provider.dart';
import '../../auth/providers/personalization_sync_provider.dart';
import '../../auth/presentation/google_login_webview.dart';
import '../../history/presentation/history_screen.dart';
import '../../history/providers/history_provider.dart';
import '../../playlist/presentation/playlist_screen.dart';
import '../../playlist/providers/user_playlists_provider.dart';
import '../../search/presentation/search_screen.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../sound_effects/presentation/equalizer_screen.dart';
import '../../player/providers/player_provider.dart';
import '../../trending/presentation/trending_screen.dart';
import '../providers/downloads_provider.dart';
import 'downloads_screen.dart';
import 'widgets/library_media.dart';

void _navigateToPage(BuildContext context, Widget page) {
  if (ModalRoute.of(context)?.isCurrent == false) return;
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      settings: page is DownloadsScreen
          ? const RouteSettings(name: DownloadsScreen.routeName)
          : null,
      builder: (_) => page,
    ),
  );
}

final _libraryPlaylists = Provider<List<UserPlaylist>>((ref) {
  final owner = ref.watch(authProvider.select((a) => a.ownerKey));
  final lists = ref
      .watch(userPlaylistsProvider)
      .where(
        (list) =>
            owner != null || (!list.isRemote && list.remoteVideoIds.isEmpty),
      );
  return [
    ...lists.where((l) => l.id == 'watch_later'),
    ...lists.where((l) => l.id == 'liked_videos'),
    ...lists.where((l) => l.id != 'watch_later' && l.id != 'liked_videos'),
  ];
});

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    scrollToTopOnReselect(ref, 3);
    final history = ref.watch(historyProvider.select((s) => s.items));
    final lists = ref.watch(_libraryPlaylists);
    final downloads = ref.watch(
      downloadsProvider.select(
        (s) => s.isLoading
            ? null
            : s.tasks
                  .where(
                    (t) => t.isCompleted && t.localPath?.isNotEmpty == true,
                  )
                  .length,
      ),
    );
    final inProgress =
        history
            .where(
              (item) =>
                  !item.isCompleted &&
                  item.watchProgress >= .05 &&
                  item.watchProgress <= .90,
            )
            .toList()
          ..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
    final resumeIds = inProgress.map((item) => item.video.id).toSet();
    final recent = history
        .where((item) => !resumeIds.contains(item.video.id))
        .toList();
    final byId = {for (final item in history) item.video.id: item.video};

    VideoItem? savedVideo(UserPlaylist list, String id) =>
        list.entries[id] ?? byId[id];
    VideoItem? cover(UserPlaylist list) =>
        list.videoIds.isEmpty ? null : savedVideo(list, list.videoIds.first);
    void openList(UserPlaylist list) =>
        _navigateToPage(context, PlaylistScreen.local(list, byId));

    Future<void> createPlaylist() async {
      final isLoggedIn = ref.read(authProvider).isLoggedIn;
      var title = '';
      var privacy = 'PRIVATE';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (dialog, update) => AlertDialog(
            scrollable: true,
            title: const Text('Tạo danh sách phát mới'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'Tên danh sách phát',
                  ),
                  onChanged: (value) => title = value.trim(),
                ),
                if (isLoggedIn) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: privacy,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Quyền riêng tư',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'PRIVATE',
                        child: Text(
                          'Riêng tư',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'UNLISTED',
                        child: Text(
                          'Không công khai',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'PUBLIC',
                        child: Text(
                          'Công khai',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) update(() => privacy = value);
                    },
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('Hủy'),
              ),
              FilledButton(
                onPressed: () {
                  if (title.isNotEmpty) Navigator.pop(dialog, true);
                },
                child: const Text('Tạo'),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true || !context.mounted || title.isEmpty) return;
      try {
        await ref
            .read(userPlaylistsProvider.notifier)
            .createPlaylist(title, privacyStatus: privacy);
        if (context.mounted) {
          showDockAwareSnackBar(
            context,
            Text('Đã tạo danh sách phát "$title"'),
          );
        }
      } catch (_) {
        if (context.mounted) {
          showDockAwareSnackBar(
            context,
            const Text('Không thể tạo danh sách phát.'),
          );
        }
      }
    }

    Future<void> showAllLists() async {
      final owner = ref.read(authProvider).ownerKey;
      final selection =
          await showModalBottomSheet<({String id, bool? shuffle})>(
            context: context,
            useRootNavigator: true,
            useSafeArea: true,
            backgroundColor: Colors.transparent,
            builder: (sheet) => Consumer(
              builder: (_, sheetRef, _) {
                final current = sheetRef.watch(
                  authProvider.select((a) => a.ownerKey),
                );
                final lists = current == owner
                    ? sheetRef.watch(_libraryPlaylists)
                    : const <UserPlaylist>[];
                final sp = sheet.palette;
                return KtuberBottomSheetFrame(
                  title: 'Danh sách phát',
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 12),
                    itemCount: lists.length,
                    itemBuilder: (_, i) {
                      final list = lists[i];
                      return ListTile(
                        leading: Icon(
                          KtuberIcons.playlistPlay,
                          color: sp.inkPrimary,
                        ),
                        title: Text(
                          list.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: sp.inkPrimary),
                        ),
                        subtitle: Text(
                          '${list.videoCount} video',
                          style: mediaDigits.copyWith(color: sp.inkSecondary),
                        ),
                        trailing: list.videoIds.isEmpty
                            ? null
                            : PopupMenuButton<bool>(
                                tooltip: 'Phát ${list.title}',
                                icon: Icon(
                                  KtuberIcons.moreVert,
                                  size: 20,
                                  color: sp.inkSecondary,
                                ),
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: false,
                                    child: Text('Phát tất cả'),
                                  ),
                                  PopupMenuItem(
                                    value: true,
                                    child: Text('Trộn bài'),
                                  ),
                                ],
                                onSelected: (shuffle) => Navigator.pop(sheet, (
                                  id: list.id,
                                  shuffle: shuffle,
                                )),
                              ),
                        onTap: () =>
                            Navigator.pop(sheet, (id: list.id, shuffle: null)),
                      );
                    },
                  ),
                );
              },
            ),
          );
      if (selection == null ||
          !context.mounted ||
          ref.read(authProvider).ownerKey != owner) {
        return;
      }
      final list = ref
          .read(_libraryPlaylists)
          .where((p) => p.id == selection.id)
          .firstOrNull;
      if (list == null) return;
      final liveHistory = {
        for (final item in ref.read(historyProvider).items)
          item.video.id: item.video,
      };
      if (selection.shuffle == null) {
        _navigateToPage(context, PlaylistScreen.local(list, liveHistory));
      } else if (list.videoIds.isNotEmpty) {
        PlaylistScreen.play(
          ref,
          PlaylistScreen.localDetail(list, liveHistory),
          shuffle: selection.shuffle!,
        );
      }
    }

    ListTile route(IconData icon, String label, Widget page, {String? count}) =>
        ListTile(
          minTileHeight: 48,
          leading: Icon(icon, color: p.inkPrimary),
          title: Text(
            label,
            style: TextStyle(
              color: p.inkPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
          trailing: count == null
              ? Icon(KtuberIcons.chevronRight, color: p.inkSecondary, size: 18)
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      count,
                      style: mediaDigits.copyWith(
                        fontSize: 14,
                        color: p.inkSecondary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      KtuberIcons.chevronRight,
                      color: p.inkSecondary,
                      size: 18,
                    ),
                  ],
                ),
          onTap: () => _navigateToPage(context, page),
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Bạn',
          style: YtTheme.pageTitle.copyWith(color: p.inkPrimary),
        ),
        actions: [
          IconButton(
            icon: const Icon(KtuberIcons.search, size: 22),
            tooltip: 'Tìm kiếm',
            onPressed: () => _navigateToPage(context, SearchScreen.session()),
          ),
          IconButton(
            icon: const Icon(KtuberIcons.settings, size: 22),
            tooltip: 'Cài đặt',
            onPressed: () => _navigateToPage(context, const SettingsScreen()),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          color: p.actionBg,
          backgroundColor: p.surface,
          onRefresh: () => ref
              .read(personalizationSyncProvider.notifier)
              .syncAll(force: true),
          child: ListView(
            primary: true,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              const _Profile(),
              _Section(
                title: 'Lịch sử xem',
                onAll: () => _navigateToPage(context, const HistoryScreen()),
                count: recent.length,
                emptyLabel: history.isEmpty
                    ? 'Chưa có video đã xem'
                    : 'Các video đang xem nằm trong mục Xem tiếp.',
                itemBuilder: (_, i) {
                  final item = recent[i];
                  final video = item.video;
                  final progress = item.watchProgress;
                  return WatchedVideoTap(
                    key: ValueKey(video.id),
                    video: video,
                    child: _Preview(
                      thumb: LibraryThumbnail(
                        url: video.thumbnailUrl,
                        badge: video.duration,
                        progress: progress > 0
                            ? LinearProgressIndicator(
                                value: progress,
                                minHeight: 3,
                                color: p.actionBg,
                                backgroundColor: Colors.white38,
                              )
                            : null,
                      ),
                      title: video.title,
                      metadata: video.author,
                    ),
                  );
                },
              ),
              if (inProgress.isNotEmpty)
                _Section(
                  title: 'Xem tiếp',
                  onAll: null,
                  count: inProgress.length,
                  emptyLabel: '',
                  itemBuilder: (_, i) {
                    final item = inProgress[i];
                    final video = item.video;
                    return WatchedVideoTap(
                      key: ValueKey(video.id),
                      video: video,
                      startPositionMs: item.positionMs,
                      child: _Preview(
                        thumb: LibraryThumbnail(
                          url: video.thumbnailUrl,
                          badge: video.duration,
                          progress: LinearProgressIndicator(
                            value: item.watchProgress,
                            minHeight: 3,
                            color: p.actionBg,
                            backgroundColor: Colors.white38,
                          ),
                        ),
                        title: video.title,
                        metadata: video.author,
                      ),
                    );
                  },
                ),
              _Section(
                title: 'Danh sách phát',
                onAll: lists.isEmpty ? null : showAllLists,
                onAdd: createPlaylist,
                count: lists.length,
                emptyLabel: 'Chưa có danh sách phát',
                itemBuilder: (_, i) {
                  final list = lists[i];
                  final thumbUrl =
                      cover(list)?.thumbnailUrl ?? list.thumbnailUrl;
                  return InkWell(
                    onTap: () => openList(list),
                    child: _Preview(
                      thumb: LibraryThumbnail(
                        url: thumbUrl,
                        fallback: list.id == 'watch_later'
                            ? KtuberIcons.watchLater
                            : list.id == 'liked_videos'
                            ? KtuberIcons.like
                            : KtuberIcons.playlistPlay,
                      ),
                      title: list.title,
                      metadata: '${list.videoCount} video',
                    ),
                  );
                },
              ),
              KtuberGroupedCard(
                margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                children: [
                  route(
                    KtuberIcons.downloadDone,
                    'Video đã tải xuống',
                    const DownloadsScreen(),
                    count: downloads?.toString(),
                  ),
                  ListTile(
                    minTileHeight: 48,
                    leading: Icon(
                      KtuberIcons.subscriptions,
                      color: p.inkPrimary,
                    ),
                    title: Text(
                      'Kênh đã đăng ký',
                      style: TextStyle(
                        color: p.inkPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    trailing: Icon(
                      KtuberIcons.chevronRight,
                      color: p.inkSecondary,
                      size: 18,
                    ),
                    onTap: () =>
                        ref.read(activeTabIndexProvider.notifier).state = 2,
                  ),
                  route(
                    KtuberIcons.trendingUp,
                    'Thịnh hành & BXH Âm nhạc',
                    const TrendingScreen(),
                  ),
                  route(
                    KtuberIcons.waveform,
                    'Bộ Cân Bằng Âm Thanh (EQ)',
                    const EqualizerScreen(),
                  ),
                  route(
                    KtuberIcons.settings,
                    'Cài đặt KTuber',
                    const SettingsScreen(),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Profile extends ConsumerWidget {
  const _Profile();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final auth = ref.watch(authProvider);
    final incognito = ref.watch(incognitoModeProvider);
    final sync = auth.isLoggedIn
        ? ref.watch(personalizationSyncProvider)
        : null;
    final hasPhoto = auth.isLoggedIn && auth.userAvatar?.isNotEmpty == true;
    return KtuberHeroCard(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      flutedAmbient: true,
      child: Row(
        children: [
          CircleAvatar(
            radius: 28,
            backgroundColor: p.surfaceTonal,
            foregroundImage: hasPhoto
                ? CachedNetworkImageProvider(auth.userAvatar!)
                : null,
            onForegroundImageError: hasPhoto ? (_, _) {} : null,
            child: Icon(KtuberIcons.person, size: 28, color: p.inkPrimary),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  auth.isLoggedIn
                      ? auth.userName ?? 'Tài khoản Google'
                      : auth.sessionExpired
                      ? 'Phiên đã hết hạn. Vui lòng đăng nhập lại.'
                      : auth.errorMessage ?? 'Chưa đăng nhập',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.25,
                    color: p.inkPrimary,
                  ),
                ),
                if (auth.isLoggedIn &&
                    auth.channelHandle?.isNotEmpty == true) ...[
                  const SizedBox(height: 2),
                  Text(
                    auth.channelHandle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: p.inkSecondary),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    KtuberPillButton(
                      label: auth.isLoggedIn
                          ? 'Đăng xuất'
                          : auth.sessionExpired
                          ? 'Đăng nhập lại'
                          : 'Đăng nhập',
                      variant: auth.isLoggedIn
                          ? KtuberPillStyle.tonal
                          : KtuberPillStyle.primary,
                      minHeight: 40,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 8,
                      ),
                      onPressed: () async {
                        if (auth.isLoggedIn) {
                          try {
                            await ref.read(authProvider.notifier).logout();
                          } catch (_) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Không thể xóa hết dữ liệu đăng nhập.',
                                  ),
                                ),
                              );
                            }
                          }
                        } else if (ModalRoute.of(context)?.isCurrent != false) {
                          Navigator.of(context, rootNavigator: true).push(
                            MaterialPageRoute<bool>(
                              builder: (_) => const GoogleLoginWebView(),
                              fullscreenDialog: true,
                            ),
                          );
                        }
                      },
                    ),
                    if (auth.isLoggedIn && auth.availableChannels.length >= 2)
                      KtuberPillButton(
                        label: 'Chuyển kênh',
                        variant: KtuberPillStyle.tonal,
                        minHeight: 40,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        icon: const Icon(KtuberIcons.switchAccount, size: 16),
                        onPressed: () => _showChannelSwitcher(
                          context,
                          ref,
                          auth.availableChannels,
                        ),
                      ),
                    if (auth.isLoggedIn && sync != null)
                      KtuberPillButton(
                        label: sync.isSyncing
                            ? 'Đang đồng bộ...'
                            : sync.errorMessage != null
                            ? 'Thử đồng bộ lại'
                            : 'Đồng bộ',
                        variant: KtuberPillStyle.tonal,
                        minHeight: 40,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        icon: sync.isSyncing
                            ? SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: p.inkPrimary,
                                ),
                              )
                            : const Icon(KtuberIcons.refresh, size: 16),
                        onPressed: sync.isSyncing
                            ? null
                            : () => ref
                                  .read(personalizationSyncProvider.notifier)
                                  .syncAll(force: true),
                      ),
                  ],
                ),
                if (sync != null && sync.groupErrors.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Chưa đồng bộ: ${PersonalizationGroup.values.where(sync.groupErrors.containsKey).map((group) => group.label).join(', ')}',
                      style: TextStyle(color: p.danger, fontSize: 13),
                    ),
                  ),
              ],
            ),
          ),
          PopupMenuButton<bool>(
            tooltip: 'Chế độ ẩn danh',
            onSelected: (value) =>
                ref.read(incognitoModeProvider.notifier).state = value,
            itemBuilder: (_) => [
              PopupMenuItem(
                value: !incognito,
                child: Text(
                  incognito ? 'Tắt Chế độ ẩn danh' : 'Bật Chế độ ẩn danh',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showChannelSwitcher(
    BuildContext context,
    WidgetRef ref,
    List<AccountChannel> channels,
  ) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheet) {
        final sp = sheet.palette;
        return KtuberBottomSheetFrame(
          title: 'Chọn kênh YouTube',
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              for (final ch in channels)
                ListTile(
                  leading: CircleAvatar(
                    radius: 20,
                    backgroundColor: sp.surfaceTonal,
                    foregroundImage: ch.userAvatar?.isNotEmpty == true
                        ? CachedNetworkImageProvider(ch.userAvatar!)
                        : null,
                    onForegroundImageError: ch.userAvatar?.isNotEmpty == true
                        ? (_, _) {}
                        : null,
                    child: Icon(
                      KtuberIcons.person,
                      size: 20,
                      color: sp.inkPrimary,
                    ),
                  ),
                  title: Text(
                    ch.userName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: sp.inkPrimary),
                  ),
                  subtitle: Text(
                    [
                      if (ch.channelHandle?.isNotEmpty == true)
                        ch.channelHandle!,
                      if (ch.subscriberCountText?.isNotEmpty == true)
                        ch.subscriberCountText!,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: sp.inkSecondary, fontSize: 12),
                  ),
                  trailing: ch.isSelected
                      ? Icon(
                          KtuberIcons.check,
                          color: sp.navActiveIcon,
                          size: 18,
                        )
                      : null,
                  onTap: () async {
                    Navigator.pop(sheet);
                    await ref.read(authProvider.notifier).switchChannel(ch);
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.count,
    required this.onAll,
    this.onAdd,
    required this.emptyLabel,
    required this.itemBuilder,
  });
  final String title, emptyLabel;
  final int count;
  final VoidCallback? onAll;
  final VoidCallback? onAdd;
  final IndexedWidgetBuilder itemBuilder;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final scaler = MediaQuery.textScalerOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: YtTheme.sectionTitle.copyWith(color: p.inkPrimary),
                ),
              ),
              if (onAdd != null)
                IconButton(
                  tooltip: 'Tạo danh sách phát mới',
                  icon: Icon(KtuberIcons.add, size: 20, color: p.inkPrimary),
                  visualDensity: VisualDensity.compact,
                  onPressed: onAdd,
                ),
              if (onAll != null)
                Flexible(
                  fit: FlexFit.loose,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        elevation: 0,
                        shadowColor: Colors.transparent,
                        shape: const StadiumBorder(),
                        minimumSize: const Size(48, 34),
                        tapTargetSize: MaterialTapTargetSize.padded,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        backgroundColor:
                            Theme.of(context).brightness == Brightness.light
                            ? p.surface
                            : p.surfaceTonal,
                        foregroundColor: p.inkPrimary,
                        side: BorderSide.none,
                      ),
                      onPressed: onAll,
                      child: Text(
                        'Xem tất cả',
                        semanticsLabel: 'Xem tất cả: $title',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (count == 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Text(
              emptyLabel,
              style: TextStyle(color: p.inkSecondary, fontSize: 13),
            ),
          )
        else
          SizedBox(
            height: 108 + scaler.scale(13) * 2.6 + scaler.scale(12) * 1.35,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: count,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) =>
                  SizedBox(width: 152, child: itemBuilder(context, index)),
            ),
          ),
      ],
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({
    required this.thumb,
    required this.title,
    required this.metadata,
  });
  final Widget thumb;
  final String title, metadata;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 152, height: 86, child: thumb),
        const SizedBox(height: 6),
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: p.inkPrimary,
            fontSize: 13,
            height: 1.26,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          metadata,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: mediaDigits.copyWith(color: p.inkSecondary, height: 1.3),
        ),
      ],
    );
  }
}
