import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/innertube/models/user_playlist.dart';
import '../../../../core/innertube/models/video_item.dart';
import '../../../../core/theme/ktuber_icons.dart';
import '../../../../core/theme/ktuber_surfaces.dart';
import '../../../../core/theme/yt_theme.dart';
import '../../../auth/providers/auth_provider.dart';
import '../../providers/user_playlists_provider.dart';

class SaveToPlaylistBottomSheet extends ConsumerStatefulWidget {
  final String videoId;

  final VideoItem? video;
  final ValueChanged<UserPlaylist>? onOpenPlaylist;

  const SaveToPlaylistBottomSheet({
    super.key,
    required this.videoId,
    this.video,
    this.onOpenPlaylist,
  });

  @override
  ConsumerState<SaveToPlaylistBottomSheet> createState() =>
      _SaveToPlaylistBottomSheetState();
}

class _SaveToPlaylistBottomSheetState
    extends ConsumerState<SaveToPlaylistBottomSheet> {
  final _titleController = TextEditingController();
  bool _showCreate = false;
  bool _saving = false;
  final _errorKey = GlobalKey();
  bool _failed = false;
  String? _failedPlaylistId;
  String _privacyStatus = 'PRIVATE';

  static const _privacyOptions = <(String, String)>[
    ('PRIVATE', 'Riêng tư'),
    ('UNLISTED', 'Không công khai'),
    ('PUBLIC', 'Công khai'),
  ];

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _createPlaylist() async {
    final title = _titleController.text.trim();
    if (title.isEmpty || _saving) return;
    await _runSavePlaylistAction(() async {
      await ref
          .read(userPlaylistsProvider.notifier)
          .createPlaylist(
            title,
            withVideoId: widget.videoId,
            video: widget.video,
            privacyStatus: _privacyStatus,
          );
      if (mounted) {
        _titleController.clear();
        setState(() {
          _showCreate = false;
          _privacyStatus = 'PRIVATE';
        });
      }
    });
  }

  Future<void> _runSavePlaylistAction(
    Future<void> Function() action, {
    String? playlistId,
  }) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _failedPlaylistId = playlistId;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_errorKey.currentContext case final errorContext?) {
            Scrollable.ensureVisible(errorContext);
          }
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final playlists = ref.watch(userPlaylistsProvider);
    final isLoggedIn = ref.watch(authProvider.select((s) => s.isLoggedIn));
    Widget errorBanner() => Padding(
      key: _errorKey,
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        liveRegion: true,
        child: Text(
          'Không thể lưu vào danh sách phát. Vui lòng thử lại.',
          style: TextStyle(color: context.palette.danger),
        ),
      ),
    );
    final p = context.palette;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: KtuberBottomSheetFrame(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Semantics(
                header: true,
                child: Text(
                  'Lưu vào danh sách phát',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: p.inkPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.25,
                  ),
                ),
              ),
            ),
            for (final playlist in playlists) ...[
              Row(
                children: [
                  Expanded(
                    child: CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(playlist.title),
                      value: playlist.videoIds.contains(widget.videoId),
                      onChanged: _saving
                          ? null
                          : (_) => _runSavePlaylistAction(
                              () => ref
                                  .read(userPlaylistsProvider.notifier)
                                  .toggleVideoInPlaylist(
                                    playlist.id,
                                    widget.videoId,
                                    video: widget.video,
                                  ),
                              playlistId: playlist.id,
                            ),
                    ),
                  ),
                  if (widget.onOpenPlaylist != null)
                    IconButton(
                      tooltip: 'Mở danh sách phát',
                      icon: const Icon(KtuberIcons.playlistPlay),
                      onPressed: () {
                        Navigator.pop(context);
                        widget.onOpenPlaylist!(playlist);
                      },
                    ),
                ],
              ),
              if (_failed && _failedPlaylistId == playlist.id) errorBanner(),
            ],
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(KtuberIcons.add),
              title: const Text('Tạo danh sách phát mới'),
              onTap: _saving
                  ? null
                  : () => setState(() => _showCreate = !_showCreate),
            ),
            if (_showCreate) ...[
              if (_failed && _failedPlaylistId == null) errorBanner(),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _titleController,
                      enabled: !_saving,
                      autofocus: true,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _createPlaylist(),
                      decoration: const InputDecoration(
                        hintText: 'Tên danh sách phát',
                      ),
                    ),
                  ),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _titleController,
                    builder: (context, value, _) => IconButton(
                      onPressed: _saving || value.text.trim().isEmpty
                          ? null
                          : _createPlaylist,
                      icon: const Icon(KtuberIcons.check),
                      tooltip: 'Tạo',
                    ),
                  ),
                ],
              ),
              if (isLoggedIn)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final (value, label) in _privacyOptions)
                        KtuberChoicePill(
                          label: label,
                          selected: _privacyStatus == value,
                          enabled: !_saving,
                          onSelected: _saving
                              ? null
                              : () => setState(() => _privacyStatus = value),
                        ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
