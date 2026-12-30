import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../../core/innertube/models/playlist_detail.dart';
import '../../../../core/innertube/models/user_playlist.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../../../core/player/viewport_idle_prefetcher.dart';
import '../../auth/providers/auth_provider.dart';
import '../../feed/presentation/widgets/pagination.dart';
import '../providers/user_playlists_provider.dart';
import '../../history/providers/history_provider.dart';
import '../../player/providers/player_provider.dart';
import '../../../core/theme/ktuber_icons.dart';
import '../../../core/theme/yt_theme.dart';
import '../providers/playlist_provider.dart';
import 'widgets/playlist_item_tile.dart';

class PlaylistScreen extends ConsumerStatefulWidget {
  final String? playlistId;
  final int? initialIndex;
  final String? linkedVideoId;
  final String? localPlaylistId;
  final PlaylistDetail? initialPlaylist;
  final VoidCallback? onPlayAll;
  final VoidCallback? onShuffle;

  const PlaylistScreen({
    super.key,
    this.playlistId,
    this.initialIndex,
    this.linkedVideoId,
    this.localPlaylistId,
    this.initialPlaylist,
    this.onPlayAll,
    this.onShuffle,
  });

  factory PlaylistScreen.local(
    UserPlaylist list,
    Map<String, VideoItem> history,
  ) => PlaylistScreen(
    localPlaylistId: list.id,
    initialPlaylist: list.isRemote || list.remoteVideoIds.isNotEmpty
        ? null
        : localDetail(list, history),
  );

  static PlaylistDetail localDetail(
    UserPlaylist list,
    Map<String, VideoItem> history, {
    bool syncedWithYouTube = false,
  }) {
    VideoItem? savedVideo(String id) => list.entries[id] ?? history[id];
    final firstThumb = list.videoIds.isEmpty
        ? null
        : savedVideo(list.videoIds.first)?.thumbnailUrl;
    return PlaylistDetail(
      id: list.id,
      title: list.title,
      author: (list.isRemote || syncedWithYouTube)
          ? 'YouTube'
          : 'Trên thiết bị',
      thumbnailUrl: (firstThumb != null && firstThumb.isNotEmpty)
          ? firstThumb
          : list.thumbnailUrl,
      videoCountText: '${list.videoCount} video',
      continuationToken: list.continuationToken,
      videos: [
        for (final id in list.videoIds)
          savedVideo(id) ??
              VideoItem(
                id: id,
                title: 'Video · $id',
                author: '',
                duration: '',
                thumbnailUrl: '',
              ),
      ],
    );
  }

  static void play(
    WidgetRef ref,
    PlaylistDetail list, {
    int index = 0,
    bool shuffle = false,
  }) {
    ref
        .read(playerProvider.notifier)
        .playPlaylist(
          list.videos,
          startIndex: index,
          shuffle: shuffle,
          title: list.title,
          playlistId: list.id,
        );
    ref.read(playerExpandedProvider.notifier).state = true;
  }

  @override
  ConsumerState<PlaylistScreen> createState() => _PlaylistScreenState();
}

enum _PlaylistSort {
  defaultOrder('Thứ tự mặc định'),
  titleAsc('Tên A → Z'),
  titleDesc('Tên Z → A'),
  durationAsc('Thời lượng ngắn → dài');

  const _PlaylistSort(this.label);
  final String label;
}

String _normalizePlaylistQuery(String text) {
  const accents = [
    'àáạảãâầấậẩẫăằắặẳẵ',
    'èéẹẻẽêềếệểễ',
    'ìíịỉĩ',
    'òóọỏõôồốộổỗơờớợởỡ',
    'ùúụủũưừứựửữ',
    'ỳýỵỷỹ',
    'đ',
  ];
  var normalized = text.toLowerCase().replaceAll(RegExp('[\u0300-\u036f]'), '');
  for (var i = 0; i < accents.length; i++) {
    normalized = normalized.replaceAll(RegExp('[${accents[i]}]'), 'aeiouyd'[i]);
  }
  return normalized;
}

int _durationSortSeconds(String duration) {
  final parts = duration.trim().split(':').map(int.tryParse).toList();
  if (parts.any((p) => p == null) || parts.length < 2 || parts.length > 3) {
    return 1 << 30;
  }
  if (parts.length == 2) return parts[0]! * 60 + parts[1]!;
  return parts[0]! * 3600 + parts[1]! * 60 + parts[2]!;
}

