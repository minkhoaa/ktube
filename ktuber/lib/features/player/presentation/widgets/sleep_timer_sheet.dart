import 'package:flutter/material.dart';

import 'player_more_options_sheet.dart';

class SleepTimerSheet extends StatelessWidget {
  final Duration? currentTimerDuration;
  final ValueChanged<Duration?> onTimerSelected;

  const SleepTimerSheet({
    super.key,
    this.currentTimerDuration,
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
      children: [
        for (final duration in _timerOptions)
          PlayerOption(
            label: duration == null
                ? 'Tắt hẹn giờ'
                : '${duration.inMinutes} phút',
            selected: duration == currentTimerDuration,
            onTap: () {
              onTimerSelected(duration);
              Navigator.pop(context);
            },
          ),
      ],
    );
  }
}
