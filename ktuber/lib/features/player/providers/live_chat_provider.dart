import 'dart:async';
import 'dart:collection';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/innertube/models/live_chat_item.dart';
import 'player_provider.dart';

typedef LiveChatFetcher = Future<LiveChatResponse> Function(String);

enum LiveChatStatus { connecting, unavailable, connected, reconnecting, ended }

final liveChatProvider = ChangeNotifierProvider.autoDispose
    .family<LiveChatSession, String>((ref, videoId) {
      final active = ref.watch(
        playerProvider.select(
          (s) => s.currentVideo?.id == videoId && !s.isIdle,
        ),
      );
      if (active) ref.keepAlive();
      return LiveChatSession(canPoll: active);
    });

class LiveChatSession extends ChangeNotifier with WidgetsBindingObserver {
  LiveChatSession({bool canPoll = true}) : _canPoll = canPoll;

  final bool _canPoll;
  final _items = <LiveChatItem>[];
  late final messages = UnmodifiableListView(_items);
  LiveChatFetcher? _fetch;
  String? _continuation;
  String? get continuation => _continuation;
  Timer? _timer;
  bool _disposed = false;
  bool _inFlight = false;
  bool _resumed = true;
  int _panels = 0;
  bool _away = false;
  bool get isAway => _away;
  int _unseen = 0;
  int get unseen => _unseen;
  LiveChatStatus _status = LiveChatStatus.connecting;
  LiveChatStatus get status => _status;
  bool get isEnded => status == LiveChatStatus.ended;

  void attach() {
    if (_disposed || !_canPoll) return;
    _panels++;
    if (_panels == 1 && !_inFlight && _resumed && _continuation != null) {
      _scheduleNextPoll();
    }
  }

  void detach() {
    if (_disposed || _panels == 0) return;
    if (--_panels == 0) _timer?.cancel();
  }

  void start(String? token, LiveChatFetcher fetch) {
    if (_disposed || !_canPoll || _fetch != null) return;
    if (token == null || token.isEmpty) {
      if (_status != LiveChatStatus.unavailable) {
        _status = LiveChatStatus.unavailable;
        notifyListeners();
      }
      return;
    }
    _fetch = fetch;
    _continuation = token;
    _status = LiveChatStatus.connecting;
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _resumed =
        (binding.lifecycleState ?? AppLifecycleState.resumed) ==
        AppLifecycleState.resumed;
    notifyListeners();
    unawaited(_pollLiveChatMessages());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_resumed == resumed) return;
    _resumed = resumed;
    _timer?.cancel();
    if (resumed) unawaited(_pollLiveChatMessages());
  }

  void setAway(bool value) {
    if (_disposed || _away == value) return;
    _away = value;
    if (!value) _unseen = 0;
    notifyListeners();
  }

  Future<void> _pollLiveChatMessages() async {
    final token = _continuation;
    final fetch = _fetch;
    if (_disposed ||
        _inFlight ||
        !_resumed ||
        _panels == 0 ||
        token == null ||
        fetch == null) {
      return;
    }
    _inFlight = true;
    try {
      final page = await fetch(token);
      if (_disposed) return;
      final ids = _items.map((m) => m.id).toSet();
      final incoming = page.messages
          .where((m) => m.id.isEmpty || ids.add(m.id))
          .toList();
      _items.addAll(incoming);
      if (_away) _unseen += incoming.length;
      if (_items.length > 250) _items.removeRange(0, _items.length - 250);
      final next = page.continuationToken;
      _continuation = next == null || next.isEmpty ? null : next;
      _status = _continuation == null
          ? LiveChatStatus.ended
          : LiveChatStatus.connected;
    } catch (_) {
      if (_disposed) return;
      _status = LiveChatStatus.reconnecting;
    } finally {
      _inFlight = false;
    }
    if (_resumed && _panels > 0 && _continuation != null) _scheduleNextPoll();
    notifyListeners();
  }

  void _scheduleNextPoll() {
    _timer?.cancel();
    _timer = Timer(
      Duration(seconds: _status == LiveChatStatus.reconnecting ? 8 : 4),
      _pollLiveChatMessages,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    if (_fetch != null) WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }
}
