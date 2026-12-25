import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/navigation/tab_reselect.dart';
import '../../../core/innertube/endpoints/account_endpoint.dart';
import '../../../core/innertube/models/user_playlist.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../auth/providers/auth_provider.dart';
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

void _push(BuildContext context, Widget page) {
  if (ModalRoute.of(context)?.isCurrent == false) return;
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
}

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    scrollToTopOnReselect(ref, 3);
    final history = ref.watch(historyProvider.select((s) => s.items));
    final lists = ref.watch(userPlaylistsProvider);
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
    final byId = {for (final item in history) item.video.id: item.video};

    VideoItem? savedVideo(UserPlaylist list, String id) =>
        list.entries[id] ?? byId[id];
    VideoItem? cover(UserPlaylist list) =>
        list.videoIds.isEmpty ? null : savedVideo(list, list.videoIds.first);
    void openList(UserPlaylist list) =>
        _push(context, PlaylistScreen.local(list, byId));

    void showAllLists() {
      showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        useSafeArea: true,
        backgroundColor: const Color(0xff212121),
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          top: false,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: lists.length,
            itemBuilder: (_, i) {
              final list = lists[i];
              return ListTile(
                leading: const Icon(Icons.playlist_play),
                title: Text(
                  list.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text('${list.videoCount} video', style: mediaDigits),
                trailing: list.videoIds.isEmpty
                    ? null
                    : PopupMenuButton<bool>(
                        tooltip: 'Phát ${list.title}',
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: false,
                            child: Text('Phát tất cả'),
                          ),
                          PopupMenuItem(value: true, child: Text('Trộn bài')),
                        ],
                        onSelected: (shuffle) {
                          Navigator.pop(sheet);
                          PlaylistScreen.play(
                            ref,
                            PlaylistScreen.localDetail(list, byId),
                            shuffle: shuffle,
                          );
                        },
                      ),
                onTap: () {
                  Navigator.pop(sheet);
                  openList(list);
                },
              );
            },
          ),
        ),
      );
    }

    ListTile route(IconData icon, String label, Widget page, {String? count}) =>
        ListTile(
          minTileHeight: 50,
          leading: Icon(icon),
          title: Text(
            label,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
          ),
          trailing: count == null
              ? const Icon(Icons.chevron_right, color: libraryMuted)
              : Text(count, style: mediaDigits.copyWith(fontSize: 14)),
          onTap: () => _push(context, page),
        );

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Bạn',
          style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: 'Tìm kiếm',
            onPressed: () => _push(context, SearchScreen.session()),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Cài đặt',
            onPressed: () => _push(context, const SettingsScreen()),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          color: const Color(0xffff0033),
          onRefresh: () =>
              ref.read(personalizationSyncProvider.notifier).syncAll(force: true),
          child: ListView(
            primary: true,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 16),
            children: [
            const _Profile(),
            _Section(
              title: 'Lịch sử xem',
              onAll: () => _push(context, const HistoryScreen()),
              count: history.length,
              emptyLabel: 'Chưa có video đã xem',
              itemBuilder: (_, i) {
                final item = history[i];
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
                              color: const Color(0xFFFF0033),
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
            _Section(
              title: 'Danh sách phát',
              onAll: lists.isEmpty ? null : showAllLists,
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
                          ? Icons.schedule
                          : list.id == 'liked_videos'
                          ? Icons.thumb_up_outlined
                          : Icons.playlist_play_rounded,
                    ),
                    title: list.title,
                    metadata: '${list.videoCount} video',
                  ),
                );
              },
            ),
            const Divider(color: Color(0x14ffffff), height: 16),
            route(
              Icons.download_done_rounded,
              'Video đã tải xuống',
              const DownloadsScreen(),
              count: downloads?.toString(),
            ),
            ListTile(
              minTileHeight: 50,
              leading: const Icon(Icons.subscriptions_outlined),
              title: const Text('Kênh đã đăng ký'),
              trailing: const Icon(Icons.chevron_right, color: libraryMuted),
              onTap: () => ref.read(activeTabIndexProvider.notifier).state = 2,
            ),
            route(
              Icons.trending_up_rounded,
              'Thịnh hành & BXH Âm nhạc',
              const TrendingScreen(),
            ),
            route(
              Icons.graphic_eq_rounded,
              'Bộ Cân Bằng Âm Thanh (EQ)',
              const EqualizerScreen(),
            ),
            route(
              Icons.settings_outlined,
              'Cài đặt KTuber',
              const SettingsScreen(),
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
    final auth = ref.watch(authProvider);
    final sync = auth.isLoggedIn ? ref.watch(personalizationSyncProvider) : null;
    final hasPhoto = auth.isLoggedIn && auth.userAvatar?.isNotEmpty == true;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          CircleAvatar(
            radius: 28,
            backgroundColor: const Color(0xff272727),
            foregroundImage: hasPhoto
                ? CachedNetworkImageProvider(auth.userAvatar!)
                : null,
            onForegroundImageError: hasPhoto ? (_, _) {} : null,
            child: const Icon(
              Icons.person_outline,
              size: 30,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 16),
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
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (auth.isLoggedIn &&
                    auth.channelHandle?.isNotEmpty == true) ...[
                  const SizedBox(height: 2),
                  Text(
                    auth.channelHandle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: libraryMuted),
                  ),
                ],
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(44, 36),
                        backgroundColor: auth.isLoggedIn
                            ? Theme.of(context).colorScheme.surfaceContainer
                            : Theme.of(context).colorScheme.onSurface,
                        foregroundColor: auth.isLoggedIn
                            ? Theme.of(context).colorScheme.onSurface
                            : Theme.of(context).scaffoldBackgroundColor,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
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
                      child: Text(
                        auth.isLoggedIn ? 'Đăng xuất' : 'Đăng nhập',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (auth.isLoggedIn && auth.availableChannels.length >= 2)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(44, 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          side: BorderSide(
                            color: Theme.of(context).dividerColor,
                          ),
                          foregroundColor: Theme.of(
                            context,
                          ).colorScheme.onSurface,
                        ),
                        onPressed: () => _showChannelSwitcher(
                          context,
                          ref,
                          auth.availableChannels,
                        ),
                        icon: const Icon(
                          Icons.switch_account_outlined,
                          size: 16,
                        ),
                        label: const Text(
                          'Chuyển kênh',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    if (auth.isLoggedIn && sync != null)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(44, 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          side: BorderSide(
                            color: Theme.of(context).dividerColor,
                          ),
                          foregroundColor: Theme.of(
                            context,
                          ).colorScheme.onSurface,
                        ),
                        onPressed: sync.isSyncing
                            ? null
                            : () => ref
                                  .read(personalizationSyncProvider.notifier)
                                  .syncAll(force: true),
                        icon: sync.isSyncing
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.sync_rounded, size: 16),
                        label: Text(
                          sync.isSyncing
                              ? 'Đang đồng bộ...'
                              : sync.errorMessage != null
                              ? 'Thử đồng bộ lại'
                              : 'Đồng bộ',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ],
            ),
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
      backgroundColor: const Color(0xff212121),
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text(
                'Chọn kênh YouTube',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
            for (final ch in channels)
              ListTile(
                leading: CircleAvatar(
                  radius: 20,
                  backgroundColor: const Color(0xff2f2f2f),
                  foregroundImage: ch.userAvatar?.isNotEmpty == true
                      ? CachedNetworkImageProvider(ch.userAvatar!)
                      : null,
                  onForegroundImageError: ch.userAvatar?.isNotEmpty == true
                      ? (_, _) {}
                      : null,
                  child: const Icon(Icons.person_outline, size: 20),
                ),
                title: Text(
                  ch.userName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    if (ch.channelHandle?.isNotEmpty == true) ch.channelHandle!,
                    if (ch.subscriberCountText?.isNotEmpty == true)
                      ch.subscriberCountText!,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: libraryMuted, fontSize: 12),
                ),
                trailing: ch.isSelected
                    ? const Icon(Icons.check_rounded, color: Color(0xffff0033))
                    : null,
                onTap: () async {
                  Navigator.pop(sheet);
                  await ref.read(authProvider.notifier).switchChannel(ch);
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.count,
    required this.onAll,
    required this.emptyLabel,
    required this.itemBuilder,
  });
  final String title, emptyLabel;
  final int count;
  final VoidCallback? onAll;
  final IndexedWidgetBuilder itemBuilder;
  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                  ),
                ),
              ),
              if (onAll != null)
                Flexible(
                  fit: FlexFit.loose,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(44, 32),
                        side: BorderSide(color: Theme.of(context).dividerColor),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        foregroundColor: Theme.of(
                          context,
                        ).colorScheme.onSurface,
                      ),
                      onPressed: onAll,
                      child: Text(
                        'Xem tất cả',
                        semanticsLabel: 'Xem tất cả: $title',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12),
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
              style: const TextStyle(color: libraryMuted, fontSize: 13),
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
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(width: 152, height: 86, child: thumb),
      const SizedBox(height: 6),
      Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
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
        style: mediaDigits.copyWith(height: 1.3),
      ),
    ],
  );
}
