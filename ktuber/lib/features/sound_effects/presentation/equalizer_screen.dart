import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/equalizer_provider.dart';

class EqualizerScreen extends ConsumerWidget {
  const EqualizerScreen({super.key});

  static const List<String> _bandFrequencies = [
    '60Hz',
    '230Hz',
    '910Hz',
    '3.6kHz',
    '14kHz',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eqState = ref.watch(equalizerProvider);

    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        elevation: 0,
        title: const Text(
          'Bộ Cân Bằng Âm Thanh (EQ)',
          style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
        ),
        actions: [
          Switch(
            value: eqState.isEnabled,
            activeColor: Colors.redAccent,
            onChanged: (val) => ref.read(equalizerProvider.notifier).toggleEnabled(val),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Presets row
            const Text(
              'Cấu hình có sẵn (Presets)',
              style: TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: EqualizerNotifier.presets.keys.map((p) {
                  final isSelected = p == eqState.preset;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8.0),
                    child: ChoiceChip(
                      label: Text(p),
                      selected: isSelected,
                      selectedColor: Colors.redAccent,
                      backgroundColor: const Color(0xFF212121),
                      labelStyle: TextStyle(
                        color: isSelected ? Colors.white : Colors.white70,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                      ),
                      onSelected: (_) => ref.read(equalizerProvider.notifier).setPreset(p),
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 24),

            // 5 EQ Frequency Sliders
            Container(
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1E1E),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: List.generate(5, (index) {
                  final freq = _bandFrequencies[index];
                  final gain = eqState.bandGains[index];
                  return Column(
                    children: [
                      Text(
                        '${gain > 0 ? '+' : ''}${gain.toStringAsFixed(1)} dB',
                        style: const TextStyle(color: Colors.white60, fontSize: 10),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 160,
                        child: RotatedBox(
                          quarterTurns: 3,
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 3,
                              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                              activeTrackColor: Colors.redAccent,
                              inactiveTrackColor: Colors.white24,
                              thumbColor: Colors.redAccent,
                            ),
                            child: Slider(
                              value: gain,
                              min: -10.0,
                              max: 10.0,
                              onChanged: eqState.isEnabled
                                  ? (val) => ref.read(equalizerProvider.notifier).setGain(index, val)
                                  : null,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        freq,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  );
                }),
              ),
            ),
            const SizedBox(height: 24),

            // Bass Boost & Virtualizer
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1E1E),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Tăng âm trầm (Bass Boost)',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '${(eqState.bassBoost * 100).toInt()}%',
                        style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: Colors.redAccent,
                      thumbColor: Colors.redAccent,
                    ),
                    child: Slider(
                      value: eqState.bassBoost,
                      min: 0.0,
                      max: 1.0,
                      onChanged: eqState.isEnabled
                          ? (val) => ref.read(equalizerProvider.notifier).setBassBoost(val)
                          : null,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Âm thanh vòm 3D (Virtualizer)',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '${(eqState.virtualizer * 100).toInt()}%',
                        style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: Colors.redAccent,
                      thumbColor: Colors.redAccent,
                    ),
                    child: Slider(
                      value: eqState.virtualizer,
                      min: 0.0,
                      max: 1.0,
                      onChanged: eqState.isEnabled
                          ? (val) => ref.read(equalizerProvider.notifier).setVirtualizer(val)
                          : null,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