class _PlaylistScreenState extends ConsumerState<PlaylistScreen> {
  late final (int, String?)? _initialOwner;
  bool _loadingRemoteList = false;
  bool _loadingMoreLocal = false;
  bool _didInitialRemoteLoad = false;
  bool _searching = false;
  String _query = '';
  _PlaylistSort _sort = _PlaylistSort.defaultOrder;
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _initialOwner = ref.read(authProvider).ownerKey;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _maybeLazyLoadRemotePlaylist();
      final id = widget.playlistId;
      if (id != null &&
          widget.initialIndex != null &&
          widget.linkedVideoId == null) {
        ref
            .read(playlistProvider(id).notifier)
            .resolveLink(
              index: widget.initialIndex,
              stillCurrent: () => mounted,
            );
      }
    });
  }

  Future<void> _maybeLazyLoadRemotePlaylist() async {
    final localId = widget.localPlaylistId;
    if (localId == null || _didInitialRemoteLoad) return;
    if (!ref.read(authProvider).isLoggedIn) return;
    final list = ref
        .read(userPlaylistsProvider)
        .where((p) => p.id == localId)
        .firstOrNull;
    if (list == null || list.effectiveRemoteId == null) return;
    if (list.videoIds.isNotEmpty) return;
    if (!list.isRemote && (list.remoteVideoCount ?? 0) <= 0) return;

    _didInitialRemoteLoad = true;
    setState(() => _loadingRemoteList = true);
    try {
      await ref
          .read(userPlaylistsProvider.notifier)
          .syncPlaylistVideos(localId);
    } finally {
      if (mounted) setState(() => _loadingRemoteList = false);
    }
  }

  Future<void> _refreshLocalPlaylist(String localId) async {
    if (!ref.read(authProvider).isLoggedIn) return;
    await ref.read(userPlaylistsProvider.notifier).syncPlaylistVideos(localId);
  }

  Future<void> _loadMoreLocalPlaylist(String localId) async {
    if (_loadingMoreLocal || !ref.read(authProvider).isLoggedIn) return;
    setState(() => _loadingMoreLocal = true);
    try {
      await ref
          .read(userPlaylistsProvider.notifier)
          .syncPlaylistVideos(localId, loadMore: true);
    } finally {
      if (mounted) setState(() => _loadingMoreLocal = false);
    }
  }

  Future<void> _showManagePlaylistDialog(
    BuildContext context,
    UserPlaylist list,
    bool delete,
  ) async {
    var title = list.title;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(delete ? 'Xóa danh sách phát?' : 'Đổi tên danh sách phát'),
        content: delete
            ? Text(list.title)
            : TextFormField(
                autofocus: true,
                initialValue: title,
                onChanged: (value) => title = value.trim(),
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Hủy'),
          ),
          TextButton(
            onPressed: () {
              if (delete || title.isNotEmpty) Navigator.pop(dialog, true);
            },
            child: Text(delete ? 'Xóa' : 'Lưu'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final notifier = ref.read(userPlaylistsProvider.notifier);
    await _runPlaylistMutation(context, () async {
      if (delete) {
        await notifier.deletePlaylist(list.id);
        if (context.mounted) Navigator.maybePop(context);
      } else {
        await notifier.renamePlaylist(list.id, title);
      }
    });
  }

  Future<void> _runPlaylistMutation(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không thể cập nhật danh sách phát.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(authProvider.select((a) => a.ownerKey));
    final isLoggedIn = owner != null;
    final source = widget.initialPlaylist == null && widget.playlistId != null
        ? ref.watch(playlistProvider(widget.playlistId!))
        : null;
    final local = widget.localPlaylistId == null
        ? null
        : ref
              .watch(userPlaylistsProvider)
              .where(
                (list) =>
                    list.id == widget.localPlaylistId &&
                    ((!list.isRemote && list.remoteVideoIds.isEmpty) ||
                        (owner != null && owner == _initialOwner)),
              )
              .firstOrNull;
    final effectivePlaylist = local == null
        ? widget.initialPlaylist ?? source?.playlist
        : PlaylistScreen.localDetail(local, {
            for (final item in ref.watch(historyProvider).items)
              item.video.id: item.video,
          }, syncedWithYouTube: isLoggedIn && local.effectiveRemoteId != null);
    final p = context.palette;
    final brightness = Theme.of(context).brightness;
    final allVideos = effectivePlaylist?.videos ?? const <VideoItem>[];
    final normalizedQuery = _normalizePlaylistQuery(_query).trim();
    final filteredVideos = normalizedQuery.isEmpty
        ? [...allVideos]
        : allVideos
              .where(
                (v) =>
                    _normalizePlaylistQuery(
                      v.title,
                    ).contains(normalizedQuery) ||
                    _normalizePlaylistQuery(v.author).contains(normalizedQuery),
              )
              .toList();
    switch (_sort) {
      case _PlaylistSort.defaultOrder:
        break;
      case _PlaylistSort.titleAsc:
        filteredVideos.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
      case _PlaylistSort.titleDesc:
        filteredVideos.sort(
          (a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()),
        );
      case _PlaylistSort.durationAsc:
        filteredVideos.sort(
          (a, b) => _durationSortSeconds(
            a.duration,
          ).compareTo(_durationSortSeconds(b.duration)),
        );
    }
    final isFilteringOrSorting =
        normalizedQuery.isNotEmpty || _sort != _PlaylistSort.defaultOrder;
    final topBar = AppBar(
      surfaceTintColor: Colors.transparent,
      actions: [
        if (allVideos.isNotEmpty)
          IconButton(
            tooltip: _searching ? 'Đóng tìm kiếm' : 'Tìm trong danh sách phát',
            icon: Icon(_searching ? KtuberIcons.close : KtuberIcons.search),
            onPressed: () {
              setState(() {
                _searching = !_searching;
                if (!_searching) {
                  _query = '';
                  _searchController.clear();
                }
              });
            },
          ),
        if (allVideos.length > 1)
          PopupMenuButton<_PlaylistSort>(
            tooltip: 'Sắp xếp danh sách phát',
            icon: const Icon(KtuberIcons.filter),
            initialValue: _sort,
            onSelected: (value) => setState(() => _sort = value),
            itemBuilder: (_) => [
              for (final option in _PlaylistSort.values)
                PopupMenuItem(
                  value: option,
                  child: Row(
                    children: [
                      Expanded(child: Text(option.label)),
                      if (option == _sort)
                        Icon(
                          KtuberIcons.check,
                          size: 16,
                          color: p.navActiveIcon,
                        ),
                    ],
                  ),
                ),
            ],
          ),
        if (local != null && !local.isDefault)
          PopupMenuButton<bool>(
            tooltip: 'Quản lý danh sách phát',
            onSelected: (delete) =>
                _showManagePlaylistDialog(context, local, delete),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: false,
                child: Text('Đổi tên danh sách phát'),
              ),
              PopupMenuItem(value: true, child: Text('Xóa danh sách phát')),
            ],
          ),
      ],
      title: _searching
          ? TextField(
              key: const ValueKey('playlist_search_field'),
              controller: _searchController,
              autofocus: true,
              onChanged: (value) => setState(() => _query = value),
              decoration: const InputDecoration(
                hintText: 'Tìm trong danh sách phát...',
                border: InputBorder.none,
              ),
            )
          : Text(
              effectivePlaylist?.title ?? 'Danh sách phát',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.inkPrimary, fontSize: 16),
            ),
    );
    if (effectivePlaylist == null) {
      return Scaffold(
        appBar: topBar,
        body: Center(
          child: source == null
              ? const Text('Không tìm thấy danh sách phát')
              : source.isLoading
              ? CircularProgressIndicator(color: p.actionBg)
              : TextButton(
                  onPressed: () => ref
                      .read(playlistProvider(widget.playlistId!).notifier)
                      .loadPlaylist(widget.playlistId!),
                  child: const Text('Tải lại danh sách phát'),
                ),
        ),
      );
    }
    final videos = filteredVideos;
    final activeDetail = isFilteringOrSorting
        ? PlaylistDetail(
            id: effectivePlaylist.id,
            title: effectivePlaylist.title,
            author: effectivePlaylist.author,
            thumbnailUrl: effectivePlaylist.thumbnailUrl,
            videoCountText: effectivePlaylist.videoCountText,
            continuationToken: effectivePlaylist.continuationToken,
            videos: videos,
          )
        : effectivePlaylist;
    final selected = isFilteringOrSorting
        ? null
        : effectivePlaylist.linkedIndex(
            widget.initialIndex,
            widget.linkedVideoId,
          );
    final thumbnail = effectivePlaylist.thumbnailUrl;
    final metadata = [
      effectivePlaylist.author,
      ?effectivePlaylist.videoCountText,
    ].where((e) => e.trim().isNotEmpty).join(' · ');
    final canSyncLocal =
        local != null && isLoggedIn && local.effectiveRemoteId != null;
    final canLoadMoreLocal =
        canSyncLocal &&
        local.continuationToken != null &&
        local.continuationToken!.isNotEmpty;
    final canLoadMoreRemote =
        local == null &&
        source != null &&
        effectivePlaylist.continuationToken?.isNotEmpty == true;
    final hasUnloadedPages = canLoadMoreLocal || canLoadMoreRemote;
    void loadMore() {
      if (canLoadMoreLocal) {
        _loadMoreLocalPlaylist(local.id);
      } else if (canLoadMoreRemote) {
        ref.read(playlistProvider(widget.playlistId!).notifier).loadMore();
      }
    }

    final canDragReorder = local != null && !isFilteringOrSorting;
    final occurrences = <String, int>{};
    final rowKeys = [
      if (canDragReorder)
        for (final video in videos)
          ValueKey((
            local.id,
            video.id,
            occurrences.update(video.id, (n) => n + 1, ifAbsent: () => 0),
          )),
    ];

    Widget action(
      String label,
      IconData icon,
      VoidCallback? activate, {
      required bool primaryAction,
    }) {
      return Expanded(
        child: FilledButton(
          onPressed: activate,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            minimumSize: const Size(44, 48),
            shape: const StadiumBorder(),
            foregroundColor: primaryAction ? p.actionFg : p.inkPrimary,
            backgroundColor: primaryAction
                ? p.actionBg
                : p.chipBackground(brightness),
            side: BorderSide.none,
            textStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 4),
              Flexible(child: Text(label, textAlign: TextAlign.center)),
            ],
          ),
        ),
      );
    }

    final scrollView = CustomScrollView(
      physics: canSyncLocal ? const AlwaysScrollableScrollPhysics() : null,
      slivers: [
        SliverToBoxAdapter(
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [p.surfaceTonal, p.canvas],
              ),
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: ClipRRect(
                          borderRadius: YtTheme.thumbRadius,
                          child: AspectRatio(
                            aspectRatio: 16 / 9,
                            child: ColoredBox(
                              color: p.surface,
                              child: thumbnail != null && thumbnail.isNotEmpty
                                  ? CachedNetworkImage(
                                      imageUrl: thumbnail,
                                      fit: BoxFit.cover,
                                      errorWidget: (_, _, _) => Icon(
                                        KtuberIcons.playlistPlay,
                                        color: p.inkSecondary,
                                        size: 48,
                                      ),
                                    )
                                  : Icon(
                                      KtuberIcons.playlistPlay,
                                      color: p.inkSecondary,
                                      size: 48,
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      effectivePlaylist.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.inkPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.35,
                        height: 1.25,
                      ),
                    ),
                    if (metadata.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        metadata,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.inkSecondary, fontSize: 13),
                      ),
                    ],
                    const SizedBox(height: 16),
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          action(
                            selected == null
                                ? 'Phát tất cả'
                                : 'Phát từ #${selected + 1}',
                            KtuberIcons.play,
                            widget.onPlayAll ??
                                (videos.isEmpty
                                    ? null
                                    : () => PlaylistScreen.play(
                                        ref,
                                        activeDetail,
                                        index: selected ?? 0,
                                      )),
                            primaryAction: true,
                          ),
                          const SizedBox(width: 10),
                          action(
                            'Trộn bài',
                            KtuberIcons.shuffle,
                            widget.onShuffle ??
                                (videos.isEmpty
                                    ? null
                                    : () => PlaylistScreen.play(
                                        ref,
                                        activeDetail,
                                        shuffle: true,
                                      )),
                            primaryAction: false,
                          ),
                        ],
                      ),
                    ),
                    if (hasUnloadedPages && videos.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Phát tất cả áp dụng cho ${videos.length} video đã tải · Cuộn xuống để tải thêm',
                        style: TextStyle(color: p.inkSecondary, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_loadingRemoteList && allVideos.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: CircularProgressIndicator(color: p.actionBg),
              ),
            ),
          )
        else if (videos.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                normalizedQuery.isNotEmpty
                    ? 'Không tìm thấy video phù hợp.'
                    : 'Danh sách phát chưa có video.',
                style: TextStyle(color: p.inkSecondary),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        if (canDragReorder)
          SliverReorderableList(
            itemCount: videos.length,
            onReorder: (oldIndex, newIndex) {
              final target = newIndex > oldIndex ? newIndex - 1 : newIndex;
              if (oldIndex == target) return;
              _runPlaylistMutation(
                context,
                () => ref
                    .read(userPlaylistsProvider.notifier)
                    .reorderVideos(local.id, oldIndex, target),
              );
            },
            itemBuilder: (context, index) {
              final video = videos[index];
              final tile = PlaylistItemTile(
                index: index + 1,
                dragHandle: ReorderableDragStartListener(
                  index: index,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 4, top: 18),
                    child: Icon(
                      Icons.drag_handle,
                      size: 20,
                      color: p.inkSecondary,
                    ),
                  ),
                ),
                onRemove: () => _runPlaylistMutation(
                  context,
                  () => ref
                      .read(userPlaylistsProvider.notifier)
                      .removeVideoFromPlaylist(local.id, video.id),
                ),
                onMove: (offset) => _runPlaylistMutation(
                  context,
                  () => ref
                      .read(userPlaylistsProvider.notifier)
                      .reorderVideos(local.id, index, index + offset),
                ),
                isLast: index == videos.length - 1,
                video: video,
                onPointerDown: () {
                  ref.read(playerProvider.notifier).prefetchPointerDown(video);
                },
                onTap: () {
                  PlaylistScreen.play(ref, activeDetail, index: index);
                },
              );
              return Material(
                key: rowKeys[index],
                color: Colors.transparent,
                child: ViewportPrefetchVideo(video: video, child: tile),
              );
            },
          )
        else
          SliverList(
            delegate: SliverChildBuilderDelegate((context, index) {
              final video = videos[index];
              final originalIndex = local == null
                  ? index
                  : allVideos.indexWhere((v) => v.id == video.id);
              final tile = PlaylistItemTile(
                index: index + 1,
                onRemove: local == null
                    ? null
                    : () => _runPlaylistMutation(
                        context,
                        () => ref
                            .read(userPlaylistsProvider.notifier)
                            .removeVideoFromPlaylist(local.id, video.id),
                      ),
                onMove: local == null || isFilteringOrSorting
                    ? null
                    : (offset) => _runPlaylistMutation(
                        context,
                        () => ref
                            .read(userPlaylistsProvider.notifier)
                            .reorderVideos(
                              local.id,
                              originalIndex,
                              originalIndex + offset,
                            ),
                      ),
                isLast: index == videos.length - 1,
                video: video,
                onPointerDown: () {
                  ref.read(playerProvider.notifier).prefetchPointerDown(video);
                },
                onTap: () {
                  PlaylistScreen.play(ref, activeDetail, index: index);
                },
              );
              return ViewportPrefetchVideo(
                key: ValueKey((video.id, index)),
                video: video,
                child: selected == index
                    ? Semantics(
                        selected: true,
                        child: ColoredBox(color: p.actionTonalBg, child: tile),
                      )
                    : tile,
              );
            }, childCount: videos.length),
          ),
        if (hasUnloadedPages)
          SliverToBoxAdapter(
            child: PageFooter(
              loading: canLoadMoreLocal
                  ? _loadingMoreLocal
                  : source!.isLoadingMore,
              error: source?.errorMessage,
              onMore: loadMore,
            ),
          ),
      ],
    );

    final body = PageScroll(
      onMore: hasUnloadedPages && source?.errorMessage == null
          ? loadMore
          : null,
      child: canSyncLocal
          ? RefreshIndicator(
              color: p.actionBg,
              backgroundColor: p.surface,
              onRefresh: () => _refreshLocalPlaylist(local.id),
              child: scrollView,
            )
          : scrollView,
    );

    return Scaffold(
      appBar: topBar,
      body: ViewportPrefetch(
        eagerInitial: true,
        child: SafeArea(top: false, child: body),
      ),
    );
  }
}
