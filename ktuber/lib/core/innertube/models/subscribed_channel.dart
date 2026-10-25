class SubscribedChannel {
  final String channelId;
  final String title;
  final String? avatarUrl;
  final bool hasNewVideos;

  const SubscribedChannel({
    required this.channelId,
    required this.title,
    this.avatarUrl,
    this.hasNewVideos = false,
  });
}
