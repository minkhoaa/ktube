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
          style: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          Semantics(
            label: 'Bật bộ cân bằng',
            child: Switch(
              value: eqState.isEnabled,
              activeThumbColor: const Color(0xFFFF0033),
              onChanged: (val) =>
                  ref.read(equalizerProvider.notifier).toggleEnabled(val),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Presets row
              const Text(
                'Cấu hình có sẵn (Presets)',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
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
                        selectedColor: const Color(0xFFF1F1F1),
                        showCheckmark: false,
                        shape: const StadiumBorder(),
                        side: BorderSide.none,
                        backgroundColor: const Color(0xFF272727),
                        labelStyle: TextStyle(
                          color: isSelected
                              ? const Color(0xFF0F0F0F)
                              : const Color(0xFFF1F1F1),
                          fontWeight: isSelected
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                        onSelected: eqState.isEnabled
                            ? (_) => ref
                                  .read(equalizerProvider.notifier)
                                  .setPreset(p)
                            : null,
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
                  color: const Color(0xFF212121),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  children: [
                    for (
                      int index = 0;
                      index < _bandFrequencies.length;
                      index++
                    )
                      _Band(
                        frequency: _bandFrequencies[index],
                        gain: eqState.bandGains[index],
                        onChanged: eqState.isEnabled
                            ? (value) => ref
                                  .read(equalizerProvider.notifier)
                                  .setGain(index, value)
                            : null,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const Material(
                color: Color(0xff212121),
                borderRadius: BorderRadius.all(Radius.circular(16)),
                child: Column(
                  children: [
                    ListTile(
                      enabled: false,
                      title: Text('Tăng âm trầm (Bass Boost)'),
                      subtitle: Text(
                        'Chưa hỗ trợ trên trình phát',
                        style: TextStyle(color: Color(0xffaaaaaa)),
                      ),
                    ),
                    Divider(height: 1, color: Color(0x14ffffff)),
                    ListTile(
                      enabled: false,
                      title: Text('Âm thanh vòm 3D (Virtualizer)'),
                      subtitle: Text(
                        'Chưa hỗ trợ trên trình phát',
                        style: TextStyle(color: Color(0xffaaaaaa)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Band extends StatelessWidget {
  const _Band({required this.frequency, required this.gain, this.onChanged});
  final String frequency;
  final double gain;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    final label = '${gain > 0 ? '+' : ''}${gain.toStringAsFixed(1)} dB';
    // Keep the frequency, dB value and native slider actions together.
    // The value is already announced by semanticFormatterCallback.
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              children: [
                Text(
                  frequency,
                  style: const TextStyle(
                    color: Color(0xfff1f1f1),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                ExcludeSemantics(
                  child: Text(
                    label,
                    style: const TextStyle(
                      color: Color(0xffaaaaaa),
                      fontSize: 13,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Slider(
            value: gain,
            min: -10,
            max: 10,
            activeColor: const Color(0xffff0033),
            inactiveColor: Colors.white24,
            semanticFormatterCallback: (value) =>
                '${value.toStringAsFixed(1)} dB',
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
