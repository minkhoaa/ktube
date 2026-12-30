import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/providers/player_provider.dart'
    show innertubeClientProvider;

final incognitoModeProvider = StateNotifierProvider<StateController<bool>, bool>(
  (ref) {
    final mode = StateController(false);
    mode.addListener((enabled) {
      try {
        ref.read(innertubeClientProvider).setIncognitoMode(enabled);
      } catch (_) {
      }
    }, fireImmediately: false);
    return mode;
  },
);
