import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/player/player_state.dart';

void main() {
  test('KtuberPlayerState initializes correctly and transitions states', () {
    const initialState = KtuberPlayerState(
      status: PlaybackStatus.idle,
      currentVideo: null,
      position: Duration.zero,
      duration: Duration.zero,
    );
    expect(initialState.status, equals(PlaybackStatus.idle));
    expect(initialState.isPlaying, isFalse);

    final playingState = initialState.copyWith(
      status: PlaybackStatus.playing,
      position: const Duration(seconds: 45),
      duration: const Duration(minutes: 3),
    );
    expect(playingState.status, equals(PlaybackStatus.playing));
    expect(playingState.isPlaying, isTrue);
    expect(playingState.progress, closeTo(45 / 180, 0.01));
  });
}
