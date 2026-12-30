import 'package:flutter/material.dart';

import 'player_more_options_sheet.dart';

class SleepTimerSheet extends StatelessWidget {
  final Duration? currentTimerDuration;
  final String? remaining;
  final VoidCallback? onEndOfVideo;
  final bool endOfVideo;
  final bool isLive;
  final ValueChanged<Duration?> onTimerSelected;

  const SleepTimerSheet({
    super.key,
    this.currentTimerDuration,
    this.remaining,
    this.onEndOfVideo,
    this.endOfVideo = false,
    this.isLive = false,
    required this.onTimerSelected,
  });

  static const _timerOptions = <Duration?>[
    null,
    Duration(minutes: 10),
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(minutes: 45),
    Duration(minutes: 60),
  ];

  @override
  Widget build(BuildContext context) {
    return PlayerSheet(
      title: 'Hẹn giờ đi ngủ (Sleep Timer)',
      subtitle: remaining,
      children: [
        if (isLive)
          const PlayerOption(label: 'Hẹn theo thời lượng cho video trực tiếp.')
        else if (onEndOfVideo != null)
          PlayerOption(
            label: 'Hết video hiện tại',
            selected: endOfVideo,
            onTap: () {
              onEndOfVideo!();
              Navigator.pop(context);
            },
          ),
        for (final duration in _timerOptions)
          PlayerOption(
            label: duration == null
                ? 'Tắt hẹn giờ'
                : '${duration.inMinutes} phút',
            selected: !endOfVideo && duration == currentTimerDuration,
            onTap: () {
              onTimerSelected(duration);
              Navigator.pop(context);
            },
          ),
      ],
    );
  }
}
