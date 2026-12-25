import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/innertube/models/user_playlist.dart';
import '../../../../core/innertube/models/video_item.dart';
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
    setState(() => _saving = true);
    try {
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
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không thể lưu vào danh sách phát.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final playlists = ref.watch(userPlaylistsProvider);
    final isLoggedIn = ref.watch(authProvider.select((s) => s.isLoggedIn));
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          clipBehavior: Clip.antiAlias,
          // A pinned title can leave the field a zero-height viewport when
          // a landscape keyboard opens. Let it scroll with the choices.
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            children: [
              const Text(
                'Lưu vào danh sách phát',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              for (final playlist in playlists)
                Row(
                  children: [
                    Expanded(
                      child: CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(playlist.title),
                        value: playlist.videoIds.contains(widget.videoId),
                        onChanged: (_) async {
                          try {
                            await ref
                                .read(userPlaylistsProvider.notifier)
                                .toggleVideoInPlaylist(
                                  playlist.id,
                                  widget.videoId,
                                  video: widget.video,
                                );
                          } catch (_) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Không thể lưu vào danh sách phát.',
                                  ),
                                ),
                              );
                            }
                          }
                        },
                      ),
                    ),
                    if (widget.onOpenPlaylist != null)
                      IconButton(
                        tooltip: 'Mở danh sách phát',
                        icon: const Icon(Icons.playlist_play),
                        onPressed: () {
                          Navigator.pop(context);
                          widget.onOpenPlaylist!(playlist);
                        },
                      ),
                  ],
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.add),
                title: const Text('Tạo danh sách phát mới'),
                onTap: _saving
                    ? null
                    : () => setState(() => _showCreate = !_showCreate),
              ),
              if (_showCreate) ...[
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
                        icon: const Icon(Icons.check),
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
                          ChoiceChip(
                            label: Text(label),
                            selected: _privacyStatus == value,
                            onSelected: _saving
                                ? null
                                : (selected) {
                                    if (selected) {
                                      setState(() => _privacyStatus = value);
                                    }
                                  },
                          ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
