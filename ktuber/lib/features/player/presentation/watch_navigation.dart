import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../../core/player/pip_controller.dart';
import '../providers/player_provider.dart';
import 'video_player_view.dart';

/// A pushed Watch temporarily owns the shell's one main playback surface.
/// Only the route changes; playback, prefetch and PiP still use the same player.
final pushedWatchProvider =
    StateProvider<({Route<void> route, bool restoreExpanded})?>((_) => null);

void openWatch(
  BuildContext context,
  WidgetRef ref,
  VideoItem video, {
  String? localPath,
}) {
  final source = ModalRoute.of(context);
  // Ignore a second tap from a route already covered by the first push.
  if (source?.isCurrent == false) return;
  final expanded = ref.read(playerExpandedProvider.notifier);
  final wasExpanded = expanded.state;
  final player = ref.read(playerProvider.notifier);
  if (localPath == null) {
    player.playVideo(video);
  } else {
    player.playOfflineVideo(video: video, localPath: localPath);
  }
  expanded.state = true;
  if (source == null || source.isFirst) return;

  final navigator = Navigator.of(context);
  final scope = ProviderScope.containerOf(context, listen: false);
  final previous = ref.read(pushedWatchProvider);
  final restoreExpanded = previous?.restoreExpanded ?? wasExpanded;
  final route = PageRouteBuilder<void>(
    settings: const RouteSettings(name: '/watch'),
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (context, _, _) => Scaffold(
      backgroundColor: Colors.black,
      body: VideoPlayerView(
        onCollapse: () {
          if (ModalRoute.of(context)?.isCurrent == true) {
            Navigator.of(context).pop();
          }
        },
      ),
    ),
  );
  ref.read(pushedWatchProvider.notifier).state = (
    route: route,
    restoreExpanded: restoreExpanded,
  );
  navigator.push(route).then((_) {
    if (!navigator.mounted || scope.read(pushedWatchProvider)?.route != route) {
      return;
    }
    scope.read(pushedWatchProvider.notifier).state = null;
    // System PiP intentionally returns to the shell. Keep Watch expanded
    // there on PiP exit, as for playback launched from Home.
    expanded.state = restoreExpanded || scope.read(isInPipModeProvider);
  });

  // Search -> Watch A -> Channel -> Watch B retains both source screens,
  // not a second player for the same session below Channel.
  final old = previous?.route;
  if (old != null && old.navigator == navigator && old.isActive) {
    navigator.removeRoute(old);
  }
}
