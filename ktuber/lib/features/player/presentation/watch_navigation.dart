import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/models/video_item.dart';
import '../providers/player_provider.dart';

void openWatch(
  BuildContext context,
  WidgetRef ref,
  VideoItem video, {
  String? localPath,
  int? startPositionMs,
  bool isAudioOnly = false,
}) {
  if (ModalRoute.of(context)?.isCurrent == false) return;
  if (ref.read(playerExpandedProvider) &&
      localPath == null &&
      !ref.read(playerProvider).isOffline &&
      ref.read(playerProvider).currentVideo?.id == video.id) {
    return;
  }
  final player = ref.read(playerProvider.notifier);
  if (localPath == null) {
    player.playVideo(video, startPositionMs: startPositionMs);
  } else {
    player.playOfflineVideo(
      video: video,
      localPath: localPath,
      isAudioOnly: isAudioOnly,
    );
  }
  ref.read(playerExpandedProvider.notifier).state = true;
}
