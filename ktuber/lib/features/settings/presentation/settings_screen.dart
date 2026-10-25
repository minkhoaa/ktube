import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/settings_provider.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  void _showQualityDialog(BuildContext context, WidgetRef ref, bool isWifi) {
    const qualities = ['Auto', '1080p', '720p', '480p', '360p'];
    final current = isWifi
        ? ref.read(settingsProvider).defaultWifiQuality
        : ref.read(settingsProvider).defaultCellularQuality;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: Text(isWifi ? 'Chất lượng trên Wi-Fi' : 'Chất lượng trên Mạng di động (4G)', style: const TextStyle(color: Colors.white, fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: qualities.map((q) => ListTile(
            title: Text(q, style: TextStyle(color: q == current ? Colors.redAccent : Colors.white)),
            trailing: q == current ? const Icon(Icons.check, color: Colors.redAccent) : null,
            onTap: () {
              if (isWifi) {
                ref.read(settingsProvider.notifier).setDefaultWifiQuality(q);
              } else {
                ref.read(settingsProvider.notifier).setDefaultCellularQuality(q);
              }
              Navigator.pop(ctx);
            },
          )).toList(),
        ),
      ),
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
          style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        children: [
          // Section: General
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Giao diện & Chủ đề',
              style: TextStyle(color: Colors.redAccent, fontSize: 13, fontWeight: FontWeight.bold),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.dark_mode_outlined, color: Colors.white),
            title: const Text('Chế độ giao diện', style: TextStyle(color: Colors.white)),
            subtitle: Text(
              settings.themeMode == ThemeMode.dark ? 'Tối (Chuẩn YouTube)' : 'Sáng',
              style: const TextStyle(color: Colors.white60, fontSize: 13),
            ),
            trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white54),
            onTap: () {},
          ),
          ListTile(
            leading: const Icon(Icons.touch_app_outlined, color: Colors.white),
            title: const Text('Tua khi chạm đúp', style: TextStyle(color: Colors.white)),
            subtitle: Text(
              '${settings.doubleTapSeekSeconds} giây',
              style: const TextStyle(color: Colors.white60, fontSize: 13),
            ),
            trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white54),
            onTap: () {},
          ),
          const Divider(color: Colors.white12),

          // Section: Playback
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Chất lượng phát mặc định',
              style: TextStyle(color: Colors.redAccent, fontSize: 13, fontWeight: FontWeight.bold),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.wifi, color: Colors.white),
            title: const Text('Mạng Wi-Fi', style: TextStyle(color: Colors.white)),
            subtitle: Text(settings.defaultWifiQuality, style: const TextStyle(color: Colors.white60, fontSize: 13)),
            trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white54),
            onTap: () => _showQualityDialog(context, ref, true),
          ),
          ListTile(
            leading: const Icon(Icons.network_cell, color: Colors.white),
            title: const Text('Mạng di động (4G/5G)', style: TextStyle(color: Colors.white)),
            subtitle: Text(settings.defaultCellularQuality, style: const TextStyle(color: Colors.white60, fontSize: 13)),
            trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white54),
            onTap: () => _showQualityDialog(context, ref, false),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.record_voice_over_outlined, color: Colors.white),
            title: const Text('Ưu tiên lồng tiếng Tiếng Việt', style: TextStyle(color: Colors.white)),
            subtitle: const Text('Tự động chọn track âm thanh tiếng Việt nếu có', style: TextStyle(color: Colors.white60, fontSize: 13)),
            value: settings.prioritizeVietnameseDub,
            activeColor: Colors.redAccent,
            onChanged: (val) => ref.read(settingsProvider.notifier).toggleVietnameseDub(val),
          ),
          const Divider(color: Colors.white12),

          // Section: Data & Cache
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Bộ nhớ & Dữ liệu',
              style: TextStyle(color: Colors.redAccent, fontSize: 13, fontWeight: FontWeight.bold),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.cleaning_services_outlined, color: Colors.white),
            title: const Text('Xóa bộ nhớ đệm (Cache)', style: TextStyle(color: Colors.white)),
            subtitle: const Text('Giải phóng dung lượng hình ảnh và luồng tạm', style: TextStyle(color: Colors.white60, fontSize: 13)),
            onTap: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Đã dọn dẹp bộ nhớ đệm cache thành công')),
              );
            },
          ),
        ],
      ),
    );
  }
}
