import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/player/android_media3_backend.dart';
import '../../player/providers/player_provider.dart';
import '../providers/settings_provider.dart';

final _cacheSize = FutureProvider.autoDispose<int>((ref) async {
  final media = await AndroidMedia3Backend.getCacheSizeBytes();
  return media + PaintingBinding.instance.imageCache.currentSizeBytes;
});

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  void _showChoices<T>(
    BuildContext context, {
    required String title,
    required Iterable<(T, String)> choices,
    required T current,
    required ValueChanged<T> onSelected,
  }) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        // Let tiles own the horizontal padding. Otherwise the default dialog
        // and tile gutters together can split even "Auto" across two lines.
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        titlePadding: const EdgeInsets.only(top: 24),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        title: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            title,
            style: const TextStyle(fontSize: 16),
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (value, label) in choices)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                horizontalTitleGap: 8,
                selected: value == current,
                title: Text(label),
                trailing: value == current
                    ? const Icon(Icons.check, color: Color(0xFFFF0033))
                    : null,
                onTap: () {
                  onSelected(value);
                  Navigator.pop(ctx);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _showQualityDialog(BuildContext context, WidgetRef ref, bool isWifi) {
    const qualities = ['Auto', '1080p', '720p', '480p', '360p'];
    final settings = ref.read(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    _showChoices(
      context,
      title: isWifi
          ? 'Chất lượng trên Wi-Fi'
          : 'Chất lượng trên Mạng di động (4G)',
      choices: qualities.map((q) => (q, q)),
      current: isWifi
          ? settings.defaultWifiQuality
          : settings.defaultCellularQuality,
      onSelected: isWifi
          ? notifier.setDefaultWifiQuality
          : notifier.setDefaultCellularQuality,
    );
  }

  void _showThemeDialog(BuildContext context, WidgetRef ref) {
    _showChoices(
      context,
      title: 'Chế độ giao diện',
      choices: const [
        (ThemeMode.dark, 'Tối (Chuẩn YouTube)'),
        (ThemeMode.light, 'Sáng'),
        (ThemeMode.system, 'Theo hệ thống'),
      ],
      current: ref.read(settingsProvider).themeMode,
      onSelected: ref.read(settingsProvider.notifier).setThemeMode,
    );
  }

  void _showSeekDurationDialog(BuildContext context, WidgetRef ref) {
    const choices = [5, 10, 15, 30];
    _showChoices(
      context,
      title: 'Tua khi chạm đúp',
      choices: choices.map((seconds) => (seconds, '$seconds giây')),
      current: ref.read(settingsProvider).doubleTapSeekSeconds,
      onSelected: ref.read(settingsProvider.notifier).setDoubleTapSeekSeconds,
    );
  }

  Future<void> _clearCache(BuildContext context, WidgetRef ref) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xóa bộ nhớ đệm?'),
        content: const Text('Video đã tải xuống, danh sách phát, lịch sử và cài đặt sẽ được giữ lại.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Xóa')),
        ],
      ),
    );
    if (!context.mounted || confirm != true) return;
    ref.read(innertubeClientProvider).clearCache();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    var cleared = false;
    try {
      cleared = await AndroidMedia3Backend.clearMediaCache();
    } catch (error) {
      debugPrint('Cannot clear media cache: $error');
    }
    if (!context.mounted) return;
    ref.invalidate(_cacheSize);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:
      Text(cleared ? 'Đã xóa bộ nhớ đệm' : 'Không thể xóa bộ nhớ đệm Media3')));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final size = ref.watch(_cacheSize);
    const modes = {
      'always': 'Luôn bật',
      'headphones': 'Tai nghe & loa ngoài',
      'off': 'Tắt',
    };
    Widget section(String label) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
    );
    Widget choice(IconData icon, String title, String value, VoidCallback open) => ListTile(
      leading: Icon(icon), title: Text(title), subtitle: Text(value),
      trailing: const Icon(Icons.chevron_right_rounded), onTap: open,
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Cài đặt', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              section('Giao diện & Chủ đề'),
              choice(Icons.dark_mode_outlined, 'Chế độ giao diện', switch (settings.themeMode) {
                ThemeMode.dark => 'Tối (Chuẩn YouTube)',
                ThemeMode.light => 'Sáng',
                ThemeMode.system => 'Theo hệ thống',
              }, () => _showThemeDialog(context, ref)),
              choice(Icons.touch_app_outlined, 'Tua khi chạm đúp', '${settings.doubleTapSeekSeconds} giây',
                () => _showSeekDurationDialog(context, ref)),
              const Divider(height: 20),
              section('Chất lượng phát mặc định'),
              choice(Icons.wifi, 'Mạng Wi-Fi', settings.defaultWifiQuality, () => _showQualityDialog(context, ref, true)),
              choice(Icons.network_cell, 'Mạng di động (4G/5G)', settings.defaultCellularQuality,
                () => _showQualityDialog(context, ref, false)),
              SwitchListTile(
                secondary: const Icon(Icons.record_voice_over_outlined),
                title: const Text('Ưu tiên lồng tiếng Tiếng Việt'),
                subtitle: const Text('Tự động chọn track âm thanh tiếng Việt nếu có'),
                value: settings.prioritizeVietnameseDub,
                onChanged: notifier.toggleVietnameseDub,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.play_circle_outline),
                title: const Text('Tự động phát'),
                value: settings.autoplayEnabled,
                onChanged: notifier.setAutoplayEnabled,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.picture_in_picture_alt_outlined),
                title: const Text('Tự động vào Hình trong Hình (Auto-PiP)'),
                value: settings.autoPipEnabled,
                onChanged: notifier.setAutoPipEnabled,
              ),
              choice(Icons.headphones, 'Chế độ phát dưới nền', modes[settings.backgroundPlayMode]!,
                () => _showChoices(context, title: 'Chế độ phát dưới nền',
                  choices: modes.entries.map((e) => (e.key, e.value)),
                  current: settings.backgroundPlayMode, onSelected: notifier.setBackgroundPlayMode)),
              const Divider(height: 20),
              section('Bộ nhớ & Dữ liệu'),
              ListTile(
                leading: const Icon(Icons.cleaning_services_outlined),
                title: const Text('Xóa bộ nhớ đệm (Cache)'),
                subtitle: Text(size.when(
                  data: (bytes) => '${(bytes / 1048576).toStringAsFixed(2)} MB',
                  loading: () => 'Đang tính…',
                  error: (_, _) => 'Không thể đọc dung lượng',
                )),
                onTap: () => _clearCache(context, ref),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
