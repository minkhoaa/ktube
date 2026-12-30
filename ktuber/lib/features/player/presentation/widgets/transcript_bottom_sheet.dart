import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/innertube/models/caption_track.dart';
import '../../../settings/providers/settings_provider.dart';
import '../../providers/player_provider.dart';
import 'player_more_options_sheet.dart';

class TranscriptBottomSheet extends ConsumerWidget {
  const TranscriptBottomSheet({super.key, required this.videoId});

  final String videoId;

  static Future<void> show(BuildContext context, String videoId) =>
      showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (_) => TranscriptBottomSheet(videoId: videoId),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (id, tracks, primary, attempt) = ref.watch(
      playerProvider.select(
        (s) => (
          s.currentVideo?.id,
          s.captionTracks,
          s.selectedCaptionTrack,
          s.sourceAttemptId,
        ),
      ),
    );
    final language = ref.watch(
      settingsProvider.select((s) => s.captionLanguageCode),
    );
    final track = id == videoId && tracks.isNotEmpty
        ? primary ?? CaptionTrack.preferred(tracks, language)
        : null;
    return SafeArea(
      top: false,
      child: FractionallySizedBox(
        heightFactor: .88,
        child: Column(
          children: [
            ListTile(
              title: const Text('Bản chép lời'),
              trailing: CloseButton(
                onPressed: () => Navigator.maybePop(context),
              ),
            ),
            Expanded(
              child: track == null
                  ? Center(
                      child: Text(
                        id != videoId
                            ? 'Video đã thay đổi'
                            : 'Video này không có bản chép lời',
                      ),
                    )
                  : _TranscriptTrack(
                      key: ValueKey((videoId, attempt, track.url)),
                      track: track,
                      videoId: videoId,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TranscriptTrack extends ConsumerStatefulWidget {
  const _TranscriptTrack({
    super.key,
    required this.track,
    required this.videoId,
  });
  final CaptionTrack track;
  final String videoId;

  @override
  ConsumerState<_TranscriptTrack> createState() => _TranscriptTrackState();
}

class _TranscriptTrackState extends ConsumerState<_TranscriptTrack> {
  static const _rowHeight = 72.0;
  final _scroll = ScrollController();
  final _search = TextEditingController();
  late Future<List<CaptionLine>> _lines;

  @override
  void initState() {
    super.initState();
    _lines = _loadTranscriptLines();
  }

  Future<List<CaptionLine>> _loadTranscriptLines() {
    final state = ref.read(playerProvider);
    if (state.selectedCaptionTrack?.url == widget.track.url &&
        state.captionLines.isNotEmpty) {
      return Future.value(state.captionLines);
    }
    return ref.read(playerProvider.notifier).loadTranscript(widget.track);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<CaptionLine>>(
    future: _lines,
    builder: (context, result) {
      if (result.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      final lines = result.data;
      if (lines == null || lines.isEmpty) {
        return Center(
          child: TextButton(
            onPressed: () {
              final pending = _loadTranscriptLines();
              setState(() {
                _lines = pending;
              });
            },
            child: const Text('Không thể tải bản chép lời · Thử lại'),
          ),
        );
      }
      return Consumer(
        builder: (context, ref, _) {
          final active = ref.watch(
            playerProvider.select((s) => findActiveCaption(lines, s.position)),
          );
          final query = _search.text.trim().toLowerCase();
          final shown = query.isEmpty
              ? lines
              : lines
                    .where((line) => line.text.toLowerCase().contains(query))
                    .toList();
          final index = active == null ? -1 : shown.indexOf(active);
          return LayoutBuilder(
            builder: (context, constraints) {
              return Column(
                children: [
                  if (constraints.maxHeight >= 110)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: TextField(
                        controller: _search,
                        decoration: const InputDecoration(
                          labelText: 'Tìm trong bản chép lời',
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: (_) {
                          if (_scroll.hasClients) _scroll.jumpTo(0);
                          setState(() {});
                        },
                      ),
                    ),
                  if (constraints.maxHeight >= 160)
                    TextButton(
                      onPressed: index < 0
                          ? null
                          : () {
                              if (!_scroll.hasClients) return;
                              _scroll.jumpTo(
                                (index * _rowHeight).clamp(
                                  0.0,
                                  _scroll.position.maxScrollExtent,
                                ),
                              );
                            },
                      child: const Text('Đồng bộ vị trí'),
                    ),
                  Expanded(
                    child: shown.isEmpty
                        ? const Center(
                            child: Text('Không tìm thấy câu phù hợp'),
                          )
                        : ListView.builder(
                            controller: _scroll,
                            itemExtent: _rowHeight,
                            itemCount: shown.length,
                            itemBuilder: (context, i) {
                              final cue = shown[i];
                              return ListTile(
                                selected: identical(cue, active),
                                selectedTileColor: Theme.of(
                                  context,
                                ).colorScheme.secondaryContainer,
                                leading: Text(
                                  formatPlayerTime(cue.start, padMinutes: true),
                                ),
                                title: Tooltip(
                                  message: cue.text,
                                  child: Text(
                                    cue.text,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                onTap: () {
                                  if (ref
                                          .read(playerProvider)
                                          .currentVideo
                                          ?.id ==
                                      widget.videoId) {
                                    ref
                                        .read(playerProvider.notifier)
                                        .seek(cue.start);
                                  }
                                },
                              );
                            },
                          ),
                  ),
                ],
              );
            },
          );
        },
      );
    },
  );
}
