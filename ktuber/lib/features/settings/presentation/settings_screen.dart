import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/settings_provider.dart';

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
        backgroundColor: const Color(0xFF212121),
        // Let tiles own the horizontal padding. Otherwise the default dialog
        // and tile gutters together can split even "Auto" across two lines.
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        titlePadding: const EdgeInsets.only(top: 24),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        title: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            title,
            style: const TextStyle(color: Colors.white, fontSize: 16),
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
                title: Text(label, style: const TextStyle(color: Colors.white)),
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);

    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        elevation: 0,
        title: const Text(
          'Cài đặt',
          style: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Text(
                  'Cài đặt chỉ lưu trong phiên này. Chủ đề và chất lượng mạng di động chưa được áp dụng.',
                  style: TextStyle(color: Color(0xffaaaaaa), fontSize: 13),
                ),
              ),
              // Section: General
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  'Giao diện & Chủ đề',
                  style: TextStyle(
                    color: Color(0xFFF1F1F1),
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(
                  Icons.dark_mode_outlined,
                  color: Colors.white,
                ),
                title: const Text(
                  'Chế độ giao diện',
                  style: TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  settings.themeMode == ThemeMode.dark
                      ? 'Tối (Chuẩn YouTube)'
                      : settings.themeMode == ThemeMode.light
                      ? 'Sáng'
                      : 'Theo hệ thống',
                  style: const TextStyle(
                    color: Color(0xFFAAAAAA),
                    fontSize: 13,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                trailing: const Icon(
                  Icons.chevron_right_rounded,
                  color: Colors.white54,
                ),
                onTap: () => _showThemeDialog(context, ref),
              ),
              ListTile(
                leading: const Icon(
                  Icons.touch_app_outlined,
                  color: Colors.white,
                ),
                title: const Text(
                  'Tua khi chạm đúp',
                  style: TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  '${settings.doubleTapSeekSeconds} giây',
                  style: const TextStyle(
                    color: Color(0xFFAAAAAA),
                    fontSize: 13,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                trailing: const Icon(
                  Icons.chevron_right_rounded,
                  color: Colors.white54,
                ),
                onTap: () => _showSeekDurationDialog(context, ref),
              ),
              const Divider(color: Color(0x14ffffff), height: 20),

              // Section: Playback
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  'Chất lượng phát mặc định',
                  style: TextStyle(
                    color: Color(0xFFF1F1F1),
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.wifi, color: Colors.white),
                title: const Text(
                  'Mạng Wi-Fi',
                  style: TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  settings.defaultWifiQuality,
                  style: const TextStyle(
                    color: Color(0xFFAAAAAA),
                    fontSize: 13,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                trailing: const Icon(
                  Icons.chevron_right_rounded,
                  color: Colors.white54,
                ),
                onTap: () => _showQualityDialog(context, ref, true),
              ),
              ListTile(
                leading: const Icon(Icons.network_cell, color: Colors.white),
                title: const Text(
                  'Mạng di động (4G/5G)',
                  style: TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  settings.defaultCellularQuality,
                  style: const TextStyle(
                    color: Color(0xFFAAAAAA),
                    fontSize: 13,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                trailing: const Icon(
                  Icons.chevron_right_rounded,
                  color: Colors.white54,
                ),
                onTap: () => _showQualityDialog(context, ref, false),
              ),
              SwitchListTile(
                secondary: const Icon(
                  Icons.record_voice_over_outlined,
                  color: Colors.white,
                ),
                title: const Text(
                  'Ưu tiên lồng tiếng Tiếng Việt',
                  style: TextStyle(color: Colors.white),
                ),
                subtitle: const Text(
                  'Tự động chọn track âm thanh tiếng Việt nếu có',
                  style: TextStyle(color: Color(0xFFAAAAAA), fontSize: 13),
                ),
                value: settings.prioritizeVietnameseDub,
                activeThumbColor: const Color(0xFFFF0033),
                onChanged: (val) => ref
                    .read(settingsProvider.notifier)
                    .toggleVietnameseDub(val),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.picture_in_picture_alt_outlined),
                title: const Text('Tự động mở cửa sổ nổi (PiP)'),
                value: settings.autoPipEnabled,
                onChanged: ref.read(settingsProvider.notifier).setAutoPipEnabled,
              ),
              const Divider(color: Color(0x14ffffff), height: 20),

              // Section: Data & Cache
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  'Bộ nhớ & Dữ liệu',
                  style: TextStyle(
                    color: Color(0xFFF1F1F1),
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const ListTile(
                enabled: false,
                leading: Icon(Icons.cleaning_services_outlined),
                title: Text('Xóa bộ nhớ đệm (Cache)'),
                subtitle: Text(
                  'Chưa hỗ trợ xóa bộ nhớ đệm trong ứng dụng.',
                  style: TextStyle(color: Color(0xffaaaaaa), fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
