import 'discovery_endpoint.dart';

class SessionExpired implements Exception {
  const SessionExpired();
}

typedef AccountProfile = ({String userName, String? userAvatar});

class AccountEndpoint {
  static AccountProfile parse(Json json) {
    if (json['responseContext']?['mainAppWebResponseContext']?['loggedOut'] ==
        true) {
      throw const SessionExpired();
    }
    for (final action in (json['actions'] as List? ?? []).whereType<Map>()) {
      final popup = action['openPopupAction']?['popup'];
      final menu = popup?['multiPageMenuRenderer'];
      final header = menu?['header']?['activeAccountHeaderRenderer'];
      if (header == null) continue;
      final name = DiscoveryEndpoint.label(header['accountName']).trim();
      final handle = DiscoveryEndpoint.label(header['channelHandle']).trim();
      if (name.isEmpty && handle.isEmpty) continue;
      final photos = header['accountPhoto']?['thumbnails'] as List?;
      return (
        userName: name.isEmpty ? handle : name,
        userAvatar: photos?.lastOrNull?['url'] as String?,
      );
    }
    throw const SessionExpired();
  }
}
