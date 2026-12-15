import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/player_provider.dart';

class AutoplayCountdownOverlay extends ConsumerWidget {
  const AutoplayCountdownOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final countdown = ref.watch(autoplayCountdownProvider);
    if (countdown == null) return const SizedBox.shrink();
    final player = ref.read(playerProvider.notifier);
    return Material(
      color: Colors.black87,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Tiếp theo sau ${countdown.secondsRemaining} giây',
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 6),
              Text(
                countdown.nextVideo.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                children: [
                  TextButton(
                    onPressed: player.cancelAutoplay,
                    child: const Text('Hủy'),
                  ),
                  FilledButton(
                    onPressed: player.playUpNext,
                    child: const Text('Phát ngay'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
