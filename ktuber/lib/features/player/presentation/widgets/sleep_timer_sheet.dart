import 'package:flutter/material.dart';

class SleepTimerSheet extends StatelessWidget {
  final Duration? currentTimerDuration;
  final ValueChanged<Duration?> onTimerSelected;

  const SleepTimerSheet({
    super.key,
    this.currentTimerDuration,
    required this.onTimerSelected,
  });

  static const List<Map<String, dynamic>> _timerOptions = [
    {'title': 'Tắt hẹn giờ', 'duration': null},
    {'title': '10 phút', 'duration': Duration(minutes: 10)},
    {'title': '15 phút', 'duration': Duration(minutes: 15)},
    {'title': '30 phút', 'duration': Duration(minutes: 30)},
    {'title': '45 phút', 'duration': Duration(minutes: 45)},
    {'title': '60 phút', 'duration': Duration(minutes: 60)},
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF1E1E1E),
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Text(
                'Hẹn giờ đi ngủ (Sleep Timer)',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _timerOptions.length,
                itemBuilder: (context, index) {
                  final opt = _timerOptions[index];
                  final dur = opt['duration'] as Duration?;
                  final isSelected = (dur == null && currentTimerDuration == null) ||
                      (dur != null && currentTimerDuration == dur);

                  return ListTile(
                    title: Text(
                      opt['title'] as String,
                      style: TextStyle(
                        color: isSelected ? Colors.redAccent : Colors.white,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                    trailing: isSelected
                        ? const Icon(Icons.check_rounded, color: Colors.redAccent)
                        : null,
                    onTap: () {
                      onTimerSelected(dur);
                      Navigator.pop(context);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
