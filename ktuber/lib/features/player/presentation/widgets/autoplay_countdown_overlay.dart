import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/yt_theme.dart';
import '../../providers/player_provider.dart';

class AutoplayCountdownOverlay extends ConsumerWidget {
  const AutoplayCountdownOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final countdown = ref.watch(autoplayCountdownProvider);
    if (countdown == null) return const SizedBox.shrink();
    final player = ref.read(playerProvider.notifier);
    void ifCurrent(VoidCallback action) {
      if (context.mounted &&
          identical(ref.read(autoplayCountdownProvider), countdown)) {
        action();
      }
    }

    const dark = KtuberPalette.dark;
    return Material(
      color: dark.canvas.withValues(alpha: 0.88),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Tiếp theo sau ${countdown.secondsRemaining} giây',
                style: TextStyle(color: dark.inkSecondary),
              ),
              const SizedBox(height: 6),
              Text(
                countdown.nextVideo.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: dark.inkPrimary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                children: [
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: dark.inkPrimary,
                      backgroundColor: dark.surfaceTonal.withValues(alpha: 0.8),
                    ),
                    onPressed: () => ifCurrent(player.cancelAutoplay),
                    child: const Text('Hủy'),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: dark.actionBg,
                      foregroundColor: dark.actionFg,
                    ),
                    onPressed: () => ifCurrent(player.playUpNext),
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
