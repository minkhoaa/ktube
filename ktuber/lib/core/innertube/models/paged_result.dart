import 'video_item.dart';
import 'subscribed_channel.dart';

class PagedResult<T> {
  final List<T> items;
  final String? continuationToken;
  const PagedResult({required this.items, this.continuationToken});

  PagedResult<T> append(PagedResult<T> next, Object Function(T) key) {
    final seen = items.map(key).toSet();
    return PagedResult(
      items: [...items, ...next.items.where((item) => seen.add(key(item)))],
      continuationToken: next.continuationToken == continuationToken
          ? null
          : next.continuationToken,
    );
  }
}

class SubscriptionsPage extends PagedResult<VideoItem> {
  final List<SubscribedChannel> channels;
  const SubscriptionsPage({
    required super.items,
    super.continuationToken,
    this.channels = const [],
  });
}

enum TrendingTab {
  now('4gIOGgxtb3N0X3BvcHVsYXI%3D'),
  music('4gINGgt5dG1hX2NoYXJ0cw%3D%3D'),
  gaming('4gIcGhpnYW1pbmdfY29ycHVzX21vc3RfcG9wdWxhcg%3D%3D'),
  movies('4gIKGgh0cmFpbGVycw%3D%3D');

  const TrendingTab(this.params);
  final String params;
}

typedef BrowseChip = ({String label, String token});

class HomeVideoShelf {
  final String title;
  final String? subtitle;
  final List<VideoItem> videos;
  final int anchorIndex;

  const HomeVideoShelf({
    required this.title,
    this.subtitle,
    required this.videos,
    this.anchorIndex = 1,
  });

  HomeVideoShelf copyWith({
    String? title,
    String? subtitle,
    List<VideoItem>? videos,
    int? anchorIndex,
  }) => HomeVideoShelf(
    title: title ?? this.title,
    subtitle: subtitle ?? this.subtitle,
    videos: videos ?? this.videos,
    anchorIndex: anchorIndex ?? this.anchorIndex,
  );
}

class HomePage extends PagedResult<VideoItem> {
  final List<BrowseChip> chips;
  final List<VideoItem> shortsShelf;
  final int? shortsShelfAnchorIndex;
  final List<HomeVideoShelf> shelves;
  final bool hasHistoryNudge;
  const HomePage({
    required super.items,
    super.continuationToken,
    this.chips = const [],
    this.shortsShelf = const [],
    this.shortsShelfAnchorIndex,
    this.shelves = const [],
    this.hasHistoryNudge = false,
  });
}
