import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../auth/providers/auth_provider.dart';
import '../../auth/presentation/google_login_webview.dart';
import '../../history/presentation/history_screen.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../sound_effects/presentation/equalizer_screen.dart';
import '../../subscriptions/presentation/subscriptions_screen.dart';
import '../../trending/presentation/trending_screen.dart';
import 'downloads_screen.dart';

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authProvider);

    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        elevation: 0,
        title: const Text(
          'Thư viện & Cá nhân',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 80),
        children: [
          // Account card
          Container(
            margin: const EdgeInsets.all(16),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF212121),
              borderRadius: BorderRadius.circular(12),
            ),
            child: authState.isLoggedIn
                ? Row(
                    children: [
                      const CircleAvatar(
                        radius: 24,
                        backgroundColor: Colors.red,
                        child: Icon(Icons.person, color: Colors.white, size: 28),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              authState.userName ?? 'Tài khoản Google',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const Text(
                              'Đã đồng bộ kênh & lịch sử',
                              style: TextStyle(color: Colors.white60, fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () => ref.read(authProvider.notifier).logout(),
                        child: const Text('Đăng xuất', style: TextStyle(color: Colors.redAccent)),
                      ),
                    ],
                  )
                : Column(
                    children: [
                      const Icon(Icons.account_circle, size: 48, color: Colors.white54),
                      const SizedBox(height: 8),
                      const Text(
                        'Đồng bộ hóa kênh đăng ký và lịch sử xem',
                        style: TextStyle(color: Colors.white70, fontSize: 14),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                          shape: const StadiumBorder(),
                        ),
                        icon: const Icon(Icons.login, size: 20),
                        label: const Text(
                          'Đăng nhập tài khoản Google',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const GoogleLoginWebView(),
                              fullscreenDialog: true,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
          ),

          const Divider(color: Colors.white12),

          // Menu list
          ListTile(
            leading: const Icon(Icons.download_done_rounded, color: Colors.white),
            title: const Text('Video đã tải xuống', style: TextStyle(color: Colors.white)),
            trailing: const Icon(Icons.chevron_right, color: Colors.white38),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const DownloadsScreen()),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.history, color: Colors.white),
            title: const Text('Lịch sử xem', style: TextStyle(color: Colors.white)),
            trailing: const Icon(Icons.chevron_right, color: Colors.white38),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const HistoryScreen()),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.subscriptions_outlined, color: Colors.white),
            title: const Text('Kênh đã đăng ký', style: TextStyle(color: Colors.white)),
            trailing: const Icon(Icons.chevron_right, color: Colors.white38),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SubscriptionsScreen()),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.trending_up_rounded, color: Colors.white),
            title: const Text('Thịnh hành & BXH Âm nhạc', style: TextStyle(color: Colors.white)),
            trailing: const Icon(Icons.chevron_right, color: Colors.white38),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const TrendingScreen()),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.graphic_eq_rounded, color: Colors.white),
            title: const Text('Bộ Cân Bằng Âm Thanh (EQ)', style: TextStyle(color: Colors.white)),
            trailing: const Icon(Icons.chevron_right, color: Colors.white38),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const EqualizerScreen()),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.settings_outlined, color: Colors.white),
            title: const Text('Cài đặt KTuber', style: TextStyle(color: Colors.white)),
            trailing: const Icon(Icons.chevron_right, color: Colors.white38),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              );
            },
          ),
        ],
      ),
    );
  }
}
