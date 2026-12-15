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

    final colors = Theme.of(context).colorScheme;
    final eq = ref.read(equalizerProvider.notifier);
    Widget strength(String label, double value, bool supported, ValueChanged<double> update) {
      return ListTile(
        enabled: supported,
        title: Text(label),
        trailing: Text('${(value * 100).round()}%'),
        subtitle: supported
          ? Slider(
              value: value,
              divisions: 100,
              semanticFormatterCallback: (v) => '${(v * 100).round()}%',
              onChanged: eqState.isEnabled ? update : null,
            )
          : const Text('Thiết bị không hỗ trợ hiệu ứng này'),
      );
    }
    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        title: const Text(
          'Bộ Cân Bằng Âm Thanh (EQ)',
          style: TextStyle(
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
                        selectedColor: colors.onSurface,
                        showCheckmark: false,
                        shape: const StadiumBorder(),
                        side: BorderSide.none,
                        backgroundColor: colors.surfaceContainer,
                        labelStyle: TextStyle(
                          color: isSelected
                              ? colors.surface
                              : colors.onSurface,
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
                  color: colors.surfaceContainerHighest,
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
              Material(
                color: colors.surfaceContainerHighest,
                borderRadius: const BorderRadius.all(Radius.circular(16)),
                child: Column(
                  children: [
                    strength('Tăng âm trầm (Bass Boost)', eqState.bassBoost, eqState.bassSupported, eq.setBassBoost),
                    const Divider(height: 1),
                    strength('Âm thanh vòm 3D (Virtualizer)', eqState.virtualizer, eqState.virtualizerSupported, eq.setVirtualizer),
                    if (eqState.error != null)
                      ListTile(title: Text('Không thể áp dụng: ${eqState.error}')),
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
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                ExcludeSemantics(
                  child: Text(
                    label,
                    style: const TextStyle(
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
            semanticFormatterCallback: (value) =>
                '${value.toStringAsFixed(1)} dB',
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
