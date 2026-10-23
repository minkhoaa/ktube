import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/innertube/models/video_item.dart';
import '../../player/providers/player_provider.dart';

final feedProvider = FutureProvider.autoDispose<List<VideoItem>>((ref) async {
  final client = ref.watch(innertubeClientProvider);
  return client.getHomeFeed();
});
