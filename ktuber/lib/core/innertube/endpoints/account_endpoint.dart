import 'discovery_endpoint.dart';

class SessionExpired implements Exception {
  const SessionExpired();
}

typedef AccountProfile = ({
  String userName,
  String? channelHandle,
  String? userAvatar,
});

class AccountChannel {
  final String? pageId;
  final String userName;
  final String? channelHandle;
  final String? userAvatar;
  final String? subscriberCountText;
  final bool isSelected;

  const AccountChannel({
    this.pageId,
    required this.userName,
    this.channelHandle,
    this.userAvatar,
    this.subscriberCountText,
    this.isSelected = false,
  });

  /// Stable identity key for comparing channels (empty string for primary).
  String get key => pageId ?? '';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AccountChannel &&
          pageId == other.pageId &&
          userName == other.userName &&
          channelHandle == other.channelHandle &&
          isSelected == other.isSelected;

  @override
  int get hashCode => Object.hash(pageId, userName, channelHandle, isSelected);
}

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
        channelHandle: handle.isEmpty ? null : handle,
        userAvatar: photos?.lastOrNull?['url'] as String?,
      );
    }
    throw const SessionExpired();
  }

  /// Parses `account/accounts_list` response into primary + Brand Account
  /// channels.
  static List<AccountChannel> parseAccountsList(Json json) {
    if (json['responseContext']?['mainAppWebResponseContext']?['loggedOut'] ==
        true) {
      throw const SessionExpired();
    }
    final channels = <AccountChannel>[];

    void visit(dynamic node) {
      if (node is List) {
        for (final item in node) {
          visit(item);
        }
        return;
      }
      if (node is! Map) return;

      final renderer = node['accountItemRenderer'];
      if (renderer is Map) {
        final name = DiscoveryEndpoint.label(renderer['accountName']).trim();
        final handle =
            DiscoveryEndpoint.label(renderer['channelHandle']).trim();
        if (name.isNotEmpty || handle.isNotEmpty) {
          final photos = renderer['accountPhoto']?['thumbnails'] as List?;
          final byline =
              DiscoveryEndpoint.label(renderer['accountByline']).trim();
          final isSelected = renderer['isSelected'] == true;
          String? pageId;
          final tokens =
              renderer['serviceEndpoint']?['selectActiveIdentityEndpoint']?['supportedTokens'];
          if (tokens is List) {
            for (final token in tokens.whereType<Map>()) {
              final pid = token['pageIdToken']?['pageId'];
              if (pid is String && pid.isNotEmpty) {
                pageId = pid;
                break;
              }
            }
          }
          channels.add(
            AccountChannel(
              pageId: pageId,
              userName: name.isEmpty ? handle : name,
              channelHandle: handle.isEmpty ? null : handle,
              userAvatar: photos?.lastOrNull?['url'] as String?,
              subscriberCountText: byline.isEmpty ? null : byline,
              isSelected: isSelected,
            ),
          );
        }
        return;
      }

      for (final value in node.values) {
        visit(value);
      }
    }

    visit(json);
    return channels;
  }
}
