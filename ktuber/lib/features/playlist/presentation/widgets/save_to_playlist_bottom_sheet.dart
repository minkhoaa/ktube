import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/user_playlists_provider.dart';

class SaveToPlaylistBottomSheet extends ConsumerStatefulWidget {
  final String videoId;

  const SaveToPlaylistBottomSheet({super.key, required this.videoId});

  @override
  ConsumerState<SaveToPlaylistBottomSheet> createState() =>
      _SaveToPlaylistBottomSheetState();
}

class _SaveToPlaylistBottomSheetState
    extends ConsumerState<SaveToPlaylistBottomSheet> {
  final _titleController = TextEditingController();
  bool _showCreate = false;

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _createPlaylist() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) return;
    final playlist = await ref
        .read(userPlaylistsProvider.notifier)
        .createPlaylist(title);
    await ref
        .read(userPlaylistsProvider.notifier)
        .toggleVideoInPlaylist(playlist.id, widget.videoId);
    if (mounted) {
      _titleController.clear();
      setState(() => _showCreate = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final playlists = ref.watch(userPlaylistsProvider);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Lưu vào danh sách phát',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final playlist in playlists)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(playlist.title),
                          value: playlist.videoIds.contains(widget.videoId),
                          onChanged: (_) => ref
                              .read(userPlaylistsProvider.notifier)
                              .toggleVideoInPlaylist(
                                playlist.id,
                                widget.videoId,
                              ),
                        ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.add),
                        title: const Text('Tạo danh sách phát mới'),
                        onTap: () => setState(() => _showCreate = !_showCreate),
                      ),
                      if (_showCreate)
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _titleController,
                                decoration: const InputDecoration(
                                  hintText: 'Tên danh sách phát',
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: _createPlaylist,
                              icon: const Icon(Icons.check),
                              tooltip: 'Tạo',
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
