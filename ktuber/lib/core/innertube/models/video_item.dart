class VideoItem {
  final String id;
  final String title;
  final String author;
  final String duration;
  final String thumbnailUrl;
  final String? viewCount;
  final String? publishedTime;
  final String? channelId;
  final String? channelAvatarUrl;

  const VideoItem({
    required this.id,
    required this.title,
    required this.author,
    required this.duration,
    required this.thumbnailUrl,
    this.viewCount,
    this.publishedTime,
    this.channelId,
    this.channelAvatarUrl,
  });

  factory VideoItem.fromRenderer(Map<String, dynamic> json) {
    final videoId = json['videoId'] as String? ?? '';
    
    // Title
    String title = '';
    if (json.containsKey('title')) {
      final titleObj = json['title'];
      if (titleObj is Map<String, dynamic>) {
        if (titleObj.containsKey('runs') && (titleObj['runs'] as List).isNotEmpty) {
          title = (titleObj['runs'][0] as Map)['text'] as String? ?? '';
        } else if (titleObj.containsKey('simpleText')) {
          title = titleObj['simpleText'] as String? ?? '';
        }
      }
    }

    // Author / Channel
    String author = '';
    String channelId = '';
    if (json.containsKey('ownerText')) {
      final owner = json['ownerText'];
      if (owner is Map && owner.containsKey('runs') && (owner['runs'] as List).isNotEmpty) {
        author = (owner['runs'][0] as Map)['text'] as String? ?? '';
      }
    } else if (json.containsKey('shortBylineText')) {
      final byline = json['shortBylineText'];
      if (byline is Map && byline.containsKey('runs') && (byline['runs'] as List).isNotEmpty) {
        author = (byline['runs'][0] as Map)['text'] as String? ?? '';
      }
    }

    // Duration
    String duration = '';
    if (json.containsKey('lengthText')) {
      final len = json['lengthText'];
      if (len is Map) {
        duration = len['simpleText'] as String? ?? '';
      }
    }

    // Thumbnail
    String thumbnailUrl = '';
    if (json.containsKey('thumbnail') && json['thumbnail'] is Map) {
      final thumbs = json['thumbnail']['thumbnails'] as List?;
      if (thumbs != null && thumbs.isNotEmpty) {
        thumbnailUrl = (thumbs.last as Map)['url'] as String? ?? '';
      }
    }

    // Views
    String? viewCount;
    if (json.containsKey('viewCountText') && json['viewCountText'] is Map) {
      viewCount = json['viewCountText']['simpleText'] as String?;
    }

    // Published
    String? publishedTime;
    if (json.containsKey('publishedTimeText') && json['publishedTimeText'] is Map) {
      publishedTime = json['publishedTimeText']['simpleText'] as String?;
    }

    return VideoItem(
      id: videoId,
      title: title,
      author: author,
      duration: duration,
      thumbnailUrl: thumbnailUrl,
      viewCount: viewCount,
      publishedTime: publishedTime,
      channelId: channelId,
    );
  }
}
