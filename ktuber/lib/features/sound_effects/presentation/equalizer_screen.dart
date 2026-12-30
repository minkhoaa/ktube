import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/ktuber_surfaces.dart';
import '../../../core/theme/yt_theme.dart';
import '../../settings/providers/settings_provider.dart';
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
    final p = context.palette;
    final eqState = ref.watch(equalizerProvider);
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
          IconButton(
            tooltip: 'Đặt lại mặc định',
            icon: const Icon(Icons.restart_alt),
            onPressed: eqState.isEnabled ? eq.reset : null,
          ),
          Semantics(
            label: 'Bật bộ cân bằng',
            child: Switch(
              value: eqState.isEnabled,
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
                  children: EqualizerNotifier.presets.keys.map((preset) {
                    final isSelected = preset == eqState.preset;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8.0),
                      child: KtuberChoicePill(
                        label: preset,
                        selected: isSelected,
                        enabled: eqState.isEnabled,
                        onSelected: eqState.isEnabled
                            ? () => ref
                                  .read(equalizerProvider.notifier)
                                  .setPreset(preset)
                            : null,
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 16),

              KtuberGroupedCard(
                margin: EdgeInsets.zero,
                padding: const EdgeInsets.symmetric(vertical: 16),
                showDividers: false,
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
              const SizedBox(height: 16),
              KtuberGroupedCard(
                margin: EdgeInsets.zero,
                dividerIndent: 16,
                children: [
                  strength(
                    'Tăng âm trầm (Bass Boost)',
                    eqState.bassBoost,
                    eqState.bassSupported,
                    eq.setBassBoost,
                  ),
                  strength(
                    'Âm thanh vòm 3D (Virtualizer)',
                    eqState.virtualizer,
                    eqState.virtualizerSupported,
                    eq.setVirtualizer,
                  ),
                  ListTile(
                    enabled: eqState.loudnessSupported,
                    title: const Text('Tăng âm lượng (Loudness +10 dB)'),
                    trailing: Text(
                      '+${(eqState.loudnessBoost * 10).toStringAsFixed(0)} dB',
                    ),
                    subtitle: eqState.loudnessSupported
                        ? Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                for (final (value, label) in const [
                                  (0.0, 'Tắt'),
                                  (0.3, '+3 dB'),
                                  (0.6, '+6 dB'),
                                  (1.0, '+10 dB'),
                                ])
                                  KtuberChoicePill(
                                    label: label,
                                    selected:
                                        (eqState.loudnessBoost - value).abs() <
                                        0.08,
                                    enabled: eqState.isEnabled,
                                    onSelected: eqState.isEnabled
                                        ? () => eq.setLoudnessBoost(value)
                                        : null,
                                  ),
                              ],
                            ),
                          )
                        : const Text('Thiết bị không hỗ trợ hiệu ứng này'),
                  ),
                  CheckboxListTile(
                    title: const Text('Bỏ qua khoảng lặng (Skip Silence)'),
                    subtitle: const Text(
                      'Tự động rút ngắn đoạn im lặng khi nghe podcast hoặc bài giảng',
                    ),
                    value: ref.watch(
                      settingsProvider.select((s) => s.skipSilence),
                    ),
                    onChanged: (enabled) => ref
                        .read(settingsProvider.notifier)
                        .setSkipSilence(enabled == true),
                  ),
                  if (eqState.error != null)
                    ListTile(
                      title: Text(
                        'Không thể áp dụng: ${eqState.error}',
                        style: TextStyle(color: p.danger),
                      ),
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

class _Band extends StatelessWidget {
  const _Band({required this.frequency, required this.gain, this.onChanged});
  final String frequency;
  final double gain;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final label = '${gain > 0 ? '+' : ''}${gain.toStringAsFixed(1)} dB';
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
            activeColor: p.actionBg,
            semanticFormatterCallback: (value) =>
                '${value.toStringAsFixed(1)} dB',
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
